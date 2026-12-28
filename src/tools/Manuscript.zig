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
/// Holds the pages' text and their trees.
arena: *std.heap.ArenaAllocator,
diags: syntax.Diagnostics = .{},
/// Each page's tree, in the order given: a diagnostic's `span.file` is its place here.
files: []const ast.File,
/// What the checker resolved, once `check` has run.
checked: ?river.check.Checked = null,

/// Reads each page, copied, to its tree; what the reader refuses is in `diags`.
pub fn read(gpa: std.mem.Allocator, pages: []const Page) error{ OutOfMemory, TooManyFiles }!Manuscript {
    if (pages.len > max_files) return error.TooManyFiles;
    const arena = try gpa.create(std.heap.ArenaAllocator);
    arena.* = .init(gpa);
    errdefer {
        arena.deinit();
        gpa.destroy(arena);
    }
    var m: Manuscript = .{ .gpa = gpa, .arena = arena, .files = &.{} };
    errdefer m.diags.deinit(gpa);
    const a = arena.allocator();
    const files = try a.alloc(ast.File, pages.len);
    for (pages, files, 0..) |p, *f, i| {
        f.* = try syntax.parse(a, gpa, &m.diags, @intCast(i), try a.dupe(u8, p.path), try a.dupe(u8, p.text)); // safe: at most max_files
    }
    m.files = files;
    return m;
}

pub fn deinit(m: *Manuscript) void {
    if (m.checked) |*c| c.deinit();
    m.diags.deinit(m.gpa);
    m.arena.deinit();
    m.gpa.destroy(m.arena);
    m.* = undefined;
}

/// The errors among the diagnostics so far.
pub fn errors(m: *const Manuscript) usize {
    return m.diags.errors();
}

/// Checks the story against a vocabulary's options, as a game's build does: every file together, every problem
/// reported.
pub fn check(m: *Manuscript, options: river.check.Options) error{OutOfMemory}!void {
    aegis.assert.invariant(m.checked == null, "a manuscript is checked once");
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
