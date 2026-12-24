//! A story's rules sections, fired over a `Watch`.
//!
//! A rule fires its effects when its condition becomes true: it held false
//! when last evaluated and holds now. Each time any condition of a rules
//! section is evaluated, the section fires at most one rule: the first, in
//! the order written, whose condition has just become true; the others that
//! became true with it do not fire, and wait to become true again. What each
//! rule held is kept in the facts (the reserved scope's `rule.<section>.<rule>`),
//! so a restored save remembers it and fires nothing twice; a rule whose
//! condition holds when the story first starts fires at the first step.
//!
//! Rules emit their effects and never apply them, as everything in riverrun
//! does. `step` is one round: the rules that fired, with their effects. The
//! host applies them, which may make other conditions true, and steps again;
//! `settle` runs those rounds for a host that applies effects at once,
//! bounded by a named error so rules that keep firing each other cannot hang.
//! A budget (`Watch.Options.budget`) never splits a section: once one of its
//! rules is evaluated, so is every other that is marked, in the same round.

const std = @import("std");
const facts = @import("../facts.zig");
const story = @import("../story.zig");
const run = @import("../run.zig");
const Watch = @import("Watch.zig");

const Rules = @This();

pub const Error = Watch.Error || error{
    /// `settle` ran `max_rounds` rounds and the rules still fired.
    NoFixedPoint,
};

/// The most rounds `settle` runs before it gives up on rules that keep firing.
pub const max_rounds = 64;

/// A rule that fired, and what it does.
pub const Fired = struct {
    section: story.SectionId,
    /// The rule, by its index in the story's candidates.
    rule: u32,
    name: []const u8,
    tags: story.Range,
    /// Valid until the next step.
    effects: []const facts.Effect,
    /// The story's effects `effects` are, in order: where each is written.
    written: story.Range = .empty,
};

/// A rule: the rules section it is in, and its candidate in the watch.
pub const Rule = struct { section: story.SectionId, candidate: u32 };

watch: Watch,
rules: []Rule,
/// By rules section, its first rule and how many it has.
sections: []struct { id: story.SectionId, first: u32, len: u32 },
touched: std.bit_set.Dynamic,
fired: std.ArrayList(Fired) = .empty,

/// Every rule of `s`, watched over `store`. The story, store, host and owners outlive it.
pub fn init(gpa: std.mem.Allocator, s: *const story.Story, store: facts.Store, host: *const run.Host, owners: *const [facts.max_scopes]u64, options: Watch.Options) Error!Rules {
    var w: Watch = try .init(gpa, s, store, host, owners, options);
    errdefer w.deinit();
    var rules: std.ArrayList(Rule) = .empty;
    errdefer rules.deinit(gpa);
    var sections: std.ArrayList(@typeInfo(@FieldType(Rules, "sections")).pointer.child) = .empty;
    errdefer sections.deinit(gpa);
    for (0..s.len(.sections)) |i| {
        const id: story.SectionId = .fromRaw(@intCast(i)); // safe: below a u32 count
        const sec = s.section(id);
        if (sec.kind != .rules) continue;
        var watched: u32 = 0;
        for (0..sec.candidates.len) |k| watched += @intFromBool(s.candidate(sec.candidates.start + @as(u32, @intCast(k))).migrate == 0); // safe: below a u32 length
        try sections.append(gpa, .{ .id = id, .first = @intCast(rules.items.len), .len = watched }); // safe: below a u32 count
        for (0..sec.candidates.len) |k| {
            const index = sec.candidates.start + @as(u32, @intCast(k)); // safe: below a u32 length
            // a migration runs once, when an older save loads, and is never watched
            if (s.candidate(index).migrate != 0) continue;
            // a rule's watched condition is numbered by its place among the rules
            _ = try w.add(s.candidate(index).when, @intCast(rules.items.len), .{}); // safe: below a u32 count
            try rules.append(gpa, .{ .section = id, .candidate = index });
        }
    }
    var touched: std.bit_set.Dynamic = try .initEmpty(gpa, sections.items.len);
    errdefer touched.deinit(gpa);
    const listed = try rules.toOwnedSlice(gpa);
    errdefer gpa.free(listed);
    return .{ .watch = w, .rules = listed, .sections = try sections.toOwnedSlice(gpa), .touched = touched };
}

pub fn deinit(r: *Rules) void {
    const gpa = r.watch.gpa;
    gpa.free(r.rules);
    gpa.free(r.sections);
    r.touched.deinit(gpa);
    r.fired.deinit(gpa);
    r.watch.deinit();
    r.* = undefined;
}

/// One round: what changed is evaluated, and each rules section touched fires the first of its rules that just
/// became true. Empty when nothing fired. A round that fails has fired nothing and kept nothing: once what it met is
/// put right, the next fires what it would have.
pub fn step(r: *Rules) Error![]const Fired {
    r.fired.clearRetainingCapacity();
    r.watch.met = null;
    r.touched.unsetAll();
    for (try r.watch.evaluate()) |e| r.touched.set(r.sectionOf(e.user));
    errdefer {
        r.watch.again();
        r.fired.clearRetainingCapacity();
    }
    // which rule of a section is the first that became true is known once all of those marked are evaluated
    if (r.watch.more()) {
        var split = r.touched.iterator(.{});
        while (split.next()) |si| {
            const sec = r.sections[si];
            // the watch holds the rules alone, so each one's condition has the rule's own number
            for (sec.first..sec.first + sec.len) |ri| try r.watch.evaluateToo(.fromRaw(@intCast(ri))); // safe: below a u32 count
        }
    }
    const evaluated = r.watch.evaluated.items;
    const s = r.watch.story;
    // what the rules hold and how often each fired, kept back until nothing can fail
    var kept: facts.Ahead = .init(r.watch.view(), r.watch.arena.allocator());
    // the round's effects are applied one after another, so each is worked out over what those before it leave
    var ahead: facts.Ahead = .init(kept.store(), r.watch.arena.allocator());
    var holds: std.bit_set.Dynamic = try .initEmpty(r.watch.arena.allocator(), r.rules.len);
    for (evaluated) |e| if (e.holds) holds.set(e.user);
    var evaluated_now: std.bit_set.Dynamic = try .initEmpty(r.watch.arena.allocator(), r.rules.len);
    for (evaluated) |e| evaluated_now.set(e.user);
    var it = r.touched.iterator(.{});
    while (it.next()) |si| {
        const sec = r.sections[si];
        var fired_here = false;
        for (sec.first..sec.first + sec.len) |ri| {
            const rule = r.rules[ri];
            const c = s.candidate(rule.candidate);
            const was = kept.store().get(c.seen).int != 0;
            // a rule not evaluated this round holds what it held
            const now = if (evaluated_now.isSet(ri)) holds.isSet(ri) else was;
            if (now == was) continue;
            try kept.store().set(c.seen, .{ .int = @intFromBool(now) });
            if (!now or fired_here) continue;
            fired_here = true;
            try r.fire(rule, c, &ahead);
        }
    }
    try kept.commit();
    try r.watch.finish();
    return r.fired.items;
}

/// A new game: its saves are of this version, and no migration has anything to do.
pub fn start(r: *Rules) Error!void {
    const s = r.watch.story;
    try r.watch.store.set(s.versionFact(), .{ .int = s.version() });
}

/// After a save is restored: each migration to a version past the save's and no later than the story's, in the
/// order of their versions and then as written, whose condition holds (or which has none), each worked out over what
/// those before it leave. The save's version is then the story's, so each runs once. Empty for a save of this
/// version. One that fails has fired nothing, and the save is of its version still.
pub fn migrate(r: *Rules) Error![]const Fired {
    r.fired.clearRetainingCapacity();
    r.watch.met = null;
    errdefer r.fired.clearRetainingCapacity();
    const s = r.watch.story;
    const a = r.watch.arena.allocator();
    const saved = r.watch.store.get(s.versionFact()).int;
    if (saved >= s.version()) return r.fired.items;
    var due: std.ArrayList(Rule) = .empty;
    for (0..s.len(.sections)) |i| {
        const id: story.SectionId = .fromRaw(@intCast(i)); // safe: below a u32 count
        const sec = s.section(id);
        if (sec.kind != .rules) continue;
        for (0..sec.candidates.len) |k| {
            const index = sec.candidates.start + @as(u32, @intCast(k)); // safe: below a u32 length
            const to = s.candidate(index).migrate;
            if (to != 0 and to > saved) try due.append(a, .{ .section = id, .candidate = index });
        }
    }
    // stable, so those of one version run as written
    std.mem.sort(Rule, due.items, s, struct {
        fn before(of: *const story.Story, x: Rule, y: Rule) bool {
            return of.candidate(x.candidate).migrate < of.candidate(y.candidate).migrate;
        }
    }.before);
    var kept: facts.Ahead = .init(r.watch.view(), a);
    var ahead: facts.Ahead = .init(kept.store(), a);
    var cx = r.watch.context();
    cx.store = ahead.store();
    for (due.items) |rule| {
        const c = s.candidate(rule.candidate);
        if (try run.eval.condition(cx, c.when)) try r.fire(rule, c, &ahead);
    }
    try kept.store().set(s.versionFact(), .{ .int = s.version() });
    try kept.commit();
    return r.fired.items;
}

/// What of the story the named error the last `step` or `migrate` returned was met at: a rule's condition, or one
/// of its effects.
pub fn metAt(r: *const Rules) ?story.At {
    return r.watch.met;
}

/// Rounds until no rule fires and none is left to evaluate, `apply` given each round's effects to apply before the
/// next. With a budget a round is as many steps as give each marked rule its turn.
pub fn settle(r: *Rules, user: anytype, comptime apply: fn (@TypeOf(user), []const Fired) anyerror!void) (Error || error{ApplyFailed})!u32 {
    var rounds: u32 = 0;
    const turns = if (r.watch.options.budget) |b| r.rules.len / @max(1, b) + 1 else 1;
    while (rounds < max_rounds) : (rounds += 1) {
        var any = false;
        for (0..turns) |_| {
            const fired = try r.step();
            if (fired.len > 0) {
                any = true;
                apply(user, fired) catch return error.ApplyFailed;
            }
            if (!r.watch.more()) break;
        }
        if (!any and !r.watch.more()) return rounds;
    }
    return error.NoFixedPoint;
}

fn sectionOf(r: *const Rules, rule: u32) usize {
    const id = r.rules[rule].section;
    for (r.sections, 0..) |sec, i| if (sec.id.eql(id)) return i;
    unreachable; // unreachable: every rule was listed under its section
}

// Fires `rule`: its visit counted in what the rules keep, the store `ahead` is over, and its effects taken by `ahead`.
fn fire(r: *Rules, rule: Rule, c: story.Candidate, ahead: *facts.Ahead) Error!void {
    const s = r.watch.story;
    try ahead.under.set(c.visits, .{ .int = ahead.under.get(c.visits).int +| 1 });
    const n = s.node(c.entry);
    const written: story.Range = switch (n.step) {
        .effects => |e| e.effects,
        else => .empty,
    };
    const list = try run.eval.effects(r.watch.context(), written, ahead);
    try r.fired.append(r.watch.gpa, .{ .section = rule.section, .rule = rule.candidate, .name = c.name, .tags = c.tags, .effects = list, .written = written });
}
