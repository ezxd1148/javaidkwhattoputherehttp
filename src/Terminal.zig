const std = @import("std");
const builtin = @import("builtin");

const Error = error{
    EndOfStream,
};

pub const Terminal = struct {
    allocator: std.mem.Allocator,
    reader: *std.Io.Reader,
    writer: *std.Io.Writer,

    pub fn read_line(self: *Terminal) ![]u8 {
        const line = try self.reader.takeDelimiter('\n') orelse
            return Error.EndOfStream;

        return self.allocator.dupe(u8, std.mem.trim(u8, line, " \t\r"));
    }

    pub fn print(self: *Terminal, comptime fmt: []const u8, args: anytype) !void {
        try self.writer.print(fmt, args);
        try self.writer.flush();
    }
};
