//! The pointers a C host gives, read: the one place the boundary goes from
//! what the host says to what Zig can check. A null where something is
//! promised is an error; that a pointer has the bytes its length says is the
//! host's word, which nothing can check.

const std = @import("std");
const expect = @import("shakedown").expect;
const types = @import("types.zig");

pub const Error = error{BadArgument};

/// The `len` items at `ptr`, which may be null only where there are none.
pub fn slice(comptime T: type, ptr: ?[*]const T, len: usize) Error![]const T {
    if (len == 0) return &.{};
    const p = ptr orelse return error.BadArgument;
    if (len > std.math.maxInt(isize) / @sizeOf(T)) return error.BadArgument;
    return p[0..len];
}

/// The bytes of a text.
pub fn text(t: types.Text) Error![]const u8 {
    return slice(u8, t.ptr, t.len);
}

/// The host's allocator as Zig's: a block is given, given back, and never resized in place. One given at another
/// alignment than asked is given back, and is no memory.
pub const Given = struct {
    c: types.Allocator,

    pub fn init(c: types.Allocator) Error!Given {
        if (c.allocate == null or c.release == null) return error.BadArgument;
        return .{ .c = c };
    }

    /// `g` outlives it, where it stands.
    pub fn allocator(g: *Given) std.mem.Allocator {
        return .{ .ptr = g, .vtable = &.{
            .alloc = alloc,
            .resize = std.mem.Allocator.noResize,
            .remap = std.mem.Allocator.noRemap,
            .free = free,
        } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, _: usize) ?[*]u8 {
        const g: *Given = @ptrCast(@alignCast(ctx)); // safe: made by `allocator` from a *Given
        const p = g.c.allocate.?(g.c.user, len, alignment.toByteUnits()) orelse return null;
        if (!alignment.check(@intFromPtr(p))) {
            g.c.release.?(g.c.user, p, len, alignment.toByteUnits());
            return null;
        }
        return @ptrCast(p); // safe: the host gave `len` bytes there
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, _: usize) void {
        const g: *Given = @ptrCast(@alignCast(ctx)); // safe: made by `allocator` from a *Given
        g.c.release.?(g.c.user, memory.ptr, memory.len, alignment.toByteUnits());
    }
};

test "nothing is read of a null, nor of more than memory holds" {
    try expect.equal(@as(usize, 0), (try slice(u8, null, 0)).len);
    try expect.failure(error.BadArgument, slice(u8, null, 1));
    const one = [_]u32{7};
    try expect.equal(@as(u32, 7), (try slice(u32, &one, 1))[0]);
    try expect.failure(error.BadArgument, slice(u32, &one, std.math.maxInt(usize)));
    try std.testing.expectEqualStrings("met", try text(.of("met")));
}

test "a host's block at another alignment than asked is given back" {
    const Host = struct {
        block: [64]u8 align(16) = undefined,
        off: usize = 0,
        back: usize = 0,

        fn allocate(user: ?*anyopaque, _: usize, _: usize) callconv(.c) ?*anyopaque {
            const h: *@This() = @ptrCast(@alignCast(user)); // safe: the test's own
            return &h.block[h.off];
        }

        fn release(user: ?*anyopaque, _: ?*anyopaque, _: usize, _: usize) callconv(.c) void {
            const h: *@This() = @ptrCast(@alignCast(user)); // safe: the test's own
            h.back += 1;
        }
    };
    var h: Host = .{};
    var given: Given = try .init(.{ .user = &h, .allocate = Host.allocate, .release = Host.release });
    const gpa = given.allocator();
    gpa.free(try gpa.alloc(u64, 2));
    try expect.equal(@as(usize, 1), h.back);
    h.off = 1;
    try expect.failure(error.OutOfMemory, gpa.alloc(u64, 2));
    try expect.equal(@as(usize, 2), h.back);
    try expect.failure(error.BadArgument, Given.init(.{ .allocate = Host.allocate }));
}
