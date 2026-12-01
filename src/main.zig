const std = @import("std");
const client = @import("client.zig");
const server = @import("server.zig");

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    while (true) {
        try printInput("Are you the server or the client?\n", .{}, io);

        try printInput("1. Client\n", .{}, io);
        try printInput("2. Server\n", .{}, io);

        const input = try readUserInput(allocator, io);
        defer allocator.free(input);

        const trimmed_input = std.mem.trim(u8, input, "\t\n\r");

        if (trimmed_input.len == 0) {
            return error.InvalidInput;
        }

        switch (trimmed_input[0]) {
            '1' => {
                try printInput("Enter Server IP (e.g 127.0.0.1): ", .{}, io);
                const serverIP = try readUserInput(allocator, io);
                defer allocator.free(serverIP);

                try printInput("Enter Server Port (e.g 8080): ", .{}, io);
                const serverPort = try readUserInput(allocator, io);
                defer allocator.free(serverPort);

                const port = try std.fmt.parseInt(u16, serverPort, 10);

                try printInput("Enter Method (0 = POST, 1 = GET): ", .{}, io);
                const methodServer = try readUserInput(allocator, io);
                defer allocator.free(methodServer);

                const route: Route = switch (methodServer[0]) {
                    '0' => .send,
                    '1' => .messages,
                    else => {
                        try printInput("InvalidMethod\n", .{}, io);
                        return;
                    },
                };

                try userClient(serverIP, port, route, allocator, io);
            },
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
}

const Route = enum { send, messages };

pub fn userClient(hostUri: []const u8, hostPort: u16, route: Route, allocator: std.mem.Allocator, io: std.Io) !void {
    const path: []const u8 = switch (route) {
        .send => "send",
        .messages => "messages",
    };

    const uri_str = try std.fmt.allocPrint(allocator, "http://{s}:{d}/{s}", .{ hostUri, hostPort, path });
    defer allocator.free(uri_str);
    const uri = try std.Uri.parse(uri_str);

    std.debug.print("{s}\n", .{uri_str});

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

        if (std.mem.eql(u8, path, "send")) {
            try client.sendMessage(&clientInit, uri, userInput, allocator);
        } else if (std.mem.eql(u8, path, "messages")) {
            const response = try client.getMessage(&clientInit, uri, allocator);
            try printInput("{s}\n", .{response}, io);
        }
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
    const stdin = std.Io.File.stdin();

    var reader = stdin.reader(io, &buf);
    const line = try reader.interface.takeDelimiter('\n') orelse return error.EndOfStream;
    const trimmed_line = std.mem.trim(u8, line, "\r");

    return try allocator.dupe(u8, trimmed_line);
}

pub fn printInput(comptime input: []const u8, args: anytype, io: std.Io) !void {
    var buf: [1024]u8 = undefined;
    const stdout = std.Io.File.stdout();

    var writer = stdout.writer(io, &buf);
    const out = &writer.interface;

    try out.print(input, args);
    try out.flush();
}
