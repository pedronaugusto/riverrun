//! Each thing the checker refuses, or warns of, in the smallest story that
//! shows it, with the message and the place it is reported.

const std = @import("std");
const expect = @import("shakedown").expect;
const syntax = @import("../syntax.zig");
const check = @import("../check.zig");

const Severity = syntax.source.Severity;

const Outcome = struct {
    arena: std.heap.ArenaAllocator,
    diags: syntax.Diagnostics,
    files: []const syntax.ast.File = &.{},
    checked: ?check.Checked = null,

    // Where a diagnostic is, as a line and a column.
    fn at(o: *const Outcome, d: syntax.source.Diagnostic) syntax.Place {
        return o.files[d.span.file].place(d.span);
    }

    fn deinit(o: *Outcome) void {
        if (o.checked) |*c| c.deinit();
        o.diags.deinit(std.testing.allocator);
        o.arena.deinit();
    }

    /// The one diagnostic there is, which must be this one.
    fn only(o: *const Outcome, severity: Severity, line: u32, col: u32, message: []const u8) !void {
        if (o.diags.list.items.len != 1) {
            for (o.diags.list.items) |d| std.debug.print("{d}:{d}: {s}\n", .{ o.at(d).line, o.at(d).col, d.message });
            return error.TestExpectedOneDiagnostic;
        }
        try o.has(severity, line, col, message);
    }

    /// A diagnostic with this message, at this place.
    fn has(o: *const Outcome, severity: Severity, line: u32, col: u32, message: []const u8) !void {
        for (o.diags.list.items) |d| {
            if (d.severity == severity and o.at(d).line == line and o.at(d).col == col and std.mem.eql(u8, d.message, message)) return;
        }
        std.debug.print("wanted {t} {d}:{d}: {s}\n", .{ severity, line, col, message });
        for (o.diags.list.items) |d| std.debug.print("  have {t} {d}:{d}: {s}\n", .{ d.severity, o.at(d).line, o.at(d).col, d.message });
        return error.TestMissingDiagnostic;
    }
};

fn checkOne(story: []const u8, options: check.Options) !Outcome {
    var o: Outcome = .{ .arena = .init(std.testing.allocator), .diags = .{} };
    errdefer o.deinit();
    const tree = try o.arena.allocator().create(syntax.ast.File);
    tree.* = try syntax.parse(o.arena.allocator(), std.testing.allocator, &o.diags, 0, "a.river", story);
    o.files = tree[0..1];
    if (o.diags.list.items.len > 0) return error.TestStoryDoesNotRead;
    o.checked = try check.run(std.testing.allocator, &o.diags, tree[0..1], options);
    return o;
}

test "a speaker comes from the cast or the extras" {
    var o = try checkOne(
        \\cast:
        \\  dad  "Dad"
        \\extras: a cellist
        \\== a
        \\DAD: Go.
        \\A CELLIST: She stopped us once.
        \\MUM: You could still play.
        \\-> end
    , .{});
    defer o.deinit();
    try o.only(.err, 7, 1, "`MUM` is not a speaker: speakers come from `cast:` and `extras:`");
}

test "narration that names a speaker of another module is narration: that speaker has no line here" {
    var o: Outcome = .{ .arena = .init(std.testing.allocator), .diags = .{} };
    defer o.deinit();
    const a = o.arena.allocator();
    const files = try a.alloc(syntax.ast.File, 2);
    o.files = files;
    files[0] = try syntax.parse(a, std.testing.allocator, &o.diags, 0, "harbour.river",
        \\module harbour
        \\cast:
        \\  ada  "Ada Lane"
        \\extras: a courier
        \\== quay
        \\A courier: Letter.
        \\-> end
    );
    files[1] = try syntax.parse(a, std.testing.allocator, &o.diags, 1, "main.river",
        \\== start
        \\A courier: Letter.
        \\Ada Lane: Not tonight.
        \\-> harbour.quay
    );
    try expect.equal(@as(usize, 0), o.diags.list.items.len);
    o.checked = try check.run(std.testing.allocator, &o.diags, files, .{});
    // the module's own, and neither of the two where nobody of that name can speak
    try o.only(.warning, 6, 1, "`A courier:` reads like a line, and is narration: a line is its speaker's id in capitals, then `:` and a space: `A COURIER: …`");
}

test "narration that reads like a line is a warning naming a line's form; narration with a colon after other words is not" {
    var o = try checkOne(
        \\cast:
        \\  ada  "Ada Lane"
        \\extras: a courier
        \\== a
        \\Ada: Not tonight.
        \\ADA:No space.
        \\ADA : Spaced.
        \\Ada (quietly): Go.
        \\A courier: Letter.
        \\ada lane: The name.
        \\Ada had one thing to say: no.
        \\The rule: pay first.
        \\Otto: Not in the cast.
        \\-> end
    , .{});
    defer o.deinit();
    const form = "reads like a line, and is narration: a line is its speaker's id in capitals, then `:` and a space: ";
    try o.has(.warning, 5, 1, "`Ada:` " ++ form ++ "`ADA: …`");
    try o.has(.warning, 6, 1, "`ADA:` " ++ form ++ "`ADA: …`");
    try o.has(.warning, 7, 1, "`ADA :` " ++ form ++ "`ADA: …`");
    try o.has(.warning, 8, 1, "`Ada (quietly):` " ++ form ++ "`ADA: …`");
    try o.has(.warning, 9, 1, "`A courier:` " ++ form ++ "`A COURIER: …`");
    try o.has(.warning, 10, 1, "`ada lane:` " ++ form ++ "`ADA: …`");
    try expect.equal(@as(usize, 6), o.diags.list.items.len);
}

test "a line that can say nothing and carries effects is a warning: such a line is not delivered" {
    var o = try checkOne(
        \\facts:
        \\  waved: int
        \\  rain: bool   (game)
        \\== a
        \\{once: The boy waves.}
        \\  [waved += 1]
        \\{ rain: Wet. | }
        \\  [waved += 1]
        \\{once: Once.} And always.
        \\  [waved += 1]
        \\{once: Said once, no effects.}
        \\{seq: First. | Then.}
        \\  [waved += 1]
        \\-> end
    , .{});
    defer o.deinit();
    const why = "this line can say nothing (a `once` used up, or words chosen with none), and a line with nothing to say is not delivered: the effects under it are applied only when it says something";
    try o.has(.warning, 5, 1, why);
    try o.has(.warning, 7, 1, why);
    try expect.equal(@as(usize, 2), o.diags.list.items.len);
}

test "a narration row that begins with a value is a line that says it first; braces holding a condition still gate the row" {
    var o = try checkOne(
        \\facts:
        \\  coins: int   (game)
        \\  met: bool   (game)
        \\extern:
        \\  name(int) -> text
        \\== a
        \\{name(coins)} has the parcel.
        \\{coins} coins, and no more.
        \\{ met } She knows.
        \\{ seen(a) } Back again.
        \\{ coins + 1 } is one more.
        \\-> end
    , .{});
    defer o.deinit();
    // a sum at a row's start is a condition, as written: a line says a sum after its first words
    try o.only(.err, 11, 3, "a condition is true or false; this is a number");
    try expect.equal(@as(u32, 2), o.checked.?.value_first.count());
}

test "a narration row may begin with several values, and a condition after one makes it a condition too" {
    const facts =
        \\facts:
        \\  first: text   (game)
        \\  last: text   (game)
        \\  met: bool   (game)
        \\== a
        \\
    ;
    var o = try checkOne(facts ++ "{first} {last} came in.\n{ met } {first} {last} is back.\n-> end", .{});
    defer o.deinit();
    try expect.equal(@as(usize, 0), o.diags.list.items.len);
    try expect.equal(@as(u32, 2), o.checked.?.value_first.count());
    var it = o.checked.?.value_first.valueIterator();
    while (it.next()) |v| {
        var values: usize = 0;
        for (v.text) |piece| values += @intFromBool(piece.kind == .value);
        try expect.equal(@as(usize, 2), values);
    }

    var wrong = try checkOne(facts ++ "{first} { met } He came in.\n-> end", .{});
    defer wrong.deinit();
    try wrong.only(.err, 6, 2, "a condition is true or false; this is text");
}

test "a section the game runs into a running flow goes back with `<-`, as from a call" {
    const schema: check.Schema = .{ .keys = &.{.{ .name = "at", .on = .{ .section = true }, .value = .number, .interrupts = true }} };
    var o = try checkOne(
        \\== a
        \\Waiting.
        \\-> end
        \\== bell
        \\  [at 4]
        \\The bell rings.
        \\<-
        \\== horn
        \\A horn.
        \\<-
    , .{ .schema = &schema });
    defer o.deinit();
    try o.only(.warning, 10, 1, "`<-` goes back to a caller, but nothing calls `horn` with `-> horn ->`");
}

test "a fact must be declared" {
    var o = try checkOne(
        \\== a
        \\[carried += play]
        \\-> end
    , .{});
    defer o.deinit();
    try o.only(.err, 2, 2, "nothing is called `carried`: no fact");
}

test "a comparison is of like with like" {
    var o = try checkOne(
        \\facts:
        \\  met: bool
        \\== a
        \\{ met = 3 }  Go.
        \\[met = true]
        \\-> end
    , .{});
    defer o.deinit();
    try o.only(.err, 4, 3, "`=` compares like with like: true or false and a number");
}

test "an effect's value is of its fact's type, and an item of its set" {
    var o = try checkOne(
        \\facts:
        \\  life: one of stay, go
        \\  carried: set of play, gave
        \\== a
        \\[life = gone]
        \\[carried += hands]
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.err, 5, 9, "`gone` is not one of stay, go");
    try o.has(.err, 6, 13, "`hands` is not in `carried`: play, gave");
}

test "the story never sets a fact the game writes" {
    var o = try checkOne(
        \\facts:
        \\  spot: one of stairs, piano   (game)
        \\== a
        \\[spot = piano]
        \\-> end
    , .{});
    defer o.deinit();
    try o.only(.err, 4, 2, "`spot` is the game's, declared `(game)`: the story reads it and never sets it");
}

test "an effect the reader refuses for its value is said once: its fact is not also one nothing sets" {
    var o: Outcome = .{ .arena = .init(std.testing.allocator), .diags = .{} };
    defer o.deinit();
    const tree = try o.arena.allocator().create(syntax.ast.File);
    tree.* = try syntax.parse(o.arena.allocator(), std.testing.allocator, &o.diags, 0, "a.river",
        \\facts:
        \\  owes: int
        \\  price: int   (game)
        \\== a
        \\[owes += price * 2]
        \\-> end
    );
    o.files = tree[0..1];
    o.checked = try check.run(std.testing.allocator, &o.diags, tree[0..1], .{});
    try o.only(.err, 5, 16, "`*` multiplies, and a formula is the game's: a story adds and subtracts, and asks the game by name, through a query in `extern:`");
}

test "a fact nothing sets is a warning" {
    var o = try checkOne(
        \\facts:
        \\  met: bool
        \\== a
        \\{ met } Hello again.
        \\-> end
    , .{});
    defer o.deinit();
    try o.only(.warning, 2, 3, "nothing sets `met`: declare it `(game)` if the game writes it");
}

test "a query is asked and an action is run" {
    var o = try checkOne(
        \\extern:
        \\  lived(one of stay, go) -> bool
        \\  rest_in(one of stay, go)
        \\== a
        \\{ rest_in(go) }  Go.
        \\[lived(go)]
        \\{ lived(gone) }  Stay.
        \\[rest_in(go)]
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.err, 5, 3, "`rest_in` is an action: it runs as an effect, `[rest_in(…)]`, and gives no value");
    try o.has(.err, 6, 2, "`lived` is a query: it answers in a condition, and an effect runs an action");
    try o.has(.err, 7, 9, "`gone` is not one of stay, go");
    try expect.equal(@as(usize, 3), o.diags.list.items.len);
}

test "a section nothing reaches from the entries is refused" {
    var o = try checkOne(
        \\== a
        \\-> b
        \\== b
        \\-> end
        \\== island
        \\-> island
    , .{ .entries = &.{"a"} });
    defer o.deinit();
    try o.only(.err, 5, 4, "nothing reaches `island` from where the story starts");
}

test "a registered kind's section is an entry by its kind, the host's entries naming it or not" {
    var o = try checkOne(
        \\== a
        \\-> end
        \\== pelts (quest)
        \\= asked
    , .{ .entries = &.{"a"}, .kinds = &.{quest_kind} });
    defer o.deinit();
    try expect.equal(@as(usize, 0), o.diags.list.items.len);
    const entries = o.checked.?.entries;
    try expect.equal(@as(usize, 2), entries.len);
    try std.testing.expectEqualStrings("pelts", o.checked.?.sections[entries[1].raw()].name);
    // named among the entries too, it is one entry still
    var named = try checkOne(
        \\== a
        \\-> end
        \\== pelts (quest)
        \\= asked
    , .{ .entries = &.{ "a", "pelts" }, .kinds = &.{quest_kind} });
    defer named.deinit();
    try expect.equal(@as(usize, 2), named.checked.?.entries.len);
}

test "with no entries, a loop nothing leads into is still unreached" {
    var o = try checkOne(
        \\== a
        \\-> end
        \\== b
        \\-> c
        \\== c
        \\-> b
    , .{});
    defer o.deinit();
    try o.has(.err, 3, 4, "nothing reaches `b` from where the story starts");
    try o.has(.err, 5, 4, "nothing reaches `c` from where the story starts");
}

test "a scene ends by a flow on every way through it" {
    var o = try checkOne(
        \\cast:
        \\  dad  "Dad"
        \\== kitchen
        \\DAD: Go.
        \\* Who'll run the shop?
        \\  DAD: I ran it before you could walk.
        \\* Pick up the case.
        \\  -> end
    , .{ .schema = &.{ .keys = &.{} } });
    defer o.deinit();
    try o.only(.err, 6, 3, "the scene `kitchen` can run off its end after this row: end it with `-> end`, `<-` or a flow elsewhere");
}

test "a way that runs off is placed at its last row, one error to a way, naming the scene or the part" {
    var o = try checkOne(
        \\facts:
        \\  met: bool   (game)
        \\== a
        \\-> p
        \\= p
        \\  { met }
        \\    He looks up.
        \\  * Stay.
        \\    -> end
        \\  * Go.
        \\    He goes.
    , .{});
    defer o.deinit();
    const off = "the part `p` can run off its end after this row: end it with `-> end`, `<-` or a flow elsewhere";
    try o.has(.err, 11, 5, off);
    try expect.equal(@as(usize, 1), o.diags.list.items.len);
}

test "a row that runs off is reported once: a condition with its words after it, and one that begins with a value" {
    const off = "the scene `a` can run off its end after this row: end it with `-> end`, `<-` or a flow elsewhere";
    for ([_][]const u8{ "{ met } Go on.", "{coins} left." }) |last| {
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        var o = try checkOne(try arena.allocator().print("facts:\n  met: bool   (game)\n  coins: int   (game)\n== a\n{s}", .{last}), .{});
        defer o.deinit();
        try o.only(.err, 5, 1, off);
    }
}

test "a part that is called goes back with `<-`, and what its second call reaches is reached" {
    var o = try checkOne(
        \\== market
        \\-> greet ->
        \\-> greet ->
        \\-> end
        \\= greet
        \\  * Ask the price.
        \\    <-
        \\  Nothing more to say.
        \\  <-
    , .{});
    defer o.deinit();
    try expect.equal(@as(usize, 0), o.diags.list.items.len);
}

test "the flow goes past a choice point once every choice there is used up or closed, as the runtime does" {
    // every choice taken comes back: what follows is reached, and the scene can run off after the point
    var o = try checkOne(
        \\== a
        \\- (ask)
        \\* One.
        \\  -> ask
        \\* Two.
        \\  -> ask
        \\- Nothing left.
        \\-> end
    , .{});
    defer o.deinit();
    try expect.equal(@as(usize, 0), o.diags.list.items.len);
    var off = try checkOne(
        \\== a
        \\- (ask)
        \\* One.
        \\  -> ask
        \\* Two.
        \\  -> ask
    , .{});
    defer off.deinit();
    try off.only(.err, 5, 1, "the scene `a` can run off its end after this row: end it with `-> end`, `<-` or a flow elsewhere");
    // past choices the game's facts close, what follows is reached, and the scene is not said to run off there
    var closed = try checkOne(
        \\facts:
        \\  coins: int   (game)
        \\== a
        \\- (ask)
        \\* One.
        \\  -> ask
        \\+ { coins > 0 } Pay.
        \\  -> ask
        \\
        \\== b
        \\* { coins > 0 } Pay.
        \\  -> end
        \\Nothing to pay with.
        \\-> end
    , .{});
    defer closed.deinit();
    try expect.equal(@as(usize, 0), closed.diags.list.items.len);
    // a sticky choice always open keeps the flow at its point; a choice that ends cannot be used up
    var kept = try checkOne(
        \\== a
        \\- (ask)
        \\* One.
        \\  -> ask
        \\+ Wait.
        \\  -> ask
        \\Never said.
        \\== b
        \\* Stay.
        \\  -> end
        \\* Go.
        \\  -> b
        \\Never said either.
    , .{});
    defer kept.deinit();
    try kept.has(.warning, 7, 1, "nothing reaches this: the story always goes elsewhere before it");
    try kept.has(.warning, 13, 1, "nothing reaches this: the story always goes elsewhere before it");
    try expect.equal(@as(usize, 2), kept.diags.list.items.len);
    // a choice that only leads on to a place that never comes back is not used up there
    var on = try checkOne(
        \\== a
        \\-> p
        \\= p
        \\  * Hold still.
        \\    -> q
        \\  * Stand up.
        \\    -> p
        \\= q
        \\  -> b
        \\== b
        \\-> end
    , .{});
    defer on.deinit();
    try expect.equal(@as(usize, 0), on.diags.list.items.len);
}

test "a scene that opens with its first part is come back to there: a flow to the scene uses up the part's choices" {
    var o = try checkOne(
        \\== stall
        \\= browse
        \\  * Buy a lamp.
        \\    -> stall
        \\  * Buy rope.
        \\    -> stall
        \\  The shelves are bare.
        \\  -> end
    , .{});
    defer o.deinit();
    try expect.equal(@as(usize, 0), o.diags.list.items.len);
    var off = try checkOne(
        \\== stall
        \\= browse
        \\  * Buy a lamp.
        \\    -> stall
        \\  * Buy rope.
        \\    -> stall
    , .{});
    defer off.deinit();
    try off.only(.err, 5, 3, "the part `browse` can run off its end after this row: end it with `-> end`, `<-` or a flow elsewhere");
}

test "a way back by way of thousands of sections is found, each flow among them looked at once" {
    const sections = 4000;
    for ([_]bool{ true, false }) |back| {
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(std.testing.allocator);
        // a choice whose way goes through every other section, and back or not
        try text.appendSlice(std.testing.allocator, "== s0\n* Go.\n  -> s1\nBack again.\n-> end\n");
        for (1..sections) |i| {
            const row = try std.testing.allocator.print("== s{d}\n-> s{d}\n", .{ i, i + 1 });
            defer std.testing.allocator.free(row);
            try text.appendSlice(std.testing.allocator, row);
        }
        const last = try std.testing.allocator.print("== s{d}\n-> {s}\n", .{ sections, if (back) "s0" else "end" });
        defer std.testing.allocator.free(last);
        try text.appendSlice(std.testing.allocator, last);
        var o = try checkOne(text.items, .{ .entries = &.{"s0"} });
        defer o.deinit();
        if (back) {
            try expect.equal(@as(usize, 0), o.diags.list.items.len);
        } else {
            try o.only(.warning, 4, 1, "nothing reaches this: the story always goes elsewhere before it");
        }
    }
}

test "a gather or a condition with a choice on its row checks: a gather's choice is the first of the point the choices after it go on" {
    var o = try checkOne(
        \\facts:
        \\  met: bool   (game)
        \\== a
        \\- * Go.
        \\  -> b
        \\- (ask) * Run.
        \\  -> ask
        \\{ met } * Wave.
        \\  -> end
        \\-> end
        \\== b
        \\- * Stay.
        \\  Said.
    , .{});
    defer o.deinit();
    try o.only(.err, 13, 3, "the scene `b` can run off its end after this row: end it with `-> end`, `<-` or a flow elsewhere");
}

test "a gather on another gather's row is an entry of its own: a choice on it is used up by the flow coming back there" {
    var o = try checkOne(
        \\== a
        \\- (first) - (second) * Go.
        \\  -> second
        \\They went.
        \\-> end
    , .{});
    defer o.deinit();
    try expect.equal(@as(usize, 0), o.diags.list.items.len);
}

test "what follows a flow away is unreached, unless a label lets flow back" {
    var o = try checkOne(
        \\== a
        \\- (again)
        \\* Once more.
        \\  -> again
        \\* Enough.
        \\  -> end
        \\Nobody hears this.
    , .{});
    defer o.deinit();
    try o.only(.warning, 7, 1, "nothing reaches this: the story always goes elsewhere before it");
}

test "a pool is called, and its candidates are picked" {
    var o = try checkOne(
        \\== a
        \\-> kept ->
        \\-> kept
        \\== kept (pool 2)
        \\= one   when { true }   One.
    , .{});
    defer o.deinit();
    try o.has(.err, 3, 4, "`kept` is a pool: call it, `-> kept ->`, and it gives its lines and comes back");
    try o.has(.err, 4, 4, "the pool `kept` gives 2, but has 1 candidates");
}

test "a pool gives at most what a compiled story holds" {
    var most = try checkOne(
        \\== a
        \\-> kept ->
        \\-> end
        \\== kept (pool 8)
        \\= one     One.
        \\= two     Two.
        \\= three   Three.
        \\= four    Four.
        \\= five    Five.
        \\= six     Six.
        \\= seven   Seven.
        \\= eight   Eight.
    , .{});
    defer most.deinit();
    try expect.equal(@as(usize, 0), most.diags.list.items.len);
    var o = try checkOne(
        \\== a
        \\-> kept ->
        \\-> end
        \\== kept (pool 9)
        \\= one   One.
    , .{});
    defer o.deinit();
    try o.only(.err, 4, 4, "the pool `kept` gives 9, more at once than a compiled story holds (8)");
}

test "a tag is one the host knows, where it may stand, with values of its type" {
    const schema: check.Schema = .{ .keys = &.{
        .{ .name = "at", .on = .{ .line = true }, .value = .number },
        .{ .name = "heard", .on = .{ .line = true }, .value = .{ .values_of = "spot" }, .count = .many },
        .{ .name = "then", .on = .{ .section = true }, .value = .section, .leads = true },
    } };
    var o = try checkOne(
        \\cast:
        \\  mum  "Mum"
        \\  dad  "Dad"
        \\facts:
        \\  spot: one of stairs, piano   (game)
        \\== hide
        \\  [then found]
        \\MUM: Then lock it.
        \\  [at 6.5] [heard piano, door]
        \\DAD: Who'd listen?
        \\  [at soon]
        \\MUM: You gave it up.
        \\  [pause 2]
        \\== found
        \\  [at 3]
        \\-> end
    , .{ .schema = &schema });
    defer o.deinit();
    try o.has(.err, 9, 26, "`heard` takes one of stairs, piano: `door` is not one");
    try o.has(.err, 11, 7, "`at` takes a number: `soon` is not one");
    try o.has(.err, 13, 4, "`pause` is not a tag the game knows");
    try o.has(.err, 15, 4, "`at` is not a tag of a section");
    try expect.equal(@as(usize, 4), o.diags.list.items.len);
}

test "how_many takes one set, and counts no more than it lists" {
    var o = try checkOne(
        \\facts:
        \\  clues: set of glove, letter
        \\  trust: int
        \\extern:
        \\  how_many(int) -> int
        \\== a
        \\{ how_many(trust) > 1 } One.
        \\{ how_many() > 1 } Two.
        \\* { how_many(clues) > 2 } Three.
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.err, 5, 3, "`how_many` is riverrun's own. Name the query something else");
    try o.has(.err, 7, 12, "`how_many` counts a set; this is a number");
    try o.has(.err, 8, 3, "`how_many` takes one set: `how_many(carried)`");
    try o.has(.warning, 9, 5, "this choice can never be offered: its condition can never hold");
}

test "a mark among words is one the host knows there, on some words" {
    const schema: check.Schema = .{ .keys = &.{
        .{ .name = "wave", .on = .{ .words = true }, .value = .number, .count = .any },
        .{ .name = "at", .on = .{ .line = true }, .value = .number },
    } };
    var o = try checkOne(
        \\facts:
        \\  met: bool   (game)
        \\== hide
        \\The [wave 2]river[/wave] and the [wave]sea[/wave].
        \\The [wvae]river[/wvae].
        \\{ met: The [wave soon]river[/wave] | [at 3]Then[/at] }.
        \\[wave][/wave]
        \\* Go [wave/]on.
        \\-> end
    , .{ .schema = &schema });
    defer o.deinit();
    try o.has(.err, 5, 6, "`wvae` is not a tag the game knows");
    try o.has(.err, 6, 18, "`wave` takes a number: `soon` is not one");
    try o.has(.err, 6, 39, "`at` is not a tag of a line's words");
    try o.has(.err, 7, 1, "these marks are on no words, and what has no words is never said: what the game is told on its own is a tag under a line, or an effect");
    try expect.equal(@as(usize, 4), o.diags.list.items.len);
}

test "a key stands once where it is, all its values in its one bracket" {
    const schema: check.Schema = .{ .keys = &.{
        .{ .name = "card", .on = .{ .section = true } },
        .{ .name = "forks", .on = .{ .section = true }, .value = .text, .count = .many },
        .{ .name = "heard", .on = .{ .line = true }, .value = .word, .count = .many },
        .{ .name = "how", .on = .{ .line = true }, .value = .text },
    } };
    var o = try checkOne(
        \\cast:
        \\  dad  "Dad"
        \\== tree
        \\  [card] [forks 1969 locked, 1985 open] [card]
        \\  [forks 1998 locked]
        \\DAD (quietly): Who'd listen?
        \\  [heard piano] [heard door] [how loud]
        \\-> end
    , .{ .schema = &schema, .delivery = "how" });
    defer o.deinit();
    try o.has(.err, 4, 42, "`card` is already given here, at a.river:4:4: write all its values in that one bracket");
    try o.has(.err, 5, 4, "`forks` is already given here, at a.river:4:11: write all its values in that one bracket");
    try o.has(.err, 7, 18, "`heard` is already given here, at a.river:7:4: write all its values in that one bracket");
    try o.has(.err, 7, 31, "`how` is already given here, at a.river:6:5: write all its values in that one bracket");
    try expect.equal(@as(usize, 4), o.diags.list.items.len);
}

test "a line or a choice wider than the host allows is refused, on its own row" {
    var o = try checkOne(
        \\const:
        \\  dies_at = "ten past nine"
        \\facts:
        \\  x: bool
        \\== a
        \\Frank died at {dies_at}.
        \\Frank Marlowe died at {dies_at} that night, with the radio on.
        \\  [x = true]
        \\* Go to the hospital, and sit with him all night.
        \\  Frank died at {dies_at}.
        \\  -> end
    , .{ .width = .{ .line = 40, .choice = 20, .value = 13 } });
    defer o.deinit();
    try o.has(.err, 7, 1, "the line is 66 columns wide, past the game's 40");
    try o.has(.err, 9, 1, "the choice is 47 columns wide, past the game's 20");
    try expect.equal(@as(usize, 2), o.diags.list.items.len);
    // each on its own row, to its words' end, never over what stands under it
    for (o.diags.list.items, [_]u32{ 7, 9 }, [_]u32{ 63, 50 }) |d, row, end| {
        const at = o.files[0].place(.{ .file = 0, .start = d.span.end, .end = d.span.end });
        try expect.equal(row, at.line);
        try expect.equal(end, at.col);
    }
}

test "a name is declared once, and the second says where the first is" {
    var o = try checkOne(
        \\facts:
        \\  met: bool
        \\const:
        \\  met = true
        \\== a
        \\-> a
        \\== a
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.err, 4, 3, "`met` is declared twice: first at a.river:2:3");
    try o.has(.err, 7, 4, "the section `a` is declared twice: first at a.river:5:4");
}

test "a section's parts and a type's values past the most a story holds are refused, and none of them kept" {
    const gpa = std.testing.allocator;
    const past = check.symbols.limits.ids + 1;
    var parts: std.ArrayList(u8) = .empty;
    defer parts.deinit(gpa);
    try parts.appendSlice(gpa, "== a (quest)\n");
    for (0..past + 1) |i| try parts.print(gpa, "= p{d}\n", .{i});
    var many_parts = try checkOne(parts.items, .{ .kinds = &.{.{ .name = "quest" }} });
    defer many_parts.deinit();
    try many_parts.has(.err, past + 1, 3, "the section `a` has more parts than 65535");
    try expect.equal(@as(usize, check.symbols.limits.ids), many_parts.checked.?.sections[0].parts.len);

    var values: std.ArrayList(u8) = .empty;
    defer values.deinit(gpa);
    try values.appendSlice(gpa, "facts:\n  kept: one of v0,\n");
    for (1..past) |i| try values.print(gpa, "    v{d},\n", .{i});
    try values.print(gpa, "    v{d}\n== a\n[kept = v{d}]\n-> end\n", .{ past, past });
    var many_values = try checkOne(values.items, .{});
    defer many_values.deinit();
    try many_values.has(.err, 2, 3, "a type holds more than 65535 values");
    try expect.equal(@as(usize, 2), many_values.diags.errors());
}

test "a line id is used once, and a release needs one on every line and choice, placed on its row" {
    var o = try checkOne(
        \\facts:
        \\  x: bool
        \\== a
        \\Go. ^k7f3a2
        \\Stay. ^k7f3a2
        \\Wait.
        \\  [x = true]
        \\* Run. ^m2c9qd
        \\  -> end
        \\* Walk.
        \\  Far. ^p4w8e1
        \\  -> end
    , .{ .mode = .release });
    defer o.deinit();
    try o.has(.err, 5, 7, "the line id `k7f3a2` is used twice: first at a.river:4:5");
    const missing = "a release needs an id on every line and choice, `^…` at the end of its row: `riverrun tag` writes them";
    try o.has(.err, 6, 1, missing);
    try o.has(.err, 10, 1, missing);
    try expect.equal(@as(usize, 3), o.diags.list.items.len);
    // each on its own row, to its words' end, never over what stands under it
    for (o.diags.list.items[1..], [_]u32{ 6, 8 }) |d, end| try expect.equal(end, o.files[0].place(.{ .file = 0, .start = d.span.end, .end = d.span.end }).col);
}

test "a choice that can never be offered is a warning" {
    var o = try checkOne(
        \\facts:
        \\  spot: one of stairs, piano   (game)
        \\  kept: set of dad, tom
        \\const:
        \\  demo = false
        \\== a
        \\[kept += dad]
        \\* { spot = piano and spot = stairs } Both.
        \\  -> end
        \\* { kept has dad and kept hasnt dad } Neither.
        \\  -> end
        \\* { demo } Only in the demo.
        \\  -> end
        \\* { kept has dad and kept has tom } Both kept.
        \\  -> end
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.warning, 8, 5, "this choice can never be offered: its condition can never hold");
    try o.has(.warning, 10, 5, "this choice can never be offered: its condition can never hold");
    try o.has(.warning, 12, 5, "this choice can never be offered: its condition can never hold");
    try expect.equal(@as(usize, 3), o.diags.list.items.len);
}

test "seen reads a visit count, which a condition takes as true once above zero" {
    var o = try checkOne(
        \\== a
        \\- (ask)
        \\* { not seen(ask) } First time.
        \\  -> ask
        \\* { seen(b) } Back again.
        \\  -> b
        \\* { seen(nowhere) } Nowhere.
        \\  -> end
        \\== b
        \\-> a
    , .{ .entries = &.{"a"} });
    defer o.deinit();
    try o.only(.err, 7, 10, "`seen` counts visits to a section, a part or a label: nothing is called `nowhere`");
    const c = o.checked.?;
    var read: usize = 0;
    for (c.visits) |v| read += @intFromBool(v.read);
    try expect.equal(@as(usize, 2), read);
}

test "`<-` with nothing to go back to is a warning" {
    var o = try checkOne(
        \\== a
        \\-> b
        \\== b
        \\Back.
        \\<-
    , .{});
    defer o.deinit();
    try o.only(.warning, 5, 1, "`<-` goes back to a caller, but nothing calls `b` with `-> b ->`");
}

test "any story is checked or refused, never crashes" {
    const shakedown = @import("shakedown");
    try shakedown.check(std.testing.allocator, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            var input: [1024]u8 = undefined;
            const bytes = shakedown.gen.bytesInto(case.source, &input);
            var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
            defer arena.deinit();
            var diags: syntax.Diagnostics = .{};
            defer diags.deinit(std.testing.allocator);
            const tree = try arena.allocator().create(syntax.ast.File);
            tree.* = try syntax.parse(arena.allocator(), std.testing.allocator, &diags, 0, "fuzz.river", bytes);
            var checked = try check.run(std.testing.allocator, &diags, tree[0..1], .{ .mode = .release, .width = .{ .line = 40 } });
            checked.deinit();
        }
    }.one, .{});
}

test "ints are ordered, and nothing else is" {
    var o = try checkOne(
        \\facts:
        \\  hour: int   (game)
        \\  met:  bool
        \\== a
        \\{ hour >= 6 and met < 2 } Dawn.
        \\[met = true]
        \\-> end
    , .{});
    defer o.deinit();
    try o.only(.err, 5, 17, "this is true or false, where a number is wanted");
}

test "an action with an outcome keeps it in a fact, and is never asked" {
    var o = try checkOne(
        \\facts:
        \\  persuaded: one of yes, no
        \\  rolled:    int
        \\extern:
        \\  persuade(who: int, against: int) -> one of yes, no   (action)
        \\== a
        \\[persuaded = persuade(1, 12)]
        \\[rolled = persuade(1, 12)]
        \\[persuade(1, 12)]
        \\{ persuade(1, 12) = yes } Fine.
        \\{ persuaded = yes } Fine.
        \\[rolled = 3]
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.err, 8, 11, "`persuade`'s outcome is one of yes, no, and the fact keeping it is a number");
    try o.has(.err, 9, 2, "`persuade` has an outcome, which a fact keeps: `[fact = persuade(…)]`");
    try o.has(.err, 10, 3, "`persuade` is an action with an outcome: it runs as an effect whose outcome a fact keeps, `[fact = persuade(…)]`");
    try expect.equal(@as(usize, 3), o.diags.list.items.len);
}

test "a stamp is keyed by the query's own parameters" {
    var o = try checkOne(
        \\extern:
        \\  count(kind: ref of item_kind) -> int   (reads stock(kind))
        \\  gold() -> int   (reads purse(owner))
        \\== a
        \\{ count(wolf_pelt) >= 10 and gold() > 0 } Ten.
        \\-> end
    , .{});
    defer o.deinit();
    try o.only(.err, 3, 32, "`owner` keys the stamp of `gold`, and it has no parameter of that name");
}

test "the host's things are named by their ids, checked against its manifest" {
    var o = try checkOne(
        \\facts:
        \\  target: ref of person   (game)
        \\extern:
        \\  count(kind: ref of item_kind) -> int
        \\== a
        \\{ count(wolf_pelt) > 0 and count(wolf_pelf) > 0 and target = margaret } Pelts.
        \\-> end
    , .{ .things = &.{.{ .kind = "item_kind", .ids = &.{"wolf_pelt"} }} });
    defer o.deinit();
    try o.only(.err, 6, 34, "the game has no item_kind called `wolf_pelf`");
}

test "a query's argument is refused once on a row that begins with the query's answer" {
    var o = try checkOne(
        \\extern:
        \\  name(ref of person) -> text
        \\== a
        \\{name(bob)} has the parcel.
        \\-> end
    , .{ .things = &.{.{ .kind = "person", .ids = &.{"margaret"} }} });
    defer o.deinit();
    try o.only(.err, 4, 7, "the game has no person called `bob`");
}

test "a clock is an int" {
    var o = try checkOne(
        \\facts:
        \\  day:  int    (clock)
        \\  dawn: bool   (clock)
        \\== a
        \\{ day > 3 and dawn } Morning.
        \\-> end
    , .{});
    defer o.deinit();
    try o.only(.err, 3, 3, "a clock counts, so `(clock)` is an int's: `dawn` is true or false");
}

test "an else block ends a scene when both branches do" {
    var o = try checkOne(
        \\facts:
        \\  met: bool   (game)
        \\== a
        \\{ met }
        \\  He looks up.
        \\  -> end
        \\{ else }
        \\  {once: He doesn't. | Still nothing.}
        \\  -> end
    , .{});
    defer o.deinit();
    try expect.equal(@as(usize, 0), o.diags.list.items.len);
}

test "another module's names are reached qualified" {
    var o: Outcome = .{ .arena = .init(std.testing.allocator), .diags = .{} };
    defer o.deinit();
    const a = o.arena.allocator();
    const files = try a.alloc(syntax.ast.File, 2);
    o.files = files;
    files[0] = try syntax.parse(a, std.testing.allocator, &o.diags, 0, "harbour.river",
        \\module harbour
        \\facts:
        \\  met: bool
        \\== letter
        \\[met = true]
        \\-> end
    );
    files[1] = try syntax.parse(a, std.testing.allocator, &o.diags, 1, "main.river",
        \\== start
        \\{ harbour.met } -> end
        \\{ met } -> end
        \\-> harbour.letter
    );
    try expect.equal(@as(usize, 0), o.diags.list.items.len);
    o.checked = try check.run(std.testing.allocator, &o.diags, files, .{});
    try o.only(.err, 3, 3, "nothing is called `met`: no fact, constant or condition");
}

test "a section's own fact is named outside it where a module has the section's name and no such fact" {
    var o: Outcome = .{ .arena = .init(std.testing.allocator), .diags = .{} };
    defer o.deinit();
    const a = o.arena.allocator();
    const files = try a.alloc(syntax.ast.File, 2);
    o.files = files;
    files[0] = try syntax.parse(a, std.testing.allocator, &o.diags, 0, "harbour.river",
        \\module harbour
        \\facts:
        \\  met: bool   (game)
        \\== letter
        \\-> end
    );
    files[1] = try syntax.parse(a, std.testing.allocator, &o.diags, 1, "main.river",
        \\== harbour (quest)
        \\= asked
        \\== start
        \\{ harbour.asked and harbour.met } Asked.
        \\{ harbour.lost } Lost.
        \\-> harbour.letter
    );
    try expect.equal(@as(usize, 0), o.diags.list.items.len);
    o.checked = try check.run(std.testing.allocator, &o.diags, files, .{ .kinds = &.{quest_kind} });
    try o.only(.err, 5, 3, "nothing is called `harbour.lost`: no fact, constant or condition");
}

test "a section's part is not named as a module's section is, both being `name.name`" {
    var o: Outcome = .{ .arena = .init(std.testing.allocator), .diags = .{} };
    defer o.deinit();
    const a = o.arena.allocator();
    const files = try a.alloc(syntax.ast.File, 2);
    o.files = files;
    files[0] = try syntax.parse(a, std.testing.allocator, &o.diags, 0, "kitchen.river",
        \\module kitchen
        \\== day
        \\-> end
    );
    files[1] = try syntax.parse(a, std.testing.allocator, &o.diags, 1, "main.river",
        \\== kitchen
        \\-> kitchen.day
        \\= day
        \\  -> end
        \\= night
        \\  -> end
    );
    try expect.equal(@as(usize, 0), o.diags.list.items.len);
    o.checked = try check.run(std.testing.allocator, &o.diags, files, .{});
    try o.has(.err, 3, 3, "`kitchen.day` is the module `kitchen`'s section `day` too, at kitchen.river:2:4: rename one of them");
    try expect.equal(@as(usize, 1), o.diags.errors());
}

test "riverrun's own scope is no scope of a story's facts, declared by a file, a section or a package" {
    const Kept = struct {
        fn declare(arena: std.mem.Allocator, s: *const syntax.ast.Section, _: []const syntax.ast.File) error{OutOfMemory}![]const check.Declared {
            const out = try arena.alloc(check.Declared, 1);
            out[0] = .{ .scope = "story", .fact = .{ .span = s.name.span, .name = s.name, .type = .boolean, .game = true } };
            return out;
        }
    };
    var o = try checkOne(
        \\facts (story):
        \\  met: bool   (game)
        \\  left: bool   (game)
        \\== a
        \\facts (story):
        \\  asked: bool   (game)
        \\{ met and left and asked } Gone.
        \\-> end
        \\== kept (box)
    , .{ .kinds = &.{.{ .name = "box", .declare = Kept.declare }} });
    defer o.deinit();
    const message = "the scope `story` is riverrun's own, where it counts visits: name the facts' scope something else";
    try o.has(.err, 1, 8, message);
    try o.has(.err, 5, 8, message);
    try o.has(.err, 9, 4, message);
    try expect.equal(@as(usize, 3), o.diags.errors());
}

test "words choose among as many options as a compiled story holds, and one more is refused where they are written" {
    for ([_]usize{ 32, 33 }) |options| {
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(std.testing.allocator);
        try text.appendSlice(std.testing.allocator, "== a\nShe hums {shuffle: a");
        for (1..options) |_| try text.appendSlice(std.testing.allocator, " | b");
        try text.appendSlice(std.testing.allocator, "}.\n-> end\n");
        var o = try checkOne(text.items, .{});
        defer o.deinit();
        if (options == 32) {
            try expect.equal(@as(usize, 0), o.diags.list.items.len);
        } else try o.only(.err, 2, 10, "these words choose among 33 options, more than a compiled story holds (32)");
    }
}

test "a name may begin with a digit: a fact, a value and a set's item are read and written by it" {
    var o = try checkOne(
        \\facts:
        \\  floor: one of 1st, 2nd, 1969
        \\  2nd_visit: bool
        \\  been: set of 1st, 2nd
        \\== a
        \\[floor = 2nd] [2nd_visit = true] [been += 1st]
        \\{ floor = 2nd and 2nd_visit and been has 1st } Upstairs.
        \\[floor = 1969] [floor = 1st]
        \\-> end
    , .{});
    defer o.deinit();
    try expect.equal(@as(usize, 0), o.diags.list.items.len);
}

test "an int changes by an int; a set by one of its items" {
    var o = try checkOne(
        \\facts:
        \\  points: int
        \\  kept:   set of ruth, dad
        \\  met:    bool
        \\const:
        \\  penalty = 3
        \\  word = "no"
        \\== a
        \\[points += 2]
        \\[points -= penalty]
        \\[points += word]
        \\[kept += 2]
        \\[met += 1]
        \\{ points > 0 and kept has dad and met } -> end
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.err, 11, 12, "`+=` changes the int `points` by an int: this is text");
    try o.has(.err, 12, 10, "`+=` changes the set `kept` by an item: ruth, dad");
    try o.has(.err, 13, 2, "`+=` changes a set or an int; `met` is true or false");
    try expect.equal(@as(usize, 3), o.diags.list.items.len);
}

test "a sum adds ints, never always overflows, and never sets a bounded fact past its bounds; what cannot meet never holds" {
    var o = try checkOne(
        \\facts:
        \\  a: int from 0 to 100
        \\  b: int from 0 to 100
        \\  h: int from 5 to 10
        \\  flag: bool
        \\const:
        \\  most = 9223372036854775807
        \\== s
        \\[h = a + 200]
        \\[h = 20 + 1]
        \\[a += flag]
        \\{ a + flag > 1 } A flag.
        \\{ most + 1 > 0 } Past.
        \\{ a + b } A sum.
        \\It is {a + b} and {flag + 1}.
        \\[b = a + b] [flag = true]
        \\* { a + b > 300 } Never.
        \\  -> end
        \\* { a + b >= 200 } At the top.
        \\  -> end
        \\* { a - b < 0 - 100 } Below.
        \\  -> end
    , .{});
    defer o.deinit();
    try o.has(.err, 9, 6, "this is 200 to 300, always past `h`'s bounds, 5 to 10");
    try o.has(.err, 10, 6, "21 is past `h`'s bounds, 5 to 10");
    try o.has(.err, 11, 7, "`+=` changes the int `a` by an int: this is true or false");
    try o.has(.err, 12, 7, "`+` takes ints: this is true or false");
    try o.has(.err, 13, 3, "this always passes what an int holds: it is 9223372036854775808 to 9223372036854775808");
    try o.has(.err, 14, 3, "a condition is true or false; this is a number");
    try o.has(.err, 15, 20, "`+` takes ints: this is true or false");
    try o.has(.warning, 17, 5, "this choice can never be offered: its condition can never hold");
    try o.has(.warning, 21, 5, "this choice can never be offered: its condition can never hold");
    try expect.equal(@as(usize, 7), o.diags.errors());
    try expect.equal(@as(usize, 9), o.diags.list.items.len);
}

test "a thing is said through a query, never as itself" {
    var o = try checkOne(
        \\facts:
        \\  target: ref of person   (game)
        \\extern:
        \\  name(who: ref of person) -> text
        \\== a
        \\It is {name(target)}.
        \\It is {target}.
        \\-> end
    , .{});
    defer o.deinit();
    try o.only(.err, 7, 8, "a thing is said through a query the game answers, such as `{name(…)}`");
}

test "a registered kind adds its tags and builtins to its own sections, and nowhere else" {
    const quest_tags: check.Schema = .{ .keys = &.{
        .{ .name = "stage", .on = .{ .part = true } },
        .{ .name = "after", .on = .{ .part = true }, .value = .word, .count = .many },
    } };
    const quest: check.Kind = .{ .name = "quest", .schema = &quest_tags, .builtins = &.{
        .{ .name = "since", .params = &.{ .part, .int_fact }, .returns = .int },
    } };
    var o = try checkOne(
        \\facts:
        \\  day:  int    (clock)
        \\  life: one of stay, go
        \\== pelts (quest)
        \\= asked      when { day > 1 }
        \\  [stage]
        \\= late       when { since(asked, day) > 3 }
        \\  [stage] [after asked]
        \\= wrong      when { since(gone, day) > 3 and since(asked, life) > 0 }
        \\== a
        \\[life = go]
        \\{ since(asked, day) > 3 } -> end
        \\-> end
    , .{ .kinds = &.{quest} });
    defer o.deinit();
    try o.has(.err, 9, 27, "`gone` is not a part of `pelts`");
    try o.has(.err, 9, 59, "`life` is one of stay, go, where an int fact is wanted");
    try o.has(.err, 12, 3, "nothing is called `since`: no query or action");
    try expect.equal(@as(usize, 3), o.diags.errors());
}

test "a package's pass reports inside the check, where the story is written" {
    const Stuck = struct {
        // a quest with no stage that ends it: what a quest package refuses and no schema can type
        fn run(_: ?*anyopaque, c: *check.Checker, story: *const check.Checked) error{OutOfMemory}!void {
            for (story.sections) |s| if (s.kind == .other and s.parts.len == 0) {
                try c.err(s.node.name.span, "the quest `{s}` has no stage, so it can never end", .{s.name});
            };
        }
    };
    var o = try checkOne(
        \\== pelts (quest)
        \\Hilde wants ten pelts.
        \\== hunt (quest)
        \\= asked
        \\  Ten pelts.
    , .{ .kinds = &.{.{ .name = "quest" }}, .passes = &.{.{ .run = Stuck.run }} });
    defer o.deinit();
    try o.only(.err, 1, 4, "the quest `pelts` has no stage, so it can never end");
}

/// A calendar's kind, as a time package declares one: each part's `place` brings a fact holding one of its `names`.
pub const calendar_kind: check.Kind = .{ .name = "calendar", .declare = Calendar.declare };

const Calendar = struct {
    fn declare(arena: std.mem.Allocator, s: *const syntax.ast.Section, _: []const syntax.ast.File) error{OutOfMemory}![]const check.Declared {
        var out: std.ArrayList(check.Declared) = .empty;
        for (s.subsections) |p| {
            const place = tagOf(p.tags, "place") orelse continue;
            const words = if (tagOf(p.tags, "names")) |n| n.values else &.{};
            const names = try arena.alloc(syntax.ast.Name, words.len);
            for (names, words) |*n, w| n.* = .{ .text = w, .span = place.key.span };
            try out.append(arena, .{ .scope = "time", .fact = .{ .span = place.span, .name = .{ .text = place.values[0], .span = place.key.span }, .type = .{ .one_of = names }, .game = true } });
        }
        return out.items;
    }

    fn tagOf(tags: []const syntax.ast.Tag, key: []const u8) ?*const syntax.ast.Tag {
        for (tags) |*t| if (std.mem.eql(u8, t.key.text, key) and t.values.len > 0) return t;
        return null;
    }
};

/// A quest's kind, as a quest package declares one: each stage a fact within the quest, true once it is reached.
pub const quest_kind: check.Kind = .{ .name = "quest", .declare = Quest.declare };

const Quest = struct {
    fn declare(arena: std.mem.Allocator, s: *const syntax.ast.Section, _: []const syntax.ast.File) error{OutOfMemory}![]const check.Declared {
        const out = try arena.alloc(check.Declared, s.subsections.len);
        for (out, s.subsections) |*d, p| d.* = .{ .scope = "quests", .fact = .{ .span = p.name.span, .name = p.name, .type = .boolean, .game = true }, .within = true };
        return out;
    }
};

test "a registered kind's sections declare facts, named and typed beside the story's own" {
    var o = try checkOne(
        \\facts:
        \\  day:     int   (game)
        \\  weekday: int   (game)
        \\== school (calendar)
        \\= slot
        \\  [place slot] [names morning, evening]
        \\= week
        \\  [place weekday] [names monday, sunday]
        \\== a
        \\{ slot = evening } Evening.
        \\{ slot = noon } Noon.
        \\-> end
    , .{ .kinds = &.{calendar_kind} });
    defer o.deinit();
    try o.has(.err, 8, 4, "`weekday` is declared twice: first at a.river:3:3, then by the calendar `school`");
    try o.has(.err, 11, 10, "`noon` is not one of morning, evening");
    try expect.equal(@as(usize, 2), o.diags.errors());
    const slot = o.checked.?.facts[o.checked.?.fact("slot").?.raw()];
    try std.testing.expectEqualStrings("time", slot.scope.?);
    try std.testing.expect(slot.game);
    try std.testing.expectEqualStrings("school", o.checked.?.sections[slot.by.?.raw()].name);
}

test "what a section declares within it is `section.name` outside it, and `name` inside" {
    var o = try checkOne(
        \\facts:
        \\  day: int   (clock)
        \\== pelts (quest)
        \\= asked   when { day > 1 }
        \\= late    when { asked and day > 3 }
        \\== a
        \\{ pelts.late } Too late.
        \\{ asked } Asked.
        \\-> end
    , .{ .kinds = &.{quest_kind} });
    defer o.deinit();
    try o.only(.err, 8, 3, "nothing is called `asked`: no fact, constant or condition");
    try std.testing.expect(o.checked.?.fact("pelts.asked") != null);
}

test "a section's own facts are named within it, and its roles never set by the story" {
    var o = try checkOne(
        \\facts:
        \\  met: bool   (game)
        \\  lost: ref of person   (role)
        \\== stranger (quest)
        \\facts (player):
        \\  asked: set of tom, danny
        \\  who: ref of person   (role)
        \\  met: bool
        \\= named   when { asked has tom and who = tom }
        \\== a
        \\{ stranger.asked has danny } Danny.
        \\[stranger.asked += tom]
        \\[stranger.who = tom]
        \\-> end
    , .{ .kinds = &.{quest_kind} });
    defer o.deinit();
    try o.has(.err, 3, 3, "`(role)` is a thing a section is given: declare `lost` in the section's own `facts:`");
    try o.has(.err, 8, 3, "`met` in `stranger` would hide `met`, declared at a.river:2:3, inside it: name one otherwise");
    try o.has(.err, 13, 2, "`stranger.who` is a role, given when its section starts: the story reads it and never sets it");
    try expect.equal(@as(usize, 3), o.diags.errors());
    const asked = o.checked.?.facts[o.checked.?.fact("stranger.asked").?.raw()];
    try std.testing.expectEqualStrings("player", asked.scope.?);
    try std.testing.expect(o.checked.?.facts[o.checked.?.fact("stranger.who").?.raw()].role);
}

/// A quest's kind that keeps a quest tagged `repeat` per thing of its own name: one instance a thing.
pub const repeat_kind: check.Kind = .{ .name = "quest", .declare = Quest.declare, .per = Repeat.per };

const Repeat = struct {
    fn per(s: *const syntax.ast.Section) ?syntax.ast.Name {
        for (s.tags) |t| if (std.mem.eql(u8, t.key.text, "repeat")) return s.name;
        return null;
    }
};

test "a section kept per thing reads and writes its own for the one it is evaluated for" {
    var o = try checkOne(
        \\facts:
        \\  lead: ref of bounty   (game)
        \\== bounty (quest)
        \\  [repeat]
        \\facts:
        \\  target: ref of person   (role)
        \\  asked: set of tom, danny
        \\  kills(person): int
        \\= ask   when { asked has tom and target = tom and kills(tom) > 0 }
        \\  [asked += danny]
        \\  [asked(lead) -= tom]
        \\== a
        \\{ bounty.asked has tom } No.
        \\{ bounty.asked(lead) has tom and bounty.ask(lead) } Yes.
        \\-> end
    , .{ .kinds = &.{repeat_kind} });
    defer o.deinit();
    try o.has(.err, 8, 3, "`kills` is in `bounty`, which keeps it per bounty: it takes no key of its own");
    try o.has(.err, 13, 3, "`bounty.asked` is kept per bounty: read it for one, `bounty.asked(…)`");
    try expect.equal(@as(usize, 3), o.diags.errors());
    const c = o.checked.?;
    const asked = c.facts[c.fact("bounty.asked").?.raw()];
    try std.testing.expectEqualStrings("bounty", c.kinds[asked.key.?.ref.raw()]);
    try std.testing.expect(c.facts[c.fact("bounty.ask").?.raw()].key != null);
}

test "a fact a section kept per thing brings into the story is read for a key there, as anywhere" {
    const Mooded = struct {
        fn declare(arena: std.mem.Allocator, s: *const syntax.ast.Section, files: []const syntax.ast.File) error{OutOfMemory}![]const check.Declared {
            const at = s.name.span;
            const moods = try arena.dupe(syntax.ast.Name, &.{ .{ .text = "calm", .span = at }, .{ .text = "angry", .span = at } });
            const mood: check.Declared = .{ .fact = .{ .span = at, .name = .{ .text = "mood", .span = at }, .type = .int, .key = .{ .one_of = moods }, .game = false } };
            return std.mem.concat(arena, check.Declared, &.{ try Quest.declare(arena, s, files), &.{mood} });
        }
    };
    const kind: check.Kind = .{ .name = "quest", .declare = Mooded.declare, .per = Repeat.per };
    var o = try checkOne(
        \\== bounty (quest)
        \\  [repeat]
        \\= ask   when { mood(calm) > 3 }
        \\  [mood(angry) += 1]
        \\= late  when { ask and mood > 3 }
        \\  [mood += 1]
    , .{ .kinds = &.{kind} });
    defer o.deinit();
    try o.has(.err, 5, 24, "`mood` is kept per one of calm, angry: read it for one, `mood(…)`");
    try o.has(.err, 6, 4, "`mood` is kept per one of calm, angry: write it for one, `mood(…)`");
    try expect.equal(@as(usize, 2), o.diags.errors());
}

test "an outcome is kept in a fact with one value, never in one a section keeps per thing" {
    var o = try checkOne(
        \\facts:
        \\  lead: ref of bounty   (game)
        \\extern:
        \\  persuade(against: int) -> bool   (action)
        \\== bounty (quest)
        \\  [repeat]
        \\facts:
        \\  target: ref of person   (role)
        \\  agreed: bool
        \\= ask   when { target = tom }
        \\  [agreed = persuade(12)]
        \\== a
        \\{ bounty.agreed(lead) and bounty.ask(lead) } Yes.
        \\-> end
    , .{ .kinds = &.{repeat_kind} });
    defer o.deinit();
    try o.has(.err, 11, 13, "an outcome is kept in a fact with one value");
    try expect.equal(@as(usize, 1), o.diags.errors());
}

test "a name a section declares within it never hides the story's own there" {
    var o = try checkOne(
        \\facts:
        \\  met: bool   (game)
        \\== stranger (quest)
        \\= met
        \\= named   when { met }
    , .{ .kinds = &.{quest_kind} });
    defer o.deinit();
    try o.only(.err, 4, 3, "`met` in `stranger` would hide `met`, declared at a.river:2:3, inside it: name one otherwise");
}

test "a name a section declares within it never hides one another section brings, whichever comes first" {
    const quest =
        \\== stranger (quest)
        \\= weekday
        \\
    ;
    const school =
        \\== school (calendar)
        \\= week
        \\  [place weekday] [names monday, sunday]
        \\
    ;
    inline for (.{ quest ++ school, school ++ quest }, .{ 2, 5 }, .{ "5:4", "3:4" }) |story, line, first| {
        var o = try checkOne(story, .{ .kinds = &.{ quest_kind, calendar_kind } });
        defer o.deinit();
        try o.only(.err, line, 3, "`weekday` in `stranger` would hide `weekday`, declared at a.river:" ++ first ++ ", inside it: name one otherwise");
    }
}

test "a package judges its own tags' values, and says what is wrong where the value is written" {
    const Stages = struct {
        // `after` names other stages of the quest it stands in
        fn after(c: *check.Checker, t: check.Schema.Tagged) error{OutOfMemory}!void {
            const s = c.section(t.section.?);
            for (t.tag.values, 0..) |v, i| {
                if (std.mem.eql(u8, s.parts[t.part.?].name, v)) try c.err(t.tag.at(i), "`{s}` comes after itself", .{v});
                for (s.parts) |p| {
                    if (std.mem.eql(u8, p.name, v)) break;
                } else try c.err(t.tag.at(i), "`{s}` is not a stage of `{s}`", .{ v, s.name });
            }
        }
    };
    const quest_tags: check.Schema = .{ .keys = &.{
        .{ .name = "after", .on = .{ .part = true }, .value = .{ .judge = Stages.after }, .count = .many },
    } };
    var o = try checkOne(
        \\== pelts (quest)
        \\= asked
        \\= late
        \\  [after asked, akked]
        \\= early
        \\  [after]
        \\= done
        \\  [after done]
    , .{ .kinds = &.{.{ .name = "quest", .schema = &quest_tags }} });
    defer o.deinit();
    try o.has(.err, 4, 17, "`akked` is not a stage of `pelts`");
    try o.has(.err, 6, 4, "`after` takes at least one value");
    try o.has(.err, 8, 10, "`done` comes after itself");
    try expect.equal(@as(usize, 3), o.diags.errors());
}

test "rules: each a condition and its effects, reached by nothing, their queries stamped" {
    var o = try checkOne(
        \\facts:
        \\  honor:   int
        \\  seconds: int    (clock)
        \\  day:     int    (game)
        \\extern:
        \\  gold() -> int
        \\== a
        \\{ since_changed(honor, seconds) > 3 } -> drift
        \\-> honor_rules
        \\== honor_rules (rules)
        \\= drift    when { since_changed(honor, day) > 10 }
        \\  [honor += 1]
        \\= rich     when { gold() > 100 }
        \\  [honor += 1]
        \\= loose
        \\  [honor -= 1]
        \\= loud     when { honor < 0 }
        \\  Honor is low.
    , .{});
    defer o.deinit();
    try o.has(.err, 8, 3, "`since_changed` is kept by what watches conditions: a rule or a quest, not `a`");
    try o.has(.err, 9, 4, "`honor_rules` holds rules: they fire when their conditions become true, and nothing goes to them");
    try o.has(.err, 11, 40, "`day` is not a clock: since_changed counts on a fact declared `(clock)`");
    try o.has(.err, 13, 19, "`gold` is asked by a rule, which wakes only when what it reads changes: declare what it reads, `(reads …)`");
    try o.has(.err, 15, 3, "the rule `loose` needs its condition: `= loose when { … }`, its effects under it");
    try o.has(.err, 18, 3, "a rule's body is its effects, `[…]`: a rule says nothing and goes nowhere");
}

test "only a watched condition asks queries that must declare what they read" {
    var o = try checkOne(
        \\extern:
        \\  name(who: int) -> text
        \\  gold() -> int
        \\facts:
        \\  rich: bool
        \\== pelts (quest)
        \\= asked   when { gold() > 3 }
        \\  Pelts for {name(1)}.
        \\  [rich = gold() > 10]
    , .{ .kinds = &.{.{ .name = "quest" }} });
    defer o.deinit();
    try o.only(.err, 7, 18, "`gold` is asked by a watched condition, which wakes only when what it reads changes: declare what it reads, `(reads …)`");
}

test "a moment is seen only by rules and quests, and happened asks of moments alone" {
    var o = try checkOne(
        \\facts:
        \\  pulled:  one of a, b   (moment)
        \\  rang:    bool          (moment)
        \\  hour:    int           (game)
        \\  tick:    int           (clock) (moment)
        \\== a
        \\{ pulled = a } The lever moves.
        \\-> end
        \\== lever (rules)
        \\= any    when { happened(pulled) and happened(hour) }
        \\  [rang = true]
    , .{});
    defer o.deinit();
    try o.has(.err, 7, 3, "`pulled` is a moment, over once rules and quests have seen it: `a` would never see it");
    try o.has(.err, 10, 47, "`hour` is not a moment: `happened` asks of a fact declared `(moment)`");
    try o.has(.err, 5, 3, "`tick` is a clock or a moment: a clock lasts, and a moment is over at once");
    try expect.equal(@as(usize, 3), o.diags.list.items.len);
}

test "a fact kept per thing is read and written for one key of its kind" {
    var o = try checkOne(
        \\facts:
        \\  opinion(person):  int
        \\  mood(one of calm, angry): bool
        \\  rank:  int
        \\  ticks(person): int   (clock)
        \\== a
        \\{ opinion > 3 } Liked.
        \\{ mood(calm) and opinion(3) > 1 } Calm.
        \\[opinion -= 5]
        \\[rank(margaret) = 2]
        \\[mood(angry) = true]
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.err, 5, 3, "`ticks` is kept per thing, so it cannot be a clock, a moment or text");
    try o.has(.err, 7, 3, "`opinion` is kept per person: read it for one, `opinion(…)`");
    try o.has(.err, 8, 26, "this is a number, where a person is wanted");
    try o.has(.err, 9, 2, "`opinion` is kept per person: write it for one, `opinion(…)`");
    try o.has(.err, 10, 2, "`rank` is a fact with one value: it takes no key");
}

test "a bounded int is set within its bounds, and a clock has none" {
    var o = try checkOne(
        \\const:
        \\  max_honor = 300
        \\facts:
        \\  honor: int from -100 to 100
        \\  day:   int from 0 to 9   (clock)
        \\== a
        \\[honor = 120]
        \\[honor = max_honor]
        \\[honor = -100]
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.err, 5, 3, "`day` is a clock, which only moves on: it has no bounds");
    try o.has(.err, 7, 10, "120 is past `honor`'s bounds, -100 to 100");
    try o.has(.err, 8, 10, "300 is past `honor`'s bounds, -100 to 100");
    try expect.equal(@as(usize, 3), o.diags.list.items.len);
}

test "words chosen by a plural or a gender: known labels, none twice, other among them" {
    var o = try checkOne(
        \\cast:
        \\  marta  "Marta"
        \\    [gender female]
        \\facts:
        \\  pelts: int
        \\  name:  text
        \\== a
        \\{pelts as one: a pelt | few: pelts}.
        \\{marta as feminine: she | feminine: her | other: they}.
        \\{name as one: x | other: y}.
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.err, 3, 6, "a gender is one of masculine, feminine, neuter or other");
    try o.has(.err, 8, 11, "words chosen by a plural or a gender need `other`, which every language falls back to");
    try o.has(.err, 9, 27, "`feminine` is chosen twice here");
    try o.has(.err, 10, 2, "words are chosen by a number's plural or by a gender, a person's or a thing's: this is text");
}

test "weight belongs on a pool's candidates and migrate on rules, within the story's version" {
    var o = try checkOne(
        \\version: 2
        \\facts:
        \\  honor: int
        \\== a
        \\-> p ->
        \\-> end
        \\== p (pool)
        \\= one    when { true }
        \\  [weight 0]
        \\  One.
        \\= two    when { true }
        \\  [migrate 2]
        \\  Two.
        \\== fixes (rules)
        \\= ahead
        \\  [migrate 3]
        \\  [honor += 1]
        \\= heavy  when { true }
        \\  [weight 2]
        \\  [honor += 1]
    , .{});
    defer o.deinit();
    try o.has(.err, 9, 4, "`weight` takes one whole number above 0, at most 65535");
    try o.has(.err, 12, 4, "`migrate` is riverrun's, and belongs on a rule");
    try o.has(.err, 16, 4, "a migration to version 3 needs a story of that version: declare `version: 3`");
    try o.has(.err, 19, 4, "`weight` is riverrun's, and belongs on a pool's candidate");
}

test "a name is a tag or an action, never both, and the wrong form is refused naming the right one" {
    const schema: check.Schema = .{ .keys = &.{
        .{ .name = "picture", .on = .{ .line = true }, .value = .word },
        .{ .name = "cutscene", .on = .{ .section = true }, .value = .word },
    } };
    var o = try checkOne(
        \\extern:
        \\  show(name: ref of picture)
        \\  cutscene(name: ref of cutscene)
        \\== a
        \\[picture(door)]
        \\Go.
        \\  [show door]
        \\-> end
    , .{ .schema = &schema });
    defer o.deinit();
    try o.has(.err, 3, 3, "`cutscene` is an action and a tag the game knows: a name is one or the other");
    try o.has(.err, 5, 2, "`picture` is a tag, not an action: write `[picture …]`, without parentheses");
    try o.has(.err, 7, 4, "`show` is an action, not a tag: run it with `[show(…)]`");
    try expect.equal(@as(usize, 3), o.diags.list.items.len);
}

test "an action named as a tag is refused with no schema too" {
    var o = try checkOne(
        \\extern:
        \\  show(name: ref of picture)
        \\== a
        \\Go.
        \\  [show door]
        \\-> end
    , .{});
    defer o.deinit();
    try o.only(.err, 5, 4, "`show` is an action, not a tag: run it with `[show(…)]`");
}

test "a delivery is a tag of the key the host names, typed by its schema, and refused where it names none" {
    const schema: check.Schema = .{ .keys = &.{
        .{ .name = "mood", .on = .{ .line = true }, .value = .{ .words = &.{ "laughing", "quiet" } } },
    } };
    const story =
        \\cast:
        \\  astro  "Astro"
        \\== a
        \\ASTRO (laughing): Fuck you.
        \\ASTRO (laughin): Not even close.
        \\-> end
    ;
    var typed = try checkOne(story, .{ .schema = &schema, .delivery = "mood" });
    defer typed.deinit();
    try typed.only(.err, 5, 8, "`mood` takes one of laughing, quiet: `laughin` is not one");
    var none = try checkOne(story, .{ .schema = &schema });
    defer none.deinit();
    try none.has(.err, 4, 7, "`(laughing)` is a delivery, and this game takes none: its vocabulary names no key for one (`Options.delivery`)");
    try none.has(.err, 5, 7, "`(laughin)` is a delivery, and this game takes none: its vocabulary names no key for one (`Options.delivery`)");
    try expect.equal(@as(usize, 2), none.diags.list.items.len);
}

// A story half written: read and checked whatever the reader refused.
fn checkHalf(story: []const u8, options: check.Options) !Outcome {
    var o: Outcome = .{ .arena = .init(std.testing.allocator), .diags = .{} };
    errdefer o.deinit();
    const tree = try o.arena.allocator().create(syntax.ast.File);
    tree.* = try syntax.parse(o.arena.allocator(), std.testing.allocator, &o.diags, 0, "a.river", story);
    o.files = tree[0..1];
    o.checked = try check.run(std.testing.allocator, &o.diags, tree[0..1], options);
    return o;
}

test "a story half written is told every mistake once, each where it is, and none of what follows from one" {
    var o = try checkHalf(
        \\facts:
        \\  coins: in
        \\  met: bool
        \\cast:
        \\  ada  "Ada
        \\== market
        \\ADA: You have {coins} of them.
        \\{ coins > }
        \\  ADA: Rich } now.
        \\[met = ]
        \\* { met and } Pay.
        \\  -> stal
        \\* Leave.
        \\  -> stall
        \\== stall!
        \\MUM: Hello.
        \\{ 3 = coins }
        \\  She waits.
        \\-> end
    , .{});
    defer o.deinit();
    const want = [_]struct { line: u32, col: u32, message: []const u8 }{
        .{ .line = 2, .col = 3, .message = "`in` is not a type: bool, int, text, `one of …`, `set of …` or `ref of kind`" },
        .{ .line = 5, .col = 3, .message = "the name is not closed with `\"`" },
        .{ .line = 8, .col = 3, .message = "an expression is missing here" },
        .{ .line = 9, .col = 13, .message = "`}` has no `{` before it" },
        .{ .line = 10, .col = 7, .message = "an expression is missing here" },
        .{ .line = 11, .col = 5, .message = "an expression is missing here" },
        .{ .line = 12, .col = 6, .message = "nothing is called `stal`: no section, part of this one, or label here" },
        .{ .line = 15, .col = 1, .message = "a section is `== name`, its name letters, digits and `_`" },
        .{ .line = 16, .col = 1, .message = "`MUM` is not a speaker: speakers come from `cast:` and `extras:`" },
    };
    for (want) |w| try o.has(.err, w.line, w.col, w.message);
    try expect.equal(want.len, o.diags.list.items.len);
}

test "one mistake is one message, whatever stands on its row, under it and after it" {
    const before = "facts:\n  met: bool   (game)\n  coins: int\n== a\n[coins = 1]\n";
    const cases = [_]struct { text: []const u8, line: u32, col: u32, message: []const u8 }{
        // a condition not closed gates what is under it still
        .{ .text = "{ met\n  Go.\n-> end\n", .line = 6, .col = 1, .message = "`{` is not closed" },
        .{ .text = "{ met: -> end\n", .line = 6, .col = 1, .message = "`{` is not closed" },
        .{ .text = "* { met Go.\n  -> end\n", .line = 6, .col = 1, .message = "`{` is not closed" },
        .{ .text = "{ met: -> end }\n-> end\n", .line = 6, .col = 1, .message = "a flow chosen by a condition is `{ condition: -> a | -> b }`" },
        // the row may have been the way here or away: nothing is said of what follows it
        .{ .text = "- (ask\n* Go.\n  -> end\n* Ask.\n  -> ask\n", .line = 6, .col = 1, .message = "`(` is not closed" },
        .{ .text = "-> end\n  Go.\n", .line = 6, .col = 1, .message = "nothing can be indented under this line" },
        .{ .text = "Go.\n  Now.\n-> end\n", .line = 7, .col = 3, .message = "only brackets can be indented under a line: its tags, and its effects, which happen when it is said" },
        .{ .text = "{ met } [coins += 1]\n-> end\n", .line = 6, .col = 9, .message = "brackets stand on a row of their own, under what they belong to; `\\[` writes the mark" },
        .{ .text = "* Go.\n    -> end\n  Now.\n-> end\n", .line = 8, .col = 3, .message = "this line's indentation matches nothing above it" },
        .{ .text = "{ else }\n  Go.\n-> end\n", .line = 6, .col = 1, .message = "`{ else }` follows a `{ condition }` block, at its indentation" },
        .{ .text = "* \n  -> end\n", .line = 6, .col = 1, .message = "a choice is the words the player picks: `* Go home.`" },
        .{ .text = "->\n", .line = 6, .col = 1, .message = "`` is not a section to go to" },
        .{ .text = "-> end\n= \n  -> end\n", .line = 7, .col = 1, .message = "a part is `= name`" },
        .{ .text = "-> end\n== a\n-> end\n", .line = 7, .col = 4, .message = "the section `a` is declared twice: first at a.river:4:4" },
        .{ .text = "You have {coins, and more.\n-> end\n", .line = 6, .col = 10, .message = "`{` is not closed" },
        // what is whole before a mistake is not taken for what it was to be part of
        .{ .text = "{ coins x } Go.\n-> end\n", .line = 6, .col = 9, .message = "unexpected `x` after the expression" },
        .{ .text = "{ (coins } Go.\n-> end\n", .line = 6, .col = 3, .message = "`(` is not closed" },
        .{ .text = "[coins = 2 x]\n-> end\n", .line = 6, .col = 12, .message = "unexpected `x` after the expression" },
        // an id or a tag that went with the words of a row refused
        .{ .text = "{ met Go. ^k1\n-> end\n", .line = 6, .col = 1, .message = "`{` is not closed" },
        .{ .text = "{ met Go.\n  [mood calm]\n-> end\n", .line = 6, .col = 1, .message = "`{` is not closed" },
        .{ .text = "- (ask * Go. ^k1\n-> end\n", .line = 6, .col = 1, .message = "`(` is not closed" },
        .{ .text = "~ coins += 1 ^k1\n-> end\n", .line = 6, .col = 1, .message = "`~` is gone: an effect is written in brackets, `[coins += 1]`" },
        // a label refused may be where the flow comes back to
        .{ .text = "- (ask me)\n* Go.\n  -> ask\nDone.\n-> end\n", .line = 6, .col = 1, .message = "`ask me` is not a name" },
        // a section of a kind that is not one is not a scene for that
        .{ .text = "-> end\n== barks (pool\n= dog   when { met }\n  [weight 2]\n  Woof.\n", .line = 7, .col = 1, .message = "`(` is not closed" },
        .{ .text = "-> end\n== barks (po\n= dog   when { met }\n  Woof.\n", .line = 7, .col = 1, .message = "`(` is not closed" },
        .{ .text = "-> end\n== barks (pol)\n= dog   when { met }\n  [weight 2]\n  Woof.\n", .line = 7, .col = 11, .message = "`(pol)` is not a kind of section: a scene, `(pool)`, or a kind the game registers" },
        .{ .text = "{coins as one: pelt | pelts}.\n-> end\n", .line = 6, .col = 23, .message = "a branch of a selection is `label: words`: `one: pelt`, `feminine: she`" },
    };
    for (cases) |case| {
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const text = try std.mem.concat(arena.allocator(), u8, &.{ before, case.text });
        var o = try checkHalf(text, .{});
        defer o.deinit();
        o.only(.err, case.line, case.col, case.message) catch |e| {
            std.debug.print("in: {s}\n", .{case.text});
            return e;
        };
    }
}

test "a row refused hides neither what is wrong under it nor after it" {
    var o = try checkHalf(
        \\== a
        \\{ met
        \\  { met2 }
        \\    MUM: Go.
        \\-> nowhere
        \\  [x = 1]
        \\~ y = 1
        \\Stay.
    , .{});
    defer o.deinit();
    try o.has(.err, 2, 1, "`{` is not closed");
    try o.has(.err, 3, 5, "nothing is called `met2`: no fact, constant or condition");
    try o.has(.err, 4, 5, "`MUM` is not a speaker: speakers come from `cast:` and `extras:`");
    try o.has(.err, 5, 1, "nothing can be indented under this line");
    try o.has(.err, 5, 4, "nothing is called `nowhere`: no section, part of this one, or label here");
    try o.has(.err, 6, 4, "nothing is called `x`: no fact");
    try o.has(.err, 7, 1, "`~` is gone: an effect is written in brackets, `[y = 1]`");
    try o.has(.err, 8, 1, "the scene `a` can run off its end after this row: end it with `-> end`, `<-` or a flow elsewhere");
    try expect.equal(@as(usize, 8), o.diags.list.items.len);
}

test "a name whose declaration was refused is told nothing of wherever it stands" {
    var o = try checkHalf(
        \\facts:
        \\  coins int
        \\  mood: one of calm, angry   (game)
        \\const:
        \\  fee 3
        \\extern:
        \\  tide int -> bool
        \\== a
        \\{ coins > fee } Go.
        \\{ tide(1) } Stay.
        \\{ mood = fee } Go on.
        \\{ seen(fee) } Come back.
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.err, 2, 3, "a fact is `name: type`");
    try o.has(.err, 5, 3, "a constant is `name = value`");
    try o.has(.err, 7, 3, "an extern is `name(params) -> type`, or `name(params)` for an action");
    try expect.equal(@as(usize, 3), o.diags.list.items.len);
}

test "what is whole before a mistake in an expression is checked" {
    var o = try checkHalf(
        \\== a
        \\{ zork x } Go.
        \\{ zork * 2 > 1 } Stay.
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.err, 2, 8, "unexpected `x` after the expression");
    try o.has(.err, 2, 3, "nothing is called `zork`: no fact, constant or condition");
    try o.has(.err, 3, 8, "`*` multiplies, and a formula is the game's: a story adds and subtracts, and asks the game by name, through a query in `extern:`");
    try o.has(.err, 3, 3, "nothing is called `zork`: no fact, constant or condition");
    try expect.equal(@as(usize, 4), o.diags.list.items.len);
}

test "every keystroke of a story reads and checks, and the whole of it is without a mistake" {
    const story =
        \\module harbour
        \\facts:
        \\  coins: int from 0 to 20
        \\  mood: one of calm, angry
        \\  met: bool   (game)
        \\const:
        \\  fee = 3
        \\cast:
        \\  ada  "Ada Lane"   keeps the ferry
        \\extern:
        \\  tide(int) -> bool
        \\== quay
        \\  [title "The quay"]
        \\ADA (quietly): You have {coins as one: a coin | other: {coins} coins}. ^k1
        \\  [coins += 1]
        \\{ met and coins >= fee - 1 }
        \\  {seq: Again. | {coins as one: Good. | other: No.}}
        \\{ else }
        \\  [mood = calm]
        \\- (ask) * { tide(2) } Cross.
        \\  -> ferry ->
        \\  -> ask
        \\* Wait.
        \\{ met: -> end | -> over }
        \\= over
        \\  "Go," she says.
        \\  -> end
        \\== ferry
        \\The rope.
        \\<-
    ;
    const schema: check.Schema = .{ .keys = &.{
        .{ .name = "title", .on = .{ .section = true }, .value = .text },
        .{ .name = "delivery", .on = .{ .line = true }, .value = .text },
    } };
    const options: check.Options = .{ .schema = &schema, .delivery = "delivery" };
    for (0..story.len) |n| {
        var o = try checkHalf(story[0..n], options);
        o.deinit();
        // and with the letter at `n` missed
        var without: [story.len]u8 = undefined;
        @memcpy(without[0..n], story[0..n]);
        @memcpy(without[n .. story.len - 1], story[n + 1 ..]);
        var p = try checkHalf(without[0 .. story.len - 1], options);
        p.deinit();
    }
    var whole = try checkHalf(story, options);
    defer whole.deinit();
    for (whole.diags.list.items) |d| std.debug.print("{d}:{d}: {s}\n", .{ whole.at(d).line, whole.at(d).col, d.message });
    try expect.equal(@as(usize, 0), whole.diags.list.items.len);
}

test "a named condition is checked where it is declared, and what is wrong in it is said once" {
    var o = try checkOne(
        \\conditions:
        \\  rich  when { gold > 3 }
        \\  free  when { rich and yes }
        \\== a
        \\{ rich } Go.
        \\{ free or rich } Stay.
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.err, 2, 16, "nothing is called `gold`: no fact, constant or condition");
    try o.has(.err, 3, 25, "nothing is called `yes`: no fact, constant or condition");
    try expect.equal(@as(usize, 2), o.diags.list.items.len);
}

test "a named condition is true or false, a name of its own, and never set" {
    var o = try checkOne(
        \\facts:
        \\  coins: int   (game)
        \\conditions:
        \\  coins  when { true }
        \\  many   when { coins + 1 }
        \\  some   when { coins > 1 }
        \\== a
        \\[some = true]
        \\{ some > 1 } Go.
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.err, 4, 3, "`coins` is declared twice: first at a.river:2:3");
    try o.has(.err, 5, 17, "a condition is true or false; this is a number");
    try o.has(.err, 8, 2, "`some` is a condition, worked out at each reading: it is never set");
    try o.has(.err, 9, 3, "this is true or false, where a number is wanted");
    try expect.equal(@as(usize, 4), o.diags.list.items.len);
}

test "a condition that comes back to itself is an error where it does" {
    var o = try checkOne(
        \\facts:
        \\  met: bool   (game)
        \\conditions:
        \\  a  when { b }
        \\  b  when { met and a }
        \\  c  when { c }
        \\== s
        \\{ a or b or c } Go.
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.err, 5, 21, "`b` reads `a`, which is made of `b`: a condition is made of what is known without it");
    try o.has(.err, 6, 13, "`c` names itself: a condition is made of what is known without it");
    try expect.equal(@as(usize, 2), o.diags.list.items.len);
}

test "who reads a named condition is held to what it reads, through the conditions it is made of" {
    var o = try checkOne(
        \\facts:
        \\  rang: bool   (moment) (game)
        \\  dark: bool   (game)
        \\  up: bool
        \\extern:
        \\  owes(int) -> bool
        \\conditions:
        \\  alarm  when { rang and dark }
        \\  woken  when { alarm or up }
        \\  due    when { owes(2) }
        \\== a
        \\{ woken } Up.
        \\{ due } Pay.
        \\-> end
        \\== r (rules)
        \\= one   when { woken }
        \\  [up = true]
        \\= two   when { due }
        \\  [up = false]
    , .{});
    defer o.deinit();
    try o.has(.err, 12, 3, "`woken` reads `rang`, which only rules and quests see: `a` would never see it");
    try o.has(.err, 18, 16, "`due` asks `owes`, and is read by a rule, which wakes only when what it reads changes: declare what `owes` reads, `(reads …)`");
    try expect.equal(@as(usize, 2), o.diags.list.items.len);
}

test "what can never hold is seen through a condition's name" {
    var o = try checkOne(
        \\facts:
        \\  spot: one of stairs, piano   (game)
        \\conditions:
        \\  at_piano  when { spot = piano }
        \\  nowhere   when { at_piano and spot = stairs }
        \\== a
        \\* { nowhere } Neither.
        \\  -> end
        \\* { at_piano and spot = stairs } Both.
        \\  -> end
        \\-> end
    , .{});
    defer o.deinit();
    try o.has(.warning, 7, 5, "this choice can never be offered: its condition can never hold");
    try o.has(.warning, 9, 5, "this choice can never be offered: its condition can never hold");
    try expect.equal(@as(usize, 2), o.diags.list.items.len);
}

test "conditions are made of one another so deep and so large, and no more, in whatever order they stand" {
    const gpa = std.testing.allocator;
    for ([_]bool{ false, true }) |backwards| {
        for ([_]usize{ 16, 17 }) |deep| {
            var text: std.ArrayList(u8) = .empty;
            defer text.deinit(gpa);
            try text.appendSlice(gpa, "facts:\n  met: bool   (game)\nconditions:\n");
            for (0..deep) |i| {
                const n = if (backwards) deep - 1 - i else i;
                if (n == 0) try text.appendSlice(gpa, "  c0 when { met }\n") else try text.print(gpa, "  c{d} when {{ c{d} }}\n", .{ n, n - 1 });
            }
            try text.print(gpa, "== a\n{{ c{d} }} Go.\n-> end\n", .{deep - 1});
            var o = try checkOne(text.items, .{});
            defer o.deinit();
            try expect.equal(deep - 16, o.diags.list.items.len);
            if (deep == 17) try std.testing.expectEqualStrings("conditions are made of one another more than 16 deep here: a fact can keep one of them", o.diags.list.items[0].message);
        }
    }
    // each twice the one before it: c0 is 1 term, and c9 2^10 of them and what joins them
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    try text.appendSlice(gpa, "facts:\n  met: bool   (game)\nconditions:\n  c0 when { met }\n");
    for (1..16) |n| try text.print(gpa, "  c{d} when {{ c{d} and c{d} }}\n", .{ n, n - 1, n - 1 });
    try text.appendSlice(gpa, "== a\n{ c15 } Go.\n-> end\n");
    var o = try checkOne(text.items, .{});
    defer o.deinit();
    // 1, then 2n + 3: 5, 13, 29, 61, 125, 253, 509, 1021, and 2045 is past it
    try o.only(.err, 13, 3, "`c9` comes to 2045 terms with the conditions it reads written out, more than 1024: a fact can keep part of it");
}

test "any bytes read are checked, never crash" {
    const shakedown = @import("shakedown");
    try shakedown.check(std.testing.allocator, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            var input: [512]u8 = undefined;
            const bytes = shakedown.gen.mutated(case.source, &input, &.{
                "facts:\n  met: bool\nconditions:\n  m when { met }\n  n when { m or met }\n== a\n{ n }\n  Go.\n{ else }\n  -> b\n* { met } Stay.\n  -> a\n== b\n-> end\n",
                "cast:\n  mum  \"Mum\"\n== q (pool 2)\n= one   when { seen(q) > 1 }   MUM: Go {seq: a | b}. ^k\n  [x += 1]\n= two\n  -> q ->\n",
                "== a\n- (x) * Go.\n  -> x\n{ x: -> b | <- }\n== a\n== \n= \n  [b = 1]\n~ x\n->> y\n",
            });
            var o = try checkHalf(bytes, .{});
            o.deinit();
        }
    }.one, .{});
}
