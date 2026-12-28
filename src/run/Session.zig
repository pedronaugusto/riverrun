//! A story being told: its flows, walked step by step over the host's facts.
//!
//! `next` walks a flow until it has something for the host: a line, choices,
//! effects, an action, or the end. Branches, gathers, jumps, calls and pools
//! are walked through on the way. Nothing the story does is applied here:
//! effects are handed to the host, which applies them as it likes. The only
//! facts the session writes are its own, in the reserved scope: visits,
//! alternatives, pools' memory and the turn.

const std = @import("std");
const aegis = @import("aegis");
const facts = @import("../facts.zig");
const story_ = @import("../story.zig");
const eval = @import("eval.zig");
const text = @import("text.zig");
const pool = @import("pool.zig");
const flow_ = @import("flow.zig");
const cursors = @import("cursors.zig");
const Places = @import("Places.zig");
const host_ = @import("host.zig");
const Host = host_.Host;

const Session = @This();
const Flow = flow_.Flow;
const Frame = flow_.Frame;
const NodeId = story_.NodeId;

/// The most flows a session holds.
pub const max_flows = flow_.max_flows;
pub const max_call_depth = story_.max_call_depth;

/// A flow, by its place in the session.
pub const FlowId = aegis.id.Id(enum { flow }, u8);

pub const Error = text.Error || pool.Error || error{
    /// A flow id at or past `max_flows`.
    TooManyFlows,
    FlowNotStarted,
    /// Calls, interruptions and pools nested past `max_call_depth`.
    CallTooDeep,
    /// Choices are offered: `choose` before `next`.
    AwaitingChoice,
    /// An action's outcome is owed: `outcome` before `next`.
    AwaitingOutcome,
    /// `choose` with no choices offered.
    NoChoicePending,
    NoSuchChoice,
    ChoiceClosed,
    /// `outcome` with none owed.
    NoOutcomePending,
    /// One step's effects call more actions with an outcome than `flow.max_outcomes`.
    TooManyOutcomes,
    /// `next` walked `Options.max_walk` steps with nothing to say: jumps in a loop.
    NoProgress,
};

pub const Options = struct {
    /// The most steps one `next` walks through before it gives up on a story that says nothing.
    max_walk: u32 = 100_000,
    /// What answers registered kinds' builtins, for a session that tells their sections.
    builtins: ?eval.Builtins = null,
    /// Plural categories and things' genders, for the words plural and gender slots choose.
    language: eval.Language = .{},
};

/// What a flow has for the host. Its slices are valid until the flow's next `next`.
pub const Step = union(enum) {
    line: Line,
    choices: []const Choice,
    /// Effects reached on their own, to apply now.
    effects: []const facts.Effect,
    /// An action with an outcome: perform it, then give `outcome`.
    action: Action,
    end,
};

pub const Action = struct {
    call: facts.Call,
    /// Where it was reached and whose facts it is about, as a query is told.
    context: host_.Context,
};

pub const Line = struct {
    id: story_.LineId,
    /// The section it is written in, however the flow came to it: through a jump, a call, an interruption or a pool.
    section: story_.SectionId,
    /// The part of that section it is written in, `section.part`, which is a section of its own; null outside a
    /// part, and for a pool's candidate, which is its pool's.
    part: ?story_.SectionId,
    /// Null for narration.
    speaker: ?story_.CastId,
    text: []const u8,
    /// What the game is told about some of `text`, or about one place in it, in the order they open.
    marks: []const text.Mark = &.{},
    tags: story_.Range,
    /// To apply if the line is delivered, and only then.
    effects: []const facts.Effect,
};

pub const Choice = struct {
    id: story_.LineId,
    text: []const u8,
    /// As a line's.
    marks: []const text.Mark = &.{},
    /// A closed choice is offered so it can be shown locked; it cannot be chosen.
    open: bool,
    tags: story_.Range,
};

gpa: std.mem.Allocator,
story: *const story_.Story,
words: *const story_.Strings,
store: facts.Store,
host: *const Host,
options: Options,
flows: []Flow,
/// Where each step is: the section a line says, and what the cursors save a step by.
places: Places,
/// The host's handle for whose facts each scope holds, by scope: what a call's context says.
owners: [facts.max_scopes]u64 = @splat(0),

/// A session over `s`, with its words, facts and bound host; all outlive it.
pub fn init(gpa: std.mem.Allocator, s: *const story_.Story, words: *const story_.Strings, store: facts.Store, host: *const Host, options: Options) error{ OutOfMemory, HostNotBound }!Session {
    if (!host.serves(s)) return error.HostNotBound;
    var places: Places = try .init(gpa, s);
    errdefer places.deinit(gpa);
    const flows = try gpa.alloc(Flow, max_flows);
    for (flows, 0..) |*f, i| f.* = .{ .id = @intCast(i), .arena = .init(gpa) }; // safe: below max_flows
    return .{ .gpa = gpa, .story = s, .words = words, .store = store, .host = host, .options = options, .flows = flows, .places = places };
}

pub fn deinit(s: *Session) void {
    for (s.flows) |*f| f.arena.deinit();
    s.gpa.free(s.flows);
    s.places.deinit(s.gpa);
    s.* = undefined;
}

/// Begins `flow` at `section`, ending whatever it was telling.
pub fn start(s: *Session, id: FlowId, section: story_.SectionId) Error!void {
    const f = try s.flowAt(id);
    f.reset();
    f.started = true;
    try s.enter(f, section, null);
}

/// Ends `flow`; it can be started again.
pub fn stop(s: *Session, id: FlowId) Error!void {
    (try s.flowAt(id)).reset();
}

/// Runs `section` in `flow` as a call, then goes back to where the flow was:
/// the step after the one being delivered, or the choices it was offering. One that fails leaves the flow as it was.
pub fn interrupt(s: *Session, id: FlowId, section: story_.SectionId) Error!void {
    const f = try s.startedFlow(id);
    if (f.pending == .outcomes) return error.AwaitingOutcome;
    f.met = null;
    // a flow that has ended has nowhere to go back to
    try s.enter(f, section, if (f.ended) null else switch (f.pending) {
        .choices => |p| .{ .back = p.node, .from = f.in, .interrupted = true },
        else => .{ .back = f.at, .effect_at = f.effect_at, .from = f.in, .interrupted = true },
    });
    f.ended = false;
    f.pending = .none;
    f.hand = null;
}

/// What `flow` has next for the host.
pub fn next(s: *Session, id: FlowId) Error!Step {
    const f = try s.startedFlow(id);
    switch (f.pending) {
        .none => {},
        .choices => return error.AwaitingChoice,
        .outcomes => return error.AwaitingOutcome,
    }
    f.hand = null;
    f.met = null;
    f.told_effects = .empty;
    _ = f.arena.reset(.retain_capacity);
    if (f.ended) return .end;
    var walked: u32 = 0;
    while (walked < s.options.max_walk) : (walked += 1) {
        const at = f.at orelse {
            if (try s.handBack(f)) continue;
            f.ended = true;
            f.ended_within = 0;
            f.told = null;
            return .end;
        };
        if (try s.walk(f, at)) |step| {
            f.told = if (step == .end) null else at;
            return step;
        }
    }
    return error.NoProgress;
}

/// The line `next` last handed over, while `flow` holds it: until its next `next`, `start`, `stop` or
/// `interrupt`; null when the last step was not a line. Its words are worded again from its slots as they were
/// filled, so they read as they did; its effects are worked out again from the facts as they are now. Cursors saved
/// while a line is held hold it again once restored, so a host that saves with a line in hand takes it up here, and
/// `next` goes on after it as it would have.
pub fn held(s: *Session, id: FlowId) Error!?Line {
    const f = try s.startedFlow(id);
    const hand = f.hand orelse return null;
    const n = s.story.node(hand.node);
    const l = n.step.line;
    const cx = s.evaluation(f);
    // its outcomes were owed when it was handed over, and are owed or given still
    const list = try emitted(cx, l.effects);
    if (hand.filled == null) f.hand.?.filled = try text.fill(cx, s.words, l.text);
    const worded = try text.write(cx.arena, s.story, s.words, l.text, &f.hand.?.filled.?);
    return s.lineOf(hand.node, l, &worded, n.tags, list);
}

/// Takes choice `i` of those `next` offered.
pub fn choose(s: *Session, id: FlowId, i: usize) Error!void {
    const f = try s.startedFlow(id);
    if (f.pending != .choices) return error.NoChoicePending;
    const p = f.pending.choices;
    if (i >= p.len) return error.NoSuchChoice;
    if (!p.open[i]) return error.ChoiceClosed;
    const at = s.story.node(p.node).step.choices;
    const c = s.story.choice(at.choices.start + p.offered[i]);
    try count(s.store, c.visits);
    f.at = c.target;
    f.pending = .none;
}

/// The choices `next` offered, offered again as the facts now hold them: their conditions evaluated anew, a
/// choice opened or closed by what the host wrote since. For a host whose facts change while its player chooses;
/// the next `next` offers them, and goes past them as it would when none is open.
pub fn offerAgain(s: *Session, id: FlowId) Error!void {
    const f = try s.startedFlow(id);
    if (f.pending != .choices) return error.NoChoicePending;
    f.at = f.pending.choices.node;
    f.pending = .none;
}

/// Where `flow` is: the step it goes on from, which is the step a named error `next` returned is about; null when
/// it hands back, or has ended.
pub fn cursor(s: *Session, id: FlowId) Error!?story_.NodeId {
    return (try s.flowAt(id)).at;
}

/// The section, or the part of one, `flow` ended in, by `-> end` or by running out of it: one whose last step is a
/// call ran out where it called, not in what it called, and one interrupted where it was interrupted. For a host
/// whose mechanic goes on from there. Null while the flow has not ended, and where the cursors it was restored from
/// do not say: where a call was made they keep only as the step it goes back to.
pub fn endedIn(s: *Session, id: FlowId) Error!?story_.SectionId {
    const f = try s.flowAt(id);
    return if (f.ended) f.in else null;
}

/// How many places `flow` was interrupted at and has yet to go back to; once it has ended, how many it ended without
/// going back to, which only `-> end` leaves. For a host that interrupts a flow with several scenes, one to go back
/// to another: which of them the flow has come to, though one said nothing. Interruptions a flow was within when its
/// cursors were saved are not counted once they are restored.
pub fn interruptions(s: *Session, id: FlowId) Error!u8 {
    const f = try s.flowAt(id);
    return if (f.ended) f.ended_within else f.interruptions();
}

/// The step `next` last handed over (a line, choices, effects or an action): where what the host does with it is
/// written, an effect it applies among them; null before any, or after a start, a stop or the end.
pub fn told(s: *Session, id: FlowId) Error!?story_.NodeId {
    return (try s.flowAt(id)).told;
}

/// The story's effects the step `next` last handed over emits (a line's, an effects step's, an action), as a range
/// of the story's effects in the order they were handed over: where each is written, for a host that places an
/// error it meets applying one (`story.At.effect`). Empty for a step that emits none.
pub fn toldEffects(s: *Session, id: FlowId) Error!story_.Range {
    return (try s.flowAt(id)).told_effects;
}

/// What of the story the named error `flow`'s last `next`, `start` or `interrupt` returned was met at: the effect
/// being worked out, the condition or value being evaluated, or else the step the flow goes on from (`cursor`);
/// null where the flow is at no step.
pub fn metAt(s: *Session, id: FlowId) Error!?story_.At {
    const f = try s.flowAt(id);
    if (f.met) |m| return m;
    return if (f.at) |n| .{ .step = n } else null;
}

/// The outcome of the action `next` handed over: written into its result fact, and the flow goes on.
pub fn outcome(s: *Session, id: FlowId, v: facts.Value) Error!void {
    const f = try s.startedFlow(id);
    if (f.pending != .outcomes) return error.NoOutcomePending;
    const o = &f.pending.outcomes;
    try s.store.set(o.list[o.given], v);
    o.given += 1;
    if (o.given == o.len) f.pending = .none;
}

/// Where every flow is, as bytes that survive a recompiled story: see `cursors`.
pub fn saveCursors(s: *Session, gpa: std.mem.Allocator) cursors.SaveError![]u8 {
    return cursors.save(gpa, s.story, &s.places, s.flows);
}

/// Puts every flow where a save says; a step gone from the story ends its flow, and the report says so.
pub fn restoreCursors(s: *Session, gpa: std.mem.Allocator, bytes: []const u8) cursors.RestoreError!cursors.Report {
    return cursors.restore(gpa, s.story, &s.places, s.flows, bytes);
}

/// Says whose facts `scope` holds: the host's handle, handed to every query and action.
pub fn setOwner(s: *Session, scope: facts.ScopeId, owner: u64) void {
    s.owners[scope.raw()] = owner;
}

/// The context a call from `flow` is made in.
pub fn context(s: *const Session, id: FlowId) host_.Context {
    return .{ .flow = id.raw(), .owners = &s.owners };
}

/// How a speaker is shown, as the string table words it: the table's own bytes, or in `arena` where they are escaped
/// there.
pub fn speaker(s: *const Session, arena: std.mem.Allocator, cast: story_.CastId) error{OutOfMemory}!?[]const u8 {
    return s.words.words(arena, s.story.castMember(cast).display);
}

/// The flow `id`, for tools that inspect a session.
pub fn flowAt(s: *Session, id: FlowId) Error!*Flow {
    if (id.compare(.fromRaw(max_flows)) != .lt) return error.TooManyFlows;
    return &s.flows[id.raw()];
}

fn startedFlow(s: *Session, id: FlowId) Error!*Flow {
    const f = try s.flowAt(id);
    if (!f.started) return error.FlowNotStarted;
    return f;
}

fn evaluation(s: *Session, f: *Flow) eval.Context {
    return .{ .story = s.story, .store = s.store, .host = s.host, .call = s.context(.fromRaw(f.id)), .arena = f.arena.allocator(), .builtins = s.options.builtins, .language = s.options.language, .met = &f.met };
}

// One step of the walk: a step for the host, or null to keep walking.
fn walk(s: *Session, f: *Flow, at: NodeId) Error!?Step {
    const n = s.story.node(at);
    if (s.places.where(s.story, at)) |w| f.in = w.part orelse w.section;
    switch (n.step) {
        .line => |l| {
            // made first, so a named error in its words or effects leaves the flow at the line it is about; a line
            // whose words came out empty is not handed over, and the walk goes on
            const said = try s.line(f, at, l, n.tags);
            f.at = l.next;
            return said;
        },
        .choices => |c| {
            if (try s.offer(f, at, c.choices)) |list| return .{ .choices = list };
            f.at = c.next;
        },
        .branch => |b| f.at = if (try eval.condition(s.evaluation(f), b.cond)) b.then else b.otherwise,
        .gather => |g| {
            if (g.visits) |v| try count(s.store, v);
            f.at = g.next;
        },
        .effects => |e| return s.effects(f, e.effects, e.next),
        .jump => |section| try s.enter(f, section, null),
        .call => |c| try s.enter(f, c.section, .{ .back = c.next, .from = f.in }),
        .ret => f.at = null,
        .end => {
            f.at = null;
            f.ended_within = f.interruptions();
            f.depth = 0;
            f.ended = true;
            return .end;
        },
    }
    return null;
}

// Into a section, to go back to `back` once it has run where it is called: its visit counted, a pool's candidates
// chosen. One that fails has counted nothing and leaves the flow where it was.
fn enter(s: *Session, f: *Flow, id: story_.SectionId, back: ?Frame) Error!void {
    const section = s.story.section(id);
    const frames = @as(usize, @intFromBool(back != null)) + @intFromBool(section.kind == .pool);
    if (f.depth + frames > max_call_depth) return error.CallTooDeep;
    var picks: pool.Picks = .{};
    if (section.kind == .pool) {
        var cx = s.evaluation(f);
        var ahead: facts.Ahead = .init(s.store, cx.arena);
        cx.store = ahead.store();
        if (section.visits) |v| try count(cx.store, v);
        picks = try pool.pick(cx, section);
        try ahead.commit();
    } else if (section.visits) |v| try count(s.store, v);
    if (back) |frame| push(f, frame);
    if (section.kind == .pool) push(f, .{ .back = null, .pool = .{ .section = id, .picks = picks } });
    f.effect_at = 0;
    f.at = section.entry;
    f.in = id;
}

// The flow ran out of steps: the next of a pool's candidates, or back to
// where a call or an interruption began. False when nothing is left.
fn handBack(s: *Session, f: *Flow) Error!bool {
    while (f.depth > 0) {
        const top = &f.frames[f.depth - 1];
        if (top.pool) |*p| {
            if (p.given < p.picks.len) {
                f.at = s.story.candidate(p.picks.list[p.given]).entry;
                f.effect_at = 0;
                p.given += 1;
                return true;
            }
        }
        f.depth -= 1;
        if (top.pool == null) f.in = top.from;
        if (top.back) |b| {
            f.at = b;
            f.effect_at = top.effect_at;
            return true;
        }
    }
    return false;
}

fn push(f: *Flow, frame: Frame) void {
    f.frames[f.depth] = frame;
    f.depth += 1;
}

fn count(store: facts.Store, visits: facts.FactId) Error!void {
    try store.set(visits, .{ .int = store.get(visits).int +| 1 });
}

const LineStep = @FieldType(story_.Node.Step, "line");

// A line, or null where its words came out empty (a `{once: …}` used up, a branch with no words): a game is never
// handed a line with nothing to say, and a line not delivered applies none of its effects, so they are not worked
// out either.
fn line(s: *Session, f: *Flow, at: NodeId, l: LineStep, tags: story_.Range) Error!?Step {
    const cx = s.evaluation(f);
    const filled = try text.fill(cx, s.words, l.text);
    const worded = try text.write(cx.arena, s.story, s.words, l.text, &filled);
    if (std.mem.trim(u8, worded.words, " \t").len == 0) {
        try text.move(cx, l.text, worded.shown);
        return null;
    }
    const list = try emitted(cx, l.effects);
    const owed = try owedBy(list);
    // the last that can fail, so a line that is met again after an error is worded as it would have been
    try text.move(cx, l.text, worded.shown);
    f.pending = owed;
    f.hand = .{ .node = at, .filled = filled };
    f.told_effects = l.effects;
    return .{ .line = s.lineOf(at, l, &worded, tags, list) };
}

// The story's effects `r` as the host receives them, each over what those before it leave.
fn emitted(cx: eval.Context, r: story_.Range) Error![]const facts.Effect {
    var ahead: facts.Ahead = .init(cx.store, cx.arena);
    return eval.effects(cx, r, &ahead);
}

// The line at `at` as the host is handed it: its words, with where it is and its effects.
fn lineOf(s: *Session, at: NodeId, l: LineStep, said: *const text.Worded, tags: story_.Range, list: []const facts.Effect) Line {
    const where = s.places.where(s.story, at) orelse unreachable; // unreachable: a flow reaches only the steps of sections' walks
    return .{ .id = s.story.text(l.text).line, .section = where.section, .part = where.part, .speaker = l.speaker, .text = said.words, .marks = said.marks, .tags = tags, .effects = list };
}

// The choices offered at `at`, or null when none is open and the flow goes past them.
fn offer(s: *Session, f: *Flow, at: NodeId, r: story_.Range) Error!?[]const Choice {
    const cx = s.evaluation(f);
    var p: @FieldType(flow_.Pending, "choices") = .{ .node = at, .offered = undefined, .open = undefined, .len = 0 };
    const list = try cx.arena.alloc(Choice, r.len);
    const shown = try cx.arena.alloc(text.Shown, r.len);
    var any_open = false;
    for (0..r.len) |k| {
        const c = s.story.choice(r.start + @as(u32, @intCast(k))); // safe: validated to max_choices
        if (!c.sticky and s.store.get(c.visits).int > 0) continue;
        const open = try eval.condition(cx, c.cond);
        any_open = any_open or open;
        const filled = try text.fill(cx, s.words, c.text);
        const worded = try text.write(cx.arena, s.story, s.words, c.text, &filled);
        list[p.len] = .{ .id = s.story.text(c.text).line, .text = worded.words, .marks = worded.marks, .open = open, .tags = c.tags };
        shown[p.len] = worded.shown;
        p.offered[p.len] = @intCast(k); // safe: below max_choices
        p.open[p.len] = open;
        p.len += 1;
    }
    if (!any_open) return null;
    // said now that they are offered: those passed over keep their words
    for (shown[0..p.len], p.offered[0..p.len]) |of, k| try text.move(cx, s.story.choice(r.start + k).text, of);
    f.pending = .{ .choices = p };
    return list[0..p.len];
}

// An effects step from where it got to: the effects up to the next action
// with an outcome, then that action on its own, then the rest.
fn effects(s: *Session, f: *Flow, r: story_.Range, after: ?NodeId) Error!?Step {
    const cx = s.evaluation(f);
    const from = f.effect_at;
    var k = from;
    while (k < r.len) : (k += 1) {
        const e = s.story.effect(r.start + k);
        if (e == .call and e.call.result != null) break;
    }
    if (k > from) {
        const run: story_.Range = .{ .start = r.start + from, .len = k - from };
        const list = try emitted(cx, run);
        f.effect_at = k;
        if (k == r.len) s.past(f, after);
        f.told_effects = run;
        return .{ .effects = list };
    }
    if (k == r.len) {
        s.past(f, after);
        return null;
    }
    const one: story_.Range = .{ .start = r.start + k, .len = 1 };
    const list = try emitted(cx, one);
    f.effect_at = k + 1;
    if (f.effect_at == r.len) s.past(f, after);
    f.pending = try owedBy(list);
    f.told_effects = one;
    return .{ .action = .{ .call = list[0].call, .context = s.context(.fromRaw(f.id)) } };
}

fn past(_: *Session, f: *Flow, after: ?NodeId) void {
    f.at = after;
    f.effect_at = 0;
}

// What the flow waits for once a step's effects are handed over: the outcomes its actions owe, in order.
fn owedBy(list: []const facts.Effect) Error!flow_.Pending {
    var owed: @FieldType(flow_.Pending, "outcomes") = .{ .list = undefined, .len = 0 };
    for (list) |e| if (e == .call) if (e.call.result) |fact| {
        if (owed.len == owed.list.len) return error.TooManyOutcomes;
        owed.list[owed.len] = fact;
        owed.len += 1;
    };
    return if (owed.len > 0) .{ .outcomes = owed } else .none;
}
