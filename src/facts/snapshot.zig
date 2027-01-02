//! A scope's facts as bytes: what a host saves for a moment of a life, and
//! what it commits to its own storage.
//!
//! A snapshot names every fact and every item, so it can be restored under
//! another version of the story: facts are matched by name, an item by name
//! within its fact, and what no longer fits is reported, never guessed. The
//! layout, all integers little-endian:
//!
//!     magic    "RRFACTS\x00"
//!     version  u16 (2), flags u16 (0)
//!     story    u64     the hash of the story it was taken under
//!     scope    str
//!     count    u32
//!     facts    count × { name str, kind u8, value }
//!     keyed    u32, then that many × { name str, kind u8, n u32, n × { key, value } }
//!
//!     str      u16 length, then that many bytes of UTF-8
//!     value    boolean u8 (0 or 1) · int i64 · one_of str (its value's name)
//!              · set_of u16 count, then count × str · text str
//!              · ref u8 form, then form 0: u64 handle · form 1: str id
//!     key      u8 form, then form 0: u64 handle · form 1: str id · form 2: str item
//!
//! A fact kept per thing saves the keys it holds a value for, in the order of
//! their raw keys, each named as a ref or an item is.
//!
//! A `ref` to a thing a story names by its text id is saved by that id, so a
//! host may number its handles anew each run; any other is saved as the
//! host's handle, which must then be the thing's lasting id.

const std = @import("std");
const expect = @import("shakedown").expect;
const value = @import("value.zig");
const schema_ = @import("schema.zig");
const Memory = @import("memory.zig").Memory;
const Reader = @import("../saved.zig").Reader;
const Writer = @import("../saved.zig").Writer;

const FactId = value.FactId;
const ScopeId = value.ScopeId;
const Kind = value.Kind;
const Value = value.Value;

pub const magic = "RRFACTS\x00";
pub const version: u16 = 2;

pub const Error = error{
    OutOfMemory,
    Truncated,
    BadMagic,
    UnsupportedVersion,
    /// The snapshot is of another scope.
    WrongScope,
    TrailingBytes,
    NameTooLong,
    TextTooLong,
    TooManyFacts,
    TooManyItems,
    TooManyKeys,
    BadKind,
    BadBoolean,
    NotUtf8,
    DuplicateFact,
};

// What reading the bytes gives: one that runs out is `Truncated` to who asked for the restore, and a count over its
// limit is named where it is read.
const ReadError = Error || error{TooShort};

/// A fact as saved: values by name, so a restore can match them to the story it is restored under.
pub const Saved = struct {
    name: []const u8,
    value: SavedValue,
};

pub const SavedValue = union(Kind) {
    boolean: bool,
    int: i64,
    one_of: []const u8,
    set_of: []const []const u8,
    text: []const u8,
    ref: SavedRef,
};

/// A fact kept per thing as saved: each key named as a ref or an item is, with its value.
pub const SavedKeyed = struct {
    name: []const u8,
    kind: Kind,
    keys: []const struct { key: SavedKey, value: SavedValue },
};

pub const SavedKey = union(enum) { ref: SavedRef, item: []const u8 };

pub const SavedRef = union(enum) { handle: u64, id: []const u8 };

/// Between the host's handles and the text ids a story names its things by, so a snapshot keeps the id.
pub const RefNames = struct {
    user: ?*const anyopaque = null,
    /// The text id of the thing of `kind` whose handle is `handle`, if a story names it.
    idOf: *const fn (user: ?*const anyopaque, kind: []const u8, handle: u64) ?[]const u8 = noId,
    /// The handle of the thing of `kind` named `id`, if the host knows it.
    handleOf: *const fn (user: ?*const anyopaque, kind: []const u8, id: []const u8) ?u64 = noHandle,

    /// Every ref saved as the host's handle.
    pub const none: RefNames = .{};

    fn noId(_: ?*const anyopaque, _: []const u8, _: u64) ?[]const u8 {
        return null;
    }

    fn noHandle(_: ?*const anyopaque, _: []const u8, _: []const u8) ?u64 {
        return null;
    }
};

pub const Report = struct {
    /// Whether the snapshot was taken under this very story.
    same_story: bool,
    /// Facts the snapshot held that the story no longer declares in the scope, or declares with another kind or kept
    /// per something else.
    dropped: []const []const u8,
    /// Facts of the scope the snapshot held no value for, dropped ones included: they keep their initial values.
    added: []const []const u8,
    /// Values the snapshot held that the fact's items no longer name.
    lost: []const Lost,
    /// Bounded ints whose saved value was past the bounds the story declares now, held at the nearer end.
    clamped: []const []const u8 = &.{},

    pub const Lost = struct { fact: []const u8, item: []const u8 };
};

pub fn write(m: *const Memory, w: *std.Io.Writer, scope: ScopeId, story_hash: u64) std.Io.Writer.Error!void {
    return writeNamed(m, w, scope, story_hash, .none);
}

/// `write`, with refs to things a story names saved by their ids.
pub fn writeNamed(m: *const Memory, out: *std.Io.Writer, scope: ScopeId, story_hash: u64, names: RefNames) std.Io.Writer.Error!void {
    const w: Writer = .{ .out = out };
    try w.bytes(magic);
    try w.int(u16, version);
    try w.int(u16, 0);
    try w.int(u64, story_hash);
    try w.text(u16, m.schema.scopes[scope.raw()]);
    var count: u32 = 0;
    var keyed: u32 = 0;
    for (m.schema.facts) |d| if (isSaved(d, scope)) {
        if (d.key == .none) count += 1 else keyed += 1;
    };
    try w.int(u32, count);
    for (m.schema.facts, m.values) |d, v| {
        if (!isSaved(d, scope) or d.key != .none) continue;
        try w.text(u16, d.name);
        try w.int(u8, @backingInt(d.kind));
        try writeValue(w, d, v, names);
    }
    try w.int(u32, keyed);
    for (m.schema.facts, m.keyed) |d, map| {
        if (!isSaved(d, scope) or d.key == .none) continue;
        try w.text(u16, d.name);
        try w.int(u8, @backingInt(d.kind));
        var held: u32 = 0;
        for (map.values()) |k| held += @intFromBool(!k.value.eql(d.start()));
        try w.int(u32, held);
        for (map.keys(), map.values()) |key, k| {
            if (k.value.eql(d.start())) continue;
            switch (d.key) {
                .ref => |kind| try writeRef(w, kind, key, names),
                .items => |items| {
                    try w.int(u8, 2);
                    try w.text(u16, items[@intCast(key)]); // safe: a key of items is an item's index
                },
                .none => unreachable, // unreachable: skipped above
            }
            try writeValue(w, d, k.value, names);
        }
    }
}

fn writeValue(w: Writer, d: schema_.Decl, v: Value, names: RefNames) std.Io.Writer.Error!void {
    switch (v) {
        .boolean => |x| try w.int(u8, @intFromBool(x)),
        .int => |x| try w.int(i64, x),
        .one_of => |x| try w.text(u16, d.items[x]),
        .set_of => |x| {
            try w.count(u16, x.count());
            var it = x.iterator(.{});
            while (it.next()) |i| try w.text(u16, d.items[i]);
        },
        .text => |x| try w.text(u16, x),
        .ref => |x| try writeRef(w, d.ref_kind, x, names),
    }
}

fn writeRef(w: Writer, kind: []const u8, handle: u64, names: RefNames) std.Io.Writer.Error!void {
    if (names.idOf(names.user, kind, handle)) |id| {
        try w.int(u8, 1);
        try w.text(u16, id);
    } else {
        try w.int(u8, 0);
        try w.int(u64, handle);
    }
}

// Whether a snapshot of `scope` holds the fact: a moment is never saved, since it is over by the next step.
fn isSaved(d: schema_.Decl, scope: ScopeId) bool {
    return d.scope.eql(scope) and d.role != .moment;
}

/// Reads a snapshot of `scope` and restores it into `m`. The report's names are borrowed from `bytes`.
pub fn read(m: *Memory, arena: std.mem.Allocator, scope: ScopeId, story_hash: u64, bytes: []const u8) Error!Report {
    return readNamed(m, arena, scope, story_hash, bytes, .none);
}

/// `read`, with refs saved by their ids given the host's handles for them.
pub fn readNamed(m: *Memory, arena: std.mem.Allocator, scope: ScopeId, story_hash: u64, bytes: []const u8, names: RefNames) Error!Report {
    return readScope(m, arena, scope, story_hash, bytes, names) catch |err| switch (err) {
        error.TooShort => error.Truncated,
        else => |e| e,
    };
}

fn readScope(m: *Memory, arena: std.mem.Allocator, scope: ScopeId, story_hash: u64, bytes: []const u8, names: RefNames) ReadError!Report {
    var r: Reader = .{ .bytes = bytes };
    if (!std.mem.eql(u8, try r.take(magic.len), magic)) return error.BadMagic;
    if (try r.int(u16) != version) return error.UnsupportedVersion;
    _ = try r.int(u16);
    const hash = try r.int(u64);
    if (!std.mem.eql(u8, try readName(&r), m.schema.scopes[scope.raw()])) return error.WrongScope;
    const saved = try arena.alloc(Saved, r.count(u32, value.max_facts, fact_bytes) catch |err| return over(err, error.TooManyFacts));
    for (saved) |*s| s.* = try readFact(&r, arena);
    const keyed = try arena.alloc(SavedKeyed, r.count(u32, value.max_facts, keyed_bytes) catch |err| return over(err, error.TooManyFacts));
    for (keyed) |*k| k.* = try readKeyedFact(&r, arena);
    if (r.left() > 0) return error.TrailingBytes;
    return restoreSaved(m, arena, scope, hash == story_hash, saved, keyed, names);
}

const Staged = struct { id: FactId, key: ?value.Key = null, value: Value };

/// Restores facts read from any form of snapshot, matching by name. Nothing changes unless all of it is accepted.
pub fn restoreSaved(m: *Memory, arena: std.mem.Allocator, scope: ScopeId, same_story: bool, saved: []const Saved, keyed: []const SavedKeyed, names: RefNames) Error!Report {
    var by_name: std.StringHashMapUnmanaged(FactId) = .empty;
    for (m.schema.facts, 0..) |d, i| {
        if (isSaved(d, scope)) try by_name.put(arena, d.name, .fromRaw(@intCast(i))); // safe: validated to max_facts
    }
    var dropped: std.ArrayList([]const u8) = .empty;
    var lost: std.ArrayList(Report.Lost) = .empty;
    var clamped: std.ArrayList([]const u8) = .empty;
    var staged: std.ArrayList(Staged) = .empty;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var restored: std.bit_set.Static(value.max_facts) = .empty;
    for (saved) |s| {
        if ((try seen.getOrPut(arena, s.name)).found_existing) return error.DuplicateFact;
        const id = by_name.get(s.name) orelse {
            try dropped.append(arena, s.name);
            continue;
        };
        const d = m.schema.decl(id);
        if (d.kind != @as(Kind, s.value) or d.key != .none) {
            try dropped.append(arena, s.name);
            continue;
        }
        try staged.append(arena, .{ .id = id, .value = try bounded(arena, d, s.name, try matched(arena, d, s.name, s.value, &lost, names), &clamped) });
        restored.set(id.raw());
    }
    for (keyed) |k| {
        if ((try seen.getOrPut(arena, k.name)).found_existing) return error.DuplicateFact;
        const id = by_name.get(k.name) orelse {
            try dropped.append(arena, k.name);
            continue;
        };
        const d = m.schema.decl(id);
        if (d.kind != k.kind or !keyedAlike(d.key, k)) {
            try dropped.append(arena, k.name);
            continue;
        }
        if (k.keys.len > value.max_keys) return error.TooManyKeys;
        for (k.keys) |entry| {
            const key = keyOf(d, entry.key, k.name, arena, &lost, names) catch |err| switch (err) {
                error.KeyLost => continue,
                else => |e| return e,
            };
            try staged.append(arena, .{ .id = id, .key = key, .value = try bounded(arena, d, k.name, try matched(arena, d, k.name, entry.value, &lost, names), &clamped) });
        }
        restored.set(id.raw());
    }
    var added: std.ArrayList([]const u8) = .empty;
    for (m.schema.facts, 0..) |d, i| {
        if (isSaved(d, scope) and !restored.isSet(i)) try added.append(arena, d.name);
    }
    try apply(m, scope, staged.items);
    return .{ .same_story = same_story, .dropped = dropped.items, .added = added.items, .lost = lost.items, .clamped = clamped.items };
}

// A restored int held within the bounds the story declares now, and said so where it was past them.
fn bounded(arena: std.mem.Allocator, d: schema_.Decl, name: []const u8, v: Value, clamped: *std.ArrayList([]const u8)) Error!Value {
    const b = d.bounds orelse return v;
    if (v != .int or b.holds(v.int)) return v;
    try clamped.append(arena, name);
    return .{ .int = b.clamp(v.int) };
}

// The staged values into `m`, with all the room they need taken first, so applying cannot fail halfway.
fn apply(m: *Memory, scope: ScopeId, staged: []Staged) Error!void {
    var room: std.AutoHashMapUnmanaged(u16, u32) = .empty;
    defer room.deinit(m.gpa);
    for (staged) |st| if (st.key != null) {
        const gop = try room.getOrPut(m.gpa, st.id.raw());
        gop.value_ptr.* = if (gop.found_existing) gop.value_ptr.* + 1 else 1;
    };
    var it = room.iterator();
    while (it.next()) |r| try m.keyed[r.key_ptr.*].ensureTotalCapacity(m.gpa, r.value_ptr.*);
    for (staged, 0..) |*st, i| {
        if (st.value != .text or st.value.text.len == 0) continue;
        st.value.text = m.gpa.dupe(u8, st.value.text) catch {
            for (staged[0..i]) |done| if (done.value == .text and done.value.text.len > 0) m.gpa.free(done.value.text);
            return error.OutOfMemory;
        };
    }
    m.reset(scope);
    for (staged) |st| {
        if (st.key) |key| {
            if (st.value.eql(m.schema.decl(st.id).start())) continue;
            m.changes.markKey(st.id, key);
            m.keyed[st.id.raw()].putAssumeCapacity(key, .{ .value = st.value, .stamp = m.changes.now() });
            continue;
        }
        m.values[st.id.raw()] = st.value;
        if (!st.value.eql(m.schema.decl(st.id).start())) m.changes.mark(st.id);
    }
    for (m.schema.facts, 0..) |d, i| if (d.scope.eql(scope)) m.changes.putBack(.fromRaw(@intCast(i))); // safe: validated to max_facts
}

// Whether every key saved is of the sort the fact is kept per now: things, or items.
fn keyedAlike(key: schema_.KeyDecl, saved: SavedKeyed) bool {
    if (key == .none) return false;
    for (saved.keys) |entry| if ((entry.key == .item) != (key == .items)) return false;
    return true;
}

// A saved key in the terms of the fact's declaration now: a thing's handle, or an item's index.
fn keyOf(d: schema_.Decl, key: SavedKey, fact: []const u8, arena: std.mem.Allocator, lost: *std.ArrayList(Report.Lost), names: RefNames) (Error || error{KeyLost})!value.Key {
    switch (d.key) {
        .ref => |kind| switch (key) {
            .ref => |r| switch (r) {
                .handle => |h| return h,
                .id => |id| {
                    if (names.handleOf(names.user, kind, id)) |h| return h;
                    try lost.append(arena, .{ .fact = fact, .item = id });
                    return error.KeyLost;
                },
            },
            .item => unreachable, // unreachable: `keyedAlike` passed a fact kept per thing
        },
        .items => |items| switch (key) {
            .item => |name| {
                for (items, 0..) |item, i| if (std.mem.eql(u8, item, name)) return i;
                try lost.append(arena, .{ .fact = fact, .item = name });
                return error.KeyLost;
            },
            .ref => unreachable, // unreachable: `keyedAlike` passed a fact kept per item
        },
        .none => unreachable, // unreachable: only a fact kept per thing has keys
    }
}

// A saved value in the terms of the fact's declaration now.
fn matched(arena: std.mem.Allocator, d: schema_.Decl, name: []const u8, saved: SavedValue, lost: *std.ArrayList(Report.Lost), names: RefNames) Error!Value {
    switch (saved) {
        .ref => |r| switch (r) {
            .handle => |h| return .{ .ref = h },
            .id => |id| {
                if (names.handleOf(names.user, d.ref_kind, id)) |h| return .{ .ref = h };
                try lost.append(arena, .{ .fact = name, .item = id });
                return .{ .ref = Value.no_ref };
            },
        },
        .boolean => |x| return .{ .boolean = x },
        .int => |x| return .{ .int = x },
        .text => |x| {
            if (x.len > value.max_text) return error.TextTooLong;
            if (!std.unicode.utf8ValidateSlice(x)) return error.NotUtf8;
            return .{ .text = x };
        },
        // a value the story no longer lists is lost, and the fact holds its first value, as it starts
        .one_of => |item| {
            if (d.itemNamed(item)) |i| return .{ .one_of = i };
            try lost.append(arena, .{ .fact = name, .item = item });
            return .{ .one_of = 0 };
        },
        .set_of => |items| {
            var set: value.Set = .empty;
            for (items) |item| {
                if (d.itemNamed(item)) |i| set.set(i) else try lost.append(arena, .{ .fact = name, .item = item });
            }
            return .{ .set_of = set };
        },
    }
}

// The fewest bytes each can take: a name's or a text's length, and the smallest kind, form and value.
const name_bytes = 2;
const fact_bytes = name_bytes + 2;
const keyed_bytes = name_bytes + 1 + 4;
const key_bytes = 1 + name_bytes + 1;

// A count refused, where one over its limit is `too_many`.
fn over(err: Reader.Error, too_many: Error) ReadError {
    return switch (err) {
        error.TooShort => |e| e,
        error.TooMany => too_many,
    };
}

fn readText(r: *Reader, max: usize, too_long: Error) ReadError![]const u8 {
    const s = r.text(u16, max) catch |err| return over(err, too_long);
    if (!std.unicode.utf8ValidateSlice(s)) return error.NotUtf8;
    return s;
}

fn readName(r: *Reader) ReadError![]const u8 {
    return readText(r, value.max_name, error.NameTooLong);
}

fn readFact(r: *Reader, arena: std.mem.Allocator) ReadError!Saved {
    const name = try readName(r);
    const kind = std.enums.fromInt(Kind, try r.int(u8)) orelse return error.BadKind;
    return .{ .name = name, .value = try readValue(r, arena, kind) };
}

fn readKeyedFact(r: *Reader, arena: std.mem.Allocator) ReadError!SavedKeyed {
    const name = try readName(r);
    const kind = std.enums.fromInt(Kind, try r.int(u8)) orelse return error.BadKind;
    const n = r.count(u32, value.max_keys, key_bytes) catch |err| return over(err, error.TooManyKeys);
    const keys = try arena.alloc(@typeInfo(@FieldType(SavedKeyed, "keys")).pointer.child, n);
    for (keys) |*k| k.* = .{ .key = try readKey(r), .value = try readValue(r, arena, kind) };
    return .{ .name = name, .kind = kind, .keys = keys };
}

// A key as written: `0` and a handle, `1` and an id, or `2` and an item's name.
fn readKey(r: *Reader) ReadError!SavedKey {
    return switch (try r.int(u8)) {
        0 => .{ .ref = .{ .handle = try r.int(u64) } },
        1 => .{ .ref = .{ .id = try readName(r) } },
        2 => .{ .item = try readName(r) },
        else => error.BadKind,
    };
}

fn readValue(r: *Reader, arena: std.mem.Allocator, kind: Kind) ReadError!SavedValue {
    return switch (kind) {
        .boolean => .{ .boolean = switch (try r.int(u8)) {
            0 => false,
            1 => true,
            else => return error.BadBoolean,
        } },
        .int => .{ .int = try r.int(i64) },
        .one_of => .{ .one_of = try readName(r) },
        .set_of => set: {
            const items = try arena.alloc([]const u8, r.count(u16, value.max_items, name_bytes) catch |err| return over(err, error.TooManyItems));
            for (items) |*item| item.* = try readName(r);
            break :set .{ .set_of = items };
        },
        .text => .{ .text = try readText(r, value.max_text, error.TextTooLong) },
        .ref => .{ .ref = switch (try r.int(u8)) {
            0 => .{ .handle = try r.int(u64) },
            1 => .{ .id = try readName(r) },
            else => return error.BadKind,
        } },
    };
}

const testing = @import("testing.zig");

fn filled(gpa: std.mem.Allocator) !Memory {
    var m: Memory = try .init(gpa, testing.schema);
    errdefer m.deinit();
    try m.set(testing.life, .{ .one_of = 1 });
    var kept: value.Set = .empty;
    kept.set(0);
    kept.set(2);
    try m.set(testing.kept, .{ .set_of = kept });
    try m.set(testing.met, .{ .boolean = true });
    try m.set(testing.hour, .{ .int = 21 });
    try m.set(testing.name, .{ .text = "Iris" });
    return m;
}

/// The people a host knows, by the handles of this run: margaret is 7 when saved and 70 after a restart, and hank is
/// gone from the next run.
const People = struct {
    const names: RefNames = .{ .idOf = idOf, .handleOf = handleOf };

    fn idOf(_: ?*const anyopaque, kind: []const u8, handle: u64) ?[]const u8 {
        if (!std.mem.eql(u8, kind, "person")) return null;
        return if (handle == 7) "margaret" else if (handle == 8) "hank" else null;
    }

    fn handleOf(_: ?*const anyopaque, kind: []const u8, id: []const u8) ?u64 {
        return if (std.mem.eql(u8, kind, "person") and std.mem.eql(u8, id, "margaret")) 70 else null;
    }
};

test "a scope's snapshot restores exactly, and leaves the other scopes alone" {
    const gpa = std.testing.allocator;
    var m = try filled(gpa);
    defer m.deinit();
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try write(&m, &out.writer, testing.life_scope, 0xfeed);
    m.reset(testing.life_scope);
    try expect.equal(@as(u16, 0), m.get(testing.life).one_of);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const report = try read(&m, arena.allocator(), testing.life_scope, 0xfeed, out.written());
    try std.testing.expect(report.same_story);
    try expect.equal(@as(usize, 0), report.dropped.len + report.added.len + report.lost.len);
    try expect.equal(@as(u16, 1), m.get(testing.life).one_of);
    try std.testing.expect(m.get(testing.kept).set_of.isSet(2));
    try expect.equal(@as(i64, 21), m.get(testing.hour).int);
    try std.testing.expectEqualStrings("Iris", m.get(testing.name).text);
    try expect.failure(error.WrongScope, read(&m, arena.allocator(), testing.player_scope, 0xfeed, out.written()));
}

test "a snapshot restored under a changed story matches facts and items by name" {
    const gpa = std.testing.allocator;
    var m = try filled(gpa);
    defer m.deinit();
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try write(&m, &out.writer, testing.life_scope, 1);
    // The next version: `met` renamed, `dad` gone from what was kept, `life` gains a value before the old ones, `hour` is now text,
    // and the refs `target` and `ally` gone.
    const next: schema_.Schema = .{ .scopes = &.{ "life", "player" }, .facts = &.{
        .{ .name = "hour", .scope = testing.life_scope, .kind = .text },
        .{ .name = "life", .scope = testing.life_scope, .kind = .one_of, .items = &.{ "unborn", "stay", "go" } },
        .{ .name = "spoke", .scope = testing.life_scope, .kind = .boolean },
        .{ .name = "kept", .scope = testing.life_scope, .kind = .set_of, .items = &.{ "stock", "ruth" } },
    } };
    var n: Memory = try .init(gpa, next);
    defer n.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const report = try read(&n, arena.allocator(), testing.life_scope, 2, out.written());
    try std.testing.expect(!report.same_story);
    try expect.equal(@as(u16, 2), n.get(.fromRaw(1)).one_of);
    try std.testing.expect(n.get(.fromRaw(3)).set_of.isSet(1));
    try expect.equal(@as(usize, 1), n.get(.fromRaw(3)).set_of.count());
    try expect.equal(@as(usize, 4), report.dropped.len);
    try std.testing.expectEqualStrings("met", report.dropped[0]);
    try std.testing.expectEqualStrings("hour", report.dropped[1]);
    try std.testing.expectEqualStrings("target", report.dropped[2]);
    try expect.equal(@as(usize, 2), report.added.len);
    try std.testing.expectEqualStrings("hour", report.added[0]);
    try std.testing.expectEqualStrings("spoke", report.added[1]);
    try expect.equal(@as(usize, 1), report.lost.len);
    try std.testing.expectEqualStrings("dad", report.lost[0].item);
}

test "a refused snapshot changes nothing" {
    const gpa = std.testing.allocator;
    var m = try filled(gpa);
    defer m.deinit();
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try write(&m, &out.writer, testing.life_scope, 1);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const bytes = out.written();
    try expect.failure(error.Truncated, read(&m, arena.allocator(), testing.life_scope, 1, bytes[0 .. bytes.len - 1]));
    try expect.failure(error.BadMagic, read(&m, arena.allocator(), testing.life_scope, 1, "RRFACTX\x00"));
    try expect.equal(@as(u16, 1), m.get(testing.life).one_of);
}

test "any bytes are restored or refused, never crash" {
    const shakedown = @import("shakedown");
    try shakedown.check(std.testing.allocator, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            var input: [512]u8 = undefined;
            const bytes = shakedown.gen.bytesInto(case.source, &input);
            var m: Memory = try .init(std.testing.allocator, testing.schema);
            defer m.deinit();
            var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
            defer arena.deinit();
            _ = read(&m, arena.allocator(), testing.life_scope, 0, bytes) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => {},
            };
        }
    }.one, .{});
}

test "a ref a story names is saved by its id, any other by the host's handle" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var m: Memory = try .init(gpa, testing.schema);
    defer m.deinit();
    try m.set(testing.target, .{ .ref = 7 });
    try m.set(testing.ally, .{ .ref = 900 });
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try writeNamed(&m, &out.writer, testing.life_scope, 1, People.names);
    var again: Memory = try .init(gpa, testing.schema);
    defer again.deinit();
    const report = try readNamed(&again, arena.allocator(), testing.life_scope, 1, out.written(), People.names);
    try expect.equal(@as(usize, 0), report.lost.len);
    try expect.equal(@as(u64, 70), again.get(testing.target).ref);
    try expect.equal(@as(u64, 900), again.get(testing.ally).ref);
    // a host that no longer knows the thing loses it, and says so
    var lost: Memory = try .init(gpa, testing.schema);
    defer lost.deinit();
    const r = try readNamed(&lost, arena.allocator(), testing.life_scope, 1, out.written(), .none);
    try std.testing.expectEqualStrings("margaret", r.lost[0].item);
    try expect.equal(Value.no_ref, lost.get(testing.target).ref);
}

test "a moment is never saved: it is over before any save" {
    const gpa = std.testing.allocator;
    const world: ScopeId = .fromRaw(0);
    const with_moment: schema_.Schema = .{ .scopes = &.{"world"}, .facts = &.{
        .{ .name = "door", .scope = world, .kind = .boolean },
        .{ .name = "pulled", .scope = world, .kind = .one_of, .items = &.{ "a", "b" }, .role = .moment },
    } };
    var m: Memory = try .init(gpa, with_moment);
    defer m.deinit();
    try m.set(.fromRaw(0), .{ .boolean = true });
    try m.set(.fromRaw(1), .{ .one_of = 1 });
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try write(&m, &out.writer, world, 1);
    var again: Memory = try .init(gpa, with_moment);
    defer again.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const report = try read(&again, arena.allocator(), world, 1, out.written());
    try expect.equal(@as(usize, 0), report.added.len + report.dropped.len);
    try std.testing.expect(again.get(.fromRaw(0)).boolean);
    try expect.equal(@as(u16, 0), again.get(.fromRaw(1)).one_of);
}

test "a fact kept per thing is saved key by key, each key named, and a key no longer known is lost" {
    const gpa = std.testing.allocator;
    const world: ScopeId = .fromRaw(0);
    const per: schema_.Schema = .{ .scopes = &.{"world"}, .facts = &.{
        .{ .name = "opinion", .scope = world, .kind = .int, .key = .{ .ref = "person" } },
        .{ .name = "mood", .scope = world, .kind = .boolean, .key = .{ .items = &.{ "calm", "angry" } } },
    } };
    var m: Memory = try .init(gpa, per);
    defer m.deinit();
    try m.setKey(.fromRaw(0), 7, .{ .int = -50 });
    try m.setKey(.fromRaw(0), 8, .{ .int = 4 });
    try m.setKey(.fromRaw(1), 1, .{ .boolean = true });
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try writeNamed(&m, &out.writer, world, 1, People.names);
    var again: Memory = try .init(gpa, per);
    defer again.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const report = try readNamed(&again, arena.allocator(), world, 1, out.written(), People.names);
    // margaret is 70 now; hank is gone from this run, and lost
    try expect.equal(@as(i64, -50), again.getKey(.fromRaw(0), 70).int);
    try expect.equal(@as(usize, 1), report.lost.len);
    try std.testing.expectEqualStrings("hank", report.lost[0].item);
    try std.testing.expect(again.getKey(.fromRaw(1), 1).boolean);
}

test "a saved int past the bounds a patch declares is held at the nearer end, and said so" {
    const gpa = std.testing.allocator;
    const world: ScopeId = .fromRaw(0);
    const wide: schema_.Schema = .{ .scopes = &.{"world"}, .facts = &.{.{ .name = "honor", .scope = world, .kind = .int }} };
    const narrow: schema_.Schema = .{ .scopes = &.{"world"}, .facts = &.{.{ .name = "honor", .scope = world, .kind = .int, .bounds = .{ .min = -100, .max = 100 } }} };
    var m: Memory = try .init(gpa, wide);
    defer m.deinit();
    try m.set(.fromRaw(0), .{ .int = 250 });
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try write(&m, &out.writer, world, 1);
    var patched: Memory = try .init(gpa, narrow);
    defer patched.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const report = try read(&patched, arena.allocator(), world, 2, out.written());
    try expect.equal(@as(i64, 100), patched.get(.fromRaw(0)).int);
    try std.testing.expectEqualStrings("honor", report.clamped[0]);
}

test "a saved text that is not UTF-8 is refused, whatever form it was read from" {
    const gpa = std.testing.allocator;
    var m = try filled(gpa);
    defer m.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    try expect.failure(error.NotUtf8, restoreSaved(&m, arena.allocator(), testing.player_scope, true, &.{.{ .name = "name", .value = .{ .text = "Zo\xeb" } }}, &.{}, .none));
    try std.testing.expectEqualStrings("Iris", m.get(testing.name).text);
}

test "a fact kept per something else since it was saved is dropped, and the rest of the scope is restored" {
    const gpa = std.testing.allocator;
    const world: ScopeId = .fromRaw(0);
    const per_person: schema_.KeyDecl = .{ .ref = "person" };
    const per_mood: schema_.KeyDecl = .{ .items = &.{ "calm", "angry" } };
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for ([_][2]schema_.KeyDecl{ .{ per_person, per_mood }, .{ per_mood, per_person }, .{ per_person, .none } }) |change| {
        const was: schema_.Schema = .{ .scopes = &.{"world"}, .facts = &.{
            .{ .name = "met", .scope = world, .kind = .boolean },
            .{ .name = "opinion", .scope = world, .kind = .int, .key = change[0] },
        } };
        const now: schema_.Schema = .{ .scopes = &.{"world"}, .facts = &.{
            .{ .name = "met", .scope = world, .kind = .boolean },
            .{ .name = "opinion", .scope = world, .kind = .int, .key = change[1] },
        } };
        var m: Memory = try .init(gpa, was);
        defer m.deinit();
        try m.set(.fromRaw(0), .{ .boolean = true });
        try m.setKey(.fromRaw(1), 1, .{ .int = -50 });
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        try write(&m, &out.writer, world, 1);
        var patched: Memory = try .init(gpa, now);
        defer patched.deinit();
        const report = try read(&patched, arena.allocator(), world, 2, out.written());
        try std.testing.expect(patched.get(.fromRaw(0)).boolean);
        try expect.equal(@as(usize, 1), report.dropped.len);
        try std.testing.expectEqualStrings("opinion", report.dropped[0]);
        try expect.equal(@as(usize, 1), report.added.len);
        try std.testing.expectEqualStrings("opinion", report.added[0]);
    }
}

test "a scope is saved as 0.3.0 saved it, and what 0.3.0 saved is restored" {
    const gpa = std.testing.allocator;
    const released = @embedFile("testdata/facts-0.3.0.bin");
    const life = testing.life_scope;
    const schema: schema_.Schema = .{ .scopes = testing.schema.scopes, .facts = testing.schema.facts ++ &[_]schema_.Decl{
        .{ .name = "said", .scope = life, .kind = .text },
        .{ .name = "opinion", .scope = life, .kind = .int, .key = .{ .ref = "person" } },
        .{ .name = "mood", .scope = life, .kind = .boolean, .key = .{ .items = &.{ "calm", "angry" } } },
    } };
    const said: FactId = .fromRaw(8);
    const opinion: FactId = .fromRaw(9);
    const mood: FactId = .fromRaw(10);
    var m: Memory = try .init(gpa, schema);
    defer m.deinit();
    try m.set(testing.life, .{ .one_of = 1 });
    var kept: value.Set = .empty;
    kept.set(0);
    kept.set(2);
    try m.set(testing.kept, .{ .set_of = kept });
    try m.set(testing.met, .{ .boolean = true });
    try m.set(testing.hour, .{ .int = -21 });
    try m.set(testing.target, .{ .ref = 7 });
    try m.set(testing.ally, .{ .ref = 900 });
    try m.set(said, .{ .text = "N\u{e3}o." });
    try m.setKey(opinion, 7, .{ .int = -50 });
    try m.setKey(opinion, 901, .{ .int = 4 });
    try m.setKey(mood, 1, .{ .boolean = true });
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try writeNamed(&m, &out.writer, life, 0xfeed, People.names);
    try std.testing.expectEqualSlices(u8, released, out.written());

    var again: Memory = try .init(gpa, schema);
    defer again.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const report = try readNamed(&again, arena.allocator(), life, 0xfeed, released, People.names);
    try std.testing.expect(report.same_story);
    try expect.equal(@as(usize, 0), report.dropped.len + report.added.len + report.lost.len + report.clamped.len);
    for ([_]FactId{ testing.life, testing.kept, testing.met, testing.hour, testing.ally, said }) |id| try std.testing.expect(again.get(id).eql(m.get(id)));
    try expect.equal(@as(u64, 70), again.get(testing.target).ref);
    try expect.equal(@as(i64, -50), again.getKey(opinion, 70).int);
    try expect.equal(@as(i64, 4), again.getKey(opinion, 901).int);
    try std.testing.expect(again.getKey(mood, 1).boolean);
}

test "a count the bytes could not hold is refused before memory is reserved for it" {
    const gpa = std.testing.allocator;
    var m: Memory = try .init(gpa, testing.schema);
    defer m.deinit();
    const head = magic ++ "\x02\x00" ++ "\x00\x00" ++ "\x00\x00\x00\x00\x00\x00\x00\x00" ++ "\x04\x00life";
    const most = "\xff\xff\x00\x00";
    const set = "\x01\x00\x00\x00" ++ "\x04\x00kept" ++ [_]u8{@backingInt(Kind.set_of)};
    const cases = [_]struct { bytes: []const u8, reserved: usize }{
        .{ .bytes = head ++ most, .reserved = 0 },
        .{ .bytes = head ++ "\x00\x00\x00\x00" ++ most, .reserved = 0 },
        .{ .bytes = head ++ set ++ "\x00\x01", .reserved = 1 }, // the one fact's place, and none for its items
    };
    for (cases) |case| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var failing: std.testing.FailingAllocator = .init(arena.allocator(), .{ .fail_index = case.reserved });
        try expect.failure(error.Truncated, read(&m, failing.allocator(), testing.life_scope, 0, case.bytes));
    }
}
