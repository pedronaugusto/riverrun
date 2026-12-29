//! The translate layer: a compiled story's words written out for a
//! translator, a language's file brought up to date with the story, and that
//! file held to the story and made the string table a game swaps in. A line
//! is found by its id through any edit or move, and each entry keeps the
//! words it was made from, so a line reworded since is told as that. It
//! needs `compile`, `check` and `story`, and nothing at run time needs it.

const std = @import("std");
const xenoglyph = @import("xenoglyph");
const syntax = @import("syntax.zig");
const check = @import("check.zig");
const compile = @import("compile.zig");
const story = @import("riverrun").story;

/// A language's file, in gettext's PO form: read and written.
pub const po = @import("translate/po.zig");

pub const Entry = po.Entry;
pub const File = po.File;

const ast = syntax.ast;
const Allocator = std.mem.Allocator;
const LineId = story.LineId;

/// A compiled story, as its translations are written from it and held to it.
pub const Source = struct {
    /// The files it was compiled from, which `where` places its words in.
    files: []const ast.File,
    story: *const story.Story,
    /// Its own string table.
    words: *const story.Strings,
    where: *const compile.Where,
};

pub const Options = struct {
    /// In a release a line with no words, or with words made for an older line, is an error; in development it is a
    /// warning, and the story's own words stand in where there are none.
    mode: check.Mode = .development,
    /// The most columns a line and a choice may take, as the story's own are held to.
    width: check.Width = .{},
};

/// How much of a file is translated.
pub const Count = struct {
    lines: usize = 0,
    /// Those with words, `older` among them.
    translated: usize = 0,
    /// Those whose words were made for an older line.
    older: usize = 0,

    /// Of the entries whose lines are in the story.
    pub fn of(entries: []const Entry) Count {
        var c: Count = .{};
        for (entries) |e| if (!e.obsolete) {
            c.lines += 1;
            c.translated += @intFromBool(e.words.len > 0);
            c.older += @intFromBool(e.older and e.words.len > 0);
        };
        return c;
    }
};

/// Every line of the story as an entry with no words yet, in the order the story is written: its id, its template,
/// where it is written, who says it and how, and what each of its places holds. The story's lines have their ids, as
/// a release's do: one a development build derived moves with its words. What it borrows is the story's, or on
/// `arena`.
pub fn untranslated(arena: Allocator, s: Source) error{OutOfMemory}![]const Entry {
    const uses = try usesOf(arena, s);
    var out: std.ArrayList(Entry) = try .initCapacity(arena, s.words.len());
    var listed: std.AutoHashMapUnmanaged(LineId, void) = .empty;
    for (s.where.lines) |l| {
        if ((try listed.getOrPut(arena, l.line)).found_existing) continue;
        try out.append(arena, try entryOf(arena, s, &uses, l.line, l.span) orelse continue);
    }
    // a package's own words, written nowhere in the story's files
    for (0..s.words.len()) |i| {
        const id = idOf(s.words.at(@intCast(i)).id_text) orelse continue; // safe: below a u32 count
        if ((try listed.getOrPut(arena, id)).found_existing) continue;
        try out.append(arena, try entryOf(arena, s, &uses, id, .none) orelse continue);
    }
    return out.items;
}

/// The story's lines with the words `old` has for them. A line reworded since keeps its words, marked older with the
/// template they were made for, until a translator puts them right or the line is put back; a line gone from the
/// story keeps its words after all the others, marked obsolete, and takes them up again if it comes back. The
/// translator's notes and flags stay.
pub fn update(arena: Allocator, s: Source, old: ?*const File) error{OutOfMemory}![]const Entry {
    const now = try untranslated(arena, s);
    const had = (old orelse return now).entries;
    var by_id: std.StringHashMapUnmanaged(*const Entry) = .empty;
    for (had) |*e| {
        const slot = try by_id.getOrPut(arena, e.id);
        if (!slot.found_existing or slot.value_ptr.*.obsolete) slot.value_ptr.* = e;
    }
    var out: std.ArrayList(Entry) = .empty;
    var told: std.StringHashMapUnmanaged(void) = .empty;
    for (now) |n| {
        try told.put(arena, n.id, {});
        var e = n;
        if (by_id.get(n.id)) |o| {
            e.notes = o.notes;
            e.flags = o.flags;
            if (o.words.len > 0) {
                e.words = o.words;
                const made_for = if (o.older) o.before else o.source;
                e.older = if (made_for) |m| !std.mem.eql(u8, m, n.source) else true;
                // words marked not sure, by a translator who did not say for what line, stay so
                e.before = if (!e.older) null else made_for orelse if (std.mem.eql(u8, o.source, n.source)) null else o.source;
            }
        }
        try out.append(arena, e);
    }
    for (had) |*o| {
        if (o.words.len == 0 or told.contains(o.id) or by_id.get(o.id) != o) continue;
        var e = o.*;
        e.obsolete = true;
        e.about = &.{};
        e.places = &.{};
        try out.append(arena, e);
    }
    return out.items;
}

/// The string table `file` gives the story, held to it: what is wrong is in `diags`, each at the words, or at the
/// line of the story that has none, as `Options.mode` weighs it; null where one is an error. The caller owns it.
/// The files `diags` places are the story's, then `file.source` by the number it was read with.
pub fn table(gpa: Allocator, diags: *syntax.Diagnostics, s: Source, file: *const File, options: Options) error{ OutOfMemory, TooLarge }!?[]u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const before = diags.errors();
    var h: Holding = .{ .arena = arena.allocator(), .gpa = gpa, .diags = diags, .s = s, .file = file, .options = options, .uses = try usesOf(arena.allocator(), s) };
    const locale = try h.locale();
    var words: std.AutoHashMapUnmanaged(LineId, []const u8) = .empty;
    for (file.entries) |*e| if (!e.obsolete) if (try h.entry(e)) |said| try words.put(h.arena, said.id, said.words);
    const lines = try h.arena.alloc(story.Line, s.words.len());
    var len: usize = 0;
    for (s.where.lines) |l| if (!words.contains(l.line)) {
        try h.lacks(l.line, l.span);
        try words.put(h.arena, l.line, s.words.template(l.line) orelse continue);
    };
    for (0..lines.len) |i| {
        const at = s.words.at(@intCast(i)); // safe: below a u32 count
        const id = idOf(at.id_text) orelse continue;
        const said = words.get(id) orelse blk: {
            try h.lacks(id, .none);
            break :blk at.template;
        };
        lines[len] = .{ .id = id, .id_text = at.id_text, .template = said };
        len += 1;
    }
    if (diags.errors() > before) return null;
    return story.writeStrings(gpa, lines[0..len], locale, s.story.hash()) catch |e| switch (e) {
        error.OutOfMemory, error.TooLarge => |refused| return refused,
        error.DuplicateLineId => unreachable, // unreachable: a string table's ids are in ascending order, none twice
    };
}

// What a line of the string table is of, in the graph.
const Use = struct {
    of: enum { line, choice, name, note, tag, other } = .other,
    speaker: ?story.CastId = null,
    /// The key of the tag it is a value of.
    key: []const u8 = "",
    tags: story.Range = .empty,
    slots: story.Range = .empty,
};

const Uses = std.AutoHashMapUnmanaged(LineId, Use);

fn usesOf(arena: Allocator, s: Source) error{OutOfMemory}!Uses {
    const g = s.story;
    var out: Uses = .empty;
    for (0..g.len(.nodes)) |i| {
        const n = g.node(.fromRaw(@intCast(i))); // safe: below a u32 count
        if (n.step != .line) continue;
        const t = g.text(n.step.line.text);
        try out.put(arena, t.line, .{ .of = .line, .speaker = n.step.line.speaker, .tags = n.tags, .slots = t.slots });
    }
    for (0..g.len(.choices)) |i| {
        const c = g.choice(@intCast(i)); // safe: below a u32 count
        const t = g.text(c.text);
        try out.put(arena, t.line, .{ .of = .choice, .tags = c.tags, .slots = t.slots });
    }
    for (0..g.len(.cast)) |i| {
        const id: story.CastId = .fromRaw(@intCast(i)); // safe: validated below none16
        const c = g.castMember(id);
        try out.put(arena, c.display, .{ .of = .name, .speaker = id, .tags = c.tags });
        if (c.relation) |r| try out.put(arena, r, .{ .of = .note, .speaker = id });
    }
    for (0..g.len(.tags)) |i| {
        const t = g.tag(@intCast(i)); // safe: below a u32 count
        for (0..t.values.len) |k| if (g.tagValue(t.values.start + @as(u32, @intCast(k))).line) |l| try out.put(arena, l, .{ .of = .tag, .key = t.key }); // safe: below a u32 length
    }
    return out;
}

fn entryOf(arena: Allocator, s: Source, uses: *const Uses, id: LineId, span: syntax.Span) error{OutOfMemory}!?Entry {
    const template = s.words.template(id) orelse return null;
    const use = uses.get(id) orelse Use{};
    var about: std.ArrayList([]const u8) = .empty;
    const who = if (use.speaker) |c| try s.words.words(arena, s.story.castMember(c).display) orelse "" else "";
    try about.append(arena, switch (use.of) {
        .line => try tagged(arena, s, if (use.speaker == null) "narration" else who, use.tags),
        .choice => try tagged(arena, s, "a choice", use.tags),
        .name => try tagged(arena, s, "a speaker's name", use.tags),
        .note => try arena.print("who {s} is, which the game never shows", .{who}),
        .tag => try arena.print("[{s} …]", .{use.key}),
        .other => "a package's words",
    });
    for (0..use.slots.len) |k| {
        const sl = s.story.slot(use.slots.start + @as(u32, @intCast(k))); // safe: below max_slots
        try about.append(arena, try arena.print("{{{d}}}: {s}", .{ k, holds(s, sl) }));
    }
    const at = placed(s.files, span);
    return .{
        .id = s.words.idText(id) orelse return null,
        .source = template,
        .about = about.items,
        .places = if (at) |p| try arena.dupe([]const u8, &.{try arena.print("{s}:{d}", .{ s.files[span.file].path, p.line })}) else &.{},
    };
}

// `Ada [quietly] [at 9.5]`: what a line is, and what the game is told with it, its id aside.
fn tagged(arena: Allocator, s: Source, what: []const u8, tags: story.Range) error{OutOfMemory}![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(arena, what);
    for (0..tags.len) |k| {
        const t = s.story.tag(tags.start + @as(u32, @intCast(k))); // safe: below a u32 length
        if (std.mem.eql(u8, t.key, "id")) continue;
        try out.print(arena, " [{s}", .{t.key});
        for (0..t.values.len) |v| {
            try out.print(arena, "{s} {s}", .{ if (v > 0) "," else "", s.story.tagValue(t.values.start + @as(u32, @intCast(v))).text }); // safe: below a u32 length
        }
        try out.append(arena, ']');
    }
    return out.items;
}

// What a place holds, as the writer wrote it: the value, the condition, what a number or a gender is of.
fn holds(s: Source, sl: story.Slot) []const u8 {
    return switch (sl.kind) {
        .sequence => "seq",
        .cycle => "cycle",
        .once => "once",
        .shuffle => "shuffle",
        .value, .choose, .plural, .gender => if (s.where.of(.{ .terms = sl.expr })) |span| written(s.files, span) else "",
    };
}

fn placed(files: []const ast.File, span: syntax.Span) ?syntax.Place {
    if (span.start == syntax.Span.none.start or span.file >= files.len) return null;
    const p = files[span.file].place(span);
    return if (p.line == 0) null else p;
}

// What is written at `span`, where it is words of one row.
fn written(files: []const ast.File, span: syntax.Span) []const u8 {
    const p = placed(files, span) orelse return "";
    const rows = files[span.file].rows;
    if (p.line > rows.len) return "";
    const row = rows[p.line - 1];
    const from = row.start + row.indent;
    if (span.start < from or span.end < span.start or span.end - from > row.text.len) return "";
    return row.text[span.start - from .. span.end - from];
}

// A file being held to the story.
const Holding = struct {
    arena: Allocator,
    gpa: Allocator,
    diags: *syntax.Diagnostics,
    s: Source,
    file: *const File,
    options: Options,
    uses: Uses,

    const Said = struct { id: LineId, words: []const u8 };

    fn err(h: *Holding, span: syntax.Span, comptime fmt: []const u8, args: anytype) error{OutOfMemory}!void {
        try h.diags.add(h.gpa, span, .err, fmt, args);
    }

    // What is only unfinished: an error in a release.
    fn unfinished(h: *Holding, span: syntax.Span, comptime fmt: []const u8, args: anytype) error{OutOfMemory}!void {
        try h.diags.add(h.gpa, span, if (h.options.mode == .release) .err else .warning, fmt, args);
    }

    // The language, as the string table keeps it: a BCP 47 tag, where gettext's joins its parts with `_`.
    fn locale(h: *Holding) error{OutOfMemory}![]const u8 {
        const language = h.file.head.language;
        const at = if (h.file.head.span.start == syntax.Span.none.start) h.start() else h.file.head.span;
        if (language.len == 0) {
            try h.err(at, "this file does not say its language: its header has a row `Language: fr`", .{});
            return "";
        }
        const out = try h.arena.dupe(u8, language);
        std.mem.replaceScalar(u8, out, '_', '-');
        for (out) |c| if (!std.ascii.isAlphanumeric(c) and c != '-') {
            try h.err(at, "`{s}` is not a language's tag: letters, digits and `-`, as `fr` and `pt-BR`", .{language});
            break;
        };
        return out;
    }

    fn start(h: *const Holding) syntax.Span {
        return .{ .file = h.file.source.span.file, .start = h.file.source.span.start, .end = h.file.source.span.start };
    }

    // The words an entry gives its line, or the story's own where it gives none that serve; null for no line's.
    fn entry(h: *Holding, e: *const Entry) error{OutOfMemory}!?Said {
        const id = h.lineOf(e.id) orelse {
            try h.diags.add(h.gpa, e.span, .warning, "`{s}` is no line of the story: `riverrun translate` puts its words by", .{e.id});
            return null;
        };
        const template = h.s.words.template(id) orelse return null;
        const own: Said = .{ .id = id, .words = template };
        if (e.words.len == 0) {
            if (template.len > 0) try h.unfinished(e.words_span, "`{s}` has no words yet: `{s}`", .{ e.id, template });
            return own;
        }
        const older = e.older or !std.mem.eql(u8, e.source, template);
        if (e.older) {
            try h.unfinished(e.words_span, "these words are marked `fuzzy`, made for an older line or not sure: the line is `{s}`; put them right and take the mark away", .{template});
        } else if (older) {
            try h.unfinished(e.words_span, "these words were made for an older line, `{s}`, which is now `{s}`: `riverrun translate` brings the file up to date", .{ e.source, template });
        }
        const use = h.uses.get(id) orelse Use{};
        const shapes = try h.arena.alloc(story.template.Shape, use.slots.len);
        for (shapes, 0..) |*shape, k| {
            const sl = h.s.story.slot(use.slots.start + @as(u32, @intCast(k))); // safe: below max_slots
            shape.* = .{ .kind = sl.kind, .arity = sl.arity };
        }
        story.template.validate(e.words, shapes) catch |why| {
            // words made for an older line were said to be, and the line's own stand in
            if (!older) try h.misfit(e, use, why);
            return own;
        };
        try h.fits(e, use);
        if (!try h.marks(e, template, older)) return own;
        return .{ .id = id, .words = e.words };
    }

    fn lineOf(h: *const Holding, id_text: []const u8) ?LineId {
        const id = idOf(id_text) orelse return null;
        const have = h.s.words.idText(id) orelse return null;
        return if (std.mem.eql(u8, have, id_text)) id else null;
    }

    fn misfit(h: *Holding, e: *const Entry, use: Use, why: story.template.Error) error{OutOfMemory}!void {
        const at = e.words_span;
        switch (why) {
            error.BadTemplate => try h.err(at, "a mark is out of place in these words: a place is `{{0}}`, its branches `{{0:…|…}}`, and `\\{{`, `\\}}`, `\\|`, `\\[` and `\\\\` are the marks themselves", .{}),
            error.BadMark => try h.err(at, "a mark in these words is not closed, never ended where it opens, or ends none: `[key]these words[/key]`, `[key/]` at one place, at most {d} open at once, and `\\[` is the mark itself", .{story.template.max_marks}),
            error.NestsTooDeep => try h.err(at, "places nest deeper than {d} in these words", .{story.template.max_depth}),
            error.SlotOutOfRange => try h.err(at, "these words use a place the line has not: it has {s}", .{try h.forms(use)}),
            error.SlotMisused, error.WrongBranches => try h.err(at, "these words use a place as the line does not: it has {s}", .{try h.forms(use)}),
            error.BadCategory => try h.err(at, "the branches a number or a gender chooses are labelled, each once and `other` among them: a number's {s}; a gender's {s}", .{
                try std.mem.join(h.arena, ", ", &story.template.plural_categories),
                try std.mem.join(h.arena, ", ", &story.template.gender_categories),
            }),
        }
    }

    // The marks a translation's words have against the line's: one the line has not is an error, one left out a
    // warning. Whether they are the line's. Words made for an older line have marks of its own, and that was said.
    fn marks(h: *Holding, e: *const Entry, template: []const u8, older: bool) error{OutOfMemory}!bool {
        const of = try h.marksOf(template);
        const has = try h.marksOf(e.words);
        for (has) |m| if (!among(of, m)) {
            if (!older) try h.err(e.words_span, "`{s}` marks these words, and the line has no such mark: it has {s}", .{ m, if (of.len == 0) "none" else try std.mem.join(h.arena, ", ", of) });
            return false;
        };
        if (!older) for (of) |m| if (!among(has, m)) try h.diags.add(h.gpa, e.words_span, .warning, "the line is marked `{s}`, and these words are not", .{m});
        return true;
    }

    // Each mark a validated template opens or stands, written one way, once.
    fn marksOf(h: *Holding, template: []const u8) error{OutOfMemory}![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        var i: usize = 0;
        while (i < template.len) switch (template[i]) {
            '\\' => i += 2,
            '[' => {
                const m = story.template.Mark.at(template, i) orelse unreachable; // unreachable: validated
                i = m.end;
                if (m.form == .close) continue;
                var values: std.ArrayList([]const u8) = .empty;
                var it = m.values();
                while (it.next()) |v| try values.append(h.arena, v);
                var w: std.Io.Writer.Allocating = .init(h.arena);
                story.template.Mark.write(&w.writer, m.form, m.key, values.items) catch return error.OutOfMemory;
                if (!among(out.items, w.written())) try out.append(h.arena, w.written());
            },
            else => i += 1,
        };
        return out.items;
    }

    // A line's places, each as a translation uses it, with what it holds: `{0}` (coins), `{1:…|…}` (met).
    fn forms(h: *Holding, use: Use) error{OutOfMemory}![]const u8 {
        if (use.slots.len == 0) return "none";
        var out: std.ArrayList(u8) = .empty;
        for (0..use.slots.len) |k| {
            const sl = h.s.story.slot(use.slots.start + @as(u32, @intCast(k))); // safe: below max_slots
            if (k > 0) try out.appendSlice(h.arena, ", ");
            try out.print(h.arena, "`{{{d}", .{k});
            switch (sl.kind) {
                .value => {},
                .plural, .gender => try out.appendSlice(h.arena, "?…:…|other:…"),
                .choose, .sequence, .cycle, .once, .shuffle => for (0..sl.arity) |b| try out.appendSlice(h.arena, if (b == 0) ":…" else "|…"),
            }
            try out.print(h.arena, "}}` ({s})", .{holds(h.s, sl)});
        }
        return out.items;
    }

    fn fits(h: *Holding, e: *const Entry, use: Use) error{OutOfMemory}!void {
        const limit = switch (use.of) {
            .line => h.options.width.line,
            .choice => h.options.width.choice,
            else => null,
        } orelse return;
        var i: usize = 0;
        const n = widest(e.words, &i, h.options.width.value orelse 0, false);
        if (n > limit) try h.err(e.words_span, "these words are {d} columns wide, past the game's {d}", .{ n, limit });
    }

    // A line the file has no entry for.
    fn lacks(h: *Holding, id: LineId, span: syntax.Span) error{OutOfMemory}!void {
        const path = h.file.source.path;
        const template = h.s.words.template(id) orelse return;
        const text = h.s.words.idText(id) orelse return;
        if (placed(h.s.files, span) == null) return h.unfinished(h.start(), "this file has nothing for `{s}`, `{s}`: `riverrun translate` adds it", .{ text, template });
        const at = h.s.files[span.file].rowAt(span);
        // an id a development build derived moves with the words, and no translation is kept by it
        if (std.mem.startsWith(u8, text, "~")) return h.unfinished(at, "{s} has no words for this: `riverrun tag` gives it the id a translation is kept by", .{path});
        try h.unfinished(at, "{s} has no words for this (`{s}`): `riverrun translate` adds it", .{ path, text });
    }
};

/// The id of the line `id_text` names: null for a text whose hash is the one no line has.
fn idOf(id_text: []const u8) ?LineId {
    return story.lineId(id_text) catch |err| switch (err) {
        error.LineIdZero => null,
    };
}

fn among(list: []const []const u8, word: []const u8) bool {
    for (list) |w| if (std.mem.eql(u8, w, word)) return true;
    return false;
}

// The columns a validated template takes at its widest, from `i` to its end or its branch's: a value counts `value`,
// and words chosen as the widest of them.
fn widest(t: []const u8, i: *usize, value: usize, in_branch: bool) usize {
    var n: usize = 0;
    while (i.* < t.len) switch (t[i.*]) {
        '\\' => {
            n += columns(t[i.* + 1 ..][0..1]);
            i.* += 2;
        },
        '}' => return n,
        '[' => i.* = (story.template.Mark.at(t, i.*) orelse unreachable).end, // unreachable: validated
        '|' => {
            if (in_branch) return n;
            n += 1;
            i.* += 1;
        },
        '{' => {
            i.* += 1;
            while (std.ascii.isDigit(t[i.*])) i.* += 1;
            const labelled = t[i.*] == '?';
            var most: usize = if (t[i.*] == '}') value else 0;
            while (t[i.*] != '}') {
                i.* += 1;
                if (labelled) i.* = std.mem.findScalarPos(u8, t, i.*, ':').? + 1; // a validated branch has its label
                most = @max(most, widest(t, i, value, true));
            }
            i.* += 1;
            n += most;
        },
        else => {
            const end = std.mem.findAnyPos(u8, t, i.*, "\\{}|[") orelse t.len;
            n += columns(t[i.*..end]);
            i.* = end;
        },
    };
    return n;
}

fn columns(s: []const u8) usize {
    return xenoglyph.width.string(s, .{}).raw();
}

test {
    _ = po;
    _ = @import("translate/translate_test.zig");
}
