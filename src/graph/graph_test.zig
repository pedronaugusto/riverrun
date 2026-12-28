//! A story's graph and its counts, and each form they are written in.

const std = @import("std");
const shakedown = @import("shakedown");
const expect = shakedown.expect;
const gen = shakedown.gen;
const syntax = @import("../syntax.zig");
const check = @import("../check.zig");
const graph = @import("../graph.zig");

const gpa = std.testing.allocator;

const Told = struct {
    arena: std.heap.ArenaAllocator,
    diags: syntax.Diagnostics = .{},
    checked: check.Checked,

    fn init(t: *Told, text: []const u8) !void {
        t.arena = .init(gpa);
        errdefer t.arena.deinit();
        t.diags = .{};
        errdefer t.diags.deinit(gpa);
        const a = t.arena.allocator();
        const files = try a.alloc(syntax.ast.File, 1);
        files[0] = try syntax.parse(a, gpa, &t.diags, 0, "t.river", text);
        const schema: check.Schema = .{ .keys = &.{
            .{ .name = "leads", .on = .{ .section = true }, .value = .section, .leads = true },
            .{ .name = "wave", .on = .{ .words = true } },
        } };
        t.checked = try check.run(gpa, &t.diags, files, .{ .schema = &schema, .entries = &.{"landing"} });
    }

    fn deinit(t: *Told) void {
        t.checked.deinit();
        t.diags.deinit(gpa);
        t.arena.deinit();
    }
};

const ferry =
    \\cast:
    \\  ada "Ada"
    \\facts:
    \\  coins: int
    \\  dry: bool   (game)
    \\== landing
    \\ADA: The {dry: low | high and [wave]brown[/wave]} river.
    \\* Pay {coins} "now".
    \\  -> deck
    \\* { coins > 0 } Ask.
    \\  -> barks ->
    \\  -> end
    \\== deck
    \\  [leads yard]
    \\= bow
    \\  {coins} coins left.
    \\  { dry: -> stern | -> landing }
    \\= stern
    \\  - (rest) Water.
    \\  * Wait.
    \\    -> rest
    \\  * Sleep.
    \\    -> end
    \\== barks (pool 1)
    \\= dog
    \\  Woof.
    \\== yard
    \\-> end
    \\== wet (rules)
    \\= rain when { dry }
    \\  [coins += 1]
    \\
;

test "a node for each place, an edge for each way written, and what is said at each" {
    var t: Told = undefined;
    try t.init(ferry);
    defer t.deinit();
    for (t.diags.list.items) |d| std.debug.print("{d}: {s}\n", .{ d.span.start, d.message });
    try expect.equal(@as(usize, 0), t.diags.errors());
    const g = try graph.of(t.arena.allocator(), &t.checked);

    const names = [_][]const u8{ "landing", "deck", "deck.bow", "deck.stern", "barks", "yard", "wet" };
    const kinds = [_]graph.Node.Kind{ .scene, .scene, .part, .part, .pool, .scene, .rules };
    try expect.equal(names.len, g.nodes.len);
    for (names, kinds, g.nodes) |name, kind, n| {
        try std.testing.expectEqualStrings(name, n.name);
        try expect.equal(kind, n.kind);
    }
    try expect.equal(@as(?u32, 1), g.nodes[3].part_of);
    try std.testing.expect(g.nodes[0].starts and !g.nodes[1].starts);

    const Want = struct { u32, ?u32, graph.Edge.How, ?[]const u8, bool };
    const wants = [_]Want{
        .{ 0, 1, .jump, "Pay … \"now\".", false },
        .{ 0, 4, .call, "Ask.", true },
        .{ 0, null, .jump, "Ask.", true },
        .{ 1, 2, .opens, null, false },
        .{ 2, 3, .jump, null, true },
        .{ 2, 0, .jump, null, true },
        .{ 3, null, .jump, "Sleep.", false },
        .{ 5, null, .jump, null, false },
        .{ 1, 5, .tag, null, false },
    };
    try expect.equal(wants.len, g.edges.len);
    for (wants, g.edges) |want, e| {
        try expect.equal(want[0], e.from);
        try expect.equal(want[1], e.to);
        try expect.equal(want[2], e.how);
        try expect.equal(want[3] == null, e.choice == null);
        if (want[3]) |c| try std.testing.expectEqualStrings(c, e.choice.?);
        try expect.equal(want[4], e.conditional);
    }

    // `The`, `river`, and each branch: `low`, `high and brown`; the choices, `Pay 0 now` and `Ask`
    try expect.equal(graph.Counts{ .lines = 1, .choices = 2, .words = 10 }, g.nodes[0].counts);
    try expect.equal(graph.Counts{ .lines = 1, .words = 3 }, g.nodes[2].counts);
    try expect.equal(graph.Counts{ .lines = 1, .choices = 2, .words = 3 }, g.nodes[3].counts);
    try expect.equal(@as(usize, 2), g.said.len);
    try expect.equal(graph.Counts{ .lines = 1, .words = 6 }, g.said[1].counts);
    // narration: 4 at the choices of the landing, 3 at the bow, 3 at the stern, `Woof`
    try expect.equal(graph.Counts{ .lines = 3, .choices = 4, .words = 11 }, g.said[0].counts);
    try expect.equal(graph.Counts{ .lines = 4, .choices = 4, .words = 17 }, g.whole);
}

const small: graph.Graph = .{
    .nodes = &.{
        .{ .name = "gate", .kind = .scene, .starts = true, .span = .{ .file = 0, .start = 0, .end = 0 }, .counts = .{ .lines = 1, .choices = 1, .words = 7 } },
        .{ .name = "gate.in_side", .kind = .part, .part_of = 0, .span = .{ .file = 0, .start = 0, .end = 0 } },
        .{ .name = "wet", .kind = .rules, .span = .{ .file = 0, .start = 0, .end = 0 } },
        .{ .name = "barks", .kind = .pool, .span = .{ .file = 0, .start = 0, .end = 0 } },
    },
    .edges = &.{
        .{ .from = 0, .to = 1, .how = .jump, .choice = "Say \"a\\b\" & <go>.", .conditional = true },
        .{ .from = 1, .to = 3, .how = .call },
        .{ .from = 1, .to = null, .how = .jump },
        .{ .from = 0, .to = 3, .how = .tag },
    },
    .said = &.{ .{ .speaker = null, .name = "", .counts = .{ .lines = 1, .choices = 1, .words = 7 } }, .{ .speaker = .fromRaw(0), .name = "Ada" } },
    .whole = .{ .lines = 1, .choices = 1, .words = 7 },
};

fn expectWritten(comptime write: fn (*std.Io.Writer, *const graph.Graph) std.Io.Writer.Error!void, want: []const u8) !void {
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try write(&out.writer, &small);
    try std.testing.expectEqualStrings(want, out.written());
}

test "for Graphviz, a writer's words stay words" {
    try expectWritten(graph.write.dot,
        \\digraph story {
        \\  node [shape=box];
        \\  subgraph cluster_0 {
        \\    label="gate";
        \\    n0 [label="gate\n7 words", peripheries=2];
        \\    n1 [label="gate.in_side\n0 words"];
        \\  }
        \\  n3 [label="barks\n0 words"];
        \\  end [label="end", shape=plaintext];
        \\  n0 -> n1 [label="Say \"a\\b\" &amp; <go>. (if)"];
        \\  n1 -> n3 [label="", style=dashed];
        \\  n1 -> end [label=""];
        \\  n0 -> n3 [label="(tag)"];
        \\}
        \\
    );
}

test "for Mermaid, a writer's words stay words" {
    try expectWritten(graph.write.mermaid,
        \\flowchart TD
        \\  subgraph s0["gate"]
        \\    n0(["gate<br/>7 words"])
        \\    n1["gate.in_side<br/>0 words"]
        \\  end
        \\  n3["barks<br/>0 words"]
        \\  over(("end"))
        \\  n0 -->|"Say #34;a#92;b#34; #38; #60;go#62;#46; #40;if#41;"| n1
        \\  n1 -.-> n3
        \\  n1 --> over
        \\  n0 -->|"#40;tag#41;"| n3
        \\
    );
}

test "the counts are a table, with what says nothing left out" {
    try expectWritten(graph.write.counts,
        \\  lines  choices    words
        \\      1        1        7  (narration and choices)
        \\      1        1        7  (the whole story)
        \\
        \\      1        1        7  gate
        \\
    );
}

test "a story in any order, right or wrong, has a graph, and it is written in every form" {
    try shakedown.check(gpa, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            // the rows of a story in any order, some of them again
            var rows: [64][]const u8 = undefined;
            var n: usize = 0;
            var it = std.mem.splitScalar(u8, ferry, '\n');
            while (it.next()) |r| : (n += 1) rows[n] = r;
            var text: std.ArrayList(u8) = .empty;
            defer text.deinit(gpa);
            for (0..gen.intRange(case.source, usize, 0, 40)) |_| {
                try text.appendSlice(gpa, gen.oneOf(case.source, []const u8, rows[0..n]));
                try text.append(gpa, '\n');
            }
            var t: Told = undefined;
            try t.init(text.items);
            defer t.deinit();
            const g = try graph.of(t.arena.allocator(), &t.checked);
            for (g.edges) |e| try std.testing.expect(e.from < g.nodes.len and (e.to orelse 0) < g.nodes.len);
            var out: std.Io.Writer.Allocating = .init(gpa);
            defer out.deinit();
            try graph.write.dot(&out.writer, &g);
            try graph.write.mermaid(&out.writer, &g);
            try graph.write.counts(&out.writer, &g);
        }
    }.one, .{});
}

test "a graph is made or not, wherever memory runs out" {
    var t: Told = undefined;
    try t.init(ferry);
    defer t.deinit();
    try std.testing.checkAllAllocationFailures(gpa, struct {
        fn made(a: std.mem.Allocator, checked: *const check.Checked) !void {
            var arena: std.heap.ArenaAllocator = .init(a);
            defer arena.deinit();
            _ = try graph.of(arena.allocator(), checked);
        }
    }.made, .{&t.checked});
}
