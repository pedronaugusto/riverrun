//! The PO reader and writer: what a translator's tool writes is read, every
//! problem is said where it is, and what is written reads back.

const std = @import("std");
const shakedown = @import("shakedown");
const expect = shakedown.expect;
const syntax = @import("../syntax.zig");
const po = @import("po.zig");

const Read = struct {
    arena: std.heap.ArenaAllocator,
    diags: syntax.Diagnostics = .{},
    file: po.File = undefined,

    fn init(r: *Read, gpa: std.mem.Allocator, text: []const u8) !void {
        r.* = .{ .arena = .init(gpa) };
        r.file = try po.read(r.arena.allocator(), gpa, &r.diags, 0, "po/fr.po", text);
    }

    fn deinit(r: *Read, gpa: std.mem.Allocator) void {
        r.diags.deinit(gpa);
        r.arena.deinit();
    }
};

fn written(gpa: std.mem.Allocator, head: po.Head, entries: []const po.Entry) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try po.write(&out.writer, head, entries);
    return out.toOwnedSlice();
}

test "a file as a translator's tool writes one is read: strings over rows, notes, flags, what is obsolete" {
    const gpa = std.testing.allocator;
    var r: Read = undefined;
    try r.init(gpa,
        \\# The ferry, in French
        \\msgid ""
        \\msgstr ""
        \\"Language: pt_BR\n"
        \\"Content-Type: text/plain; charset=UTF-8\n"
        \\
        \\#  Ada tutoie Otto
        \\#. Ada [quietly]
        \\#: story/a.river:12 story/b.river:3
        \\#, fuzzy, no-wrap
        \\#| msgctxt "k1"
        \\#| msgid "Old "
        \\#| "words."
        \\msgctxt "k1"
        \\msgid ""
        \\"Say \"no\", "
        \\"{0}."
        \\msgstr "Dis \\{ {0}."
        \\msgctxt "k2"
        \\msgid "Go."
        \\msgstr ""
        \\
        \\#~ msgctxt "k3"
        \\#~ msgid "Gone."
        \\#~ msgstr "Parti."
        \\
    );
    defer r.deinit(gpa);
    try expect.equal(@as(usize, 0), r.diags.errors());
    try std.testing.expectEqualStrings("pt_BR", r.file.head.language);
    try std.testing.expectEqualStrings("The ferry, in French", r.file.head.notes[0]);
    try expect.equal(@as(usize, 3), r.file.entries.len);
    const e = r.file.entries[0];
    try std.testing.expectEqualStrings("k1", e.id);
    try std.testing.expectEqualStrings("Say \"no\", {0}.", e.source);
    try std.testing.expectEqualStrings("Dis \\{ {0}.", e.words);
    try std.testing.expectEqualStrings("Old words.", e.before.?);
    try std.testing.expect(e.older);
    try std.testing.expectEqualStrings("no-wrap", e.flags[0]);
    try std.testing.expectEqualStrings(" Ada tutoie Otto", e.notes[0]);
    try std.testing.expectEqualStrings("Ada [quietly]", e.about[0]);
    try std.testing.expectEqualStrings("story/b.river:3", e.places[1]);
    try std.testing.expectEqualStrings("k2", r.file.entries[1].id);
    try std.testing.expect(!r.file.entries[1].older);
    try std.testing.expect(r.file.entries[2].obsolete);
    // its words are placed where they are written, quotes and all
    try expect.equal(syntax.Place{ .line = 18, .col = 8 }, r.file.source.place(e.words_span));
}

test "what is wrong with a file is said where it is, every problem of it" {
    const gpa = std.testing.allocator;
    var r: Read = undefined;
    try r.init(gpa,
        \\msgid ""
        \\msgstr "Content-Type: text/plain; charset=ISO-8859-1\n"
        \\
        \\msgctxt "a"
        \\msgid "one
        \\msgstr "un"
        \\
        \\msgctxt "b"
        \\msgid "two"
        \\msgid_plural "twos"
        \\msgstr[0] "deux"
        \\msgstr[1] "deux"
        \\
        \\msgctxt "c"
        \\msgid "three"
        \\
        \\msgid "four"
        \\msgstr "quatre"
        \\
        \\msgctxt "d"
        \\msgid "five"
        \\msgstr "cinq\q" x
        \\
        \\msgctxt "e"
        \\msgid "six"
        \\msgstr "six"
        \\
        \\msgctxt "e"
        \\msgid "six"
        \\msgstr "six"
        \\
        \\words
        \\
    );
    defer r.deinit(gpa);
    const want = [_]struct { u32, []const u8 }{
        .{ 2, "this file says it is written in ISO-8859-1: a translation is read as UTF-8" },
        .{ 5, "this string is not closed: `\"` ends it" },
        .{ 10, "a plural entry is not one of a story's: words that change with a number stand in the line itself, `{0?one: … |other: …}`" },
        .{ 14, "this entry has no `msgstr`, its words in the language" },
        .{ 17, "this entry has no `msgctxt`, the id of its line: `riverrun translate` writes it" },
        .{ 22, "this is no escape of a string: `\\n`, `\\t`, `\\r`, `\\\"` and `\\\\` are" },
        .{ 22, "nothing stands after a string on its row" },
        .{ 28, "`e` is translated twice in this file" },
        .{ 32, "`words` is no keyword of a story's translation: an entry is `msgctxt`, `msgid` and `msgstr`" },
    };
    try expect.equal(want.len, r.diags.list.items.len);
    for (want, r.diags.list.items) |w, d| {
        try std.testing.expectEqualStrings(w[1], d.message);
        try expect.equal(w[0], r.file.source.place(d.span).line);
    }
    try expect.equal(@as(usize, 1), r.file.entries.len);
}

test "what is written reads back, and is written again the same" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const entries = [_]po.Entry{
        .{ .id = "k1", .source = "Say \"no\".\ttwice \\{", .words = "Dis « non »", .older = true, .before = "Say no.", .about = &.{ "Ada", "" }, .places = &.{ "a.river:1", "my story/b.river:2" }, .notes = &.{"tu"}, .flags = &.{"no-wrap"} },
        .{ .id = "k2", .source = "Go." },
        .{ .id = "k3", .source = "Gone.", .words = "Parti.", .obsolete = true, .older = true, .before = "Went." },
    };
    const text = try written(gpa, try .init(arena.allocator(), "fr"), &entries);
    defer gpa.free(text);
    try std.testing.expect(std.mem.startsWith(u8, text, "msgid \"\"\nmsgstr \"\"\n\"Language: fr\\n\"\n\"MIME-Version: 1.0\\n\"\n"));
    try std.testing.expect(std.mem.find(u8, text, "#, fuzzy\n#~| msgid \"Went.\"\n#~ msgctxt \"k3\"\n#~ msgid \"Gone.\"\n#~ msgstr \"Parti.\"\n") != null);
    var r: Read = undefined;
    try r.init(gpa, text);
    defer r.deinit(gpa);
    try expect.equal(@as(usize, 0), r.diags.errors());
    try expect.equal(entries.len, r.file.entries.len);
    for (entries, r.file.entries) |want, have| {
        try std.testing.expectEqualStrings(want.id, have.id);
        try std.testing.expectEqualStrings(want.source, have.source);
        try std.testing.expectEqualStrings(want.words, have.words);
        try std.testing.expectEqualStrings(want.before orelse "", have.before orelse "");
        try expect.equal(want.older, have.older);
        try expect.equal(want.obsolete, have.obsolete);
        try expect.equal(want.places.len, have.places.len);
        for (want.places, have.places) |p, q| try std.testing.expectEqualStrings(p, q);
    }
    const again = try written(gpa, r.file.head, r.file.entries);
    defer gpa.free(again);
    try std.testing.expectEqualStrings(text, again);
}

test "any bytes are read or reported, and what is read is written and read the same" {
    try shakedown.check(std.testing.allocator, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            const gpa = std.testing.allocator;
            var input: [512]u8 = undefined;
            const bytes = shakedown.gen.bytesInto(case.source, &input);
            var r: Read = undefined;
            try r.init(gpa, bytes);
            defer r.deinit(gpa);
            for (r.diags.list.items) |d| _ = r.file.source.place(d.span);
            const text = try written(gpa, r.file.head, r.file.entries);
            defer gpa.free(text);
            var again: Read = undefined;
            try again.init(gpa, text);
            defer again.deinit(gpa);
            try expect.equal(r.file.entries.len, again.file.entries.len);
            for (r.file.entries, again.file.entries) |a, b| {
                try std.testing.expectEqualStrings(a.id, b.id);
                try std.testing.expectEqualStrings(a.words, b.words);
            }
        }
    }.one, .{});
}

test "memory running out while a file is read loses nothing" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn one(gpa: std.mem.Allocator) !void {
            var r: Read = undefined;
            r = .{ .arena = .init(gpa) };
            defer r.deinit(gpa);
            r.file = try po.read(r.arena.allocator(), gpa, &r.diags, 0, "fr.po", "msgctxt \"a\"\nmsgid \"b\"\nmsgstr \"c\\q\"\n\nmsgctxt \"d\"\nmsgid \"e\"\nmsgstr \"f\"\n");
        }
    }.one, .{});
}
