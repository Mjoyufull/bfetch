const std = @import("std");

pub fn main(init: std.process.Init.Minimal) !void {
    var args = init.args.iterate();
    _ = args.next();
    const addend = try std.fmt.parseInt(u8, args.next().?, 10);
    const result = std.math.maxInt(u8) + addend;
    std.debug.assert(result == std.math.maxInt(u8));
}
