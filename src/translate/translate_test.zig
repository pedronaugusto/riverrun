//! A story's words written out, translated, and held to the story as it is
//! edited: what is kept through an edit, what each mistake is told as and
//! where, and the table a session tells the story with.

const std = @import("std");
const shakedown = @import("shakedown");
const expect = shakedown.expect;
const syntax = @import("../syntax.zig");
const check = @import("../check.zig");
const compile = @import("../compile.zig");
const translate = @import("../translate.zig");
const testing = @import("../compile/testing.zig");
const story = @import("riverrun").story;
const facts = @import("riverrun").facts;
const run = @import("riverrun").run;
const po = translate.po;

/// A story of one file, compiled, as its translations see it.
const Held = struct {
    gpa: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    diags: syntax.Diagnostics = .{},
    files: [1]syntax.ast.File = undefined,
    compiled: compile.Compiled = undefined,
    story: story.Story = undefined,
    words: story.Strings = undefined,

    fn init(h: *Held, gpa: std.mem.Allocator, text: []const u8) !void {
        h.* = .{ .gpa = gpa, .arena = .init(gpa) };
        errdefer h.arena.deinit();
        errdefer h.diags.deinit(gpa);
        h.files[0] = try syntax.parse(h.arena.allocator(), gpa, &h.diags, 0, "story/quay.river", text);
        var checked = try check.run(gpa, &h.diags, &h.files, .{});
        defer checked.deinit();
        h.compiled = try compile.run(gpa, &h.diags, &checked, .{});
        errdefer h.compiled.deinit(gpa);
        h.story = try .init(h.compiled.graph, .{});
        h.words = try .init(h.compiled.words, .{});
    }

    fn deinit(h: *Held) void {
        h.compiled.deinit(h.gpa);
        h.diags.deinit(h.gpa);
        h.arena.deinit();
    }

    fn source(h: *const Held) translate.Source {
        return .{ .files = &h.files, .story = &h.story, .words = &h.words, .where = &h.compiled.where };
    }

    // The file `text`, held to the story: its table, or null; what was said is in `diags`.
    fn table(h: *Held, text: []const u8, options: translate.Options) !?[]u8 {
        const file = try po.read(h.arena.allocator(), h.gpa, &h.diags, 1, "po/fr.po", text);
        return translate.table(h.gpa, &h.diags, h.source(), &file, options);
    }

    // What was said since diagnostic `from`, each as the program prints it, but its end.
    fn said(h: *Held, from: usize, text: []const u8) ![]const u8 {
        const a = h.arena.allocator();
        const file = try po.read(a, h.gpa, &h.diags, 1, "po/fr.po", text);
        var out: std.ArrayList(u8) = .empty;
        for (h.diags.list.items[from..]) |d| {
            const f = if (d.span.file == 0) &h.files[0] else &file.source;
            const at = f.place(d.span);
            try out.print(a, "{s}:{d}:{d}: {s}: {s}\n", .{ f.path, at.line, at.col, if (d.severity == .err) "error" else "warning", d.message });
        }
        return out.items;
    }
};

const quay =
    \\cast:
    \\  ada  "Ada"  keeps the ferry
    \\facts:
    \\  coins: int   (game)
    \\  met: bool    (game)
    \\== quay
    \\ADA: You have {coins as one: a coin | other: {coins} coins}. ^k1
    \\  [slow]
    \\* {met: Hello again. | Hello.} ^k2
    \\  Gulls {cycle: cry | wheel}. ^k3
    \\-> end
    \\
;

fn updated(h: *Held, old: ?*const po.File) ![]const u8 {
    const a = h.arena.allocator();
    var out: std.Io.Writer.Allocating = .init(a);
    const head: po.Head = if (old) |o| o.head else try .init(a, "fr");
    try po.write(&out.writer, head, try translate.update(a, h.source(), old));
    return out.written();
}

test "a story's lines are written out in its order, with who says each and what its places hold" {
    var h: Held = undefined;
    try h.init(std.testing.allocator, quay);
    defer h.deinit();
    const list = try translate.untranslated(h.arena.allocator(), h.source());
    try expect.equal(@as(usize, 5), list.len);
    for ([_][]const u8{ "cast:ada", "cast:ada:who", "k1", "k2", "k3" }, list) |id, e| try std.testing.expectEqualStrings(id, e.id);
    try std.testing.expectEqualStrings("You have {0?one:a coin|other:{1} coins}.", list[2].source);
    try expect.equal(@as(usize, 3), list[2].about.len);
    try std.testing.expectEqualStrings("Ada [slow]", list[2].about[0]);
    try std.testing.expectEqualStrings("{0}: coins", list[2].about[1]);
    try std.testing.expectEqualStrings("{1}: coins", list[2].about[2]);
    try std.testing.expectEqualStrings("story/quay.river:7", list[2].places[0]);
    try std.testing.expectEqualStrings("a choice", list[3].about[0]);
    try std.testing.expectEqualStrings("{0}: met", list[3].about[1]);
    try std.testing.expectEqualStrings("narration", list[4].about[0]);
    try std.testing.expectEqualStrings("{0}: cycle", list[4].about[1]);
    try std.testing.expectEqualStrings("who Ada is, which the game never shows", list[1].about[0]);
    // a line with tags under it is written at its own row, and not at the last of them
    for (0..h.story.len(.nodes)) |i| {
        const id: story.NodeId = .fromRaw(@intCast(i)); // safe: a test's few nodes
        if (h.story.node(id).step != .line) continue;
        const at = h.files[0].place(h.compiled.where.of(.{ .step = id }).?);
        try expect.equal(syntax.Place{ .line = 7, .col = 1 }, at);
        break;
    } else return error.TestExpectedLine;
}

test "words are kept through an edit: marked older by a reworded line, sure again when it is put back, kept when it goes" {
    const gpa = std.testing.allocator;
    var first: Held = undefined;
    try first.init(gpa, quay);
    defer first.deinit();
    const a = first.arena.allocator();
    const blank = try po.read(a, gpa, &first.diags, 1, "po/fr.po", try updated(&first, null));
    try std.testing.expectEqualStrings("fr", blank.head.language);
    const words = try a.dupe(po.Entry, blank.entries);
    for (words) |*e| if (std.mem.eql(u8, e.id, "k3")) {
        e.words = "Les mouettes {0:crient|tournent}.";
        e.notes = &.{"des mouettes, pas des goélands"};
    };
    const translated: po.File = .{ .source = blank.source, .head = blank.head, .entries = words };

    // the gulls reworded and moved before the others; the choice gone
    var second: Held = undefined;
    try second.init(gpa, "cast:\n  ada  \"Ada\"  keeps the ferry\nfacts:\n  coins: int (game)\n== quay\nThe gulls {cycle: cry | wheel}. ^k3\nADA: You have {coins}. ^k1\n-> end\n");
    defer second.deinit();
    const edited = try translate.update(second.arena.allocator(), second.source(), &translated);
    const k3 = edited[2];
    try std.testing.expectEqualStrings("k3", k3.id);
    try std.testing.expectEqualStrings("The gulls {0:cry|wheel}.", k3.source);
    try std.testing.expectEqualStrings("Les mouettes {0:crient|tournent}.", k3.words);
    try std.testing.expect(k3.older);
    try std.testing.expectEqualStrings("Gulls {0:cry|wheel}.", k3.before.?);
    try std.testing.expectEqualStrings("des mouettes, pas des goélands", k3.notes[0]);
    // the choice had no words, so nothing of it is kept
    try expect.equal(@as(usize, 4), edited.len);
    try expect.equal(translate.Count{ .lines = 4, .translated = 1, .older = 1 }, translate.Count.of(edited));

    // put back, the words are sure again
    const again: po.File = .{ .source = blank.source, .head = blank.head, .entries = edited };
    for (try translate.update(a, first.source(), &again)) |e| if (std.mem.eql(u8, e.id, "k3")) {
        try std.testing.expect(!e.older);
        try expect.equal(@as(?[]const u8, null), e.before);
    };

    // cut from the story its words are put by at the end, and come back with it
    var third: Held = undefined;
    try third.init(gpa, "== quay\nQuiet. ^k9\n-> end\n");
    defer third.deinit();
    const cut = try translate.update(third.arena.allocator(), third.source(), &translated);
    try expect.equal(@as(usize, 2), cut.len);
    try std.testing.expect(cut[1].obsolete);
    try std.testing.expectEqualStrings("k3", cut[1].id);
    const back: po.File = .{ .source = blank.source, .head = blank.head, .entries = cut };
    const returned = try translate.update(a, first.source(), &back);
    try std.testing.expectEqualStrings("Les mouettes {0:crient|tournent}.", returned[4].words);
    try std.testing.expect(!returned[4].obsolete);
}

const french =
    \\msgid ""
    \\msgstr "Language: fr\n"
    \\
    \\msgctxt "cast:ada"
    \\msgid "Ada"
    \\msgstr "Ada"
    \\
    \\msgctxt "cast:ada:who"
    \\msgid "keeps the ferry"
    \\msgstr "tient le bac"
    \\
    \\msgctxt "k1"
    \\msgid "You have {0?one:a coin|other:{1} coins}."
    \\msgstr "Il te reste {0?one:une pièce|many:{1} de pièces|other:{1} pièces}."
    \\
    \\msgctxt "k2"
    \\msgid "{0:Hello again.|Hello.}"
    \\msgstr "{0:Te revoilà.|Bonjour.}"
    \\
    \\msgctxt "k3"
    \\msgid "Gulls {0:cry|wheel}."
    \\msgstr "Les mouettes {0:crient|tournent}."
    \\
;

test "a finished translation is a table that serves the story, and a session tells it in the language" {
    const gpa = std.testing.allocator;
    var h: Held = undefined;
    try h.init(gpa, quay);
    defer h.deinit();
    const bytes = (try h.table(french, .{ .mode = .release })).?;
    defer gpa.free(bytes);
    try expect.equal(@as(usize, 0), h.diags.list.items.len);
    const words: story.Strings = try .init(bytes, .{});
    try story.checkStrings(&h.story, &words);
    try std.testing.expectEqualStrings("fr", words.locale());
    try expect.equal(h.story.hash(), words.story());
    var memory: facts.Memory = try .init(gpa, try h.story.schema(h.arena.allocator()));
    defer memory.deinit();
    try memory.set(h.story.factNamed("coins").?, .{ .int = 3 });
    const host: run.Host = .none;
    var session: run.Session = try .init(gpa, &h.story, &h.words, memory.store(), &host, .{});
    defer session.deinit();
    const flow: run.FlowId = .fromRaw(0);
    try session.start(flow, h.story.sectionNamed("quay").?);
    try std.testing.expectEqualStrings("You have 3 coins.", (try session.next(flow)).line.text);
    // the language changed with the line in hand
    session.words = &words;
    try std.testing.expectEqualStrings("Il te reste 3 pièces.", (try session.held(flow)).?.text);
    try std.testing.expectEqualStrings("Bonjour.", (try session.next(flow)).choices[0].text);
}

test "what a translation lacks or gets wrong is said where it is: unfinished a warning, or a release's error" {
    const gpa = std.testing.allocator;
    const wrong =
        \\msgid ""
        \\msgstr "Language: fr\n"
        \\
        \\msgctxt "cast:ada"
        \\msgid "Ada"
        \\msgstr ""
        \\
        \\msgctxt "k1"
        \\msgid "You had {0?one:a coin|other:{1} coins}."
        \\msgstr "Il te reste {0?one:une pièce|other:{1} pièces}."
        \\
        \\#, fuzzy
        \\msgctxt "k3"
        \\msgid "Gulls {0:cry|wheel}."
        \\msgstr "Les mouettes {0:crient|tournent}."
        \\
        \\msgctxt "k8"
        \\msgid "Gone."
        \\msgstr "Parti."
        \\
    ;
    const want = [_][]const u8{
        "po/fr.po:6:8: {s}: `cast:ada` has no words yet: `Ada`\n",
        "po/fr.po:10:8: {s}: these words were made for an older line, `You had {{0?one:a coin|other:{{1}} coins}}.`, which is now `You have {{0?one:a coin|other:{{1}} coins}}.`: `riverrun translate` brings the file up to date\n",
        "po/fr.po:15:8: {s}: these words are marked `fuzzy`, made for an older line or not sure: the line is `Gulls {{0:cry|wheel}}.`; put them right and take the mark away\n",
        "po/fr.po:17:1: warning: `k8` is no line of the story: `riverrun translate` puts its words by\n",
        "story/quay.river:2:3: {s}: po/fr.po has no words for this (`cast:ada:who`): `riverrun translate` adds it\n",
        "story/quay.river:9:1: {s}: po/fr.po has no words for this (`k2`): `riverrun translate` adds it\n",
    };
    inline for (.{ check.Mode.development, check.Mode.release }, .{ "warning", "error" }) |mode, word| {
        var h: Held = undefined;
        try h.init(gpa, quay);
        defer h.deinit();
        const bytes = try h.table(wrong, .{ .mode = mode });
        defer if (bytes) |b| gpa.free(b);
        var said: std.ArrayList(u8) = .empty;
        inline for (want) |w| if (comptime std.mem.find(u8, w, "{s}") != null) {
            try said.print(h.arena.allocator(), w, .{word});
        } else try said.appendSlice(h.arena.allocator(), w);
        try std.testing.expectEqualStrings(said.items, try h.said(0, wrong));
        try expect.equal(mode == .development, bytes != null);
        if (bytes) |b| {
            const words: story.Strings = try .init(b, .{});
            // what is unfinished says what the story says; words made for an older line that still fit are said
            try std.testing.expectEqualStrings("{0:Hello again.|Hello.}", words.template(try story.lineId("k2")).?);
            try std.testing.expectEqualStrings("Il te reste {0?one:une pièce|other:{1} pièces}.", words.template(try story.lineId("k1")).?);
        }
    }
}

test "words that do not fit their line are refused at the words, whatever the build" {
    const gpa = std.testing.allocator;
    const cases = [_]struct { id: []const u8, source: []const u8, words: []const u8, say: []const u8 }{
        .{ .id = "k3", .source = "Gulls {0:cry|wheel}.", .words = "{1}", .say = "these words use a place the line has not: it has `{0:…|…}` (cycle)" },
        .{ .id = "k3", .source = "Gulls {0:cry|wheel}.", .words = "{0}", .say = "these words use a place as the line does not: it has `{0:…|…}` (cycle)" },
        .{ .id = "k3", .source = "Gulls {0:cry|wheel}.", .words = "{0:a|b|c}", .say = "these words use a place as the line does not: it has `{0:…|…}` (cycle)" },
        .{ .id = "k3", .source = "Gulls {0:cry|wheel}.", .words = "{0:a|b", .say = "a mark is out of place in these words: a place is `{0}`, its branches `{0:…|…}`, and `\\{`, `\\}`, `\\|`, `\\[` and `\\\\` are the marks themselves" },
        .{ .id = "k1", .source = "You have {0?one:a coin|other:{1} coins}.", .words = "{0?one:une}", .say = "the branches a number or a gender chooses are labelled, each once and `other` among them: a number's zero, one, two, few, many, other; a gender's masculine, feminine, neuter, other" },
        .{ .id = "k3", .source = "Gulls {0:cry|wheel}.", .words = "Les mouettes {0:crient|tournoient}.", .say = "these words are 24 columns wide, past the game's 22" },
    };
    for (cases) |c| {
        var h: Held = undefined;
        try h.init(gpa, quay);
        defer h.deinit();
        const text = try h.arena.allocator().print("msgid \"\"\nmsgstr \"Language: fr\\n\"\n\nmsgctxt \"{s}\"\nmsgid \"{s}\"\nmsgstr \"{s}\"\n", .{ c.id, c.source, c.words });
        try expect.equal(@as(?[]u8, null), try h.table(text, .{ .width = .{ .line = 22 } }));
        const d = for (h.diags.list.items) |d| {
            if (d.severity == .err) break d;
        } else return error.TestExpectedError;
        try std.testing.expectEqualStrings(c.say, d.message);
        try expect.equal(@as(usize, 1), h.diags.errors());
        try expect.equal(@as(u32, 1), d.span.file);
    }
}

test "a translation is held to its line's marks: one it has not is refused, one left out is told" {
    const gpa = std.testing.allocator;
    const cases = [_]struct { words: []const u8, severity: ?syntax.source.Severity, say: []const u8 = "" }{
        .{ .words = "La [wave 2]mer[/wave] a bougé.[pause/]", .severity = null },
        .{ .words = "[wave 2]La mer[/wave], [wave 2]oui[/wave].[pause/]", .severity = null },
        .{ .words = "La [wave 2]mer[/wave] a bougé.", .severity = .warning, .say = "the line is marked `[pause/]`, and these words are not" },
        .{ .words = "La [wave 3]mer[/wave] a bougé.[pause/]", .severity = .err, .say = "`[wave 3]` marks these words, and the line has no such mark: it has [wave 2], [pause/]" },
        .{ .words = "La [wave 2]mer a bougé.[pause/]", .severity = .err, .say = "a mark in these words is not closed, never ended where it opens, or ends none: `[key]these words[/key]`, `[key/]` at one place, at most 16 open at once, and `\\[` is the mark itself" },
    };
    for (cases) |c| {
        var h: Held = undefined;
        try h.init(gpa, "== a\nThe [wave 2]sea[/wave] moved.[pause/] ^k1\n-> end\n");
        defer h.deinit();
        const text = try h.arena.allocator().print("msgid \"\"\nmsgstr \"Language: fr\\n\"\n\nmsgctxt \"k1\"\nmsgid \"The [wave 2]sea[/wave] moved.[pause/]\"\nmsgstr \"{s}\"\n", .{c.words});
        const bytes = try h.table(text, .{});
        defer if (bytes) |b| gpa.free(b);
        try expect.equal(c.severity != .err, bytes != null);
        try expect.equal(@as(usize, @intFromBool(c.severity != null)), h.diags.list.items.len);
        if (c.severity) |s| {
            try expect.equal(s, h.diags.list.items[0].severity);
            try std.testing.expectEqualStrings(c.say, h.diags.list.items[0].message);
        }
    }
}

test "a file that names no language is refused" {
    var h: Held = undefined;
    try h.init(std.testing.allocator, "== a\nGo. ^k1\n-> end\n");
    defer h.deinit();
    try expect.equal(@as(?[]u8, null), try h.table("msgctxt \"k1\"\nmsgid \"Go.\"\nmsgstr \"Va.\"\n", .{}));
    try std.testing.expectEqualStrings("this file does not say its language: its header has a row `Language: fr`", h.diags.list.items[0].message);
}

test "memory running out while a file is held to the story loses nothing" {
    const gpa = std.testing.allocator;
    var h: Held = undefined;
    try h.init(gpa, quay);
    defer h.deinit();
    const file = try po.read(h.arena.allocator(), gpa, &h.diags, 1, "po/fr.po", french);
    try std.testing.checkAllAllocationFailures(gpa, struct {
        fn one(a: std.mem.Allocator, source: translate.Source, held: *const po.File) !void {
            var diags: syntax.Diagnostics = .{};
            defer diags.deinit(a);
            const bytes = (try translate.table(a, &diags, source, held, .{})).?;
            a.free(bytes);
            var arena: std.heap.ArenaAllocator = .init(a);
            defer arena.deinit();
            _ = try translate.update(arena.allocator(), source, held);
        }
    }.one, .{ h.source(), &file });
}

test "any file is a table that serves the story, or is refused" {
    var h: Held = undefined;
    try h.init(std.testing.allocator, quay);
    defer h.deinit();
    try shakedown.check(std.testing.allocator, &h, struct {
        fn one(held: *Held, case: *shakedown.Case) anyerror!void {
            const gpa = std.testing.allocator;
            var input: [64]u8 = undefined;
            const bytes = shakedown.gen.bytesInto(case.source, &input);
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            var diags: syntax.Diagnostics = .{};
            defer diags.deinit(gpa);
            // the words of one line, any bytes at all
            const entry: po.Entry = .{ .id = "k1", .source = "You have {0?one:a coin|other:{1} coins}.", .words = bytes };
            const file: po.File = .{ .source = .{ .path = "fr.po", .span = .{ .file = 1, .start = 0, .end = 0 }, .decls = &.{}, .sections = &.{} }, .head = .{ .language = "fr" }, .entries = &.{entry} };
            if (!std.unicode.utf8ValidateSlice(bytes)) return;
            const made = try translate.table(gpa, &diags, held.source(), &file, .{}) orelse return expect.equal(true, diags.errors() > 0);
            defer gpa.free(made);
            const words: story.Strings = try .init(made, .{});
            try story.checkStrings(&held.story, &words);
        }
    }.one, .{});
}
