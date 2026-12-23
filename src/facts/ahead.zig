//! The facts as effects not yet applied will leave them. riverrun emits a
//! run of effects together and the host applies them in order, so each is
//! worked out over what those before it leave: `[a = 1] [b = a]` sets both.
//! `Ahead` is a store over another: it takes each effect as it is worked
//! out, answers reads with what the effects taken leave, and never writes to
//! the store under it. What is written to it, rather than taken, can be
//! handed down with `commit`, so a caller that may fail midway keeps its own
//! writes back until nothing can.

const std = @import("std");
const expect = @import("shakedown").expect;
const value = @import("value.zig");
const store_ = @import("store.zig");
const Changes = @import("changes.zig").Changes;

const FactId = value.FactId;
const Value = value.Value;
const Key = value.Key;
const Store = store_.Store;
const SetError = store_.SetError;

pub const Ahead = struct {
    /// The store read where nothing here was written.
    under: Store,
    /// Holds what is written; texts written are borrowed, and outlive this.
    arena: std.mem.Allocator,
    /// By fact and key, in the order first written.
    written: std.array_hash_map.Auto(Place, Value) = .empty,

    const Place = struct { fact: FactId, key: ?Key };

    pub fn init(under: Store, arena: std.mem.Allocator) Ahead {
        return .{ .under = under, .arena = arena };
    }

    /// The facts as they will be. Its stamps are those of the store under it: nothing has changed there yet.
    pub fn store(a: *Ahead) Store {
        return .{ .ptr = a, .vtable = &vtable };
    }

    /// Takes `effect` as applied. One the host's store will refuse is met where the host applies it, and leaves the
    /// facts here as they were; an action's outcome is not known yet, so its fact is as it was too.
    pub fn take(a: *Ahead, effect: store_.Effect) error{OutOfMemory}!void {
        _ = store_.apply(a.store(), effect) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
    }

    /// Writes what was written here to the store under it, in the order first written.
    pub fn commit(a: *const Ahead) SetError!void {
        for (a.written.keys(), a.written.values()) |at, v| {
            if (at.key) |key| try a.under.setKey(at.fact, key, v) else try a.under.set(at.fact, v);
        }
    }

    // Held as the store under this one would hold it: an int past the fact's bounds is refused.
    fn put(a: *Ahead, at: Place, v: Value) SetError!void {
        if (v == .int) if (a.under.bounds(at.fact)) |b| if (!b.holds(v.int)) return error.OutOfBounds;
        return a.written.put(a.arena, at, v);
    }

    const vtable: Store.VTable = .{
        .get = struct {
            fn f(ptr: *anyopaque, fact: FactId) Value {
                const a = from(ptr);
                return a.written.get(.{ .fact = fact, .key = null }) orelse a.under.get(fact);
            }
        }.f,
        .set = struct {
            fn f(ptr: *anyopaque, fact: FactId, v: Value) SetError!void {
                return from(ptr).put(.{ .fact = fact, .key = null }, v);
            }
        }.f,
        .changes = struct {
            fn f(ptr: *anyopaque) *const Changes {
                return from(ptr).under.changes();
            }
        }.f,
        .getKey = struct {
            fn f(ptr: *anyopaque, fact: FactId, key: Key) Value {
                const a = from(ptr);
                return a.written.get(.{ .fact = fact, .key = key }) orelse a.under.getKey(fact, key);
            }
        }.f,
        .setKey = struct {
            fn f(ptr: *anyopaque, fact: FactId, key: Key, v: Value) SetError!void {
                return from(ptr).put(.{ .fact = fact, .key = key }, v);
            }
        }.f,
        .keyStamp = struct {
            fn f(ptr: *anyopaque, fact: FactId, key: Key) u64 {
                return from(ptr).under.keyStamp(fact, key);
            }
        }.f,
        .bounds = struct {
            fn f(ptr: *anyopaque, fact: FactId) ?value.Bounds {
                return from(ptr).under.bounds(fact);
            }
        }.f,
    };

    fn from(ptr: *anyopaque) *Ahead {
        return @ptrCast(@alignCast(ptr)); // safe: made by `store` from a *Ahead
    }
};

const testing = @import("testing.zig");
const Schema = @import("schema.zig").Schema;
const Memory = @import("memory.zig").Memory;

test "effects taken are read as applied, and the store under them is as it was" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var m: Memory = try .init(gpa, testing.schema);
    defer m.deinit();
    try m.set(testing.hour, .{ .int = 5 });
    var ahead: Ahead = .init(m.store(), arena.allocator());
    const s = ahead.store();
    try ahead.take(.{ .change = .{ .fact = testing.hour, .by = 2 } });
    try ahead.take(.{ .change = .{ .fact = testing.hour, .by = 2 } });
    try ahead.take(.{ .add = .{ .fact = testing.kept, .item = 1 } });
    try expect.equal(@as(i64, 9), s.get(testing.hour).int);
    try std.testing.expect(s.get(testing.kept).set_of.isSet(1));
    // a change no int holds is the host's to meet
    try ahead.take(.{ .change = .{ .fact = testing.hour, .by = std.math.maxInt(i64) } });
    try expect.equal(@as(i64, 9), s.get(testing.hour).int);
    try expect.equal(@as(i64, 5), m.get(testing.hour).int);
    try expect.equal(@as(usize, 0), m.get(testing.kept).set_of.count());
}

test "what was written ahead is handed down at once" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var m: Memory = try .init(gpa, testing.schema);
    defer m.deinit();
    var ahead: Ahead = .init(m.store(), arena.allocator());
    try ahead.store().set(testing.hour, .{ .int = 7 });
    try ahead.store().set(testing.met, .{ .boolean = true });
    try expect.equal(@as(u64, 0), m.changes.now());
    try ahead.commit();
    try expect.equal(@as(i64, 7), m.get(testing.hour).int);
    try std.testing.expect(m.get(testing.met).boolean);
}

test "an int set past its bounds, which the store under it refuses, leaves the fact as it was" {
    const gpa = std.testing.allocator;
    const scope: value.ScopeId = .fromRaw(0);
    const bounds: value.Bounds = .{ .min = 0, .max = 10 };
    const schema: Schema = .{ .scopes = &.{"life"}, .facts = &.{
        .{ .name = "honor", .scope = scope, .kind = .int, .bounds = bounds },
        .{ .name = "opinion", .scope = scope, .kind = .int, .bounds = bounds, .key = .{ .ref = "person" } },
    } };
    const honor: FactId = .fromRaw(0);
    const opinion: FactId = .fromRaw(1);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var m: Memory = try .init(gpa, schema);
    defer m.deinit();
    var ahead: Ahead = .init(m.store(), arena.allocator());
    const s = ahead.store();
    for ([_]i64{ 7, 11, -1 }) |v| {
        try ahead.take(.{ .set = .{ .fact = honor, .value = .{ .int = v } } });
        try ahead.take(.{ .set = .{ .fact = opinion, .key = 41, .value = .{ .int = v } } });
        try expect.equal(@as(i64, 7), s.get(honor).int);
        try expect.equal(@as(i64, 7), s.getKey(opinion, 41).int);
    }
    try expect.failure(error.OutOfBounds, s.set(honor, .{ .int = 11 }));
}
