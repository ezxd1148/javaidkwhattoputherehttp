const std = @import("std");
const client = @import("client.zig");
const server = @import("server.zig");

const stdout = std.Io.File.stdout();
const stdin = std.Io.File.stdin();

var io: std.Io = undefined;
var allocator: std.mem.Allocator = undefined;

const host: []const u8 = "http://0.0.0.0:8080/send";
var hostName: std.Uri = undefined;

pub fn main(init: std.process.Init) !void {
    allocator = init.gpa;
    io = init.io;

    try printInput("Are you the server or the client?\n", .{});

    try printInput("1. Client\n", .{});
    try printInput("2. Server\n", .{});

    const input = try readUserInput();
    defer allocator.free(input);

    const trimmed_input = std.mem.trim(u8, input, "\t\n\r-");

    if (!(trimmed_input.len > 0)) {
        return error.InvalidInput;
    }

    switch (trimmed_input[0]) {
        '1' => try userClient(),
        '2' => try userServer(),
        else => try printInput("Please pick a valid number!", .{}),
    }
}

pub fn userClient() !void {
    hostName = try std.Uri.parse(host);
    try printInput("Logged in as Client\n", .{});

    try printInput("Initializing Client...\n", .{});

    // initializing client heerer

    var clientInit: std.http.Client = .{
        .allocator = allocator,
        .io = io,
    };
    defer clientInit.deinit();

    while (true) {
        try printInput("\n> ", .{});
        const userInput = try readUserInput();
        defer allocator.free(userInput);
        if (std.mem.eql(u8, userInput, "q")) {
            break;
        }

        try client.sendMessage(&clientInit, hostName, userInput, allocator);
    }
}

pub fn userServer() !void {
    try printInput("Logged in as Server\n", .{});

    const hostname: []const u8 = "0.0.0.0";
    const port: u16 = 8080;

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

pub fn readUserInput() ![]u8 {
    var buf: [1024]u8 = undefined;

    var reader = stdin.reader(io, &buf);
    const line = try reader.interface.takeDelimiter('\n') orelse return error.EndOfStream;

    return try allocator.dupe(u8, line);
}

pub fn printInput(comptime input: []const u8, args: anytype) !void {
    var buf: [1024]u8 = undefined;

    var writer = stdout.writer(io, &buf);
    const out = &writer.interface;

    try out.print(input, args);
    try out.flush();
}
