const std = @import("std");

pub fn handleConnection(stream: std.Io.net.Stream, io: std.Io, allocator: std.mem.Allocator) !void {
    defer stream.close(io);

    const read_buf = try allocator.alloc(u8, 1028);
    const write_buf = try allocator.alloc(u8, 1028);
    const body_buf = try allocator.alloc(u8, 1028);
    const msg_buf = try allocator.alloc(u8, 1028);
    defer allocator.free(read_buf);
    defer allocator.free(write_buf);
    defer allocator.free(body_buf);
    defer allocator.free(msg_buf);

    var reader = stream.reader(io, read_buf);
    var writer = stream.writer(io, write_buf);

    var serverInit = std.http.Server.init(&reader.interface, &writer.interface);

    while (true) {
        var request = serverInit.receiveHead() catch |err| switch (err) {
            error.HttpConnectionClosing => break, //client hung up
            else => {
                std.debug.print("{any}\n", .{err});
                break;
            },
        };

        if (request.head.method == .POST and (std.mem.eql(u8, request.head.target, "/send"))) {
            const n_reader = request.readerExpectNone(body_buf);
            const n = try n_reader.readSliceShort(msg_buf);
            std.debug.print("{s}\n", .{msg_buf[0..n]});
            try saveFile(msg_buf[0..n], io, allocator);
            _ = try request.respond("OK\n", .{ .status = .ok });
        }

        if (request.head.method == .GET and (std.mem.eql(u8, request.head.target, "/messages"))) {
            const messages = try fetchTexts(io, allocator);
            try request.respond(messages, .{ .status = .ok });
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

pub fn saveFile(messages: []const u8, io: std.Io, allocator: std.mem.Allocator) !void {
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
