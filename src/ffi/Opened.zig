//! A story opened through the C boundary: the graph and its words, the
//! facts, the host's queries bound, the flows and the rules, in one piece
//! the host holds by one handle. Each function here is one of the header's
//! with its failure a Zig error; `ffi` turns that into a status.

const std = @import("std");
const river = @import("riverrun");
const types = @import("types.zig");
const raw = @import("raw.zig");
const convert = @import("convert.zig");

const facts = river.facts;
const story_ = river.story;
const run = river.run;
const Opened = @This();

pub const Error = run.Error || river.react.Rules.Error || run.BindError || raw.Error || error{
    AbiMismatch,
    /// No section, scope, fact or item of the name.
    NotFound,
    /// Called from a query or an action, which may reach the facts alone.
    Busy,
    BadStory,
    StoryVersion,
    BadWords,
    BadSave,
    SaveVersion,
    WrongScope,
};

/// What the story is doing while the host is called: what the host may call then.
const Doing = enum { nothing, telling, asking, acting };

/// A query or an action the host bound.
const Bound = struct {
    of: *Opened,
    call: types.Call,
    user: ?*anyopaque,
    /// Null for an action with no outcome.
    returns: ?facts.Kind,
    action: bool = false,
};

/// A flow's step as the host has it.
const Handed = struct {
    arena: std.heap.ArenaAllocator,
    /// What the step asks and `apply` has not done, in the session's arena for the flow.
    owed: []const facts.Effect = &.{},
    /// The one effect an action's step is, which `owed` is then.
    action: [1]facts.Effect = undefined,
    /// The flow is as a save left it: what the line it holds asks was handed to no one here.
    loaded: bool = false,
};

given: raw.Given,
gpa: std.mem.Allocator,
graph: []u8,
words: []u8,
story: story_.Story,
strings: story_.Strings,
/// Holds the schema and what is bound.
arena: std.heap.ArenaAllocator,
memory: facts.Memory,
host: run.Host,
refs: run.RefLookup,
session: run.Session,
rules: river.react.Rules,
/// The host's functions that are asked no by name.
asks: struct {
    user: ?*anyopaque,
    resolve: @FieldType(types.Options, "resolve"),
    plural: @FieldType(types.Options, "plural"),
    gender: @FieldType(types.Options, "gender"),
    problem: @FieldType(types.Options, "problem"),
},
doing: Doing = .nothing,
flows: [run.max_flows]Handed,
/// The last save handed out.
saved: []u8 = &.{},
/// The last section's tags handed out.
looked: std.heap.ArenaAllocator,
/// Why `carryOut` failed inside a round of rules.
failed: ?Error = null,

pub fn open(options: *const types.Options) Error!*Opened {
    if (options.abi != types.abi) return error.AbiMismatch;
    const graph = try raw.text(options.graph);
    const words = try raw.text(options.words);
    const externs = try raw.slice(types.Extern, options.externs, options.externs_len);
    var given: raw.Given = try .init(options.allocator);
    const o = try given.allocator().create(Opened);
    errdefer given.allocator().destroy(o);
    o.given = given;
    const gpa = o.given.allocator();
    o.gpa = gpa;
    o.doing = .nothing;
    o.saved = &.{};
    o.failed = null;
    o.asks = .{ .user = options.user, .resolve = options.resolve, .plural = options.plural, .gender = options.gender, .problem = options.problem };
    o.graph = try gpa.dupe(u8, graph);
    errdefer gpa.free(o.graph);
    o.story = story_.Story.init(o.graph, .{}) catch |e| return switch (e) {
        error.UnsupportedVersion => error.StoryVersion,
        else => error.BadStory,
    };
    o.words = try gpa.dupe(u8, words);
    errdefer gpa.free(o.words);
    o.strings = try table(&o.story, o.words);
    o.arena = .init(gpa);
    errdefer o.arena.deinit();
    o.memory = facts.Memory.init(gpa, try o.story.schema(o.arena.allocator())) catch |e| return switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.BadStory,
    };
    errdefer o.memory.deinit();
    try o.bind(externs);
    errdefer o.host.deinit();
    o.refs = try .init(gpa, &o.story, &o.host);
    errdefer o.refs.deinit(gpa);
    const language: run.Language = .{
        .user = o,
        .plural = if (options.plural != null) pluralOf else null,
        .gender = if (options.gender != null) genderOf else null,
    };
    o.session = run.Session.init(gpa, &o.story, &o.strings, o.memory.store(), &o.host, .{ .language = language }) catch |e| return switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        // every query was bound and every thing resolved
        error.HostNotBound => error.UnboundExtern,
    };
    errdefer o.session.deinit();
    o.rules = try .init(gpa, &o.story, o.memory.store(), &o.host, &o.session.owners, .{});
    errdefer o.rules.deinit();
    try o.memory.set(o.story.seed(), .{ .int = options.seed });
    try o.rules.start();
    for (&o.flows) |*f| f.* = .{ .arena = .init(gpa) };
    o.looked = .init(gpa);
    return o;
}

/// Ends the story and all it handed out; from one of its own queries or actions, nothing.
pub fn close(o: *Opened) void {
    if (o.doing != .nothing) return;
    const gpa = o.gpa;
    o.looked.deinit();
    for (&o.flows) |*f| f.arena.deinit();
    gpa.free(o.saved);
    o.rules.deinit();
    o.session.deinit();
    o.refs.deinit(gpa);
    o.host.deinit();
    o.memory.deinit();
    o.arena.deinit();
    gpa.free(o.words);
    gpa.free(o.graph);
    // the allocator is told of last from a copy: `o` holds it
    var given = o.given;
    given.allocator().destroy(o);
}

/// Another table of the story's words, in place of the one in use.
pub fn setWords(o: *Opened, bytes: types.Bytes) Error!void {
    try o.idle();
    const copy = try o.gpa.dupe(u8, try raw.text(bytes));
    errdefer o.gpa.free(copy);
    o.strings = try table(&o.story, copy);
    o.gpa.free(o.words);
    o.words = copy;
}

fn table(s: *const story_.Story, bytes: []const u8) error{BadWords}!story_.Strings {
    const words = story_.Strings.init(bytes, .{}) catch return error.BadWords;
    story_.checkStrings(s, &words) catch return error.BadWords;
    return words;
}

// ------------------------------------------------------------ the host's functions

fn bind(o: *Opened, externs: []const types.Extern) Error!void {
    const a = o.arena.allocator();
    var problems: std.ArrayList(run.Problem) = .empty;
    defer problems.deinit(o.gpa);
    var b: run.Binder = try .init(o.gpa, &o.story);
    defer b.deinit();
    const bound = try a.alloc(Bound, externs.len);
    for (externs, bound) |x, *to| {
        const name = try raw.text(x.name);
        const numbers = try raw.slice(u32, x.params, x.params_len);
        if (numbers.len > story_.format.max_params) return error.BadArgument;
        var params: [story_.format.max_params]facts.Kind = undefined;
        for (numbers, params[0..numbers.len]) |n, *k| k.* = try convert.kindOf(n);
        const returns: ?facts.Kind = if (x.returns == types.none) null else try convert.kindOf(x.returns);
        to.* = .{ .of = o, .call = x.call orelse return error.BadArgument, .user = x.user, .returns = returns };
        for (0..o.story.len(.externs)) |i| {
            const declared = o.story.externFn(.fromRaw(@intCast(i))); // safe: an extern's id is 16 bits
            if (std.mem.eql(u8, declared.name, name)) to.action = declared.action;
        }
        if (try b.set(name, .{ .params = params[0..numbers.len], .returns = returns }, .{ .call = ask, .user = to }) == .mismatched) o.tell(.mismatched, name);
    }
    o.host = b.finish(&problems) catch |e| {
        for (problems.items) |p| o.tell(.unbound, p.name);
        return e;
    };
    errdefer o.host.deinit();
    problems.clearRetainingCapacity();
    o.host.resolveStory(o.gpa, &o.story, .{ .user = o, .resolve = resolve }, &problems) catch |e| {
        for (problems.items) |p| o.tell(.unknown_thing, p.name);
        return e;
    };
}

fn tell(o: *const Opened, why: types.Status, name: []const u8) void {
    if (o.asks.problem) |f| f(o.asks.user, @backingInt(why), .of(name));
}

fn resolve(user: ?*anyopaque, kind: []const u8, id: []const u8) ?u64 {
    const o: *const Opened = @ptrCast(@alignCast(user)); // safe: given by `bind` as the story opened
    const f = o.asks.resolve orelse return null;
    const ref = f(o.asks.user, .of(kind), .of(id));
    return if (ref == facts.Value.no_ref) null else ref;
}

fn pluralOf(user: ?*anyopaque, locale: []const u8, n: i64) []const u8 {
    const o: *Opened = @ptrCast(@alignCast(user)); // safe: given by `open` as the story opened
    const was = o.enter(.asking);
    defer o.doing = was;
    const category: types.Category = @fromBackingInt(o.asks.plural.?(o.asks.user, .of(locale), n));
    return category.word();
}

fn genderOf(user: ?*anyopaque, ref: u64) []const u8 {
    const o: *Opened = @ptrCast(@alignCast(user)); // safe: given by `open` as the story opened
    const was = o.enter(.asking);
    defer o.doing = was;
    const category: types.Category = @fromBackingInt(o.asks.gender.?(o.asks.user, ref));
    return category.word();
}

// A query asked, or an action performed: the host's function called with what the story gives it, and its answer
// read. The text of an answer is the host's until it is called again, and the runtime copies it before that.
fn ask(user: ?*anyopaque, cx: run.Context, args: []const facts.Value) run.QueryError!facts.Value {
    const b: *const Bound = @ptrCast(@alignCast(user)); // safe: bound by `bind`
    var given: [story_.format.max_params]types.Value = undefined;
    for (args, given[0..args.len]) |v, *to| to.* = convert.toHost(v);
    const context: types.Context = .{ .flow = cx.flow, .owners_len = cx.owners.len, .owners = cx.owners };
    var answer: types.Value = .{ .kind = types.none };
    const was = b.of.enter(if (b.action) .acting else .asking);
    defer b.of.doing = was;
    if (b.call(b.user, &context, &given, args.len, &answer) != @backingInt(types.Status.ok)) return error.QueryFailed;
    const kind = b.returns orelse return .{ .boolean = false };
    const v = convert.fromHost(answer) catch return error.QueryFailed;
    return if (@as(facts.Kind, v) == kind) v else error.QueryFailed;
}

// What the story does from here until `doing` is what is given back.
fn enter(o: *Opened, now: Doing) Doing {
    defer o.doing = now;
    return o.doing;
}

fn idle(o: *const Opened) error{Busy}!void {
    if (o.doing != .nothing) return error.Busy;
}

// ------------------------------------------------------------ telling

fn flowId(flow: u32) error{TooManyFlows}!run.FlowId {
    return if (flow < run.max_flows) .fromRaw(@intCast(flow)) else error.TooManyFlows; // safe: below max_flows
}

fn sectionNamed(o: *const Opened, name: types.Text) Error!story_.SectionId {
    return o.story.sectionNamed(try raw.text(name)) orelse error.NotFound;
}

pub fn start(o: *Opened, flow: u32, section: types.Text) Error!void {
    try o.idle();
    const id = try flowId(flow);
    const to = try o.sectionNamed(section);
    const was = o.enter(.telling);
    defer o.doing = was;
    o.flows[flow].owed = &.{};
    o.flows[flow].loaded = false;
    try o.session.start(id, to);
}

pub fn next(o: *Opened, flow: u32) Error!types.Step {
    try o.idle();
    const id = try flowId(flow);
    const was = o.enter(.telling);
    defer o.doing = was;
    const h = &o.flows[flow];
    const step = o.session.next(id) catch |err| {
        // one refused because the step before asks for something leaves that owed
        if (err != error.AwaitingOutcome and err != error.AwaitingChoice) h.owed = &.{};
        return err;
    };
    h.loaded = false;
    // before it is laid out: the flow has taken the step, so what it asks is owed though memory runs out for the
    // host's copy of it
    h.owed = switch (step) {
        .line => |l| l.effects,
        .effects => |list| list,
        .action => |a| blk: {
            h.action = .{.{ .call = a.call }};
            break :blk &h.action;
        },
        .choices, .end => &.{},
    };
    return o.layout(h).step(step);
}

pub fn held(o: *Opened, flow: u32) Error!types.Step {
    try o.idle();
    const id = try flowId(flow);
    const was = o.enter(.telling);
    defer o.doing = was;
    const line = try o.session.held(id) orelse return .{};
    const h = &o.flows[flow];
    const out = try o.layout(h).line(line);
    if (h.loaded) {
        h.loaded = false;
        // a save is refused while an outcome is owed, so a line that asks for one had been done with
        h.owed = for (line.effects) |e| {
            if (e == .call and e.call.result != null) break &.{};
        } else line.effects;
    }
    return out;
}

// The step before is let go: what is laid out now stands in its place.
fn layout(o: *const Opened, h: *Handed) convert.Layout {
    _ = h.arena.reset(.retain_capacity);
    return .{ .arena = h.arena.allocator(), .story = &o.story, .words = &o.strings };
}

/// What the flow's last step asks and is not done, done in order; one that fails is where the next call goes on.
pub fn apply(o: *Opened, flow: u32) Error!void {
    try o.idle();
    const id = try flowId(flow);
    const h = &o.flows[flow];
    while (h.owed.len > 0) : (h.owed = h.owed[1..]) {
        const call = try facts.apply(o.memory.store(), h.owed[0]) orelse continue;
        const v = try o.host.perform(call, o.session.context(id)) orelse continue;
        try o.session.outcome(id, v);
    }
}

pub fn choose(o: *Opened, flow: u32, choice: usize) Error!void {
    try o.idle();
    return o.session.choose(try flowId(flow), choice);
}

pub fn offerAgain(o: *Opened, flow: u32) Error!void {
    try o.idle();
    return o.session.offerAgain(try flowId(flow));
}

/// The outcome of the step's next action that has one: it and the effects before it are the host's own work, so
/// `apply` goes on after it.
pub fn outcome(o: *Opened, flow: u32, value: *const types.Value) Error!void {
    try o.idle();
    const id = try flowId(flow);
    try o.session.outcome(id, try convert.fromHost(value.*));
    const h = &o.flows[flow];
    while (h.owed.len > 0) {
        const e = h.owed[0];
        h.owed = h.owed[1..];
        if (e == .call and e.call.result != null) return;
    }
}

pub fn interrupt(o: *Opened, flow: u32, section: types.Text) Error!void {
    try o.idle();
    const id = try flowId(flow);
    const to = try o.sectionNamed(section);
    const was = o.enter(.telling);
    defer o.doing = was;
    return o.session.interrupt(id, to);
}

pub fn stop(o: *Opened, flow: u32) Error!void {
    try o.idle();
    try o.session.stop(try flowId(flow));
    o.flows[flow].owed = &.{};
    o.flows[flow].loaded = false;
}

pub const Where = struct { section: types.Text = .{}, part: types.Text = .{} };

pub fn where(o: *Opened, flow: u32) Error!Where {
    try o.idle();
    const node = try o.session.cursor(try flowId(flow)) orelse return .{};
    const w = o.session.places.where(&o.story, node) orelse return .{};
    return .{ .section = .of(o.story.section(w.section).name), .part = if (w.part) |p| .of(o.story.section(p).name) else .{} };
}

pub fn sectionTags(o: *Opened, section: types.Text) Error![]const types.Tag {
    try o.idle();
    const id = try o.sectionNamed(section);
    _ = o.looked.reset(.retain_capacity);
    const l: convert.Layout = .{ .arena = o.looked.allocator(), .story = &o.story, .words = &o.strings };
    return l.tags(o.story.section(id).tags);
}

/// Rounds of the story's rules until none fires, what each asks done.
pub fn settle(o: *Opened) Error!void {
    try o.idle();
    const was = o.enter(.telling);
    defer o.doing = was;
    o.failed = null;
    _ = o.rules.settle(o, carryRound) catch |e| return switch (e) {
        error.ApplyFailed => o.failed.?,
        else => |other| other,
    };
}

pub fn migrate(o: *Opened) Error!void {
    try o.idle();
    const was = o.enter(.telling);
    defer o.doing = was;
    return o.carryOut(try o.rules.migrate());
}

// A round of rules carried out, why it failed kept for `settle`, which is told only that it did.
fn carryRound(o: *Opened, fired: []const river.react.Fired) anyerror!void {
    o.carryOut(fired) catch |e| {
        o.failed = e;
        return e;
    };
}

// What rules that fired ask, done: no flow made these calls. One that fails keeps none of the rest from being done,
// since a rule fires once; the first to fail is what is told.
pub fn carryOut(o: *Opened, fired: []const river.react.Fired) Error!void {
    var first: ?Error = null;
    for (fired) |f| for (f.effects) |e| o.carryOne(e) catch |failed| {
        if (first == null) first = failed;
    };
    if (first) |e| return e;
}

fn carryOne(o: *Opened, e: facts.Effect) Error!void {
    const call = try facts.apply(o.memory.store(), e) orelse return;
    const v = try o.host.perform(call, .{ .flow = run.no_flow, .owners = &o.session.owners }) orelse return;
    try o.memory.set(call.result.?, v);
}

// ------------------------------------------------------------ facts

pub fn factNamed(o: *const Opened, name: types.Text) Error!u32 {
    const id = o.story.factNamed(try raw.text(name)) orelse return error.NotFound;
    return id.raw();
}

pub fn scopeNamed(o: *const Opened, name: types.Text) Error!u32 {
    const id = o.memory.schema.scopeNamed(try raw.text(name)) orelse return error.NotFound;
    return id.raw();
}

fn factId(o: *const Opened, fact: u32) raw.Error!facts.FactId {
    return if (fact < o.memory.values.len) .fromRaw(@intCast(fact)) else error.BadArgument; // safe: below max_facts
}

fn scopeId(o: *const Opened, scope: u32) raw.Error!facts.ScopeId {
    return if (scope < o.memory.schema.scopes.len) .fromRaw(@intCast(scope)) else error.BadArgument; // safe: below max_scopes
}

pub fn item(o: *const Opened, fact: u32, name: types.Text) Error!u32 {
    return o.memory.schema.decl(try o.factId(fact)).itemNamed(try raw.text(name)) orelse error.NotFound;
}

pub fn itemName(o: *const Opened, fact: u32, place: u32) Error!types.Text {
    const items = o.memory.schema.decl(try o.factId(fact)).items;
    return if (place < items.len) .of(items[place]) else error.BadArgument;
}

pub fn get(o: *const Opened, fact: u32, key: ?u64) Error!types.Value {
    const id = try o.factId(fact);
    if ((key != null) != (o.memory.schema.decl(id).key != .none)) return error.WrongKey;
    return convert.toHost(if (key) |k| o.memory.getKey(id, k) else o.memory.get(id));
}

/// A fact set by the host: between calls into the story, or while it performs an action.
pub fn set(o: *Opened, fact: u32, key: ?u64, value: *const types.Value) Error!void {
    if (o.doing != .nothing and o.doing != .acting) return error.Busy;
    const id = try o.factId(fact);
    const v = try convert.fromHost(value.*);
    return if (key) |k| o.memory.setKey(id, k, v) else o.memory.set(id, v);
}

pub fn setOwner(o: *Opened, scope: u32, owner: u64) Error!void {
    try o.idle();
    o.session.setOwner(try o.scopeId(scope), owner);
}

// ------------------------------------------------------------ saves

pub fn saveFacts(o: *Opened, scope: u32) Error![]const u8 {
    try o.idle();
    const id = try o.scopeId(scope);
    var out: std.Io.Writer.Allocating = .init(o.gpa);
    defer out.deinit();
    facts.snapshot.writeNamed(&o.memory, &out.writer, id, o.story.hash(), o.refs.names()) catch return error.OutOfMemory;
    return o.keep(try out.toOwnedSlice());
}

pub fn saveFlows(o: *Opened) Error![]const u8 {
    try o.idle();
    return o.keep(try o.session.saveCursors(o.gpa));
}

// The save handed out, in place of the last.
fn keep(o: *Opened, bytes: []u8) []const u8 {
    o.gpa.free(o.saved);
    o.saved = bytes;
    return bytes;
}

pub fn loadFacts(o: *Opened, scope: u32, save: types.Bytes) Error!types.Report {
    try o.idle();
    const id = try o.scopeId(scope);
    var arena: std.heap.ArenaAllocator = .init(o.gpa);
    defer arena.deinit();
    const r = facts.snapshot.readNamed(&o.memory, arena.allocator(), id, o.story.hash(), try raw.text(save), o.refs.names()) catch |e| return switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        error.UnsupportedVersion => error.SaveVersion,
        error.WrongScope => error.WrongScope,
        else => error.BadSave,
    };
    return .{
        .same_story = @intFromBool(r.same_story),
        .dropped = counted(r.dropped.len),
        .added = counted(r.added.len),
        .lost = counted(r.lost.len),
        .clamped = counted(r.clamped.len),
    };
}

fn counted(n: usize) u32 {
    return std.math.cast(u32, n) orelse std.math.maxInt(u32);
}

pub fn loadFlows(o: *Opened, save: types.Bytes) Error!types.Report {
    try o.idle();
    const r = o.session.restoreCursors(o.gpa, try raw.text(save)) catch |e| return switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        error.UnsupportedVersion => error.SaveVersion,
        error.BadCursors => error.BadSave,
    };
    for (&o.flows) |*f| {
        f.owed = &.{};
        f.loaded = true;
    }
    return .{ .same_story = @intFromBool(r.same_story), .moved = r.moved, .lost = r.lost, .dropped = r.dropped, .released = r.released };
}
