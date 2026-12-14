const std = @import("std");

pub fn main(init: std.process.Init.Minimal) !void {
    var args = init.args.iterate();
    _ = args.next();
    const offset = try std.fmt.parseInt(usize, args.next().?, 10);
    const cells = [_]u8{42};
    std.debug.assert(cells[offset] == 42);
}
