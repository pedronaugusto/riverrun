//! The story layer's tests over a built story: what is written reads back
//! the same, a string table serves it, and damaged bytes are refused.

const std = @import("std");
const expect = @import("shakedown").expect;
const facts = @import("../facts.zig");
const format = @import("format.zig");
const Story = @import("reader.zig").Story;
const Builder = @import("builder.zig").Builder;
const strings = @import("strings.zig");
const model = @import("model.zig");
const testing = @import("testing.zig");

test "a built story reads back step for step" {
    const gpa = std.testing.allocator;
    var built = try testing.kitchen(gpa);
    defer built.deinit(gpa);
    const story: Story = try .init(built.graph, .{});
    try expect.equal(@as(u32, @intCast(built.nodes.len)), story.len(.nodes));
    for (built.nodes, 0..) |given, i| {
        try expect.equalDeep(given, story.node(.fromRaw(@intCast(i))));
    }
    const kitchen = story.section(built.kitchen);
    try std.testing.expectEqualStrings("kitchen_1985", kitchen.name);
    try std.testing.expectEqualStrings("kitchen_1985", story.tagValue(story.tagNamed(kitchen.tags, "picture").?.values.start).text);
    try std.testing.expect(story.sectionNamed("fork_1985").?.eql(built.fork));
    try std.testing.expectEqualStrings("visits:kitchen_1985", story.fact(kitchen.visits.?).name);
    try std.testing.expect(story.reservedScope().eql(story.fact(kitchen.visits.?).scope));
}

test "a choice is gated by a condition over the facts, in postfix" {
    const gpa = std.testing.allocator;
    var built = try testing.kitchen(gpa);
    defer built.deinit(gpa);
    const story: Story = try .init(built.graph, .{});
    const offer = story.node(built.offer).step.choices;
    try expect.equal(@as(u32, 3), offer.choices.len);
    const play = story.choice(offer.choices.start + 1);
    try expect.equal(@as(u32, 3), play.cond.len);
    const terms = [_]format.Term{ story.term(play.cond.start), story.term(play.cond.start + 1), story.term(play.cond.start + 2) };
    try expect.equal(format.Term.Op.fact, terms[0].op);
    try expect.equal(@as(u24, built.carried.raw()), terms[0].arg);
    try expect.equal(@as(u8, 0), terms[1].itemIndex());
    try expect.equal(format.Term.Op.has, terms[2].op);
    try std.testing.expect(story.choice(offer.choices.start + 2).sticky);
    try std.testing.expect(!play.sticky);
}

test "the string table serves the story, and a translation is swapped in by id" {
    const gpa = std.testing.allocator;
    var built = try testing.kitchen(gpa);
    defer built.deinit(gpa);
    const story: Story = try .init(built.graph, .{});
    const words: strings.Strings = try .init(built.strings, .{});
    try strings.check(&story, &words);
    try expect.equal(story.hash(), words.story());
    // A translation: the same ids, the slots moved, the speaker's name its own.
    var lines: std.ArrayList(strings.Line) = .empty;
    defer lines.deinit(gpa);
    for (0..words.len()) |i| {
        const e = words.at(@intCast(i));
        const swapped = if (std.mem.eql(u8, e.id_text, "kitchen_1985.letter")) "{1:Vieste de tão longe.|Vieste.} O último autocarro sai às {0}." else e.template;
        try lines.append(gpa, .{ .id = try strings.lineId(e.id_text), .id_text = e.id_text, .template = swapped });
    }
    const pt_bytes = try strings.write(gpa, lines.items, "pt-PT", story.hash());
    defer gpa.free(pt_bytes);
    const pt: strings.Strings = try .init(pt_bytes, .{});
    try strings.check(&story, &pt);
    // One that drops a line, or breaks a slot, does not serve it.
    const broken = try strings.write(gpa, &.{.{ .id = try strings.lineId("kitchen_1985.letter"), .id_text = "kitchen_1985.letter", .template = "{1:Vieste.}" }}, "pt-PT", story.hash());
    defer gpa.free(broken);
    try expect.failure(error.WrongBranches, strings.check(&story, &(try strings.Strings.init(broken, .{}))));
    const dropped = try strings.write(gpa, lines.items[1..], "pt-PT", story.hash());
    defer gpa.free(dropped);
    try expect.failure(error.MissingLine, strings.check(&story, &(try strings.Strings.init(dropped, .{}))));
    // nor does one whose words for a speaker name a slot: nothing would fill it
    for (lines.items) |*l| {
        if (std.mem.eql(u8, l.id_text, "cast.dad.who")) l.template = "{0}";
    }
    const slotted = try strings.write(gpa, lines.items, "pt-PT", story.hash());
    defer gpa.free(slotted);
    try expect.failure(error.SlotOutOfRange, strings.check(&story, &(try strings.Strings.init(slotted, .{}))));
}

test "the story's facts make a store" {
    const gpa = std.testing.allocator;
    var built = try testing.kitchen(gpa);
    defer built.deinit(gpa);
    const story: Story = try .init(built.graph, .{});
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const schema = try story.schema(arena.allocator());
    var memory: facts.Memory = try .init(gpa, schema);
    defer memory.deinit();
    try memory.set(built.life, .{ .one_of = 1 });
    try std.testing.expectEqualStrings("go", schema.decl(built.life).items[memory.get(built.life).one_of]);
    try std.testing.expectEqualStrings(facts.reserved_scope, schema.scopes[story.reservedScope().raw()]);
}

test "a condition is typed for its place, and a mistyped one is never written" {
    const gpa = std.testing.allocator;
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const sides = try b.enumeration(&.{ "stay", "go" });
    const life = try b.fact(.{ .name = "life", .scope = try b.scope("life"), .kind = .one_of, .enumeration = sides });
    const visits = try b.visits("wake");
    const wake = try b.section(.{ .name = "wake", .visits = visits });
    const end = try b.node(.{ .step = .end });
    const zero = try b.int(0);
    // `{ seen(wake) }`: the visits above zero.
    const seen = try b.expr(&.{ .of(.fact, visits.raw()), .of(.int, zero), .of(.gt, 0) });
    b.enter(wake, try b.node(.{ .step = .{ .branch = .{ .cond = seen, .then = end, .otherwise = end } } }));
    const good = try b.bytes(gpa);
    gpa.free(good);
    const wrong = try b.expr(&.{ .of(.fact, life.raw()), .of(.int, zero), .of(.gt, 0) });
    _ = try b.node(.{ .step = .{ .branch = .{ .cond = wrong, .then = end, .otherwise = end } } });
    try expect.failure(error.BadExpression, b.bytes(gpa));
    try expect.failure(error.ReservedScope, b.scope(facts.reserved_scope));
}

test "a name longer than a save holds is refused, whatever it names" {
    const gpa = std.testing.allocator;
    const Of = enum { section, candidate, thing, kind, speaker, tag };
    for (std.enums.values(Of)) |of| for ([_]usize{ facts.max_name, facts.max_name + 1 }) |len| {
        var b: Builder = try .init(gpa);
        defer b.deinit();
        const end = try b.node(.{ .step = .end });
        const tags = try b.tagList(&.{.{ .key = "sad" }});
        const night = try b.section(.{ .name = "night", .kind = .pool, .tags = tags, .visits = try b.visits("night") });
        try b.candidate(night, .{ .name = "one", .entry = end, .visits = try b.visits("night.one"), .seen = try b.state("night.one") });
        _ = try b.thing(try b.refKind("person"), "ada");
        _ = try b.castMember(.{ .name = "ada", .display = try b.line("cast.ada", "Ada") });
        // words may be as long as they are; a name of as many bytes is not
        const words: [facts.max_name + 1]u8 = @splat('n');
        const at = try b.literal(words[0..len]);
        const long = b.literals.items[at];
        switch (of) {
            .section => b.sections.items[0].name = long,
            .candidate => b.candidates.items[0].name = long,
            .thing => b.things.items[0].id = long,
            .kind => b.kinds.items[0] = long,
            .speaker => b.cast.items[0].name = long,
            .tag => b.tags.items[0].key = long,
        }
        if (len > facts.max_name) {
            try expect.failure(error.BadName, b.bytes(gpa));
        } else gpa.free(try b.bytes(gpa));
    };
}

test "damaged bytes are refused" {
    const gpa = std.testing.allocator;
    var built = try testing.kitchen(gpa);
    defer built.deinit(gpa);
    const bytes = try gpa.dupe(u8, built.graph);
    defer gpa.free(bytes);
    try expect.failure(error.LengthMismatch, Story.init(bytes[0 .. bytes.len - 8], .{}));
    try expect.failure(error.TooShort, Story.init(bytes[0..16], .{}));
    bytes[bytes.len - 1] ^= 0xff;
    try expect.failure(error.BadHash, Story.init(bytes, .{}));
    bytes[bytes.len - 1] ^= 0xff;
    // A jump to a section past the table, unseen by a reader that skips the hash.
    const story: Story = try .init(bytes, .{});
    const nodes = story.g.dirs[@backingInt(format.Table.nodes)];
    for (0..nodes.count) |i| {
        const at = nodes.offset + i * nodes.stride;
        const n = std.mem.bytesToValue(format.Node, bytes[at..][0..@sizeOf(format.Node)]);
        if (n.kind != @backingInt(format.NodeKind.jump)) continue;
        std.mem.writeInt(u32, bytes[at + @offsetOf(format.Node, "a") ..][0..4], 99, .little);
    }
    try expect.failure(error.OutOfRange, Story.init(bytes, .{ .verify_hash = false }));
    bytes[0] = 'X';
    try expect.failure(error.BadMagic, Story.init(bytes, .{ .verify_hash = false }));
}

// Patches a built story at places the fuzzer picks, then reads it: a story
// that passes must be safe to walk end to end.
test "any damage to a story is refused or read safely, never crash" {
    const shakedown = @import("shakedown");
    try shakedown.check(std.testing.allocator, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            const gpa = std.testing.allocator;
            var built = try testing.kitchen(gpa);
            defer built.deinit(gpa);
            const bytes = built.graph;
            while (shakedown.gen.boolean(case.source)) {
                const at = shakedown.gen.intRange(case.source, usize, 0, bytes.len - 1);
                bytes[at] = shakedown.gen.int(case.source, u8);
            }
            const story = Story.init(bytes, .{ .verify_hash = false }) catch return;
            walk(&story);
            const words = strings.Strings.init(built.strings, .{}) catch return;
            strings.check(&story, &words) catch return;
        }
    }.one, .{});
}

test "any bytes are a string table or refused, never crash" {
    const shakedown = @import("shakedown");
    try shakedown.check(std.testing.allocator, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            const gpa = std.testing.allocator;
            var built = try testing.kitchen(gpa);
            defer built.deinit(gpa);
            const bytes = built.strings;
            while (shakedown.gen.boolean(case.source)) {
                const at = shakedown.gen.intRange(case.source, usize, 0, bytes.len - 1);
                bytes[at] = shakedown.gen.int(case.source, u8);
            }
            const words = strings.Strings.init(bytes, .{ .verify_hash = false }) catch return;
            for (0..words.len()) |i| _ = words.at(@intCast(i));
        }
    }.one, .{});
}

// Reads every record the way an executor and a tool would.
fn walk(story: *const Story) void {
    for (0..story.len(.sections)) |i| _ = story.section(.fromRaw(@intCast(i)));
    for (0..story.len(.candidates)) |i| _ = story.candidate(@intCast(i));
    for (0..story.len(.nodes)) |i| _ = story.node(.fromRaw(@intCast(i)));
    for (0..story.len(.choices)) |i| _ = story.choice(@intCast(i));
    for (0..story.len(.texts)) |i| _ = story.text(.fromRaw(@intCast(i)));
    for (0..story.len(.slots)) |i| _ = story.slot(@intCast(i));
    for (0..story.len(.effects)) |i| _ = story.effect(@intCast(i));
    for (0..story.len(.facts)) |i| _ = story.fact(.fromRaw(@intCast(i)));
    for (0..story.len(.cast)) |i| _ = story.castMember(.fromRaw(@intCast(i)));
    for (0..story.len(.externs)) |i| _ = story.externFn(.fromRaw(@intCast(i)));
    for (0..story.len(.tags)) |i| _ = story.tag(@intCast(i));
    for (0..story.len(.tag_values)) |i| _ = story.tagValue(@intCast(i));
    for (0..story.len(.params)) |i| _ = story.param(@intCast(i));
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const schema = story.schema(arena.allocator()) catch return;
    var memory = facts.Memory.init(std.testing.allocator, schema) catch return;
    memory.deinit();
}

test "a story carries stamps, builtins and the blocks its packages own" {
    const gpa = std.testing.allocator;
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const life = try b.scope("life");
    const item_kind = try b.refKind("item_kind");
    const count = try b.externFn("count", &.{.{ .kind = .ref, .ref_kind = item_kind }}, .{ .kind = .int }, false);
    try b.stamp(count, "stock", 0b1);
    const day = try b.fact(.{ .name = "day", .scope = life, .kind = .int, .role = .clock });
    const since = try b.builtinCall("quest", "since", &.{ 7, day.raw() }, .int, null);
    const quest = try b.section(.{ .name = "pelts", .kind = .other, .kind_name = "quest", .visits = try b.visits("pelts") });
    const when = try b.expr(&.{ .of(.builtin, since), .of(.int, try b.int(3)), .of(.gt, 0) });
    b.enter(quest, try b.node(.{ .step = .{ .branch = .{ .cond = when, .then = null, .otherwise = null } } }));
    try b.block("cairn", 1, "stages");
    try expect.failure(error.DuplicateBlock, b.block("cairn", 2, "again"));
    try expect.failure(error.BadKind, b.fact(.{ .name = "dawn", .scope = life, .kind = .boolean, .role = .clock }));
    const graph = try b.bytes(gpa);
    defer gpa.free(graph);
    const story: Story = try .init(graph, .{});
    const x = story.externFn(count);
    try std.testing.expectEqualStrings("stock", x.stamp.?.family);
    try expect.equal(@as(u32, 1), x.stamp.?.keys);
    try expect.equal(facts.Role.clock, story.fact(day).role);
    const call = story.builtin(since);
    try std.testing.expectEqualStrings("since", call.name);
    try expect.equal(@as(u32, 7), story.builtinArg(call.args.start));
    const block = story.block("cairn").?;
    try expect.equal(@as(u32, 1), block.version);
    try std.testing.expectEqualStrings("stages", block.bytes);
    try std.testing.expect(story.block("delta") == null);
    // a range a package's block names is checked as a condition before it is used
    var conditions = story.conditions();
    try conditions.check(when);
    try expect.failure(error.BadExpression, conditions.check(.{ .start = when.start, .len = 2 }));
    try expect.failure(error.OutOfRange, conditions.check(.{ .start = when.start, .len = 99 }));
}

test "a part reads back as part of its section, and a part of a part is refused" {
    const gpa = std.testing.allocator;
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const talk = try b.section(.{ .name = "talk", .visits = try b.visits("talk") });
    const ask = try b.section(.{ .name = "talk.ask", .visits = try b.visits("talk.ask"), .part_of = talk });
    const end = try b.node(.{ .step = .end });
    b.enter(talk, try b.node(.{ .step = .{ .jump = ask } }));
    b.enter(ask, end);
    const graph = try b.bytes(gpa);
    defer gpa.free(graph);
    const story: Story = try .init(graph, .{});
    try std.testing.expect(story.section(ask).part_of.?.eql(talk));
    try std.testing.expect(story.section(talk).part_of == null);
    // a part's own part: a part is of a section that is no part
    const deeper = try b.section(.{ .name = "talk.ask.again", .visits = try b.visits("talk.ask.again"), .part_of = ask });
    b.enter(deeper, end);
    try expect.failure(error.BadNode, b.bytes(gpa));
}

test "a line of many words is one text's, and a short one may be many's" {
    const gpa = std.testing.allocator;
    for ([_]usize{ format.max_shared, format.max_shared + 1 }) |len| {
        var b: Builder = try .init(gpa);
        defer b.deinit();
        const words: [format.max_shared + 1]u8 = @splat('a');
        const line = try b.line("talk.a", words[0..len]);
        const talk = try b.section(.{ .name = "talk", .visits = try b.visits("talk") });
        var next: ?model.NodeId = null;
        for (0..4) |_| next = try b.node(.{ .step = .{ .line = .{ .text = try b.text(line, &.{}), .next = next } } });
        b.enter(talk, next.?);
        const graph = try b.bytes(gpa);
        defer gpa.free(graph);
        const table = try b.stringBytes(gpa, "en", 0);
        defer gpa.free(table);
        const story: Story = try .init(graph, .{});
        const strings_: strings.Strings = try .init(table, .{});
        if (len > format.max_shared) {
            try expect.failure(error.BadTemplate, strings.check(&story, &strings_));
        } else try strings.check(&story, &strings_);
    }
}

test "a pool that gives more at once than a story holds is refused, built or read" {
    const gpa = std.testing.allocator;
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const visits = try b.visits("barks");
    try expect.failure(error.PickTooLarge, b.section(.{ .name = "barks", .kind = .pool, .pick = 9, .visits = visits }));
    const barks = try b.section(.{ .name = "barks", .kind = .pool, .pick = 8, .visits = visits });
    try b.candidate(barks, .{ .name = "one", .entry = try b.node(.{ .step = .end }), .visits = try b.visits("barks.one"), .seen = try b.state("barks.one") });
    gpa.free(try b.bytes(gpa));
    b.sections.items[barks.raw()].pick = 9;
    try expect.failure(error.PickTooLarge, b.bytes(gpa));
}

test "a long condition is one step's, a candidate one section's, and the blocks a story carries are counted" {
    const gpa = std.testing.allocator;
    // `true and true and …`, as long as a shared one may be, then longer
    for ([_]usize{ 31, 32 }) |links| {
        var b: Builder = try .init(gpa);
        defer b.deinit();
        var terms: std.ArrayList(format.Term) = .empty;
        defer terms.deinit(gpa);
        try terms.append(gpa, .of(.true, 0));
        for (0..links) |_| try terms.appendSlice(gpa, &.{ .of(.true, 0), .of(.@"and", 0) });
        const when = try b.expr(terms.items);
        const talk = try b.section(.{ .name = "talk", .visits = try b.visits("talk") });
        const last = try b.node(.{ .step = .{ .branch = .{ .cond = when, .then = null, .otherwise = null } } });
        b.enter(talk, last);
        const graph = try b.bytes(gpa);
        defer gpa.free(graph);
        const story: Story = try .init(graph, .{});
        b.enter(talk, try b.node(.{ .step = .{ .branch = .{ .cond = when, .then = last, .otherwise = null } } }));
        // and so for the conditions a package's block names, one after another
        var conditions = story.conditions();
        try conditions.check(when);
        if (when.len > format.max_shared) {
            try expect.failure(error.BadExpression, b.bytes(gpa));
            try expect.failure(error.BadExpression, conditions.check(when));
        } else {
            gpa.free(try b.bytes(gpa));
            try conditions.check(when);
        }
    }

    var b: Builder = try .init(gpa);
    defer b.deinit();
    const end = try b.node(.{ .step = .end });
    const visits = try b.visits("one");
    const seen = try b.state("one");
    for ([_][]const u8{ "barks", "sighs" }) |pool| {
        const p = try b.section(.{ .name = pool, .kind = .pool, .visits = visits });
        try b.candidate(p, .{ .name = "one", .entry = end, .visits = visits, .seen = seen });
    }
    gpa.free(try b.bytes(gpa));
    for (b.sections.items) |*s| s.candidates = .{ .start = 0, .len = 2 };
    try expect.failure(error.OutOfRange, b.bytes(gpa));

    var name: [8]u8 = undefined;
    for (0..format.max_blocks) |i| try b.block(try std.mem.print(&name, "k{d}", .{i}), 1, "");
    try expect.failure(error.TooManyBlocks, b.block("more", 1, ""));
}

test "an outcome is kept in a fact with one value: a call whose result is kept per thing is refused" {
    const gpa = std.testing.allocator;
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const life = try b.scope("life");
    const agreed = try b.fact(.{ .name = "agreed", .scope = life, .kind = .boolean });
    const each = try b.fact(.{ .name = "each", .scope = life, .kind = .boolean, .key = .{ .ref = try b.refKind("person") } });
    const persuade = try b.externFn("persuade", &.{}, .{ .kind = .boolean }, true);
    _ = try b.effectList(&.{.{ .call = .{ .action = persuade, .args = .empty, .result = agreed } }});
    const good = try b.bytes(gpa);
    gpa.free(good);
    _ = try b.effectList(&.{.{ .call = .{ .action = persuade, .args = .empty, .result = each } }});
    try expect.failure(error.BadKind, b.bytes(gpa));
}

test "a gender is asked of a member of the cast by an int written as it is, or of a thing" {
    const gpa = std.testing.allocator;
    const Case = enum { member, past_the_cast, below_it, a_fact, a_thing };
    for (std.enums.values(Case)) |case| {
        var b: Builder = try .init(gpa);
        defer b.deinit();
        const life = try b.scope("life");
        const n = try b.fact(.{ .name = "n", .scope = life, .kind = .int });
        const who = try b.fact(.{ .name = "who", .scope = life, .kind = .ref, .ref_kind = try b.refKind("person") });
        _ = try b.castMember(.{ .name = "ada", .display = try b.line("cast.ada", "Ada") });
        const asked: format.Term = switch (case) {
            .member => .of(.int, try b.int(0)),
            .past_the_cast => .of(.int, try b.int(1)),
            .below_it => .of(.int, try b.int(-1)),
            .a_fact => .of(.fact, n.raw()),
            .a_thing => .of(.fact, who.raw()),
        };
        _ = try b.text(try b.line("a.friend", "{0:feminine: Amiga|other: Amigo}"), &.{.{ .kind = .gender, .expr = try b.expr(&.{asked}) }});
        switch (case) {
            .member, .a_thing => gpa.free(try b.bytes(gpa)),
            .past_the_cast, .below_it, .a_fact => try expect.failure(error.BadExpression, b.bytes(gpa)),
        }
    }
}
