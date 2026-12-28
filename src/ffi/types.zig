//! What crosses the C boundary, as `riverrun.h` declares it: every struct
//! and every number here is one there, and the header's test holds the two
//! to each other. A pointer here is only what the host said it is; `raw`
//! reads it.

/// The boundary's version, `RIVERRUN_ABI`.
pub const abi: u32 = 1;
/// `RIVERRUN_NONE`.
pub const none: u32 = 0xffff_ffff;

/// `riverrun_status`.
pub const Status = enum(i32) {
    ok = 0,
    out_of_memory = 1,
    bad_argument = 2,
    abi_mismatch = 3,
    not_found = 4,
    busy = 5,
    bad_story = 10,
    story_version = 11,
    bad_words = 12,
    unbound = 13,
    mismatched = 14,
    unknown_thing = 15,
    not_started = 20,
    call_too_deep = 21,
    awaiting_choice = 22,
    awaiting_outcome = 23,
    no_choice = 24,
    no_such_choice = 25,
    choice_closed = 26,
    no_outcome = 27,
    too_many_outcomes = 28,
    no_progress = 29,
    query_failed = 40,
    no_builtins = 41,
    no_key = 42,
    overflow = 43,
    no_fixed_point = 44,
    wrong_kind = 60,
    item_out_of_range = 61,
    text_too_long = 62,
    not_utf8 = 63,
    wrong_key = 64,
    too_many_keys = 65,
    out_of_bounds = 66,
    bad_save = 80,
    save_version = 81,
    wrong_scope = 82,
    /// A number no status has, which only a host's own function can answer with.
    _,

    /// In a few words, as `riverrun_status_text` gives it.
    pub fn text(s: Status) [:0]const u8 {
        return switch (s) {
            .ok => "no failure",
            .out_of_memory => "out of memory",
            .bad_argument => "an argument is null where it may not be, or past the last",
            .abi_mismatch => "the header is another version's than the library",
            .not_found => "the story has nothing of that name",
            .busy => "the story is asking the host something: only its facts can be reached",
            .bad_story => "the bytes are no compiled story, or a damaged one",
            .story_version => "the story was compiled by another version: compile it again",
            .bad_words => "the table of words is damaged, or is not the story's",
            .unbound => "a query or an action the story declares is not bound",
            .mismatched => "a query or an action is bound with another signature than the story's",
            .unknown_thing => "the host does not know a thing the story names",
            .not_started => "the flow was not started",
            .call_too_deep => "calls, interruptions and pools are nested too deep",
            .awaiting_choice => "the flow waits for a choice",
            .awaiting_outcome => "the flow waits for an action's outcome",
            .no_choice => "the flow offers no choices",
            .no_such_choice => "the choice is past the last offered",
            .choice_closed => "the choice is shown closed",
            .no_outcome => "the flow waits for no outcome",
            .too_many_outcomes => "one step asks for too many outcomes",
            .no_progress => "the flow goes round without saying anything",
            .query_failed => "a query or an action failed, or answered with another kind",
            .no_builtins => "the condition is a package's, which is told from Zig",
            .no_key => "a fact kept per thing is written for no thing",
            .overflow => "a sum passed what an int holds",
            .no_fixed_point => "the rules never stop firing",
            .wrong_kind => "the value is not of the fact's kind",
            .item_out_of_range => "the item is past the fact's last",
            .text_too_long => "the text is longer than a fact holds",
            .not_utf8 => "the text is not UTF-8",
            .wrong_key => "a fact kept per thing takes a key, and no other does",
            .too_many_keys => "the fact is kept for as many things as it can be",
            .out_of_bounds => "the int is past the fact's bounds",
            .bad_save => "the bytes are no save, or a damaged one",
            .save_version => "the save is another version's",
            .wrong_scope => "the save is of another scope",
            _ => "no status of riverrun's",
        };
    }
};

/// `riverrun_text`.
pub const Text = extern struct {
    ptr: ?[*]const u8 = null,
    len: usize = 0,

    /// `s`, lent.
    pub fn of(s: []const u8) Text {
        return .{ .ptr = s.ptr, .len = s.len };
    }
};

/// `riverrun_bytes`, which is laid out as `Text` is.
pub const Bytes = Text;

/// `riverrun_allocator`.
pub const Allocator = extern struct {
    user: ?*anyopaque = null,
    allocate: ?*const fn (user: ?*anyopaque, size: usize, alignment: usize) callconv(.c) ?*anyopaque = null,
    release: ?*const fn (user: ?*anyopaque, ptr: ?*anyopaque, size: usize, alignment: usize) callconv(.c) void = null,
};

/// `riverrun_value`: its kind is `facts.Kind`'s number.
pub const Value = extern struct {
    kind: u32 = 0,
    as: extern union {
        boolean: u32,
        integer: i64,
        item: u32,
        items: [4]u64,
        text: Text,
        ref: u64,
    } = .{ .items = @splat(0) },
};

/// `riverrun_context`.
pub const Context = extern struct {
    flow: u32,
    owners_len: u32,
    owners: [*]const u64,
};

/// `riverrun_call`: a status, as the number it is, since any may come back.
pub const Call = *const fn (user: ?*anyopaque, context: *const Context, args: [*]const Value, args_len: usize, answer: *Value) callconv(.c) i32;

/// `riverrun_extern`.
pub const Extern = extern struct {
    name: Text = .{},
    params: ?[*]const u32 = null,
    params_len: usize = 0,
    returns: u32 = none,
    call: ?Call = null,
    user: ?*anyopaque = null,
};

/// A plural category or a gender, by its number.
pub const Category = enum(u32) {
    other = 0,
    zero = 1,
    one = 2,
    two = 3,
    few = 4,
    many = 5,
    masculine = 6,
    feminine = 7,
    neuter = 8,
    _,

    /// The word a table's branches name it by; `other` for a number that is none.
    pub fn word(c: Category) []const u8 {
        return switch (c) {
            .other, _ => "other",
            .zero => "zero",
            .one => "one",
            .two => "two",
            .few => "few",
            .many => "many",
            .masculine => "masculine",
            .feminine => "feminine",
            .neuter => "neuter",
        };
    }
};

/// `riverrun_options`.
pub const Options = extern struct {
    abi: u32 = 0,
    graph: Bytes = .{},
    words: Bytes = .{},
    allocator: Allocator = .{},
    externs: ?[*]const Extern = null,
    externs_len: usize = 0,
    user: ?*anyopaque = null,
    resolve: ?*const fn (user: ?*anyopaque, kind: Text, id: Text) callconv(.c) u64 = null,
    plural: ?*const fn (user: ?*anyopaque, locale: Text, n: i64) callconv(.c) u32 = null,
    gender: ?*const fn (user: ?*anyopaque, ref: u64) callconv(.c) u32 = null,
    problem: ?*const fn (user: ?*anyopaque, why: i32, name: Text) callconv(.c) void = null,
    seed: i64 = 0,
};

/// `riverrun_tag`.
pub const Tag = extern struct {
    key: Text,
    values: [*]const Text,
    values_len: usize,
};

/// `riverrun_mark`.
pub const Mark = extern struct {
    key: Text,
    values: [*]const Text,
    values_len: usize,
    start: usize,
    end: usize,
};

/// `riverrun_choice`.
pub const Choice = extern struct {
    id: u64,
    text: Text,
    marks: [*]const Mark,
    marks_len: usize,
    tags: [*]const Tag,
    tags_len: usize,
    open: u32,
};

/// What an effect does, by its number.
pub const EffectKind = enum(u32) { set = 0, add = 1, remove = 2, change = 3, call = 4 };

/// `riverrun_effect`.
pub const Effect = extern struct {
    kind: EffectKind,
    fact: u32 = none,
    keyed: u32 = 0,
    key: u64 = 0,
    value: Value = .{},
    action: Text = .{},
    args: ?[*]const Value = null,
    args_len: usize = 0,
};

/// What a step is, by its number.
pub const StepKind = enum(u32) { end = 0, line = 1, choices = 2, effects = 3, action = 4 };

/// `riverrun_step`.
pub const Step = extern struct {
    kind: StepKind = .end,
    id: u64 = 0,
    id_text: Text = .{},
    section: Text = .{},
    part: Text = .{},
    speaker: Text = .{},
    name: Text = .{},
    text: Text = .{},
    marks: ?[*]const Mark = null,
    marks_len: usize = 0,
    tags: ?[*]const Tag = null,
    tags_len: usize = 0,
    choices: ?[*]const Choice = null,
    choices_len: usize = 0,
    effects: ?[*]const Effect = null,
    effects_len: usize = 0,
};

/// `riverrun_report`.
pub const Report = extern struct {
    same_story: u32 = 0,
    dropped: u32 = 0,
    added: u32 = 0,
    lost: u32 = 0,
    clamped: u32 = 0,
    moved: u32 = 0,
    released: u32 = 0,
};
