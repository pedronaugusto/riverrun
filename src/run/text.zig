//! A line's words: its template from the string table, with each slot
//! filled. Values are written as the player reads them; a `choose` takes the
//! branch its condition gives; alternatives take the branch their state says
//! and move it on, once per delivery, however often a translation uses the
//! slot, and only where they are said: one inside a branch that was not
//! chosen stays where it is. A shuffle's order comes from the seed, so a
//! replay says the same. What the slots hold is worked out apart from the
//! words written with it, so a line held can be worded again as it was.

const std = @import("std");
const facts = @import("../facts.zig");
const story = @import("../story.zig");
const eval = @import("eval.zig");

pub const Error = eval.Error || facts.SetError || error{
    /// The string table has no words for the line: it does not serve this story.
    MissingLine,
};

/// The words of text `id`, in `cx.arena`, the alternatives among them moved on.
pub fn render(cx: eval.Context, words: *const story.Strings, id: story.TextId) Error![]const u8 {
    const filled = try fill(cx, words, id);
    const worded = try write(cx.arena, cx.story, words, id, &filled);
    try move(cx, id, worded.shown);
    return worded.words;
}

/// What each slot of text `id` holds now; its values written in `cx.arena`. Its alternatives stay where they are:
/// they move on with `move`, once the words they gave are said.
pub fn fill(cx: eval.Context, words: *const story.Strings, id: story.TextId) Error!Filled {
    const t = cx.story.text(id);
    var filled: Filled = .{ .count = @intCast(t.slots.len) }; // safe: validated to max_slots
    for (0..t.slots.len) |k| {
        const s = cx.story.slot(t.slots.start + @as(u32, @intCast(k))); // safe: below max_slots
        switch (s.kind) {
            .value => filled.values[k] = try written(cx, s.expr),
            .choose => filled.branches[k] = if (try eval.condition(cx, s.expr)) 0 else 1,
            .plural => filled.categories[k] = cx.language.pluralOf(words.locale(), (try eval.value(cx, s.expr)).int),
            .gender => filled.categories[k] = try genderOf(cx, s.expr),
            else => filled.branches[k] = alternative(cx, s),
        }
    }
    return filled;
}

/// The slots words were written from: one inside a branch that was not shown is not among them.
pub const Shown = std.bit_set.Static(story.max_slots);

/// A text's words, and the slots they were written from.
pub const Worded = struct { words: []const u8, shown: Shown };

/// The words of text `id` with its slots as `filled` holds them, in `arena`.
pub fn write(arena: std.mem.Allocator, s: *const story.Story, words: *const story.Strings, id: story.TextId, filled: *const Filled) Error!Worded {
    const template = words.template(s.text(id).line) orelse return error.MissingLine;
    var out: std.Io.Writer.Allocating = .init(arena);
    var showing: Showing = .{ .filled = filled };
    story.template.render(template, &showing, &out.writer) catch return error.OutOfMemory;
    return .{ .words = out.written(), .shown = showing.shown };
}

/// Moves each alternative of text `id` in `shown` on, once, however often its words were written: what saying them
/// does.
pub fn move(cx: eval.Context, id: story.TextId, shown: Shown) facts.SetError!void {
    const t = cx.story.text(id);
    for (0..t.slots.len) |k| {
        if (!shown.isSet(k)) continue;
        const s = cx.story.slot(t.slots.start + @as(u32, @intCast(k))); // safe: below max_slots
        const fact = s.state orelse continue;
        try cx.store.set(fact, .{ .int = after(s, cx.store.get(fact).int) });
    }
}

// Writes from `filled`, keeping which slots it was asked for.
const Showing = struct {
    filled: *const Filled,
    shown: Shown = .empty,

    pub fn value(s: *Showing, slot: u8, w: *std.Io.Writer) std.Io.Writer.Error!void {
        return s.filled.value(slot, w);
    }

    pub fn branch(s: *Showing, slot: u8) ?u8 {
        if (slot < s.filled.count) s.shown.set(slot);
        return s.filled.branch(slot);
    }

    pub fn category(s: *Showing, slot: u8) []const u8 {
        return s.filled.category(slot);
    }
};

/// What each slot holds, worked out before the template is written.
pub const Filled = struct {
    count: u8,
    values: [story.max_slots][]const u8 = @splat(""),
    branches: [story.max_slots]?u8 = @splat(null),
    categories: [story.max_slots][]const u8 = @splat("other"),

    pub fn value(f: *const Filled, slot: u8, w: *std.Io.Writer) std.Io.Writer.Error!void {
        if (slot < f.count) try w.writeAll(f.values[slot]);
    }

    pub fn branch(f: *const Filled, slot: u8) ?u8 {
        return if (slot < f.count) f.branches[slot] else null;
    }

    pub fn category(f: *const Filled, slot: u8) []const u8 {
        return if (slot < f.count) f.categories[slot] else "other";
    }
};

// A gender is a cast member's, from its `gender` tag, or a thing's, as the host says.
fn genderOf(cx: eval.Context, r: story.Range) Error![]const u8 {
    const v = try eval.value(cx, r);
    if (v == .ref) return cx.language.genderOf(v.ref);
    const member = cx.story.castMember(.fromRaw(@intCast(v.int))); // safe: the compiler wrote a cast index
    const tag = cx.story.tagNamed(member.tags, "gender") orelse return "other";
    if (tag.values.len == 0) return "other";
    return cx.story.tagValue(tag.values.start).text;
}

/// A value as the player reads it: a number, an item's name, a set's names joined, a text.
fn written(cx: eval.Context, r: story.Range) Error![]const u8 {
    const v = try eval.value(cx, r);
    const e = eval.enumeration(cx.story, r);
    return switch (v) {
        .boolean => |b| if (b) "true" else "false",
        .int => |i| try cx.arena.print("{d}", .{i}),
        .one_of => |i| if (e) |of| itemName(cx.story, of, i) else "",
        .text => |x| try cx.arena.dupe(u8, x),
        .set_of => |set| try joined(cx, set, e),
        // a thing is said through a query the host answers, `{name(target)}`: its handle says nothing
        .ref => "",
    };
}

fn itemName(s: *const story.Story, e: story.EnumId, i: u16) []const u8 {
    const r = s.items(e);
    return if (i < r.len) s.item(r.start + i) else "";
}

fn joined(cx: eval.Context, set: facts.Set, e: ?story.EnumId) Error![]const u8 {
    const en = e orelse return "";
    var out: std.Io.Writer.Allocating = .init(cx.arena);
    var it = set.iterator(.{});
    var first = true;
    while (it.next()) |i| {
        if (!first) out.writer.writeAll(", ") catch return error.OutOfMemory;
        out.writer.writeAll(itemName(cx.story, en, @intCast(i))) catch return error.OutOfMemory; // safe: below max_items
        first = false;
    }
    return out.written();
}

/// The branch an alternative gives now; null once a `once` is used up.
fn alternative(cx: eval.Context, s: story.Slot) ?u8 {
    const fact = s.state.?; // alternatives keep state: validated
    const state = @max(cx.store.get(fact).int, 0);
    const n: i64 = s.arity;
    return switch (s.kind) {
        .sequence => @intCast(@min(state, n - 1)), // safe: below arity
        .cycle => @intCast(@mod(state, n)), // safe: below arity
        .once => if (state < n) @intCast(state) else null, // safe: below arity
        .shuffle => shuffled(cx, fact, s.arity, state),
        .value, .choose, .plural, .gender => unreachable, // unreachable: `fill` handles them
    };
}

/// The state of an alternative at `at` once it has been said.
fn after(s: story.Slot, at: i64) i64 {
    const state = @max(at, 0);
    const n: i64 = s.arity;
    return switch (s.kind) {
        .sequence, .once => @min(state, n - 1) + 1,
        .cycle => @mod(@mod(state, n) + 1, n),
        .shuffle => state +| 1,
        .value, .choose, .plural, .gender => unreachable, // unreachable: they keep no state: validated
    };
}

// The branch at `state` of an order shuffled afresh every round of `arity`, from the seed.
fn shuffled(cx: eval.Context, fact: facts.FactId, arity: u8, state: i64) u8 {
    const round: u64 = @intCast(@divTrunc(state, arity)); // safe: state is not negative
    const seed: u64 = @bitCast(cx.store.get(cx.story.seed()).int);
    var rng = std.Random.SplitMix64.init(seed ^ (round *% 0x9E3779B97F4A7C15) ^ (@as(u64, fact.raw()) << 48));
    var order: [story.max_slots]u8 = undefined;
    for (order[0..arity], 0..) |*o, i| o.* = @intCast(i); // safe: below max_slots
    var i: usize = arity;
    while (i > 1) : (i -= 1) {
        const j: usize = @intCast(rng.next() % i); // safe: below i
        std.mem.swap(u8, &order[i - 1], &order[j]);
    }
    return order[@intCast(@mod(state, arity))]; // safe: below arity
}
