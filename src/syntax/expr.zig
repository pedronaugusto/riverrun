//! Expressions: the conditions on lines and choices, the values of effects.
//!
//!     expr   = or
//!     or     = and { "or" and }
//!     and    = not { "and" not }
//!     not    = "not" not | rel
//!     rel    = sum [ ( "=" | "!=" | "<" | "<=" | ">" | ">=" | "has" | "hasnt" ) sum ]
//!     sum    = atom { ( "+" | "-" ) atom }
//!     atom   = name [ "(" [ expr { "," expr } ] ")" ] | int | string | "true" | "false" | "(" expr ")"
//!
//! A sum binds tighter than a comparison and runs left to right: a story
//! counts its own state. There is no multiplication, division or remainder
//! and nothing that loops: a formula is the game's, asked for by name through
//! the queries it declares. A chain (`a and b and c`, `a + b - c`) holds at
//! most `max_depth` links, as an expression nests at most `max_depth` deep
//! (a parenthesis, a call's arguments and a `not` each a level), and a chain
//! past it is reported over the chain: the tree is left-deep
//! along a chain, so a tree is never deeper than `max_depth` links at each of
//! `max_depth` levels, and nothing that walks it (checker, compiler, a
//! package) recurses further, however long a row is.

const std = @import("std");
const expect = @import("shakedown").expect;
const ast = @import("ast.zig");
const source = @import("source.zig");

pub const max_depth = 32;

pub const Error = error{OutOfMemory};

/// Reads `words`, of file `file`, into an expression in `arena`. The first problem is reported to `diags`, and what
/// is left from there on is a hole, `.broken`, in the expression before it, or around it where that was whole. Each node's span is the range it is written
/// in, an operator's from its left side to its right.
pub fn parse(arena: std.mem.Allocator, gpa: std.mem.Allocator, diags: *source.Diagnostics, file: source.FileId, words: source.Placed) Error!*const ast.Expr {
    var p: Parser = .{ .arena = arena, .gpa = gpa, .diags = diags, .file = file, .text = words.text, .at = words.at };
    const e = try p.orExpr(0);
    p.space();
    if (p.i == p.text.len) return e;
    _ = try p.fail("unexpected `{s}` after the expression", .{p.text[p.i..]});
    return p.node(e.span.start, .{ .broken = e });
}

const Parser = struct {
    arena: std.mem.Allocator,
    gpa: std.mem.Allocator,
    diags: *source.Diagnostics,
    file: source.FileId,
    text: []const u8,
    /// Where `text` starts in its file.
    at: u32,
    i: usize = 0,
    /// A problem was reported: what is left is not read, and nothing more is said of it.
    failed: bool = false,

    // Where the parser stands in the file.
    fn here(p: *const Parser) u32 {
        return p.at + @as(u32, @intCast(p.i)); // safe: the text is a part of a file of at most lines.max_bytes
    }

    // A problem with what is left, from where the parser stands; with nothing left, with what was written.
    fn fail(p: *Parser, comptime fmt: []const u8, args: anytype) Error!*const ast.Expr {
        const end = p.at + @as(u32, @intCast(p.text.len)); // safe: as `here`
        return p.failAt(.{ .file = p.file, .start = if (p.here() < end) p.here() else p.at, .end = end }, fmt, args);
    }

    // A problem at `span`: the hole that stands for all that is left.
    fn failAt(p: *Parser, span: source.Span, comptime fmt: []const u8, args: anytype) Error!*const ast.Expr {
        if (!p.failed) try p.diags.add(p.gpa, span, .err, fmt, args);
        p.failed = true;
        const start = p.here();
        p.i = p.text.len;
        return p.node(start, .{ .broken = null });
    }

    fn space(p: *Parser) void {
        while (p.i < p.text.len and p.text[p.i] == ' ') p.i += 1;
    }

    // A node from `start` to where the parser stands, past all it is made of.
    fn node(p: *Parser, start: u32, kind: @FieldType(ast.Expr, "kind")) Error!*const ast.Expr {
        const e = try p.arena.create(ast.Expr);
        e.* = .{ .span = .{ .file = p.file, .start = start, .end = p.here() }, .kind = kind };
        return e;
    }

    // The word that starts here, a name with its module's among them, `harbour.met`, or none; it is not taken.
    fn peekWord(p: *Parser) []const u8 {
        p.space();
        var j = p.i;
        while (j < p.text.len and (isWord(p.text[j]) or (p.text[j] == '.' and j > p.i and j + 1 < p.text.len and isWord(p.text[j + 1])))) j += 1;
        return p.text[p.i..j];
    }

    fn keyword(p: *Parser, word: []const u8) bool {
        const w = p.peekWord();
        if (!std.mem.eql(u8, w, word)) return false;
        p.i += w.len;
        return true;
    }

    // A chain past `max_depth`, reported from where it begins to the end of what was written.
    fn tooLong(p: *Parser, start: u32, comptime links: []const u8) Error!*const ast.Expr {
        const end = p.at + @as(u32, @intCast(p.text.len)); // safe: as `here`
        return p.failAt(.{ .file = p.file, .start = start, .end = end }, "this chain is longer than an expression holds: " ++ links ++ " join at most {d} links in one chain", .{max_depth});
    }

    // `depth` is how many parentheses, calls and `not`s what is read stands in.
    fn orExpr(p: *Parser, depth: usize) Error!*const ast.Expr {
        if (depth > max_depth) return p.fail("the expression nests deeper than {d}", .{max_depth});
        var lhs = try p.andExpr(depth);
        var links: usize = 0;
        while (true) {
            if (!p.keyword("or")) return lhs;
            links += 1;
            if (links > max_depth) return p.tooLong(lhs.span.start, "`or`");
            lhs = try p.node(lhs.span.start, .{ .binary = .{ .op = .@"or", .lhs = lhs, .rhs = try p.andExpr(depth) } });
        }
    }

    fn andExpr(p: *Parser, depth: usize) Error!*const ast.Expr {
        var lhs = try p.notExpr(depth);
        var links: usize = 0;
        while (true) {
            if (!p.keyword("and")) return lhs;
            links += 1;
            if (links > max_depth) return p.tooLong(lhs.span.start, "`and`");
            lhs = try p.node(lhs.span.start, .{ .binary = .{ .op = .@"and", .lhs = lhs, .rhs = try p.notExpr(depth) } });
        }
    }

    fn notExpr(p: *Parser, depth: usize) Error!*const ast.Expr {
        if (depth > max_depth) return p.fail("the expression nests deeper than {d}", .{max_depth});
        p.space();
        const at = p.here();
        if (p.keyword("not")) return p.node(at, .{ .not = try p.notExpr(depth + 1) });
        return p.relExpr(depth);
    }

    fn relExpr(p: *Parser, depth: usize) Error!*const ast.Expr {
        const lhs = try p.sumExpr(depth);
        p.space();
        const op: ?ast.Expr.Op = if (p.eat("!=")) .ne else if (p.eat("<=")) .le else if (p.eat(">=")) .ge else if (p.eat("<")) .lt else if (p.eat(">")) .gt else if (p.eat("=")) .eq else if (p.keyword("hasnt")) .hasnt else if (p.keyword("has")) .has else null;
        const o = op orelse return lhs;
        return p.node(lhs.span.start, .{ .binary = .{ .op = o, .lhs = lhs, .rhs = try p.sumExpr(depth) } });
    }

    // Atoms added and subtracted, left to right, at most `max_depth` links.
    fn sumExpr(p: *Parser, depth: usize) Error!*const ast.Expr {
        var lhs = try p.atom(depth);
        var links: usize = 0;
        while (true) {
            p.space();
            if (p.i == p.text.len) return lhs;
            const op: ast.Expr.Op = switch (p.text[p.i]) {
                '+' => .add,
                '-' => if (p.i + 1 < p.text.len and p.text[p.i + 1] == '>') return lhs else .sub,
                '*', '/', '%' => return p.formula(lhs),
                else => return lhs,
            };
            p.i += 1;
            links += 1;
            if (links > max_depth) return p.tooLong(lhs.span.start, "`+` and `-`");
            lhs = try p.node(lhs.span.start, .{ .binary = .{ .op = op, .lhs = lhs, .rhs = try p.atom(depth) } });
        }
    }

    // `*`, `/` or `%` where a sum, `lhs` so far, would go on: the boundary of what a story computes.
    fn formula(p: *Parser, lhs: *const ast.Expr) Error!*const ast.Expr {
        const at = p.here();
        const what = switch (p.text[p.i]) {
            '*' => "`*` multiplies",
            '/' => "`/` divides",
            else => "`%` takes a remainder",
        };
        _ = try p.failAt(.{ .file = p.file, .start = at, .end = at + 1 }, "{s}, and a formula is the game's: a story adds and subtracts, and asks the game by name, through a query in `extern:`", .{what});
        return p.node(lhs.span.start, .{ .broken = lhs });
    }

    fn eat(p: *Parser, s: []const u8) bool {
        p.space();
        if (!std.mem.startsWith(u8, p.text[p.i..], s)) return false;
        p.i += s.len;
        return true;
    }

    fn atom(p: *Parser, depth: usize) Error!*const ast.Expr {
        p.space();
        const at = p.here();
        if (p.i == p.text.len) return p.fail("an expression is missing here", .{});
        const c = p.text[p.i];
        if (c == '(') {
            p.i += 1;
            const e = try p.orExpr(depth + 1);
            if (p.eat(")")) return e;
            _ = try p.fail("`(` is not closed", .{});
            return p.node(at, .{ .broken = e });
        }
        if (c == '"') {
            const end = std.mem.findScalarPos(u8, p.text, p.i + 1, '"') orelse return p.fail("the text is not closed with `\"`", .{});
            const s = p.text[p.i + 1 .. end];
            p.i = end + 1;
            return p.node(at, .{ .string = s });
        }
        if (std.ascii.isDigit(c) or (c == '-' and p.i + 1 < p.text.len and std.ascii.isDigit(p.text[p.i + 1]))) {
            var j = p.i + 1;
            while (j < p.text.len and std.ascii.isDigit(p.text[j])) j += 1;
            // a word that only begins with digits is a name, `2nd`
            if (c == '-' or j == p.text.len or !isWord(p.text[j])) {
                const n = std.fmt.parseInt(i64, p.text[p.i..j], 10) catch return p.fail("`{s}` is not a number riverrun can hold", .{p.text[p.i..j]});
                p.i = j;
                return p.node(at, .{ .int = n });
            }
        }
        const word = p.peekWord();
        if (word.len == 0 and c == '-') return p.fail("`-` stands between two values: a number may be written `-3`, and `0 - x` takes `x` from nothing", .{});
        if (word.len == 0) return p.fail("`{s}` cannot start an expression", .{p.text[p.i..][0..characterLen(p.text[p.i..])]});
        p.i += word.len;
        if (std.mem.eql(u8, word, "true")) return p.node(at, .{ .boolean = true });
        if (std.mem.eql(u8, word, "false")) return p.node(at, .{ .boolean = false });
        if (p.i < p.text.len and p.text[p.i] == '(') {
            p.i += 1;
            var args: std.ArrayList(ast.Expr) = .empty;
            if (!p.eat(")")) {
                while (true) {
                    try args.append(p.arena, (try p.orExpr(depth + 1)).*);
                    if (p.eat(")")) break;
                    if (!p.eat(",")) return p.fail("expected `,` or `)` in the call to `{s}`", .{word});
                }
            }
            const name: ast.Name = .{ .text = word, .span = .{ .file = p.file, .start = at, .end = at + @as(u32, @intCast(word.len)) } }; // safe: as `here`
            return p.node(at, .{ .call = .{ .span = .{ .file = p.file, .start = at, .end = p.here() }, .name = name, .args = try args.toOwnedSlice(p.arena) } });
        }
        return p.node(at, .{ .name = word });
    }
};

// How many bytes the character `text` begins with takes: one where what is there is no UTF-8.
fn characterLen(text: []const u8) usize {
    const n = std.unicode.utf8ByteSequenceLength(text[0]) catch return 1;
    if (n > text.len or !std.unicode.utf8ValidateSlice(text[0..n])) return 1;
    return n;
}

pub fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

// ---------------------------------------------------------------- tests

// The expression `text` is, or none where a problem was reported.
fn testParse(text: []const u8) !struct { arena: std.heap.ArenaAllocator, diags: source.Diagnostics, expr: ?*const ast.Expr } {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    var diags: source.Diagnostics = .{};
    const e = try parse(arena.allocator(), std.testing.allocator, &diags, 0, .{ .text = text, .at = 0 });
    return .{ .arena = arena, .diags = diags, .expr = if (diags.list.items.len == 0) e else null };
}

test "conditions bind as they read: not, then has and =, then and, then or" {
    var r = try testParse("not lived(stay) and kept has dad or life = go");
    defer r.arena.deinit();
    defer r.diags.deinit(std.testing.allocator);
    const e = r.expr.?;
    try expect.equal(ast.Expr.Op.@"or", e.kind.binary.op);
    const left = e.kind.binary.lhs;
    try expect.equal(ast.Expr.Op.@"and", left.kind.binary.op);
    try std.testing.expect(left.kind.binary.lhs.kind == .not);
    try std.testing.expectEqualStrings("lived", left.kind.binary.lhs.kind.not.kind.call.name.text);
    try expect.equal(ast.Expr.Op.has, left.kind.binary.rhs.kind.binary.op);
}

test "a broken expression is reported where it breaks" {
    var r = try testParse("kept has (dad");
    defer r.arena.deinit();
    defer r.diags.deinit(std.testing.allocator);
    try std.testing.expect(r.expr == null);
    try expect.equal(@as(usize, 1), r.diags.errors());
}

test "what stands before a mistake is kept, a hole after it, and the mistake said once" {
    const gpa = std.testing.allocator;
    for ([_][]const u8{ "coins > ", "coins > * and (", "coins > )" }) |words| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var diags: source.Diagnostics = .{};
        defer diags.deinit(gpa);
        const e = try parse(arena.allocator(), gpa, &diags, 0, .{ .text = words, .at = 0 });
        try expect.equal(ast.Expr.Op.gt, e.kind.binary.op);
        try std.testing.expectEqualStrings("coins", e.kind.binary.lhs.kind.name);
        try std.testing.expect(e.kind.binary.rhs.kind == .broken);
        try expect.equal(@as(usize, 1), diags.list.items.len);
    }
}

test "an expression whole before a mistake is kept in the hole" {
    const gpa = std.testing.allocator;
    for ([_][]const u8{ "coins x", "(coins", "coins * 2 > 1" }) |words| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var diags: source.Diagnostics = .{};
        defer diags.deinit(gpa);
        const e = try parse(arena.allocator(), gpa, &diags, 0, .{ .text = words, .at = 0 });
        try std.testing.expectEqualStrings("coins", e.kind.broken.?.kind.name);
        try expect.equal(source.Span{ .file = 0, .start = 0, .end = @intCast(words.len) }, e.span);
        try expect.equal(@as(usize, 1), diags.list.items.len);
    }
}

test "a letter no name holds is named whole" {
    var r = try testParse("\u{e9}t\u{e9} = 1");
    defer r.arena.deinit();
    defer r.diags.deinit(std.testing.allocator);
    try std.testing.expect(r.expr == null);
    try std.testing.expectEqualStrings("`\u{e9}` cannot start an expression", r.diags.list.items[0].message);
}

test "ints are ordered, and an expression is placed where it is written" {
    var r = try testParse("since(asked, day) >= 3 and hour < 6");
    defer r.arena.deinit();
    defer r.diags.deinit(std.testing.allocator);
    const e = r.expr.?;
    try expect.equal(ast.Expr.Op.@"and", e.kind.binary.op);
    try expect.equal(ast.Expr.Op.ge, e.kind.binary.lhs.kind.binary.op);
    try expect.equal(ast.Expr.Op.lt, e.kind.binary.rhs.kind.binary.op);
    try expect.equal(source.Span{ .file = 0, .start = 0, .end = 35 }, e.span);
    try expect.equal(source.Span{ .file = 0, .start = 27, .end = 35 }, e.kind.binary.rhs.span);
    try expect.equal(source.Span{ .file = 0, .start = 0, .end = 5 }, e.kind.binary.lhs.kind.binary.lhs.kind.call.name.span);
}

test "a name may be qualified by its module" {
    var r = try testParse("harbour.met and not harbour.seen_by(tom)");
    defer r.arena.deinit();
    defer r.diags.deinit(std.testing.allocator);
    try std.testing.expectEqualStrings("harbour.met", r.expr.?.kind.binary.lhs.kind.name);
    try std.testing.expectEqualStrings("harbour.seen_by", r.expr.?.kind.binary.rhs.kind.not.kind.call.name.text);
}

test "hasnt is not has followed by nt" {
    var r = try testParse("kept hasnt ruth");
    defer r.arena.deinit();
    defer r.diags.deinit(std.testing.allocator);
    try expect.equal(ast.Expr.Op.hasnt, r.expr.?.kind.binary.op);
}

test "a sum binds tighter than a comparison and runs left to right; parentheses group" {
    var r = try testParse("a - b + c >= d - (e + f) and x");
    defer r.arena.deinit();
    defer r.diags.deinit(std.testing.allocator);
    const ge = r.expr.?.kind.binary.lhs;
    try expect.equal(ast.Expr.Op.ge, ge.kind.binary.op);
    // (a - b) + c
    const left = ge.kind.binary.lhs;
    try expect.equal(ast.Expr.Op.add, left.kind.binary.op);
    try expect.equal(ast.Expr.Op.sub, left.kind.binary.lhs.kind.binary.op);
    try std.testing.expectEqualStrings("c", left.kind.binary.rhs.kind.name);
    try expect.equal(source.Span{ .file = 0, .start = 0, .end = 9 }, left.span);
    // d - (e + f)
    const right = ge.kind.binary.rhs;
    try expect.equal(ast.Expr.Op.sub, right.kind.binary.op);
    try expect.equal(ast.Expr.Op.add, right.kind.binary.rhs.kind.binary.op);
    try expect.equal(source.Span{ .file = 0, .start = 13, .end = 24 }, right.span);
}

test "a number may be negative, and a minus stands between two values" {
    var r = try testParse("a-3 = -2 + b");
    defer r.arena.deinit();
    defer r.diags.deinit(std.testing.allocator);
    const eq = r.expr.?.kind.binary;
    try expect.equal(ast.Expr.Op.sub, eq.lhs.kind.binary.op);
    try expect.equal(@as(i64, 3), eq.lhs.kind.binary.rhs.kind.int);
    try expect.equal(@as(i64, -2), eq.rhs.kind.binary.lhs.kind.int);
    var neg = try testParse("-a > 0");
    defer neg.arena.deinit();
    defer neg.diags.deinit(std.testing.allocator);
    try std.testing.expect(neg.expr == null);
    try std.testing.expect(std.mem.startsWith(u8, neg.diags.list.items[0].message, "`-` stands between two values"));
}

test "a word that begins with digits is a name, and digits alone a number" {
    var r = try testParse("floor = 2nd and 1st_visit and days-3 = 12");
    defer r.arena.deinit();
    defer r.diags.deinit(std.testing.allocator);
    const both = r.expr.?.kind.binary;
    try std.testing.expectEqualStrings("2nd", both.lhs.kind.binary.lhs.kind.binary.rhs.kind.name);
    try std.testing.expectEqualStrings("1st_visit", both.lhs.kind.binary.rhs.kind.name);
    try expect.equal(@as(i64, 12), both.rhs.kind.binary.rhs.kind.int);
}

test "`*`, `/` and `%` are refused where they stand, naming the game as what computes them" {
    for ([_][]const u8{ "price * 2 > coins", "coins >= price / 100", "day % 7 = 0" }, [_]u32{ 6, 15, 4 }, [_][]const u8{ "`*` multiplies", "`/` divides", "`%` takes a remainder" }) |text, at, starts| {
        var r = try testParse(text);
        defer r.arena.deinit();
        defer r.diags.deinit(std.testing.allocator);
        try std.testing.expect(r.expr == null);
        const d = r.diags.list.items[0];
        try expect.equal(source.Span{ .file = 0, .start = at, .end = at + 1 }, d.span);
        try std.testing.expect(std.mem.startsWith(u8, d.message, starts));
        try std.testing.expect(std.mem.find(u8, d.message, "asks the game by name") != null);
    }
}

test "a chain of `+`, `and` or `or` is as long as the nesting allows, and one past it is reported over the chain" {
    for ([_][]const u8{ " + ", " and ", " or " }) |link| {
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(std.testing.allocator);
        // a hundred thousand links: refused, the tree never built that deep
        for (0..100_000) |i| {
            if (i > 0) try text.appendSlice(std.testing.allocator, link);
            try text.append(std.testing.allocator, 'a');
        }
        var r = try testParse(text.items);
        defer r.arena.deinit();
        defer r.diags.deinit(std.testing.allocator);
        try std.testing.expect(r.expr == null);
        const d = r.diags.list.items[0];
        try expect.equal(source.Span{ .file = 0, .start = 0, .end = @intCast(text.items.len) }, d.span);
        try std.testing.expect(std.mem.startsWith(u8, d.message, "this chain is longer than an expression holds"));
        // as many links as a chain holds read
        var short = try testParse(text.items[0 .. max_depth * (link.len + 1) + 1]);
        defer short.arena.deinit();
        defer short.diags.deinit(std.testing.allocator);
        try std.testing.expect(short.expr != null);
    }
}

test "parentheses, calls and `not`s nest as deep as an expression does, and one more is refused" {
    for ([_][2][]const u8{ .{ "(", ")" }, .{ "f(", ")" }, .{ "not ", "" } }) |pair| {
        for ([_]usize{ 5, max_depth, max_depth + 1 }) |deep| {
            var text: std.ArrayList(u8) = .empty;
            defer text.deinit(std.testing.allocator);
            for (0..deep) |_| try text.appendSlice(std.testing.allocator, pair[0]);
            try text.append(std.testing.allocator, 'a');
            for (0..deep) |_| try text.appendSlice(std.testing.allocator, pair[1]);
            var r = try testParse(text.items);
            defer r.arena.deinit();
            defer r.diags.deinit(std.testing.allocator);
            try expect.equal(deep <= max_depth, r.expr != null);
            if (deep > max_depth) try std.testing.expectEqualStrings("the expression nests deeper than 32", r.diags.list.items[0].message);
        }
    }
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
