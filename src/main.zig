const std = @import("std");
const client = @import("client.zig");
const server = @import("server.zig");

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    // one reader for the whole program. making a new one per line threw away
    // whatever the old one had already buffered, so pasted/piped lines got lost
    var stdin_buf: [1024]u8 = undefined;
    var stdin = std.Io.File.stdin().readerStreaming(io, &stdin_buf);

    menu(&stdin.interface, allocator, io) catch |err| switch (err) {
        error.EndOfStream => {}, // ctrl-d
        else => |e| return e,
    };
}

fn menu(in: *std.Io.Reader, allocator: std.mem.Allocator, io: std.Io) !void {
    while (true) {
        try printInput("Are you the server or the client?\n", .{}, io);

        try printInput("1. Client\n", .{}, io);
        try printInput("2. Server\n", .{}, io);

        const input = try promptLine("> ", in, allocator, io);
        defer allocator.free(input);

        if (std.mem.eql(u8, input, "1")) {
            try userClient(in, allocator, io);
        } else if (std.mem.eql(u8, input, "2")) {
            try userServer(in, allocator, io);
        } else {
            try printInput("Please pick a valid number!\n", .{}, io);
        }
    }
}

pub fn userClient(in: *std.Io.Reader, allocator: std.mem.Allocator, io: std.Io) !void {
    const serverIP = try promptLine("Enter Server IP (e.g 127.0.0.1): ", in, allocator, io);
    defer allocator.free(serverIP);

    const port = try promptPort("Enter Server Port (e.g 8080): ", in, allocator, io);

    const name = try promptLine("Enter your name: ", in, allocator, io);
    defer allocator.free(name);

    const baseUrl = try std.fmt.allocPrint(allocator, "http://{s}:{d}", .{ serverIP, port });
    defer allocator.free(baseUrl);
    _ = std.Uri.parse(baseUrl) catch {
        try printInput("{s} is not a valid server address\n", .{serverIP}, io);
        return;
    };

    try printInput("Chatting on {s} as {s}. Type a message and press enter, q to quit.\n", .{ baseUrl, name }, io);

    var clientInit: std.http.Client = .{
        .allocator = allocator,
        .io = io,
    };
    defer clientInit.deinit();

    // new messages get printed in the background while we wait for you to type
    var poller = try io.concurrent(pollMessages, .{ baseUrl, allocator, io });
    defer poller.cancel(io) catch {};

    while (true) {
        try printInput("> ", .{}, io);
        const userInput = readUserInput(allocator, in) catch |err| switch (err) {
            error.LineTooLong => {
                try printInput("Message too long\n", .{}, io);
                continue;
            },
            else => |e| return e,
        };
        defer allocator.free(userInput);

        if (std.mem.eql(u8, userInput, "q")) break;
        if (userInput.len == 0) continue;

        const message = try std.fmt.allocPrint(allocator, "{s}: {s}", .{ name, userInput });
        defer allocator.free(message);
        if (message.len > server.max_message_len) {
            try printInput("Message too long (max {d} bytes)\n", .{server.max_message_len}, io);
            continue;
        }

        client.sendMessage(&clientInit, baseUrl, message, allocator) catch |err| {
            try printInput("Could not send ({s}), is the server up?\n", .{@errorName(err)}, io);
        };
    }
}

// runs until canceled: asks the server for anything new every second and prints it
fn pollMessages(baseUrl: []const u8, allocator: std.mem.Allocator, io: std.Io) std.Io.Cancelable!void {
    var clientInit: std.http.Client = .{
        .allocator = allocator,
        .io = io,
    };
    defer clientInit.deinit();

    var since: usize = 0;
    var server_down = false;

    while (true) {
        if (client.getMessages(&clientInit, baseUrl, since, allocator)) |messages| {
            defer allocator.free(messages.text);
            if (server_down) printInput("\rReconnected\n> ", .{}, io) catch {};
            server_down = false;

            if (messages.text.len > 0) {
                // \r goes back over the "> " prompt, then we draw it again after
                printInput("\r{s}> ", .{messages.text}, io) catch {};
            }
            since = messages.next;
        } else |err| {
            // only say it once, not every second
            if (!server_down) printInput("\rLost the server ({s}), retrying...\n> ", .{@errorName(err)}, io) catch {};
            server_down = true;
        }

        try io.sleep(.fromSeconds(1), .awake);
    }
}

pub fn userServer(in: *std.Io.Reader, allocator: std.mem.Allocator, io: std.Io) !void {
    const hostname = try promptLine("Enter HostName (e.g 0.0.0.0): ", in, allocator, io);
    defer allocator.free(hostname);

    const port = try promptPort("Enter Port (e.g 8080): ", in, allocator, io);

    const address = std.Io.net.IpAddress.parse(hostname, port) catch {
        try printInput("{s} is not a valid IP address\n", .{hostname}, io);
        return;
    };

    var log = try server.ChatLog.open(allocator, io, std.Io.Dir.cwd(), "log.txt");
    defer log.deinit(io);

    var sUser = address.listen(io, .{ .reuse_address = true }) catch |err| {
        try printInput("Could not listen on {f} ({s})\n", .{ address, @errorName(err) }, io);
        return;
    };
    defer sUser.deinit(io);

    try printInput("Logged in as Server, listening on {f}\n", .{address}, io);

    var chatServer: server.Server = .{ .log = &log, .allocator = allocator };
    try chatServer.serve(&sUser, io);
}

// asks until it gets a non-empty line. caller frees.
fn promptLine(comptime question: []const u8, in: *std.Io.Reader, allocator: std.mem.Allocator, io: std.Io) ![]u8 {
    while (true) {
        try printInput(question, .{}, io);
        const line = readUserInput(allocator, in) catch |err| switch (err) {
            error.LineTooLong => {
                try printInput("Too long, try again\n", .{}, io);
                continue;
            },
            else => |e| return e,
        };
        if (line.len > 0) return line;
        allocator.free(line);
    }
}

fn promptPort(comptime question: []const u8, in: *std.Io.Reader, allocator: std.mem.Allocator, io: std.Io) !u16 {
    while (true) {
        const text = try promptLine(question, in, allocator, io);
        defer allocator.free(text);
        if (parsePort(text)) |port| return port;
        try printInput("Port has to be a number from 1 to 65535\n", .{}, io);
    }
}

pub fn readUserInput(allocator: std.mem.Allocator, reader: *std.Io.Reader) ![]u8 {
    const line = reader.takeDelimiter('\n') catch |err| switch (err) {
        error.StreamTooLong => {
            // skip the rest of that line so the next read starts clean
            _ = try reader.discardDelimiterInclusive('\n');
            return error.LineTooLong;
        },
        else => |e| return e,
    } orelse return error.EndOfStream;

    return try allocator.dupe(u8, std.mem.trim(u8, line, " \t\r"));
}

pub fn parsePort(text: []const u8) ?u16 {
    const port = std.fmt.parseInt(u16, std.mem.trim(u8, text, " \t"), 10) catch return null;
    if (port == 0) return null;
    return port;
}

// the background poller prints too, so only one of us writes at a time
var stdout_mutex: std.Io.Mutex = .init;

pub fn printInput(comptime input: []const u8, args: anytype, io: std.Io) !void {
    stdout_mutex.lockUncancelable(io);
    defer stdout_mutex.unlock(io);

    var buf: [1024]u8 = undefined;
    const stdout = std.Io.File.stdout();

    var writer = stdout.writerStreaming(io, &buf);
    const out = &writer.interface;

    try out.print(input, args);
    try out.flush();
}

test {
    _ = server;
    _ = client;
}

const testing = std.testing;

test "readUserInput reads one line at a time from the same reader" {
    var reader: std.Io.Reader = .fixed("2\n127.0.0.1\r\n8080\n");
    for ([_][]const u8{ "2", "127.0.0.1", "8080" }) |expected| {
        const line = try readUserInput(testing.allocator, &reader);
        defer testing.allocator.free(line);
        try testing.expectEqualStrings(expected, line);
    }
    try testing.expectError(error.EndOfStream, readUserInput(testing.allocator, &reader));
}

test "readUserInput skips a line that is too long and keeps going" {
    const long: [40]u8 = @splat('x');
    var buf: [16]u8 = undefined;
    var source: std.Io.Reader = .fixed(long ++ "\nok\n");
    var limited = source.limited(.unlimited, &buf);

    try testing.expectError(error.LineTooLong, readUserInput(testing.allocator, &limited.interface));
    const line = try readUserInput(testing.allocator, &limited.interface);
    defer testing.allocator.free(line);
    try testing.expectEqualStrings("ok", line);
}

test "parsePort accepts real ports only" {
    try testing.expectEqual(@as(?u16, 8080), parsePort("8080"));
    try testing.expectEqual(@as(?u16, 8080), parsePort(" 8080 "));
    try testing.expectEqual(@as(?u16, null), parsePort("0"));
    try testing.expectEqual(@as(?u16, null), parsePort("70000"));
    try testing.expectEqual(@as(?u16, null), parsePort("abc"));
    try testing.expectEqual(@as(?u16, null), parsePort(""));
}
