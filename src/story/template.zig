//! A line's text as the string table holds it: the whole line, with a place
//! for each slot, so a translation can move the slots and choose its own
//! words in each branch, as ICU's message format lets translators do.
//!
//!     template = { literal | escape | slot | mark }
//!     escape   = "\" ( "{" | "}" | "|" | "[" | "]" | "\" )
//!     slot     = "{" index [ ":" template { "|" template }
//!                          | "?" label ":" template { "|" label ":" template } ] "}"
//!     label    = lowercase letters
//!     mark     = "[" key [ " " value { "," value } ] [ "/" ] "]" | "[/" key "]"
//!     value    = bytes but "[", "]" and ",", spaces around them aside, or any of them between quotes
//!
//! `{0}` writes slot 0's value; `{1:You came all this way.|You came.}` writes
//! the branch slot 1 chooses. A plural's or a gender's branches are labelled
//! by category, `{2?one:pelt|other:pelts}`, and each language's table labels
//! its own: a translation into Polish adds `few` and `many`. Every labelled
//! slot has `other`, which a category it lacks falls back to. A bare `|` is
//! literal outside a slot's branches. A slot has at most `format.max_slots`
//! branches.
//!
//! `[wave 2]these words[/wave]` marks some of the words for the game, and
//! `[pause/]` one place among them. A mark is ended in the template or the
//! branch it opens in, and marks of different keys may overlap. What stands
//! in a mark is its own: a brace or a bar there is a byte of a value.

const std = @import("std");
const aegis = @import("aegis");
const expect = @import("shakedown").expect;
const format = @import("format.zig");

/// How deep branches nest within branches.
pub const max_depth = 8;
/// The most marks open at once in a template, or in one of its branches.
pub const max_marks = 16;

pub const Error = error{
    /// A brace, a bar or an escape out of place.
    BadTemplate,
    NestsTooDeep,
    SlotOutOfRange,
    /// A value slot given branches, or a slot with branches given none.
    SlotMisused,
    /// Branches that are not the slot's count, or more than any slot has.
    WrongBranches,
    /// A plural's or a gender's branches unlabelled, a category not its kind's or named twice, or no `other`.
    BadCategory,
    /// A mark not closed or not one, never ended where it opened, or ending none; or more open at once than
    /// `max_marks`.
    BadMark,
};

/// Whether a template writes `c` itself with a `\` before it.
pub fn special(c: u8) bool {
    return std.mem.findScalar(u8, "{}|[]\\", c) != null;
}

/// A mark as a template holds it.
pub const Mark = struct {
    form: Form,
    key: []const u8,
    /// Its values as they are written, which `values` gives one by one.
    written: []const u8 = "",
    /// Where in the template it ends, past its `]`.
    end: usize,

    pub const Form = enum { open, close, point };

    /// The mark at `t[i]`, a `[`; null where none is.
    pub fn at(t: []const u8, i: usize) ?Mark {
        var quoted = false;
        const stop = for (t[i + 1 ..], i + 1..) |c, k| {
            if (c == '"') quoted = !quoted;
            if (quoted) continue;
            if (c == ']') break k;
            if (c == '[') return null;
        } else return null;
        var inner = t[i + 1 .. stop];
        const closes = inner.len > 0 and inner[0] == '/';
        if (closes) inner = inner[1..];
        const point = !closes and inner.len > 0 and inner[inner.len - 1] == '/';
        if (point) inner = inner[0 .. inner.len - 1];
        var n: usize = 0;
        while (n < inner.len and (std.ascii.isAlphanumeric(inner[n]) or inner[n] == '_')) n += 1;
        if (n == 0 or (n < inner.len and (closes or inner[n] != ' '))) return null;
        return .{ .form = if (closes) .close else if (point) .point else .open, .key = inner[0..n], .written = inner[n..], .end = stop + 1 };
    }

    pub fn values(m: Mark) Values {
        return .{ .rest = m.written };
    }

    /// Each value, out of its quotes.
    pub const Values = struct {
        rest: ?[]const u8,

        pub fn next(v: *Values) ?[]const u8 {
            while (v.rest) |rest| {
                var quoted = false;
                const comma = for (rest, 0..) |c, k| {
                    if (c == '"') quoted = !quoted;
                    if (!quoted and c == ',') break k;
                } else null;
                v.rest = if (comma) |k| rest[k + 1 ..] else null;
                const value = std.mem.trim(u8, rest[0 .. comma orelse rest.len], " ");
                if (value.len == 0) continue;
                return if (value.len >= 2 and value[0] == '"' and value[value.len - 1] == '"') value[1 .. value.len - 1] else value;
            }
            return null;
        }
    };

    /// Writes a mark: its values in quotes where a byte of theirs would be read as something else.
    pub fn write(w: *std.Io.Writer, form: Form, key: []const u8, given: []const []const u8) std.Io.Writer.Error!void {
        try w.print("[{s}{s}", .{ if (form == .close) "/" else "", key });
        for (given, 0..) |v, k| {
            const quote = if (bare(v)) "" else "\"";
            try w.print("{s} {s}{s}{s}", .{ if (k > 0) "," else "", quote, v, quote });
        }
        try w.writeAll(if (form == .point) "/]" else "]");
    }

    // Whether a value reads back as itself with no quotes around it.
    fn bare(v: []const u8) bool {
        if (v.len == 0) return false;
        const last = v[v.len - 1];
        if (v[0] == ' ' or last == ' ' or last == '/' or (v[0] == '"' and last == '"')) return false;
        var quoted = false;
        for (v) |c| {
            if (c == '"') quoted = !quoted;
            if (!quoted and (c == ',' or c == '[' or c == ']')) return false;
        }
        return true;
    }
};

/// The categories a plural's branches are labelled by: CLDR's.
pub const plural_categories = [_][]const u8{ "zero", "one", "two", "few", "many", "other" };
/// The categories a gender's branches are labelled by.
pub const gender_categories = [_][]const u8{ "masculine", "feminine", "neuter", "other" };

/// Whether a slot of this kind has labelled branches, and which labels it takes.
pub fn categoriesOf(kind: format.SlotKind) ?[]const []const u8 {
    return switch (kind) {
        .plural => &plural_categories,
        .gender => &gender_categories,
        else => null,
    };
}

/// What the graph says a text's slot is, for checking a template against it.
pub const Shape = struct { kind: format.SlotKind, arity: u8 };

/// Checks `t`'s syntax, and, given `shapes`, that each slot it names is used as the graph declares it.
pub fn validate(t: []const u8, shapes: ?[]const Shape) Error!void {
    var p: Parser = .{ .t = t, .shapes = shapes };
    try p.run(0, false);
    if (p.i != t.len) return error.BadTemplate;
}

const Parser = struct {
    t: []const u8,
    shapes: ?[]const Shape,
    i: usize = 0,

    // Up to the end, or within a branch, to the `|` or `}` that ends it.
    fn run(p: *Parser, depth: usize, in_branch: bool) Error!void {
        var open: [max_marks][]const u8 = undefined;
        var n: usize = 0;
        while (p.i < p.t.len) {
            switch (p.t[p.i]) {
                '\\' => {
                    if (p.i + 1 == p.t.len or !special(p.t[p.i + 1])) return error.BadTemplate;
                    p.i += 2;
                },
                '{' => try p.slot(depth),
                '[' => {
                    const m = Mark.at(p.t, p.i) orelse return error.BadMark;
                    p.i = m.end;
                    switch (m.form) {
                        .point => {},
                        .open => {
                            if (n == max_marks) return error.BadMark;
                            open[n] = m.key;
                            n += 1;
                        },
                        .close => {
                            var k = n;
                            while (k > 0 and !std.mem.eql(u8, open[k - 1], m.key)) k -= 1;
                            if (k == 0) return error.BadMark;
                            @memmove(open[k - 1 .. n - 1], open[k..n]);
                            n -= 1;
                        },
                    }
                },
                '}' => if (in_branch) return ended(n) else return error.BadTemplate,
                '|' => if (in_branch) return ended(n) else {
                    p.i += 1;
                },
                else => p.i += 1,
            }
        }
        if (in_branch) return error.BadTemplate;
        return ended(n);
    }

    // The end of a template or a branch, with `open` marks not ended.
    fn ended(open: usize) Error!void {
        if (open > 0) return error.BadMark;
    }

    fn slot(p: *Parser, depth: usize) Error!void {
        if (depth == max_depth) return error.NestsTooDeep;
        p.i += 1;
        const start = p.i;
        while (p.i < p.t.len and std.ascii.isDigit(p.t[p.i])) p.i += 1;
        if (p.i == start or p.i - start > 2 or p.i == p.t.len) return error.BadTemplate;
        const index = std.fmt.parseInt(u8, p.t[start..p.i], 10) catch return error.BadTemplate;
        if (index >= format.max_slots) return error.SlotOutOfRange;
        var branches: usize = 0;
        var labels: [plural_categories.len + gender_categories.len][]const u8 = undefined;
        var labelled = false;
        if (p.t[p.i] == ':' or p.t[p.i] == '?') {
            labelled = p.t[p.i] == '?';
            while (true) {
                p.i += 1;
                if (labelled) {
                    if (branches == labels.len) return error.BadCategory;
                    labels[branches] = try p.label();
                }
                if (branches == format.max_slots) return error.WrongBranches;
                try p.run(depth + 1, true);
                branches += 1;
                if (p.t[p.i] == '}') break;
            }
        } else if (p.t[p.i] != '}') return error.BadTemplate;
        p.i += 1;
        const shapes = p.shapes orelse return;
        if (index >= shapes.len) return error.SlotOutOfRange;
        const shape = shapes[index];
        if (categoriesOf(shape.kind)) |allowed| return categories(labels[0..branches], labelled, allowed);
        if (labelled) return error.SlotMisused;
        if ((shape.kind == .value) != (branches == 0)) return error.SlotMisused;
        if (branches != 0 and branches != shape.arity) return error.WrongBranches;
    }

    // A branch's label up to its `:`.
    fn label(p: *Parser) Error![]const u8 {
        const start = p.i;
        while (p.i < p.t.len and std.ascii.isLower(p.t[p.i])) p.i += 1;
        if (p.i == start or p.i == p.t.len or p.t[p.i] != ':') return error.BadTemplate;
        defer p.i += 1;
        return p.t[start..p.i];
    }
};

// Labels each one of a kind's categories, none twice, `other` among them.
fn categories(labels: []const []const u8, labelled: bool, allowed: []const []const u8) Error!void {
    if (!labelled) return error.BadCategory;
    var other = false;
    for (labels, 0..) |l, i| {
        if (!within(allowed, l)) return error.BadCategory;
        for (labels[0..i]) |before| if (std.mem.eql(u8, before, l)) return error.BadCategory;
        other = other or std.mem.eql(u8, l, "other");
    }
    if (!other) return error.BadCategory;
}

fn within(list: []const []const u8, word: []const u8) bool {
    for (list) |w| if (std.mem.eql(u8, w, word)) return true;
    return false;
}

/// Writes a validated template, asking `resolver` for what each slot holds:
/// `resolver.value(slot, writer) std.Io.Writer.Error!void` writes a value,
/// `resolver.branch(slot) ?u8` says which branch to write, or null for none
/// (alternatives used up), `resolver.category(slot) []const u8` which
/// labelled branch, `other` if the slot labels none by that name, and
/// `resolver.mark(mark, writer) std.Io.Writer.Error!void` is told of each mark
/// in what is written, where it stands.
pub fn render(t: []const u8, resolver: anytype, w: *std.Io.Writer) std.Io.Writer.Error!void {
    var i: usize = 0;
    try renderRun(t, &i, resolver, w, false, true);
}

fn renderRun(t: []const u8, i: *usize, resolver: anytype, w: *std.Io.Writer, in_branch: bool, emit: bool) std.Io.Writer.Error!void {
    while (i.* < t.len) {
        const c = t[i.*];
        switch (c) {
            '\\' => {
                if (emit) try w.writeByte(t[i.* + 1]);
                i.* += 2;
            },
            '{' => try renderSlot(t, i, resolver, w, emit),
            '[' => {
                const m = Mark.at(t, i.*) orelse unreachable; // unreachable: validated
                i.* = m.end;
                if (emit) try resolver.mark(m, w);
            },
            '}' => return,
            '|' => if (in_branch) return else {
                if (emit) try w.writeByte('|');
                i.* += 1;
            },
            else => {
                if (emit) try w.writeByte(c);
                i.* += 1;
            },
        }
    }
}

fn renderSlot(t: []const u8, i: *usize, resolver: anytype, w: *std.Io.Writer, emit: bool) std.Io.Writer.Error!void {
    i.* += 1;
    const start = i.*;
    while (std.ascii.isDigit(t[i.*])) i.* += 1;
    const index = std.fmt.parseInt(u8, t[start..i.*], 10) catch aegis.assert.never("a validated slot's index is a u8");
    if (t[i.*] == '}') {
        i.* += 1;
        if (emit) try resolver.value(index, w);
        return;
    }
    if (t[i.*] == '?') return renderLabelled(t, i, resolver, w, emit, index);
    const chosen: ?u8 = if (emit) resolver.branch(index) else null;
    var b: u8 = 0;
    while (t[i.*] != '}') : (b += 1) {
        i.* += 1;
        try renderRun(t, i, resolver, w, true, emit and chosen == b);
    }
    i.* += 1;
}

// A plural's or a gender's branches: the one labelled the slot's category, else `other`.
fn renderLabelled(t: []const u8, i: *usize, resolver: anytype, w: *std.Io.Writer, emit: bool, index: u8) std.Io.Writer.Error!void {
    const want: []const u8 = if (emit) resolver.category(index) else "";
    const start = i.*;
    var has_want = false;
    while (t[i.*] != '}') {
        i.* += 1;
        const l = labelAt(t, i);
        has_want = has_want or std.mem.eql(u8, l, want);
        try renderRun(t, i, resolver, w, true, false);
    }
    const chosen = if (has_want) want else "other";
    i.* = start;
    while (t[i.*] != '}') {
        i.* += 1;
        const l = labelAt(t, i);
        try renderRun(t, i, resolver, w, true, emit and std.mem.eql(u8, l, chosen));
    }
    i.* += 1;
}

fn labelAt(t: []const u8, i: *usize) []const u8 {
    const start = i.*;
    while (t[i.*] != ':') i.* += 1;
    defer i.* += 1;
    return t[start..i.*];
}

test "a template holds values and branches, and checks against its slots" {
    const shapes = [_]Shape{ .{ .kind = .value, .arity = 0 }, .{ .kind = .choose, .arity = 2 } };
    const t = "Frank died at {0}. {1:You came all this way.|You came.} \\{sic\\}";
    try validate(t, &shapes);
    try expect.failure(error.WrongBranches, validate("{1:a|b|c}", &shapes));
    try expect.failure(error.SlotMisused, validate("{0:a|b}", &shapes));
    try expect.failure(error.SlotOutOfRange, validate("{2}", &shapes));
    try expect.failure(error.BadTemplate, validate("{1:a|b", null));
    try expect.failure(error.BadTemplate, validate("a}", null));
    // as many branches as a slot has at most, and one more
    const bars: [format.max_slots]u8 = @splat('|');
    inline for (.{ format.max_slots - 1, format.max_slots }) |count| {
        var buf: [format.max_slots + 4]u8 = undefined;
        const many = try std.mem.print(&buf, "{{0:{s}}}", .{bars[0..count]});
        if (count < format.max_slots) try validate(many, null) else try expect.failure(error.WrongBranches, validate(many, null));
    }
    const Resolver = struct {
        pub fn value(_: @This(), slot: u8, w: *std.Io.Writer) std.Io.Writer.Error!void {
            try w.print("<{d}>", .{slot});
        }
        pub fn branch(_: @This(), _: u8) ?u8 {
            return 1;
        }
        pub fn category(_: @This(), _: u8) []const u8 {
            return "few";
        }
        pub fn mark(_: @This(), _: Mark, _: *std.Io.Writer) std.Io.Writer.Error!void {}
    };
    var buf: [128]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    try render(t, Resolver{}, &w);
    try std.testing.expectEqualStrings("Frank died at <0>. You came. {sic}", w.buffered());
}

test "a plural's branches are labelled by category, and a missing one falls back to other" {
    const shapes = [_]Shape{.{ .kind = .plural, .arity = 0 }};
    // Polish: one, few, many, other
    const t = "{0?one:wilk|few:wilki|many:wilków|other:wilka}";
    try validate(t, &shapes);
    try expect.failure(error.BadCategory, validate("{0?one:wilk|few:wilki}", &shapes));
    try expect.failure(error.BadCategory, validate("{0?one:a|one:b|other:c}", &shapes));
    try expect.failure(error.BadCategory, validate("{0?feminine:a|other:b}", &shapes));
    try expect.failure(error.BadCategory, validate("{0:a|b}", &shapes));
    const Resolver = struct {
        cat: []const u8,
        pub fn value(_: @This(), _: u8, _: *std.Io.Writer) std.Io.Writer.Error!void {}
        pub fn branch(_: @This(), _: u8) ?u8 {
            return null;
        }
        pub fn category(r: @This(), _: u8) []const u8 {
            return r.cat;
        }
        pub fn mark(_: @This(), _: Mark, _: *std.Io.Writer) std.Io.Writer.Error!void {}
    };
    var buf: [64]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    try render(t, Resolver{ .cat = "few" }, &w);
    try std.testing.expectEqualStrings("wilki", w.buffered());
    w = .fixed(&buf);
    try render("{0?one:pelt|other:pelts}", Resolver{ .cat = "few" }, &w);
    try std.testing.expectEqualStrings("pelts", w.buffered());
}

test "a mark is told where it stands, its values out of their quotes, and written back it is the same" {
    const t = "The [wave 2, \"a, b\"]{0:[b]river[/b]|sea}[/wave][pause/] \\[sic\\]";
    try validate(t, null);
    const Told = struct {
        out: *std.Io.Writer,
        pub fn value(_: @This(), _: u8, _: *std.Io.Writer) std.Io.Writer.Error!void {}
        pub fn branch(_: @This(), _: u8) ?u8 {
            return 1;
        }
        pub fn category(_: @This(), _: u8) []const u8 {
            return "other";
        }
        pub fn mark(r: @This(), m: Mark, w: *std.Io.Writer) std.Io.Writer.Error!void {
            var list: [4][]const u8 = undefined;
            var n: usize = 0;
            var it = m.values();
            while (it.next()) |v| : (n += 1) list[n] = v;
            try r.out.print("{d}", .{w.end});
            try Mark.write(r.out, m.form, m.key, list[0..n]);
        }
    };
    var told_buf: [128]u8 = undefined;
    var told: std.Io.Writer = .fixed(&told_buf);
    var buf: [128]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    try render(t, Told{ .out = &told }, &w);
    try std.testing.expectEqualStrings("The sea [sic]", w.buffered());
    try std.testing.expectEqualStrings("4[wave 2, \"a, b\"]7[/wave]7[pause/]", told.buffered());
}

test "a mark is ended where it opens, and what is no mark is refused" {
    for ([_][]const u8{ "[a]x[b]y[/a]z[/b]", "[a][a]x[/a][/a]", "{0:[a]x[/a]|[b/]}", "[a \"]|}{\"/]", "a ] b", "[a 1 , 2]x[/a]" }) |t| try validate(t, null);
    for ([_][]const u8{ "[a]x", "x[/a]", "[a]x[/b]", "{0:[a]x|y[/a]}", "[a]{0:x[/a]|y}", "[", "[]", "[a", "[a [b]", "[/a b]", "[a:b]" }) |t| {
        try expect.failure(error.BadMark, validate(t, null));
    }
    // as many open at once as there may be, and one more
    for ([_]usize{ max_marks, max_marks + 1 }) |count| {
        var buf: [8 * (max_marks + 1)]u8 = undefined;
        var w: std.Io.Writer = .fixed(&buf);
        for (0..count) |_| try w.writeAll("[a]");
        for (0..count) |_| try w.writeAll("[/a]");
        if (count == max_marks) try validate(w.buffered(), null) else try expect.failure(error.BadMark, validate(w.buffered(), null));
    }
}

test "any bytes are a template or refused, never crash" {
    const shakedown = @import("shakedown");
    try shakedown.check(std.testing.allocator, {}, struct {
        fn one(_: void, case: *shakedown.Case) anyerror!void {
            var input: [256]u8 = undefined;
            const bytes = shakedown.gen.bytesInto(case.source, &input);
            validate(bytes, null) catch return;
            const Resolver = struct {
                pub fn value(_: @This(), _: u8, w: *std.Io.Writer) std.Io.Writer.Error!void {
                    try w.writeByte('v');
                }
                pub fn branch(_: @This(), slot: u8) ?u8 {
                    return slot % 3;
                }
                pub fn category(_: @This(), slot: u8) []const u8 {
                    return if (slot % 2 == 0) "one" else "few";
                }
                pub fn mark(_: @This(), m: Mark, _: *std.Io.Writer) std.Io.Writer.Error!void {
                    var it = m.values();
                    while (it.next()) |_| {}
                }
            };
            var buf: [1024]u8 = undefined;
            var w: std.Io.Writer = .fixed(&buf);
            try render(bytes, Resolver{}, &w);
        }
    }.one, .{});
}
