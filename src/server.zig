const std = @import("std");

pub const max_message_len = 512;

pub const Route = union(enum) {
    send,
    messages: usize, // byte offset the client already has
    bad_request,
    not_found,
};

pub fn parseRoute(method: std.http.Method, target: []const u8) Route {
    if (method == .POST and std.mem.eql(u8, target, "/send")) return .send;
    if (method != .GET) return .not_found;

    const path_end = std.mem.findScalar(u8, target, '?') orelse target.len;
    if (!std.mem.eql(u8, target[0..path_end], "/messages")) return .not_found;
    if (path_end == target.len) return .{ .messages = 0 };

    // only query we understand is /messages?since=<byte offset>
    const query = target[path_end + 1 ..];
    if (!std.mem.startsWith(u8, query, "since=")) return .bad_request;
    const offset = std.fmt.parseInt(usize, query["since=".len..], 10) catch return .bad_request;
    return .{ .messages = offset };
}

pub fn cleanMessage(message: []u8) []const u8 {
    // log.txt is one message per line, so a newline would split a message in two
    for (message) |*c| {
        if (c.* == '\n' or c.* == '\r') c.* = ' ';
    }
    return std.mem.trim(u8, message, " \t");
}

// log.txt plus a copy of it in memory, so a GET never has to touch the disk.
// every thread goes through the mutex, so two messages can't overwrite each other.
pub const ChatLog = struct {
    allocator: std.mem.Allocator,
    file: std.Io.File,
    mutex: std.Io.Mutex = .init,
    text: std.ArrayList(u8) = .empty,

    pub fn open(allocator: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, sub_path: []const u8) !ChatLog {
        // creates log.txt if it's missing, but never wipes old messages
        const file = try dir.createFile(io, sub_path, .{ .read = true, .truncate = false });
        errdefer file.close(io);

        var log: ChatLog = .{ .allocator = allocator, .file = file };
        errdefer log.text.deinit(allocator);

        try log.text.resize(allocator, try file.length(io));
        const n = try file.readPositionalAll(io, log.text.items, 0);
        log.text.shrinkRetainingCapacity(n);

        // someone edited log.txt by hand and left no newline at the end
        if (n > 0 and log.text.items[n - 1] != '\n') try log.append(io, "");

        return log;
    }

    pub fn deinit(self: *ChatLog, io: std.Io) void {
        self.file.close(io);
        self.text.deinit(self.allocator);
    }

    pub fn append(self: *ChatLog, io: std.Io, message: []const u8) !void {
        try self.mutex.lock(io);
        defer self.mutex.unlock(io);

        try self.text.ensureUnusedCapacity(self.allocator, message.len + 1);

        var write_buf: [1024]u8 = undefined;
        var writer = self.file.writer(io, &write_buf);
        try writer.seekTo(self.text.items.len); // end of log.txt
        try writer.interface.writeAll(message);
        try writer.interface.writeByte('\n');
        try writer.interface.flush();

        self.text.appendSliceAssumeCapacity(message);
        self.text.appendAssumeCapacity('\n');
    }

    pub const Chunk = struct {
        text: []u8, // caller frees
        next: usize, // offset to ask for next time
    };

    // everything after `offset`, at most `limit` bytes, cut at the end of a line
    pub fn readSince(self: *ChatLog, io: std.Io, allocator: std.mem.Allocator, offset: usize, limit: usize) !Chunk {
        try self.mutex.lock(io);
        defer self.mutex.unlock(io);

        const text = self.text.items;
        // client remembers more than we have (server restarted with a new log), so resend all of it
        const start = if (offset > text.len) 0 else offset;
        var end = @min(text.len, start + limit);
        if (end < text.len) {
            if (std.mem.findScalarLast(u8, text[start..end], '\n')) |i| end = start + i + 1;
        }

        return .{ .text = try allocator.dupe(u8, text[start..end]), .next = end };
    }
};

pub const max_connections = 64;
const max_reply_len = 64 * 1024;

pub const Server = struct {
    log: *ChatLog,
    allocator: std.mem.Allocator,
    active: std.atomic.Value(u32) = .init(0),

    // runs until canceled
    pub fn serve(self: *Server, listener: *std.Io.net.Server, io: std.Io) std.Io.Cancelable!void {
        // every connection runs in this group, so canceling serve also stops them all
        var group: std.Io.Group = .init;
        defer group.cancel(io);

        while (true) {
            const stream = listener.accept(io) catch |err| switch (err) {
                error.Canceled => return error.Canceled,
                else => {
                    // e.g. out of file descriptors: skip this one, keep the server alive
                    std.debug.print("accept failed: {any}\n", .{err});
                    try io.sleep(.fromMilliseconds(100), .awake);
                    continue;
                },
            };

            // one task per connection, so cap them or anyone can open thousands
            if (self.active.load(.monotonic) >= max_connections) {
                stream.close(io);
                continue;
            }
            _ = self.active.fetchAdd(1, .monotonic);
            group.concurrent(io, handleConnection, .{ self, stream, io }) catch {
                _ = self.active.fetchSub(1, .monotonic);
                stream.close(io);
            };
        }
    }

    fn handleConnection(self: *Server, stream: std.Io.net.Stream, io: std.Io) std.Io.Cancelable!void {
        defer _ = self.active.fetchSub(1, .monotonic);
        defer stream.close(io);

        var read_buf: [4096]u8 = undefined;
        var write_buf: [4096]u8 = undefined;
        var reader = stream.reader(io, &read_buf);
        var writer = stream.writer(io, &write_buf);

        var http_server = std.http.Server.init(&reader.interface, &writer.interface);

        while (true) {
            var request = http_server.receiveHead() catch |err| switch (err) {
                error.HttpConnectionClosing => return, // client hung up
                else => {
                    std.debug.print("{any}\n", .{err});
                    return;
                },
            };
            // std.http.Server doesn't hang up by itself after "Connection: close",
            // so without this both sides wait on each other forever
            const client_keep_alive = request.head.keep_alive;
            const keep_open = self.handleRequest(&request, io) catch |err| switch (err) {
                error.Canceled => return error.Canceled,
                else => {
                    std.debug.print("request failed: {any}\n", .{err});
                    return;
                },
            };
            if (!keep_open or !client_keep_alive) return;
        }
    }

    // returns false when the connection has to be closed after this request
    fn handleRequest(self: *Server, request: *std.http.Server.Request, io: std.Io) !bool {
        switch (parseRoute(request.head.method, request.head.target)) {
            .send => {
                // readerExpectNone would crash on curl's "Expect: 100-continue"
                var body_buf: [1024]u8 = undefined;
                const body_reader = try request.readerExpectContinue(&body_buf);

                const raw = body_reader.allocRemaining(self.allocator, .limited(max_message_len)) catch |err| switch (err) {
                    error.StreamTooLong => {
                        // rest of the body is still unread, so this connection can't be reused
                        try request.respond("message too long\n", .{ .status = .payload_too_large, .keep_alive = false });
                        return false;
                    },
                    else => |e| return e,
                };
                defer self.allocator.free(raw);

                const message = cleanMessage(raw);
                if (message.len == 0) {
                    try request.respond("empty message\n", .{ .status = .bad_request });
                    return true;
                }

                try self.log.append(io, message);
                std.debug.print("{s}\n", .{message});
                try request.respond("OK\n", .{});
            },
            .messages => |offset| {
                const chunk = try self.log.readSince(io, self.allocator, offset, max_reply_len);
                defer self.allocator.free(chunk.text);

                // client uses this instead of adding up lengths itself, which goes wrong
                // when it's ahead of us (log.txt deleted and server restarted)
                var next_buf: [20]u8 = undefined;
                const next = std.fmt.bufPrint(&next_buf, "{d}", .{chunk.next}) catch unreachable;
                try request.respond(chunk.text, .{ .extra_headers = &.{.{ .name = "x-next-since", .value = next }} });
            },
            .bad_request => try request.respond("bad request\n", .{ .status = .bad_request }),
            .not_found => try request.respond("not found\n", .{ .status = .not_found }),
        }
        return true;
    }
};

const testing = std.testing;

// starts a real server on a random port, for tests (here and in client.zig)
pub const TestServer = struct {
    tmp: testing.TmpDir,
    log: ChatLog,
    server: Server,
    listener: std.Io.net.Server,
    task: std.Io.Future(std.Io.Cancelable!void),
    url_buf: [64]u8 = undefined,

    pub fn start(self: *TestServer) !void {
        const io = testing.io;
        self.tmp = testing.tmpDir(.{});
        self.log = try ChatLog.open(testing.allocator, io, self.tmp.dir, "log.txt");
        self.server = .{ .log = &self.log, .allocator = testing.allocator };
        const address = try std.Io.net.IpAddress.parse("127.0.0.1", 0);
        self.listener = try address.listen(io, .{});
        self.task = try io.concurrent(Server.serve, .{ &self.server, &self.listener, io });
    }

    pub fn stop(self: *TestServer) void {
        const io = testing.io;
        self.task.cancel(io) catch {};
        self.listener.deinit(io);
        self.log.deinit(io);
        self.tmp.cleanup();
    }

    pub fn url(self: *TestServer, path: []const u8) []const u8 {
        return std.fmt.bufPrint(&self.url_buf, "http://127.0.0.1:{d}{s}", .{ self.listener.socket.address.getPort(), path }) catch unreachable;
    }

    // returns status and body (caller frees body)
    pub fn fetch(self: *TestServer, method: std.http.Method, path: []const u8, payload: ?[]const u8) !struct { std.http.Status, []u8 } {
        var http_client: std.http.Client = .{ .allocator = testing.allocator, .io = testing.io };
        defer http_client.deinit();
        var body: std.Io.Writer.Allocating = .init(testing.allocator);
        defer body.deinit();
        const result = try http_client.fetch(.{
            .location = .{ .url = self.url(path) },
            .method = method,
            .payload = payload,
            .keep_alive = false,
            .response_writer = &body.writer,
        });
        return .{ result.status, try body.toOwnedSlice() };
    }
};

test "server: GET before any message returns an empty log" {
    var ts: TestServer = undefined;
    try ts.start();
    defer ts.stop();

    const status, const body = try ts.fetch(.GET, "/messages", null);
    defer testing.allocator.free(body);
    try testing.expectEqual(std.http.Status.ok, status);
    try testing.expectEqualStrings("", body);
}

test "server: sent messages come back from /messages, and since= skips old ones" {
    var ts: TestServer = undefined;
    try ts.start();
    defer ts.stop();

    for ([_][]const u8{ "a: one", "b: two\nsneaky" }) |msg| {
        const status, const body = try ts.fetch(.POST, "/send", msg);
        defer testing.allocator.free(body);
        try testing.expectEqual(std.http.Status.ok, status);
    }

    const status, const all = try ts.fetch(.GET, "/messages", null);
    defer testing.allocator.free(all);
    try testing.expectEqual(std.http.Status.ok, status);
    try testing.expectEqualStrings("a: one\nb: two sneaky\n", all);

    _, const newer = try ts.fetch(.GET, "/messages?since=7", null);
    defer testing.allocator.free(newer);
    try testing.expectEqualStrings("b: two sneaky\n", newer);
}

test "server: unknown routes get 404 instead of hanging" {
    var ts: TestServer = undefined;
    try ts.start();
    defer ts.stop();

    const status, const body = try ts.fetch(.GET, "/foo", null);
    defer testing.allocator.free(body);
    try testing.expectEqual(std.http.Status.not_found, status);
}

test "server: bad since= gets 400" {
    var ts: TestServer = undefined;
    try ts.start();
    defer ts.stop();

    const status, const body = try ts.fetch(.GET, "/messages?since=oops", null);
    defer testing.allocator.free(body);
    try testing.expectEqual(std.http.Status.bad_request, status);
}

test "server: empty and oversized messages are rejected and not saved" {
    var ts: TestServer = undefined;
    try ts.start();
    defer ts.stop();

    {
        const status, const body = try ts.fetch(.POST, "/send", "  \n ");
        defer testing.allocator.free(body);
        try testing.expectEqual(std.http.Status.bad_request, status);
    }
    {
        const huge: [max_message_len + 1]u8 = @splat('x');
        const status, const body = try ts.fetch(.POST, "/send", &huge);
        defer testing.allocator.free(body);
        try testing.expectEqual(std.http.Status.payload_too_large, status);
    }

    _, const all = try ts.fetch(.GET, "/messages", null);
    defer testing.allocator.free(all);
    try testing.expectEqualStrings("", all);
}

test "server: handles Expect: 100-continue (curl sends it for bodies over 1KB)" {
    var ts: TestServer = undefined;
    try ts.start();
    defer ts.stop();
    const io = testing.io;

    const address = try std.Io.net.IpAddress.parse("127.0.0.1", ts.listener.socket.address.getPort());
    const stream = try address.connect(io, .{ .mode = .stream });
    defer stream.close(io);

    var write_buf: [256]u8 = undefined;
    var writer = stream.writer(io, &write_buf);
    try writer.interface.writeAll("POST /send HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\n" ++
        "Expect: 100-continue\r\nConnection: close\r\n\r\nhello");
    try writer.interface.flush();

    var read_buf: [1024]u8 = undefined;
    var reader = stream.reader(io, &read_buf);
    const response = try reader.interface.allocRemaining(testing.allocator, .limited(4096));
    defer testing.allocator.free(response);
    try testing.expect(std.mem.find(u8, response, "200 OK") != null);
}

test "parseRoute matches send and messages" {
    try testing.expectEqual(Route.send, parseRoute(.POST, "/send"));
    try testing.expectEqual(Route{ .messages = 0 }, parseRoute(.GET, "/messages"));
    try testing.expectEqual(Route{ .messages = 42 }, parseRoute(.GET, "/messages?since=42"));
}

test "parseRoute rejects unknown routes and bad offsets" {
    try testing.expectEqual(Route.not_found, parseRoute(.GET, "/foo"));
    try testing.expectEqual(Route.not_found, parseRoute(.GET, "/send"));
    try testing.expectEqual(Route.not_found, parseRoute(.POST, "/messages"));
    try testing.expectEqual(Route.bad_request, parseRoute(.GET, "/messages?since=abc"));
    try testing.expectEqual(Route.bad_request, parseRoute(.GET, "/messages?other=1"));
}

test "cleanMessage flattens newlines and trims" {
    var buf = "  hi\r\nthere\n ".*;
    try testing.expectEqualStrings("hi  there", cleanMessage(&buf));
}

test "ChatLog returns only messages after the offset" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    var log = try ChatLog.open(testing.allocator, testing.io, tmp.dir, "log.txt");
    defer log.deinit(testing.io);

    const empty = try log.readSince(testing.io, testing.allocator, 0, 1024);
    defer testing.allocator.free(empty.text);
    try testing.expectEqualStrings("", empty.text);
    try testing.expectEqual(0, empty.next);

    try log.append(testing.io, "a: one");
    const first = try log.readSince(testing.io, testing.allocator, 0, 1024);
    defer testing.allocator.free(first.text);
    try testing.expectEqualStrings("a: one\n", first.text);
    try testing.expectEqual(7, first.next);

    try log.append(testing.io, "b: two");
    const rest = try log.readSince(testing.io, testing.allocator, first.next, 1024);
    defer testing.allocator.free(rest.text);
    try testing.expectEqualStrings("b: two\n", rest.text);
    try testing.expectEqual(14, rest.next);
}

test "ChatLog sends everything when the offset is past the end" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    var log = try ChatLog.open(testing.allocator, testing.io, tmp.dir, "log.txt");
    defer log.deinit(testing.io);
    try log.append(testing.io, "a: one");

    // server restarted with a shorter log than the client remembers
    const all = try log.readSince(testing.io, testing.allocator, 9999, 1024);
    defer testing.allocator.free(all.text);
    try testing.expectEqualStrings("a: one\n", all.text);
    // so the client starts counting from here again instead of from 9999
    try testing.expectEqual(7, all.next);
}

test "ChatLog readSince stops at a whole line within the limit" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    var log = try ChatLog.open(testing.allocator, testing.io, tmp.dir, "log.txt");
    defer log.deinit(testing.io);
    try log.append(testing.io, "aaaa");
    try log.append(testing.io, "bbbb");

    const chunk = try log.readSince(testing.io, testing.allocator, 0, 7);
    defer testing.allocator.free(chunk.text);
    try testing.expectEqualStrings("aaaa\n", chunk.text);
    try testing.expectEqual(5, chunk.next);
}

test "ChatLog keeps old messages after reopening and does not overwrite them" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    {
        var log = try ChatLog.open(testing.allocator, testing.io, tmp.dir, "log.txt");
        defer log.deinit(testing.io);
        try log.append(testing.io, "a: one");
    }

    var log = try ChatLog.open(testing.allocator, testing.io, tmp.dir, "log.txt");
    defer log.deinit(testing.io);
    try log.append(testing.io, "b: two");

    const all = try log.readSince(testing.io, testing.allocator, 0, 1024);
    defer testing.allocator.free(all.text);
    try testing.expectEqualStrings("a: one\nb: two\n", all.text);

    const on_disk = try tmp.dir.readFileAlloc(testing.io, "log.txt", testing.allocator, .limited(1024));
    defer testing.allocator.free(on_disk);
    try testing.expectEqualStrings("a: one\nb: two\n", on_disk);
}

fn appendMany(log: *ChatLog, io: std.Io) void {
    for (0..50) |_| log.append(io, "spam") catch unreachable;
}

test "ChatLog does not lose messages sent at the same time" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    var log = try ChatLog.open(testing.allocator, testing.io, tmp.dir, "log.txt");
    defer log.deinit(testing.io);

    var threads: [8]std.Thread = undefined;
    for (&threads) |*t| t.* = try std.Thread.spawn(.{}, appendMany, .{ &log, testing.io });
    for (threads) |t| t.join();

    const on_disk = try tmp.dir.readFileAlloc(testing.io, "log.txt", testing.allocator, .limited(64 * 1024));
    defer testing.allocator.free(on_disk);
    try testing.expectEqual(8 * 50, std.mem.count(u8, on_disk, "spam\n"));
}
