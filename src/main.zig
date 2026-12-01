const std = @import("std");
const client = @import("client.zig");
const server = @import("server.zig");

const stdout = std.Io.File.stdout();
const stdin = std.Io.File.stdin();

const host: []const u8 = "http://0.0.0.0:8080/send";

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    try printInput("Are you the server or the client?\n", .{}, io);

    try printInput("1. Client\n", .{}, io);
    try printInput("2. Server\n", .{}, io);

    const input = try readUserInput(allocator, io);
    defer allocator.free(input);

    const trimmed_input = std.mem.trim(u8, input, "\t\n\r-");

    if (!(trimmed_input.len > 0)) {
        return error.InvalidInput;
    }

    switch (trimmed_input[0]) {
        '1' => try userClient(allocator, io),
        '2' => {
            try printInput("Enter HostName (e.g 0.0.0.0): ", .{}, io);
            const hostname = try readUserInput(allocator, io);
            defer allocator.free(hostname);

            try printInput("Enter Port (e.g 8080): ", .{}, io);
            const hostport = try readUserInput(allocator, io);
            defer allocator.free(hostport);

            const port = try std.fmt.parseInt(u16, hostport, 10);

            try userServer(hostname, port, allocator, io);
        },
        else => try printInput("Please pick a valid number!", .{}, io),
    }
}

pub fn userClient(allocator: std.mem.Allocator, io: std.Io) !void {
    const hostName = try std.Uri.parse(host);

    try printInput("Logged in as Client\n", .{}, io);

    try printInput("Initializing Client...\n", .{}, io);

    // initializing client heerer

    var clientInit: std.http.Client = .{
        .allocator = allocator,
        .io = io,
    };
    defer clientInit.deinit();

    while (true) {
        try printInput("\n> ", .{}, io);
        const userInput = try readUserInput(allocator, io);
        defer allocator.free(userInput);
        if (std.mem.eql(u8, userInput, "q")) {
            break;
        }

        try client.sendMessage(&clientInit, hostName, userInput, allocator);
    }
}

pub fn userServer(hostname: []const u8, port: u16, allocator: std.mem.Allocator, io: std.Io) !void {
    try printInput("Logged in as Server\n", .{}, io);

    const address = try std.Io.net.IpAddress.parse(hostname, port);
    std.debug.print("{any}\n", .{address});

    var sUser = try address.listen(io, .{});
    defer sUser.deinit(io);
    while (true) {
        const stream = try sUser.accept(io);
        const t = try std.Thread.spawn(.{ .allocator = allocator }, server.handleConnection, .{ stream, io, allocator });

        t.detach();
    }
}

pub fn readUserInput(allocator: std.mem.Allocator, io: std.Io) ![]u8 {
    var buf: [1024]u8 = undefined;

    var reader = stdin.reader(io, &buf);
    const line = try reader.interface.takeDelimiter('\n') orelse return error.EndOfStream;

    return try allocator.dupe(u8, line);
}

pub fn printInput(comptime input: []const u8, args: anytype, io: std.Io) !void {
    var buf: [1024]u8 = undefined;

    var writer = stdout.writer(io, &buf);
    const out = &writer.interface;

    try out.print(input, args);
    try out.flush();
}
