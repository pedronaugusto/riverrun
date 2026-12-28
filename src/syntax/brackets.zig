//! What stands between `[` and `]`, read the same way on a row of brackets
//! and among a line's words: where a bracket ends, its quoted values aside;
//! a key and its values; and a mark, `[wave 2]`, `[/wave]`, `[pause 0.5/]`,
//! which is a tag with a place in the words.

const std = @import("std");
const expect = @import("shakedown").expect;
const ast = @import("ast.zig");
const source = @import("source.zig");
const expr = @import("expr.zig");

const Allocator = std.mem.Allocator;
const Placed = source.Placed;

pub const Error = expr.Error;

/// The `]` that closes the bracket `t` begins with, outside quotes; null where another `[` comes first, or nothing
/// closes it.
pub fn close(t: []const u8) ?usize {
    var quoted = false;
    for (t, 0..) |c, i| {
        if (c == '"') quoted = !quoted;
        if (quoted or i == 0) continue;
        if (c == ']') return i;
        if (c == '[') return null;
    }
    return null;
}

/// Whether a row's words are brackets alone, tags and effects: none ends a mark or stands for one. A bracket not
/// closed ends the row's.
pub fn alone(t: []const u8) bool {
    if (t.len == 0 or t[0] != '[') return false;
    var rest = t;
    while (rest.len > 0) {
        if (rest[0] != '[') return false;
        const end = close(rest) orelse return true;
        const inner = std.mem.trim(u8, rest[1..end], " ");
        if (inner.len > 0 and (inner[0] == '/' or inner[inner.len - 1] == '/')) return false;
        rest = std.mem.trimStart(u8, rest[end + 1 ..], " ");
    }
    return true;
}

/// Where the name `inner` begins with ends, a module's before a `.` with it.
pub fn nameEnd(inner: []const u8) usize {
    var n: usize = 0;
    while (n < inner.len and (expr.isWord(inner[n]) or inner[n] == '.')) n += 1;
    return n;
}

/// Whether what follows a bracket's name tells an effect: `=`, `+=`, `-=`, a sum before one of them, or `(`.
pub fn tells(after: []const u8) bool {
    if (after.len > 0 and after[0] == '(') return true;
    const told = std.mem.trimStart(u8, after, " ");
    if (told.len == 0) return false;
    if (told[0] == '=') return !std.mem.startsWith(u8, told, "==");
    return (told[0] == '+' or told[0] == '-') and std.mem.findScalar(u8, told, '=') != null;
}

/// The tag of the bracket `whole`, its key `key` and its values in `after`, each trimmed and out of its quotes.
pub fn tag(arena: Allocator, file: source.FileId, whole: Placed, key: Placed, after: Placed) error{OutOfMemory}!ast.Tag {
    var values: std.ArrayList([]const u8) = .empty;
    var spans: std.ArrayList(source.Span) = .empty;
    var start: usize = 0;
    var quoted = false;
    for (0..after.text.len + 1) |i| {
        if (i < after.text.len) {
            if (after.text[i] == '"') quoted = !quoted;
            if (quoted or after.text[i] != ',') continue;
        }
        var value = after.cut(start, i).trim();
        start = i + 1;
        if (value.text.len == 0) continue;
        if (value.text.len >= 2 and value.text[0] == '"' and value.text[value.text.len - 1] == '"') value = value.cut(1, value.text.len - 1);
        try values.append(arena, value.text);
        try spans.append(arena, value.span(file));
    }
    return .{ .span = whole.span(file), .key = .{ .text = key.text, .span = key.span(file) }, .values = values.items, .spans = spans.items };
}

/// The mark the bracket `whole` is, `[` to `]`, among a line's words; null for one that is no mark, which is said.
pub fn mark(arena: Allocator, gpa: Allocator, diags: *source.Diagnostics, file: source.FileId, whole: Placed) error{OutOfMemory}!?ast.Mark {
    var inner = whole.cut(1, whole.text.len - 1).trim();
    const ends = inner.text.len > 0 and inner.text[0] == '/';
    if (ends) inner = inner.from(1).trim();
    const point = !ends and inner.text.len > 0 and inner.text[inner.text.len - 1] == '/';
    if (point) inner = inner.to(inner.text.len - 1).trim();
    const n = nameEnd(inner.text);
    const after = inner.from(n);
    if (n == 0 or std.mem.findScalar(u8, inner.text[0..n], '.') != null) {
        try diags.add(gpa, whole.span(file), .err, "a bracket among a line's words marks some of them, `[key]these words[/key]` or `[key value/]` at one place; `\\[` writes the mark itself", .{});
        return null;
    }
    if (tells(after.text)) {
        try diags.add(gpa, whole.span(file), .err, "an effect stands in brackets on a row of its own, under the line it is told with, never among the words; `\\[` writes the mark itself", .{});
        return null;
    }
    if (ends and after.text.len > 0) {
        try diags.add(gpa, after.trim().span(file), .err, "the end of a mark is its key alone: `[/{s}]`", .{inner.text[0..n]});
        return null;
    }
    return .{ .tag = try tag(arena, file, whole, inner.to(n), after), .form = if (ends) .close else if (point) .point else .open };
}

test "a bracket ends outside quotes, and a row is brackets alone while no words or marks stand in it" {
    try expect.equal(@as(?usize, 7), close("[a \"]\" ] x]"));
    try expect.equal(@as(?usize, null), close("[a [b]"));
    try expect.equal(@as(?usize, null), close("[a \"b]"));
    for ([_][]const u8{ "[a]", "[a 1] [b = 2]", "[a", "[a] [b", "[note \"to the [door/]\"]" }) |t| try std.testing.expect(alone(t));
    for ([_][]const u8{ "", "Go.", "[a] Go.", "[a]Go.[/a]", "[pause/]", "[a][/a]", "[pause 1/] [b]" }) |t| try std.testing.expect(!alone(t));
}

test "a mark is its key, its values and its form, each placed where it is written" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var diags: source.Diagnostics = .{};
    defer diags.deinit(gpa);
    const m = (try mark(arena.allocator(), gpa, &diags, 0, .{ .text = "[wave 2, \"a, b\"/]", .at = 10 })).?;
    try expect.equal(ast.Mark.Form.point, m.form);
    try std.testing.expectEqualStrings("wave", m.tag.key.text);
    try expect.equal(@as(usize, 2), m.tag.values.len);
    try std.testing.expectEqualStrings("a, b", m.tag.values[1]);
    try expect.equal(source.Span{ .file = 0, .start = 20, .end = 24 }, m.tag.at(1));
    try expect.equal(ast.Mark.Form.close, (try mark(arena.allocator(), gpa, &diags, 0, .{ .text = "[/wave]", .at = 0 })).?.form);
    try expect.equal(@as(usize, 0), diags.list.items.len);
    const refused = [_][]const u8{ "[]", "[/]", "[a.b]", "[met = true]", "[pay(2)]", "[/wave 2]" };
    for (refused) |t| try expect.equal(@as(?ast.Mark, null), try mark(arena.allocator(), gpa, &diags, 0, .{ .text = t, .at = 0 }));
    try expect.equal(refused.len, diags.errors());
}
