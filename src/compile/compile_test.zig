//! The compiler's tests: small stories, written as a writer writes them,
//! compiled and told by a session, so what is checked is what a player sees.

const std = @import("std");
const expect = @import("shakedown").expect;
const syntax = @import("../syntax.zig");
const check = @import("../check.zig");
const story = @import("riverrun").story;
const facts = @import("riverrun").facts;
const run = @import("riverrun").run;
const react = @import("riverrun").react;
const compile = @import("../compile.zig");
const testing = @import("testing.zig");

const Told = testing.Told;
const gpa = std.testing.allocator;

test "a kitchen: lines, choices open and closed, a gather, a jump and the end" {
    const t = try Told.init(gpa, &.{
        \\cast:
        \\  dad  "Dad"  Frank, her father
        \\facts (player):
        \\  carried: set of play, gave
        \\== kitchen
        \\The bus leaves at {bus}. {carried has play: He knows you heard. | He doesn't know.}
        \\DAD: Go.
        \\- (ask)
        \\* Who'll run the shop?
        \\  DAD: I will.
        \\  -> ask
        \\* { carried has play } You could still play.
        \\  DAD: Who'd listen?
        \\  -> ask
        \\+ Pick up the case.
        \\  [carried += gave]
        \\  -> fork
        \\== fork
        \\{ carried has gave } Gone.
        \\-> end
        \\const:
        \\  bus = "22:40"
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("kitchen"));
    try t.line("The bus leaves at 22:40. He doesn't know.");
    try t.line("Go.");
    try t.choices(&.{ "Who'll run the shop?", "[You could still play.]", "Pick up the case." });
    try t.session.choose(.fromRaw(0), 0);
    try t.line("I will.");
    // a once-only choice taken is gone
    try t.choices(&.{ "[You could still play.]", "Pick up the case." });
    try t.session.choose(.fromRaw(0), 1);
    try t.effects();
    try t.line("Gone.");
    try t.end();
    try std.testing.expectEqualStrings("Dad", (try t.session.speaker(t.arena.allocator(), .fromRaw(0))).?);
}

test "a label under a choice, a condition or another gather on a gather's row is gone to as any other" {
    const t = try Told.init(gpa, &.{
        \\facts:
        \\  met: bool
        \\== a
        \\- * Go.
        \\  - (wait)
        \\  They went.
        \\  + Again.
        \\    -> wait
        \\  + Leave.
        \\    -> b
        \\== b
        \\- { not met }
        \\  - (door)
        \\  At the door.
        \\  + Knock.
        \\    [met = true]
        \\    -> door
        \\  + Leave.
        \\    -> c
        \\-> end
        \\== c
        \\- (first) - (second) Here.
        \\+ Once more.
        \\  -> second
        \\+ Out.
        \\  -> end
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("a"));
    try t.choices(&.{"Go."});
    try t.session.choose(.fromRaw(0), 0);
    try t.line("They went.");
    try t.choices(&.{ "Again.", "Leave." });
    try t.session.choose(.fromRaw(0), 0);
    try t.line("They went.");
    try t.choices(&.{ "Again.", "Leave." });
    try t.session.choose(.fromRaw(0), 1);
    try t.line("At the door.");
    try t.choices(&.{ "Knock.", "Leave." });
    try t.session.choose(.fromRaw(0), 0);
    try t.effects();
    try t.line("At the door.");
    try t.choices(&.{ "Knock.", "Leave." });
    try t.session.choose(.fromRaw(0), 1);
    try t.line("Here.");
    try t.choices(&.{ "Once more.", "Out." });
    try t.session.choose(.fromRaw(0), 0);
    try t.line("Here.");
    try t.choices(&.{ "Once more.", "Out." });
    try t.session.choose(.fromRaw(0), 1);
    try t.end();
}

test "a set gains, loses and is asked for an item written with digits" {
    const t = try Told.init(gpa, &.{
        \\facts:
        \\  lived: set of 1969, 1985, now
        \\== a
        \\[lived += 1969] [lived += 1985]
        \\{ lived has 1969 } The first.
        \\[lived -= 1969]
        \\{ lived hasnt 1969 and lived has 1985 } The second.
        \\-> end
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("a"));
    try t.effects();
    try t.line("The first.");
    try t.effects();
    try t.line("The second.");
    try t.end();
}

test "a line says the section and the part it is in, however the flow came to it" {
    const t = try Told.init(gpa, &.{
        \\cast:
        \\  dad  "Dad"
        \\== kitchen
        \\DAD: Go.
        \\-> hall
        \\== hall
        \\In the hall.
        \\-> barks ->
        \\-> door
        \\= door
        \\  At the door.
        \\  -> aside ->
        \\  -> end
        \\== aside
        \\An aside.
        \\<-
        \\== barks (pool)
        \\= dog   when { true }
        \\  A dog barks.
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    const flow: run.FlowId = .fromRaw(0);
    try t.session.start(flow, t.section("kitchen"));
    // a jump, a pool's candidate, a part gone to, a call: each line is its own section's, a part's within it
    const said = [_]struct { []const u8, []const u8, ?[]const u8 }{
        .{ "Go.", "kitchen", null },
        .{ "In the hall.", "hall", null },
        .{ "A dog barks.", "barks", null },
        .{ "At the door.", "hall", "hall.door" },
        .{ "An aside.", "aside", null },
    };
    for (said) |want| {
        const l = (try t.session.next(flow)).line;
        try std.testing.expectEqualStrings(want[0], l.text);
        try std.testing.expect(l.section.eql(t.section(want[1])));
        if (want[2]) |part| try std.testing.expect(l.part.?.eql(t.section(part))) else try std.testing.expect(l.part == null);
    }
    try t.end();
}

test "narration that begins with a value is spaced as it is written" {
    const t = try Told.init(gpa, &.{
        \\facts:
        \\  coins: int   (game)
        \\  first: text   (game)
        \\  last: text   (game)
        \\  met: bool   (game)
        \\== a
        \\{coins}, and no more.
        \\{first}'s parcel is here.
        \\{first} {last} came in.
        \\{ met } {first}{coins} again.
        \\-> end
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    try t.memory.set(t.fact("coins"), .{ .int = 5 });
    try t.memory.set(t.fact("first"), .{ .text = "Ada" });
    try t.memory.set(t.fact("last"), .{ .text = "Lane" });
    try t.memory.set(t.fact("met"), .{ .boolean = true });
    try t.session.start(.fromRaw(0), t.section("a"));
    try t.line("5, and no more.");
    try t.line("Ada's parcel is here.");
    try t.line("Ada Lane came in.");
    try t.line("Ada5 again.");
    try t.end();
}

test "conditions with else, ints changed by an amount, alternatives and a pool" {
    const t = try Told.init(gpa, &.{
        \\facts (life):
        \\  points: int
        \\  hour:   int   (game)
        \\const:
        \\  penalty = 5
        \\== a
        \\[points += 2]
        \\[points -= penalty]
        \\{ points < 0 }
        \\  Below zero.
        \\{ else }
        \\  Above.
        \\Margaret {cycle: counts | hums}.
        \\-> night ->
        \\-> end
        \\== night (pool)
        \\= plain   when { hour >= 0 }
        \\  The house is quiet.
        \\= ten     when { hour >= 0 and hour = 22 }
        \\  Her reading glasses, folded.
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    try t.memory.set(t.fact("hour"), .{ .int = 22 });
    try t.session.start(.fromRaw(0), t.section("a"));
    try t.effects();
    try expect.equal(@as(i64, -3), t.memory.get(t.fact("points")).int);
    try t.line("Below zero.");
    try t.line("Margaret counts.");
    try t.line("Her reading glasses, folded.");
    try t.end();
    try t.session.start(.fromRaw(0), t.section("a"));
    try t.effects();
    try t.line("Below zero.");
    try t.line("Margaret hums.");
}

test "alternatives move on when their words are said: not in a branch not chosen, a choice not offered, or a line that failed" {
    const t = try Told.init(gpa, &.{
        \\facts (world):
        \\  met:   bool   (game)
        \\  ready: bool   (game)
        \\  big:   int    (game)
        \\  sum:   int
        \\== greet
        \\He says { met: {once: hello again} | hello }.
        \\-> end
        \\== ask
        \\* { ready } Take {seq: one | another}.
        \\  Taken.
        \\-> end
        \\== count
        \\Number {seq: one | two}.
        \\  [sum = big + 1]
        \\-> end
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    for ([_]bool{ false, true, true }, [_][]const u8{ "He says hello.", "He says hello again.", "He says ." }) |met, words| {
        try t.memory.set(t.fact("met"), .{ .boolean = met });
        try t.session.start(.fromRaw(0), t.section("greet"));
        try t.line(words);
        try t.end();
    }
    try t.session.start(.fromRaw(0), t.section("ask"));
    try t.end();
    try t.memory.set(t.fact("ready"), .{ .boolean = true });
    try t.session.start(.fromRaw(0), t.section("ask"));
    try t.choices(&.{"Take one."});
    try t.memory.set(t.fact("big"), .{ .int = std.math.maxInt(i64) });
    try t.session.start(.fromRaw(0), t.section("count"));
    for (0..2) |_| try expect.failure(error.Overflow, t.session.next(.fromRaw(0)));
    try t.memory.set(t.fact("big"), .{ .int = 0 });
    try t.line("Number one.");
}

pub const Persuasion = struct {
    fn persuade(_: *Persuasion, _: run.Context, _: i64) u16 {
        return 0;
    }
    fn name(_: *Persuasion, _: run.Context, who: u64) []const u8 {
        return if (who == 7) "Margaret" else "nobody";
    }
    const impls = .{ .persuade = persuade, .@"harbour.name" = name };

    var me: Persuasion = .{};
    pub fn host(_: Persuasion, g: std.mem.Allocator, s: *const story.Story) !run.Host {
        var h = try run.Host.bind(g, s, &me, impls, null);
        errdefer h.deinit();
        try h.resolveStory(g, s, .{ .user = null, .resolve = resolve }, null);
        return h;
    }
    fn resolve(_: ?*anyopaque, kind: []const u8, id: []const u8) ?u64 {
        return if (std.mem.eql(u8, kind, "person") and std.mem.eql(u8, id, "margaret")) 7 else null;
    }
};

test "an outcome, the host's things and another module's names" {
    const t = try Told.init(gpa, &.{
        \\module harbour
        \\facts (life):
        \\  target: ref of person   (game)
        \\extern:
        \\  name(who: ref of person) -> text
        \\== letter
        \\{ target = margaret } It is {name(target)}.
        \\-> end
        ,
        \\facts (life):
        \\  persuaded: one of yes, no
        \\extern:
        \\  persuade(against: int) -> one of yes, no   (action)
        \\== start
        \\[persuaded = persuade(12)]
        \\{ persuaded = yes } She agrees.
        \\-> harbour.letter
    }, .{}, &.{}, Persuasion{});
    defer t.deinit();
    try t.memory.set(t.fact("harbour.target"), .{ .ref = 7 });
    try t.session.start(.fromRaw(0), t.section("start"));
    const act = (try t.session.next(.fromRaw(0))).action;
    try std.testing.expectEqualStrings("persuade", t.story.externFn(act.call.action).name);
    try t.session.outcome(.fromRaw(0), .{ .one_of = 0 });
    try t.line("She agrees.");
    try t.line("It is Margaret.");
    try t.end();
}

test "two modules may each have a speaker of one name, each with its own words" {
    const t = try Told.init(gpa, &.{
        \\module harbour
        \\cast:
        \\  ada  "Ada"  keeps the ferry
        \\extras: a cellist
        \\== letter
        \\ADA: Mind the step.
        \\A CELLIST: Good evening.
        \\-> end
        ,
        \\cast:
        \\  ada  "Aunt Ada"  her aunt
        \\extras: a cellist
        \\== start
        \\ADA: Come in.
        \\A CELLIST: Good morning.
        \\-> harbour.letter
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("start"));
    for ([_]struct { []const u8, []const u8 }{
        .{ "Aunt Ada", "Come in." },
        .{ "a cellist", "Good morning." },
        .{ "Ada", "Mind the step." },
        .{ "a cellist", "Good evening." },
    }) |want| {
        const step = try t.session.next(.fromRaw(0));
        try std.testing.expectEqualStrings(want[1], step.line.text);
        try std.testing.expectEqualStrings(want[0], (try t.session.speaker(t.arena.allocator(), step.line.speaker.?)).?);
    }
    try t.end();
    // the words a translator is given, each under its own module's name
    const ids = [_][]const u8{ "cast:ada", "cast:ada:who", "cast:harbour.ada", "cast:harbour.ada:who", "cast:harbour.a cellist" };
    for (ids) |id| {
        const found = for (0..t.words.len()) |i| {
            if (std.mem.eql(u8, id, t.words.at(@intCast(i)).id_text)) break true;
        } else false;
        try std.testing.expect(found);
    }
}

test "an extra is shown as it is written, whatever case its lines name it in" {
    const t = try Told.init(gpa, &.{
        \\extras: Old Marta
        \\== start
        \\OLD MARTA: Evening.
        \\-> end
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("start"));
    const step = try t.session.next(.fromRaw(0));
    try std.testing.expectEqualStrings("Old Marta", (try t.session.speaker(t.arena.allocator(), step.line.speaker.?)).?);
    try t.end();
}

test "two modules may each have a section of one name with the same line, untagged" {
    const t = try Told.init(gpa, &.{
        \\module harbour
        \\== start
        \\Night falls.
        \\-> end
        ,
        \\module castle
        \\== start
        \\Night falls.
        \\-> harbour.start
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("castle.start"));
    try t.line("Night falls.");
    try t.line("Night falls.");
    try t.end();
}

test "a registered kind's builtin is compiled for its package, and its pass adds a block" {
    const quest: check.Kind = .{ .name = "quest", .builtins = &.{.{ .name = "since", .params = &.{ .part, .int_fact }, .returns = .int }} };
    const Pass = struct {
        fn add(_: ?*anyopaque, c: *compile.Compiler) compile.Compiler.Error!void {
            try c.b.block("cairn", 1, "stages");
        }
    };
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var out = try testing.compiled(gpa, arena.allocator(), &.{
        \\facts (life):
        \\  day: int   (clock)
        \\== pelts (quest)
        \\= asked   when { day > 0 }
        \\  Hilde wants ten pelts.
        \\= late    when { since(asked, day) > 3 }
        \\  { since(asked, day) > 5 } Far too late.
        \\  Too late.
    }, .{ .kinds = &.{quest} }, &.{.{ .name = "cairn", .run = Pass.add }});
    defer out.deinit(gpa);
    const s: story.Story = try .init(out.graph, .{});
    try std.testing.expectEqualStrings("stages", s.block("cairn").?.bytes);
    try expect.equal(@as(u32, 1), s.len(.builtins));
    const call = s.builtin(0);
    try std.testing.expectEqualStrings("since", call.name);
    try std.testing.expectEqualStrings("pelts.asked", s.section(.fromRaw(s.builtinArg(call.args.start))).name);
    try expect.equal(facts.Role.clock, s.fact(.fromRaw(@intCast(s.builtinArg(call.args.start + 1)))).role);
    try expect.equal(story.Section.Kind.other, s.section(s.sectionNamed("pelts.late").?).kind);
}

test "a pass that refuses the story says where, and one that fails saying nothing, or adds what no story holds, is named" {
    const Passes = struct {
        fn refuse(_: ?*anyopaque, c: *compile.Compiler) compile.Compiler.Error!void {
            const s = c.checked.sections[c.checked.section("pelts").?.raw()];
            try c.err(s.node.name.span, "`{s}` has no stage", .{s.name});
        }
        fn silent(_: ?*anyopaque, _: *compile.Compiler) compile.Compiler.Error!void {
            return error.PassFailed;
        }
        fn overlong(_: ?*anyopaque, c: *compile.Compiler) compile.Compiler.Error!void {
            try c.b.block(&@as([300]u8, @splat('a')), 1, "stages");
        }
    };
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const quest: check.Kind = .{ .name = "quest" };
    const cases = .{
        .{ Passes.refuse, 1, "`pelts` has no stage" },
        .{ Passes.silent, 0, "`cairn`'s pass failed and said nothing of why" },
        .{ Passes.overlong, 0, "a compiled story cannot hold what `cairn`'s pass adds to it: NameTooLong" },
    };
    inline for (cases) |case| {
        var diags: syntax.Diagnostics = .{};
        defer diags.deinit(gpa);
        const tree = try arena.allocator().create(syntax.ast.File);
        tree.* = try syntax.parse(arena.allocator(), gpa, &diags, 0, "a.river", "== pelts (quest)\nHilde wants ten pelts.\n");
        var checked = try check.run(gpa, &diags, tree[0..1], .{ .kinds = &.{quest} });
        defer checked.deinit();
        try expect.equal(@as(usize, 0), diags.errors());
        try expect.failure(error.PassFailed, compile.run(gpa, &diags, &checked, .{ .passes = &.{.{ .name = "cairn", .run = case[0] }} }));
        try expect.equal(@as(usize, 1), diags.errors());
        const d = diags.list.items[diags.list.items.len - 1];
        try expect.equal(@as(u32, case[1]), tree.place(d.span).line);
        try std.testing.expectEqualStrings(case[2], d.message);
    }
}

test "the facts a registered kind declares are compiled and saved as the story's own" {
    const quest = @import("../check/errors_test.zig").quest_kind;
    const t = try Told.init(gpa, &.{
        \\== pelts (quest)
        \\= asked
        \\= late    when { asked }
        \\== a
        \\{ pelts.late } Too late.
        \\-> end
    }, .{ .kinds = &.{quest} }, &.{}, testing.NoHost{});
    defer t.deinit();
    const late = t.fact("pelts.late");
    try expect.equal(facts.Role.game, t.story.fact(late).role);
    try std.testing.expectEqualStrings("quests", t.story.scope(t.story.fact(late).scope));
    try t.memory.set(late, .{ .boolean = true });
    try t.session.start(.fromRaw(0), t.section("a"));
    try t.line("Too late.");
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try facts.snapshot.write(&t.memory, &out.writer, t.story.fact(late).scope, t.story.hash());
    try std.testing.expect(std.mem.find(u8, out.written(), "pelts.late") != null);
    // the quest's package runs its sections, so no visit count is kept for them but what `seen` reads
    try expect.equal(@as(?facts.FactId, null), t.story.section(t.section("pelts")).visits);
    try expect.equal(@as(?facts.FactId, null), t.story.section(t.section("pelts.asked")).visits);
    try std.testing.expect(t.story.section(t.section("a")).visits != null);
    // a part is a section of its own, which knows the section it is part of
    try std.testing.expect(t.story.section(t.section("pelts.asked")).part_of.?.eql(t.section("pelts")));
    try std.testing.expect(t.story.section(t.section("a")).part_of == null);
}

test "a section kept per thing is evaluated for one, its roles given or read as facts" {
    const Pass = struct {
        var when: story.Range = .empty;
        // the quest's package compiles its stages' conditions, as cairn's pass does
        fn conditions(_: ?*anyopaque, c: *compile.Compiler) compile.Compiler.Error!void {
            for (c.checked.sections) |s| for (s.parts) |p| if (p.node.when) |*w| {
                when = try compile.condition(c, w);
            };
        }
    };
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var out = try testing.compiled(gpa, arena.allocator(), &.{
        \\== bounty (quest)
        \\  [repeat]
        \\facts:
        \\  target: ref of person   (role)
        \\  asked: set of tom, danny
        \\= ask   when { asked has tom and target = danny }
        \\  [asked += danny]
    }, .{ .kinds = &.{@import("../check/errors_test.zig").repeat_kind} }, &.{.{ .name = "cairn", .run = Pass.conditions }});
    defer out.deinit(gpa);
    const s: story.Story = try .init(out.graph, .{});
    var memory: facts.Memory = try .init(gpa, try s.schema(arena.allocator()));
    defer memory.deinit();
    const People = struct {
        fn resolve(_: ?*anyopaque, _: []const u8, id: []const u8) ?u64 {
            return if (std.mem.eql(u8, id, "danny")) 41 else 42;
        }
    };
    var host: run.Host = .none;
    defer host.deinit();
    try host.resolveStory(gpa, &s, .{ .user = null, .resolve = People.resolve }, null);
    const owners: [facts.max_scopes]u64 = @splat(0);
    const asked = s.factNamed("bounty.asked").?;
    const target = s.factNamed("bounty.target").?;
    var cx: run.eval.Context = .{ .story = &s, .store = memory.store(), .host = &host, .call = .{ .flow = run.no_flow, .owners = &owners, .this = 7 }, .arena = arena.allocator() };
    // the stage's effect writes the instance's own set
    const entry = s.node(s.section(s.sectionNamed("bounty.ask").?).entry.?).step.effects.effects;
    _ = try facts.apply(memory.store(), try run.eval.effect(cx, s.effect(entry.start)));
    try std.testing.expect(memory.getKey(asked, 7).set_of.isSet(1));
    try expect.equal(@as(usize, 0), memory.getKey(asked, 8).set_of.count());
    var both = memory.getKey(asked, 7).set_of;
    both.set(0);
    try memory.setKey(asked, 7, .{ .set_of = both });
    // the role read as its fact, for this instance, then as what the evaluation is given
    try std.testing.expect(!try run.eval.condition(cx, Pass.when));
    try memory.setKey(target, 7, .{ .ref = 41 });
    try std.testing.expect(try run.eval.condition(cx, Pass.when));
    cx.roles = &.{.{ .fact = target, .value = .{ .ref = 42 } }};
    try std.testing.expect(!try run.eval.condition(cx, Pass.when));
}

test "rules from the text: a slight lowers honor, and time alone brings it back" {
    const t = try Told.init(gpa, &.{
        \\facts (world):
        \\  seconds:  int    (clock)
        \\  honor:    int
        \\  insulted: bool   (game)
        \\== honor (rules)
        \\= slight   when { insulted }
        \\  [honor -= 5]
        \\= drift    when { since_changed(honor, seconds) >= 10 and honor < 0 }
        \\  [honor += 1]
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    var owners: [facts.max_scopes]u64 = @splat(0);
    var rules: react.Rules = try .init(gpa, &t.story, t.memory.store(), &t.host, &owners, .{});
    defer rules.deinit();
    try t.memory.set(t.fact("insulted"), .{ .boolean = true });
    var second: i64 = 0;
    var lowest: i64 = 0;
    while (second <= 60) : (second += 1) {
        try t.memory.set(t.fact("seconds"), .{ .int = second });
        for (try rules.step()) |fired| for (fired.effects) |e| {
            _ = try facts.apply(t.memory.store(), e);
        };
        lowest = @min(lowest, t.memory.get(t.fact("honor")).int);
    }
    try expect.equal(@as(i64, -5), lowest);
    try expect.equal(@as(i64, 0), t.memory.get(t.fact("honor")).int);
}

// Rounds of rules until none fires, their effects applied at once, as a host that applies effects does.
fn settle(t: *Told, rules: *react.Rules) !void {
    for (0..react.max_rounds) |_| {
        const fired = try rules.step();
        if (fired.len == 0) return;
        for (fired) |f| for (f.effects) |e| {
            _ = try facts.apply(t.memory.store(), e);
        };
    }
    return error.TestNoFixedPoint;
}

test "effects happen in the order written: each is worked out over what those before it leave" {
    const t = try Told.init(gpa, &.{
        \\facts (world):
        \\  a: int
        \\  b: int
        \\  honor: int from 0 to 10
        \\== talk
        \\[a = 1] [b = a + 1] [a += b]
        \\Well.
        \\  [honor += a + 20] [b = honor]
        \\-> end
        \\== first (rules)
        \\= raised   when { b > 5 }
        \\  [a = 100]
        \\== second (rules)
        \\= lowered   when { b > 5 }
        \\  [b = a - 1]
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    var owners: [facts.max_scopes]u64 = @splat(0);
    var rules: react.Rules = try .init(gpa, &t.story, t.memory.store(), &t.host, &owners, .{});
    defer rules.deinit();
    try t.session.start(.fromRaw(0), t.section("talk"));
    // handed over together, before the host applied any of them
    const list = (try t.session.next(.fromRaw(0))).effects;
    try expect.equal(@as(i64, 2), list[1].set.value.int);
    try expect.equal(@as(i64, 2), list[2].change.by);
    try expect.equal(@as(i64, 0), t.memory.get(t.fact("a")).int);
    for (list) |e| _ = try facts.apply(t.memory.store(), e);
    // a bounded fact holds what the change leaves it at
    try t.line("Well.");
    try expect.equal(@as(i64, 10), t.memory.get(t.fact("honor")).int);
    try expect.equal(@as(i64, 10), t.memory.get(t.fact("b")).int);
    // the rules of one round among them
    const fired = try rules.step();
    try expect.equal(@as(usize, 2), fired.len);
    try expect.equal(@as(i64, 99), fired[1].effects[0].set.value.int);
}

test "a lever puzzle: in order it opens, a wrong lever or a slow hand starts it over" {
    const t = try Told.init(gpa, &.{
        \\facts (world):
        \\  seconds: int                          (clock)
        \\  pulled:  one of nothing, a, b, c      (moment)
        \\  levers:  one of idle, one, two, open
        \\  door:    bool
        \\== chapel (rules)
        \\= first    when { levers = idle and pulled = a }
        \\  [levers = one]
        \\= second   when { levers = one and pulled = c }
        \\  [levers = two]
        \\= third    when { levers = two and pulled = b }
        \\  [levers = open]
        \\  [door = true]
        \\= wrong    when { levers != open and happened(pulled) }
        \\  [levers = idle]
        \\= slow     when { (levers = one or levers = two) and since_changed(levers, seconds) > 10 }
        \\  [levers = idle]
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    var owners: [facts.max_scopes]u64 = @splat(0);
    var rules: react.Rules = try .init(gpa, &t.story, t.memory.store(), &t.host, &owners, .{});
    defer rules.deinit();
    const levers = t.fact("levers");
    const pulled = t.fact("pulled");
    const lever = struct {
        fn pull(told: *Told, r: *react.Rules, which: u16) !void {
            // the lever's value: `nothing` is the moment's first, what it holds when nothing happens
            try told.memory.set(told.fact("pulled"), .{ .one_of = which + 1 });
            try settle(told, r);
        }
    }.pull;
    try t.memory.set(levers, .{ .one_of = 0 });
    try settle(t, &rules);
    try lever(t, &rules, 0);
    try expect.equal(@as(u16, 1), t.memory.get(levers).one_of);
    // the moment is over: it holds its first value, `nothing`, once every rule has seen it
    try expect.equal(@as(u16, 0), t.memory.get(pulled).one_of);
    try lever(t, &rules, 1);
    try expect.equal(@as(u16, 0), t.memory.get(levers).one_of);
    try lever(t, &rules, 0);
    try lever(t, &rules, 2);
    try expect.equal(@as(u16, 2), t.memory.get(levers).one_of);
    // too slow: eleven seconds after the second lever, it starts over
    for (1..12) |s| {
        try t.memory.set(t.fact("seconds"), .{ .int = @intCast(s) });
        try settle(t, &rules);
    }
    try expect.equal(@as(u16, 0), t.memory.get(levers).one_of);
    try lever(t, &rules, 0);
    try lever(t, &rules, 2);
    try lever(t, &rules, 1);
    try expect.equal(@as(u16, 3), t.memory.get(levers).one_of);
    try std.testing.expect(t.memory.get(t.fact("door")).boolean);
}

pub const Village = struct {
    var me: Village = .{};
    pub fn host(_: Village, g: std.mem.Allocator, s: *const story.Story) !run.Host {
        var h = try run.Host.bind(g, s, &me, .{}, null);
        errdefer h.deinit();
        try h.resolveStory(g, s, .{ .user = null, .resolve = resolve }, null);
        return h;
    }
    fn resolve(_: ?*anyopaque, kind: []const u8, id: []const u8) ?u64 {
        if (!std.mem.eql(u8, kind, "person")) return null;
        if (std.mem.eql(u8, id, "hank")) return 1;
        if (std.mem.eql(u8, id, "marta")) return 2;
        return null;
    }
};

test "facts kept per person: kill him, and his wife's opinion of you falls, and she says so" {
    const t = try Told.init(gpa, &.{
        \\facts (world):
        \\  opinion(person):  int
        \\  killed(person):   bool   (game)
        \\  furious:          bool
        \\== village (rules)
        \\= grief    when { killed(hank) }
        \\  [opinion(marta) -= 50]
        \\= furor    when { opinion(marta) < 0 }
        \\  [furious = true]
        \\== talk
        \\{ opinion(marta) < 0 }
        \\  She will not look at you.
        \\{ else }
        \\  She nods.
        \\-> end
    }, .{}, &.{}, Village{});
    defer t.deinit();
    var owners: [facts.max_scopes]u64 = @splat(0);
    var rules: react.Rules = try .init(gpa, &t.story, t.memory.store(), &t.host, &owners, .{});
    defer rules.deinit();
    try settle(t, &rules);
    // someone else killed: no rule reads that key, so none is evaluated
    try t.memory.setKey(t.fact("killed"), 3, .{ .boolean = true });
    _ = try rules.step();
    try expect.equal(@as(usize, 0), rules.watch.evaluated.items.len);
    try t.memory.setKey(t.fact("killed"), 1, .{ .boolean = true });
    try settle(t, &rules);
    try expect.equal(@as(i64, -50), t.memory.getKey(t.fact("opinion"), 2).int);
    try std.testing.expect(t.memory.get(t.fact("furious")).boolean);
    try t.session.start(.fromRaw(0), t.section("talk"));
    try t.line("She will not look at you.");
    try t.end();
}

test "honor is bounded: it stops at its ends however much it changes" {
    const t = try Told.init(gpa, &.{
        \\facts (world):
        \\  honor: int from -100 to 100
        \\== a
        \\[honor += 80]
        \\[honor += 80]
        \\{ honor = 100 } At the top.
        \\[honor -= 500]
        \\{ honor = -100 } At the bottom.
        \\-> end
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("a"));
    try t.effects();
    try t.line("At the top.");
    try t.effects();
    try t.line("At the bottom.");
    try t.end();
    try expect.failure(error.OutOfBounds, t.memory.set(t.fact("honor"), .{ .int = 101 }));
}

const quest_schema: check.Schema = .{ .keys = &.{.{ .name = "title", .on = .{ .section = true }, .value = .text, .count = .one }} };

test "a speaker's name and a tag's words are read as they are written, whatever a line's words would mark" {
    const t = try Told.init(gpa, &.{
        \\cast:
        \\  duo  "Ada | Otto"
        \\== a
        \\  [title "Pelts | skins"]
        \\DUO: Come in.
        \\-> end
    }, .{ .schema = &quest_schema }, &.{}, testing.NoHost{});
    defer t.deinit();
    const a = t.arena.allocator();
    try t.session.start(.fromRaw(0), t.section("a"));
    const said = (try t.session.next(.fromRaw(0))).line;
    try std.testing.expectEqualStrings("Ada | Otto", (try t.session.speaker(a, said.speaker.?)).?);
    const title = t.story.tagNamed(t.story.section(t.section("a")).tags, "title").?;
    const line = t.story.tagValue(title.values.start).line.?;
    try std.testing.expectEqualStrings("Pelts | skins", (try t.words.words(a, line)).?);
}

test "translation: a title in the string table, a plural that falls back to other, a cast member's gender" {
    const t = try Told.init(gpa, &.{
        \\cast:
        \\  marta  "Marta"
        \\    [gender feminine]
        \\facts (world):
        \\  pelts: int
        \\== a
        \\  [title "The pelts"]
        \\MARTA: You have {pelts as one: a pelt | other: {pelts} pelts}.
        \\{marta as feminine: She | masculine: He | other: They} takes them.
        \\-> end
    }, .{ .schema = &quest_schema }, &.{}, testing.NoHost{});
    defer t.deinit();
    const title = t.story.tagNamed(t.story.section(t.section("a")).tags, "title").?;
    const line = t.story.tagValue(title.values.start).line.?;
    try std.testing.expectEqualStrings("The pelts", t.words.template(line).?);
    // a language whose 3 is `few`: English's words have no `few`, so they fall back to `other`
    const Few = struct {
        fn plural(_: ?*anyopaque, _: []const u8, n: i64) []const u8 {
            return if (n == 1) "one" else if (n < 5) "few" else "many";
        }
    };
    t.session.deinit();
    t.session = try .init(gpa, &t.story, &t.words, t.memory.store(), &t.host, .{ .language = .{ .plural = Few.plural } });
    try t.memory.set(t.fact("pelts"), .{ .int = 3 });
    try t.session.start(.fromRaw(0), t.section("a"));
    try t.line("You have 3 pelts.");
    try t.line("She takes them.");
    try t.end();
}

test "how_many counts what a set holds: in a condition, in words, in a sum, and for a thing" {
    const t = try Told.init(gpa, &.{
        \\facts:
        \\  clues: set of glove, letter, key
        \\  found: int
        \\== a
        \\[found = how_many(clues) + 1]
        \\{ how_many(clues) >= 2 } Enough.
        \\{how_many(clues) as one: One clue | other: {how_many(clues)} clues}.
        \\-> end
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("a"));
    try t.effects();
    try expect.equal(@as(i64, 1), t.memory.get(t.fact("found")).int);
    try t.line("0 clues.");
    try t.end();
    var held: facts.Set = .empty;
    held.set(0);
    held.set(2);
    try t.memory.set(t.fact("clues"), .{ .set_of = held });
    try t.session.start(.fromRaw(0), t.section("a"));
    try t.effects();
    try expect.equal(@as(i64, 3), t.memory.get(t.fact("found")).int);
    try t.line("Enough.");
    try t.line("2 clues.");
    try t.end();
}

test "marks are given by where they fall in the finished words, whatever the values and branches wrote" {
    const t = try Told.init(gpa, &.{
        \\facts:
        \\  met: bool
        \\  name: text
        \\== a
        \\[b]{name}[/b], the [wave 2, "a, b"]{met: [i]river[/i] | sea}[/wave] moved.[pause 0.5/] \[sic\]
        \\* { not met } [b]Go[/b] on.
        \\  -> end
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    const marks = struct {
        fn are(want: []const run.Mark, got: []const run.Mark) !void {
            try expect.equal(want.len, got.len);
            for (want, got) |w, g| {
                try std.testing.expectEqualStrings(w.key, g.key);
                try expect.equal(w.values.len, g.values.len);
                for (w.values, g.values) |a, b| try std.testing.expectEqualStrings(a, b);
                try expect.equal(w.start, g.start);
                try expect.equal(w.end, g.end);
            }
        }
    };
    // what a player typed is words, brackets and all
    try t.memory.set(t.fact("name"), .{ .text = "[i]Zoë" });
    try t.session.start(.fromRaw(0), t.section("a"));
    const said = (try t.session.next(.fromRaw(0))).line;
    try std.testing.expectEqualStrings("[i]Zoë, the sea moved. [sic]", said.text);
    try marks.are(&.{
        .{ .key = "b", .values = &.{}, .start = 0, .end = 7 },
        .{ .key = "wave", .values = &.{ "2", "a, b" }, .start = 13, .end = 16 },
        .{ .key = "pause", .values = &.{"0.5"}, .start = 23, .end = 23 },
    }, said.marks);
    const held = (try t.session.held(.fromRaw(0))).?;
    try marks.are(said.marks, held.marks);
    const offered = (try t.session.next(.fromRaw(0))).choices;
    try std.testing.expectEqualStrings("Go on.", offered[0].text);
    try marks.are(&.{.{ .key = "b", .values = &.{}, .start = 0, .end = 2 }}, offered[0].marks);

    try t.memory.set(t.fact("name"), .{ .text = "Al" });
    try t.memory.set(t.fact("met"), .{ .boolean = true });
    try t.session.start(.fromRaw(1), t.section("a"));
    const met = (try t.session.next(.fromRaw(1))).line;
    try std.testing.expectEqualStrings("Al, the river moved. [sic]", met.text);
    try marks.are(&.{
        .{ .key = "b", .values = &.{}, .start = 0, .end = 2 },
        .{ .key = "wave", .values = &.{ "2", "a, b" }, .start = 8, .end = 13 },
        .{ .key = "i", .values = &.{}, .start = 8, .end = 13 },
        .{ .key = "pause", .values = &.{"0.5"}, .start = 20, .end = 20 },
    }, met.marks);
}

test "a line held while its words become another language's has its plural chosen by that language" {
    const t = try Told.init(gpa, &.{
        \\facts:
        \\  wolves: int
        \\== a
        \\{wolves as one: A wolf | other: {wolves} wolves}. ^w1
        \\-> end
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    const Rules = struct {
        fn plural(_: ?*anyopaque, locale: []const u8, n: i64) []const u8 {
            if (std.mem.eql(u8, locale, "pl")) return if (n == 1) "one" else if (n < 5) "few" else "many";
            return if (n == 1) "one" else "other";
        }
    };
    t.session.deinit();
    t.session = try .init(gpa, &t.story, &t.words, t.memory.store(), &t.host, .{ .language = .{ .plural = Rules.plural } });
    try t.memory.set(t.fact("wolves"), .{ .int = 3 });
    try t.session.start(.fromRaw(0), t.section("a"));
    try t.line("3 wolves.");
    const bytes = try story.writeStrings(gpa, &.{.{ .id = try story.lineId("w1"), .id_text = "w1", .template = "{0?one:Wilk|few:{1} wilki|many:{1} wilków|other:{1} wilka}." }}, "pl", t.story.hash());
    defer gpa.free(bytes);
    const polish: story.Strings = try .init(bytes, .{});
    t.session.words = &polish;
    try std.testing.expectEqualStrings("3 wilki.", (try t.session.held(.fromRaw(0))).?.text);
}

test "a weighted pool draws by weight, the same draws in a replay" {
    const t = try Told.init(gpa, &.{
        \\== talk
        \\-> merchant ->
        \\-> talk
        \\== merchant (pool)
        \\= rumour    when { true }
        \\  [weight 3]
        \\  They say the mill burned.
        \\= weather   when { true }
        \\  [weight 7]
        \\  Rain again.
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("talk"));
    var rumours: usize = 0;
    for (0..1000) |_| {
        const step = try t.session.next(.fromRaw(0));
        if (std.mem.eql(u8, step.line.text, "They say the mill burned.")) rumours += 1;
    }
    // three in ten, give or take what a thousand draws give
    try std.testing.expect(rumours > 240 and rumours < 360);
}

test "a migration runs once, when an older save loads, and never in a new game" {
    const t = try Told.init(gpa, &.{
        \\version: 2
        \\facts (world):
        \\  honor:  int from -100 to 100
        \\  karma:  int
        \\== fixes (rules)
        \\= karma_is_honor
        \\  [migrate 2]
        \\  [honor += 10]
        \\= noticed   when { honor > 50 }
        \\  [karma += 1]
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    var owners: [facts.max_scopes]u64 = @splat(0);
    var rules: react.Rules = try .init(gpa, &t.story, t.memory.store(), &t.host, &owners, .{});
    defer rules.deinit();
    // a save from version 1: its version fact says so
    try t.memory.set(t.story.versionFact(), .{ .int = 1 });
    const fired = try rules.migrate();
    try expect.equal(@as(usize, 1), fired.len);
    for (fired[0].effects) |e| _ = try facts.apply(t.memory.store(), e);
    try expect.equal(@as(i64, 10), t.memory.get(t.fact("honor")).int);
    try expect.equal(@as(usize, 0), (try rules.migrate()).len);
    // a new game is of this version from the start
    try t.memory.set(t.story.versionFact(), .{ .int = 0 });
    try rules.start();
    try expect.equal(@as(usize, 0), (try rules.migrate()).len);
}

test "a save several versions behind is migrated a version at a time, whatever its version says it is" {
    const t = try Told.init(gpa, &.{
        \\version: 3
        \\facts (world):
        \\  honor:  int
        \\  karma:  int
        \\== fixes (rules)
        \\= karma_is_honor   when { honor > 50 }
        \\  [migrate 3]
        \\  [karma = honor]
        \\= honor_is_wide
        \\  [migrate 2]
        \\  [honor += 100]
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    var owners: [facts.max_scopes]u64 = @splat(0);
    var rules: react.Rules = try .init(gpa, &t.story, t.memory.store(), &t.host, &owners, .{});
    defer rules.deinit();
    const version = t.story.versionFact();
    // the version a save keeps is any int its bytes hold
    for ([_]i64{ 1, std.math.minInt(i64) }) |saved| {
        try t.memory.set(version, .{ .int = saved });
        try t.memory.set(t.fact("honor"), .{ .int = 5 });
        try t.memory.set(t.fact("karma"), .{ .int = 0 });
        const fired = try rules.migrate();
        try expect.equal(@as(usize, 2), fired.len);
        try std.testing.expectEqualStrings("honor_is_wide", fired[0].name);
        for (fired) |f| for (f.effects) |e| {
            _ = try facts.apply(t.memory.store(), e);
        };
        try expect.equal(@as(i64, 105), t.memory.get(t.fact("karma")).int);
        try expect.equal(@as(i64, 3), t.memory.get(version).int);
    }
    try t.memory.set(version, .{ .int = std.math.maxInt(i64) });
    try expect.equal(@as(usize, 0), (try rules.migrate()).len);
}

const delivery_schema: check.Schema = .{ .keys = &.{
    .{ .name = "delivery", .on = .{ .line = true }, .value = .text },
    .{ .name = "pause", .on = .{ .line = true }, .value = .number },
} };

test "a delivery reaches the host as a tag of the key it names, its words in the string table beside the line" {
    const t = try Told.init(gpa, &.{
        \\cast:
        \\  astro  "Astro"
        \\== a
        \\ASTRO (laughing manically): Not even close. ^k1
        \\  [pause 2]
        \\-> end
    }, .{ .schema = &delivery_schema, .delivery = "delivery" }, &.{}, testing.NoHost{});
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("a"));
    const step = try t.session.next(.fromRaw(0));
    try std.testing.expectEqualStrings("Not even close.", step.line.text);
    const d = t.story.tagNamed(step.line.tags, "delivery").?;
    const words = t.story.tagValue(d.values.start);
    try std.testing.expectEqualStrings("laughing manically", words.text);
    try std.testing.expectEqualStrings("laughing manically", t.words.template(words.line.?).?);
    try std.testing.expectEqualStrings("k1", t.story.tagValue(t.story.tagNamed(step.line.tags, "id").?.values.start).text);
}

test "an expression that holds more values at once than a compiled story works out is refused where it is written" {
    // each level waits with two values for the one within it
    const Nested = struct {
        fn story(comptime deep: usize) []const u8 {
            comptime var open: []const u8 = "";
            comptime var close: []const u8 = "";
            inline for (0..deep) |_| {
                open = open ++ "met or met and (";
                close = close ++ ")";
            }
            return "facts:\n  met: bool (game)\n== s\n{ " ++ open ++ "met" ++ close ++ " } Go.\n-> end\n";
        }
    };
    const t = try Told.init(gpa, &.{Nested.story(30)}, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("s"));
    try t.end();

    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var diags: syntax.Diagnostics = .{};
    defer diags.deinit(gpa);
    const tree = try a.create(syntax.ast.File);
    tree.* = try syntax.parse(a, gpa, &diags, 0, "a.river", Nested.story(32));
    var checked = try check.run(gpa, &diags, tree[0..1], .{});
    defer checked.deinit();
    try expect.equal(@as(usize, 0), diags.errors());
    try expect.failure(error.StoryHasErrors, compile.run(gpa, &diags, &checked, .{}));
    try expect.equal(@as(usize, 1), diags.errors());
    const d = diags.list.items[diags.list.items.len - 1];
    try expect.equal(@as(u32, 4), tree.place(d.span).line);
    try std.testing.expectEqualStrings("this holds more values at once than a compiled story works out (64): write part of it apart", d.message);
}

test "a story with an error is refused, however many warnings come before it" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var rows: std.ArrayList(u8) = .empty;
    for (0..syntax.source.max_diagnostics + 100) |_| try rows.appendSlice(a, "Ada: hello.\n");
    // a section that is not there, and one that runs off its end
    for ([_][]const u8{ "-> nowhere\n", "" }) |last| {
        var diags: syntax.Diagnostics = .{};
        defer diags.deinit(gpa);
        const tree = try a.create(syntax.ast.File);
        tree.* = try syntax.parse(a, gpa, &diags, 0, "a.river", try a.print("cast:\n  ada  \"Ada\"\n== s\n{s}{s}", .{ rows.items, last }));
        var checked = try check.run(gpa, &diags, tree[0..1], .{});
        defer checked.deinit();
        try std.testing.expect(diags.errors() > 0);
        try expect.equal(syntax.source.Severity.err, diags.list.items[diags.list.items.len - 1].severity);
        try expect.failure(error.StoryHasErrors, compile.run(gpa, &diags, &checked, .{}));
    }
}

test "what the compiled format cannot hold is refused where it is written: a name past its length" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const long: []const u8 = &@as([300]u8, @splat('a'));
    const cases = .{
        // a fact's, a section's, and a line's id that names the state its alternatives keep
        .{ "facts:\n  " ++ long ++ ": bool\n== s\n{ " ++ long ++ " } Go.\n-> end\n", 2 },
        .{ "== " ++ long ++ "\nGo.\n-> end\n", 1 },
        .{ "== s\n{seq: a | b} ^" ++ long ++ "\n-> end\n", 2 },
    };
    inline for (cases) |case| {
        var diags: syntax.Diagnostics = .{};
        defer diags.deinit(gpa);
        const tree = try a.create(syntax.ast.File);
        tree.* = try syntax.parse(a, gpa, &diags, 0, "a.river", case[0]);
        var checked = try check.run(gpa, &diags, tree[0..1], .{});
        defer checked.deinit();
        try expect.equal(@as(usize, 0), diags.errors());
        try expect.failure(error.StoryHasErrors, compile.run(gpa, &diags, &checked, .{}));
        try expect.equal(@as(usize, 1), diags.errors());
        const d = diags.list.items[diags.list.items.len - 1];
        try expect.equal(@as(u32, case[1]), tree.place(d.span).line);
        try std.testing.expectEqualStrings("this name, with the names it is written within, is longer than a compiled story holds (256 bytes): shorten it", d.message);
    }
}

test "a named condition is what is in its braces, wherever it is read" {
    const declared =
        \\facts:
        \\  coins: int   (game)
        \\  met: bool
        \\
    ;
    const reads =
        \\== a
        \\{ READY } Go.
        \\* { not (READY) } Wait.
        \\  [met = (FLUSH)]
        \\  -> b
        \\* { met and (FLUSH) } Leave.
        \\  -> end
        \\== b
        \\{READY: Yes. | No.}
        \\-> end
        \\== r (rules)
        \\= lit   when { READY }
        \\  [met = false]
        \\
    ;
    const named = "conditions:\n  ready  when { flush and not met or seen(b) }\n  flush  when { coins > 5 }\n  back   when { seen(b) }\n";
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    // each name written out where it is read
    const whole = try std.mem.replaceOwned(u8, a, try std.mem.replaceOwned(u8, a, reads, "READY", "coins > 5 and not met or seen(b)"), "FLUSH", "coins > 5");
    const short = try std.mem.replaceOwned(u8, a, try std.mem.replaceOwned(u8, a, reads, "READY", "ready"), "FLUSH", "flush");
    var out = try testing.compiled(gpa, a, &.{try std.mem.concat(a, u8, &.{ declared, whole })}, .{}, &.{});
    defer out.deinit(gpa);
    var by_name = try testing.compiled(gpa, a, &.{try std.mem.concat(a, u8, &.{ declared, named, short })}, .{}, &.{});
    defer by_name.deinit(gpa);
    try expect.equalSlices(u8, out.graph, by_name.graph);
    try expect.equalSlices(u8, out.words, by_name.words);
}

test "a place seen is true once it was, by a condition's name too" {
    const t = try Told.init(gpa, &.{
        \\conditions:
        \\  back   when { seen(b) }
        \\== gate
        \\-> a
        \\== a
        \\{ back } Again.
        \\{ not back } First.
        \\* On.
        \\  -> b
        \\== b
        \\-> a
    }, .{}, &.{}, testing.NoHost{});
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("a"));
    try t.line("First.");
    try t.choices(&.{"On."});
    try t.session.choose(.fromRaw(0), 0);
    try t.line("Again.");
}
