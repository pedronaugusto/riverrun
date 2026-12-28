//! `riverrun.h` held to the exports: `header_test.c` includes it, says what
//! it makes of every struct and number, and tells a story through every
//! function, with the allocator given here, which misses nothing given back.

const std = @import("std");
const expect = @import("shakedown").expect;
const river = @import("riverrun");
const toll = @import("toll");
const types = @import("types.zig");
const Opened = @import("Opened.zig");

const Row = extern struct { name: [*:0]const u8, value: i64 };

extern fn riverrun_test_rows(out: *[*]const Row) usize;
extern fn riverrun_test_play(graph: types.Bytes, words: types.Bytes, allocator: types.Allocator) c_int;

/// Each struct by the header's name for it.
const structs = .{
    .{ "riverrun_text", types.Text },
    .{ "riverrun_bytes", types.Bytes },
    .{ "riverrun_allocator", types.Allocator },
    .{ "riverrun_value", types.Value },
    .{ "riverrun_context", types.Context },
    .{ "riverrun_extern", types.Extern },
    .{ "riverrun_options", types.Options },
    .{ "riverrun_tag", types.Tag },
    .{ "riverrun_mark", types.Mark },
    .{ "riverrun_choice", types.Choice },
    .{ "riverrun_effect", types.Effect },
    .{ "riverrun_step", types.Step },
    .{ "riverrun_report", types.Report },
};

/// Each set of numbers: a member `bad_story` is the header's `RIVERRUN_BAD_STORY`.
const numbers = .{ types.Status, river.facts.Kind, types.Category, types.EffectKind, types.StepKind };

fn headers(name: []const u8) !i64 {
    var rows: [*]const Row = undefined;
    const len = riverrun_test_rows(&rows);
    for (rows[0..len]) |r| if (std.mem.eql(u8, std.mem.span(r.name), name)) return r.value;
    std.debug.print("header_test.c has no row `{s}`\n", .{name});
    return error.TestUnexpectedResult;
}

fn same(name: []const u8, value: i64) !void {
    const said = try headers(name);
    if (said == value) return;
    std.debug.print("`{s}` is {d} in riverrun.h and {d} here\n", .{ name, said, value });
    return error.TestUnexpectedResult;
}

test "every struct and every number of the header is the exports'" {
    @setEvalBranchQuota(20_000);
    var checked: usize = 0;
    inline for (structs) |s| {
        try same(s[0], @sizeOf(s[1]));
        checked += 1;
        inline for (@typeInfo(s[1]).@"struct".field_names) |field| {
            try same(s[0] ++ "." ++ field, @offsetOf(s[1], field));
            checked += 1;
        }
    }
    var buffer: [64]u8 = undefined;
    inline for (numbers) |E| {
        inline for (@typeInfo(E).@"enum".field_names) |name| {
            const prefix = "RIVERRUN_";
            @memcpy(buffer[0..prefix.len], prefix);
            const upper = std.ascii.upperString(buffer[prefix.len..], name);
            try same(buffer[0 .. prefix.len + upper.len], @backingInt(@field(E, name)));
            checked += 1;
        }
    }
    try same("RIVERRUN_ABI", types.abi);
    try same("RIVERRUN_NONE", types.none);
    try same("RIVERRUN_NO_FLOW", river.run.no_flow);
    try same("RIVERRUN_FLOWS", river.run.max_flows);
    // and the header has no other
    var rows: [*]const Row = undefined;
    try expect.equal(checked + 4, riverrun_test_rows(&rows));
}

// An allocator of Zig's as a C host gives one.
fn lent(gpa: *const std.mem.Allocator) types.Allocator {
    const Lent = struct {
        fn allocate(user: ?*anyopaque, size: usize, alignment: usize) callconv(.c) ?*anyopaque {
            const a: *const std.mem.Allocator = @ptrCast(@alignCast(user)); // safe: given by `lent`
            return a.rawAlloc(size, .fromByteUnits(alignment), @returnAddress());
        }

        fn release(user: ?*anyopaque, ptr: ?*anyopaque, size: usize, alignment: usize) callconv(.c) void {
            const a: *const std.mem.Allocator = @ptrCast(@alignCast(user)); // safe: given by `lent`
            const bytes: [*]u8 = @ptrCast(ptr.?); // safe: given by `allocate`
            a.rawFree(bytes[0..size], .fromByteUnits(alignment), @returnAddress());
        }
    };
    return .{ .user = @constCast(gpa), .allocate = Lent.allocate, .release = Lent.release }; // safe: read alone, through a const pointer
}

test "a story is told from C, and all it was lent comes back" {
    const gpa = std.testing.allocator;
    const at = riverrun_test_play(.of(toll.graph), .of(toll.words), lent(&gpa));
    if (at != 0) std.debug.print("header_test.c:{d}: a promise is not kept\n", .{at});
    try expect.equal(@as(c_int, 0), at);
}

test "a story told from C ends without a leak wherever memory runs out" {
    var i: usize = 0;
    while (true) : (i += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = i });
        const gpa = failing.allocator();
        // what it was at then is a status, and which one is each function's own test
        const at = riverrun_test_play(.of(toll.graph), .of(toll.words), lent(&gpa));
        try expect.equal(failing.allocated_bytes, failing.freed_bytes);
        if (!failing.has_induced_failure) return expect.equal(@as(c_int, 0), at);
    }
}

// The toll's queries, each answered with a failure where `user` says so.
const Tolls = struct {
    failing: bool = false,

    fn owes(user: ?*anyopaque, _: *const types.Context, _: [*]const types.Value, _: usize, answer: *types.Value) callconv(.c) i32 {
        const t: *const Tolls = @ptrCast(@alignCast(user)); // safe: given by `externs`
        // an int, where the story declares a bool, is a failure too
        answer.* = if (t.failing) .{ .kind = 1, .as = .{ .integer = 1 } } else .{ .kind = 0, .as = .{ .boolean = 1 } };
        return @backingInt(types.Status.ok);
    }

    fn act(user: ?*anyopaque, _: *const types.Context, _: [*]const types.Value, _: usize, answer: *types.Value) callconv(.c) i32 {
        const t: *const Tolls = @ptrCast(@alignCast(user)); // safe: given by `externs`
        answer.* = .{ .kind = 0, .as = .{ .boolean = 1 } };
        // a number no status has is a failure as any other
        return if (t.failing) 12_345 else @backingInt(types.Status.ok);
    }

    const one_int = [_]u32{1};
    const one_text = [_]u32{4};

    fn externs(t: *Tolls) [3]types.Extern {
        return .{
            .{ .name = .of("owes"), .params = &one_int, .params_len = 1, .returns = 0, .call = owes, .user = t },
            .{ .name = .of("pay"), .params = &one_int, .params_len = 1, .returns = 0, .call = act, .user = t },
            .{ .name = .of("ring"), .params = &one_text, .params_len = 1, .call = act, .user = t },
        };
    }
};

fn opened(gpa: *const std.mem.Allocator, externs: []const types.Extern) Opened.Error!*Opened {
    return Opened.open(&.{ .abi = types.abi, .graph = .of(toll.graph), .words = .of(toll.words), .allocator = lent(gpa), .externs = externs.ptr, .externs_len = externs.len });
}

test "a host's function that fails, or answers with another kind, is a failed query, and the flow stays where it was" {
    const gpa = std.testing.allocator;
    var tolls: Tolls = .{};
    const externs = tolls.externs();
    const o = try opened(&gpa, &externs);
    defer o.close();
    try o.start(0, .of("landing"));
    try expect.equal(types.StepKind.line, (try o.next(0)).kind);
    tolls.failing = true;
    try expect.failure(error.QueryFailed, o.next(0));
    try std.testing.expectEqualStrings("landing", (try o.where(0)).section.ptr.?[0.."landing".len]);
    tolls.failing = false;
    try expect.equal(types.StepKind.choices, (try o.next(0)).kind);
    try o.choose(0, 0);
    try expect.equal(types.StepKind.action, (try o.next(0)).kind);
    tolls.failing = true;
    try expect.failure(error.QueryFailed, o.apply(0));
    try expect.failure(error.AwaitingOutcome, o.next(0));
    // taken up where it failed
    tolls.failing = false;
    try o.apply(0);
    try expect.equal(types.StepKind.line, (try o.next(0)).kind);
}

test "an outcome the host gives itself is what apply would have given" {
    const gpa = std.testing.allocator;
    var tolls: Tolls = .{};
    const externs = tolls.externs();
    const o = try opened(&gpa, &externs);
    defer o.close();
    try o.start(0, .of("landing"));
    _ = try o.next(0);
    _ = try o.next(0);
    try o.choose(0, 0);
    _ = try o.next(0);
    try expect.failure(error.WrongKind, o.outcome(0, &.{ .kind = 1, .as = .{ .integer = 1 } }));
    try o.outcome(0, &.{ .kind = 0, .as = .{ .boolean = 0 } });
    tolls.failing = true;
    try o.apply(0); // nothing is owed, so nothing is performed
    // not paid, so nothing is said of the step
    try expect.equal(types.StepKind.effects, (try o.next(0)).kind);
}

test "a line memory ran out for is still held, and what it asks still to be applied" {
    var i: usize = 0;
    while (true) : (i += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{});
        const gpa = failing.allocator();
        var tolls: Tolls = .{};
        const externs = tolls.externs();
        const o = try opened(&gpa, &externs);
        defer o.close();
        try o.start(0, .of("landing"));
        failing.fail_index = failing.alloc_index + i;
        const said = o.next(0);
        failing.fail_index = std.math.maxInt(usize);
        const whole = if (said) |_| true else |e| blk: {
            try expect.equal(@as(Opened.Error, error.OutOfMemory), e);
            break :blk false;
        };
        // the step was taken, or the flow is where it was
        if (!whole and (try o.held(0)).kind == .end) try expect.equal(types.StepKind.line, (try o.next(0)).kind);
        try o.apply(0);
        try expect.equal(@as(i64, 1), o.memory.get(o.story.factNamed("crossings").?).int);
        if (whole) return;
    }
}

test "an action a rule performs that fails keeps no other effect from being applied" {
    const gpa = std.testing.allocator;
    var tolls: Tolls = .{};
    const externs = tolls.externs();
    const o = try opened(&gpa, &externs);
    defer o.close();
    const crossings = o.story.factNamed("crossings").?;
    const ring = for (0..o.story.len(.externs)) |i| {
        if (std.mem.eql(u8, o.story.externFn(.fromRaw(@intCast(i))).name, "ring")) break river.facts.ExternId.fromRaw(@intCast(i)); // safe: an extern's id is 16 bits
    } else return error.TestUnexpectedResult;
    const effects = [_]river.facts.Effect{
        .{ .call = .{ .action = ring, .args = &.{.{ .text = "Otto" }}, .result = null } },
        .{ .change = .{ .fact = crossings, .by = 3 } },
    };
    const fired = [_]river.react.Fired{.{ .section = .fromRaw(0), .rule = 0, .name = "lit", .tags = .empty, .effects = &effects }};
    tolls.failing = true;
    try expect.failure(error.QueryFailed, o.carryOut(&fired));
    try expect.equal(@as(i64, 3), o.memory.get(crossings).int);
}
