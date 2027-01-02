//! Saved bytes, read and written: integers little-endian, and a length or a
//! count before what it counts. What riverrun saves is in this form, and a
//! package that stands on riverrun can keep its own saves in it.
//!
//! A count is checked against a limit and against the bytes that are left
//! before it is given, so no memory is reserved for more than the bytes
//! could hold. The errors say what is wrong with the bytes, not with the
//! save: a format names its own.

const std = @import("std");
const aegis = @import("aegis");
const expect = @import("shakedown").expect;

pub const Reader = struct {
    bytes: []const u8,
    at: usize = 0,

    pub const Error = error{
        /// Fewer bytes are left than were asked for, or than a count needs.
        TooShort,
        /// A count over its limit.
        TooMany,
    };

    /// The bytes not read yet.
    pub fn left(r: *const Reader) usize {
        return r.bytes.len - r.at;
    }

    /// The next `n` bytes, borrowed from `bytes`.
    pub fn take(r: *Reader, n: usize) error{TooShort}![]const u8 {
        if (n > r.left()) return error.TooShort;
        defer r.at += n;
        return r.bytes[r.at..][0..n];
    }

    /// An integer of whole bytes.
    pub fn int(r: *Reader, comptime T: type) error{TooShort}!T {
        return std.mem.readInt(T, (try r.take(@sizeOf(T)))[0..@sizeOf(T)], .little);
    }

    /// A count of records of at least `each` bytes, above zero: at most `max`, and no more than the bytes left hold.
    pub fn count(r: *Reader, comptime T: type, max: usize, each: usize) Error!usize {
        const n = try r.int(T);
        if (n > max) return error.TooMany;
        if (n > r.left() / each) return error.TooShort;
        return n;
    }

    /// Bytes after their length, which is at most `max`; borrowed from `bytes`.
    pub fn text(r: *Reader, comptime T: type, max: usize) Error![]const u8 {
        return r.take(try r.count(T, max, 1));
    }
};

pub const Writer = struct {
    out: *std.Io.Writer,

    pub fn bytes(w: Writer, b: []const u8) std.Io.Writer.Error!void {
        try w.out.writeAll(b);
    }

    /// An integer of whole bytes.
    pub fn int(w: Writer, comptime T: type, v: T) std.Io.Writer.Error!void {
        try w.out.writeInt(T, v, .little);
    }

    /// A count, which its type must hold.
    pub fn count(w: Writer, comptime T: type, n: usize) std.Io.Writer.Error!void {
        aegis.assert.invariant(n <= std.math.maxInt(T), "a saved count fits the integer it is saved as");
        try w.int(T, @intCast(n)); // safe: asserted above
    }

    /// Bytes after their length, which its type must hold.
    pub fn text(w: Writer, comptime T: type, s: []const u8) std.Io.Writer.Error!void {
        try w.count(T, s.len);
        try w.bytes(s);
    }
};

test "what is written is read again, to the last byte" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const w: Writer = .{ .out = &out.writer };
    try w.int(u16, 0x1234);
    try w.int(i64, -2);
    try w.text(u16, "Iris");
    try w.count(u8, 2);
    try w.bytes("ab");
    try std.testing.expectEqualStrings("\x34\x12" ++ "\xfe\xff\xff\xff\xff\xff\xff\xff" ++ "\x04\x00Iris" ++ "\x02ab", out.written());
    var r: Reader = .{ .bytes = out.written() };
    try expect.equal(@as(u16, 0x1234), try r.int(u16));
    try expect.equal(@as(i64, -2), try r.int(i64));
    try std.testing.expectEqualStrings("Iris", try r.text(u16, 4));
    const n = try r.count(u8, 2, 1);
    try std.testing.expectEqualStrings("ab", try r.take(n));
    try expect.equal(@as(usize, 0), r.left());
    try expect.failure(error.TooShort, r.int(u8));
}

test "a count is held to its limit, then to the bytes that are left" {
    const bytes = "\x03\x00" ++ "abcde";
    var over: Reader = .{ .bytes = bytes };
    try expect.failure(error.TooMany, over.count(u16, 2, 1));
    var short: Reader = .{ .bytes = bytes };
    try expect.failure(error.TooShort, short.count(u16, 3, 2));
    var fits: Reader = .{ .bytes = bytes };
    try expect.equal(@as(usize, 3), try fits.count(u16, 3, 1));
    var most: Reader = .{ .bytes = "\xff\xff\xff\xff" ++ "abcd" };
    try expect.failure(error.TooShort, most.count(u32, std.math.maxInt(u32), 2));
}

test "a text is refused over its limit, and cut short" {
    var over: Reader = .{ .bytes = "\x03\x00abc" };
    try expect.failure(error.TooMany, over.text(u16, 2));
    var short: Reader = .{ .bytes = "\x03\x00ab" };
    try expect.failure(error.TooShort, short.text(u16, 3));
}
