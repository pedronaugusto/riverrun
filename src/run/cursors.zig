//! Where a session's flows are, saved so they survive a recompiled story.
//!
//! A step is saved by the section it belongs to and its place in that
//! section's walk, with its kind and its line id to check it by. Restored
//! under another version, a step that moved is found again by its line id;
//! one that is gone ends its flow, and the report says so. The facts are
//! saved apart, by their own snapshots.
//!
//! A step with no line id (effects, a branch, a call) is saved by its trail:
//! the line or the choice it comes after, or its section's start, and each
//! step from there to it. It is found by following the trail in the story it
//! is restored into, and is gone where a step on the way is of another kind.
//! One that comes straight after its line has nothing between them that the
//! flow has done, so whatever comes straight after that line now is where the
//! flow goes on. A line that leads on to a step of another section is no way
//! to it there: that step's trail is the one its own section has.
//!
//! A flow holding the line it last handed over saves it too, with what its
//! slots held, so restored it holds the line again, worded as it was: a host
//! can save at any step it is shown, a line in hand among them.
//!
//!     magic    "RRFLOWS\0"
//!     version  u16 (3)
//!     story    u64     the hash of the story it was taken under
//!     flows    max_flows × flow
//!     flow     state u8 (0 stopped, 1 telling, 2 ended); when telling:
//!              at anchor, effect_at u32, depth u8, depth × frame, hand anchor;
//!              when a hand: slots u8, slots × slot
//!     frame    back anchor, effect_at u32, pool u8; when a pool:
//!              section str, given u8, picks u8, picks × candidate name str
//!     slot     value text, branch u8 (255 none), category text
//!     text     u32 length, then that many bytes
//!     anchor   present u8; when present: section str, place u32, kind u8, line u64; when the line is 0, a trail
//!     trail    after u64 (a line's or a choice's id; 0 for the section's start), candidate str (from the section's
//!              start, a pool's candidate; else empty), steps u32, steps × (way out u8, kind u8), the step last
//!     str      u16 length, then that many bytes

const std = @import("std");
const story = @import("../story.zig");
const flow_ = @import("flow.zig");
const text = @import("text.zig");
const Places = @import("Places.zig");

const NodeId = story.NodeId;
const SectionId = story.SectionId;

pub const magic = "RRFLOWS\x00".*;
pub const version: u16 = 3;
/// A branch slot that writes none: a `once` used up.
const no_branch: u8 = 255;

pub const SaveError = error{
    OutOfMemory,
    /// A flow owes an action's outcome: give it before saving.
    AwaitingOutcome,
};

pub const RestoreError = error{
    OutOfMemory,
    /// Bytes that are not a save of flows, or are cut short.
    BadCursors,
    UnsupportedVersion,
};

/// What a restore could not keep.
pub const Report = struct {
    /// Taken under the story it is restored into.
    same_story: bool,
    /// Steps found again, by their line id or their trail, after they moved.
    moved: u8 = 0,
    /// Flows ended because a step they were at is gone.
    lost: u8 = 0,
    /// Pool candidates no longer in their pool, left out.
    dropped: u8 = 0,
    /// Lines a flow held that are gone from the story: their flows go on from where they were, holding none.
    released: u8 = 0,
};

/// The line id a step is checked by: a line's, or the first choice's; 0 for other steps.
fn lineOf(s: *const story.Story, id: NodeId) u64 {
    return switch (s.node(id).step) {
        .line => |x| s.text(x.text).line.raw(),
        .choices => |x| s.text(s.choice(x.choices.start).text).line.raw(),
        else => 0,
    };
}

fn kindOf(s: *const story.Story, id: NodeId) u8 {
    return @backingInt(@as(story.format.NodeKind, s.node(id).step));
}

/// Where each of `flows` is in `s`, as bytes; `places` are the story's.
pub fn save(gpa: std.mem.Allocator, s: *const story.Story, places: *const Places, flows: []const flow_.Flow) SaveError![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    const w: Writer = .{ .gpa = gpa, .out = &out };
    try w.bytes(&magic);
    try w.int(u16, version);
    try w.int(u64, s.hash());
    for (flows) |*f| {
        if (f.pending == .outcomes) return error.AwaitingOutcome;
        try w.int(u8, if (!f.started) 0 else if (f.ended) 2 else 1);
        if (!f.started or f.ended) continue;
        const at: ?NodeId = if (f.pending == .choices) f.pending.choices.node else f.at;
        // the line in hand is where the flow came to the step after it from
        try w.anchor(s, places, at, if (f.hand) |h| h.node else null);
        try w.int(u32, if (f.pending == .choices) 0 else f.effect_at);
        try w.int(u8, f.depth);
        for (f.frames[0..f.depth]) |fr| try w.frame(s, places, fr);
        try w.hand(s, places, f.hand);
    }
    return out.toOwnedSlice(gpa);
}

const Writer = struct {
    gpa: std.mem.Allocator,
    out: *std.ArrayList(u8),

    fn bytes(w: Writer, b: []const u8) error{OutOfMemory}!void {
        try w.out.appendSlice(w.gpa, b);
    }

    fn int(w: Writer, comptime T: type, v: T) error{OutOfMemory}!void {
        var b: [@sizeOf(T)]u8 = undefined;
        std.mem.writeInt(T, &b, v, .little);
        try w.bytes(&b);
    }

    fn str(w: Writer, s: []const u8) error{OutOfMemory}!void {
        try w.int(u16, @intCast(s.len)); // safe: names are at most a few hundred bytes
        try w.bytes(s);
    }

    fn text(w: Writer, s: []const u8) error{OutOfMemory}!void {
        try w.int(u32, @intCast(s.len)); // safe: a slot's words, far below a u32
        try w.bytes(s);
    }

    // Step `at`; `after` the line the flow came straight to it from, where that is known.
    fn anchor(w: Writer, s: *const story.Story, places: *const Places, at: ?NodeId, after: ?NodeId) error{OutOfMemory}!void {
        const id = at orelse return w.int(u8, 0);
        const place = places.of.get(id.raw()) orelse return w.int(u8, 0);
        try w.int(u8, 1);
        try w.str(s.section(.fromRaw(place.section)).name);
        try w.int(u32, place.place);
        try w.int(u8, kindOf(s, id));
        const line = lineOf(s, id);
        try w.int(u64, line);
        if (line != 0) return;
        const held = after orelse return w.trail(s, places, id);
        // a step is found among its own section's, where a line that leads on to another's (a label there) is not
        const from = places.of.get(held.raw()) orelse return w.trail(s, places, id);
        if (from.section != place.section) return w.trail(s, places, id);
        try w.int(u64, lineOf(s, held));
        try w.str("");
        try w.int(u32, 1);
        try w.bytes(&.{ 0, kindOf(s, id) });
    }

    // How step `id` is reached from the nearest line or choice before it, or from its section's start.
    fn trail(w: Writer, s: *const story.Story, places: *const Places, id: NodeId) error{OutOfMemory}!void {
        var steps: u32 = 1;
        var first = id.raw();
        while (true) : (steps += 1) switch (places.of.get(first).?.from) { // a walk places each step it reached one from
            .step => |x| if (lineOf(s, .fromRaw(x.node)) != 0) break else {
                first = x.node;
            },
            .entry, .candidate => break,
        };
        var way: u8 = 0;
        switch (places.of.get(first).?.from) {
            .entry => {
                try w.int(u64, 0);
                try w.str("");
            },
            .candidate => |c| {
                try w.int(u64, 0);
                try w.str(s.candidate(c).name);
            },
            // after choices, a choice's own steps are found by its id, however its choices are ordered
            .step => |x| {
                const from: NodeId = .fromRaw(x.node);
                const taken = s.node(from).step == .choices and x.way > 0;
                try w.int(u64, if (taken) s.text(s.choice(s.node(from).step.choices.choices.start + x.way - 1).text).line.raw() else lineOf(s, from));
                try w.str("");
                way = @intFromBool(taken);
            },
        }
        try w.int(u32, steps);
        const list = try w.out.addManyAsSlice(w.gpa, 2 * @as(usize, steps));
        var step = id.raw();
        var k: usize = steps;
        while (k > 0) {
            k -= 1;
            list[2 * k + 1] = kindOf(s, .fromRaw(step));
            list[2 * k] = if (k == 0) way else places.of.get(step).?.from.step.way;
            if (k > 0) step = places.of.get(step).?.from.step.node;
        }
    }

    fn hand(w: Writer, s: *const story.Story, places: *const Places, held: ?flow_.Hand) error{OutOfMemory}!void {
        const h = held orelse return w.int(u8, 0);
        if (places.of.get(h.node.raw()) == null) return w.int(u8, 0);
        try w.anchor(s, places, h.node, null);
        // restored where its slots changed and not asked for since: saved without them, to be filled afresh again
        const filled = if (h.filled) |*x| x else return w.int(u8, 0);
        try w.int(u8, filled.count);
        for (0..filled.count) |k| {
            try w.text(filled.values[k]);
            try w.int(u8, filled.branches[k] orelse no_branch);
            try w.text(filled.categories[k]);
        }
    }

    fn frame(w: Writer, s: *const story.Story, places: *const Places, fr: flow_.Frame) error{OutOfMemory}!void {
        try w.anchor(s, places, fr.back, null);
        try w.int(u32, fr.effect_at);
        const p = fr.pool orelse return w.int(u8, 0);
        try w.int(u8, 1);
        try w.str(s.section(p.section).name);
        try w.int(u8, p.given);
        try w.int(u8, p.picks.len);
        for (p.picks.slice()) |c| try w.str(s.candidate(c).name);
    }
};

/// Puts the session's flows where `bytes` says, in this story, whose `places` are given; what could not be kept
/// is reported.
pub fn restore(gpa: std.mem.Allocator, s: *const story.Story, places: *const Places, flows: []flow_.Flow, bytes: []const u8) RestoreError!Report {
    var r: Reader = .{ .b = bytes };
    if (!std.mem.eql(u8, try r.take(magic.len), &magic)) return error.BadCursors;
    const saved = try r.int(u16);
    if (saved != version) return error.UnsupportedVersion;
    var report: Report = .{ .same_story = try r.int(u64) == s.hash() };
    // Read whole before anything changes, so a refused save leaves the session as it was.
    const read = try gpa.alloc(flow_.Flow, flows.len);
    defer gpa.free(read);
    for (read, flows) |*f, into| {
        f.* = .{ .id = into.id, .arena = undefined };
        try readFlow(&r, s, places, f, &report);
    }
    if (r.at != bytes.len) return error.BadCursors;
    // a held line's words, out of the save and into its flow's arena, where a step's words live
    for (read, flows) |*from, *into| if (from.hand) |*h| if (h.filled) |*filled| {
        const a = into.arena.allocator();
        for (filled.values[0..filled.count], filled.categories[0..filled.count]) |*v, *c| {
            v.* = try a.dupe(u8, v.*);
            c.* = try a.dupe(u8, c.*);
        }
    };
    for (flows, read) |*into, from| {
        const arena = into.arena;
        into.* = from;
        into.arena = arena;
    }
    return report;
}

fn readFlow(r: *Reader, s: *const story.Story, places: *const Places, f: *flow_.Flow, report: *Report) RestoreError!void {
    switch (try r.int(u8)) {
        0 => return,
        2 => {
            f.started = true;
            f.ended = true;
            return;
        },
        1 => {},
        else => return error.BadCursors,
    }
    f.started = true;
    const at = try r.position(s, places, report);
    f.effect_at = at.effect_at;
    const depth = try r.int(u8);
    if (depth > story.max_call_depth) return error.BadCursors;
    var lost = at.lost;
    f.at = at.node;
    for (0..depth) |_| {
        const fr = try r.frame(s, places, report);
        lost = lost or fr.lost;
        f.frames[f.depth] = fr.frame;
        f.depth += 1;
    }
    f.hand = try readHand(r, s, places, report);
    if (f.hand) |h| if (places.where(s, h.node)) |w| {
        f.in = w.part orelse w.section;
    };
    if (lost) {
        f.reset();
        report.lost += 1;
    }
}

// The line a flow held, found in this story; its slots as they were filled where the line still has them.
fn readHand(r: *Reader, s: *const story.Story, places: *const Places, report: *Report) RestoreError!?flow_.Hand {
    const at = try r.anchor(s, places, report);
    if (at.node == null and !at.lost) return null;
    const count = try r.int(u8);
    if (count > story.max_slots) return error.BadCursors;
    var filled: text.Filled = .{ .count = count };
    for (0..count) |k| {
        filled.values[k] = try r.text();
        const branch = try r.int(u8);
        filled.branches[k] = if (branch == no_branch) null else branch;
        filled.categories[k] = try r.text();
    }
    const node = at.node orelse {
        report.released +|= 1;
        return null;
    };
    const l = switch (s.node(node).step) {
        .line => |l| l,
        else => return error.BadCursors,
    };
    return .{ .node = node, .filled = if (s.text(l.text).slots.len == count) filled else null };
}

fn effectsLen(s: *const story.Story, n: NodeId) u32 {
    return switch (s.node(n).step) {
        .effects => |x| x.effects.len,
        else => 0,
    };
}

// A saved step in this story. `other` when it is not the step saved but what now comes straight after the same line.
const Found = struct { node: ?NodeId, lost: bool = false, other: bool = false };

const gone: Found = .{ .node = null, .lost = true };

// Where a flow, or a frame, goes on: a step, and the effect to go on from in an effects step.
const Position = struct { node: ?NodeId, effect_at: u32, lost: bool };

const Trail = struct {
    /// The line or the choice the first step comes after; null at the section's start.
    after: ?story.LineId,
    candidate: []const u8,
    /// Each step's way out of the one before it, then its kind.
    steps: []const u8,

    fn follow(t: Trail, s: *const story.Story, places: *const Places, section: SectionId) Found {
        const last = t.steps.len / 2 - 1;
        var at: ?NodeId = switch (t.start(s, places, section)) {
            .none => return gone,
            .goes_to => |n| n,
        };
        for (0..last + 1) |k| {
            if (k > 0) {
                const way = t.steps[2 * k];
                if (way >= Places.max_ways) return gone;
                at = Places.waysOut(s, at.?)[way]; // the step before was found
            }
            const node = at orelse return if (last == 0) .{ .node = null, .other = true } else gone;
            if (kindOf(s, node) != t.steps[2 * k + 1]) return if (last == 0) .{ .node = node, .other = true } else gone;
        }
        return .{ .node = at };
    }

    // What the trail's first step is reached from, in this story: where that leads now.
    fn start(t: Trail, s: *const story.Story, places: *const Places, section: SectionId) union(enum) { none, goes_to: ?NodeId } {
        const after = t.after orelse {
            if (t.candidate.len == 0) return .{ .goes_to = s.section(section).entry };
            const c = candidateNamed(s, section, t.candidate) orelse return .none;
            return .{ .goes_to = s.candidate(c).entry };
        };
        for (places.order[section.raw()].items) |n| switch (s.node(.fromRaw(n)).step) {
            .line => |x| if (s.text(x.text).line.eql(after)) return .{ .goes_to = x.next },
            .choices => |x| for (0..x.choices.len) |k| {
                const c = s.choice(x.choices.start + @as(u32, @intCast(k))); // safe: below max_choices
                if (s.text(c.text).line.eql(after)) return .{ .goes_to = if (t.steps[0] == 0) x.next else c.target };
            },
            else => {},
        };
        return .none;
    }
};

const Reader = struct {
    b: []const u8,
    at: usize = 0,

    fn take(r: *Reader, n: usize) RestoreError![]const u8 {
        if (r.b.len - r.at < n) return error.BadCursors;
        defer r.at += n;
        return r.b[r.at..][0..n];
    }

    fn int(r: *Reader, comptime T: type) RestoreError!T {
        return std.mem.readInt(T, (try r.take(@sizeOf(T)))[0..@sizeOf(T)], .little);
    }

    fn str(r: *Reader) RestoreError![]const u8 {
        return r.take(try r.int(u16));
    }

    fn text(r: *Reader) RestoreError![]const u8 {
        return r.take(try r.int(u32));
    }

    // A saved step and the effect to go on from in it. Part of a run of effects is no place in another step.
    fn position(r: *Reader, s: *const story.Story, places: *const Places, report: *Report) RestoreError!Position {
        const found = try r.anchor(s, places, report);
        const effect_at = try r.int(u32);
        if (found.other and effect_at > 0) return .{ .node = null, .effect_at = 0, .lost = true };
        const within = if (found.node) |n| effect_at <= effectsLen(s, n) else false;
        return .{ .node = found.node, .effect_at = if (within) effect_at else 0, .lost = found.lost };
    }

    // A saved step found in this story: where it was, else by its line id in its section; one with none by its trail.
    fn anchor(r: *Reader, s: *const story.Story, places: *const Places, report: *Report) RestoreError!Found {
        switch (try r.int(u8)) {
            0 => return .{ .node = null },
            1 => {},
            else => return error.BadCursors,
        }
        const name = try r.str();
        const place = try r.int(u32);
        const kind = try r.int(u8);
        const line = try r.int(u64);
        const led: ?Trail = if (line == 0) try r.trail() else null;
        const section = s.sectionNamed(name) orelse return gone;
        if (led) |t| {
            const found = t.follow(s, places, section);
            if (found.node) |n| if (places.of.get(n.raw())) |now| if (now.place != place) {
                report.moved +|= 1;
            };
            return found;
        }
        const order = places.order[section.raw()].items;
        if (place < order.len and fits(s, order[place], kind, line)) return .{ .node = .fromRaw(order[place]) };
        for (order) |n| if (fits(s, n, kind, line)) {
            report.moved +|= 1;
            return .{ .node = .fromRaw(n) };
        };
        return gone;
    }

    fn trail(r: *Reader) RestoreError!Trail {
        const after: ?story.LineId = story.LineId.fromRaw(try r.int(u64)) catch null; // zero: from the section's start
        const candidate = try r.str();
        const steps = try r.int(u32);
        if (steps == 0 or steps > (r.b.len - r.at) / 2) return error.BadCursors;
        return .{ .after = after, .candidate = candidate, .steps = try r.take(2 * @as(usize, steps)) };
    }

    fn frame(r: *Reader, s: *const story.Story, places: *const Places, report: *Report) RestoreError!struct { frame: flow_.Frame, lost: bool } {
        const back = try r.position(s, places, report);
        var fr: flow_.Frame = .{ .back = back.node, .effect_at = back.effect_at };
        switch (try r.int(u8)) {
            0 => return .{ .frame = fr, .lost = back.lost },
            1 => {},
            else => return error.BadCursors,
        }
        const name = try r.str();
        const given = try r.int(u8);
        const count = try r.int(u8);
        if (count > story.max_pick or given > count) return error.BadCursors;
        const section = s.sectionNamed(name);
        var p: flow_.Frame.Pool = .{ .section = section orelse .fromRaw(0), .picks = .{} };
        for (0..count) |k| {
            const candidate = try r.str();
            const found = if (section) |sec| candidateNamed(s, sec, candidate) else null;
            if (found) |c| {
                p.picks.list[p.picks.len] = c;
                p.picks.len += 1;
                if (k < given) p.given += 1;
            } else report.dropped +|= 1;
        }
        if (section == null) return .{ .frame = fr, .lost = true };
        fr.pool = p;
        return .{ .frame = fr, .lost = back.lost };
    }
};

fn fits(s: *const story.Story, n: u32, kind: u8, line: u64) bool {
    const id: NodeId = .fromRaw(n);
    return kindOf(s, id) == kind and lineOf(s, id) == line;
}

fn candidateNamed(s: *const story.Story, section: SectionId, name: []const u8) ?u32 {
    const sec = s.section(section);
    if (sec.kind != .pool) return null;
    for (0..sec.candidates.len) |k| {
        const i = sec.candidates.start + @as(u32, @intCast(k)); // safe: below a u32 length
        if (std.mem.eql(u8, s.candidate(i).name, name)) return i;
    }
    return null;
}
