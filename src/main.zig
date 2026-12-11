const std = @import("std");
const client = @import("client.zig");
const server = @import("server.zig");
const main_terminal = @import("Terminal.zig");

// I am using tigerbeetle tiger style philosophy, refer to TigerStyle.md in TigerBeetle github

const Error = error{
    InvalidInput,
    InvalidMethod,
};

const Mode = enum {
    client,
    server,
};

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    var stdin_buf: [1024]u8 = undefined;
    var stdout_buf: [1024]u8 = undefined;

    var stdin_reader = std.Io.File.stdin().reader(io, &stdin_buf);
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buf);

    var terminal: main_terminal.Terminal = .{
        .allocator = allocator,
        .reader = &stdin_reader.interface,
        .writer = &stdout_writer.interface,
    };

    while (true) {
        try terminal.print("Are you the server or the client?\n" ++
            "1. Client\n" ++
            "2. Server\n", .{});

        const input = try terminal.read_line();
        defer terminal.allocator.free(input);

        if (std.mem.eql(u8, input, "q")) {
            try terminal.print("Quitting...\n", .{});
            break;
        }

        const mode: Mode = blk: {
            if (std.mem.eql(u8, input, "1")) {
                break :blk .client;
            }
            if (std.mem.eql(u8, input, "2")) {
                break :blk .server;
            }
            return Error.InvalidInput;
        };

        switch (mode) {
            .client => try configure_client(&terminal, allocator, io),
            .server => try configure_server(&terminal, allocator, io),
        }
    }
}

fn read_route(terminal: *main_terminal.Terminal) !Route {
    while (true) {
        try terminal.print("Enter Method (0 = POST, 1 = GET): ", .{});

        const input = try terminal.read_line();
        defer terminal.allocator.free(input);

        if (std.mem.eql(u8, input, "0")) {
            return .send;
        }
        if (std.mem.eql(u8, input, "1")) {
            return .messages;
        }

        try terminal.print("Invalid method, try again\n", .{});
        return Error.InvalidMethod;
    }
}

fn configure_client(terminal: *main_terminal.Terminal, allocator: std.mem.Allocator, io: std.Io) !void {
    try terminal.print("Enter Server IP (e.g 127.0.0.1): ", .{});

    const server_host = try terminal.read_line();
    defer terminal.allocator.free(server_host);

    try terminal.print("Enter Server Port (e.g 8080): ", .{});

    const server_port = try terminal.read_line();
    defer terminal.allocator.free(server_port);

    const port = try std.fmt.parseInt(u16, server_port, 10);

    const route = try read_route(terminal);

    try run_client(terminal, server_host, port, route, allocator, io);
}

fn configure_server(terminal: *main_terminal.Terminal, allocator: std.mem.Allocator, io: std.Io) !void {
    try terminal.print("Enter HostName (e.g 0.0.0.0): ", .{});
    const hostname = try terminal.read_line();
    defer terminal.allocator.free(hostname);

    try terminal.print("Enter Port (e.g 8080): ", .{});
    const hostport = try terminal.read_line();
    defer terminal.allocator.free(hostport);

    const port = try std.fmt.parseInt(u16, hostport, 10);

    try run_server(terminal, hostname, port, allocator, io);
}

const Route = enum { send, messages };

pub fn run_client(terminal: *main_terminal.Terminal, host: []const u8, port: u16, route: Route, allocator: std.mem.Allocator, io: std.Io) !void {
    const path: []const u8 = switch (route) {
        .send => "send",
        .messages => "messages",
    };

    const uri_str = try std.fmt.allocPrint(allocator, "http://{s}:{d}/{s}", .{ host, port, path });
    defer terminal.allocator.free(uri_str);

    const uri = try std.Uri.parse(uri_str);

    try terminal.print("Logged in as Client\n", .{});
    try terminal.print("Initializing Client...\n", .{});

    // initializing client heerer

    var http_client: std.http.Client = .{
        .allocator = allocator,
        .io = io,
    };
    defer http_client.deinit();

    while (true) {
        try terminal.print("\n> ", .{});

        const user_input = try terminal.read_line();
        defer terminal.allocator.free(user_input);

        if (std.mem.eql(u8, user_input, "q")) {
            break;
        }

        switch (route) {
            .send => {
                try client.send_message(&http_client, uri, user_input, allocator);
            },
            .messages => {
                const response = try client.get_message(&http_client, uri, allocator);
                try terminal.print("{s}\n", .{response});
            },
        }
    }
}

pub fn run_server(terminal: *main_terminal.Terminal, hostname: []const u8, port: u16, allocator: std.mem.Allocator, io: std.Io) !void {
    try terminal.print("Logged in as Server\n", .{});

    const address = try std.Io.net.IpAddress.parse(hostname, port);

    var listener = try address.listen(io, .{});
    defer listener.deinit(io);
    while (true) {
        const stream = try listener.accept(io);
        const t = try std.Thread.spawn(.{ .allocator = allocator }, server.handleConnection, .{ stream, io, allocator });

        t.detach();
    }
}
