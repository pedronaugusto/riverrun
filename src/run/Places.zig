//! Where each step of a story is: the section it belongs to and its place
//! in that section's walk. Found once, when a session is made, by walking
//! each section from its entry (and a pool's candidates from theirs) without
//! following a jump or a call, so a step is its own section's however a
//! flow came to it. A line says where it is from here, and the cursors save
//! a step by its section and place.

const std = @import("std");
const story = @import("../story.zig");

const NodeId = story.NodeId;
const SectionId = story.SectionId;

const Places = @This();

/// Each step's section and place, by its node id.
of: std.AutoHashMapUnmanaged(u32, Place) = .empty,
/// Each section's steps in walk order.
order: []std.ArrayList(u32),

/// Its section, its place in that section's walk, and what the walk reached it from.
pub const Place = struct { section: u32, place: u32, from: From };

/// What a section's walk first reached a step from.
pub const From = union(enum) {
    /// The section's entry.
    entry,
    /// A pool's candidate, by its place among the story's candidates.
    candidate: u32,
    /// A step before it, by the way out of that one that leads to it (`waysOut`).
    step: struct { node: u32, way: u8 },
};

/// The most ways out a step has: choices, and the way past them.
pub const max_ways = story.max_choices + 1;

/// Where a step is, as a line says it: its section, and its part where the section it was written in is a part.
pub const Where = struct { section: SectionId, part: ?SectionId };

pub fn init(gpa: std.mem.Allocator, s: *const story.Story) error{OutOfMemory}!Places {
    var p: Places = .{ .order = try gpa.alloc(std.ArrayList(u32), s.len(.sections)) };
    for (p.order) |*o| o.* = .empty;
    errdefer p.deinit(gpa);
    var todo: std.ArrayList(Reached) = .empty;
    defer todo.deinit(gpa);
    for (0..s.len(.sections)) |i| {
        const sec = s.section(.fromRaw(@intCast(i))); // safe: below a u32 count
        if (sec.entry) |entry| try p.walk(gpa, s, @intCast(i), .{ .node = entry.raw(), .from = .entry }, &todo); // safe: below a u32 count
        for (0..sec.candidates.len) |k| {
            const c = sec.candidates.start + @as(u32, @intCast(k)); // safe: below a u32 length
            try p.walk(gpa, s, @intCast(i), .{ .node = s.candidate(c).entry.raw(), .from = .{ .candidate = c } }, &todo); // safe: below a u32 count
        }
    }
    return p;
}

pub fn deinit(p: *Places, gpa: std.mem.Allocator) void {
    p.of.deinit(gpa);
    for (p.order) |*o| o.deinit(gpa);
    gpa.free(p.order);
    p.* = undefined;
}

/// The section and part step `id` was written in, if any section's walk reaches it.
pub fn where(p: *const Places, s: *const story.Story, id: NodeId) ?Where {
    const place = p.of.get(id.raw()) orelse return null;
    const own: SectionId = .fromRaw(place.section);
    const whole = s.section(own).part_of orelse return .{ .section = own, .part = null };
    return .{ .section = whole, .part = own };
}

/// Where the flow goes on within its section from step `id`, by way out: a branch's else then its then, past the
/// choices then each choice's own steps, and else the next step alone. Null where a way runs out, or there is none.
pub fn waysOut(s: *const story.Story, id: NodeId) [max_ways]?NodeId {
    var out: [max_ways]?NodeId = @splat(null);
    switch (s.node(id).step) {
        .choices => |x| {
            out[0] = x.next;
            for (0..x.choices.len) |k| out[k + 1] = s.choice(x.choices.start + @as(u32, @intCast(k))).target; // safe: below max_choices
        },
        .branch => |x| {
            out[0] = x.otherwise;
            out[1] = x.then;
        },
        .line => |x| out[0] = x.next,
        .gather => |x| out[0] = x.next,
        .effects => |x| out[0] = x.next,
        .call => |x| out[0] = x.next,
        .jump, .ret, .end => {},
    }
    return out;
}

const Reached = struct { node: u32, from: From };

// Every step reached from `root` without leaving the section, claimed for `section` in walk order.
fn walk(p: *Places, gpa: std.mem.Allocator, s: *const story.Story, section: u32, root: Reached, todo: *std.ArrayList(Reached)) error{OutOfMemory}!void {
    try todo.append(gpa, root);
    while (todo.pop()) |n| {
        const gop = try p.of.getOrPut(gpa, n.node);
        if (gop.found_existing) continue;
        gop.value_ptr.* = .{ .section = section, .place = @intCast(p.order[section].items.len), .from = n.from }; // safe: below a u32 count
        try p.order[section].append(gpa, n.node);
        const out = waysOut(s, .fromRaw(n.node));
        var k = out.len;
        while (k > 0) {
            k -= 1;
            if (out[k]) |a| try todo.append(gpa, .{ .node = a.raw(), .from = .{ .step = .{ .node = n.node, .way = @intCast(k) } } }); // safe: below max_ways
        }
    }
}
