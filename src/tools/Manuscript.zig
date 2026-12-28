//! A story as its writer has it: each of its files' text read to the tree
//! that keeps every byte, and every diagnostic the reader, the checker and
//! the compiler gave it, in one list. What `riverrun check`, `tag` and
//! `compile` hold, read the same way a game's build reads its story, so a
//! story that checks here builds there.

const std = @import("std");
const expect = @import("shakedown").expect;
const aegis = @import("aegis");
const river = @import("riverrun-compiler");
const story = @import("riverrun").story;

const Manuscript = @This();
const syntax = river.syntax;
const ast = syntax.ast;

/// A file of the story: where it is, and its bytes.
pub const Page = struct { path: []const u8, text: []const u8 };

/// The most files one story holds: as many as a span's file id numbers.
pub const max_files = std.math.maxInt(syntax.FileId) + 1;

gpa: std.mem.Allocator,
/// Holds the pages' paths, and what is read beside them.
arena: *std.heap.ArenaAllocator,
diags: syntax.Diagnostics = .{},
/// Each page's tree, in the order given: a diagnostic's `span.file` is its place here.
files: []const ast.File,
/// The pages' own trees, which `files` begins with.
trees: []ast.File,
/// What each page is read into, by its place in `trees`.
held: []Held,
/// What the checker resolved, once `check` has run.
checked: ?river.check.Checked = null,

/// A page as it was read: its text and its tree in an arena of its own, and what the reader said of it.
pub const Held = struct {
    arena: std.heap.ArenaAllocator,
    said: syntax.Diagnostics,

    // Reads `text`, copied, into `tree`, which is written only when the page is held.
    fn read(gpa: std.mem.Allocator, file: syntax.FileId, path: []const u8, text: []const u8, tree: *ast.File) error{OutOfMemory}!Held {
        var h: Held = .{ .arena = .init(gpa), .said = .{} };
        errdefer h.deinit(gpa);
        const a = h.arena.allocator();
        tree.* = try syntax.parse(a, gpa, &h.said, file, path, try a.dupe(u8, text));
        return h;
    }

    fn deinit(h: *Held, gpa: std.mem.Allocator) void {
        h.said.deinit(gpa);
        h.arena.deinit();
        h.* = undefined;
    }
};

/// Reads each page, copied, to its tree; what the reader refuses is in `diags`.
pub fn read(gpa: std.mem.Allocator, pages: []const Page) error{ OutOfMemory, TooManyFiles }!Manuscript {
    if (pages.len > max_files) return error.TooManyFiles;
    const arena = try gpa.create(std.heap.ArenaAllocator);
    arena.* = .init(gpa);
    errdefer {
        arena.deinit();
        gpa.destroy(arena);
    }
    const a = arena.allocator();
    const trees = try a.alloc(ast.File, pages.len);
    const held = try a.alloc(Held, pages.len);
    var n: usize = 0;
    errdefer for (held[0..n]) |*h| h.deinit(gpa);
    while (n < pages.len) : (n += 1) {
        held[n] = try .read(gpa, @intCast(n), try a.dupe(u8, pages[n].path), pages[n].text, &trees[n]); // safe: at most max_files
    }
    var diags: syntax.Diagnostics = .{};
    errdefer diags.deinit(gpa);
    for (held) |*h| try diags.addAll(gpa, &h.said);
    return .{ .gpa = gpa, .arena = arena, .diags = diags, .files = trees, .trees = trees, .held = held };
}

/// Gives the page at `file` a new text and reads it, the others kept as they were read. What `check`, `compile` and
/// `translation` found before is dropped, with a language's file read beside the pages: `diags` holds what the reader
/// says of the pages, and `check` says the rest. Out of memory, the manuscript is as it was.
pub fn edit(m: *Manuscript, file: syntax.FileId, text: []const u8) error{OutOfMemory}!void {
    aegis.assert.invariant(file < m.trees.len, "a page is edited by its place among the pages read");
    var tree: ast.File = undefined;
    var page: Held = try .read(m.gpa, file, m.trees[file].path, text, &tree);
    errdefer page.deinit(m.gpa);
    var diags: syntax.Diagnostics = .{};
    errdefer diags.deinit(m.gpa);
    for (m.held, 0..) |*h, i| try diags.addAll(m.gpa, if (i == file) &page.said else &h.said);
    // nothing fails from here on; what was checked points into the page's old tree, so it goes first
    if (m.checked) |*c| c.deinit();
    m.checked = null;
    m.diags.deinit(m.gpa);
    m.diags = diags;
    m.held[file].deinit(m.gpa);
    m.held[file] = page;
    m.trees[file] = tree;
    m.files = m.trees;
}

pub fn deinit(m: *Manuscript) void {
    if (m.checked) |*c| c.deinit();
    m.diags.deinit(m.gpa);
    for (m.held) |*h| h.deinit(m.gpa);
    m.arena.deinit();
    m.gpa.destroy(m.arena);
    m.* = undefined;
}

/// The errors among the diagnostics so far.
pub fn errors(m: *const Manuscript) usize {
    return m.diags.errors();
}

/// Checks the story against a vocabulary's options, as a game's build does: every file together, every problem
/// reported. Once for the pages as they are; after an `edit`, again.
pub fn check(m: *Manuscript, options: river.check.Options) error{OutOfMemory}!void {
    aegis.assert.invariant(m.checked == null, "a manuscript is checked once, and again after an edit");
    m.checked = try river.check.run(m.gpa, &m.diags, m.files, options);
}

/// Compiles the checked story with the vocabulary's passes: its graph and string table, which the caller owns, or
/// null when it is refused, the reasons in the diagnostics.
pub fn compile(m: *Manuscript, passes: []const river.compile.Pass) river.compile.Compiler.Error!?river.compile.Compiled {
    const checked = &(m.checked orelse return null);
    return river.compile.run(m.gpa, &m.diags, checked, .{ .passes = passes }) catch |e| switch (e) {
        // what the checker refused is never compiled; a package's pass refused it, and said where
        error.StoryHasErrors, error.PassFailed => null,
        else => |other| other,
    };
}

/// What the story it compiled may be refused as when it is read back, which is riverrun's fault and not the writer's,
/// and what a table of its words may be.
pub const TranslateError = story.Error || error{ OutOfMemory, TooLarge, TooManyFiles };

/// A language's file read as the story's next: a diagnostic about it is placed in `files` as one about a page is.
pub fn translation(m: *Manuscript, page: Page) error{ OutOfMemory, TooManyFiles }!river.translate.File {
    if (m.files.len == max_files) return error.TooManyFiles;
    const a = m.arena.allocator();
    const file = try river.translate.po.read(a, m.gpa, &m.diags, @intCast(m.files.len), try a.dupe(u8, page.path), try a.dupe(u8, page.text)); // safe: below max_files
    m.files = try std.mem.concat(a, ast.File, &.{ m.files, &.{file.source} });
    return file;
}

/// The string table a language's file gives the story it compiled, held to it; null when it is refused, the reasons
/// in the diagnostics. The caller owns it.
pub fn table(m: *Manuscript, compiled: *const river.compile.Compiled, file: *const river.translate.File, options: river.translate.Options) TranslateError!?[]u8 {
    const s: story.Story = try .init(compiled.graph, .{});
    const words: story.Strings = try .init(compiled.words, .{});
    return river.translate.table(m.gpa, &m.diags, .{ .files = m.files, .story = &s, .words = &words, .where = &compiled.where }, file, options);
}

/// The entries of a language's file brought up to date with the story it compiled, or a new one's, on the arena.
pub fn update(m: *Manuscript, compiled: *const river.compile.Compiled, old: ?*const river.translate.File) TranslateError![]const river.translate.Entry {
    const s: story.Story = try .init(compiled.graph, .{});
    const words: story.Strings = try .init(compiled.words, .{});
    return river.translate.update(m.arena.allocator(), .{ .files = m.files, .story = &s, .words = &words, .where = &compiled.where }, old);
}

/// Reads, checks and compiles `pages` with a joined vocabulary, as the game's build does.
pub fn build(gpa: std.mem.Allocator, pages: []const Page, joined: river.Joined, mode: river.check.Mode) (river.compile.Compiler.Error || error{TooManyFiles})!struct { Manuscript, ?river.compile.Compiled } {
    var m: Manuscript = try .read(gpa, pages);
    errdefer m.deinit();
    var options = joined.options;
    options.mode = mode;
    try m.check(options);
    // compiled before `m` is copied out: the diagnostics compiling adds are in the copy
    const out = try m.compile(joined.passes);
    return .{ m, out };
}

test "a story is read, checked and compiled as one, and refused with every reason" {
    const gpa = std.testing.allocator;
    const joined = comptime river.join(struct {
        pub const options: river.check.Options = .{};
    });
    {
        var m, var out = try build(gpa, &.{ .{ .path = "a.river", .text = "== a\n-> b\n" }, .{ .path = "b.river", .text = "== b\nGo.\n-> end\n" } }, joined, .development);
        defer m.deinit();
        defer if (out) |*o| o.deinit(gpa);
        try expect.equal(@as(usize, 0), m.errors());
        try std.testing.expect(out != null);
    }
    {
        var m, const out = try build(gpa, &.{.{ .path = "a.river", .text = "== a\n-> nowhere\n" }}, joined, .development);
        defer m.deinit();
        try std.testing.expect(out == null);
        try std.testing.expect(m.errors() > 0);
    }
}

test "a page edited is read alone, and the story checked again is what one read afresh is" {
    const gpa = std.testing.allocator;
    const a_page = "== a\n[coins = 1]\n-> b\n";
    const texts = [_][]const u8{
        "facts:\n  coins: in\n== b\n{coins} left, } and\n-> end\n",
        "facts:\n  coins: int\n== c\n-> end\n",
        "",
        "facts:\n  coins: int\n== b\nYou have {coins} left.\n-> end\n",
    };
    var m: Manuscript = try .read(gpa, &.{ .{ .path = "a.river", .text = a_page }, .{ .path = "b.river", .text = "== b\n-> a }\n" } });
    defer m.deinit();
    try m.check(.{});
    for (texts) |text| {
        const kept = m.files[0].sections.ptr;
        try m.edit(1, text);
        try std.testing.expect(m.checked == null);
        try expect.equal(kept, m.files[0].sections.ptr);
        try m.check(.{});
        var fresh: Manuscript = try .read(gpa, &.{ .{ .path = "a.river", .text = a_page }, .{ .path = "b.river", .text = text } });
        defer fresh.deinit();
        try fresh.check(.{});
        try expect.equal(fresh.diags.list.items.len, m.diags.list.items.len);
        try expect.equal(fresh.errors(), m.errors());
        for (fresh.diags.list.items, m.diags.list.items) |w, g| {
            try expect.equal(w.span, g.span);
            try std.testing.expectEqualStrings(w.message, g.message);
        }
    }
    // the last is whole, and compiles
    try expect.equal(@as(usize, 0), m.errors());
    var out = (try m.compile(&.{})).?;
    out.deinit(gpa);
}

test "an edit with no memory leaves the pages as they were" {
    const pages = [_]Page{ .{ .path = "a.river", .text = "== a\n-> b\n-> c }\n" }, .{ .path = "b.river", .text = "== b\n-> end\n" } };
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn one(gpa: std.mem.Allocator) !void {
            var m: Manuscript = try .read(gpa, &pages);
            defer m.deinit();
            const said = m.errors();
            m.edit(1, "== b\n{ x > }\n") catch |e| {
                try std.testing.expectEqualStrings("b", m.files[1].sections[0].name.text);
                try expect.equal(said, m.errors());
                return e;
            };
            try expect.equal(said + 1, m.errors());
            try m.check(.{});
        }
    }.one, .{});
}

test "a language's file is read as the story's next, placed as a page is, and brought up to date" {
    const gpa = std.testing.allocator;
    const joined = comptime river.join(struct {
        pub const options: river.check.Options = .{};
    });
    var m, var out = try build(gpa, &.{.{ .path = "a.river", .text = "== a\nGo. ^k1\nStay. ^k2\n-> end\n" }}, joined, .release);
    defer m.deinit();
    defer out.?.deinit(gpa);
    const file = try m.translation(.{ .path = "fr.po", .text = "msgid \"\"\nmsgstr \"Language: fr\\n\"\n\nmsgctxt \"k1\"\nmsgid \"Go.\"\nmsgstr \"Va{0}.\"\n" });
    try expect.equal(@as(usize, 2), m.files.len);
    try expect.equal(@as(?[]u8, null), try m.table(&out.?, &file, .{ .mode = .release }));
    var said: std.Io.Writer.Allocating = .init(gpa);
    defer said.deinit();
    try @import("report.zig").all(&said.writer, m.files, &m.diags);
    try std.testing.expectEqualStrings(
        \\fr.po:6:8-6:16: error: these words use a place the line has not: it has none
        \\a.river:3:1-3:6: error: fr.po has no words for this (`k2`): `riverrun translate` adds it
        \\
    , said.written());
    const entries = try m.update(&out.?, &file);
    try expect.equal(@as(usize, 2), entries.len);
    try std.testing.expectEqualStrings("Va{0}.", entries[0].words);
    try std.testing.expectEqualStrings("Stay.", entries[1].source);
}
