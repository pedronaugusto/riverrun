//! A story played as `riverrun play` plays it, written down: what the
//! game is given, in order, and what it gives back, pinned.

const std = @import("std");
const expect = @import("shakedown").expect;
const river = @import("riverrun-compiler");
const Manuscript = @import("Manuscript.zig");
const walk = @import("walk.zig");
const Play = @import("Play.zig");
const transcript = @import("transcript.zig");
const script = @import("script.zig");
const whole = @import("whole_test.zig");

const gpa = std.testing.allocator;
const check = river.check;

/// A story, compiled with `with` and played from its entry (or `from`) by `rows`: its transcript and how it ended.
pub const Played = struct {
    text: []u8,
    ending: script.Ending,

    pub fn deinit(p: *Played) void {
        gpa.free(p.text);
    }
};

pub const How = struct {
    /// Where to start, by name: the entry where null.
    from: ?[]const u8 = null,
    /// What the game has set at the start, as `:set` and `:wait` take it (`:set spot = door`).
    given: []const []const u8 = &.{},
    /// The game's things as the vocabulary lists them, which a play holds a thing named to (`Play.Options.things`).
    things: bool = false,
};

pub fn played(with: river.Joined, pages: []const Manuscript.Page, how: How, rows: []const []const u8) !Played {
    var m, var out = try Manuscript.build(gpa, pages, with, .development);
    defer m.deinit();
    defer if (out) |*o| o.deinit(gpa);
    if (out == null) {
        for (m.diags.list.items) |d| std.debug.print("{s}\n", .{d.message});
        return error.TestStoryRefused;
    }
    const compiled = &out.?;
    var loaded: walk.Loaded = undefined;
    try loaded.init(gpa, compiled.graph, compiled.words);
    defer loaded.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const start = if (how.from) |name| loaded.story.sectionNamed(name).? else Play.entry(&m.checked.?, &loaded.story).?;
    var p: Play = undefined;
    try p.init(gpa, &loaded, .{ .start = start, .leads = try Play.leadsOf(a, with.options), .delivery = with.options.delivery, .running = with.running, .things = if (how.things) with.options.things else &.{} });
    defer p.deinit();
    const t: transcript.Transcript = .{ .play = &p, .files = m.files, .where = &compiled.where };
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    var given: std.ArrayList(Play.Input) = .empty;
    for (how.given) |row| {
        var why: []const u8 = "";
        try given.append(a, (try script.read(a, &p, row, &why)).?.input);
        try t.echo(&text.writer, row);
    }
    if (given.items.len > 0) try p.startWith(given.items);
    const list = try a.alloc(script.Row, rows.len);
    for (list, rows, 1..) |*r, row, n| r.* = .{ .text = row, .path = "script", .line = @intCast(n) };
    const ending = try script.run(gpa, &text.writer, &t, &p, list);
    return .{ .text = try text.toOwnedSlice(), .ending = ending };
}

fn expectPlayed(with: river.Joined, story: []const u8, rows: []const []const u8, ending: script.Ending, want: []const u8) !void {
    var p = try played(with, &.{.{ .path = "story.river", .text = story }}, .{}, rows);
    defer p.deinit();
    std.testing.expectEqualStrings(want, p.text) catch |e| {
        std.debug.print("--- got\n{s}", .{p.text});
        return e;
    };
    try expect.equal(ending, p.ending);
}

const Plain = struct {
    const schema: check.Schema = .{ .keys = &.{
        .{ .name = "at", .on = .{ .line = true }, .value = .number },
        .{ .name = "how", .on = .{ .line = true }, .value = .text },
        .{ .name = "side", .on = .{ .choice = true }, .value = .word },
        .{ .name = "then", .on = .{ .section = true }, .value = .section, .leads = true },
        .{ .name = "music", .on = .{ .section = true, .part = true }, .value = .word },
    } };
    pub const options: check.Options = .{ .schema = &schema, .delivery = "how", .things = &.{.{ .kind = "item", .ids = &.{ "pelt", "letter" } }} };
};
const plain = river.join(Plain);

test "a story is played as a game plays it: lines, choices, effects when a line is delivered, rules after them, the end" {
    try expectPlayed(plain,
        \\cast:
        \\  mum  "Mum"
        \\  dad  "Dad"
        \\facts:
        \\  met: bool
        \\  carried: set of play, gave
        \\  told: int
        \\== kitchen
        \\MUM: You could still play, Frank.
        \\  [at 9.5]
        \\  [carried += play]
        \\DAD (quietly): Who'd listen?
        \\* Who'll run the shop?
        \\  [side shop]
        \\  DAD: I will.
        \\  -> end
        \\* { carried has gave } You gave yours up.
        \\  -> end
        \\* { carried has play } You could still play.
        \\  [met = true]
        \\  -> end
        \\== watch (rules)
        \\= heard   when { carried has play }
        \\  [told += 1]
    , &.{ "3", ":facts" }, .ended,
        \\== kitchen
        \\MUM: You could still play, Frank.
        \\  [at 9.5]
        \\  [carried += play]
        \\! rule watch.heard
        \\  [told += 1]
        \\DAD (quietly): Who'd listen?
        \\* 1 Who'll run the shop?
        \\  [side shop]
        \\* 2 (closed) You gave yours up.
        \\* 3 You could still play.
        \\> 3
        \\[met = true]
        \\-> end
        \\> :facts
        \\  met = true
        \\  carried = play
        \\  told = 1
        \\
    );
}

// A crossing in two parts with a section's tags, a call out to another section and back, for where headings are told.
const crossing =
    \\== landing
    \\Ada unties the boat.
    \\-> crossing
    \\== crossing
    \\  [music oars]
    \\The oars go in.
    \\-> midstream
    \\= midstream
    \\  [music river]
    \\  The current takes the bow.
    \\  -> lamp ->
    \\  The bank comes up.
    \\  -> fog
    \\= fog
    \\  Nothing can be seen.
    \\  -> end
    \\
    \\== lamp
    \\The lamp is lit.
    \\<-
;

test "a heading is told where the place changes, once: a part of the section the flow is in tells the part alone" {
    try expectPlayed(plain, crossing, &.{}, .ended,
        \\== landing
        \\Ada unties the boat.
        \\== crossing
        \\  [music oars]
        \\The oars go in.
        \\= midstream
        \\  [music river]
        \\The current takes the bow.
        \\== lamp
        \\The lamp is lit.
        \\== crossing
        \\  [music oars]
        \\= midstream
        \\  [music river]
        \\The bank comes up.
        \\= fog
        \\Nothing can be seen.
        \\-> end
        \\
    );
    // started at a part: its section's heading, then the part's, each once
    var p = try played(plain, &.{.{ .path = "story.river", .text = crossing }}, .{ .from = "crossing.fog" }, &.{});
    defer p.deinit();
    try std.testing.expectEqualStrings(
        \\== crossing
        \\  [music oars]
        \\= fog
        \\Nothing can be seen.
        \\-> end
        \\
    , p.text);
}

test "a section with a tag that leads on goes on there however it ends: in effects, or in a call, each told where it is" {
    try expectPlayed(plain,
        \\facts:
        \\  day: int
        \\== a
        \\Go.
        \\-> night
        \\== night
        \\  [then morning]
        \\[day += 1]
        \\== morning
        \\  [then last]
        \\Light.
        \\-> barks ->
        \\== barks (pool)
        \\= dog
        \\  Woof.
        \\== last
        \\Done.
        \\-> end
    , &.{}, .ended,
        \\== a
        \\Go.
        \\== night
        \\  [then morning]
        \\[day += 1]
        \\== morning
        \\  [then last]
        \\Light.
        \\== barks
        \\Woof.
        \\== last
        \\Done.
        \\-> end
        \\
    );
    try expectPlayed(plain,
        \\facts:
        \\  rowed: bool
        \\extern:
        \\  row() -> bool (action)
        \\== a
        \\Go.
        \\-> quay
        \\== quay
        \\[rowed = row()]
        \\-> end
    , &.{"true"}, .ended,
        \\== a
        \\Go.
        \\== quay
        \\? row() -> true or false
        \\> true
        \\[rowed = true]
        \\-> end
        \\
    );
}

test "a query the flow asks is told under the heading of where it was asked, though nothing is said there" {
    try expectPlayed(plain,
        \\extern:
        \\  left() -> int
        \\== a
        \\-> lamp ->
        \\-> gate
        \\== lamp
        \\{ left() > 0 } The lamp is lit.
        \\<-
        \\== gate
        \\The gate is shut.
        \\-> end
    , &.{}, .ended,
        \\== a
        \\== lamp
        \\? left() = 0 (not set)
        \\== gate
        \\The gate is shut.
        \\-> end
        \\
    );
}

test "a thing the game names that the story does not is the game's, stood in for, in a fact set and a query's answer alike" {
    var p = try played(plain, &.{.{ .path = "story.river", .text =
        \\facts:
        \\  given: ref of item   (game)
        \\extern:
        \\  label(ref of item) -> text
        \\== a
        \\Here is {label(given)}.
        \\-> end
    }}, .{ .given = &.{ ":set given = ring", ":set label(ring) = \"a ring\"" } }, &.{":facts given"});
    defer p.deinit();
    try std.testing.expectEqualStrings(
        \\> :set given = ring
        \\> :set label(ring) = "a ring"
        \\== a
        \\? label(ring) = "a ring"
        \\Here is a ring.
        \\-> end
        \\> :facts given
        \\  given = ring
        \\
    , p.text);
}

test "a `one of` fact holds its first value until something sets it, and a query's answer the game has not given is its type's first value" {
    try expectPlayed(plain,
        \\facts:
        \\  rain: one of pouring, easing   (game)
        \\extern:
        \\  weather() -> one of fair, foul
        \\== a
        \\{ rain = pouring } It pours.
        \\{ weather() = fair } Fair, they say.
        \\The {rain} goes on.
        \\-> end
    , &.{":facts rain"}, .ended,
        \\== a
        \\It pours.
        \\? weather() = fair (not set)
        \\Fair, they say.
        \\The pouring goes on.
        \\-> end
        \\> :facts rain
        \\  rain = pouring
        \\
    );
}

test "a clock only moves on: setting one is refused, naming how it is moved in a play and before one" {
    var p = try played(plain, &.{.{ .path = "story.river", .text =
        \\facts:
        \\  hour: int   (clock)
        \\== a
        \\{ hour > 2 } Late.
        \\* Wait.
        \\  -> end
    }}, .{}, &.{":set hour = 3"});
    defer p.deinit();
    try expect.equal(script.Ending.refused, p.ending);
    try std.testing.expect(std.mem.endsWith(u8, p.text, "error: `hour` is a clock, which only moves on: wait (`:wait N` in a play, `--wait N` before it starts)\n"));
}

test "a thing of a kind the vocabulary lists is one of those it lists: a name it does not hold is refused, not stood in for" {
    const story =
        \\facts:
        \\  given: ref of item   (game)
        \\== a
        \\* Look.
        \\  -> end
    ;
    var held = try played(plain, &.{.{ .path = "story.river", .text = story }}, .{ .things = true }, &.{":set given = letter"});
    defer held.deinit();
    try expect.equal(script.Ending.waiting, held.ending);
    var refused = try played(plain, &.{.{ .path = "story.river", .text = story }}, .{ .things = true }, &.{":set given = ring"});
    defer refused.deinit();
    try expect.equal(script.Ending.refused, refused.ending);
    try std.testing.expect(std.mem.endsWith(u8, refused.text, "error: the game has no item called `ring`\n"));
}

test ":facts lists a fact kept per thing for every key it holds, a stand-in's by the name it was given" {
    try expectPlayed(plain,
        \\facts:
        \\  caught(item): bool   (game)
        \\== a
        \\* Look.
        \\  -> end
    , &.{ ":set caught(ring) = true", ":set caught(pelt) = true", ":facts", ":facts caught" }, .waiting,
        \\== a
        \\* 1 Look.
        \\> :set caught(ring) = true
        \\* 1 Look.
        \\> :set caught(pelt) = true
        \\* 1 Look.
        \\> :facts
        \\  caught(ring) = true
        \\  caught(pelt) = true
        \\> :facts caught
        \\  caught(ring) = true
        \\  caught(pelt) = true
        \\
    );
}

test "choices written together at one depth are one point, the first on a gather's row: the gather says where the flow rejoins" {
    try expectPlayed(plain,
        \\== a
        \\- (ask) * Run.
        \\  -> ask
        \\* Hide.
        \\  -> end
    , &.{ "1", "1" }, .ended,
        \\== a
        \\* 1 Run.
        \\* 2 Hide.
        \\> 1
        \\* 1 Hide.
        \\> 1
        \\-> end
        \\
    );
}

test "a line may begin with a value: `{coins} coins` says the value, then the words" {
    try expectPlayed(plain,
        \\facts:
        \\  coins: int   (game)
        \\== a
        \\{coins} coins, and no more.
        \\-> end
    , &.{}, .ended,
        \\== a
        \\0 coins, and no more.
        \\-> end
        \\
    );
}

test "a line whose words come out empty is not delivered, and none of its effects is applied" {
    try expectPlayed(plain,
        \\facts:
        \\  waved: int
        \\== a
        \\- (top)
        \\{once: The boy waves.}
        \\  [waved += 1]
        \\+ Again.
        \\  -> top
        \\+ Stop.
        \\  -> end
    , &.{ "1", "2", ":facts" }, .ended,
        \\== a
        \\The boy waves.
        \\  [waved += 1]
        \\* 1 Again.
        \\* 2 Stop.
        \\> 1
        \\* 1 Again.
        \\* 2 Stop.
        \\> 2
        \\-> end
        \\> :facts
        \\  waved = 1
        \\
    );
}

test "the proof, played by a fixed script with a fact the game set at the start, reads as its pinned transcript" {
    var rows: std.ArrayList([]const u8) = .empty;
    defer rows.deinit(gpa);
    var it = std.mem.splitScalar(u8, @embedFile("testdata/proof.play"), '\n');
    while (it.next()) |row| if (row.len > 0) try rows.append(gpa, row);
    var p = try played(whole.wake, &whole.proof, .{ .given = &.{":set spot = door"} }, rows.items);
    defer p.deinit();
    std.testing.expectEqualStrings(@embedFile("testdata/proof.transcript"), p.text) catch |e| {
        std.debug.print("--- got\n{s}", .{p.text});
        return e;
    };
    try expect.equal(script.Ending.ended, p.ending);
}

/// A story loaded and played through the session's own calls, for what a transcript cannot show.
const Loose = struct {
    m: Manuscript,
    out: river.compile.Compiled,
    loaded: walk.Loaded,
    play: Play,

    fn init(l: *Loose, with: river.Joined, text: []const u8) !void {
        l.m, const out = try Manuscript.build(gpa, &.{.{ .path = "story.river", .text = text }}, with, .development);
        l.out = out orelse return error.TestStoryRefused;
        try l.loaded.init(gpa, l.out.graph, l.out.words);
        try l.play.init(gpa, &l.loaded, .{ .start = Play.entry(&l.m.checked.?, &l.loaded.story).?, .running = with.running, .delivery = with.options.delivery });
    }

    fn deinit(l: *Loose) void {
        l.play.deinit();
        l.loaded.deinit();
        l.out.deinit(gpa);
        l.m.deinit();
    }

    fn fact(l: *Loose, name: []const u8) river.compile.Compiler.Error!@import("riverrun").facts.Value {
        return l.loaded.memory.store().get(l.loaded.story.factNamed(name).?);
    }
};

test "a line's effects are applied when it is delivered, once the next thing is asked for, and never before" {
    var l: Loose = undefined;
    try l.init(plain,
        \\facts:
        \\  met: bool
        \\== a
        \\MUM: Hello.
        \\  [met = true]
        \\-> end
        \\
        \\cast:
        \\  mum  "Mum"
    );
    defer l.deinit();
    try std.testing.expect((try l.play.next()).? == .section);
    const line = (try l.play.next()).?;
    try std.testing.expectEqualStrings("Hello.", line.line.text);
    try std.testing.expect(!(try l.fact("met")).boolean);
    try std.testing.expect((try l.play.next()).? == .end);
    try std.testing.expect((try l.fact("met")).boolean);
    try expect.equal(Play.Waiting.end, l.play.waitingFor().?);
}

test "a closed choice is shown closed and cannot be taken; a choice not offered is refused by its number" {
    try expectPlayed(plain,
        \\facts:
        \\  met: bool
        \\== a
        \\* { met } Open sesame.
        \\  -> end
        \\* Walk on.
        \\  -> end
    , &.{"1"}, .refused,
        \\== a
        \\* 1 (closed) Open sesame.
        \\* 2 Walk on.
        \\> 1
        \\script:1:1-1:2: error: choice 1 is closed: its condition does not hold
        \\
    );
    try expectPlayed(plain,
        \\facts:
        \\  met: bool
        \\== a
        \\* { met } Open sesame.
        \\  -> end
        \\* Walk on.
        \\  -> end
    , &.{ ":set met = true", "1" }, .ended,
        \\== a
        \\* 1 (closed) Open sesame.
        \\* 2 Walk on.
        \\> :set met = true
        \\* 1 Open sesame.
        \\* 2 Walk on.
        \\> 1
        \\-> end
        \\
    );
    try expectPlayed(plain,
        \\== a
        \\* Walk on.
        \\  -> end
        \\* Run.
        \\  -> end
    , &.{"3"}, .refused,
        \\== a
        \\* 1 Walk on.
        \\* 2 Run.
        \\> 3
        \\script:1:1-1:2: error: there is no choice 3: 2 are offered
        \\
    );
}

test "a query is answered with what the player set, else its type's first value, and told where it is asked; an outcome is waited for" {
    try expectPlayed(plain,
        \\facts:
        \\  paid: bool
        \\extern:
        \\  price(ref of item) -> int
        \\  pay(int) -> bool (action)
        \\  give(ref of item)
        \\== a
        \\{ price(pelt) > 3 } It costs {price(pelt)}.
        \\[paid = pay(price(pelt))]
        \\{ paid }
        \\  [give(letter)]
        \\  Paid.
        \\-> end
    , &.{ "true", ":back", ":set price(pelt) = 5", "true" }, .ended,
        \\== a
        \\? price(pelt) = 0 (not set)
        \\? pay(0) -> true or false
        \\> true
        \\[paid = true]
        \\[give(letter)]
        \\Paid.
        \\-> end
        \\> :back
        \\== a
        \\? price(pelt) = 0 (not set)
        \\? pay(0) -> true or false
        \\> :set price(pelt) = 5
        \\? pay(0) -> true or false
        \\> true
        \\[paid = true]
        \\[give(letter)]
        \\Paid.
        \\-> end
        \\
    );
}

test "choices waiting when a rule asks the game an outcome are offered again once it is given, as they then hold" {
    try expectPlayed(plain,
        \\facts:
        \\  met:  bool   (game)
        \\  paid: bool
        \\extern:
        \\  pay() -> bool (action)
        \\== a
        \\* Go.
        \\  -> end
        \\* { paid } Thank them.
        \\  -> end
        \\== watch (rules)
        \\= woke   when { met }
        \\  [paid = pay()]
    , &.{ ":set met = true", "true", "2" }, .ended,
        \\== a
        \\* 1 Go.
        \\* 2 (closed) Thank them.
        \\> :set met = true
        \\! rule watch.woke
        \\  [paid = pay()]
        \\? pay() -> true or false
        \\> true
        \\[paid = true]
        \\* 1 Go.
        \\* 2 Thank them.
        \\> 2
        \\-> end
        \\
    );
}

test "what the player set a query to answer is what the story reads from then on, and is shown so" {
    var p = try played(plain, &.{.{ .path = "story.river", .text =
        \\extern:
        \\  price(ref of item) -> int
        \\== a
        \\{ price(pelt) > 3 } It costs {price(pelt)}.
        \\{ price(letter) > 3 } It costs too much.
        \\-> end
    }}, .{ .given = &.{":set price(pelt) = 5"} }, &.{});
    defer p.deinit();
    try std.testing.expectEqualStrings(
        \\> :set price(pelt) = 5
        \\== a
        \\? price(pelt) = 5
        \\It costs 5.
        \\? price(letter) = 0 (not set)
        \\-> end
        \\
    , p.text);
}

test "going back plays again from the start with the inputs but the last, and tells again what the input before it told" {
    try expectPlayed(plain,
        \\facts:
        \\  n: int
        \\== a
        \\- (top) Round {n}.
        \\+ Again.
        \\  [n += 1]
        \\  -> top
        \\* Stop.
        \\  -> end
    , &.{ "1", "1", ":back", ":back", "2", ":restart", ":back" }, .refused,
        \\== a
        \\Round 0.
        \\* 1 Again.
        \\* 2 Stop.
        \\> 1
        \\[n += 1]
        \\Round 1.
        \\* 1 Again.
        \\* 2 Stop.
        \\> 1
        \\[n += 1]
        \\Round 2.
        \\* 1 Again.
        \\* 2 Stop.
        \\> :back
        \\[n += 1]
        \\Round 1.
        \\* 1 Again.
        \\* 2 Stop.
        \\> :back
        \\== a
        \\Round 0.
        \\* 1 Again.
        \\* 2 Stop.
        \\> 2
        \\-> end
        \\> :restart
        \\== a
        \\Round 0.
        \\* 1 Again.
        \\* 2 Stop.
        \\> :back
        \\script:7:1-7:6: error: there is nothing to go back to
        \\
    );
}

test "a run-time error is the story's, said where it is written, and the play stops there" {
    try expectPlayed(plain,
        \\facts:
        \\  big: int
        \\const:
        \\  most = 9223372036854775807
        \\== a
        \\[big = most]
        \\Almost.
        \\That's {big + 1}.
        \\-> end
    , &.{"1"}, .stopped,
        \\== a
        \\[big = 9223372036854775807]
        \\Almost.
        \\story.river:8:9-8:16: error: a sum, or a change, passed what an int holds (64 bits) (Overflow)
        \\
    );
}

test "a story that says something forever without waiting is stopped, named, with the sections it goes round, where it goes round" {
    var p = try played(plain, &.{.{ .path = "story.river", .text = "== start\nOnce.\n-> a\n== a\nAgain.\n-> b\n== b\nAnd again.\n-> a\n" }}, .{}, &.{});
    defer p.deinit();
    try expect.equal(script.Ending.stopped, p.ending);
    const last = p.text[std.mem.findScalarLast(u8, p.text[0 .. p.text.len - 1], '\n').? + 1 ..];
    try std.testing.expectEqualStrings("story.river:6:1-6:5: error: the story went on without waiting for the player: a loop that says something each time round: it keeps coming back to `a`, `b` (Endless)\n", last);
}

test "a run-time error is placed at the effect that met it: the Nth of a run, of a line, of a rule; at a rule's condition" {
    const head =
        \\facts:
        \\  big: int
        \\  n: int
        \\  met: bool
        \\const:
        \\  most = 9223372036854775807
        \\
    ;
    // the third effect of a run, applied
    try expectPlayed(plain, head ++
        \\== a
        \\[big = most]
        \\[n = 1]
        \\[big += 1]
        \\[n = 2]
        \\-> end
    , &.{}, .stopped,
        \\== a
        \\[big = 9223372036854775807] [n = 1] [big += 1] [n = 2]
        \\story.river:10:1-10:11: error: a sum, or a change, passed what an int holds (64 bits) (Overflow)
        \\
    );
    // the second effect under a line, worked out
    try expectPlayed(plain, head ++
        \\== a
        \\[big = most]
        \\Then.
        \\  [n = 1] [n = big + 1]
        \\-> end
    , &.{}, .stopped,
        \\== a
        \\[big = 9223372036854775807]
        \\story.river:10:11-10:24: error: a sum, or a change, passed what an int holds (64 bits) (Overflow)
        \\
    );
    // a rule's second effect, applied, not the line that woke it
    try expectPlayed(plain, head ++
        \\== a
        \\[big = most]
        \\Then.
        \\  [met = true]
        \\-> end
        \\== watch (rules)
        \\= woke   when { met }
        \\  [n = 1]
        \\  [big += 1]
    , &.{}, .stopped,
        \\== a
        \\[big = 9223372036854775807]
        \\Then.
        \\  [met = true]
        \\! rule watch.woke
        \\  [n = 1] [big += 1]
        \\story.river:15:3-15:13: error: a sum, or a change, passed what an int holds (64 bits) (Overflow)
        \\
    );
    // a rule's condition, worked out
    try expectPlayed(plain, head ++
        \\== a
        \\[big = most]
        \\Then.
        \\-> end
        \\== watch (rules)
        \\= woke   when { big + 1 > n and met }
        \\  [met = true]
    , &.{}, .stopped,
        \\== a
        \\[big = 9223372036854775807]
        \\story.river:12:17-12:36: error: a sum, or a change, passed what an int holds (64 bits) (Overflow)
        \\
    );
}

/// The test package's vocabulary: a stall, whose stocks the game opens and whose wares it restocks.
const Stalled = struct {
    pub const options: check.Options = .{ .things = &.{.{ .kind = "item_kind", .ids = &.{ "pelt", "letter" } }} };
    pub const packages: []const river.Package = &.{@import("stall-compiler").package};
};
const stalled = river.join(Stalled);

const market =
    \\facts:
    \\  keeper: ref of item_kind   (game)
    \\== market
    \\{ furs > 2 } HILDE: Plenty of furs.
    \\* Buy.
    \\  -> end
    \\* Leave.
    \\  -> end
    \\== wares (stock)
    \\= furs
    \\= salt
    \\
    \\cast:
    \\  hilde  "Hilde"
;

test "a package's command is an input like any other: taken and told as the row typed, gone back from and given again" {
    try expectPlayed(stalled, market, &.{ ":restock furs count=3", ":open wares keeper = pelt", ":back", ":open wares keeper=hilde", "1" }, .ended,
        \\! opens stall
        \\  2 wares
        \\== market
        \\* 1 Buy.
        \\* 2 Leave.
        \\> :restock furs count=3
        \\! restocked furs
        \\  [furs += 3]
        \\* 1 Buy.
        \\* 2 Leave.
        \\> :open wares keeper = pelt
        \\! opened wares
        \\* 1 Buy.
        \\* 2 Leave.
        \\> :back
        \\! restocked furs
        \\  [furs += 3]
        \\* 1 Buy.
        \\* 2 Leave.
        \\> :open wares keeper=hilde
        \\! opened wares
        \\* 1 Buy.
        \\* 2 Leave.
        \\> 1
        \\-> end
        \\
    );
}

test "a package's command that does not fit is refused in words a writer acts on" {
    const refusals = [_]struct { []const []const u8, []const u8 }{
        .{ &.{ ":open wares keeper=pelt", ":open wares keeper=letter" }, "`wares` is open already: a stock opens once" },
        .{ &.{":open nowhere keeper=pelt"}, "there is no stock `nowhere` to :open: wares" },
        .{ &.{":open"}, ":open takes a stock: wares" },
        .{ &.{":open wares"}, ":open wares takes keeper=ITEM_KIND: `keeper` is missing" },
        .{ &.{":open wares keeper=pelt size=2"}, ":open wares takes keeper=ITEM_KIND, not `size`" },
        .{ &.{":open wares keeper=pelt keeper=pelt"}, "`keeper` is given twice" },
        .{ &.{":open wares keeper"}, "write each of what :open takes as name=value: keeper=ITEM_KIND" },
        .{ &.{":open wares keeper=\"x\""}, "`keeper` takes a thing by its name, not `\"x\"`" },
        .{ &.{":restock salt count=pelt"}, "a number, not `pelt`" },
        .{ &.{":restock salt count=0"}, "a ware is restocked by 1 or more, not 0" },
        .{ &.{":nothing"}, "there is no command :nothing: :set, :wait, :facts, :back, :restart, :quit, :help, :open, :restock" },
    };
    for (refusals) |r| {
        var p = try played(stalled, &.{.{ .path = "story.river", .text = market }}, .{}, r[0]);
        defer p.deinit();
        try expect.equal(script.Ending.refused, p.ending);
        const last = p.text[std.mem.findScalarLast(u8, p.text[0 .. p.text.len - 1], '\n').? + 1 ..];
        const message = last[(std.mem.find(u8, last, "error: ") orelse return error.TestUnexpectedResult) + 7 .. last.len - 1];
        std.testing.expectEqualStrings(r[1], message) catch |e| {
            std.debug.print("--- after {s}\n", .{r[0][r[0].len - 1]});
            return e;
        };
    }
}

/// A story compiled and played from its entry, for what a front that holds the play reads between its inputs.
const Held = struct {
    m: Manuscript,
    out: river.compile.Compiled,
    loaded: walk.Loaded,
    p: Play,

    /// `h` stays where it is while it is held.
    fn init(h: *Held, with: river.Joined, text: []const u8) !void {
        h.m, const out = try Manuscript.build(gpa, &.{.{ .path = "story.river", .text = text }}, with, .development);
        errdefer h.m.deinit();
        h.out = out orelse return error.TestStoryRefused;
        errdefer h.out.deinit(gpa);
        try h.loaded.init(gpa, h.out.graph, h.out.words);
        errdefer h.loaded.deinit();
        try h.p.init(gpa, &h.loaded, .{ .start = Play.entry(&h.m.checked.?, &h.loaded.story).?, .running = with.running });
    }

    fn deinit(h: *Held) void {
        h.p.deinit();
        h.loaded.deinit();
        h.out.deinit(gpa);
        h.m.deinit();
    }
};

test "an input refused while choices wait leaves them on offer as they were" {
    var h: Held = undefined;
    try h.init(stalled,
        \\facts:
        \\  keeper: ref of item_kind   (game)
        \\  coins:  int
        \\  hour:   int   (clock)
        \\== market
        \\* Buy.
        \\  -> end
        \\* Leave.
        \\  -> end
        \\== wares (stock)
        \\= furs
    );
    defer h.deinit();
    const p = &h.p;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    while (try p.next()) |_| {}
    // each is taken once and refused the second time: by the package, by the fact, by the clock
    for ([_][]const u8{ ":open wares keeper=pelt", ":set coins += 9223372036854775807", ":wait 9223372036854775807" }) |row| {
        var why: []const u8 = "";
        const input = (try script.read(arena.allocator(), p, row, &why)).?.input;
        try p.give(input);
        while (try p.next()) |_| {}
        try expect.failure(error.Refused, p.give(input));
        try std.testing.expect(try p.next() == null);
        const offered = p.choices();
        try expect.equal(@as(usize, 2), offered.len);
        for (offered, [_][]const u8{ "Buy.", "Leave." }) |c, words| {
            try std.testing.expectEqualStrings(words, c.text);
            try std.testing.expect(c.open);
        }
    }
    try p.give(.{ .choose = 1 });
    try std.testing.expect((try p.next()).? == .end);
}

test "what a story starts with is forgotten once another start is refused" {
    var h: Held = undefined;
    try h.init(plain,
        \\facts:
        \\  met: bool   (game)
        \\== a
        \\* { met } Look.
        \\  -> end
        \\* Leave.
        \\  -> end
    );
    defer h.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const met = h.loaded.story.factNamed("met").?;
    while (try h.p.next()) |_| {}
    var why: []const u8 = "";
    const input = (try script.read(arena.allocator(), &h.p, ":set met = true", &why)).?.input;
    try h.p.startWith(&.{input});
    try std.testing.expect(h.loaded.memory.get(met).boolean);
    try expect.failure(error.Refused, h.p.startWith(&.{ input, .{ .choose = 1 } }));
    try h.p.restart();
    try std.testing.expect(!h.loaded.memory.get(met).boolean);
}

test "a name stands in for a thing only while an input taken names it so" {
    var h: Held = undefined;
    try h.init(bell,
        \\facts:
        \\  given:  ref of item     (game)
        \\  keeper: ref of person   (game)
        \\  caught(item): int from 0 to 3   (game)
        \\== a
        \\* Look.
        \\  -> end
    );
    defer h.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const p = &h.p;
    while (try p.next()) |_| {}
    var inputs: [3]Play.Input = undefined;
    for (&inputs, [_][]const u8{ ":set given = hilde", ":set keeper = hilde", ":set caught(hilde) = 9" }) |*to, row| {
        var why: []const u8 = "";
        to.* = (try script.read(arena.allocator(), p, row, &why)).?.input;
    }
    const as_item, const as_person, const past_bounds = inputs;
    try p.give(as_item);
    while (try p.next()) |_| {}
    try expect.failure(error.Refused, p.give(as_person));
    // gone back from, and refused: neither is an input that names an item so
    try std.testing.expect(try p.back());
    while (try p.next()) |_| {}
    try expect.failure(error.Refused, p.give(past_bounds));
    try p.give(as_person);
}

test "a query's words are given whole, a comma among them" {
    var h: Held = undefined;
    try h.init(plain,
        \\extern:
        \\  greet(who: text, times: int) -> int
        \\== a
        \\{ greet("Smith, J", 2) > 2 } Welcome.
        \\* Leave.
        \\  -> end
    );
    defer h.deinit();
    while (try h.p.next()) |_| {}
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var why: []const u8 = "";
    const input = (try script.read(arena.allocator(), &h.p, ":set greet(\"Smith, J\", 2) = 3", &why)).?.input;
    const args = input.set.target.answer.args;
    try expect.equal(@as(usize, 2), args.len);
    try std.testing.expectEqualStrings("Smith, J", args[0].value.text);
    try expect.equal(@as(i64, 2), args[1].value.int);
}

test "what a play tells is read until the next input, however much is told after it" {
    var h: Held = undefined;
    try h.init(plain,
        \\facts:
        \\  name: text
        \\== a
        \\The first of them.
        \\  [name = "one"]
        \\[name = "two"]
        \\Another, then.
        \\-> end
    );
    defer h.deinit();
    var events: std.ArrayList(Play.Event) = .empty;
    defer events.deinit(gpa);
    while (try h.p.next()) |e| try events.append(gpa, e);
    var told: usize = 0;
    for (events.items) |e| switch (e) {
        .line => |l| {
            try std.testing.expectEqualStrings(if (told == 0) "The first of them." else "Another, then.", l.text);
            if (told == 0) try std.testing.expectEqualStrings("one", l.effects[0].set.value.text);
            told += 1;
        },
        .effects => |list| {
            try std.testing.expectEqualStrings("two", list[0].set.value.text);
            told += 1;
        },
        else => {},
    };
    try expect.equal(@as(usize, 3), told);
}

test "the packages' commands are listed by :help with what each applies to in this story" {
    var p = try played(stalled, &.{.{ .path = "story.river", .text = market }}, .{}, &.{":help"});
    defer p.deinit();
    try std.testing.expect(std.mem.endsWith(u8, p.text,
        \\  :open STOCK               the game opens a stock for trade, its keeper given (stall)
        \\      :open wares keeper=ITEM_KIND
        \\  :restock WARE             the game adds to a ware's count (stall)
        \\      :restock furs count=NUMBER
        \\      :restock salt count=NUMBER
        \\
    ));
}

/// A package with a runtime of its own and nothing else: a bell that rings, and comes due, when the clock `hour`
/// passes 3, as tide's schedules come due; and that says it is hung when it starts.
const Bell = struct {
    const State = struct { story: *const @import("riverrun").story.Story, rung: bool = false };

    const running: river.Running = .{ .name = "bell", .start = start, .stop = stop, .advance = advance };

    fn start(a: std.mem.Allocator, game: river.Running.Game, told: *river.Running.Told) error{ OutOfMemory, Stopped }!?*anyopaque {
        const s = game.story.sectionNamed("bell") orelse return null;
        _ = s;
        const state = try a.create(State);
        errdefer a.destroy(state);
        state.* = .{ .story = game.story };
        try told.say(.{ .what = "hung", .name = "bell" });
        return state;
    }

    fn stop(a: std.mem.Allocator, state: *anyopaque) void {
        a.destroy(@as(*State, @ptrCast(@alignCast(state))));
    }

    fn advance(state: *anyopaque, clock: @import("riverrun").facts.FactId, by: u64, told: *river.Running.Told) error{ OutOfMemory, Stopped }!bool {
        const st: *State = @ptrCast(@alignCast(state));
        if (!std.mem.eql(u8, st.story.fact(clock).name, "hour")) return false;
        _ = by;
        if (!st.rung) {
            st.rung = true;
            try told.say(.{ .what = "due", .name = "bell", .words = &.{"Ding."}, .section = st.story.sectionNamed("bell") });
            // a second scene due in the same move, where the story has one
            if (st.story.sectionNamed("horn")) |horn| try told.say(.{ .what = "due", .name = "horn", .section = horn });
            // and one that comes due three times over in it
            if (st.story.sectionNamed("toll")) |toll| for (0..3) |_| try told.say(.{ .what = "due", .name = "toll", .section = toll });
        } else if (st.story.sectionNamed("gong")) |gong| {
            // and one at each move after it
            try told.say(.{ .what = "due", .name = "gong", .section = gong });
        }
        return false;
    }

    const Vocabulary = struct {
        pub const options: check.Options = .{};
        pub const packages: []const river.Package = &.{.{ .running = running }};
    };
};

const bell = river.join(Bell.Vocabulary);

test "a package's runtime runs as in a game: what it says it did is told, and a section it says came due is told into the flow" {
    try expectPlayed(bell,
        \\facts:
        \\  hour: int   (clock)
        \\== a
        \\- (top) Waiting.
        \\+ Wait.
        \\  -> top
        \\* Leave.
        \\  -> end
        \\== bell
        \\The bell rings at {hour}.
        \\<-
    , &.{ ":wait 4", "2" }, .ended,
        \\! hung bell
        \\== a
        \\Waiting.
        \\* 1 Wait.
        \\* 2 Leave.
        \\> :wait 4
        \\! due bell
        \\  Ding.
        \\== bell
        \\The bell rings at 4.
        \\== a
        \\* 1 Wait.
        \\* 2 Leave.
        \\> 2
        \\-> end
        \\
    );
}

test "scenes due in the same move are each told in turn, though the first ends the story" {
    try expectPlayed(bell,
        \\facts:
        \\  hour: int   (clock)
        \\== a
        \\- (top) Waiting.
        \\+ Wait.
        \\  -> top
        \\== bell
        \\The bell rings, and the day is over.
        \\-> end
        \\== horn
        \\A horn, far off.
        \\<-
    , &.{":wait 4"}, .ended,
        \\! hung bell
        \\== a
        \\Waiting.
        \\* 1 Wait.
        \\> :wait 4
        \\! due bell
        \\  Ding.
        \\! due horn
        \\== bell
        \\The bell rings, and the day is over.
        \\-> end
        \\== horn
        \\A horn, far off.
        \\-> end
        \\
    );
}

test "a scene due several times in a move is told as often, and one that says nothing is over once it is told" {
    try expectPlayed(bell,
        \\facts:
        \\  hour: int   (clock)
        \\  met: bool   (game)
        \\== a
        \\* Leave.
        \\  -> end
        \\== bell
        \\{ met } Ding.
        \\<-
        \\== toll
        \\A toll.
        \\<-
    , &.{ ":wait 4", "1" }, .ended,
        \\! hung bell
        \\== a
        \\* 1 Leave.
        \\> :wait 4
        \\! due bell
        \\  Ding.
        \\! due toll
        \\! due toll
        \\! due toll
        \\== toll
        \\A toll.
        \\A toll.
        \\A toll.
        \\== a
        \\* 1 Leave.
        \\> 1
        \\-> end
        \\
    );
}

test "each telling of a scene left when one ends the story is told, and no more" {
    try expectPlayed(bell,
        \\facts:
        \\  hour: int   (clock)
        \\== a
        \\* Wait.
        \\  -> end
        \\== bell
        \\-> over
        \\== over
        \\The day is over.
        \\-> end
        \\== toll
        \\A toll.
        \\<-
    , &.{":wait 4"}, .ended,
        \\! hung bell
        \\== a
        \\* 1 Wait.
        \\> :wait 4
        \\! due bell
        \\  Ding.
        \\! due toll
        \\! due toll
        \\! due toll
        \\== over
        \\The day is over.
        \\-> end
        \\== toll
        \\A toll.
        \\A toll.
        \\A toll.
        \\-> end
        \\
    );
}

/// A package that keeps the clock it is asked to move, as a calendar does, and stops the play where it cannot.
const Keeper = struct {
    const running: river.Running = .{ .name = "keeper", .start = start, .stop = stop, .advance = advance };

    fn start(a: std.mem.Allocator, game: river.Running.Game, _: *river.Running.Told) error{ OutOfMemory, Stopped }!?*anyopaque {
        const store = try a.create(facts.Store);
        store.* = game.store;
        return @ptrCast(store);
    }

    fn stop(a: std.mem.Allocator, state: *anyopaque) void {
        a.destroy(@as(*facts.Store, @ptrCast(@alignCast(state))));
    }

    fn advance(state: *anyopaque, clock: facts.FactId, by: u64, told: *river.Running.Told) error{ OutOfMemory, Stopped }!bool {
        const store = @as(*facts.Store, @ptrCast(@alignCast(state))).*;
        const ticks = std.math.cast(i64, by) orelse return told.stop("no clock counts {d}", .{by});
        const to = std.math.add(i64, store.get(clock).int, ticks) catch return told.stop("the clock is full", .{});
        store.set(clock, .{ .int = to }) catch |e| return told.stop("the clock is not written ({t})", .{e});
        try told.say(.{ .what = "moved", .name = "clock" });
        return true;
    }

    const Vocabulary = struct {
        pub const options: check.Options = .{};
        pub const packages: []const river.Package = &.{.{ .running = running }};
    };
};

const keeper = river.join(Keeper.Vocabulary);

test "a clock moved past what an int holds is refused in the same words whoever keeps it, and the play goes on" {
    for ([_]river.Joined{ plain, keeper }) |with| {
        var h: Held = undefined;
        try h.init(with,
            \\facts:
            \\  hour: int   (clock)
            \\== a
            \\* Go.
            \\  -> end
        );
        defer h.deinit();
        const p = &h.p;
        const hour = h.loaded.story.factNamed("hour").?;
        const most = std.math.maxInt(i64);
        while (try p.next()) |_| {}
        try p.give(.{ .advance = .{ .clock = hour, .by = 1 } });
        while (try p.next()) |_| {}
        for ([_]struct { u64, []const u8 }{
            .{ most, "`hour` would pass what an int holds" },
            .{ most + 1, "a clock moves on at most 9223372036854775807" },
        }) |refused| {
            try expect.failure(error.Refused, p.give(.{ .advance = .{ .clock = hour, .by = refused[0] } }));
            try std.testing.expectEqualStrings(refused[1], p.refusal);
            // nothing is told of it, and the choice is on offer as it was
            try std.testing.expect(try p.next() == null);
            try expect.equal(@as(usize, 1), p.choices().len);
            try expect.equal(@as(i64, 1), h.loaded.memory.get(hour).int);
        }
        // as far as an int holds is a move like any other
        try p.give(.{ .advance = .{ .clock = hour, .by = most - 1 } });
        while (try p.next()) |_| {}
        try expect.equal(@as(i64, most), h.loaded.memory.get(hour).int);
        try std.testing.expect(p.waitingFor() == .choice);
    }
}

/// A package that asks the game `ring` at every move of a clock.
const Ringer = struct {
    const runtime = @import("riverrun");

    const running: river.Running = .{ .name = "ringer", .start = start, .stop = stop, .advance = advance };

    fn start(a: std.mem.Allocator, game: river.Running.Game, _: *river.Running.Told) error{ OutOfMemory, Stopped }!?*anyopaque {
        const story = try a.create(*const runtime.story.Story);
        story.* = game.story;
        return @ptrCast(story);
    }

    fn stop(a: std.mem.Allocator, state: *anyopaque) void {
        a.destroy(@as(**const runtime.story.Story, @ptrCast(@alignCast(state))));
    }

    fn advance(state: *anyopaque, _: runtime.facts.FactId, _: u64, told: *river.Running.Told) error{ OutOfMemory, Stopped }!bool {
        const story = @as(**const runtime.story.Story, @ptrCast(@alignCast(state))).*;
        const ring = for (0..story.len(.externs)) |i| {
            const id: runtime.facts.ExternId = .fromRaw(@intCast(i));
            if (std.mem.eql(u8, story.externFn(id).name, "ring")) break id;
        } else return false;
        const effects = try told.arena.dupe(runtime.facts.Effect, &.{.{ .call = .{ .action = ring, .args = &.{}, .result = story.factNamed("answered").? } }});
        try told.say(.{ .what = "moved", .name = "clock", .effects = effects });
        return false;
    }

    const Vocabulary = struct {
        pub const options: check.Options = .{};
        pub const packages: []const river.Package = &.{.{ .running = running }};
    };
};

test "all the game did before the story starts is told, though it owes an outcome before the last of it" {
    var h: Held = undefined;
    try h.init(comptime river.join(Ringer.Vocabulary),
        \\facts:
        \\  hour:     int    (clock)
        \\  answered: bool   (game)
        \\extern:
        \\  ring() -> bool (action)
        \\== a
        \\{ answered and hour > 1 } They answered.
        \\-> end
    );
    defer h.deinit();
    while (try h.p.next()) |_| {}
    const wait: Play.Input = .{ .advance = .{ .clock = h.loaded.story.factNamed("hour").?, .by = 1 } };
    try h.p.startWith(&.{ wait, wait });
    var news: usize = 0;
    var asks: usize = 0;
    while (try h.p.next()) |e| switch (e) {
        .news => news += 1,
        .asks => asks += 1,
        else => {},
    };
    try expect.equal(@as(usize, 2), news);
    try expect.equal(@as(usize, 1), asks);
    try std.testing.expect(h.p.waitingFor() == .outcome);
}

test "a scene still to come up is told, though another comes due during the one before it" {
    try expectPlayed(bell,
        \\facts:
        \\  hour: int   (clock)
        \\== a
        \\- (top) Waiting.
        \\+ Wait.
        \\  -> top
        \\== bell
        \\The bell rings.
        \\* Answer it.
        \\  -> end
        \\== horn
        \\A horn, far off.
        \\<-
        \\== gong
        \\A gong, nearer.
        \\<-
    , &.{ ":wait 4", ":wait 1", "1" }, .ended,
        \\! hung bell
        \\== a
        \\Waiting.
        \\* 1 Wait.
        \\> :wait 4
        \\! due bell
        \\  Ding.
        \\! due horn
        \\== bell
        \\The bell rings.
        \\* 1 Answer it.
        \\> :wait 1
        \\! due gong
        \\== gong
        \\A gong, nearer.
        \\== bell
        \\* 1 Answer it.
        \\> 1
        \\-> end
        \\== horn
        \\A horn, far off.
        \\-> end
        \\
    );
}

fn begun(a: std.mem.Allocator, loaded: *walk.Loaded, options: Play.Options) !void {
    var p: Play = undefined;
    try p.init(a, loaded, options);
    defer p.deinit();
    while (try p.next()) |_| {}
}

test "a play that runs out of memory as it begins holds none, and answers no query" {
    var h: Held = undefined;
    try h.init(bell,
        \\facts:
        \\  hour: int   (clock)
        \\  met: bool
        \\== a
        \\[met = true]
        \\Waiting.
        \\-> end
        \\== bell
        \\The bell rings.
        \\<-
        \\== watch (rules)
        \\= heard   when { met and hour < 3 }
        \\  [met = false]
    );
    defer h.deinit();
    // `h` has a play of its own over what it loaded
    var loaded: walk.Loaded = undefined;
    try loaded.init(gpa, h.out.graph, h.out.words);
    defer loaded.deinit();
    try std.testing.checkAllAllocationFailures(gpa, begun, .{ &loaded, h.p.options });
    var short: std.testing.FailingAllocator = .init(gpa, .{ .fail_index = 1 });
    try expect.failure(error.OutOfMemory, begun(short.allocator(), &loaded, h.p.options));
    try std.testing.expect(loaded.answers.ctx == null);
}

// ---------------------------------------------------------------- properties

const shakedown = @import("shakedown");
const gen = shakedown.gen;
const facts = @import("riverrun").facts;

/// A story of a case compiled and loaded, as the whole compiler's property writes them; null where it is refused,
/// or where compiling or loading it is a fault, which is that property's to find.
const Built = struct {
    m: Manuscript,
    out: river.compile.Compiled,
    loaded: walk.Loaded,

    fn of(b: *Built, a: std.mem.Allocator, case: *shakedown.Case) !bool {
        const pages = try whole.storyOf(case.source, a);
        b.m, const out = Manuscript.build(gpa, pages, whole.joined, .development) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            // a story the checker passed and the compiler could not build: the whole compiler's property's
            else => return false,
        };
        b.out = out orelse {
            b.m.deinit();
            return false;
        };
        b.loaded.init(gpa, b.out.graph, b.out.words) catch {
            // what the compiler wrote and the runtime refused: the whole compiler's property's
            b.out.deinit(gpa);
            b.m.deinit();
            return false;
        };
        return true;
    }

    fn deinit(b: *Built) void {
        b.loaded.deinit();
        b.out.deinit(gpa);
        b.m.deinit();
    }
};

/// A row a player might type, of any kind, right or wrong: choices in and out of range, values of every kind, each
/// command with good and bad words, and any bytes.
fn anyRow(s: *shakedown.Source, a: std.mem.Allocator) ![]const u8 {
    return switch (gen.intRange(s, u8, 0, 10)) {
        0, 1, 2 => try a.print("{d}", .{gen.intRange(s, u8, 0, 6)}),
        3 => gen.oneOf(s, []const u8, &.{ "true", "false", "0", "-1", "3", "none", "\"words\"", "pelt" }),
        4 => gen.oneOf(s, []const u8, &.{ ":set met = true", ":set n += 2", ":set n = 99", ":set k -= 1", ":set got += pelt_bag", ":set got = pelt_bag, letter_bag", ":set mood = cross", ":set price(pelt) = 3", ":set price(letter) = -4", ":set who = pelt", ":set hour = 3", ":set furs = 2", ":set nothing = 1", ":set met += 1", ":set price = 3", ":set pay(1) = true" }),
        5 => gen.oneOf(s, []const u8, &.{ ":wait 2", ":wait 1 hour", ":wait 0", ":wait 1 met", ":wait x" }),
        6 => gen.oneOf(s, []const u8, &.{ ":back", ":back", ":restart", ":facts", ":facts met n got", ":facts nothing" }),
        7 => gen.oneOf(s, []const u8, &.{ ":quit", ":help", ":nonsense", "", "// a note", ":" }),
        // the test package's commands, good and bad: a stock that is there and one that is not, a keeper the story
        // names, one the game stands in for, none, twice; a ware restocked by a number, by nothing, by a word
        8 => gen.oneOf(s, []const u8, &.{ ":open wares keeper=pelt", ":open wares keeper = hilde", ":open nowhere keeper=pelt", ":open wares", ":open wares keeper=none", ":open wares keeper=pelt keeper=letter", ":open", ":restock furs count=2", ":restock salt count = 1", ":restock furs count=-1", ":restock furs count=pelt", ":restock gold count=1", ":restock furs" }),
        else => blk: {
            var buffer: [24]u8 = undefined;
            break :blk try a.dupe(u8, gen.bytesInto(s, &buffer));
        },
    };
}

test "any story played by any script gives a transcript and a named ending; never a crash, a hang or a leak" {
    try shakedown.check(gpa, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            const a = arena.allocator();
            var b: Built = undefined;
            if (!try b.of(a, case)) return;
            defer b.deinit();
            const s = &b.loaded.story;
            if (s.len(.sections) == 0) return;
            // where the game starts it, or any section a writer names
            const start = if (gen.boolean(case.source)) Play.entry(&b.m.checked.?, s) orelse return else s.sectionNamed(s.section(.fromRaw(gen.intRange(case.source, u32, 0, s.len(.sections) - 1))).name).?;
            var p: Play = undefined;
            try p.init(gpa, &b.loaded, .{ .start = start, .steps = 300, .running = whole.joined.running, .delivery = whole.joined.options.delivery });
            defer p.deinit();
            const t: transcript.Transcript = .{ .play = &p, .files = b.m.files, .where = &b.out.where };
            const rows = try a.alloc(script.Row, gen.intRange(case.source, usize, 0, 16));
            for (rows, 1..) |*r, n| r.* = .{ .text = try anyRow(case.source, a), .path = "script", .line = @intCast(n) };
            var text: std.Io.Writer.Allocating = .init(gpa);
            defer text.deinit();
            const ending = try script.run(gpa, &text.writer, &t, &p, rows);
            case.reached("played");
            if (std.mem.find(u8, text.written(), "\n> ") != null) case.reached("took an input");
            if (ending == .ended) case.reached("came to its end");
            if (std.mem.find(u8, text.written(), "\n! restocked ") != null or std.mem.find(u8, text.written(), "\n! opened ") != null) case.reached("took a package's command");
            if (ending == .refused) {
                // the row refused, by the line its refusal is placed at
                const at = std.mem.findLast(u8, text.written(), "\nscript:") orelse 0;
                const line = std.fmt.parseInt(usize, text.written()[at + 8 ..][0 .. std.mem.findScalar(u8, text.written()[at + 8 ..], ':') orelse 0], 10) catch 0;
                if (line > 0 and line <= rows.len and isCommand(rows[line - 1].text)) case.reached("refused a package's command");
            }
        }
    }.one, .{ .cases = 600, .seed = 0x91a7, .reach = &.{ "played", "took an input", "came to its end", "took a package's command", "refused a package's command" } });
}

test "no row a play reaches is one the checker said nothing reaches: the checker's reach is the runtime's" {
    try shakedown.check(gpa, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            const a = arena.allocator();
            var b: Built = undefined;
            if (!try b.of(a, case)) return;
            defer b.deinit();
            const s = &b.loaded.story;
            if (s.len(.sections) == 0) return;
            var unreached: std.ArrayList(river.syntax.Span) = .empty;
            for (b.m.diags.list.items) |d| if (d.severity == .warning and std.mem.startsWith(u8, d.message, "nothing reaches this")) try unreached.append(a, d.span);
            if (unreached.items.len > 0) case.reached("said nothing reaches a row");
            const start = if (gen.boolean(case.source)) Play.entry(&b.m.checked.?, s) orelse return else s.sectionNamed(s.section(.fromRaw(gen.intRange(case.source, u32, 0, s.len(.sections) - 1))).name).?;
            var p: Play = undefined;
            try p.init(gpa, &b.loaded, .{ .start = start, .steps = 300, .running = whole.joined.running, .delivery = whole.joined.options.delivery });
            defer p.deinit();
            for (0..24) |_| {
                while (try p.next()) |_| {
                    const node = (p.session.told(.fromRaw(0)) catch null) orelse continue;
                    const at = b.out.where.of(.{ .step = node }) orelse continue;
                    for (unreached.items) |u| if (at.file == u.file and at.start >= u.start and at.end <= u.end) {
                        std.debug.print("the play reached {d}..{d}, which the checker said nothing reaches ({d}..{d})\n", .{ at.start, at.end, u.start, u.end });
                        return error.TestUnexpectedResult;
                    };
                }
                switch (p.waitingFor() orelse break) {
                    .choice => {
                        var open: std.ArrayList(usize) = .empty;
                        for (p.choosing, 1..) |c, n| if (c.open) try open.append(a, n);
                        if (open.items.len == 0) break;
                        p.give(.{ .choose = gen.oneOf(case.source, usize, open.items) }) catch break;
                    },
                    .outcome => p.give(.{ .outcome = .{ .value = facts.Value.initial(b.loaded.story.fact(p.asking().?.result.?).kind) } }) catch break,
                    .end, .stopped => break,
                }
            }
            case.reached("played");
        }
    }.one, .{ .cases = 600, .seed = 0x5eac, .reach = &.{ "played", "said nothing reaches a row" } });
}

fn isCommand(row: []const u8) bool {
    return std.mem.startsWith(u8, row, ":open") or std.mem.startsWith(u8, row, ":restock");
}

/// What a front was told by the session, as both fronts see it: a line's speaker and words, the choices with
/// whether each is open, effects reached on their own (how many), the end.
const Told = union(enum) {
    line: struct { speaker: ?u16, text: []const u8 },
    choices: []const struct { text: []const u8, open: bool },
    effects: usize,
    end,

    fn eql(x: Told, y: Told) bool {
        if (std.meta.activeTag(x) != std.meta.activeTag(y)) return false;
        return switch (x) {
            .line => |l| l.speaker == y.line.speaker and std.mem.eql(u8, l.text, y.line.text),
            .choices => |c| c.len == y.choices.len and for (c, y.choices) |m, n| {
                if (m.open != n.open or !std.mem.eql(u8, m.text, n.text)) break false;
            } else true,
            .effects => |n| n == y.effects,
            .end => true,
        };
    }
};

const Recording = struct {
    a: std.mem.Allocator,
    list: std.ArrayList(Told) = .empty,
    failed: bool = false,

    fn add(r: *Recording, step: @import("riverrun").run.Step) !void {
        try r.list.append(r.a, switch (step) {
            .line => |l| .{ .line = .{ .speaker = if (l.speaker) |c| c.raw() else null, .text = try r.a.dupe(u8, l.text) } },
            .choices => |list| blk: {
                const out = try r.a.alloc(@typeInfo(@FieldType(Told, "choices")).pointer.child, list.len);
                for (out, list) |*o, c| o.* = .{ .text = try r.a.dupe(u8, c.text), .open = c.open };
                break :blk .{ .choices = out };
            },
            .effects => |list| .{ .effects = list.len },
            .end => .end,
            .action => return,
        });
    }

    fn seen(ctx: ?*anyopaque, step: @import("riverrun").run.Step) void {
        const r: *Recording = @ptrCast(@alignCast(ctx.?));
        // a recording that cannot grow fails the case, said after the walk
        r.add(step) catch {
            r.failed = true;
        };
    }
};

test "what play tells is what walk tells for the same choices: one runtime, two fronts" {
    try shakedown.check(gpa, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            const a = arena.allocator();
            var b: Built = undefined;
            if (!try b.of(a, case)) return;
            defer b.deinit();
            if (b.loaded.story.len(.sections) == 0) return;
            const picks = try a.alloc(usize, 64);
            for (picks) |*k| k.* = gen.intRange(case.source, usize, 0, 7);
            // the walk: the first section, every step recorded, the k-th open choice taken each time
            var walked: Recording = .{ .a = a };
            const Picker = struct {
                picks: []const usize,
                next: usize = 0,
                fn pick(ctx: ?*anyopaque, open: usize) usize {
                    const p: *@This() = @ptrCast(@alignCast(ctx.?));
                    defer p.next += 1;
                    return p.picks[p.next % p.picks.len] % open;
                }
            };
            var picker: Picker = .{ .picks = picks };
            const told = try walk.walk(gpa, &b.loaded, .{ .sections = 1, .steps = 64, .seen = .{ .ctx = &walked, .step = Recording.seen } }, .{ .ctx = &picker, .pick = Picker.pick });
            try std.testing.expect(!walked.failed);
            // the play: the same section, the same choices, every outcome its type's first value as the walk gives
            var played_: Recording = .{ .a = a };
            var p: Play = undefined;
            try p.init(gpa, &b.loaded, .{ .start = .fromRaw(0), .steps = 64 });
            defer p.deinit();
            var chosen: usize = 0;
            var stopped = false;
            var given: usize = 0;
            // the play is given the inputs the walk gave, its choices and every outcome it answered, and one more:
            // the walk counts steps within a section, the play steps between inputs, so a story that waits forever
            // is cut by the walk's count alone, and the play is held to what the walk told within it
            const inputs = told.chosen + told.answered;
            while (played_.list.items.len < walked.list.items.len + 1 and given <= inputs) : (given += 1) {
                while (try p.next()) |e| switch (e) {
                    .line => |l| try played_.add(.{ .line = l }),
                    .choices => |list| {
                        const out = try a.alloc(@typeInfo(@FieldType(Told, "choices")).pointer.child, list.len);
                        for (out, list) |*o, c| o.* = .{ .text = try a.dupe(u8, c.text), .open = c.open };
                        try played_.list.append(a, .{ .choices = out });
                    },
                    .effects => |list| try played_.list.append(a, .{ .effects = list.len }),
                    .end => try played_.list.append(a, .end),
                    .stopped => stopped = true,
                    .section, .asked, .asks, .outcome, .rule, .news => {},
                };
                switch (p.waitingFor().?) {
                    .choice => {
                        var open: usize = 0;
                        for (p.choices()) |c| open += @intFromBool(c.open);
                        var left = picks[chosen % picks.len] % open;
                        chosen += 1;
                        const number = for (p.choices()) |c| {
                            if (!c.open) continue;
                            if (left == 0) break c.number;
                            left -= 1;
                        } else unreachable;
                        try p.give(.{ .choose = number });
                    },
                    .outcome => try p.give(.{ .outcome = .{ .value = facts.Value.initial(b.loaded.story.fact(p.asking().?.result.?).kind) } }),
                    .end, .stopped => break,
                }
            }
            const n = walked.list.items.len;
            try std.testing.expect(played_.list.items.len >= n);
            for (walked.list.items, played_.list.items[0..n]) |x, y| try std.testing.expect(x.eql(y));
            // a walk that ended or stopped on a named error did so where the play did
            if (told.ends > 0) try std.testing.expect(played_.list.items.len == n and walked.list.items[n - 1] == .end);
            if (told.stopped > 0) try std.testing.expect(stopped and played_.list.items.len == n);
            case.reached("compared");
            if (told.chosen > 0) case.reached("took a choice");
            if (told.fired > 0) case.reached("fired a rule");
        }
    }.one, .{
        .cases = 500,
        .seed = 0x2f0e7,
        .reach = &.{ "compared", "took a choice", "fired a rule" },
        // a story waiting on an action forever: the play was given inputs past the walk's count (hardened-fuzz)
        // and outcomes a rule's actions owe, which the walk answers too (fuzz job)
        .regressions = &.{ "2:0:1:4:8:0:0:2:0:0:0:0:8:0:0:2:0:2:0:0:0:0:0:4:1:1", "2:2:0:0:0:9:1:1:6:9:9:9:9:2:1:6:0:0:1:1:0:0:0:0:0:3:2:1:4:9:0:0:0:0:3:1:0:0:0:0:1:1:0:1" },
    });
}

test "going back one input then giving it again tells what giving it once told, and the play goes on the same" {
    try shakedown.check(gpa, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            const a = arena.allocator();
            var b: Built = undefined;
            if (!try b.of(a, case)) return;
            defer b.deinit();
            const start = Play.entry(&b.m.checked.?, &b.loaded.story) orelse return;
            const options: Play.Options = .{ .start = start, .steps = 300, .running = whole.joined.running, .delivery = whole.joined.options.delivery };
            // the first play: rows that fit what is waited for, and what each told
            var rows: std.ArrayList([]const u8) = .empty;
            var first: std.ArrayList([]const u8) = .empty;
            {
                var p: Play = undefined;
                try p.init(gpa, &b.loaded, options);
                defer p.deinit();
                const t: transcript.Transcript = .{ .play = &p, .files = b.m.files, .where = &b.out.where };
                try first.append(a, try toldAll(a, &t, &p));
                for (0..gen.intRange(case.source, usize, 1, 12)) |_| {
                    const row = try fitting(a, case.source, &p) orelse break;
                    var w: std.Io.Writer.Allocating = .init(a);
                    const took = try script.one(a, &w.writer, &t, &p, row, true);
                    if (took != .taken) break;
                    try rows.append(a, row);
                    try first.append(a, w.written());
                }
            }
            if (rows.items.len == 0) return;
            // the second: the same rows, and one of them given, gone back from, and given again: a package's command
            // where there is one, one time in two
            var j = gen.intRange(case.source, usize, 0, rows.items.len - 1);
            if (gen.boolean(case.source)) for (rows.items, 0..) |row, i| if (isCommand(row)) {
                j = i;
            };
            var p: Play = undefined;
            try p.init(gpa, &b.loaded, options);
            defer p.deinit();
            const t: transcript.Transcript = .{ .play = &p, .files = b.m.files, .where = &b.out.where };
            try std.testing.expectEqualStrings(first.items[0], try toldAll(a, &t, &p));
            for (rows.items, 0..) |row, i| {
                try std.testing.expectEqualStrings(first.items[i + 1], try rowTold(a, &t, &p, row));
                if (i != j) continue;
                // back: what the row before it told, told again
                var w: std.Io.Writer.Allocating = .init(a);
                try expect.equal(script.Took.taken, try script.one(a, &w.writer, &t, &p, ":back", true));
                // the row before's own echo is not told again: what it told is
                const before = if (i == 0) first.items[0] else first.items[i][(std.mem.findScalar(u8, first.items[i], '\n') orelse 0) + 1 ..];
                try std.testing.expectEqualStrings(try std.mem.concat(a, u8, &.{ "> :back\n", before }), w.written());
                try std.testing.expectEqualStrings(first.items[i + 1], try rowTold(a, &t, &p, row));
                case.reached("went back");
                if (isCommand(row)) case.reached("went back over a package's command");
            }
        }

        fn toldAll(a: std.mem.Allocator, t: *const transcript.Transcript, p: *Play) ![]const u8 {
            var w: std.Io.Writer.Allocating = .init(a);
            try script.tellAll(&w.writer, t, p);
            return w.written();
        }

        fn rowTold(a: std.mem.Allocator, t: *const transcript.Transcript, p: *Play, row: []const u8) ![]const u8 {
            var w: std.Io.Writer.Allocating = .init(a);
            try expect.equal(script.Took.taken, try script.one(a, &w.writer, t, p, row, true));
            return w.written();
        }

        // A row that fits what the play waits for: a choice open now, an outcome of its kind, a fact set, a clock
        // moved; null once it has ended or stopped.
        fn fitting(a: std.mem.Allocator, s: *shakedown.Source, p: *const Play) !?[]const u8 {
            switch (p.waitingFor() orelse return null) {
                .choice => {
                    switch (gen.intRange(s, u8, 0, 5)) {
                        0 => return gen.oneOf(s, []const u8, &.{ ":restock furs count=1", ":open wares keeper=hilde" }),
                        1 => return gen.oneOf(s, []const u8, &.{ ":set met = true", ":set n += 1", ":wait 1 hour", ":set price(pelt) = 2" }),
                        else => {},
                    }
                    var open: std.ArrayList(usize) = .empty;
                    for (p.choices()) |c| if (c.open) try open.append(a, c.number);
                    return try a.print("{d}", .{gen.oneOf(s, usize, open.items)});
                },
                .outcome => return switch (p.loaded.story.fact(p.asking().?.result.?).kind) {
                    .boolean => gen.oneOf(s, []const u8, &.{ "true", "false" }),
                    .int => "2",
                    else => null,
                },
                .end, .stopped => return null,
            }
        }
    }.one, .{ .cases = 300, .seed = 0xbac4, .reach = &.{ "went back", "went back over a package's command" } });
}

test "a run-time error is placed at the effect that met it, wherever that effect stands: the Nth of a run, of a line, of a rule" {
    try shakedown.check(gpa, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            const a = arena.allocator();
            // a story whose `big` holds the most an int holds, then a run of effects, one of which adds to it
            var text: std.ArrayList(u8) = .empty;
            try text.appendSlice(a, "facts:\n  big: int\n  n: int\n  met: bool\nconst:\n  most = 9223372036854775807\n== a\n[big = most]\n");
            const count = gen.intRange(case.source, usize, 1, 6);
            const bad = gen.intRange(case.source, usize, 0, count - 1);
            const where = gen.oneOf(case.source, enum { run, line, rule }, &.{ .run, .line, .rule });
            const indent: []const u8 = if (where == .run) "" else "  ";
            switch (where) {
                .run => {},
                .line => try text.appendSlice(a, "Then.\n"),
                .rule => try text.appendSlice(a, "Then.\n  [met = true]\n-> end\n== watch (rules)\n= woke   when { met }\n"),
            }
            // each on a row of its own, or several to a row
            const together = gen.boolean(case.source);
            var row: u32 = @intCast(std.mem.countScalar(u8, text.items, '\n') + 1);
            var col: u32 = 1;
            var want: ?struct { u32, u32 } = null;
            for (0..count) |i| {
                if (i == 0 or !together) {
                    if (i > 0) {
                        try text.append(a, '\n');
                        row += 1;
                    }
                    try text.appendSlice(a, indent);
                    col = @intCast(indent.len + 1);
                } else {
                    try text.append(a, ' ');
                    col += 1;
                }
                const effect = if (i == bad) try a.dupe(u8, "[big += 1]") else try a.print("[n = {d}]", .{i});
                if (i == bad) want = .{ row, col };
                try text.appendSlice(a, effect);
                col += @intCast(effect.len);
            }
            try text.appendSlice(a, if (where == .rule) "\n" else "\n-> end\n");
            var p = try played(plain, &.{.{ .path = "story.river", .text = text.items }}, .{}, &.{});
            defer p.deinit();
            try expect.equal(script.Ending.stopped, p.ending);
            const last = p.text[std.mem.findScalarLast(u8, p.text[0 .. p.text.len - 1], '\n').? + 1 ..];
            const expected = try a.print("story.river:{d}:{d}-{d}:{d}: error:", .{ want.?[0], want.?[1], want.?[0], want.?[1] + 10 });
            std.testing.expect(std.mem.startsWith(u8, last, expected)) catch |e| {
                std.debug.print("--- story\n{s}\n--- want {s}\n--- got\n{s}", .{ text.items, expected, p.text });
                return e;
            };
            case.reached(@tagName(where));
            if (bad > 0) case.reached("not the first");
        }
    }.one, .{ .cases = 200, .seed = 0xe44, .reach = &.{ "run", "line", "rule", "not the first" } });
}

test "rules that keep asking the game an outcome that sets them off again are stopped, in play and in walk alike" {
    const text =
        \\facts:
        \\  r: bool
        \\extern:
        \\  pay() -> bool (action)
        \\== a
        \\Hello.
        \\-> end
        \\== loop (rules)
        \\= unset  when { not r }
        \\  [r = true]
        \\= ask    when { r }
        \\  [r = pay()]
    ;
    var m, var out = try Manuscript.build(gpa, &.{.{ .path = "story.river", .text = text }}, plain, .development);
    defer m.deinit();
    defer if (out) |*o| o.deinit(gpa);
    var loaded: walk.Loaded = undefined;
    try loaded.init(gpa, out.?.graph, out.?.words);
    defer loaded.deinit();
    const Never = struct {
        fn pick(_: ?*anyopaque, _: usize) usize {
            return 0;
        }
    };
    const told = try walk.walk(gpa, &loaded, .{ .sections = 1 }, .{ .ctx = null, .pick = Never.pick });
    try expect.equal(@as(u32, 1), told.stopped);
    var p: Play = undefined;
    try p.init(gpa, &loaded, .{ .start = loaded.story.sectionNamed("a").? });
    defer p.deinit();
    var given: usize = 0;
    while (given < 1000) : (given += 1) {
        while (try p.next()) |_| {}
        if (p.waitingFor().? != .outcome) break;
        try p.give(.{ .outcome = .{ .value = .{ .boolean = false } } });
    }
    try expect.equal(Play.Waiting.stopped, p.waitingFor().?);
    try std.testing.expect(given < 100);
}

test "an input refused among rounds of rules counts none anew, so a play that goes back takes what it took" {
    var m, var out = try Manuscript.build(gpa, &.{.{ .path = "story.river", .text =
        \\facts:
        \\  r: bool
        \\  hour: int   (clock)
        \\extern:
        \\  pay() -> bool (action)
        \\== a
        \\{ hour > 0 } Late.
        \\Hello.
        \\-> end
        \\== loop (rules)
        \\= unset  when { not r }
        \\  [r = true]
        \\= ask    when { r }
        \\  [r = pay()]
    }}, plain, .development);
    defer m.deinit();
    defer if (out) |*o| o.deinit(gpa);
    var loaded: walk.Loaded = undefined;
    try loaded.init(gpa, out.?.graph, out.?.words);
    defer loaded.deinit();
    var given: [2]usize = @splat(0);
    for (&given, [_]bool{ false, true }) |*n, refuses| {
        var p: Play = undefined;
        try p.init(gpa, &loaded, .{ .start = loaded.story.sectionNamed("a").? });
        defer p.deinit();
        while (n.* < 1000) : (n.* += 1) {
            while (try p.next()) |_| {}
            if (p.waitingFor().? != .outcome) break;
            if (refuses and n.* == 20) try expect.failure(error.Refused, p.give(.{ .advance = .{ .clock = loaded.story.factNamed("hour").?, .by = 1 } }));
            try p.give(.{ .outcome = .{ .value = .{ .boolean = false } } });
        }
        try expect.equal(Play.Waiting.stopped, p.waitingFor().?);
        try std.testing.expect(try p.back());
        while (try p.next()) |_| {}
        try expect.equal(Play.Waiting.outcome, p.waitingFor().?);
    }
    try std.testing.expect(given[0] > 20 and given[0] < 1000);
    try expect.equal(given[0], given[1]);
}
