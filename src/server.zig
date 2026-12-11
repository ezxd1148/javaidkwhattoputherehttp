const std = @import("std");
const builtin = @import("builtin");

const max_message_bytes: u64 = 64 * 1024;
const max_log_bytes: u64 = 4 * 1024 * 1024;

var log_mutex: std.Io.Mutex = .{};

pub fn handleConnection(stream: std.Io.net.Stream, io: std.Io, allocator: std.mem.Allocator) !void {
    defer stream.close(io);

    var read_buffer: [4096]u8 = undefined;
    var write_buffer: [4096]u8 = undefined;
    var body_buffer: [4096]u8 = undefined;

    var reader = stream.reader(io, &read_buffer);
    var writer = stream.writer(io, &write_buffer);

    var http_server = std.http.Server.init(&reader.interface, &writer.interface);

    while (true) {
        var request = http_server.receiveHead() catch |err| switch (err) {
            error.HttpConnectionClosing => break, //client hung up
            else => {
                std.debug.print("HTTP Receive error: {any}\n", .{err});
                break;
            },
        };

        const method = request.head.method;
        const target = request.head.target;

        if (std.mem.eql(u8, target, "/send")) {
            if (method != .POST) {
                try request.respond("Method not allowed\n", .{ .status = .method_not_allowed });
                continue;
            }

            const body_reader = try request.readerExpectContinue(&body_buffer);

            const message = body_reader.allocRemaining(allocator, .limited(max_message_bytes)) catch |err| switch (err) {
                error.StreamTooLong => {
                    try request.respond("Message too large!\n", .{ .status = .payload_too_large, .keep_alive = false });
                    return;
                },
                else => return err,
            };

            defer allocator.free(message);

            try append_message(message, io, allocator);

            try request.respond("OK\n", .{ .status = .ok });
        } else if (std.mem.eql(u8, target, "/messages")) {
            if (method != .GET) {
                try request.respond("Method not allowed!\n", .{ .status = .method_not_allowed });
                continue;
            }

            const messages = try fetchTexts(io, allocator);
            defer allocator.free(messages);

            try request.respond(messages, .{ .status = .ok });
        } else {
            try request.respond("Not Found\n", .{ .status = .not_found });
        }
    }
}

pub fn fetchTexts(io: std.Io, allocator: std.mem.Allocator) ![]u8 {
    const cwd = std.Io.Dir.cwd();
    const path = try cwd.openDir(io, ".", .{});

    const log_file = try path.openFile(io, "log.txt", .{ .mode = .read_only });

    var read_buf: [1024]u8 = undefined;
    var buf: [1024]u8 = undefined;

    var reader = log_file.reader(io, &read_buf);

    const n = try reader.interface.readSliceShort(&buf);

    return allocator.dupe(u8, buf[0..n]);
}

pub fn append_message(messages: []const u8, io: std.Io, allocator: std.mem.Allocator) !void {
    const cwd = std.Io.Dir.cwd();
    const path = try cwd.openDir(io, ".", .{ .iterate = true });
    defer path.close(io);
    //var iterate = std.Io.Dir.Iterator.init(cwd, .reading);
    var iterate = path.iterate();

    var write_buf: [1024]u8 = undefined;
    //var read_buf: [1024]u8 = undefined;

    var found_file: bool = false;
    var open_file: std.Io.File = undefined;

    // check if the file is present (log.txt)
    while (iterate.reader.state != .finished and found_file != true) {
        const current_file = try iterate.next(io) orelse continue;
        if (std.mem.eql(u8, current_file.name, "log.txt")) {
            found_file = true;
        }
    }

    if (found_file == true) {
        open_file = try std.Io.Dir.openFile(path, io, "log.txt", .{ .mode = .read_write });
    } else {
        open_file = try std.Io.Dir.createFile(path, io, "log.txt", .{});
    }

    var writer = open_file.writer(io, &write_buf);
    try writer.seekTo(try open_file.length(io)); // move writer cursor to the end length of log.txt

    defer writer.file.close(io);
    const txt_buf = try allocator.dupe(u8, messages);
    defer allocator.free(txt_buf);

    const n = try writer.interface.write(txt_buf);
    try writer.interface.writeByte('\n');
    try writer.interface.flush();
    std.debug.print("Message {s} sent, with byte {d}\n", .{ txt_buf, n });
}
