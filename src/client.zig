const std = @import("std");
const builtin = @import("builtin");

const Error = error{
    SendFailed,
    BadStatusNotOK,
};

pub fn send_message(userClient: *std.http.Client, hostName: std.Uri, message: []const u8, allocator: std.mem.Allocator) !void {
    var request = try userClient.request(.POST, hostName, .{ .keep_alive = false });
    defer request.deinit();

    var redirect_buf: [1024]u8 = undefined;
    var transfer_buf: [1024]u8 = undefined;

    const buf = try allocator.dupe(u8, message);
    defer allocator.free(buf);

    try request.sendBodyComplete(buf);

    var response = try request.receiveHead(&redirect_buf);
    std.debug.print("{any}\n", .{@backingInt(response.head.status)});

    const body = response.reader(&transfer_buf);

    _ = try body.discardRemaining();
    if (response.head.status != .ok) return Error.SendFailed;
}

pub fn get_message(userClient: *std.http.Client, hostName: std.Uri, allocator: std.mem.Allocator) ![]u8 {
    var request = try userClient.request(.GET, hostName, .{ .keep_alive = false });
    defer request.deinit();

    try request.sendBodiless();

    var redirect_buf: [1024]u8 = undefined;
    var response = try request.receiveHead(&redirect_buf);

    if (response.head.status != .ok) return Error.BadStatusNotOK;

    var transfer_buf: [1024]u8 = undefined;
    const body_reader = response.reader(&transfer_buf);

    return try body_reader.allocRemaining(allocator, .limited(1024 * 1024));
}
