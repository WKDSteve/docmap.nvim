const std = @import("std");
const util = @import("util.zig");
const Box = @import("util.zig").Box;

const Widget = struct {
    fn grow(self: *Widget) void {
        self.shrink();
        @This().reset();
        helper();
    }
    fn shrink(self: *Widget) void {
        _ = self;
    }
    fn reset() void {}
};

pub fn run(w: *Widget) void {
    helper();
    util.up();
    Widget.reset();
    w.grow();
    Box.init();
    std.debug.print("x", .{});
    shrink();
}

fn helper() void {
    util.up();
}
