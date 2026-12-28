//! A story as a page: what a reader is shown and gives back, and the file,
//! which fetches nothing and holds the story as data.

const std = @import("std");
const expect = @import("shakedown").expect;
const river = @import("riverrun-compiler");
const Manuscript = @import("Manuscript.zig");
const Play = @import("Play.zig");
const page = @import("page.zig");

const gpa = std.testing.allocator;
const check = river.check;

const joined = river.join(struct {
    const schema: check.Schema = .{ .keys = &.{
        .{ .name = "mood", .on = .{ .section = true }, .value = .text },
        .{ .name = "how", .on = .{ .line = true }, .value = .text },
        .{ .name = "wave", .on = .{ .words = true }, .value = .number },
        .{ .name = "loud", .on = .{ .words = true } },
        .{ .name = "pause", .on = .{ .words = true } },
    } };
    pub const options: check.Options = .{ .schema = &schema, .delivery = "how" };
});

const ferry =
    \\cast:
    \\  ada "Ada <b>"
    \\facts:
    \\  coins: int   (game)
    \\  paid: bool
    \\extern:
    \\  pay(int) -> bool (action)
    \\== landing
    \\  [mood quiet]
    \\ADA (quietly): The [wave 2]old [loud]river[/loud][/wave] is up.[pause/]
    \\* Pay.
    \\  [paid = pay(2)]
    \\  { paid } Good.
    \\  -> end
    \\* { coins > 3 } Go.
    \\  -> end
    \\
;

const Compiled = struct {
    manuscript: Manuscript,
    out: river.compile.Compiled,

    fn init() !Compiled {
        var m, const out = try Manuscript.build(gpa, &.{.{ .path = "ferry.river", .text = ferry }}, joined, .development);
        errdefer m.deinit();
        for (m.diags.list.items) |d| std.debug.print("{s}\n", .{d.message});
        return .{ .manuscript = m, .out = out orelse return error.TestStoryRefused };
    }

    fn deinit(c: *Compiled) void {
        c.out.deinit(gpa);
        c.manuscript.deinit();
    }
};

fn expectRun(run: page.Run, text: []const u8, marks: []const []const u8) !void {
    try std.testing.expectEqualStrings(text, run.text);
    try expect.equal(marks.len, run.marks.len);
    for (marks, run.marks) |key, m| try std.testing.expectEqualStrings(key, m.key);
}

test "a reader is shown a line in pieces by its marks, the choices, and what the game decides" {
    var c: Compiled = try .init();
    defer c.deinit();
    var t: page.Teller = undefined;
    try t.init(gpa, c.out.graph, c.out.words, "landing", 0, joined);
    defer t.deinit();
    const first = try t.screen();
    try expect.equal(@as(usize, 1), first.told.len);
    const line = first.told[0];
    try std.testing.expectEqualStrings("Ada <b>", line.name.?);
    try std.testing.expectEqualStrings("quietly", line.how.?);
    try std.testing.expectEqualStrings("landing", line.section);
    try expect.equal(@as(usize, 5), line.runs.len);
    try expectRun(line.runs[0], "The ", &.{});
    try expectRun(line.runs[1], "old ", &.{"wave"});
    try expectRun(line.runs[2], "river", &.{ "wave", "loud" });
    try expectRun(line.runs[3], " is up.", &.{});
    try expectRun(line.runs[4], "", &.{"pause"});
    try std.testing.expectEqualStrings("2", line.runs[1].marks[0].values[0]);
    try std.testing.expectEqualStrings("landing", first.at.?.name);
    try std.testing.expectEqualStrings("quiet", first.at.?.tags[0].values[0]);
    try expect.equal(Play.Waiting.choice, first.waits.?);
    try expect.equal(@as(usize, 2), first.choices.len);
    try std.testing.expect(first.choices[0].open and !first.choices[1].open);

    const refused = try t.take("2");
    try std.testing.expect(refused.refused != null);
    const paying = try t.take("1");
    try std.testing.expectEqualStrings("pay(2)", paying.asks.?.what);
    try std.testing.expectEqualStrings("false", paying.asks.?.values[1]);
    const paid = try t.take("true");
    try std.testing.expectEqualStrings("Good.", paid.told[0].runs[0].text);
    try expect.equal(Play.Waiting.end, paid.waits.?);
    // back to the question, which is asked again
    const back = try t.take(":back");
    try std.testing.expectEqualStrings("pay(2)", back.asks.?.what);
    const unpaid = try t.take("false");
    try expect.equal(@as(usize, 0), unpaid.told.len);
}

test "a page starts from what the game has done, and refuses a start its story has not" {
    var c: Compiled = try .init();
    defer c.deinit();
    var t: page.Teller = undefined;
    try t.init(gpa, c.out.graph, c.out.words, "landing\n:set coins = 4", 9, joined);
    try std.testing.expect((try t.screen()).choices[1].open);
    t.deinit();
    try expect.failure(error.NoStart, t.init(gpa, c.out.graph, c.out.words, "nowhere", 0, joined));
    try expect.failure(error.Refused, t.init(gpa, c.out.graph, c.out.words, "landing\n:set coins = many", 0, joined));
    try expect.failure(error.Refused, t.init(gpa, c.out.graph, c.out.words, "landing\n:help", 0, joined));
}

test "a page's telling ends without a leak wherever memory runs out" {
    var c: Compiled = try .init();
    defer c.deinit();
    try std.testing.checkAllAllocationFailures(gpa, struct {
        fn telling(a: std.mem.Allocator, graph: []const u8, words: []const u8) !void {
            var t: page.Teller = undefined;
            try t.init(a, graph, words, "landing\n:set coins = 4", 0, joined);
            defer t.deinit();
            _ = try t.screen();
            _ = try t.take("2");
        }
    }.telling, .{ c.out.graph, c.out.words });
}

test "a screen is written as the page's script reads it" {
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    const screen: page.Screen = .{ .told = &.{.{ .is = .news, .name = "\"</script>" }}, .waits = .end };
    try screen.write(&out.writer);
    // what is null is not there
    try std.testing.expectEqualStrings(
        \\{"told":[{"is":"news","name":"\"</script>","section":"","runs":[],"tags":[]}],"waits":"end","choices":[]}
    , out.written());
}

// The text of the last element `open` begins, up to `close`.
fn within(html: []const u8, open: []const u8, close: []const u8) []const u8 {
    const from = std.mem.findLast(u8, html, open).? + open.len;
    return html[from..std.mem.findPos(u8, html, from, close).?];
}

fn expectHashed(html: []const u8, text: []const u8) !void {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(text, &digest, .{});
    var letters: [44]u8 = undefined;
    var said: [64]u8 = undefined;
    const name = try std.mem.print(&said, "'sha256-{s}'", .{std.base64.standard.Encoder.encode(&letters, &digest)});
    try std.testing.expect(std.mem.find(u8, html, name) != null);
}

test "the file fetches nothing, runs its own script alone, and holds the story as data" {
    var c: Compiled = try .init();
    defer c.deinit();
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try page.write(gpa, &out.writer, .{
        .title = "Ada </title><script>alert(1)</script>",
        .player = "\x00asm",
        .graph = c.out.graph,
        .words = c.out.words,
        .start = .{ .section = "landing", .given = &.{":set coins = 4"} },
        .style = "p::after { content: '</style><script>' }\r\n",
    });
    const html = out.written();
    // the four parts and the page's own script: what the title and the style hold opens none
    try expect.equal(@as(usize, 5), std.mem.count(u8, html, "<script") - std.mem.count(u8, html, "<\\/style><script>"));
    try expect.equal(@as(usize, 1), std.mem.count(u8, html, "</style>"));
    try expect.equal(@as(usize, 1), std.mem.count(u8, html, "</title>"));
    try std.testing.expect(std.mem.find(u8, html, "<title>Ada &lt;/title&gt;&lt;script&gt;alert(1)&lt;/script&gt;</title>") != null);
    // no address anywhere in it, and none allowed
    try std.testing.expect(std.mem.find(u8, html, "://") == null);
    try std.testing.expect(std.mem.find(u8, html, "content=\"default-src 'none'; ") != null);
    try expectHashed(html, within(html, "<script>", "</script>"));
    try expectHashed(html, within(html, "<style>", "</style>"));
    // the story comes back out as it went in
    const letters = within(html, "id=\"graph\">", "</script>");
    const decoder = std.base64.standard.Decoder;
    const graph = try gpa.alloc(u8, try decoder.calcSizeForSlice(letters));
    defer gpa.free(graph);
    try decoder.decode(graph, letters);
    try expect.equalSlices(u8, c.out.graph, graph);
    // `landing\n:set coins = 4`, in base64
    try std.testing.expectEqualStrings("bGFuZGluZwo6c2V0IGNvaW5zID0gNA==", within(html, "id=\"start\">", "</script>"));
}
