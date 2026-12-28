//! A language's file, in gettext's PO form: entries of quoted strings under
//! their keywords, comments before them, a blank row between. The form is
//! the GNU gettext manual's, "The Format of PO Files"; what of it a story
//! needs is kept (`msgctxt`, `msgid`, `msgstr`, the comments `#`, `#.`,
//! `#:`, `#,` and `#|`, and what is obsolete, `#~`), and what it does not is
//! refused by name (plural entries, `domain`). The reader reports every
//! problem where it is and goes on; the writer writes one form, so a file
//! written, read and written again is the same bytes.

const std = @import("std");
const syntax = @import("../syntax.zig");

const ast = syntax.ast;
const Allocator = std.mem.Allocator;
const Placed = syntax.source.Placed;
const Span = syntax.Span;

/// The largest file read.
pub const max_bytes = syntax.max_file;

/// One line of the story in the language.
pub const Entry = struct {
    /// The id text of the line, `msgctxt`: `k7f3a2`, `cast:ada`.
    id: []const u8,
    /// The line's template as it was when the entry was written or brought up to date, `msgid`.
    source: []const u8,
    /// Its template in the language, `msgstr`; empty until it is translated.
    words: []const u8 = "",
    /// The words were made for another line, or are marked as not sure: the flag `fuzzy`.
    older: bool = false,
    /// The template the words were made for, where it is known: `#| msgid`.
    before: ?[]const u8 = null,
    /// The line is gone from the story: every row of the entry begins with `#~`.
    obsolete: bool = false,
    /// What the story says of the line, a row each: who speaks, what each place holds (`#.`).
    about: []const []const u8 = &.{},
    /// Where the line is written, `story/kitchen.river:12` (`#:`).
    places: []const []const u8 = &.{},
    /// The translator's own notes, a row each (`#`).
    notes: []const []const u8 = &.{},
    /// The flags but `fuzzy`, as they are given (`#,`).
    flags: []const []const u8 = &.{},
    /// Where the entry is in its file, from its first keyword to the end of its last string.
    span: Span = .none,
    /// Where its words are.
    words_span: Span = .none,
};

/// What a file says of itself, in the entry whose `msgid` is empty.
pub const Head = struct {
    /// The language as the file gives it: `fr`, `pt_BR`.
    language: []const u8 = "",
    /// Every field of the header, a row each, `Language` among them.
    fields: []const u8 = "",
    notes: []const []const u8 = &.{},
    /// Where the header is; `Span.none` in a file with none.
    span: Span = .none,

    /// A new file's: its language, and that it is UTF-8.
    pub fn init(arena: Allocator, language: []const u8) error{OutOfMemory}!Head {
        return .{ .language = language, .fields = try arena.print("Language: {s}\nMIME-Version: 1.0\nContent-Type: text/plain; charset=UTF-8\nContent-Transfer-Encoding: 8bit\n", .{language}) };
    }
};

/// A file as it was read.
pub const File = struct {
    /// Its path and its rows, for what is reported of it to be placed.
    source: ast.File,
    head: Head,
    entries: []const Entry,
};

/// Reads `text`, the file `path` numbered `file` among those diagnostics name. What is wrong with it is in `diags`,
/// each problem where it is, and what could be read is returned all the same. The texts are borrowed from `text`
/// and `arena`.
pub fn read(arena: Allocator, gpa: Allocator, diags: *syntax.Diagnostics, file: syntax.FileId, path: []const u8, text: []const u8) error{OutOfMemory}!File {
    const none: File = .{ .source = .{ .path = path, .span = .{ .file = file, .start = 0, .end = 0 }, .decls = &.{}, .sections = &.{} }, .head = .{}, .entries = &.{} };
    if (text.len > max_bytes) {
        try diags.add(gpa, none.source.span, .err, "the file is larger than {d} bytes", .{max_bytes});
        return none;
    }
    if (!std.unicode.utf8ValidateSlice(text)) {
        try diags.add(gpa, none.source.span, .err, "the file is not UTF-8: save it as UTF-8", .{});
        return none;
    }
    var r: Reader = .{ .arena = arena, .gpa = gpa, .diags = diags, .file = file };
    var rows: std.ArrayList(ast.Row) = .empty;
    var start: usize = if (std.mem.startsWith(u8, text, syntax.source.byte_order_mark)) syntax.source.byte_order_mark.len else 0;
    while (start < text.len) {
        const newline = std.mem.findScalarPos(u8, text, start, '\n');
        const stop = newline orelse text.len;
        const crlf = newline != null and stop > start and text[stop - 1] == '\r';
        const row: Placed = .{ .text = text[start .. stop - @intFromBool(crlf)], .at = @intCast(start) }; // safe: at most max_bytes
        try rows.append(arena, .{ .start = row.at, .text = row.text, .ending = if (crlf) .crlf else if (newline != null) .lf else .none });
        try r.row(row);
        start = if (newline) |n| n + 1 else text.len;
    }
    try r.finish();
    return .{
        .source = .{
            .path = path,
            .span = .{ .file = file, .start = 0, .end = @intCast(text.len) }, // safe: at most max_bytes
            .rows = rows.items,
            .decls = &.{},
            .sections = &.{},
        },
        .head = r.head,
        .entries = r.entries.items,
    };
}

const Field = enum { none, id, source, words, before, skipped };

const Reader = struct {
    arena: Allocator,
    gpa: Allocator,
    diags: *syntax.Diagnostics,
    file: syntax.FileId,
    head: Head = .{},
    entries: std.ArrayList(Entry) = .empty,
    /// The active entries by id, with where each is.
    ids: std.StringHashMapUnmanaged(Span) = .empty,
    now: Draft = .{},

    // The entry being read: each string gathered as its rows come.
    const Draft = struct {
        id: ?std.ArrayList(u8) = null,
        source: ?std.ArrayList(u8) = null,
        words: ?std.ArrayList(u8) = null,
        before: ?std.ArrayList(u8) = null,
        id_span: Span = .none,
        words_span: Span = .none,
        span: Span = .none,
        field: Field = .none,
        older: bool = false,
        obsolete: bool = false,
        /// Something of it is wrong and was said: it is not an entry.
        bad: bool = false,
        about: std.ArrayList([]const u8) = .empty,
        places: std.ArrayList([]const u8) = .empty,
        notes: std.ArrayList([]const u8) = .empty,
        flags: std.ArrayList([]const u8) = .empty,

        fn begun(d: *const Draft) bool {
            return d.id != null or d.source != null or d.words != null or d.bad;
        }
    };

    fn err(r: *Reader, at: Placed, comptime fmt: []const u8, args: anytype) error{OutOfMemory}!void {
        r.now.bad = true;
        try r.diags.add(r.gpa, at.span(r.file), .err, fmt, args);
    }

    fn row(r: *Reader, whole: Placed) error{OutOfMemory}!void {
        const at = blankless(whole);
        if (at.text.len == 0) {
            if (r.now.begun()) try r.finish();
            return;
        }
        if (at.text[0] != '#') return r.keyword(at, false);
        // a comment after an entry's strings is the next entry's
        const obsolete = std.mem.startsWith(u8, at.text, "#~");
        if (!obsolete) {
            if (r.now.words != null or (r.now.obsolete and r.now.begun())) try r.finish();
            return r.comment(at);
        }
        if (r.now.begun() and !r.now.obsolete) try r.finish();
        const rest = blankless(at.from(2));
        if (rest.text.len == 0) return;
        if (rest.text[0] == '|') {
            if (r.now.words != null) try r.finish();
            return r.previous(blankless(rest.from(1)));
        }
        try r.keyword(rest, true);
    }

    fn comment(r: *Reader, at: Placed) error{OutOfMemory}!void {
        const a = r.arena;
        const mark: u8 = if (at.text.len > 1) at.text[1] else ' ';
        switch (mark) {
            '.' => try r.now.about.append(a, spaceless(at.text[2..])),
            ':' => {
                var rest = std.mem.trim(u8, at.text[2..], " \t");
                while (rest.len > 0) {
                    // a path with a space in it stands between U+2068 and U+2069
                    const isolated = std.mem.startsWith(u8, rest, "\u{2068}");
                    const end = if (isolated) (std.mem.find(u8, rest, "\u{2069}") orelse rest.len) else (std.mem.findAny(u8, rest, " \t") orelse rest.len);
                    try r.now.places.append(a, if (isolated) rest["\u{2068}".len..end] else rest[0..end]);
                    rest = std.mem.trimStart(u8, rest[if (isolated) @min(rest.len, end + "\u{2069}".len) else end..], " \t");
                }
            },
            ',' => {
                var flags = std.mem.splitScalar(u8, at.text[2..], ',');
                while (flags.next()) |f| {
                    const flag = std.mem.trim(u8, f, " \t");
                    if (std.mem.eql(u8, flag, "fuzzy")) r.now.older = true else if (flag.len > 0) try r.now.flags.append(a, flag);
                }
            },
            '|' => try r.previous(blankless(at.from(2))),
            else => try r.now.notes.append(a, spaceless(at.text[1..])),
        }
    }

    // `#| msgid "…"`: what the words were made for. The `msgctxt` before it says nothing an id does not.
    fn previous(r: *Reader, at: Placed) error{OutOfMemory}!void {
        if (at.text.len > 0 and at.text[0] == '"') {
            if (r.now.field == .before) _ = try r.string(&r.now.before.?, at);
            return;
        }
        const word, const rest = split(at);
        if (!std.mem.eql(u8, word.text, "msgid")) {
            r.now.field = .skipped;
            return;
        }
        r.now.field = .before;
        r.now.before = @as(std.ArrayList(u8), .empty);
        _ = try r.string(&r.now.before.?, rest);
    }

    fn keyword(r: *Reader, at: Placed, obsolete: bool) error{OutOfMemory}!void {
        if (at.text[0] == '"') {
            const into = switch (r.now.field) {
                .id => &r.now.id.?,
                .source => &r.now.source.?,
                .words => &r.now.words.?,
                .none, .before => return r.err(at, "this string is no keyword's: `msgctxt`, `msgid` and `msgstr` each begin one", .{}),
                .skipped => return,
            };
            const end = try r.string(into, at);
            if (r.now.field == .words) r.now.words_span.end = end;
            r.now.span.end = end;
            return;
        }
        const word, const rest = split(at);
        const field: Field = if (std.mem.eql(u8, word.text, "msgctxt")) .id else if (std.mem.eql(u8, word.text, "msgid")) .source else if (std.mem.eql(u8, word.text, "msgstr")) .words else {
            const plural = std.mem.eql(u8, word.text, "msgid_plural") or std.mem.startsWith(u8, word.text, "msgstr[");
            const known = r.now.field == .skipped;
            r.now.field = .skipped;
            if (plural and known) return;
            if (plural) return r.err(word, "a plural entry is not one of a story's: words that change with a number stand in the line itself, `{{0?one: … |other: …}}`", .{});
            return r.err(word, "`{s}` is no keyword of a story's translation: an entry is `msgctxt`, `msgid` and `msgstr`", .{word.text});
        };
        // a keyword that comes before the one read last begins the next entry
        const next = switch (field) {
            .id => r.now.id != null or r.now.source != null or r.now.words != null,
            .source => r.now.source != null or r.now.words != null,
            else => false,
        };
        if (next) try r.finish();
        if (field == .words and r.now.words != null) return r.err(word, "this entry has a `msgstr` already", .{});
        if (!r.now.begun()) r.now.span = at.span(r.file);
        r.now.obsolete = obsolete;
        r.now.field = field;
        const into = switch (field) {
            .id => &r.now.id,
            .source => &r.now.source,
            else => &r.now.words,
        };
        into.* = @as(std.ArrayList(u8), .empty);
        const end = try r.string(&into.*.?, rest);
        const span: Span = .{ .file = r.file, .start = rest.at, .end = end };
        switch (field) {
            .id => r.now.id_span = span,
            .words => r.now.words_span = span,
            else => {},
        }
        r.now.span.end = end;
    }

    // One quoted string, what is between its quotes added to `into`: where it ends in the file.
    fn string(r: *Reader, into: *std.ArrayList(u8), given: Placed) error{OutOfMemory}!u32 {
        const at = blankless(given);
        const t = at.text;
        const end = at.span(r.file).end;
        if (t.len == 0 or t[0] != '"') {
            try r.err(at, "a string stands here, between quotes", .{});
            return end;
        }
        var i: usize = 1;
        while (i < t.len) : (i += 1) switch (t[i]) {
            '"' => {
                if (i + 1 < t.len) try r.err(at.from(i + 1), "nothing stands after a string on its row", .{});
                return end;
            },
            '\\' => {
                i += 1;
                const c: u8 = if (i == t.len) 0 else switch (t[i]) {
                    'n' => '\n',
                    't' => '\t',
                    'r' => '\r',
                    'a' => 0x07,
                    'b' => 0x08,
                    'f' => 0x0c,
                    'v' => 0x0b,
                    '"', '\\' => t[i],
                    else => 0,
                };
                if (c == 0) {
                    try r.err(at.cut(i - 1, @min(i + 1, t.len)), "this is no escape of a string: `\\n`, `\\t`, `\\r`, `\\\"` and `\\\\` are", .{});
                    if (i == t.len) return end;
                    continue;
                }
                try into.append(r.arena, c);
            },
            else => |c| try into.append(r.arena, c),
        };
        try r.err(at, "this string is not closed: `\"` ends it", .{});
        return end;
    }

    // The entry read, entered; what it lacks reported.
    fn finish(r: *Reader) error{OutOfMemory}!void {
        const d = r.now;
        r.now = .{};
        if (!d.begun() or d.bad) return;
        const at = d.span;
        const source = (d.source orelse return r.diags.add(r.gpa, at, .err, "this entry has no `msgid`, the line it translates", .{})).items;
        const words = (d.words orelse return r.diags.add(r.gpa, at, .err, "this entry has no `msgstr`, its words in the language", .{})).items;
        const id = (d.id orelse {
            if (source.len > 0) return r.diags.add(r.gpa, at, .err, "this entry has no `msgctxt`, the id of its line: `riverrun translate` writes it", .{});
            return r.header(&d, words);
        }).items;
        if (!d.obsolete) {
            const have = try r.ids.getOrPut(r.arena, id);
            if (have.found_existing) return r.diags.add(r.gpa, d.id_span, .err, "`{s}` is translated twice in this file", .{id});
            have.value_ptr.* = at;
        }
        try r.entries.append(r.arena, .{
            .id = id,
            .source = source,
            .words = words,
            .older = d.older,
            .before = if (d.before) |b| b.items else null,
            .obsolete = d.obsolete,
            .about = d.about.items,
            .places = d.places.items,
            .notes = d.notes.items,
            .flags = d.flags.items,
            .span = at,
            .words_span = d.words_span,
        });
    }

    fn header(r: *Reader, d: *const Draft, fields: []const u8) error{OutOfMemory}!void {
        if (r.head.span.start != Span.none.start) return r.diags.add(r.gpa, d.span, .err, "this file has a header already", .{});
        r.head = .{ .fields = fields, .notes = d.notes.items, .span = d.span };
        var rows = std.mem.splitScalar(u8, fields, '\n');
        while (rows.next()) |f| {
            const name, const value = std.mem.cutScalar(u8, f, ':') orelse continue;
            const v = std.mem.trim(u8, value, " \t");
            if (std.ascii.eqlIgnoreCase(name, "language")) r.head.language = v;
            if (std.ascii.eqlIgnoreCase(name, "content-type")) {
                _, const charset = std.mem.cut(u8, v, "charset=") orelse continue;
                if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, charset, " \t;"), "utf-8")) {
                    try r.diags.add(r.gpa, d.words_span, .err, "this file says it is written in {s}: a translation is read as UTF-8", .{charset});
                }
            }
        }
    }
};

fn split(at: Placed) struct { Placed, Placed } {
    const end = std.mem.findAny(u8, at.text, " \t\"") orelse at.text.len;
    return .{ at.to(end), blankless(at.from(end)) };
}

fn blankless(p: Placed) Placed {
    var a: usize = 0;
    while (a < p.text.len and (p.text[a] == ' ' or p.text[a] == '\t')) a += 1;
    var b = p.text.len;
    while (b > a and (p.text[b - 1] == ' ' or p.text[b - 1] == '\t')) b -= 1;
    return p.cut(a, b);
}

// A comment's words: after the one space its mark is followed by.
fn spaceless(s: []const u8) []const u8 {
    return if (s.len > 0 and s[0] == ' ') s[1..] else s;
}

/// Writes a file: its header, then each entry in the order given.
pub fn write(w: *std.Io.Writer, head: Head, entries: []const Entry) std.Io.Writer.Error!void {
    for (head.notes) |n| try note(w, "#", n);
    try w.writeAll("msgid \"\"\n");
    try strings(w, "", "msgstr", head.fields);
    for (entries) |e| {
        try w.writeByte('\n');
        for (e.notes) |n| try note(w, "#", n);
        for (e.about) |n| try note(w, "#.", n);
        for (e.places) |p| {
            const isolated = std.mem.findAny(u8, p, " \t") != null;
            try w.print("#: {s}{s}{s}\n", .{ if (isolated) "\u{2068}" else "", p, if (isolated) "\u{2069}" else "" });
        }
        if (e.older or e.flags.len > 0) {
            try w.writeByte('#');
            if (e.older) try w.writeAll(", fuzzy");
            for (e.flags) |f| try w.print(", {s}", .{f});
            try w.writeByte('\n');
        }
        const gone = if (e.obsolete) "#~ " else "";
        if (e.before) |b| try strings(w, if (e.obsolete) "#~| " else "#| ", "msgid", b);
        try strings(w, gone, "msgctxt", e.id);
        try strings(w, gone, "msgid", e.source);
        try strings(w, gone, "msgstr", e.words);
    }
}

fn note(w: *std.Io.Writer, mark: []const u8, words: []const u8) std.Io.Writer.Error!void {
    try w.writeAll(mark);
    if (words.len > 0) try w.print(" {s}", .{words});
    try w.writeByte('\n');
}

// A keyword and its string: on its row, or where it holds a line ending before its last byte, a row a line.
fn strings(w: *std.Io.Writer, before: []const u8, name: []const u8, value: []const u8) std.Io.Writer.Error!void {
    try w.print("{s}{s} ", .{ before, name });
    const first = std.mem.findScalar(u8, value, '\n') orelse value.len;
    if (first + 1 >= value.len) {
        try quoted(w, value);
        return w.writeByte('\n');
    }
    try w.writeAll("\"\"\n");
    var rest = value;
    while (rest.len > 0) {
        const end = if (std.mem.findScalar(u8, rest, '\n')) |n| n + 1 else rest.len;
        try w.writeAll(before);
        try quoted(w, rest[0..end]);
        try w.writeByte('\n');
        rest = rest[end..];
    }
}

fn quoted(w: *std.Io.Writer, value: []const u8) std.Io.Writer.Error!void {
    try w.writeByte('"');
    for (value) |c| switch (c) {
        '\n' => try w.writeAll("\\n"),
        '\t' => try w.writeAll("\\t"),
        '\r' => try w.writeAll("\\r"),
        0x07 => try w.writeAll("\\a"),
        0x08 => try w.writeAll("\\b"),
        0x0c => try w.writeAll("\\f"),
        0x0b => try w.writeAll("\\v"),
        '"', '\\' => {
            try w.writeByte('\\');
            try w.writeByte(c);
        },
        else => try w.writeByte(c),
    };
    try w.writeByte('"');
}

test {
    _ = @import("po_test.zig");
}
