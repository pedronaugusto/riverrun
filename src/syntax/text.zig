//! Text: what a line or a choice says. Literal runs, `{fact}` for a value,
//! `{ condition: these words | those words }` for words chosen by a
//! condition, and `{seq: a | b | c}`, `{cycle: …}`, `{once: …}` and
//! `{shuffle: …}` for alternatives, and `{ count as one: pelt | other: pelts }`
//! for words chosen by a plural category or a gender. `[wave]these[/wave]`
//! marks some of the words for the game, and `[pause/]` one place in them;
//! what a run of words opens it ends. `\{`, `\}`, `\[`, `\]`, `\^` and `\#`
//! are the marks themselves.

const std = @import("std");
const expect = @import("shakedown").expect;
const ast = @import("ast.zig");
const source = @import("source.zig");
const expr = @import("expr.zig");
const brackets = @import("brackets.zig");
const aegis = @import("aegis");

pub const Error = expr.Error;

/// How deep braces nest in words: as deep as the string table's templates nest branches. A brace past it is
/// refused where it opens, so reading words, and everything that walks what they read to, recurses no deeper.
pub const max_nesting = 8;

/// The most marks open at once in a run of words: as many as the string table's templates hold open.
pub const max_marks = 16;

/// Reads `words`, of file `file`, into its pieces, each placed where it is written. A problem is reported to `diags`
/// and read past: a stray mark as the byte it is, braces not closed or nested too deep as a value that is `.broken`,
/// to the end of the words.
pub fn parse(arena: std.mem.Allocator, gpa: std.mem.Allocator, diags: *source.Diagnostics, file: source.FileId, words: source.Placed) Error!ast.Text {
    const text = words.text;
    if (tooDeep(text)) |at| {
        try diags.add(gpa, words.cut(at, at + 1).span(file), .err, "braces nest deeper than {d} here", .{max_nesting});
        return arena.dupe(ast.Piece, &.{hole(words.span(file))});
    }
    var pieces: std.ArrayList(ast.Piece) = .empty;
    var lit: std.ArrayList(u8) = .empty;
    var open: Open = .{};
    // where the literal run being gathered starts
    var run: usize = 0;
    var i: usize = 0;
    while (i < text.len) {
        const c = text[i];
        if (width(text, i) == 2) {
            try lit.append(arena, text[i + 1]);
            i += 2;
            continue;
        }
        if (c == '}') {
            try diags.add(gpa, words.cut(i, i + 1).span(file), .err, "`}}` has no `{{` before it", .{});
        }
        if (c == '#' and (i == 0 or text[i - 1] == ' ') and (i + 1 == text.len or text[i + 1] == ' ')) {
            try diags.add(gpa, words.cut(i, i + 1).span(file), .err, "`#` tags are gone: write `[key value]` on a row under the line, or `\\#` for the mark", .{});
        }
        const bracket = if (c == '[') brackets.close(text[i..]) else null;
        if (c == '[' and bracket == null) {
            try diags.add(gpa, words.cut(i, i + 1).span(file), .err, "`[` is not closed: a bracket among a line's words is `[key]these words[/key]` or `[key/]`, and `\\[` writes the mark itself", .{});
        }
        if (bracket) |n| {
            const end = i + n + 1;
            if (lit.items.len > 0) try pieces.append(arena, .{ .span = words.cut(run, i).span(file), .kind = .{ .literal = try lit.toOwnedSlice(arena) } });
            if (try brackets.mark(arena, gpa, diags, file, words.cut(i, end))) |m| {
                try pieces.append(arena, .{ .span = m.tag.span, .kind = .{ .mark = m } });
                try open.take(gpa, diags, m);
            }
            i = end;
            run = i;
            continue;
        }
        if (c != '{') {
            try lit.append(arena, c);
            i += 1;
            continue;
        }
        if (lit.items.len > 0) {
            try pieces.append(arena, .{ .span = words.cut(run, i).span(file), .kind = .{ .literal = try lit.toOwnedSlice(arena) } });
        }
        const close = matching(text, i) orelse {
            try diags.add(gpa, words.cut(i, i + 1).span(file), .err, "`{{` is not closed", .{});
            try pieces.append(arena, hole(words.from(i).span(file)));
            // what would end a mark may be among them
            open.len = 0;
            break;
        };
        try pieces.append(arena, .{ .span = words.cut(i, close + 1).span(file), .kind = try braced(arena, gpa, diags, file, words.cut(i + 1, close)) });
        i = close + 1;
        run = i;
    }
    if (lit.items.len > 0) try pieces.append(arena, .{ .span = words.cut(run, text.len).span(file), .kind = .{ .literal = try lit.toOwnedSlice(arena) } });
    try open.finish(gpa, diags);
    return pieces.toOwnedSlice(arena);
}

// Words that could not be read, as a value nothing is known of.
fn hole(span: source.Span) ast.Piece {
    return .{ .span = span, .kind = .{ .value = .{ .span = span, .kind = .{ .broken = null } } } };
}

// The marks a run of words has opened and not ended.
const Open = struct {
    tags: [max_marks]ast.Tag = undefined,
    len: usize = 0,
    /// Those past the most, said once.
    past: bool = false,

    fn take(o: *Open, gpa: std.mem.Allocator, diags: *source.Diagnostics, m: ast.Mark) error{OutOfMemory}!void {
        switch (m.form) {
            .point => {},
            .open => {
                if (o.len == max_marks) {
                    if (!o.past) try diags.add(gpa, m.tag.span, .err, "more than {d} marks are open at once here", .{max_marks});
                    o.past = true;
                    return;
                }
                o.tags[o.len] = m.tag;
                o.len += 1;
            },
            .close => {
                var i = o.len;
                while (i > 0) {
                    i -= 1;
                    if (!std.mem.eql(u8, o.tags[i].key.text, m.tag.key.text)) continue;
                    @memmove(o.tags[i .. o.len - 1], o.tags[i + 1 .. o.len]);
                    o.len -= 1;
                    return;
                }
                if (!o.past) try diags.add(gpa, m.tag.span, .err, "`[/{s}]` ends nothing: no `[{s}]` is open before it in these words", .{ m.tag.key.text, m.tag.key.text });
            },
        }
    }

    fn finish(o: *const Open, gpa: std.mem.Allocator, diags: *source.Diagnostics) error{OutOfMemory}!void {
        for (o.tags[0..o.len]) |t| {
            try diags.add(gpa, t.span, .err, "`[{s}]` is never ended in these words: `[/{s}]` ends it, and `[{s}/]` marks one place; a tag stands on a row of brackets alone, under what it describes", .{ t.key.text, t.key.text, t.key.text });
        }
    }
};

// What is between braces: a selection, alternatives, `cond: a | b`, or a value.
fn braced(arena: std.mem.Allocator, gpa: std.mem.Allocator, diags: *source.Diagnostics, file: source.FileId, inner: source.Placed) Error!ast.Piece.Kind {
    if (selectionAt(inner.text)) |at| return switch (at) {
        .as => |k| selected(arena, gpa, diags, file, inner, k),
        .arrow => |k| {
            try diags.add(gpa, inner.cut(k, k + 2).span(file), .err, "a selection is `{{n as one: … | other: …}}`: `as`, not `->`", .{});
            return selected(arena, gpa, diags, file, inner, k);
        },
    };
    if (colonIn(inner.text)) |colon| {
        if (alternativesOf(std.mem.trim(u8, inner.text[0..colon], " "))) |kind| {
            var options: std.ArrayList(ast.Text) = .empty;
            var start = colon + 1;
            while (barAfter(inner.text, start)) |i| : (start = i + 1) {
                try options.append(arena, try parse(arena, gpa, diags, file, inner.cut(start, i).trim()));
            }
            try options.append(arena, try parse(arena, gpa, diags, file, inner.from(start).trim()));
            return .{ .alternatives = .{ .kind = kind, .options = try options.toOwnedSlice(arena) } };
        }
        const cond = try expr.parse(arena, gpa, diags, file, inner.to(colon).trim());
        const rest = inner.from(colon + 1);
        const bar = barAfter(rest.text, 0);
        const a = if (bar) |x| rest.to(x) else rest;
        const b = if (bar) |x| rest.from(x + 1) else rest.from(rest.text.len);
        return .{ .choose = .{
            .cond = cond.*,
            .then = try parse(arena, gpa, diags, file, a.trim()),
            .otherwise = try parse(arena, gpa, diags, file, b.trim()),
        } };
    }
    return .{ .value = (try expr.parse(arena, gpa, diags, file, inner.trim())).* };
}

const Selection = union(enum) {
    /// `as` at this index.
    as: usize,
    /// The first syntax's `->` at this index.
    arrow: usize,
};

// Where ` as ` opens a selection: before any `:` or `|`, outside braces; or where the first syntax's `->` did.
fn selectionAt(inner: []const u8) ?Selection {
    var depth: usize = 0;
    var marks: Marks = .{ .text = inner, .expression = true };
    while (marks.next()) |i| switch (inner[i]) {
        '{' => depth += 1,
        '}' => depth -|= 1,
        ':', '|' => if (depth == 0) return null,
        '-' => if (depth == 0 and i + 1 < inner.len and inner[i + 1] == '>') return .{ .arrow = i },
        ' ' => if (depth == 0 and std.mem.startsWith(u8, inner[i..], " as ")) return .{ .as = i + 1 },
        else => {},
    };
    return null;
}

// `operand as label: words | label: words`, its `as` at `at`; an `->` in its place, already refused, is as long.
fn selected(arena: std.mem.Allocator, gpa: std.mem.Allocator, diags: *source.Diagnostics, file: source.FileId, inner: source.Placed, at: usize) Error!ast.Piece.Kind {
    const operand = try expr.parse(arena, gpa, diags, file, inner.to(at).trim());
    var branches: std.ArrayList(ast.Branch) = .empty;
    var start = at + 2;
    while (barAfter(inner.text, start)) |i| : (start = i + 1) {
        try branches.append(arena, try branch(arena, gpa, diags, file, inner.cut(start, i)));
    }
    try branches.append(arena, try branch(arena, gpa, diags, file, inner.from(start)));
    return .{ .select = .{ .operand = operand.*, .branches = try branches.toOwnedSlice(arena) } };
}

// `label: words`
fn branch(arena: std.mem.Allocator, gpa: std.mem.Allocator, diags: *source.Diagnostics, file: source.FileId, raw: source.Placed) Error!ast.Branch {
    const whole = raw.trim();
    const colon = std.mem.findScalar(u8, whole.text, ':');
    const label = whole.to(colon orelse 0).trim();
    if (label.text.len == 0) try diags.add(gpa, whole.span(file), .err, "a branch of a selection is `label: words`: `one: pelt`, `feminine: she`", .{});
    return .{
        .span = whole.span(file),
        .label = .{ .text = label.text, .span = label.span(file) },
        .text = try parse(arena, gpa, diags, file, whole.from(if (colon) |k| k + 1 else 0).trim()),
    };
}

/// The alternatives a word before `:` names, if it names one: these four words are the language's.
pub fn alternativesOf(word: []const u8) ?ast.Alternatives {
    inline for (.{ "seq", "cycle", "once", "shuffle" }, .{ ast.Alternatives.seq, .cycle, .once, .shuffle }) |w, k| {
        if (std.mem.eql(u8, word, w)) return k;
    }
    return null;
}

// Where a `{` opens past `max_nesting`, escapes aside.
fn tooDeep(text: []const u8) ?usize {
    var depth: usize = 0;
    var marks: Marks = .{ .text = text };
    while (marks.next()) |i| switch (text[i]) {
        '{' => {
            depth += 1;
            if (depth > max_nesting) return i;
        },
        '}' => depth -|= 1,
        else => {},
    };
    return null;
}

// Where the next `|` from `from` on parts words from words: one outside braces, escapes aside.
fn barAfter(text: []const u8, from: usize) ?usize {
    var depth: usize = 0;
    var marks: Marks = .{ .text = text, .i = from };
    while (marks.next()) |i| switch (text[i]) {
        '{' => depth += 1,
        '}' => depth -|= 1,
        '|' => if (depth == 0) return i,
        else => {},
    };
    return null;
}

// The bytes of a row's words that may be marks, in order: all but those a `\` writes as themselves, and those of a
// quoted text in what braces hold before their `:`, an expression, and a bracket's. In words a `"` is a character
// like any other.
const Marks = struct {
    text: []const u8,
    i: usize = 0,
    /// Whether `i` stands in an expression: after a `{`, up to its `:` or its `}`.
    expression: bool = false,

    // Where the next one is.
    fn next(m: *Marks) ?usize {
        while (m.i < m.text.len) {
            const at = m.i;
            if (m.expression and m.text[at] == '"') if (std.mem.findScalarPos(u8, m.text, at + 1, '"')) |end| {
                m.i = end + 1;
                continue;
            };
            const n = width(m.text, at);
            m.i += n;
            if (n == 2) continue;
            // a bracket among words holds its values as they are written
            if (!m.expression and m.text[at] == '[') if (brackets.close(m.text[at..])) |end| {
                m.i = at + end + 1;
                continue;
            };
            switch (m.text[at]) {
                '{' => m.expression = true,
                // braces stand only in words, so what a `}` goes back to is words
                '}', ':' => m.expression = false,
                else => {},
            }
            return at;
        }
        return null;
    }
};

// How many bytes stand for the mark at `i`: two for one written with a `\` before it.
fn width(text: []const u8, i: usize) usize {
    return if (text[i] == '\\' and i + 1 < text.len and escaped(text[i + 1])) 2 else 1;
}

/// The index of the `}` that closes the `{` at `open`, braces nesting.
pub fn matching(text: []const u8, open: usize) ?usize {
    aegis.assert.invariant(text[open] == '{', "`open` is a `{`");
    var depth: usize = 0;
    var marks: Marks = .{ .text = text, .i = open };
    while (marks.next()) |i| switch (text[i]) {
        '{' => depth += 1,
        '}' => {
            depth -= 1;
            if (depth == 0) return i;
        },
        else => {},
    };
    return null;
}

/// Where the `:` is that ends the expression `inner`, what stands between braces, begins with: what is after it is
/// words or flows. Null where all of it is an expression.
pub fn colonIn(inner: []const u8) ?usize {
    var marks: Marks = .{ .text = inner, .expression = true };
    while (marks.next()) |i| if (inner[i] == ':') return i;
    return null;
}

/// Whether `\` before `c` writes `c` itself.
pub fn escaped(c: u8) bool {
    return c == '{' or c == '}' or c == '[' or c == ']' or c == '^' or c == '#';
}

test "text holds literals, values and words chosen by a condition" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var diags: source.Diagnostics = .{};
    defer diags.deinit(std.testing.allocator);
    const t = try parse(arena.allocator(), std.testing.allocator, &diags, 0, .{ .text = "Frank died at {dies_at}. { life = go: You came all this way. | You came. }", .at = 0 });
    try expect.equal(@as(usize, 4), t.len);
    try std.testing.expectEqualStrings("Frank died at ", t[0].kind.literal);
    try std.testing.expectEqualStrings("dies_at", t[1].kind.value.kind.name);
    try std.testing.expectEqualStrings("You came all this way.", t[3].kind.choose.then[0].kind.literal);
    try std.testing.expectEqualStrings("You came.", t[3].kind.choose.otherwise[0].kind.literal);
}

test "braces nest as deep as a template's branches, and one past is refused where it opens" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var diags: source.Diagnostics = .{};
    defer diags.deinit(gpa);
    var deep: std.ArrayList(u8) = .empty;
    for (0..100_000) |_| try deep.appendSlice(arena.allocator(), "{seq: a | ");
    _ = try parse(arena.allocator(), gpa, &diags, 0, .{ .text = deep.items, .at = 0 });
    try expect.equal(source.Span{ .file = 0, .start = 10 * max_nesting, .end = 10 * max_nesting + 1 }, diags.list.items[0].span);
    _ = try parse(arena.allocator(), gpa, &diags, 0, .{ .text = "{seq: {seq: {seq: a | b} | c} | \\{ d}", .at = 0 });
    try expect.equal(@as(usize, 1), diags.list.items.len);
}

test "alternatives hold their options, braces nesting inside them" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var diags: source.Diagnostics = .{};
    defer diags.deinit(std.testing.allocator);
    const t = try parse(arena.allocator(), std.testing.allocator, &diags, 0, .{ .text = "Margaret {cycle: counts | hums | counts {hour}} again.", .at = 0 });
    try expect.equal(@as(usize, 0), diags.list.items.len);
    const alt = t[1].kind.alternatives;
    try expect.equal(ast.Alternatives.cycle, alt.kind);
    try expect.equal(@as(usize, 3), alt.options.len);
    try std.testing.expectEqualStrings("hums", alt.options[1][0].kind.literal);
    try std.testing.expectEqualStrings("hour", alt.options[2][1].kind.value.kind.name);
}

test "words part at the `|` outside braces, and a mark written with a backslash opens none" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var diags: source.Diagnostics = .{};
    defer diags.deinit(gpa);
    const chosen = (try parse(arena.allocator(), gpa, &diags, 0, .{ .text = "{met: {seq: a | b} | c}", .at = 0 }))[0].kind.choose;
    try expect.equal(@as(usize, 2), chosen.then[0].kind.alternatives.options.len);
    try std.testing.expectEqualStrings("c", chosen.otherwise[0].kind.literal);
    const counted = (try parse(arena.allocator(), gpa, &diags, 0, .{ .text = "{met: {n as one: a | other: b} | \\{ c}", .at = 0 }))[0].kind.choose;
    try expect.equal(@as(usize, 2), counted.then[0].kind.select.branches.len);
    try std.testing.expectEqualStrings("{ c", counted.otherwise[0].kind.literal);
    const options = (try parse(arena.allocator(), gpa, &diags, 0, .{ .text = "{seq: \\{ a | b}", .at = 0 }))[0].kind.alternatives.options;
    try expect.equal(@as(usize, 2), options.len);
    try std.testing.expectEqualStrings("{ a", options[0][0].kind.literal);
    const branches = (try parse(arena.allocator(), gpa, &diags, 0, .{ .text = "{n as one: \\{ a | other: b}", .at = 0 }))[0].kind.select.branches;
    try expect.equal(@as(usize, 2), branches.len);
    try expect.equal(@as(usize, 0), diags.list.items.len);
}

test "a quoted text in a condition holds any mark, and a quote among words is a character" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var diags: source.Diagnostics = .{};
    defer diags.deinit(gpa);
    const row = "{ title = \"a } b: c\" } Hello.";
    try expect.equal(@as(?usize, 21), matching(row, 0));
    try expect.equal(@as(?usize, null), colonIn(row[1..21]));
    const chosen = (try parse(arena.allocator(), gpa, &diags, 0, .{ .text = "{title = \"such as | this: \": yes | no}", .at = 0 }))[0].kind.choose;
    try std.testing.expectEqualStrings("such as | this: ", chosen.cond.kind.binary.rhs.kind.string);
    try std.testing.expectEqualStrings("yes", chosen.then[0].kind.literal);
    try std.testing.expectEqualStrings("no", chosen.otherwise[0].kind.literal);
    const said = try parse(arena.allocator(), gpa, &diags, 0, .{ .text = "{met: A \" | {seq: B \" | C}} D \"", .at = 0 });
    try std.testing.expectEqualStrings("A \"", said[0].kind.choose.then[0].kind.literal);
    try expect.equal(@as(usize, 2), said[0].kind.choose.otherwise[0].kind.alternatives.options.len);
    try std.testing.expectEqualStrings(" D \"", said[1].kind.literal);
    try expect.equal(@as(usize, 0), diags.list.items.len);
}

test "words hold marks, each placed, and end what they open branch by branch" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var diags: source.Diagnostics = .{};
    defer diags.deinit(gpa);
    const a = arena.allocator();
    const t = try parse(a, gpa, &diags, 0, .{ .text = "The [wave 2]{met: [b]river[/b] | [note \"a | b}\"/]sea}[/wave].", .at = 0 });
    try expect.equal(@as(usize, 0), diags.list.items.len);
    try expect.equal(@as(usize, 5), t.len);
    try expect.equal(ast.Mark.Form.open, t[1].kind.mark.form);
    try std.testing.expectEqualStrings("2", t[1].kind.mark.tag.values[0]);
    try expect.equal(source.Span{ .file = 0, .start = 4, .end = 12 }, t[1].span);
    const ch = t[2].kind.choose;
    try expect.equal(@as(usize, 3), ch.then.len);
    try std.testing.expectEqualStrings("a | b}", ch.otherwise[0].kind.mark.tag.values[0]);
    try std.testing.expectEqualStrings("sea", ch.otherwise[1].kind.literal);
    try expect.equal(ast.Mark.Form.close, t[3].kind.mark.form);
    // marks of two keys may overlap, and a key opened twice is ended twice
    _ = try parse(a, gpa, &diags, 0, .{ .text = "[a]x[b]y[/a]z[/b] [a][a]x[/a][/a]", .at = 0 });
    try expect.equal(@as(usize, 0), diags.list.items.len);
}

test "a mark never ended, one that ends nothing and a bracket that is none are each said, with the rest" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var diags: source.Diagnostics = .{};
    defer diags.deinit(gpa);
    _ = try parse(arena.allocator(), gpa, &diags, 0, .{ .text = "[/a] [b]{met: [c]x | y[/b]} [met = true] [sic", .at = 0 });
    const starts = [_]u32{ 0, 14, 22, 28, 41, 5 };
    try expect.equal(starts.len, diags.list.items.len);
    for (starts, diags.list.items) |at, d| try expect.equal(at, d.span.start);
    try std.testing.expectEqualStrings("`[/a]` ends nothing: no `[a]` is open before it in these words", diags.list.items[0].message);
    var deep: std.ArrayList(u8) = .empty;
    for (0..max_marks + 2) |_| try deep.appendSlice(arena.allocator(), "[a]");
    for (0..max_marks + 2) |_| try deep.appendSlice(arena.allocator(), "[/a]");
    const before = diags.list.items.len;
    _ = try parse(arena.allocator(), gpa, &diags, 0, .{ .text = deep.items, .at = 0 });
    try expect.equal(before + 1, diags.list.items.len);
}

test "a selection labels its branches by category" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var diags: source.Diagnostics = .{};
    defer diags.deinit(std.testing.allocator);
    const t = try parse(arena.allocator(), std.testing.allocator, &diags, 0, .{ .text = "{count(pelt) as one: a pelt | other: {count(pelt)} pelts} left.", .at = 0 });
    try expect.equal(@as(usize, 0), diags.list.items.len);
    const sel = t[0].kind.select;
    try std.testing.expectEqualStrings("count", sel.operand.kind.call.name.text);
    try expect.equal(@as(usize, 2), sel.branches.len);
    try std.testing.expectEqualStrings("other", sel.branches[1].label.text);
    try std.testing.expectEqualStrings(" pelts", sel.branches[1].text[1].kind.literal);
}

test "an unclosed brace is reported" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var diags: source.Diagnostics = .{};
    defer diags.deinit(std.testing.allocator);
    _ = try parse(arena.allocator(), std.testing.allocator, &diags, 0, .{ .text = "She {waits", .at = 0 });
    try expect.equal(@as(usize, 1), diags.errors());
}

test "words go on past a mistake, each one said" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var diags: source.Diagnostics = .{};
    defer diags.deinit(gpa);
    const t = try parse(arena.allocator(), gpa, &diags, 0, .{ .text = "A } b, [c {met: {x * 2} | {y}}. {n -> : one | other: two} [w]{end", .at = 0 });
    const want = [_]struct { at: u32, say: []const u8 }{
        .{ .at = 2, .say = "`}` has no" },
        .{ .at = 7, .say = "`[` is not closed" },
        .{ .at = 19, .say = "`*` multiplies" },
        .{ .at = 35, .say = "a selection is" },
        .{ .at = 38, .say = "a branch of a selection" },
        .{ .at = 61, .say = "`{` is not closed" },
    };
    try expect.equal(want.len, diags.list.items.len);
    for (want, diags.list.items) |w, d| {
        try expect.equal(w.at, d.span.start);
        try std.testing.expect(std.mem.startsWith(u8, d.message, w.say));
    }
    // the words and the values that could be read are there
    try std.testing.expectEqualStrings("A } b, [c ", t[0].kind.literal);
    try std.testing.expectEqualStrings("y", t[1].kind.choose.otherwise[0].kind.value.kind.name);
    try std.testing.expectEqualStrings("two", t[3].kind.select.branches[1].text[0].kind.literal);
    try std.testing.expect(t[t.len - 1].kind.value.kind == .broken);
}

test "any bytes are read or refused, never crash" {
    const shakedown = @import("shakedown");
    try shakedown.check(std.testing.allocator, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            var input: [512]u8 = undefined;
            const bytes = shakedown.gen.bytesInto(case.source, &input);
            var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
            defer arena.deinit();
            var diags: source.Diagnostics = .{};
            defer diags.deinit(std.testing.allocator);
            _ = try parse(arena.allocator(), std.testing.allocator, &diags, 0, .{ .text = bytes, .at = 0 });
        }
    }.one, .{});
}

test "the marks a writer escapes are words, and the first syntax's are refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var diags: source.Diagnostics = .{};
    defer diags.deinit(std.testing.allocator);
    const t = try parse(arena.allocator(), std.testing.allocator, &diags, 0, .{ .text = "\\[sic\\] \\{x\\} Room \\# 4 \\^k1", .at = 0 });
    try std.testing.expectEqualStrings("[sic] {x} Room # 4 ^k1", t[0].kind.literal);
    _ = try parse(arena.allocator(), std.testing.allocator, &diags, 0, .{ .text = "Go.   # pause 0.3", .at = 0 });
    try std.testing.expectEqualStrings("`#` tags are gone: write `[key value]` on a row under the line, or `\\#` for the mark", diags.list.items[0].message);
    try expect.equal(source.Span{ .file = 0, .start = 6, .end = 7 }, diags.list.items[0].span);
    _ = try parse(arena.allocator(), std.testing.allocator, &diags, 0, .{ .text = "{n -> one: a | other: b}", .at = 0 });
    try std.testing.expectEqualStrings("a selection is `{n as one: … | other: …}`: `as`, not `->`", diags.list.items[1].message);
    try expect.equal(source.Span{ .file = 0, .start = 3, .end = 5 }, diags.list.items[1].span);
    // `#` that no tag could start is a word
    const hash = try parse(arena.allocator(), std.testing.allocator, &diags, 0, .{ .text = "#1 fan", .at = 0 });
    try std.testing.expectEqualStrings("#1 fan", hash[0].kind.literal);
}
