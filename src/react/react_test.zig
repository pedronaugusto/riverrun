//! The react layer on stories built by hand: a rule fires when its condition
//! becomes true and not while it stays true; a section fires its first such
//! rule; a clock wakes only what is due; a stamp wakes only the conditions
//! filed under its keys; a budget changes when, never what; what a rule held
//! survives a new watch over the same facts; each of the watches over one
//! store sees a moment once; rules that keep firing each other end in a named
//! error.

const std = @import("std");
const expect = @import("shakedown").expect;
const facts = @import("../facts.zig");
const story = @import("../story.zig");
const run = @import("../run.zig");
const Rules = @import("Rules.zig");
const Watch = @import("Watch.zig");
const testing = @import("../run/testing.zig");

const gpa = std.testing.allocator;
const Term = story.Term;
const Builder = story.Builder;

const Fixture = struct {
    built: testing.Built,
    story: story.Story,
    arena: std.heap.ArenaAllocator,
    memory: facts.Memory,
    host: run.Host,
    owners: [facts.max_scopes]u64 = @splat(0),

    fn init(f: *Fixture, built: testing.Built) !void {
        f.* = .{ .built = built, .story = try .init(built.graph, .{}), .arena = .init(gpa), .memory = undefined, .host = .none };
        f.memory = try .init(gpa, try f.story.schema(f.arena.allocator()));
    }

    fn deinit(f: *Fixture) void {
        f.memory.deinit();
        f.host.deinit();
        f.arena.deinit();
        f.built.deinit(gpa);
    }

    fn rules(f: *Fixture, options: run.Options) !Rules {
        _ = options;
        return .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{});
    }

    fn fact(f: *const Fixture, name: []const u8) facts.FactId {
        return f.story.factNamed(name).?;
    }

    fn apply(f: *Fixture, fired: []const Rules.Fired) !void {
        for (fired) |r| for (r.effects) |e| {
            _ = try facts.apply(f.memory.store(), e);
        };
    }
};

// A rules section and its rules, each a condition and one effect, in the order given.
fn rulesSection(b: *Builder, name: []const u8, list: []const struct { name: []const u8, when: []const Term, effect: story.Effect }) !void {
    const s = try b.section(.{ .name = name, .kind = .rules, .visits = try b.visits(name) });
    for (list) |r| {
        var buf: [64]u8 = undefined;
        const full = try std.mem.print(&buf, "{s}.{s}", .{ name, r.name });
        const entry = try b.node(.{ .step = .{ .effects = .{ .effects = try b.effectList(&.{r.effect}) } } });
        try b.candidate(s, .{ .name = r.name, .when = try b.expr(r.when), .entry = entry, .visits = try b.visits(full), .seen = try b.state(try b.arena.allocator().print("rule.{s}", .{full})) });
    }
}

test "a rule fires when its condition becomes true, and a section fires its first such rule" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const pulled = try b.fact(.{ .name = "pulled", .scope = world, .kind = .boolean, .role = .game });
    const lever = try b.fact(.{ .name = "lever", .scope = world, .kind = .int });
    try rulesSection(&b, "puzzle", &.{
        .{ .name = "first", .when = &.{.of(.fact, pulled.raw())}, .effect = .{ .change = .{ .fact = lever, .by = try b.expr(&.{.of(.int, try b.int(1))}) } } },
        .{ .name = "also", .when = &.{.of(.fact, pulled.raw())}, .effect = .{ .change = .{ .fact = lever, .by = try b.expr(&.{.of(.int, try b.int(100))}) } } },
    });
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var r = try f.rules(.{});
    defer r.deinit();
    try expect.equal(@as(usize, 0), (try r.step()).len);
    try f.memory.set(f.fact("pulled"), .{ .boolean = true });
    const fired = try r.step();
    try expect.equal(@as(usize, 1), fired.len);
    try std.testing.expectEqualStrings("first", fired[0].name);
    try f.apply(fired);
    // still true: it does not fire again, and the rule that became true with it waits to become true again
    try expect.equal(@as(usize, 0), (try r.step()).len);
    try f.memory.set(f.fact("pulled"), .{ .boolean = false });
    try expect.equal(@as(usize, 0), (try r.step()).len);
    try f.memory.set(f.fact("pulled"), .{ .boolean = true });
    try f.apply(try r.step());
    try expect.equal(@as(i64, 2), f.memory.get(f.fact("lever")).int);
}

test "a clock wakes only what is due: honor drifts back a point every ten seconds it is left alone" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const seconds = try b.fact(.{ .name = "seconds", .scope = world, .kind = .int, .role = .clock });
    const honor = try b.fact(.{ .name = "honor", .scope = world, .kind = .int });
    const since = try b.sinceChanged(honor, seconds);
    try rulesSection(&b, "honor", &.{.{
        .name = "drift",
        .when = &.{ .of(.since_changed, since), .of(.int, try b.int(10)), .of(.ge, 0), .of(.fact, honor.raw()), .of(.int, try b.int(0)), .of(.gt, 0), .of(.@"and", 0) },
        .effect = .{ .change = .{ .fact = honor, .by = try b.expr(&.{.of(.int, try b.int(-1))}) } },
    }});
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    try f.memory.set(f.fact("honor"), .{ .int = 3 });
    var r = try f.rules(.{});
    defer r.deinit();
    try f.apply(try r.step());
    var evaluated: usize = 0;
    var t: i64 = 0;
    while (t < 40) : (t += 1) {
        try f.memory.set(f.fact("seconds"), .{ .int = t });
        const fired = try r.step();
        evaluated += r.watch.evaluated.items.len;
        try f.apply(fired);
    }
    // ten seconds after each change: at 10, 20 and 30, then honor is 0 and it rests
    try expect.equal(@as(i64, 0), f.memory.get(f.fact("honor")).int);
    try expect.equal(@as(i64, 3), f.memory.get(f.story.candidate(f.story.section(f.story.sectionNamed("honor").?).candidates.start).visits).int);
    // the clock ticked 40 times and the rule was evaluated only where it could flip, or where honor changed
    try std.testing.expect(evaluated <= 8);
}

test "a budget changes when a condition is evaluated, never what fires" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const go = try b.fact(.{ .name = "go", .scope = world, .kind = .boolean, .role = .game });
    const n = try b.fact(.{ .name = "n", .scope = world, .kind = .int });
    for ([_][]const u8{ "a", "b", "c" }) |name| {
        try rulesSection(&b, name, &.{.{ .name = "r", .when = &.{.of(.fact, go.raw())}, .effect = .{ .change = .{ .fact = n, .by = try b.expr(&.{.of(.int, try b.int(1))}) } } }});
    }
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var r = try Rules.init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{ .budget = 1 });
    defer r.deinit();
    for (0..3) |_| try f.apply(try r.step());
    try f.memory.set(f.fact("go"), .{ .boolean = true });
    var steps: usize = 0;
    while (f.memory.get(f.fact("n")).int < 3) : (steps += 1) {
        if (steps == 10) return error.TestBudgetNeverFinished;
        try f.apply(try r.step());
    }
    try expect.equal(@as(usize, 3), steps);
    try expect.equal(@as(usize, 0), (try r.step()).len);
}

test "a budget never splits a section: its first rule that became true fires, and the others wait" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const pulled = try b.fact(.{ .name = "pulled", .scope = world, .kind = .boolean, .role = .game });
    const lever = try b.fact(.{ .name = "lever", .scope = world, .kind = .int });
    for ([_][]const u8{ "puzzle", "echo" }) |name| try rulesSection(&b, name, &.{
        .{ .name = "first", .when = &.{.of(.fact, pulled.raw())}, .effect = .{ .change = .{ .fact = lever, .by = try b.expr(&.{.of(.int, try b.int(1))}) } } },
        .{ .name = "also", .when = &.{.of(.fact, pulled.raw())}, .effect = .{ .change = .{ .fact = lever, .by = try b.expr(&.{.of(.int, try b.int(100))}) } } },
        .{ .name = "last", .when = &.{.of(.fact, pulled.raw())}, .effect = .{ .change = .{ .fact = lever, .by = try b.expr(&.{.of(.int, try b.int(100))}) } } },
    });
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    for ([_]u32{ 1, 2, 4 }) |budget| {
        try f.memory.set(f.fact("pulled"), .{ .boolean = false });
        try f.memory.set(f.fact("lever"), .{ .int = 0 });
        var r = try Rules.init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{ .budget = budget });
        defer r.deinit();
        for (0..6) |_| try expect.equal(@as(usize, 0), (try r.step()).len);
        try f.memory.set(f.fact("pulled"), .{ .boolean = true });
        for (0..6) |_| try f.apply(try r.step());
        // one of each section
        try expect.equal(@as(i64, 2), f.memory.get(f.fact("lever")).int);
    }
}

test "rules settle once none is left to evaluate, whatever the budget" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const x = try b.fact(.{ .name = "x", .scope = world, .kind = .int, .role = .game });
    const n = try b.fact(.{ .name = "n", .scope = world, .kind = .int });
    // the first never holds here; the seventy after it each fire once, one a step
    const above = try b.int(5);
    try rulesSection(&b, "none", &.{.{ .name = "r", .when = &.{ .of(.fact, x.raw()), .of(.int, above), .of(.gt, 0) }, .effect = .{ .change = .{ .fact = n, .by = try b.expr(&.{.of(.int, try b.int(1000))}) } } }});
    for (0..70) |k| {
        var name: [8]u8 = undefined;
        try rulesSection(&b, try std.mem.print(&name, "s{d}", .{k}), &.{.{ .name = "r", .when = &.{ .of(.fact, x.raw()), .of(.int, try b.int(0)), .of(.gt, 0) }, .effect = .{ .change = .{ .fact = n, .by = try b.expr(&.{.of(.int, try b.int(1))}) } } }});
    }
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var r = try Rules.init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{ .budget = 1 });
    defer r.deinit();
    try expect.equal(@as(u32, 0), try r.settle(&f, Fixture.apply));
    try f.memory.set(f.fact("x"), .{ .int = 1 });
    _ = try r.settle(&f, Fixture.apply);
    try expect.equal(@as(i64, 70), f.memory.get(f.fact("n")).int);
    try expect.equal(@as(usize, 0), (try r.step()).len);
}

test "what a rule held is kept in the facts, so a new watch fires nothing twice" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const met = try b.fact(.{ .name = "met", .scope = world, .kind = .boolean, .role = .game });
    const times = try b.fact(.{ .name = "times", .scope = world, .kind = .int });
    try rulesSection(&b, "greet", &.{.{ .name = "hello", .when = &.{.of(.fact, met.raw())}, .effect = .{ .change = .{ .fact = times, .by = try b.expr(&.{.of(.int, try b.int(1))}) } } }});
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    try f.memory.set(f.fact("met"), .{ .boolean = true });
    {
        var r = try f.rules(.{});
        defer r.deinit();
        try f.apply(try r.step());
    }
    var again = try f.rules(.{});
    defer again.deinit();
    try expect.equal(@as(usize, 0), (try again.step()).len);
    try expect.equal(@as(i64, 1), f.memory.get(f.fact("times")).int);
}

test "rules that keep firing each other end in a named error" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const on = try b.fact(.{ .name = "on", .scope = world, .kind = .boolean });
    try rulesSection(&b, "up", &.{.{ .name = "r", .when = &.{ .of(.fact, on.raw()), .of(.not, 0) }, .effect = .{ .set = .{ .fact = on, .value = try b.expr(&.{.of(.true, 0)}) } } }});
    try rulesSection(&b, "down", &.{.{ .name = "r", .when = &.{.of(.fact, on.raw())}, .effect = .{ .set = .{ .fact = on, .value = try b.expr(&.{.of(.false, 0)}) } } }});
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var r = try f.rules(.{});
    defer r.deinit();
    try expect.failure(error.NoFixedPoint, r.settle(&f, Fixture.apply));
}

const Stock = struct {
    pelts: i64 = 0,
    fn count(s: *Stock, _: run.Context, kind: i64) i64 {
        return if (kind == 3) s.pelts else 0;
    }
};

test "a stamp wakes only the conditions filed under its keys" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const ten = try b.fact(.{ .name = "ten", .scope = world, .kind = .boolean });
    const count = try b.externFn("count", &.{.{ .kind = .int }}, .{ .kind = .int }, false);
    try b.stamp(count, "stock", 1);
    try rulesSection(&b, "pelts", &.{.{
        .name = "gathered",
        .when = &.{ .of(.int, try b.int(3)), .of(.query, count.raw()), .of(.int, try b.int(10)), .of(.ge, 0) },
        .effect = .{ .set = .{ .fact = ten, .value = try b.expr(&.{.of(.true, 0)}) } },
    }});
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var stock: Stock = .{};
    f.host = try .bind(gpa, &f.story, &stock, .{ .count = Stock.count }, null);
    var r = try f.rules(.{});
    defer r.deinit();
    _ = try r.step();
    stock.pelts = 10;
    // another kind's stock moved: nothing is evaluated
    try r.watch.bump("stock", &.{.{ .int = 4 }});
    _ = try r.step();
    try expect.equal(@as(usize, 0), r.watch.evaluated.items.len);
    try r.watch.bump("stock", &.{.{ .int = 3 }});
    try f.apply(try r.step());
    try std.testing.expect(f.memory.get(f.fact("ten")).boolean);
}

test "a condition watched for a thing, with its roles, wakes for that thing's keys alone" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const bounty = try b.refKind("bounty");
    const person = try b.refKind("person");
    const alive = try b.fact(.{ .name = "alive", .scope = world, .kind = .boolean, .key = .{ .ref = person } });
    const asked = try b.fact(.{ .name = "bounty.asked", .scope = world, .kind = .boolean, .key = .{ .ref = bounty } });
    const giver = try b.fact(.{ .name = "bounty.giver", .scope = world, .kind = .ref, .ref_kind = person, .role = .game, .key = .{ .ref = bounty } });
    // `asked and not alive(giver)`, in a quest kept per bounty
    const when = try b.expr(&.{ .of(.this, bounty.raw()), .of(.keyed, asked.raw()), .of(.role, giver.raw()), .of(.keyed, alive.raw()), .of(.not, 0), .of(.@"and", 0) });
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var w: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{});
    defer w.deinit();
    const first = try w.add(when, 1, .{ .this = 7, .roles = &.{.{ .fact = giver, .value = .{ .ref = 41 } }} });
    _ = try w.add(when, 2, .{ .this = 8, .roles = &.{.{ .fact = giver, .value = .{ .ref = 42 } }} });
    try expect.equal(@as(usize, 2), (try w.step()).len);
    // the first bounty's giver dies, and another bounty is asked: each wakes its own condition
    try f.memory.setKey(alive, 41, .{ .boolean = false });
    try f.memory.setKey(asked, 7, .{ .boolean = true });
    const after = try w.step();
    try expect.equal(@as(usize, 1), after.len);
    try expect.equal(@as(u32, 1), after[0].user);
    try std.testing.expect(after[0].holds);
    try f.memory.setKey(alive, 99, .{ .boolean = true });
    try expect.equal(@as(usize, 0), (try w.step()).len);
    // removed, it is never evaluated, and its id is the next condition's
    try w.remove(first);
    try f.memory.setKey(asked, 7, .{ .boolean = false });
    try expect.equal(@as(usize, 0), (try w.step()).len);
    try expect.equal(first, try w.add(when, 3, .{ .this = 7, .roles = &.{.{ .fact = giver, .value = .{ .ref = 41 } }} }));
    const again = try w.step();
    try expect.equal(@as(usize, 1), again.len);
    try expect.equal(@as(u32, 3), again[0].user);
}

test "a builtin that moves with a clock waits in the clock's heap" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const day = try b.fact(.{ .name = "day", .scope = world, .kind = .int, .role = .clock });
    const since = try b.builtinCall("quest", "since", &.{ 0, day.raw() }, .int, day);
    const when = try b.expr(&.{ .of(.builtin, since), .of(.int, try b.int(3)), .of(.gt, 0) });
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    // the package's answer: days since the second
    const Since = struct {
        fn call(user: ?*anyopaque, s: *const story.Story, _: u32, _: run.Context) error{BuiltinFailed}!facts.Value {
            const m: *facts.Memory = @ptrCast(@alignCast(user)); // safe: the test's own store
            return .{ .int = m.get(s.factNamed("day").?).int - 2 };
        }
    };
    var w: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{ .builtins = .{ .user = &f.memory, .call = Since.call } });
    defer w.deinit();
    try f.memory.set(day, .{ .int = 2 });
    _ = try w.add(when, 0, .{});
    try std.testing.expect(!(try w.step())[0].holds);
    var evaluated: usize = 0;
    var t: i64 = 3;
    while (t <= 4) : (t += 1) {
        try f.memory.set(day, .{ .int = t });
        evaluated += (try w.step()).len;
    }
    // nothing is evaluated until the clock comes near the number it is compared with
    try expect.equal(@as(usize, 0), evaluated);
    try f.memory.set(day, .{ .int = 6 });
    const due = try w.step();
    try expect.equal(@as(usize, 1), due.len);
    try std.testing.expect(due[0].holds);
}

test "what changed is read from the store's log, or from every stamp once the log is left behind" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const lit = try b.fact(.{ .name = "lit", .scope = world, .kind = .boolean });
    const noise = try b.fact(.{ .name = "noise", .scope = world, .kind = .int });
    const when = try b.expr(&.{.of(.fact, lit.raw())});
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var w: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{});
    defer w.deinit();
    _ = try w.add(when, 0, .{});
    _ = try w.step();
    for ([_]usize{ 10, facts.log_size }) |n| {
        // many marks of what nothing reads, and one of what the condition reads, among them
        for (0..n) |k| try f.memory.set(noise, .{ .int = @intCast(k + 1) }); // safe: a small count
        try f.memory.set(lit, .{ .boolean = !f.memory.get(lit).boolean });
        const after = try w.step();
        try expect.equal(@as(usize, 1), after.len);
        try expect.equal(f.memory.get(lit).boolean, after[0].holds);
        try f.memory.set(noise, .{ .int = 0 });
        try expect.equal(@as(usize, 0), (try w.step()).len);
    }
}

test "conditions taken out of a list one by one leave the rest filed where they are" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const person = try b.refKind("person");
    const lit = try b.fact(.{ .name = "lit", .scope = world, .kind = .boolean });
    const seen = try b.fact(.{ .name = "seen", .scope = world, .kind = .boolean, .key = .{ .ref = person } });
    // `lit and seen(tom) and lit`: one fact read twice, and one key
    const when = try b.expr(&.{ .of(.fact, lit.raw()), .of(.thing, try b.thing(person, "tom")), .of(.keyed, seen.raw()), .of(.@"and", 0), .of(.fact, lit.raw()), .of(.@"and", 0) });
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    const Tom = struct {
        fn resolve(_: ?*anyopaque, _: []const u8, _: []const u8) ?u64 {
            return 7;
        }
    };
    try f.host.resolveStory(gpa, &f.story, .{ .user = null, .resolve = Tom.resolve }, null);
    var w: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{});
    defer w.deinit();
    var ids: [6]Watch.CondId = undefined;
    for (&ids, 0..) |*id, i| id.* = try w.add(when, @intCast(i), .{}); // safe: a few
    _ = try w.step();
    try w.remove(ids[1]);
    try w.remove(ids[4]);
    try w.remove(ids[0]);
    try f.memory.set(lit, .{ .boolean = true });
    var users: u32 = 0;
    for (try w.step()) |e| users |= @as(u32, 1) << @intCast(e.user); // safe: a few
    try expect.equal(@as(u32, 0b101100), users);
    try f.memory.setKey(seen, 7, .{ .boolean = true });
    try expect.equal(@as(usize, 3), (try w.step()).len);
    for ([_]usize{ 2, 3, 5 }) |i| try w.remove(ids[i]);
    try f.memory.set(lit, .{ .boolean = false });
    try f.memory.setKey(seen, 7, .{ .boolean = false });
    try expect.equal(@as(usize, 0), (try w.step()).len);
    // the ids are the next conditions', filed afresh
    _ = try w.add(when, 9, .{});
    try expect.equal(@as(u32, 9), (try w.step())[0].user);
}

test "a scope reset or restored wakes what reads one key of a fact kept per thing" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const person = try b.refKind("person");
    const seen = try b.fact(.{ .name = "seen", .scope = world, .kind = .boolean, .key = .{ .ref = person } });
    const when = try b.expr(&.{ .of(.this, person.raw()), .of(.keyed, seen.raw()) });
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var w: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{});
    defer w.deinit();
    _ = try w.add(when, 0, .{ .this = 7 });
    var saved: std.Io.Writer.Allocating = .init(gpa);
    defer saved.deinit();
    try facts.snapshot.write(&f.memory, &saved.writer, world, f.story.hash());
    try f.memory.setKey(seen, 7, .{ .boolean = true });
    try std.testing.expect((try w.step())[0].holds);
    f.memory.reset(world);
    const reset = try w.step();
    try expect.equal(@as(usize, 1), reset.len);
    try std.testing.expect(!reset[0].holds);
    try f.memory.setKey(seen, 7, .{ .boolean = true });
    try std.testing.expect((try w.step())[0].holds);
    // a save from before the key held anything
    _ = try facts.snapshot.read(&f.memory, f.arena.allocator(), world, f.story.hash(), saved.written());
    const restored = try w.step();
    try expect.equal(@as(usize, 1), restored.len);
    try std.testing.expect(!restored[0].holds);
}

test "since_changed goes on from where a save left it, restored under a live watch" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const seconds = try b.fact(.{ .name = "seconds", .scope = world, .kind = .int, .role = .clock });
    const honor = try b.fact(.{ .name = "honor", .scope = world, .kind = .int });
    const when = try b.expr(&.{ .of(.since_changed, try b.sinceChanged(honor, seconds)), .of(.int, try b.int(10)), .of(.ge, 0) });
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var w: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{});
    defer w.deinit();
    _ = try w.add(when, 0, .{});
    try f.memory.set(honor, .{ .int = 3 });
    try std.testing.expect(!(try w.step())[0].holds);
    // saved six seconds after honor changed
    try f.memory.set(seconds, .{ .int = 6 });
    _ = try w.step();
    var saved: [2]std.Io.Writer.Allocating = .{ .init(gpa), .init(gpa) };
    defer for (&saved) |*s| s.deinit();
    const scopes = [_]facts.ScopeId{ world, f.story.reservedScope() };
    for (scopes, &saved) |scope, *s| try facts.snapshot.write(&f.memory, &s.writer, scope, f.story.hash());
    try f.memory.set(seconds, .{ .int = 20 });
    try f.memory.set(honor, .{ .int = 1 });
    try std.testing.expect(!(try w.step())[0].holds);
    for (scopes, &saved) |scope, *s| _ = try facts.snapshot.read(&f.memory, f.arena.allocator(), scope, f.story.hash(), s.written());
    try std.testing.expect(!(try w.step())[0].holds);
    // four seconds on, ten have passed since it changed
    try f.memory.set(seconds, .{ .int = 9 });
    try expect.equal(@as(usize, 0), (try w.step()).len);
    try f.memory.set(seconds, .{ .int = 10 });
    try std.testing.expect((try w.step())[0].holds);
    // changed again, it counts from there; the story's own scope restored alone gives back when it last changed
    try f.memory.set(honor, .{ .int = 5 });
    try std.testing.expect(!(try w.step())[0].holds);
    _ = try facts.snapshot.read(&f.memory, f.arena.allocator(), scopes[1], f.story.hash(), saved[1].written());
    try std.testing.expect((try w.step())[0].holds);
}

test "a condition that reads one key, and asks one stamp, several times over is taken out whole" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const person = try b.refKind("person");
    const seen = try b.fact(.{ .name = "seen", .scope = world, .kind = .boolean, .key = .{ .ref = person } });
    const count = try b.externFn("count", &.{.{ .kind = .int }}, .{ .kind = .int }, false);
    try b.stamp(count, "stock", 1);
    const three = try b.int(3);
    const read = [_]Term{ .of(.this, person.raw()), .of(.keyed, seen.raw()) };
    const asked = [_]Term{ .of(.int, three), .of(.query, count.raw()), .of(.int, three), .of(.ge, 0) };
    const either = [_]Term{.of(.@"or", 0)};
    const once = try b.expr(&(read ++ asked ++ either));
    const thrice = try b.expr(&(read ++ read ++ either ++ read ++ either ++ asked ++ either ++ asked ++ either ++ asked ++ either));
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var stock: Stock = .{};
    f.host = try .bind(gpa, &f.story, &stock, .{ .count = Stock.count }, null);
    var w: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{});
    defer w.deinit();
    var ids: [4]Watch.CondId = undefined;
    for (&ids, [_]story.Range{ once, once, once, thrice }, 0..) |*id, when, i| id.* = try w.add(when, @intCast(i), .{ .this = 7 }); // safe: a few
    _ = try w.step();
    // each taken out moves the last of its lists into its place
    try w.remove(ids[2]);
    try w.remove(ids[0]);
    // the rest are filed where they were, by the key and by the stamp
    try f.memory.setKey(seen, 7, .{ .boolean = true });
    try expect.equal(@as(usize, 2), (try w.step()).len);
    try w.bump("stock", &.{.{ .int = 3 }});
    try expect.equal(@as(usize, 2), (try w.step()).len);
    try w.remove(ids[1]);
    try f.memory.setKey(seen, 7, .{ .boolean = false });
    try expect.equal(@as(usize, 1), (try w.step()).len);
    try w.remove(ids[3]);
    try f.memory.setKey(seen, 7, .{ .boolean = true });
    try expect.equal(@as(usize, 0), (try w.step()).len);
}

test "a comparison of two builtins that move with clocks wakes when either clock moves" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const day = try b.fact(.{ .name = "day", .scope = world, .kind = .int, .role = .clock });
    const hour = try b.fact(.{ .name = "hour", .scope = world, .kind = .int, .role = .clock });
    const hours = try b.builtinCall("quest", "since", &.{ 0, hour.raw() }, .int, hour);
    const days = try b.builtinCall("quest", "since", &.{ 1, day.raw() }, .int, day);
    const when = try b.expr(&.{ .of(.builtin, hours), .of(.builtin, days), .of(.ge, 0) });
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    // the package's answer: how far the builtin's own clock is
    const Since = struct {
        fn call(user: ?*anyopaque, s: *const story.Story, index: u32, _: run.Context) error{BuiltinFailed}!facts.Value {
            const m: *facts.Memory = @ptrCast(@alignCast(user)); // safe: the test's own store
            return m.get(s.builtin(index).clock.?);
        }
    };
    var w: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{ .builtins = .{ .user = &f.memory, .call = Since.call } });
    defer w.deinit();
    try f.memory.set(day, .{ .int = 5 });
    _ = try w.add(when, 0, .{});
    try std.testing.expect(!(try w.step())[0].holds);
    try f.memory.set(hour, .{ .int = 6 });
    try std.testing.expect((try w.step())[0].holds);
    try f.memory.set(day, .{ .int = 7 });
    try std.testing.expect(!(try w.step())[0].holds);
}

test "with a budget every marked condition is evaluated in its turn, and a moment is over once those that read it have seen it" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const hour = try b.fact(.{ .name = "hour", .scope = world, .kind = .int, .role = .game });
    const bell = try b.fact(.{ .name = "bell", .scope = world, .kind = .boolean, .role = .moment });
    const busy = try b.expr(&.{ .of(.fact, hour.raw()), .of(.int, try b.int(0)), .of(.gt, 0) });
    const rung = try b.expr(&.{.of(.happened, bell.raw())});
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var w: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{ .budget = 1 });
    defer w.deinit();
    // two conditions that something changes before every step, and one that reads the moment, added last
    _ = try w.add(busy, 0, .{});
    _ = try w.add(busy, 1, .{});
    _ = try w.add(rung, 2, .{});
    for (0..3) |_| _ = try w.step();
    try f.memory.set(bell, .{ .boolean = true });
    var order: [6]u32 = undefined;
    for (&order, 1..) |*user, t| {
        try f.memory.set(hour, .{ .int = @intCast(t) }); // safe: a few
        const evaluated = try w.step();
        try expect.equal(@as(usize, 1), evaluated.len);
        user.* = evaluated[0].user;
        // held until the condition that reads it was evaluated, though the others are marked still
        if (t < 3) try std.testing.expect(f.memory.get(bell).boolean);
        if (t == 3) {
            try std.testing.expect(evaluated[0].holds);
            try std.testing.expect(!f.memory.get(bell).boolean);
        }
    }
    try expect.equalSlices(u32, &.{ 0, 1, 2, 0, 1, 2 }, &order);
}

test "two watches over one store each see a moment once, whichever steps first and however often, and it is over once both have" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const bell = try b.fact(.{ .name = "bell", .scope = world, .kind = .boolean, .role = .moment });
    const rung = try b.expr(&.{.of(.happened, bell.raw())});
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    for ([_]bool{ false, true }) |reversed| {
        var one: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{});
        defer one.deinit();
        var other: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{});
        defer other.deinit();
        const first = if (reversed) &other else &one;
        const second = if (reversed) &one else &other;
        for ([_]*Watch{ first, second }) |w| {
            _ = try w.add(rung, 0, .{});
            try std.testing.expect(!(try w.step())[0].holds);
        }
        try f.memory.set(bell, .{ .boolean = true });
        const saw = try first.step();
        try expect.equal(@as(usize, 1), saw.len);
        try std.testing.expect(saw[0].holds);
        // held for the second, and over for the first: what read it falls, and what it watches from now on waits
        try std.testing.expect(f.memory.get(bell).boolean);
        try std.testing.expect(!first.view().get(bell).boolean);
        try std.testing.expect(second.view().get(bell).boolean);
        _ = try first.add(rung, 1, .{});
        const fell = try first.step();
        try expect.equal(@as(usize, 2), fell.len);
        for (fell) |e| try std.testing.expect(!e.holds);
        try expect.equal(@as(usize, 0), (try first.step()).len);
        try std.testing.expect(f.memory.get(bell).boolean);
        try std.testing.expect((try second.step())[0].holds);
        try std.testing.expect(!f.memory.get(bell).boolean);
        for ([_]*Watch{ first, second }) |w| for (try w.step()) |e| try std.testing.expect(!e.holds);
    }
}

test "a moment set again before every watch saw it is seen by those that had, and each sees what it holds then" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const noise = try b.fact(.{ .name = "noise", .scope = world, .kind = .int, .role = .moment });
    const loud = try b.expr(&.{ .of(.fact, noise.raw()), .of(.int, try b.int(5)), .of(.ge, 0) });
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var one: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{});
    defer one.deinit();
    var other: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{});
    defer other.deinit();
    _ = try one.add(loud, 0, .{});
    _ = try other.add(loud, 0, .{});
    try f.memory.set(noise, .{ .int = 3 });
    try std.testing.expect(!(try one.step())[0].holds);
    try f.memory.set(noise, .{ .int = 7 });
    try std.testing.expect((try other.step())[0].holds);
    // the first has seen the 3 alone
    try expect.equal(@as(i64, 7), f.memory.get(noise).int);
    try std.testing.expect((try one.step())[0].holds);
    try expect.equal(@as(i64, 0), f.memory.get(noise).int);
}

test "a moment waits for a watch made while it is on, and for none let go" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const bell = try b.fact(.{ .name = "bell", .scope = world, .kind = .boolean, .role = .moment });
    const rung = try b.expr(&.{.of(.happened, bell.raw())});
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var one: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{});
    defer one.deinit();
    _ = try one.add(rung, 0, .{});
    try f.memory.set(bell, .{ .boolean = true });
    {
        var late: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{});
        defer late.deinit();
        try std.testing.expect((try one.step())[0].holds);
        try std.testing.expect(f.memory.get(bell).boolean);
        _ = try late.add(rung, 0, .{});
        try std.testing.expect(late.view().get(bell).boolean);
    }
    // the late one never saw it, and is waited for no more
    try std.testing.expect(!(try one.step())[0].holds);
    try std.testing.expect(!f.memory.get(bell).boolean);
}

test "rules and a watch beside them each see a moment, whichever steps first" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const bell = try b.fact(.{ .name = "bell", .scope = world, .kind = .boolean, .role = .moment });
    const n = try b.fact(.{ .name = "n", .scope = world, .kind = .int });
    const rung = try b.expr(&.{.of(.happened, bell.raw())});
    try rulesSection(&b, "rung", &.{.{ .name = "r", .when = &.{.of(.happened, bell.raw())}, .effect = .{ .change = .{ .fact = n, .by = try b.expr(&.{.of(.int, try b.int(1))}) } } }});
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var r = try f.rules(.{});
    defer r.deinit();
    var w: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{});
    defer w.deinit();
    _ = try w.add(rung, 0, .{});
    for ([_]bool{ true, false }) |rules_first| {
        try f.memory.set(bell, .{ .boolean = true });
        if (rules_first) try expect.equal(@as(usize, 1), (try r.step()).len);
        try std.testing.expect((try w.step())[0].holds);
        if (!rules_first) try expect.equal(@as(usize, 1), (try r.step()).len);
        try std.testing.expect(!f.memory.get(bell).boolean);
        // what read it falls, and can rise at the next
        try expect.equal(@as(usize, 0), (try r.step()).len);
        for (try w.step()) |e| try std.testing.expect(!e.holds);
    }
}

test "a step says whether its budget left a condition, and none is left by a budget of as many as were marked" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const hour = try b.fact(.{ .name = "hour", .scope = world, .kind = .int, .role = .game });
    const ready = try b.externFn("ready", &.{}, .{ .kind = .boolean }, false);
    const busy = try b.expr(&.{ .of(.fact, hour.raw()), .of(.int, try b.int(0)), .of(.gt, 0) });
    const asks = try b.expr(&.{.of(.query, ready.raw())});
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var shaky: Shaky = .{};
    f.host = try .bind(gpa, &f.story, &shaky, .{ .ready = Shaky.ready }, null);
    var w: Watch = try .init(gpa, &f.story, f.memory.store(), &f.host, &f.owners, .{ .budget = 2 });
    defer w.deinit();
    _ = try w.add(busy, 0, .{});
    _ = try w.add(busy, 1, .{});
    // nothing was evaluated yet, so nothing was left
    try std.testing.expect(!w.more());
    // as many as are marked
    try expect.equal(@as(usize, 2), (try w.evaluate()).len);
    try std.testing.expect(!w.more());
    try w.finish();
    try std.testing.expect(!w.more());
    // none marked, whatever the budget
    for ([_]?u32{ 2, 0, null }) |budget| {
        w.options.budget = budget;
        try expect.equal(@as(usize, 0), (try w.evaluate()).len);
        try std.testing.expect(!w.more());
    }
    // one less, and the answer stands however the step ends
    try f.memory.set(hour, .{ .int = 1 });
    w.options.budget = 1;
    try expect.equal(@as(usize, 1), (try w.evaluate()).len);
    try std.testing.expect(w.more());
    try w.finish();
    try std.testing.expect(w.more());
    w.again();
    try std.testing.expect(w.more());
    // one that fails was not stopped by its budget
    _ = try w.add(asks, 2, .{});
    w.options.budget = 3;
    try expect.failure(error.QueryFailed, w.evaluate());
    try std.testing.expect(!w.more());
    try expect.equal(@as(usize, 3), (try w.evaluate()).len);
    try std.testing.expect(!w.more());
}

/// Fails the first time it is asked, then answers true.
const Shaky = struct {
    asked: usize = 0,

    fn ready(s: *Shaky, _: run.Context) error{NotYet}!bool {
        s.asked += 1;
        return if (s.asked == 1) error.NotYet else true;
    }
};

test "a round that fails loses nothing: the next fires every rule it would have" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const go = try b.fact(.{ .name = "go", .scope = world, .kind = .boolean, .role = .game });
    const bell = try b.fact(.{ .name = "bell", .scope = world, .kind = .boolean, .role = .moment });
    const big = try b.fact(.{ .name = "big", .scope = world, .kind = .int });
    const n = try b.fact(.{ .name = "n", .scope = world, .kind = .int });
    const ready = try b.externFn("ready", &.{}, .{ .kind = .boolean }, false);
    const one = try b.expr(&.{.of(.int, try b.int(1))});
    try rulesSection(&b, "rung", &.{.{ .name = "r", .when = &.{.of(.happened, bell.raw())}, .effect = .{ .change = .{ .fact = n, .by = one } } }});
    // a condition that fails once, and an effect that fails while `big` holds the most an int does
    try rulesSection(&b, "asks", &.{.{ .name = "r", .when = &.{ .of(.fact, go.raw()), .of(.query, ready.raw()), .of(.@"and", 0) }, .effect = .{ .change = .{ .fact = n, .by = one } } }});
    try rulesSection(&b, "grows", &.{.{ .name = "r", .when = &.{.of(.fact, go.raw())}, .effect = .{ .set = .{ .fact = n, .value = try b.expr(&.{ .of(.fact, big.raw()), .of(.int, try b.int(1)), .of(.add, 0) }) } } }});
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    var shaky: Shaky = .{ .asked = 1 };
    f.host = try .bind(gpa, &f.story, &shaky, .{ .ready = Shaky.ready }, null);
    var r = try f.rules(.{});
    defer r.deinit();
    _ = try r.step();
    shaky.asked = 0;
    try f.memory.set(go, .{ .boolean = true });
    try f.memory.set(bell, .{ .boolean = true });
    try f.memory.set(big, .{ .int = std.math.maxInt(i64) });
    try expect.failure(error.QueryFailed, r.step());
    try expect.failure(error.Overflow, r.step());
    // nothing was kept of either: no rule has fired, and the moment is held still
    for (f.story.section(f.story.sectionNamed("rung").?).candidates.start..f.story.len(.candidates)) |i| {
        try expect.equal(@as(i64, 0), f.memory.get(f.story.candidate(@intCast(i)).visits).int); // safe: a few
    }
    try std.testing.expect(f.memory.get(bell).boolean);
    try f.memory.set(big, .{ .int = 0 });
    try expect.equal(@as(usize, 3), (try r.step()).len);
    try std.testing.expect(!f.memory.get(bell).boolean);
    try expect.equal(@as(usize, 0), (try r.step()).len);
}

// A watch over `f`'s story, two conditions of `terms` added, each evaluated: whatever allocation fails, what was not
// added is not marked, and what was made is let go.
fn watched(a: std.mem.Allocator, f: *Fixture, terms: story.Range) !void {
    var w: Watch = try .init(a, &f.story, f.memory.store(), &f.host, &f.owners, .{});
    defer w.deinit();
    for (0..2) |i| {
        _ = w.add(terms, @intCast(i), .{}) catch |err| { // safe: two
            w.markAll();
            try expect.equal(i, (w.step() catch return err).len);
            return err;
        };
        try expect.equal(@as(usize, 1), (try w.step()).len);
    }
}

fn ruled(a: std.mem.Allocator, f: *Fixture) !void {
    var r: Rules = try .init(a, &f.story, f.memory.store(), &f.host, &f.owners, .{});
    r.deinit();
}

test "a watch or its rules that run out of memory keep nothing half made" {
    var b: Builder = try .init(gpa);
    defer b.deinit();
    const world = try b.scope("world");
    const moods = try b.enumeration(&.{ "calm", "angry" });
    const mood = try b.fact(.{ .name = "mood", .scope = world, .kind = .boolean, .key = .{ .items = moods } });
    const hour = try b.fact(.{ .name = "hour", .scope = world, .kind = .int, .role = .clock });
    const met = try b.fact(.{ .name = "met", .scope = world, .kind = .boolean });
    _ = try b.fact(.{ .name = "bell", .scope = world, .kind = .boolean, .role = .moment });
    const since = try b.sinceChanged(met, hour);
    try rulesSection(&b, "watch", &.{.{
        .name = "r",
        .when = &.{ Term.item(moods.raw(), 1), .of(.keyed, mood.raw()), .of(.fact, hour.raw()), .of(.int, try b.int(3)), .of(.ge, 0), .of(.@"and", 0), .of(.since_changed, since), .of(.int, try b.int(3)), .of(.ge, 0), .of(.@"and", 0) },
        .effect = .{ .set = .{ .fact = met, .value = try b.expr(&.{.of(.true, 0)}) } },
    }});
    var f: Fixture = undefined;
    try f.init(try testing.finish(&b, gpa));
    defer f.deinit();
    const terms = f.story.candidate(f.story.section(f.story.sectionNamed("watch").?).candidates.start).when;
    try std.testing.checkAllAllocationFailures(gpa, watched, .{ &f, terms });
    try std.testing.checkAllAllocationFailures(gpa, ruled, .{&f});
}
