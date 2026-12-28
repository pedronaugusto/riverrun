//! Between the runtime's values and the boundary's: a fact's value both
//! ways, a value from the host checked, and what a step hands over, laid out
//! in the arena of the flow it is for. Names and words are lent from the
//! story and the flow, and what a table's words could outlive is copied.

const std = @import("std");
const expect = @import("shakedown").expect;
const river = @import("riverrun");
const types = @import("types.zig");
const raw = @import("raw.zig");

const facts = river.facts;
const story_ = river.story;
const Allocator = std.mem.Allocator;

/// The kind numbered `n`.
pub fn kindOf(n: u32) raw.Error!facts.Kind {
    return switch (n) {
        0 => .boolean,
        1 => .int,
        2 => .one_of,
        3 => .set_of,
        4 => .text,
        5 => .ref,
        else => error.BadArgument,
    };
}

/// `v` for the host, its text lent.
pub fn toHost(v: facts.Value) types.Value {
    const kind: u32 = @backingInt(@as(facts.Kind, v));
    return .{
        .kind = kind,
        .as = switch (v) {
            .boolean => |x| .{ .boolean = @intFromBool(x) },
            .int => |x| .{ .integer = x },
            .one_of => |x| .{ .item = x },
            .set_of => |x| blk: {
                var items: [4]u64 = @splat(0);
                var it = x.iterator(.{});
                while (it.next()) |i| items[i / 64] |= @as(u64, 1) << @intCast(i % 64); // safe: below 64
                break :blk .{ .items = items };
            },
            .text => |x| .{ .text = .of(x) },
            .ref => |x| .{ .ref = x },
        },
    };
}

/// The host's value, its text lent. Whether it fits a fact, or is UTF-8, is for what takes it to say.
pub fn fromHost(v: types.Value) raw.Error!facts.Value {
    return switch (try kindOf(v.kind)) {
        .boolean => .{ .boolean = v.as.boolean != 0 },
        .int => .{ .int = v.as.integer },
        .one_of => .{ .one_of = std.math.cast(u16, v.as.item) orelse return error.BadArgument },
        .set_of => blk: {
            var set: facts.Set = .empty;
            for (0..facts.max_items) |i| {
                if ((v.as.items[i / 64] >> @intCast(i % 64)) & 1 != 0) set.set(i); // safe: below 64
            }
            break :blk .{ .set_of = set };
        },
        .text => .{ .text = try raw.text(v.as.text) },
        .ref => .{ .ref = v.as.ref },
    };
}

/// What a flow's step is laid out with: the story, its words, and the flow's arena.
pub const Layout = struct {
    arena: Allocator,
    story: *const story_.Story,
    words: *const story_.Strings,

    pub fn step(l: Layout, s: river.run.Step) error{OutOfMemory}!types.Step {
        return switch (s) {
            .end => .{},
            .line => |x| l.line(x),
            .choices => |list| blk: {
                const out = try l.arena.alloc(types.Choice, list.len);
                for (list, out) |c, *o| {
                    const ms = try l.marks(c.marks);
                    const ts = try l.tags(c.tags);
                    o.* = .{ .id = c.id.raw(), .text = .of(c.text), .marks = ms.ptr, .marks_len = ms.len, .tags = ts.ptr, .tags_len = ts.len, .open = @intFromBool(c.open) };
                }
                break :blk .{ .kind = .choices, .choices = out.ptr, .choices_len = out.len };
            },
            .effects => |list| blk: {
                const es = try l.effects(list);
                break :blk .{ .kind = .effects, .effects = es.ptr, .effects_len = es.len };
            },
            .action => |a| blk: {
                const es = try l.effects(&.{.{ .call = a.call }});
                break :blk .{ .kind = .action, .effects = es.ptr, .effects_len = es.len };
            },
        };
    }

    pub fn line(l: Layout, x: river.run.Line) error{OutOfMemory}!types.Step {
        const ms = try l.marks(x.marks);
        const ts = try l.tags(x.tags);
        const es = try l.effects(x.effects);
        var out: types.Step = .{
            .kind = .line,
            .id = x.id.raw(),
            .id_text = .of(try l.arena.dupe(u8, l.words.idText(x.id) orelse "")),
            .section = .of(l.story.section(x.section).name),
            .part = if (x.part) |p| .of(l.story.section(p).name) else .{},
            .text = .of(x.text),
            .marks = ms.ptr,
            .marks_len = ms.len,
            .tags = ts.ptr,
            .tags_len = ts.len,
            .effects = es.ptr,
            .effects_len = es.len,
        };
        if (x.speaker) |id| {
            const who = l.story.castMember(id);
            out.speaker = .of(who.name);
            out.name = .of(try l.said(who.display));
        }
        return out;
    }

    /// The story's tags `r`: a value that is words a player reads, in the words in use.
    pub fn tags(l: Layout, r: story_.Range) error{OutOfMemory}![]types.Tag {
        const out = try l.arena.alloc(types.Tag, r.len);
        for (out, 0..) |*o, i| {
            const t = l.story.tag(r.start + @as(u32, @intCast(i))); // safe: below a u32 length
            const values = try l.arena.alloc(types.Text, t.values.len);
            for (values, 0..) |*v, k| {
                const given = l.story.tagValue(t.values.start + @as(u32, @intCast(k))); // safe: below a u32 length
                v.* = .of(if (given.line) |id| try l.said(id) else given.text);
            }
            o.* = .{ .key = .of(t.key), .values = values.ptr, .values_len = values.len };
        }
        return out;
    }

    // The words of a line with no values in it, kept past a change of the table.
    fn said(l: Layout, id: story_.LineId) error{OutOfMemory}![]const u8 {
        return l.arena.dupe(u8, try l.words.words(l.arena, id) orelse "");
    }

    fn marks(l: Layout, list: []const river.run.Mark) error{OutOfMemory}![]types.Mark {
        const out = try l.arena.alloc(types.Mark, list.len);
        for (list, out) |m, *o| {
            const values = try l.arena.alloc(types.Text, m.values.len);
            // a mark's key and values are the table's own bytes
            for (m.values, values) |from, *to| to.* = .of(try l.arena.dupe(u8, from));
            o.* = .{ .key = .of(try l.arena.dupe(u8, m.key)), .values = values.ptr, .values_len = values.len, .start = m.start, .end = m.end };
        }
        return out;
    }

    fn effects(l: Layout, list: []const facts.Effect) error{OutOfMemory}![]types.Effect {
        const out = try l.arena.alloc(types.Effect, list.len);
        for (list, out) |e, *o| o.* = switch (e) {
            .set => |x| .{ .kind = .set, .fact = x.fact.raw(), .keyed = @intFromBool(x.key != null), .key = x.key orelse 0, .value = toHost(x.value) },
            .add, .remove => |x| .{ .kind = if (e == .add) .add else .remove, .fact = x.fact.raw(), .keyed = @intFromBool(x.key != null), .key = x.key orelse 0, .value = toHost(.{ .one_of = x.item }) },
            .change => |x| .{ .kind = .change, .fact = x.fact.raw(), .keyed = @intFromBool(x.key != null), .key = x.key orelse 0, .value = toHost(.{ .int = x.by }) },
            .call => |x| blk: {
                const args = try l.arena.alloc(types.Value, x.args.len);
                for (x.args, args) |from, *to| to.* = toHost(from);
                break :blk .{ .kind = .call, .fact = if (x.result) |f| f.raw() else types.none, .action = .of(l.story.externFn(x.action).name), .args = args.ptr, .args_len = args.len };
            },
        };
        return out;
    }
};

test "a value goes to the host and comes back as it was" {
    var set: facts.Set = .empty;
    for ([_]usize{ 0, 63, 64, 255 }) |i| set.set(i);
    for ([_]facts.Value{
        .{ .boolean = true },
        .{ .int = std.math.minInt(i64) },
        .{ .one_of = 300 },
        .{ .set_of = set },
        .{ .text = "Marta" },
        .{ .text = "" },
        .{ .ref = std.math.maxInt(u64) },
    }) |v| try std.testing.expect(v.eql(try fromHost(toHost(v))));
    // bit 64 is the second number's first
    try expect.equal(@as(u64, 1), toHost(.{ .set_of = set }).as.items[1]);
}

test "a value that is none is refused" {
    try expect.failure(error.BadArgument, fromHost(.{ .kind = 6 }));
    try expect.failure(error.BadArgument, fromHost(.{ .kind = 2, .as = .{ .item = 1 << 16 } }));
    try expect.failure(error.BadArgument, fromHost(.{ .kind = 4, .as = .{ .text = .{ .ptr = null, .len = 3 } } }));
    // any number but 0 is true: a host's own idea of a boolean is no undefined one here
    try std.testing.expect((try fromHost(.{ .kind = 0, .as = .{ .boolean = 7 } })).boolean);
}
