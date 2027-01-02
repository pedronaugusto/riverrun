//! The run layer's tests: stories built by hand and told step by step.

const std = @import("std");
const expect = @import("shakedown").expect;
const facts = @import("../facts.zig");
const story = @import("../story.zig");
const Session = @import("Session.zig");
const testing = @import("testing.zig");
const run_host = @import("host.zig");

const Builder = story.Builder;
const Term = story.Term;
const Told = testing.Told;
const say = testing.say;
const gpa = std.testing.allocator;

// kitchen_1985: a letter with a value and words chosen by a condition, the
// father's "Go.", a gather the choices return to, a once-only choice, one
// closed until `carried has play`, a sticky one whose line carries an
// effect, a jump to the fork, a choice gated by a query, effects, the end.
fn kitchen() !testing.Built {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const life_scope = try b.scope("life");
    const player = try b.scope("player");
    const sides = try b.enumeration(&.{ "stay", "go" });
    const memories = try b.enumeration(&.{ "play", "gave", "hands" });
    const life = try b.fact(.{ .name = "life", .scope = life_scope, .kind = .one_of, .enumeration = sides });
    const carried = try b.fact(.{ .name = "carried", .scope = player, .kind = .set_of, .enumeration = memories });
    const dad = try b.castMember(.{ .name = "dad", .display = try b.line("cast.dad", "Dad") });
    const lived = try b.externFn("lived", &.{.{ .kind = .one_of, .enumeration = sides }}, .{ .kind = .boolean }, false);
    const go = Term.item(sides.raw(), 1);
    const kitchen_s = try testing.scene(&b, "kitchen_1985");
    const fork_s = try testing.scene(&b, "fork_1985");

    const ask = try b.reserve();
    const offer = try b.reserve();
    const letter = try b.text(try b.line("letter", "The last bus north leaves at {0}. {1:You came all this way.|You came.}"), &.{
        .{ .kind = .value, .expr = try b.expr(&.{.of(.text, try b.literal("22:40"))}) },
        .{ .kind = .choose, .expr = try b.expr(&.{ .of(.fact, life.raw()), go, .of(.eq, 0) }), .arity = 2 },
    });
    const go_line = try b.node(.{ .step = .{ .line = .{ .text = try testing.words(&b, "go", "Go."), .speaker = dad, .next = ask } } });
    b.enter(kitchen_s, try b.node(.{ .step = .{ .line = .{ .text = letter, .next = go_line } } }));
    b.define(ask, .{ .step = .{ .gather = .{ .visits = try b.visits("kitchen_1985.ask"), .next = offer } } });
    const leave = try b.node(.{ .step = .{ .jump = fork_s } });
    const kept = try b.effectList(&.{.{ .add = .{ .fact = carried, .item = 2 } }});
    const go_on = try b.node(.{ .step = .{ .line = .{ .text = try testing.words(&b, "go_on", "Go on. Go."), .speaker = dad, .effects = kept, .next = leave } } });
    b.define(offer, .{ .step = .{ .choices = .{ .choices = try b.choiceList(&.{
        .{ .text = try testing.words(&b, "shop", "Who'll run the shop?"), .visits = try b.visits("shop"), .target = try say(&b, "ran", "I ran it before you could walk.", ask) },
        .{
            .text = try testing.words(&b, "play", "You could still play, Dad."),
            .cond = try b.expr(&.{ .of(.fact, carried.raw()), Term.item(memories.raw(), 0), .of(.has, 0) }),
            .visits = try b.visits("play"),
            .target = try say(&b, "listen", "Who'd listen?", ask),
        },
        .{ .text = try testing.words(&b, "case", "Pick up the case."), .sticky = true, .visits = try b.visits("case"), .target = go_on },
    }) } } });

    const end = try b.node(.{ .step = .end });
    const board = try b.node(.{ .step = .{ .effects = .{ .effects = try b.effectList(&.{.{ .set = .{ .fact = life, .value = try b.expr(&.{go}) } }}), .next = end } } });
    const unlived = try b.expr(&.{ go, .of(.query, lived.raw()), .of(.not, 0) });
    b.enter(fork_s, try b.node(.{ .step = .{ .choices = .{ .choices = try b.choiceList(&.{
        .{ .text = try testing.words(&b, "get_on", "Get on"), .cond = unlived, .visits = try b.visits("get_on"), .target = board },
    }), .next = end } } }));
    return testing.finish(&b, gpa);
}

test "kitchen_1985 is told step by step: lines, choices open and closed, a gather, a jump, the end" {
    var lives: testing.Lives = .{};
    const t = try Told.init(gpa, try kitchen(), &lives, testing.Lives.impls);
    defer t.deinit();
    const s = &t.session;
    const flow: Session.FlowId = .fromRaw(0);
    try s.start(flow, t.section("kitchen_1985"));
    try t.expectLine(0, "The last bus north leaves at 22:40. You came.");
    const go = (try s.next(flow)).line;
    try std.testing.expectEqualStrings("Dad", (try s.speaker(t.arena.allocator(), go.speaker.?)).?);

    var offered = (try s.next(flow)).choices;
    try expect.equal(@as(usize, 3), offered.len);
    try std.testing.expect(offered[0].open and !offered[1].open and offered[2].open);
    try std.testing.expectEqualStrings("You could still play, Dad.", offered[1].text);
    try std.testing.expect(try s.told(flow) != null);
    try expect.failure(error.AwaitingChoice, s.next(flow));
    try expect.failure(error.ChoiceClosed, s.choose(flow, 1));
    try expect.failure(error.NoSuchChoice, s.choose(flow, 3));
    try s.choose(flow, 0);
    try t.expectLine(0, "I ran it before you could walk.");

    offered = (try s.next(flow)).choices;
    try expect.equal(@as(usize, 2), offered.len);
    try std.testing.expectEqualStrings("Pick up the case.", offered[1].text);
    try s.choose(flow, 1);
    const last = (try s.next(flow)).line;
    try std.testing.expectEqualStrings("Go on. Go.", last.text);
    try expect.equal(@as(usize, 1), last.effects.len);
    try std.testing.expect(t.memory.get(t.fact("carried")).set_of.count() == 0);

    offered = (try s.next(flow)).choices;
    try std.testing.expect(offered[0].open);
    try std.testing.expect(lives.asked > 0);
    try s.choose(flow, 0);
    const board = (try s.next(flow)).effects;
    try expect.equal(@as(u16, 1), board[0].set.value.one_of);
    try t.expectEnd(0);
    try expect.equal(@as(?story.NodeId, null), try s.told(flow));
    try t.expectEnd(0);
    try expect.equal(@as(i64, 2), t.memory.get(t.fact("visits:kitchen_1985.ask")).int);
}

test "a choice opens when the facts say so, and a lived life closes the fork" {
    var lives: testing.Lives = .{ .lived = true };
    const t = try Told.init(gpa, try kitchen(), &lives, testing.Lives.impls);
    defer t.deinit();
    const s = &t.session;
    const flow: Session.FlowId = .fromRaw(0);
    var carried: facts.Set = .empty;
    carried.set(0);
    try t.memory.set(t.fact("carried"), .{ .set_of = carried });
    try t.memory.set(t.fact("life"), .{ .one_of = 1 });
    try s.start(flow, t.section("kitchen_1985"));
    try t.expectLine(0, "The last bus north leaves at 22:40. You came all this way.");
    _ = try t.line(0);
    const offered = (try s.next(flow)).choices;
    try std.testing.expect(offered[1].open);
    try s.choose(flow, 2);
    _ = try t.line(0);
    // Every choice at the fork is closed, so the flow goes past them.
    try t.expectEnd(0);
}

test "a line's effects are handed over with it and applied only by the host" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const player = try b.scope("player");
    const memories = try b.enumeration(&.{ "play", "gave" });
    const carried = try b.fact(.{ .name = "carried", .scope = player, .kind = .set_of, .enumeration = memories });
    const hide = try testing.scene(&b, "hide_1969");
    const listen = try say(&b, "listen", "Who'd listen?", null);
    const effects = try b.effectList(&.{.{ .add = .{ .fact = carried, .item = 0 } }});
    b.enter(hide, try b.node(.{ .step = .{ .line = .{ .text = try testing.words(&b, "play", "You could still play, Frank."), .effects = effects, .next = listen } } }));
    const t = try Told.plain(gpa, try testing.finish(&b, gpa));
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("hide_1969"));
    const heard = (try t.session.next(.fromRaw(0))).line;
    try std.testing.expect(t.memory.get(t.fact("carried")).set_of.count() == 0);
    _ = try facts.apply(t.memory.store(), heard.effects[0]);
    try std.testing.expect(t.memory.get(t.fact("carried")).set_of.isSet(0));
    try t.expectLine(0, "Who'd listen?");
    try t.expectEnd(0);
}

test "a role that is a `one of` is said by its value's name, as any fact is" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const life = try b.scope("life");
    const sides = try b.enumeration(&.{ "north", "south" });
    const side = try b.fact(.{ .name = "side", .scope = life, .kind = .one_of, .enumeration = sides, .role = .game });
    const ride = try testing.scene(&b, "ride");
    const said = try b.text(try b.line("ride.for", "You ride for the {0}."), &.{.{ .kind = .value, .expr = try b.expr(&.{.of(.role, side.raw())}) }});
    b.enter(ride, try b.node(.{ .step = .{ .line = .{ .text = said } } }));
    const t = try Told.plain(gpa, try testing.finish(&b, gpa));
    defer t.deinit();
    try t.memory.set(t.fact("side"), .{ .one_of = 1 });
    try t.session.start(.fromRaw(0), t.section("ride"));
    try t.expectLine(0, "You ride for the south.");
    try t.expectEnd(0);
}

test "an int's change is handed over with its amount worked out" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const life = try b.scope("life");
    const points = try b.fact(.{ .name = "ryuji_points", .scope = life, .kind = .int });
    const ramen = try testing.scene(&b, "ramen");
    const effects = try b.effectList(&.{
        .{ .change = .{ .fact = points, .by = try b.expr(&.{.of(.int, try b.int(2))}) } },
        .{ .change = .{ .fact = points, .by = try b.expr(&.{.of(.int, try b.int(-5))}) } },
    });
    b.enter(ramen, try b.node(.{ .step = .{ .line = .{ .text = try testing.words(&b, "sure", "Sure."), .effects = effects } } }));
    const t = try Told.plain(gpa, try testing.finish(&b, gpa));
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("ramen"));
    const said = (try t.session.next(.fromRaw(0))).line;
    try expect.equal(@as(i64, 2), said.effects[0].change.by);
    for (said.effects) |e| _ = try facts.apply(t.memory.store(), e);
    try expect.equal(@as(i64, -3), t.memory.get(t.fact("ryuji_points")).int);
}

// A pool of the wake's night: a plain candidate, one for the front room, one
// for the front room at ten; and a pool of two equals.
fn night() !testing.Built {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const life = try b.scope("life");
    // the kitchen first: a `one of` starts at its first value
    const rooms = try b.enumeration(&.{ "kitchen", "front" });
    const room = try b.fact(.{ .name = "room", .scope = life, .kind = .one_of, .enumeration = rooms, .role = .game });
    const hour = try b.fact(.{ .name = "hour", .scope = life, .kind = .int, .role = .game });
    const at_front = [_]Term{ .of(.fact, room.raw()), Term.item(rooms.raw(), 1), .of(.eq, 0) };
    const at_ten = [_]Term{ .of(.fact, hour.raw()), .of(.int, try b.int(22)), .of(.eq, 0) };
    const front_at_ten = [_]Term{ at_front[0], at_front[1], at_front[2], at_ten[0], at_ten[1], at_ten[2], .of(.@"and", 0) };
    const night_s = try b.section(.{ .name = "night", .kind = .pool, .visits = try b.visits("night") });
    try b.candidate(night_s, .{ .name = "plain", .entry = try say(&b, "plain", "The house is quiet.", null), .visits = try b.visits("night.plain"), .seen = try b.state("night.plain") });
    try b.candidate(night_s, .{ .name = "front", .when = try b.expr(&at_front), .entry = try say(&b, "front", "The front room is full.", null), .visits = try b.visits("night.front"), .seen = try b.state("night.front") });
    try b.candidate(night_s, .{ .name = "glasses", .when = try b.expr(&front_at_ten), .entry = try say(&b, "glasses", "Her reading glasses, folded.", null), .visits = try b.visits("night.glasses"), .seen = try b.state("night.glasses") });
    const twins = try b.section(.{ .name = "twins", .kind = .pool, .visits = try b.visits("twins") });
    try b.candidate(twins, .{ .name = "a", .entry = try say(&b, "a", "A.", null), .visits = try b.visits("twins.a"), .seen = try b.state("twins.a") });
    try b.candidate(twins, .{ .name = "b", .entry = try say(&b, "b", "B.", null), .visits = try b.visits("twins.b"), .seen = try b.state("twins.b") });
    const eulogy = try b.section(.{ .name = "eulogy", .kind = .pool, .pick = 2, .visits = try b.visits("eulogy") });
    try b.candidate(eulogy, .{ .name = "one", .entry = try say(&b, "one", "One.", null), .visits = try b.visits("eulogy.one"), .seen = try b.state("eulogy.one") });
    try b.candidate(eulogy, .{ .name = "two", .when = try b.expr(&at_front), .entry = try say(&b, "two", "Two.", null), .visits = try b.visits("eulogy.two"), .seen = try b.state("eulogy.two") });
    try b.candidate(eulogy, .{ .name = "three", .when = try b.expr(&front_at_ten), .entry = try say(&b, "three", "Three.", null), .visits = try b.visits("eulogy.three"), .seen = try b.state("eulogy.three") });
    return testing.finish(&b, gpa);
}

test "a pool gives the most specific candidate that holds, then takes turns among equals" {
    const t = try Told.plain(gpa, try night());
    defer t.deinit();
    const s = &t.session;
    const flow: Session.FlowId = .fromRaw(0);
    try s.start(flow, t.section("night"));
    try t.expectLine(0, "The house is quiet.");
    try t.expectEnd(0);
    try t.memory.set(t.fact("room"), .{ .one_of = 1 });
    try s.start(flow, t.section("night"));
    try t.expectLine(0, "The front room is full.");
    try t.memory.set(t.fact("hour"), .{ .int = 22 });
    try s.start(flow, t.section("night"));
    try t.expectLine(0, "Her reading glasses, folded.");

    var said: [4][]const u8 = undefined;
    for (&said) |*w| {
        try s.start(flow, t.section("twins"));
        w.* = try t.memory.gpa.dupe(u8, try t.line(0));
    }
    defer for (said) |w| gpa.free(w);
    try std.testing.expect(!std.mem.eql(u8, said[0], said[1]));
    try std.testing.expectEqualStrings(said[0], said[2]);
    try std.testing.expectEqualStrings(said[1], said[3]);

    try s.start(flow, t.section("eulogy"));
    try t.expectLine(0, "Three.");
    try t.expectLine(0, "Two.");
    try t.expectEnd(0);
}

// One line of each alternative, a scene each.
fn alternatives() !testing.Built {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    inline for (.{ .{ "sequence", story.SlotKind.sequence }, .{ "cycle", story.SlotKind.cycle }, .{ "once", story.SlotKind.once }, .{ "shuffle", story.SlotKind.shuffle } }) |alt| {
        const sec = try testing.scene(&b, alt[0]);
        const t = try b.text(try b.line(alt[0], "{0:a|b|c}"), &.{.{ .kind = alt[1], .arity = 3, .state = try b.state(alt[0]) }});
        b.enter(sec, try b.node(.{ .step = .{ .line = .{ .text = t } } }));
    }
    return testing.finish(&b, gpa);
}

fn tellAgain(t: *Told, section: []const u8) ![]const u8 {
    try t.session.start(.fromRaw(0), t.section(section));
    return t.line(0);
}

test "alternatives go in sequence, in a cycle, once, and shuffled by the seed" {
    const t = try Told.plain(gpa, try alternatives());
    defer t.deinit();
    for ([_][]const u8{ "a", "b", "c", "c" }) |w| try std.testing.expectEqualStrings(w, try tellAgain(t, "sequence"));
    for ([_][]const u8{ "a", "b", "c", "a" }) |w| try std.testing.expectEqualStrings(w, try tellAgain(t, "cycle"));
    for ([_][]const u8{ "a", "b", "c" }) |w| try std.testing.expectEqualStrings(w, try tellAgain(t, "once"));
    // used up, the line says nothing and is not handed over: the flow goes on to its end
    try t.session.start(.fromRaw(0), t.section("once"));
    try t.expectEnd(0);
    try t.memory.set(t.story.seed(), .{ .int = 7 });
    for (0..2) |_| {
        var seen: [3]bool = @splat(false);
        for (0..3) |_| seen[(try tellAgain(t, "shuffle"))[0] - 'a'] = true;
        try std.testing.expect(seen[0] and seen[1] and seen[2]);
    }
}

test "an alternative whose state is as far as an int goes is said still, and moves on" {
    const t = try Told.plain(gpa, try alternatives());
    defer t.deinit();
    const most = std.math.maxInt(i64);
    // the cycle's is one past a whole number of rounds
    inline for (.{ .{ "sequence", "c", 3 }, .{ "cycle", "b", 2 } }) |alt| {
        try t.memory.set(t.fact("state:" ++ alt[0]), .{ .int = most });
        try std.testing.expectEqualStrings(alt[1], try tellAgain(t, alt[0]));
        try expect.equal(@as(i64, alt[2]), t.memory.get(t.fact("state:" ++ alt[0])).int);
    }
    // used up long since
    try t.memory.set(t.fact("state:once"), .{ .int = most });
    try t.session.start(.fromRaw(0), t.section("once"));
    try t.expectEnd(0);
    try t.memory.set(t.fact("state:shuffle"), .{ .int = most });
    _ = try tellAgain(t, "shuffle");
    try expect.equal(@as(i64, most), t.memory.get(t.fact("state:shuffle")).int);
}

test "the same story, facts and choices tell the same way" {
    var said: [2][9]u8 = undefined;
    for (&said) |*run| {
        const t = try Told.plain(gpa, try alternatives());
        defer t.deinit();
        try t.memory.set(t.story.seed(), .{ .int = 41 });
        for (run) |*c| c.* = (try tellAgain(t, "shuffle"))[0];
    }
    try expect.equalSlices(u8, &said[0], &said[1]);
}

// A scene that calls an aside and goes on, a scene with choices, and the aside.
fn calls() !testing.Built {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const main = try testing.scene(&b, "main");
    const aside = try testing.scene(&b, "aside");
    const ask = try testing.scene(&b, "ask");
    b.enter(aside, try say(&b, "two", "two", try b.node(.{ .step = .ret })));
    const three = try say(&b, "three", "three", null);
    b.enter(main, try say(&b, "one", "one", try b.node(.{ .step = .{ .call = .{ .section = aside, .next = three } } })));
    const done = try say(&b, "done", "done", null);
    const choices = try b.node(.{ .step = .{ .choices = .{ .choices = try b.choiceList(&.{
        .{ .text = try testing.words(&b, "yes", "Yes"), .visits = try b.visits("yes"), .target = done },
    }) } } });
    b.enter(ask, try say(&b, "first", "first", choices));
    return testing.finish(&b, gpa);
}

test "a call returns to the step after it, and an interruption to where the flow was" {
    const t = try Told.plain(gpa, try calls());
    defer t.deinit();
    const s = &t.session;
    const flow: Session.FlowId = .fromRaw(0);
    try s.start(flow, t.section("main"));
    for ([_][]const u8{ "one", "two", "three" }) |w| try t.expectLine(0, w);
    try std.testing.expect(try s.told(flow) != null);
    try t.expectEnd(0);
    // told out of steps, not by an end written
    try expect.equal(@as(?story.NodeId, null), try s.told(flow));

    try s.start(flow, t.section("main"));
    try t.expectLine(0, "one");
    try s.interrupt(flow, t.section("aside"));
    try t.expectLine(0, "two");
    try t.expectLine(0, "two");
    try t.expectLine(0, "three");

    try s.start(flow, t.section("ask"));
    try t.expectLine(0, "first");
    _ = (try s.next(flow)).choices;
    try s.interrupt(flow, t.section("aside"));
    try t.expectLine(0, "two");
    try expect.equal(@as(usize, 1), (try s.next(flow)).choices.len);
    try s.choose(flow, 0);
    try t.expectLine(0, "done");
}

/// Answers whether it is ready, or cannot answer yet.
const Asked = struct {
    failing: bool = false,

    const impls = .{ .ready = ready };

    fn ready(a: *Asked, _: run_host.Context) error{NotYet}!bool {
        return if (a.failing) error.NotYet else true;
    }
};

test "a call or an interruption that fails leaves the flow where it was, and nothing counted" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const ready = try b.externFn("ready", &.{}, .{ .kind = .boolean }, false);
    const barks = try b.section(.{ .name = "barks", .kind = .pool, .pick = 1, .visits = try b.visits("barks") });
    try b.candidate(barks, .{ .name = "only", .when = try b.expr(&.{.of(.query, ready.raw())}), .entry = try say(&b, "woof", "woof", null), .visits = try b.visits("barks.only"), .seen = try b.state("barks.only") });
    const main = try testing.scene(&b, "main");
    const after = try say(&b, "after", "after", null);
    b.enter(main, try say(&b, "before", "before", try b.node(.{ .step = .{ .call = .{ .section = barks, .next = after } } })));
    const ask = try testing.scene(&b, "ask");
    b.enter(ask, try b.node(.{ .step = .{ .choices = .{ .choices = try b.choiceList(&.{
        .{ .text = try testing.words(&b, "yes", "Yes"), .visits = try b.visits("yes"), .target = try say(&b, "done", "done", null) },
    }) } } }));
    var asked: Asked = .{};
    const t = try Told.init(gpa, try testing.finish(&b, gpa), &asked, Asked.impls);
    defer t.deinit();
    const s = &t.session;
    const flow: Session.FlowId = .fromRaw(0);
    try s.start(flow, t.section("main"));
    try t.expectLine(0, "before");
    asked.failing = true;
    try expect.failure(error.QueryFailed, s.next(flow));
    try expect.failure(error.QueryFailed, s.next(flow));
    try expect.equal(@as(i64, 0), t.memory.get(t.fact("visits:barks")).int);
    try expect.equal(@as(i64, 0), t.memory.get(t.story.turn()).int);
    asked.failing = false;
    for ([_][]const u8{ "woof", "after" }) |w| try t.expectLine(0, w);
    try t.expectEnd(0);
    // the choices on offer are on offer still, and what follows them is told once
    try s.start(flow, t.section("ask"));
    try expect.equal(@as(usize, 1), (try s.next(flow)).choices.len);
    asked.failing = true;
    try expect.failure(error.QueryFailed, s.interrupt(flow, t.section("barks")));
    try expect.equal(@as(i64, 1), t.memory.get(t.fact("visits:barks")).int);
    try s.choose(flow, 0);
    try t.expectLine(0, "done");
    try t.expectEnd(0);
}

test "a flow says how many interruptions it has yet to go back from, and how many it ended within" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const silent = try testing.scene(&b, "silent");
    b.enter(silent, try b.node(.{ .step = .ret }));
    const over = try testing.scene(&b, "over");
    b.enter(over, try b.node(.{ .step = .end }));
    const calling = try testing.scene(&b, "calls");
    b.enter(calling, try b.node(.{ .step = .{ .call = .{ .section = silent, .next = try say(&b, "called", "Called.", null) } } }));
    const talk = try testing.scene(&b, "talk");
    b.enter(talk, try say(&b, "a", "A.", null));
    const t = try Told.plain(gpa, try testing.finish(&b, gpa));
    defer t.deinit();
    const s = &t.session;
    const flow: Session.FlowId = .fromRaw(0);
    try s.start(flow, t.section("talk"));
    try expect.equal(@as(u8, 0), try s.interruptions(flow));
    // `silent` first, then `calls`, then where the flow was
    try s.interrupt(flow, t.section("calls"));
    try s.interrupt(flow, t.section("silent"));
    try expect.equal(@as(u8, 2), try s.interruptions(flow));
    try t.expectLine(0, "Called.");
    try expect.equal(@as(u8, 1), try s.interruptions(flow));
    try t.expectLine(0, "A.");
    try expect.equal(@as(u8, 0), try s.interruptions(flow));
    try t.expectEnd(0);
    try expect.equal(@as(u8, 0), try s.interruptions(flow));
    try s.start(flow, t.section("talk"));
    try s.interrupt(flow, t.section("over"));
    try t.expectEnd(0);
    try expect.equal(@as(u8, 1), try s.interruptions(flow));
}

test "a flow ends in the section it ran out of: where it called or was interrupted, not what it called" {
    const t = try Told.plain(gpa, try calls());
    defer t.deinit();
    const s = &t.session;
    const flow: Session.FlowId = .fromRaw(0);
    try s.start(flow, t.section("main"));
    for ([_][]const u8{ "one", "two", "three" }) |w| try t.expectLine(0, w);
    try std.testing.expect(try s.endedIn(flow) == null);
    // nothing follows the line the aside comes up after
    try s.interrupt(flow, t.section("aside"));
    try t.expectLine(0, "two");
    try t.expectEnd(0);
    try std.testing.expect((try s.endedIn(flow)).?.eql(t.section("main")));
    try s.start(flow, t.section("aside"));
    try t.expectLine(0, "two");
    try t.expectEnd(0);
    try std.testing.expect((try s.endedIn(flow)).?.eql(t.section("aside")));
}

test "two flows tell over the same facts" {
    const t = try Told.plain(gpa, try calls());
    defer t.deinit();
    const s = &t.session;
    try s.start(.fromRaw(0), t.section("main"));
    try s.start(.fromRaw(1), t.section("main"));
    try t.expectLine(0, "one");
    try t.expectLine(1, "one");
    try t.expectLine(1, "two");
    try t.expectLine(0, "two");
    try expect.equal(@as(i64, 2), t.memory.get(t.fact("visits:aside")).int);
    try s.stop(.fromRaw(1));
    try expect.failure(error.FlowNotStarted, s.next(.fromRaw(1)));
    try t.expectLine(0, "three");
}

// `[persuaded = persuade(12)]` between two effects, then a branch on it.
fn persuasion() !testing.Built {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const life = try b.scope("life");
    const answers = try b.enumeration(&.{ "yes", "no" });
    const persuaded = try b.fact(.{ .name = "persuaded", .scope = life, .kind = .one_of, .enumeration = answers });
    const met = try b.fact(.{ .name = "met", .scope = life, .kind = .boolean });
    const tries = try b.fact(.{ .name = "tries", .scope = life, .kind = .int });
    const persuade = try b.externFn("persuade", &.{.{ .kind = .int }}, .{ .kind = .one_of, .enumeration = answers }, true);
    const talk = try testing.scene(&b, "talk");
    const agrees = try say(&b, "agrees", "She agrees.", null);
    const refuses = try say(&b, "refuses", "She doesn't.", null);
    const branch = try b.node(.{ .step = .{ .branch = .{ .cond = try b.expr(&.{ .of(.fact, persuaded.raw()), Term.item(answers.raw(), 0), .of(.eq, 0) }), .then = agrees, .otherwise = refuses } } });
    b.enter(talk, try b.node(.{ .step = .{ .effects = .{ .effects = try b.effectList(&.{
        .{ .set = .{ .fact = met, .value = try b.expr(&.{.of(.true, 0)}) } },
        .{ .call = .{ .action = persuade, .args = try b.expr(&.{.of(.int, try b.int(12))}), .result = persuaded } },
        .{ .set = .{ .fact = tries, .value = try b.expr(&.{.of(.int, try b.int(1))}) } },
    }), .next = branch } } }));
    return testing.finish(&b, gpa);
}

/// Persuades whoever is asked when the difficulty is below 20.
const Persuader = struct {
    tried: usize = 0,

    const impls = .{ .persuade = persuade };

    fn persuade(p: *Persuader, _: run_host.Context, difficulty: i64) u16 {
        p.tried += 1;
        return if (difficulty < 20) 0 else 1;
    }
};

test "an action with an outcome holds its flow until the host gives the outcome" {
    var persuader: Persuader = .{};
    const t = try Told.init(gpa, try persuasion(), &persuader, Persuader.impls);
    defer t.deinit();
    const s = &t.session;
    const flow: Session.FlowId = .fromRaw(0);
    try s.start(flow, t.section("talk"));
    try expect.failure(error.NoOutcomePending, s.outcome(flow, .{ .one_of = 0 }));
    try std.testing.expect((try s.next(flow)).effects[0].set.value.boolean);
    const asked = (try s.next(flow)).action;
    try expect.equal(@as(i64, 12), asked.call.args[0].int);
    try std.testing.expect(asked.call.result.?.eql(t.fact("persuaded")));
    try expect.failure(error.AwaitingOutcome, s.next(flow));
    try expect.failure(error.WrongKind, s.outcome(flow, .{ .int = 1 }));
    const answer = (try t.host.perform(asked.call, asked.context)).?;
    try expect.equal(@as(usize, 1), persuader.tried);
    try s.outcome(flow, answer);
    try expect.equal(@as(i64, 1), (try s.next(flow)).effects[0].set.value.int);
    try t.expectLine(0, "She agrees.");
    try t.expectEnd(0);
}

// Stories that break a bound: calls without end, jumps that say nothing, too many outcomes.
fn unbounded() !testing.Built {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const life = try b.scope("life");
    const done = try b.fact(.{ .name = "done", .scope = life, .kind = .boolean });
    const check = try b.externFn("check", &.{}, .{ .kind = .boolean }, true);
    const deeper = try testing.scene(&b, "deeper");
    b.enter(deeper, try b.node(.{ .step = .{ .call = .{ .section = deeper } } }));
    const spin = try testing.scene(&b, "spin");
    b.enter(spin, try b.node(.{ .step = .{ .jump = spin } }));
    var nine: [9]story.Effect = undefined;
    for (&nine) |*e| e.* = .{ .call = .{ .action = check, .args = .empty, .result = done } };
    const owing = try testing.scene(&b, "owing");
    b.enter(owing, try b.node(.{ .step = .{ .line = .{ .text = try testing.words(&b, "owing", "Nine checks."), .effects = try b.effectList(&nine) } } }));
    return testing.finish(&b, gpa);
}

/// Answers every check true.
const Checker = struct {
    const impls = .{ .check = check };

    fn check(_: *Checker, _: run_host.Context) bool {
        return true;
    }
};

test "every bound is a named error" {
    var checker: Checker = .{};
    const t = try Told.init(gpa, try unbounded(), &checker, Checker.impls);
    defer t.deinit();
    const s = &t.session;
    const flow: Session.FlowId = .fromRaw(0);
    try expect.failure(error.TooManyFlows, s.start(.fromRaw(Session.max_flows), t.section("spin")));
    try expect.failure(error.FlowNotStarted, s.next(.fromRaw(3)));
    try s.start(flow, t.section("owing"));
    try expect.failure(error.NoChoicePending, s.choose(flow, 0));
    try s.start(flow, t.section("deeper"));
    try expect.failure(error.CallTooDeep, s.next(flow));
    try s.start(flow, t.section("spin"));
    s.options.max_walk = 1000;
    try expect.failure(error.NoProgress, s.next(flow));
    try s.start(flow, t.section("owing"));
    try expect.failure(error.TooManyOutcomes, s.next(flow));
}

// A conversation in three lines; `before` puts a line ahead of them, `rename` moves the section.
fn conversation(before: bool, name: []const u8) !testing.Built {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const talk = try testing.scene(&b, name);
    const c = try say(&b, "c", "C.", null);
    const bb = try say(&b, "b", "B.", c);
    const a = try say(&b, "a", "A.", bb);
    b.enter(talk, if (before) try say(&b, "z", "Z.", a) else a);
    return testing.finish(&b, gpa);
}

test "where the flows are survives a recompiled story, found by line id" {
    const saved = blk: {
        const t = try Told.plain(gpa, try conversation(false, "talk"));
        defer t.deinit();
        try t.session.start(.fromRaw(0), t.section("talk"));
        try t.expectLine(0, "A.");
        const same = try t.session.saveCursors(gpa);
        defer gpa.free(same);
        try t.session.stop(.fromRaw(0));
        const report = try t.session.restoreCursors(gpa, same);
        try std.testing.expect(report.same_story);
        try expect.equal(@as(u8, 0), report.moved);
        try t.expectLine(0, "B.");
        try t.session.start(.fromRaw(0), t.section("talk"));
        try t.expectLine(0, "A.");
        break :blk try t.session.saveCursors(gpa);
    };
    defer gpa.free(saved);

    const moved = try Told.plain(gpa, try conversation(true, "talk"));
    defer moved.deinit();
    const report = try moved.session.restoreCursors(gpa, saved);
    try std.testing.expect(!report.same_story);
    // where the flow goes on, and the line it holds: each found again by its id
    try expect.equal(@as(u8, 2), report.moved);
    try moved.expectLine(0, "B.");
    try moved.expectLine(0, "C.");

    const gone = try Told.plain(gpa, try conversation(false, "elsewhere"));
    defer gone.deinit();
    try expect.equal(@as(u8, 1), (try gone.session.restoreCursors(gpa, saved)).lost);
    try expect.failure(error.FlowNotStarted, gone.session.next(.fromRaw(0)));
    try expect.failure(error.BadCursors, gone.session.restoreCursors(gpa, saved[0 .. saved.len - 1]));
}

// A line, gold given on its own, a call into `aside`, gold again and a last line; and what a recompile may add to it.
const Paying = struct {
    /// A line ahead of them all, and after it `met` set on its own.
    before: bool = false,
    met: bool = false,
    /// A line between the first line and the gold.
    between: bool = false,
};

fn paying(v: Paying) !testing.Built {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const life = try b.scope("life");
    const gold = try b.fact(.{ .name = "gold", .scope = life, .kind = .int });
    const met = try b.fact(.{ .name = "met", .scope = life, .kind = .boolean });
    const aside = try testing.scene(&b, "aside");
    b.enter(aside, try say(&b, "aside", "Aside.", null));
    const talk = try testing.scene(&b, "talk");
    var given: [2]story.NodeId = undefined;
    const last = try say(&b, "b", "B.", null);
    given[1] = try b.node(.{ .step = .{ .effects = .{ .effects = try b.effectList(&.{.{ .change = .{ .fact = gold, .by = try b.expr(&.{.of(.int, try b.int(5))}) } }}), .next = last } } });
    const call = try b.node(.{ .step = .{ .call = .{ .section = aside, .next = given[1] } } });
    given[0] = try b.node(.{ .step = .{ .effects = .{ .effects = try b.effectList(&.{.{ .change = .{ .fact = gold, .by = try b.expr(&.{.of(.int, try b.int(10))}) } }}), .next = call } } });
    var first = try say(&b, "a", "A.", if (v.between) try say(&b, "x", "X.", given[0]) else given[0]);
    if (v.met) first = try b.node(.{ .step = .{ .effects = .{ .effects = try b.effectList(&.{.{ .set = .{ .fact = met, .value = try b.expr(&.{.of(.true, 0)}) } }}), .next = first } } });
    b.enter(talk, if (v.before) try say(&b, "z", "Z.", first) else first);
    return testing.finish(&b, gpa);
}

test "a step with no line id is found again after the line it comes after" {
    const flow: Session.FlowId = .fromRaw(0);
    var held: []u8 = undefined;
    var called: []u8 = undefined;
    {
        const t = try Told.plain(gpa, try paying(.{}));
        defer t.deinit();
        try t.session.start(flow, t.section("talk"));
        try t.expectLine(0, "A.");
        held = try t.session.saveCursors(gpa);
        errdefer gpa.free(held);
        try expect.equal(@as(i64, 10), (try t.session.next(flow)).effects[0].change.by);
        try t.expectLine(0, "Aside.");
        called = try t.session.saveCursors(gpa);
    }
    defer gpa.free(held);
    defer gpa.free(called);
    // the gold is given once and A. is not said again, whatever stands before them now
    for ([_]Paying{ .{}, .{ .before = true }, .{ .before = true, .met = true } }) |now| {
        const t = try Told.plain(gpa, try paying(now));
        defer t.deinit();
        try expect.equal(@as(u8, 0), (try t.session.restoreCursors(gpa, held)).lost);
        try std.testing.expectEqualStrings("A.", (try t.session.held(flow)).?.text);
        try expect.equal(@as(i64, 10), (try t.session.next(flow)).effects[0].change.by);
        try t.expectLine(0, "Aside.");
        try expect.equal(@as(u8, 0), (try t.session.restoreCursors(gpa, called)).lost);
        try expect.equal(@as(i64, 5), (try t.session.next(flow)).effects[0].change.by);
        try t.expectLine(0, "B.");
        try t.expectEnd(0);
    }
    // where a line now follows the one in hand, the flow goes on to it; where the way to the step it goes back to is
    // another, that step is gone
    const t = try Told.plain(gpa, try paying(.{ .between = true }));
    defer t.deinit();
    try expect.equal(@as(u8, 0), (try t.session.restoreCursors(gpa, held)).lost);
    try t.expectLine(0, "X.");
    try expect.equal(@as(i64, 10), (try t.session.next(flow)).effects[0].change.by);
    try expect.equal(@as(u8, 1), (try t.session.restoreCursors(gpa, called)).lost);
}

// A line and gold given on its own in one section, and in another a line that goes on to that gold.
fn meeting() !testing.Built {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const life = try b.scope("life");
    const gold = try b.fact(.{ .name = "gold", .scope = life, .kind = .int });
    const first = try testing.scene(&b, "first");
    const second = try testing.scene(&b, "second");
    const given = try b.node(.{ .step = .{ .effects = .{ .effects = try b.effectList(&.{.{ .change = .{ .fact = gold, .by = try b.expr(&.{.of(.int, try b.int(10))}) } }}), .next = try say(&b, "b", "B.", null) } } });
    b.enter(first, try say(&b, "a", "A.", given));
    b.enter(second, try say(&b, "c", "C.", given));
    return testing.finish(&b, gpa);
}

test "a flow that holds a line of one section and goes on in another is found again" {
    const flow: Session.FlowId = .fromRaw(0);
    const t = try Told.plain(gpa, try meeting());
    defer t.deinit();
    try t.session.start(flow, t.section("second"));
    try t.expectLine(0, "C.");
    const saved = try t.session.saveCursors(gpa);
    defer gpa.free(saved);
    const report = try t.session.restoreCursors(gpa, saved);
    try expect.equal(@as(u8, 0), report.lost + report.moved + report.released);
    try std.testing.expectEqualStrings("C.", (try t.session.held(flow)).?.text);
    try expect.equal(@as(i64, 10), (try t.session.next(flow)).effects[0].change.by);
    try t.expectLine(0, "B.");
    try t.expectEnd(0);
}

// A count said in a sequence, with the hour and an effect, and what a recompile may change of it.
const Counting = struct {
    /// A line ahead of the count.
    before: bool = false,
    /// The count's line id.
    id: []const u8 = "count",
    /// Whether its words say the hour.
    hour: bool = true,
};

fn counting(v: Counting) !testing.Built {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const life = try b.scope("life");
    const hour = try b.fact(.{ .name = "hour", .scope = life, .kind = .int });
    const hide = try testing.scene(&b, "hide");
    const sequence: story.Slot = .{ .kind = .sequence, .arity = 3, .state = try b.state("count") };
    const words = if (v.hour) try b.text(try b.line(v.id, "{0:One|Two|Three}, at {1}."), &.{
        sequence,
        .{ .kind = .value, .expr = try b.expr(&.{.of(.fact, hour.raw())}) },
    }) else try b.text(try b.line(v.id, "{0:One|Two|Three}."), &.{sequence});
    const later = try b.effectList(&.{.{ .change = .{ .fact = hour, .by = try b.expr(&.{.of(.int, try b.int(1))}) } }});
    const count = try b.node(.{ .step = .{ .line = .{ .text = words, .effects = later, .next = try say(&b, "found", "Found.", null) } } });
    b.enter(hide, if (v.before) try say(&b, "z", "Z.", count) else count);
    return testing.finish(&b, gpa);
}

test "a line held when the flows are saved is held again once restored, worded as it was" {
    const flow: Session.FlowId = .fromRaw(0);
    const saved = blk: {
        const t = try Told.plain(gpa, try counting(.{}));
        defer t.deinit();
        const s = &t.session;
        try s.start(flow, t.section("hide"));
        try std.testing.expect(try s.held(flow) == null);
        const said = (try s.next(flow)).line;
        try std.testing.expectEqualStrings("One, at 0.", said.text);
        // the host delivers it, and it is held still: worded as it was handed over, its sequence not moved again
        for (said.effects) |e| _ = try facts.apply(t.memory.store(), e);
        const again = (try s.held(flow)).?;
        try std.testing.expectEqualStrings("One, at 0.", again.text);
        try std.testing.expect(again.id.eql(said.id) and again.section.eql(t.section("hide")));
        try expect.equal(@as(i64, 1), again.effects[0].change.by);
        const bytes = try s.saveCursors(gpa);
        errdefer gpa.free(bytes);
        try t.expectLine(0, "Found.");
        try t.expectEnd(0);
        try std.testing.expect(try s.held(flow) == null);
        // restored: the line in hand again, and the flow going on after it as it did
        const report = try s.restoreCursors(gpa, bytes);
        try expect.equal(@as(u8, 0), report.moved + report.released);
        try std.testing.expectEqualStrings("One, at 0.", (try s.held(flow)).?.text);
        try t.expectLine(0, "Found.");
        try std.testing.expectEqualStrings("Found.", (try s.held(flow)).?.text);
        try s.interrupt(flow, t.section("hide"));
        try std.testing.expect(try s.held(flow) == null);
        break :blk bytes;
    };
    defer gpa.free(saved);

    // under a story recompiled with a line before it, the line is found by its id and worded as it was
    const moved = try Told.plain(gpa, try counting(.{ .before = true }));
    defer moved.deinit();
    try expect.equal(@as(u8, 2), (try moved.session.restoreCursors(gpa, saved)).moved);
    try std.testing.expectEqualStrings("One, at 0.", (try moved.session.held(flow)).?.text);
    try moved.expectLine(0, "Found.");

    // under one where the line is gone, the flow goes on from where it was, holding nothing
    const gone = try Told.plain(gpa, try counting(.{ .id = "counted" }));
    defer gone.deinit();
    try expect.equal(@as(u8, 1), (try gone.session.restoreCursors(gpa, saved)).released);
    try std.testing.expect(try gone.session.held(flow) == null);
    try gone.expectLine(0, "Found.");

    // under one where the line's slots changed, it is worded afresh: its sequence where it is, once moved
    const reworded = try Told.plain(gpa, try counting(.{ .hour = false }));
    defer reworded.deinit();
    try reworded.memory.set(reworded.story.factNamed("state:count").?, .{ .int = 1 });
    _ = try reworded.session.restoreCursors(gpa, saved);
    try std.testing.expectEqualStrings("Two.", (try reworded.session.held(flow)).?.text);
    try std.testing.expectEqualStrings("Two.", (try reworded.session.held(flow)).?.text);
}

test "any bytes restore as flows or are refused, never crash" {
    const shakedown = @import("shakedown");
    try shakedown.check(std.testing.allocator, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            var input: [512]u8 = undefined;
            const bytes = shakedown.gen.bytesInto(case.source, &input);
            var lives: testing.Lives = .{};
            const t = try Told.init(gpa, try kitchen(), &lives, testing.Lives.impls);
            defer t.deinit();
            _ = t.session.restoreCursors(gpa, bytes) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => return,
            };
            for (0..8) |_| {
                _ = t.session.held(.fromRaw(0)) catch break;
                _ = t.session.next(.fromRaw(0)) catch break;
            }
        }
    }.one, .{});
}

test "any choices, interruptions and outcomes over a valid story are told or refused, never crash" {
    const shakedown = @import("shakedown");
    try shakedown.check(std.testing.allocator, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            var input: [256]u8 = undefined;
            const ops = shakedown.gen.bytesInto(case.source, &input);
            var lives: testing.Lives = .{};
            var persuader: Persuader = .{};
            const told = [_]*Told{ try Told.init(gpa, try kitchen(), &lives, testing.Lives.impls), try Told.init(gpa, try persuasion(), &persuader, Persuader.impls), try Told.plain(gpa, try night()) };
            defer for (told) |t| t.deinit();
            for (ops, 0..) |op, i| {
                const t = told[i % told.len];
                try drive(t, op);
            }
        }
    }.one, .{});
}

fn drive(t: *Told, op: u8) !void {
    const s = &t.session;
    const flow: Session.FlowId = .fromRaw(op >> 6);
    const section: story.SectionId = .fromRaw(op % t.story.len(.sections));
    const result = switch (op % 5) {
        0 => s.start(flow, section),
        1, 2 => if (s.next(flow)) |_| {} else |err| err,
        3 => s.choose(flow, op % 4),
        else => if (op % 2 == 0) s.interrupt(flow, section) else s.outcome(flow, .{ .one_of = op % 3 }),
    };
    result catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {},
    };
}

test "a host binds every extern by name and signature, or says what it lacks" {
    var built = try kitchen();
    defer built.deinit(gpa);
    const s: story.Story = try .init(built.graph, .{});
    var problems: std.ArrayList(run_host.Problem) = .empty;
    defer problems.deinit(gpa);
    var lives: testing.Lives = .{};
    try expect.failure(error.UnboundExtern, run_host.Host.bind(gpa, &s, &lives, .{}, &problems));
    try std.testing.expectEqualStrings("lived", problems.items[0].name);
    problems.clearRetainingCapacity();
    const Wrong = struct {
        fn lived(_: *testing.Lives, _: run_host.Context, _: i64) bool {
            return false;
        }
    };
    try expect.failure(error.MismatchedExtern, run_host.Host.bind(gpa, &s, &lives, .{ .lived = Wrong.lived }, &problems));
    try expect.equal(@as(@TypeOf(problems.items[0].why), .mismatched), problems.items[0].why);
    var host = try run_host.Host.bind(gpa, &s, &lives, testing.Lives.impls, null);
    defer host.deinit();
    try std.testing.expect(host.serves(&s));

    const words: story.Strings = try .init(built.words, .{});
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var memory: facts.Memory = try .init(gpa, try s.schema(arena.allocator()));
    defer memory.deinit();
    try expect.failure(error.HostNotBound, Session.init(gpa, &s, &words, memory.store(), &run_host.Host.none, .{}));
}

test "a query is told which flow asked and whose facts it is about" {
    var lives: testing.Lives = .{};
    const t = try Told.init(gpa, try kitchen(), &lives, testing.Lives.impls);
    defer t.deinit();
    const s = &t.session;
    const flow: Session.FlowId = .fromRaw(5);
    s.setOwner(t.story.fact(t.fact("carried")).scope, 77);
    var carried: facts.Set = .empty;
    carried.set(0);
    try t.memory.set(t.fact("carried"), .{ .set_of = carried });
    try s.start(flow, t.section("fork_1985"));
    _ = (try s.next(flow)).choices;
    try expect.equal(@as(u8, 5), lives.flow);
    try expect.equal(@as(u64, 77), lives.owner);
}

/// Answers `name` with what it holds.
const Named = struct {
    name: []const u8,

    const impls = .{ .name = answer };

    fn answer(n: *Named, _: run_host.Context) []const u8 {
        return n.name;
    }
};

test "a query's text is UTF-8, as every text a story keeps or says is" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const name = try b.externFn("name", &.{}, .{ .kind = .text }, false);
    const hall = try testing.scene(&b, "hall");
    const text = try b.text(try b.line("hall.who", "It is {0}."), &.{.{ .kind = .value, .expr = try b.expr(&.{.of(.query, name.raw())}) }});
    b.enter(hall, try b.node(.{ .step = .{ .line = .{ .text = text } } }));
    var named: Named = .{ .name = "Zoë" };
    const t = try Told.init(gpa, try testing.finish(&b, gpa), &named, Named.impls);
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("hall"));
    try t.expectLine(0, "It is Zoë.");
    named.name = "Zo\xeb";
    try t.session.start(.fromRaw(0), t.section("hall"));
    try expect.failure(error.QueryWrongKind, t.session.next(.fromRaw(0)));
}

test "the things a story names are resolved to the host's handles once, at load" {
    var host: run_host.Host = .none;
    defer host.deinit();
    const Items = struct {
        fn resolve(_: ?*anyopaque, kind: []const u8, id: []const u8) ?u64 {
            if (!std.mem.eql(u8, kind, "item_kind")) return null;
            if (std.mem.eql(u8, id, "wolf_pelt")) return 0xBEEF;
            return null;
        }
    };
    const resolver: run_host.Resolver = .{ .user = null, .resolve = Items.resolve };
    var problems: std.ArrayList(run_host.Problem) = .empty;
    defer problems.deinit(gpa);
    try expect.failure(error.UnknownRef, host.resolve(gpa, &.{ .{ .kind = "item_kind", .id = "wolf_pelt" }, .{ .kind = "item_kind", .id = "bear_pelt" } }, resolver, &problems));
    try std.testing.expectEqualStrings("bear_pelt", problems.items[0].name);
    try host.resolve(gpa, &.{.{ .kind = "item_kind", .id = "wolf_pelt" }}, resolver, null);
    try expect.equal(@as(u64, 0xBEEF), host.refs[0]);
}

test "a handle of 0 is no thing, so a host that answers with it knows none by that id" {
    var host: run_host.Host = .none;
    defer host.deinit();
    const Places = struct {
        fn resolve(_: ?*anyopaque, _: []const u8, id: []const u8) ?u64 {
            return for ([_][]const u8{ "wolf", "bear" }, 0..) |name, i| {
                if (std.mem.eql(u8, name, id)) break i;
            } else null;
        }
    };
    var problems: std.ArrayList(run_host.Problem) = .empty;
    defer problems.deinit(gpa);
    const resolver: run_host.Resolver = .{ .user = null, .resolve = Places.resolve };
    try expect.failure(error.UnknownRef, host.resolve(gpa, &.{ .{ .kind = "beast", .id = "bear" }, .{ .kind = "beast", .id = "wolf" } }, resolver, &problems));
    try expect.equal(@as(usize, 1), problems.items.len);
    try std.testing.expectEqualStrings("wolf", problems.items[0].name);
}

test "a bound host holds its things' handles by the allocator it was bound with" {
    var lives: testing.Lives = .{};
    const t = try Told.init(gpa, try kitchen(), &lives, testing.Lives.impls);
    defer t.deinit();
    const Any = struct {
        fn resolve(_: ?*anyopaque, _: []const u8, id: []const u8) ?u64 {
            return id.len;
        }
    };
    const resolver: run_host.Resolver = .{ .user = null, .resolve = Any.resolve };
    // each allocator keeps to its own, so a handle freed by the other is found
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    try t.host.resolve(scratch.allocator(), &.{.{ .kind = "person", .id = "ada" }}, resolver, null);
    scratch.deinit();
    try expect.equal(@as(u64, 3), t.host.refs[0]);
    try t.host.resolve(gpa, &.{.{ .kind = "person", .id = "otto" }}, resolver, null);
    try expect.equal(@as(u64, 4), t.host.refs[0]);
}

test "a story's things are resolved once, compared as handles, and saved by their ids" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const life = try b.scope("life");
    const person = try b.refKind("person");
    const target = try b.fact(.{ .name = "target", .scope = life, .kind = .ref, .ref_kind = person, .role = .game });
    const hunt = try testing.scene(&b, "hunt");
    const found = try testing.say(&b, "found", "It is Margaret.", null);
    const nobody = try testing.say(&b, "nobody", "Nobody.", null);
    const is_margaret = try b.expr(&.{ .of(.fact, target.raw()), .of(.thing, try b.thing(person, "margaret")), .of(.eq, 0) });
    b.enter(hunt, try b.node(.{ .step = .{ .branch = .{ .cond = is_margaret, .then = found, .otherwise = nobody } } }));
    var built = try testing.finish(&b, gpa);
    defer built.deinit(gpa);
    const s: story.Story = try .init(built.graph, .{});
    const words: story.Strings = try .init(built.words, .{});
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var memory: facts.Memory = try .init(gpa, try s.schema(arena.allocator()));
    defer memory.deinit();

    var host: run_host.Host = .none;
    defer host.deinit();
    try std.testing.expect(!host.serves(&s));
    const People = struct {
        fn resolve(_: ?*anyopaque, kind: []const u8, id: []const u8) ?u64 {
            return if (std.mem.eql(u8, kind, "person") and std.mem.eql(u8, id, "margaret")) 41 else null;
        }
    };
    try host.resolveStory(gpa, &s, .{ .user = null, .resolve = People.resolve }, null);
    try std.testing.expect(host.serves(&s));
    var session: Session = try .init(gpa, &s, &words, memory.store(), &host, .{});
    defer session.deinit();

    try session.start(.fromRaw(0), s.sectionNamed("hunt").?);
    try std.testing.expectEqualStrings("Nobody.", (try session.next(.fromRaw(0))).line.text);
    try memory.set(target, .{ .ref = 41 });
    try session.start(.fromRaw(0), s.sectionNamed("hunt").?);
    try std.testing.expectEqualStrings("It is Margaret.", (try session.next(.fromRaw(0))).line.text);

    var lookup: run_host.RefLookup = try .init(gpa, &s, &host);
    defer lookup.deinit(gpa);
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try facts.snapshot.writeNamed(&memory, &out.writer, life, s.hash(), lookup.names());
    try std.testing.expect(std.mem.find(u8, out.written(), "margaret") != null);
    const names = lookup.names();
    try expect.equal(@as(?u64, 41), names.handleOf(names.user, "person", "margaret"));
    try std.testing.expectEqualStrings("margaret", names.idOf(names.user, "person", 41).?);
    // a kind is part of a thing's name, and what the story does not name is neither
    try expect.equal(@as(?u64, null), names.handleOf(names.user, "beast", "margaret"));
    try expect.equal(@as(?u64, null), names.handleOf(names.user, "person", "tom"));
    try std.testing.expect(names.idOf(names.user, "beast", 41) == null and names.idOf(names.user, "person", 7) == null);
}

test "a builtin is answered by the package that owns it, and nothing else" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const life = try b.scope("life");
    const day = try b.fact(.{ .name = "day", .scope = life, .kind = .int, .role = .clock });
    const since = try b.builtinCall("quest", "since", &.{ 0, day.raw() }, .int, day);
    const journal = try b.section(.{ .name = "journal", .kind = .other, .kind_name = "quest", .visits = try b.visits("journal") });
    const late = try testing.say(&b, "late", "Too late.", null);
    const soon = try testing.say(&b, "soon", "There is time.", null);
    const when = try b.expr(&.{ .of(.builtin, since), .of(.int, try b.int(3)), .of(.gt, 0) });
    b.enter(journal, try b.node(.{ .step = .{ .branch = .{ .cond = when, .then = late, .otherwise = soon } } }));
    const Cairn = struct {
        days: i64 = 5,
        fn call(user: ?*anyopaque, s: *const story.Story, index: u32, _: run_host.Context) error{BuiltinFailed}!facts.Value {
            const self: *@This() = @ptrCast(@alignCast(user)); // safe: the test's own pointer
            if (!std.mem.eql(u8, s.builtin(index).name, "since")) return error.BuiltinFailed;
            return .{ .int = self.days };
        }
    };
    var cairn: Cairn = .{};
    const t = try Told.plain(gpa, try testing.finish(&b, gpa));
    defer t.deinit();
    try t.session.start(.fromRaw(0), t.section("journal"));
    try expect.failure(error.NoBuiltins, t.session.next(.fromRaw(0)));
    t.session.options.builtins = .{ .user = &cairn, .call = Cairn.call };
    try t.session.start(.fromRaw(0), t.section("journal"));
    try t.expectLine(0, "Too late.");
}

// A scene, or a pool, for each way a flow is saved: a line in hand with its slots, choices on offer, effects reached
// from a choice, a line, other effects and a section's or a candidate's start, effects half handed over, and a call.
fn everyPlace() !testing.Built {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const life = try b.scope("life");
    const gold = try b.fact(.{ .name = "gold", .scope = life, .kind = .int });
    const answers = try b.enumeration(&.{ "yes", "no" });
    const persuaded = try b.fact(.{ .name = "persuaded", .scope = life, .kind = .one_of, .enumeration = answers });
    const persuade = try b.externFn("persuade", &.{.{ .kind = .int }}, .{ .kind = .one_of, .enumeration = answers }, true);
    const more = struct {
        fn more(to: *Builder, fact: facts.FactId, by: i64, next: ?story.NodeId) !story.NodeId {
            return to.node(.{ .step = .{ .effects = .{ .effects = try to.effectList(&.{.{ .change = .{ .fact = fact, .by = try to.expr(&.{.of(.int, try to.int(by))}) } }}), .next = next } } });
        }
    }.more;

    b.enter(try testing.scene(&b, "short"), try say(&b, "short", "Short.", null));
    const count = try b.text(try b.line("count", "{0:One|Two|Three}, with {1}."), &.{
        .{ .kind = .sequence, .arity = 3, .state = try b.state("count") },
        .{ .kind = .value, .expr = try b.expr(&.{.of(.fact, gold.raw())}) },
    });
    b.enter(try testing.scene(&b, "count"), try b.node(.{ .step = .{ .line = .{ .text = count, .next = try say(&b, "found", "Found.", null) } } }));
    b.enter(try testing.scene(&b, "ask"), try say(&b, "well", "Well?", try b.node(.{ .step = .{ .choices = .{ .choices = try b.choiceList(&.{
        .{ .text = try testing.words(&b, "yes", "Yes"), .visits = try b.visits("yes"), .target = try say(&b, "good", "Good.", null) },
        .{ .text = try testing.words(&b, "no", "No"), .visits = try b.visits("no"), .target = try more(&b, gold, 2, null) },
    }) } } })));
    b.enter(try testing.scene(&b, "talk"), try say(&b, "asked", "Asked.", try b.node(.{ .step = .{ .effects = .{ .effects = try b.effectList(&.{
        .{ .change = .{ .fact = gold, .by = try b.expr(&.{.of(.int, try b.int(3))}) } },
        .{ .call = .{ .action = persuade, .args = try b.expr(&.{.of(.int, try b.int(12))}), .result = persuaded } },
    }) } } })));
    b.enter(try testing.scene(&b, "pay"), try say(&b, "paid", "Paid.", try more(&b, gold, 4, try more(&b, gold, 5, null))));
    b.enter(try testing.scene(&b, "give"), try more(&b, gold, 6, null));
    const bark = try b.section(.{ .name = "bark", .kind = .pool, .visits = try b.visits("bark") });
    try b.candidate(bark, .{ .name = "only", .entry = try more(&b, gold, 7, null), .visits = try b.visits("bark.only"), .seen = try b.state("bark.only") });
    const wake = try b.section(.{ .name = "wake", .kind = .pool, .pick = 2, .visits = try b.visits("wake") });
    try b.candidate(wake, .{ .name = "one", .entry = try say(&b, "one", "One.", null), .visits = try b.visits("wake.one"), .seen = try b.state("wake.one") });
    try b.candidate(wake, .{ .name = "two", .when = try b.expr(&.{.of(.true, 0)}), .entry = try say(&b, "two", "Two.", null), .visits = try b.visits("wake.two"), .seen = try b.state("wake.two") });
    b.enter(try testing.scene(&b, "evening"), try say(&b, "come", "They come.", try b.node(.{ .step = .{ .call = .{ .section = wake, .next = try say(&b, "gone", "They go.", null) } } })));
    return testing.finish(&b, gpa);
}

test "flows are saved as 0.3.0 saved them, and what 0.3.0 saved is restored" {
    const released = @embedFile("testdata/flows-0.3.0.bin");
    var persuader: Persuader = .{};
    const t = try Told.init(gpa, try everyPlace(), &persuader, Persuader.impls);
    defer t.deinit();
    const s = &t.session;
    // flow 0 is never started; each other is left after as many steps as it says
    for ([_]struct { []const u8, usize }{ .{ "short", 2 }, .{ "count", 1 }, .{ "ask", 2 }, .{ "ask", 2 }, .{ "talk", 1 }, .{ "talk", 2 }, .{ "pay", 2 }, .{ "give", 0 }, .{ "bark", 0 }, .{ "evening", 2 } }, 1..) |told, flow| {
        try s.start(.fromRaw(@intCast(flow)), t.section(told[0])); // safe: below max_flows
        for (0..told[1]) |_| _ = try s.next(.fromRaw(@intCast(flow))); // safe: as above
    }
    try s.choose(.fromRaw(4), 1);
    const saved = try s.saveCursors(gpa);
    defer gpa.free(saved);
    // but for the story's hash, which is of the story's own format
    const hash = "RRFLOWS\x00".len + @sizeOf(u16);
    const rest = hash + @sizeOf(u64);
    try std.testing.expectEqualSlices(u8, released[0..hash], saved[0..hash]);
    try std.testing.expectEqualSlices(u8, released[rest..], saved[rest..]);

    const again = try Told.init(gpa, try everyPlace(), &persuader, Persuader.impls);
    defer again.deinit();
    const report = try again.session.restoreCursors(gpa, released);
    try expect.equal(@as(u8, 0), report.moved + report.lost + report.dropped + report.released);
    const resaved = try again.session.saveCursors(gpa);
    defer gpa.free(resaved);
    try std.testing.expectEqualSlices(u8, released[rest..], resaved[rest..]);
    try expect.failure(error.FlowNotStarted, again.session.next(.fromRaw(0)));
    try again.expectEnd(1);
    try std.testing.expectEqualStrings("One, with 0.", (try again.session.held(.fromRaw(2))).?.text);
    try again.expectLine(2, "Found.");
    try expect.equal(@as(usize, 2), (try again.session.next(.fromRaw(3))).choices.len);
    for ([_]struct { u8, i64 }{ .{ 4, 2 }, .{ 5, 3 }, .{ 7, 5 }, .{ 8, 6 }, .{ 9, 7 } }) |given| {
        try expect.equal(given[1], (try again.session.next(.fromRaw(given[0]))).effects[0].change.by);
    }
    try expect.equal(@as(i64, 12), (try again.session.next(.fromRaw(6))).action.call.args[0].int);
    try again.expectLine(10, "Two."); // "One." is the line it held
    try again.expectLine(10, "They go.");
}
