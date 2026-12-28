//! The C boundary: `src/ffi/riverrun.h`'s functions, each the one of its
//! name on `Opened` with its failure turned into a status. No function here
//! does more than check what it was handed, so what a call means is written
//! once, in the header for C and on `Opened` for Zig.

const types = @import("ffi/types.zig");
const Opened = @import("ffi/Opened.zig");

const Status = types.Status;

/// The status of a named error: one for each a host can do something about.
fn statusOf(e: Opened.Error) Status {
    return switch (e) {
        error.OutOfMemory => .out_of_memory,
        error.BadArgument, error.TooManyFlows => .bad_argument,
        error.AbiMismatch => .abi_mismatch,
        error.NotFound => .not_found,
        error.Busy => .busy,
        // more rules' conditions than the runtime watches: no story riverrun compiles
        error.BadStory, error.TooManyConditions => .bad_story,
        error.StoryVersion => .story_version,
        error.BadWords, error.MissingLine => .bad_words,
        error.UnboundExtern => .unbound,
        error.MismatchedExtern => .mismatched,
        error.UnknownRef => .unknown_thing,
        error.FlowNotStarted => .not_started,
        error.CallTooDeep => .call_too_deep,
        error.AwaitingChoice => .awaiting_choice,
        error.AwaitingOutcome => .awaiting_outcome,
        error.NoChoicePending => .no_choice,
        error.NoSuchChoice => .no_such_choice,
        error.ChoiceClosed => .choice_closed,
        error.NoOutcomePending => .no_outcome,
        error.TooManyOutcomes => .too_many_outcomes,
        error.NoProgress => .no_progress,
        error.QueryFailed, error.QueryWrongKind, error.BuiltinFailed => .query_failed,
        error.NoBuiltins => .no_builtins,
        error.NoKey => .no_key,
        error.Overflow => .overflow,
        error.NoFixedPoint => .no_fixed_point,
        error.WrongKind => .wrong_kind,
        error.ItemOutOfRange => .item_out_of_range,
        error.TextTooLong => .text_too_long,
        error.NotUtf8 => .not_utf8,
        error.WrongKey => .wrong_key,
        error.TooManyKeys => .too_many_keys,
        error.OutOfBounds => .out_of_bounds,
        error.BadSave => .bad_save,
        error.SaveVersion => .save_version,
        error.WrongScope => .wrong_scope,
    };
}

fn number(s: Status) i32 {
    return @backingInt(s);
}

const bad = number(.bad_argument);

fn done(result: Opened.Error!void) i32 {
    result catch |e| return number(statusOf(e));
    return number(.ok);
}

// `to` is filled only where nothing failed.
fn fill(comptime T: type, to: *T, result: Opened.Error!T) i32 {
    to.* = result catch |e| return number(statusOf(e));
    return number(.ok);
}

export fn riverrun_abi() u32 {
    return types.abi;
}

export fn riverrun_status_text(status: i32) [*:0]const u8 {
    return @as(Status, @fromBackingInt(status)).text().ptr;
}

export fn riverrun_open(options: ?*const types.Options, out: ?*?*Opened) i32 {
    const to = out orelse return bad;
    to.* = null;
    to.* = Opened.open(options orelse return bad) catch |e| return number(statusOf(e));
    return number(.ok);
}

export fn riverrun_close(story: ?*Opened) void {
    if (story) |o| o.close();
}

export fn riverrun_words(story: ?*Opened, words: types.Bytes) i32 {
    const o = story orelse return bad;
    return done(o.setWords(words));
}

export fn riverrun_start(story: ?*Opened, flow: u32, section: types.Text) i32 {
    const o = story orelse return bad;
    return done(o.start(flow, section));
}

export fn riverrun_next(story: ?*Opened, flow: u32, out: ?*types.Step) i32 {
    const o = story orelse return bad;
    // asked first: a step taken and handed to no one would be lost
    const to = out orelse return bad;
    return fill(types.Step, to, o.next(flow));
}

export fn riverrun_held(story: ?*Opened, flow: u32, out: ?*types.Step) i32 {
    const o = story orelse return bad;
    const to = out orelse return bad;
    return fill(types.Step, to, o.held(flow));
}

export fn riverrun_apply(story: ?*Opened, flow: u32) i32 {
    const o = story orelse return bad;
    return done(o.apply(flow));
}

export fn riverrun_choose(story: ?*Opened, flow: u32, choice: usize) i32 {
    const o = story orelse return bad;
    return done(o.choose(flow, choice));
}

export fn riverrun_offer_again(story: ?*Opened, flow: u32) i32 {
    const o = story orelse return bad;
    return done(o.offerAgain(flow));
}

export fn riverrun_outcome(story: ?*Opened, flow: u32, value: ?*const types.Value) i32 {
    const o = story orelse return bad;
    return done(o.outcome(flow, value orelse return bad));
}

export fn riverrun_interrupt(story: ?*Opened, flow: u32, section: types.Text) i32 {
    const o = story orelse return bad;
    return done(o.interrupt(flow, section));
}

export fn riverrun_stop(story: ?*Opened, flow: u32) i32 {
    const o = story orelse return bad;
    return done(o.stop(flow));
}

export fn riverrun_where(story: ?*Opened, flow: u32, section: ?*types.Text, part: ?*types.Text) i32 {
    const o = story orelse return bad;
    const to_section = section orelse return bad;
    const to_part = part orelse return bad;
    const w = o.where(flow) catch |e| return number(statusOf(e));
    to_section.* = w.section;
    to_part.* = w.part;
    return number(.ok);
}

export fn riverrun_section_tags(story: ?*Opened, section: types.Text, tags: ?*[*]const types.Tag, tags_len: ?*usize) i32 {
    const o = story orelse return bad;
    const to = tags orelse return bad;
    const to_len = tags_len orelse return bad;
    const list = o.sectionTags(section) catch |e| return number(statusOf(e));
    to.* = list.ptr;
    to_len.* = list.len;
    return number(.ok);
}

export fn riverrun_settle(story: ?*Opened) i32 {
    const o = story orelse return bad;
    return done(o.settle());
}

export fn riverrun_fact(story: ?*const Opened, name: types.Text, out: ?*u32) i32 {
    const o = story orelse return bad;
    return fill(u32, out orelse return bad, o.factNamed(name));
}

export fn riverrun_scope(story: ?*const Opened, name: types.Text, out: ?*u32) i32 {
    const o = story orelse return bad;
    return fill(u32, out orelse return bad, o.scopeNamed(name));
}

export fn riverrun_item(story: ?*const Opened, fact: u32, name: types.Text, out: ?*u32) i32 {
    const o = story orelse return bad;
    return fill(u32, out orelse return bad, o.item(fact, name));
}

export fn riverrun_item_name(story: ?*const Opened, fact: u32, item: u32, out: ?*types.Text) i32 {
    const o = story orelse return bad;
    return fill(types.Text, out orelse return bad, o.itemName(fact, item));
}

export fn riverrun_get(story: ?*const Opened, fact: u32, out: ?*types.Value) i32 {
    const o = story orelse return bad;
    return fill(types.Value, out orelse return bad, o.get(fact, null));
}

export fn riverrun_set(story: ?*Opened, fact: u32, value: ?*const types.Value) i32 {
    const o = story orelse return bad;
    return done(o.set(fact, null, value orelse return bad));
}

export fn riverrun_get_key(story: ?*const Opened, fact: u32, key: u64, out: ?*types.Value) i32 {
    const o = story orelse return bad;
    return fill(types.Value, out orelse return bad, o.get(fact, key));
}

export fn riverrun_set_key(story: ?*Opened, fact: u32, key: u64, value: ?*const types.Value) i32 {
    const o = story orelse return bad;
    return done(o.set(fact, key, value orelse return bad));
}

export fn riverrun_set_owner(story: ?*Opened, scope: u32, owner: u64) i32 {
    const o = story orelse return bad;
    return done(o.setOwner(scope, owner));
}

export fn riverrun_save_facts(story: ?*Opened, scope: u32, out: ?*types.Bytes) i32 {
    const o = story orelse return bad;
    const to = out orelse return bad;
    to.* = .of(o.saveFacts(scope) catch |e| return number(statusOf(e)));
    return number(.ok);
}

export fn riverrun_save_flows(story: ?*Opened, out: ?*types.Bytes) i32 {
    const o = story orelse return bad;
    const to = out orelse return bad;
    to.* = .of(o.saveFlows() catch |e| return number(statusOf(e)));
    return number(.ok);
}

export fn riverrun_load_facts(story: ?*Opened, scope: u32, save: types.Bytes, report: ?*types.Report) i32 {
    const o = story orelse return bad;
    const told = o.loadFacts(scope, save) catch |e| return number(statusOf(e));
    if (report) |r| r.* = told;
    return number(.ok);
}

export fn riverrun_load_flows(story: ?*Opened, save: types.Bytes, report: ?*types.Report) i32 {
    const o = story orelse return bad;
    const told = o.loadFlows(save) catch |e| return number(statusOf(e));
    if (report) |r| r.* = told;
    return number(.ok);
}

export fn riverrun_migrate(story: ?*Opened) i32 {
    const o = story orelse return bad;
    return done(o.migrate());
}

test {
    _ = @import("ffi/raw.zig");
    _ = @import("ffi/convert.zig");
    _ = @import("ffi/Opened.zig");
    _ = @import("ffi/header_test.zig");
}
