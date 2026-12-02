const std = @import("std");

// baseUrl is "http://<ip>:<port>"
pub fn sendMessage(userClient: *std.http.Client, baseUrl: []const u8, message: []const u8, allocator: std.mem.Allocator) !void {
    const uri_str = try std.fmt.allocPrint(allocator, "{s}/send", .{baseUrl});
    defer allocator.free(uri_str);
    const uri = try std.Uri.parse(uri_str);

    var request = try userClient.request(.POST, uri, .{ .keep_alive = false });
    defer request.deinit();

    var redirect_buf: [1024]u8 = undefined;
    var transfer_buf: [1024]u8 = undefined;

    // sendBodyComplete wants a mutable slice
    const buf = try allocator.dupe(u8, message);
    defer allocator.free(buf);

    try request.sendBodyComplete(buf);

    var response = try request.receiveHead(&redirect_buf);
    const status = response.head.status;

    const body = response.reader(&transfer_buf);
    _ = try body.discardRemaining();
    if (status != .ok) return error.SendFailed;
}

pub const Messages = struct {
    text: []u8, // caller frees
    next: usize, // pass this as `since` next time
};

// everything the server has after byte `since`
pub fn getMessages(userClient: *std.http.Client, baseUrl: []const u8, since: usize, allocator: std.mem.Allocator) !Messages {
    const uri_str = try std.fmt.allocPrint(allocator, "{s}/messages?since={d}", .{ baseUrl, since });
    defer allocator.free(uri_str);
    const uri = try std.Uri.parse(uri_str);

    var request = try userClient.request(.GET, uri, .{ .keep_alive = false });
    defer request.deinit();

    try request.sendBodiless();

    var redirect_buf: [1024]u8 = undefined;
    var response = try request.receiveHead(&redirect_buf);

    if (response.head.status != .ok) return error.BadStatusNotOK;

    // read the header before response.reader(), which invalidates head's strings
    var next: ?usize = null;
    var headers = response.head.iterateHeaders();
    while (headers.next()) |header| {
        if (std.ascii.eqlIgnoreCase(header.name, "x-next-since")) {
            next = std.fmt.parseInt(usize, header.value, 10) catch null;
        }
    }

    var transfer_buf: [1024]u8 = undefined;
    const body_reader = response.reader(&transfer_buf);
    const text = try body_reader.allocRemaining(allocator, .limited(1024 * 1024));

    return .{ .text = text, .next = next orelse since + text.len };
}

const testing = std.testing;
const server = @import("server.zig");

test "client: sent message shows up in getMessages" {
    var ts: server.TestServer = undefined;
    try ts.start();
    defer ts.stop();

    var http_client: std.http.Client = .{ .allocator = testing.allocator, .io = testing.io };
    defer http_client.deinit();
    const base = ts.url("");

    try sendMessage(&http_client, base, "alice: hi", testing.allocator);
    const all = try getMessages(&http_client, base, 0, testing.allocator);
    defer testing.allocator.free(all.text);
    try testing.expectEqualStrings("alice: hi\n", all.text);

    try sendMessage(&http_client, base, "bob: yo", testing.allocator);
    const newer = try getMessages(&http_client, base, all.next, testing.allocator);
    defer testing.allocator.free(newer.text);
    try testing.expectEqualStrings("bob: yo\n", newer.text);
}

test "client: server tells us where to continue when we are ahead of its log" {
    var ts: server.TestServer = undefined;
    try ts.start();
    defer ts.stop();

    var http_client: std.http.Client = .{ .allocator = testing.allocator, .io = testing.io };
    defer http_client.deinit();
    const base = ts.url("");

    try sendMessage(&http_client, base, "alice: hi", testing.allocator);

    // e.g. log.txt was deleted and the server restarted while we were connected
    const got = try getMessages(&http_client, base, 9999, testing.allocator);
    defer testing.allocator.free(got.text);
    try testing.expectEqualStrings("alice: hi\n", got.text);
    try testing.expectEqual(10, got.next);
}

test "client: rejected message is an error, not a crash" {
    var ts: server.TestServer = undefined;
    try ts.start();
    defer ts.stop();

    var http_client: std.http.Client = .{ .allocator = testing.allocator, .io = testing.io };
    defer http_client.deinit();

    try testing.expectError(error.SendFailed, sendMessage(&http_client, ts.url(""), "   ", testing.allocator));
}
