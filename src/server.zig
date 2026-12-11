const std = @import("std");
const builtin = @import("builtin");

const max_message_bytes: u64 = 64 * 1024;
const max_log_bytes: u64 = 4 * 1024 * 1024;

var log_mutex: std.Io.Mutex = .init;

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

            try append_message(message, io);

            try request.respond("OK\n", .{ .status = .ok });
        } else if (std.mem.eql(u8, target, "/messages")) {
            if (method != .GET) {
                try request.respond("Method not allowed!\n", .{ .status = .method_not_allowed });
                continue;
            }

            const messages = try fetch_messages(io, allocator);
            defer allocator.free(messages);

            try request.respond(messages, .{ .status = .ok });
        } else {
            try request.respond("Not Found\n", .{ .status = .not_found });
        }
    }
}

pub fn fetch_messages(io: std.Io, allocator: std.mem.Allocator) ![]u8 {
    try log_mutex.lock(io);
    defer log_mutex.unlock(io);

    const file = std.Io.Dir.cwd().openFile(io, "log.txt", .{ .mode = .read_only }) catch |err| switch (err) {
        error.FileNotFound => return try allocator.dupe(u8, ""),
        else => return err,
    };
    defer file.close(io);

    var read_buffer: [4096]u8 = undefined;
    var reader = file.reader(io, &read_buffer);

    return reader.interface.allocRemaining(allocator, .limited(max_log_bytes));
}

pub fn append_message(message: []const u8, io: std.Io) !void {
    try log_mutex.lock(io);
    defer log_mutex.unlock(io);

    const file = try std.Io.Dir.cwd().createFile(io, "log.txt", .{ .truncate = false });
    defer file.close(io);

    var write_buffer: [4096]u8 = undefined;
    var writer = file.writer(io, &write_buffer);

    try writer.seekTo(try file.length(io));

    try writer.interface.writeAll(message);
    try writer.interface.writeByte('\n');
    try writer.interface.flush();
}
