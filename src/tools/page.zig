//! A story as a page a reader opens: one HTML file with the story, its
//! player and what draws it, and nothing it has to fetch.
//!
//! `write` makes the file. `Teller` is the player's side of it, which
//! `tools/page.zig` compiles to WebAssembly with the game's vocabulary: a
//! `Play`, the one `riverrun play` drives, whose events it gives as what a
//! reader is shown (`Screen`), and which takes the rows a player types.
//! `page/page.js` draws the one and hands back the other.

const std = @import("std");
const runtime = @import("riverrun");
const river = @import("riverrun-compiler");
const walk = @import("walk.zig");
const Play = @import("Play.zig");
const transcript = @import("transcript.zig");
const script = @import("script.zig");

const story = runtime.story;
const Writer = std.Io.Writer;

const front = @embedFile("page/page.js");
const look = @embedFile("page/page.css");

/// What a page is made of.
pub const Page = struct {
    /// What the browser calls it.
    title: []const u8,
    /// `tools/page.zig` compiled to WebAssembly with the story's vocabulary.
    player: []const u8,
    /// The story and its words, as they were compiled.
    graph: []const u8,
    words: []const u8,
    start: Start,
    /// A stylesheet of the author's, after the page's own.
    style: []const u8 = "",
};

/// Where a page's story starts, and what the game has done by then.
pub const Start = struct {
    /// The section it starts at, or a part, `section.part`.
    section: []const u8,
    /// Rows as a player types them: `:set coins = 3`, `:wait 27`, a package's command. Each is one line.
    given: []const []const u8 = &.{},
};

pub const WriteError = Writer.Error || story.Error || error{OutOfMemory};

/// The page, whole.
pub fn write(gpa: std.mem.Allocator, w: *Writer, page: Page) WriteError!void {
    const s: story.Story = try .init(page.graph, .{});
    const words: story.Strings = try .init(page.words, .{});
    const style = try rowsOf(gpa, &.{ look, page.style });
    defer gpa.free(style);
    const drawn = try rowsOf(gpa, &.{front});
    defer gpa.free(drawn);
    try w.writeAll("<!DOCTYPE html>\n<html lang=\"");
    try escaped(w, words.locale());
    // the page asks for nothing, and runs the one script it was written with: a policy the browser holds it to
    try w.writeAll("\">\n<head>\n<meta charset=\"utf-8\">\n<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data:; font-src data:; script-src 'wasm-unsafe-eval' ");
    try hashed(w, drawn);
    try w.writeAll("; style-src ");
    try hashed(w, style);
    try w.writeAll("; base-uri 'none'; form-action 'none'\">\n<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n<link rel=\"icon\" href=\"data:,\">\n<title>");
    try escaped(w, page.title);
    try w.writeAll("</title>\n<style>");
    try w.writeAll(style);
    try w.print("</style>\n</head>\n<body>\n<main data-story=\"{x}\">", .{s.hash()});
    try w.writeAll(
        \\<noscript><p lang="en">This story is played by a script in this page, and the browser runs none.</p></noscript></main>
        \\<footer lang="en"><button type="button" id="back" hidden>Back</button><button type="button" id="again" hidden>Start again</button></footer>
        \\
    );
    try inFile(w, "player", page.player);
    try inFile(w, "graph", page.graph);
    try inFile(w, "words", page.words);
    var start: Writer.Allocating = .init(gpa);
    defer start.deinit();
    start.writer.writeAll(page.start.section) catch return error.OutOfMemory;
    for (page.start.given) |row| start.writer.print("\n{s}", .{row}) catch return error.OutOfMemory;
    try inFile(w, "start", start.written());
    try w.writeAll("<script>");
    try w.writeAll(drawn);
    try w.writeAll("</script>\n</body>\n</html>\n");
}

// An element's text as a browser reads it, which is what its hash is taken of: a row ends in one `\n`, however the
// file it is from ends its own.
fn rowsOf(gpa: std.mem.Allocator, texts: []const []const u8) error{OutOfMemory}![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    for (texts) |text| for (text, 0..) |c, i| switch (c) {
        '\r' => if (i + 1 == text.len or text[i + 1] != '\n') try out.append(gpa, '\n'),
        // the author's style cannot end the element it stands in: `<\/` is `</` in a stylesheet
        '/' => try out.appendSlice(gpa, if (i > 0 and text[i - 1] == '<') "\\/" else "/"),
        else => try out.append(gpa, c),
    };
    return out.toOwnedSlice(gpa);
}

// Bytes the script reads by their name, in letters that are no markup.
fn inFile(w: *Writer, name: []const u8, bytes: []const u8) Writer.Error!void {
    try w.print("<script type=\"text/plain\" id=\"{s}\">", .{name});
    try base64(w, bytes);
    try w.writeAll("</script>\n");
}

fn base64(w: *Writer, bytes: []const u8) Writer.Error!void {
    const encoder = std.base64.standard.Encoder;
    var letters: [1024]u8 = undefined;
    // pieces of whole threes, so that each but the last ends without padding
    var rest = bytes;
    while (rest.len > 0) {
        const piece = rest[0..@min(rest.len, 768)];
        try w.writeAll(encoder.encode(&letters, piece));
        rest = rest[piece.len..];
    }
}

// An element's text as a policy names it.
fn hashed(w: *Writer, text: []const u8) Writer.Error!void {
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(text, &digest, .{});
    try w.writeAll("'sha256-");
    try base64(w, &digest);
    try w.writeByte('\'');
}

fn escaped(w: *Writer, text: []const u8) Writer.Error!void {
    for (text) |c| switch (c) {
        '&' => try w.writeAll("&amp;"),
        '<' => try w.writeAll("&lt;"),
        '>' => try w.writeAll("&gt;"),
        '"' => try w.writeAll("&quot;"),
        else => try w.writeByte(c),
    };
}

// ------------------------------------------------------------ the player

/// A tag, or a mark, by its key, with its values as the story writes them.
pub const Key = struct { key: []const u8, values: []const []const u8 };

/// Some of a line's words, with the marks they are all in: a mark on one place is a run of no words.
pub const Run = struct { text: []const u8, marks: []const Key };

/// A thing told, for a reader.
pub const Told = struct {
    is: enum { line, news, stopped },
    /// Who says a line, as a player is shown them; null for narration. Else the words themselves.
    name: ?[]const u8 = null,
    /// How a line is said, `(quietly)`.
    how: ?[]const u8 = null,
    /// The section, or the part, a line is written in.
    section: []const u8 = "",
    runs: []const Run = &.{},
    tags: []const Key = &.{},
};

pub const Choice = struct {
    /// What a reader who takes it gives back.
    row: []const u8,
    open: bool,
    runs: []const Run,
    tags: []const Key,
};

/// An action whose outcome the reader gives, in the game's place.
pub const Asks = struct {
    /// The action as the story calls it, `pay(2)`.
    what: []const u8,
    kind: runtime.facts.Kind,
    /// The values an outcome is one of, or a set of; none where it is any.
    values: []const []const u8 = &.{},
};

/// What a reader sees once an answer was taken: what was told since the one before, and what is waited for; or why
/// the answer was not taken, and nothing else.
pub const Screen = struct {
    told: []const Told = &.{},
    waits: ?Play.Waiting = null,
    choices: []const Choice = &.{},
    asks: ?Asks = null,
    /// Where the flow is: the section, or the part, with the tags of both.
    at: ?struct { name: []const u8, tags: []const Key } = null,
    refused: ?[]const u8 = null,

    /// As the page's script reads it.
    pub fn write(s: Screen, w: *Writer) Writer.Error!void {
        try std.json.Stringify.value(s, .{ .emit_null_optional_fields = false }, w);
    }
};

/// What a page's file refuses: a story riverrun wrote is never refused.
pub const TellError = walk.LoadError || error{ NoStart, Refused };

/// A page's story, told.
pub const Teller = struct {
    gpa: std.mem.Allocator,
    loaded: walk.Loaded,
    play: Play,
    /// Holds what the last screen says, and what the last row read to.
    arena: std.heap.ArenaAllocator,

    /// The story `graph` with its `words`, both of which outlive it, begun as `start` says: a page's `Start`, its
    /// section and then each row given, a line each. It stays where it is.
    pub fn init(t: *Teller, gpa: std.mem.Allocator, graph: []const u8, words: []const u8, start: []const u8, seed: i64, joined: river.Joined) TellError!void {
        t.gpa = gpa;
        t.arena = .init(gpa);
        errdefer t.arena.deinit();
        try t.loaded.init(gpa, graph, words);
        errdefer t.loaded.deinit();
        const a = t.arena.allocator();
        var rows = std.mem.splitScalar(u8, start, '\n');
        const section = t.loaded.story.sectionNamed(rows.first()) orelse return error.NoStart;
        // the play holds these as long as it lasts, which is longer than a screen
        const leads = try Play.leadsOf(t.loaded.arena.allocator(), joined.options);
        try t.play.init(gpa, &t.loaded, .{ .start = section, .leads = leads, .delivery = joined.options.delivery, .running = joined.running, .things = joined.options.things, .seed = seed });
        errdefer t.play.deinit();
        var given: std.ArrayList(Play.Input) = .empty;
        while (rows.next()) |row| {
            var why: []const u8 = "";
            const command = try script.read(a, &t.play, row, &why) orelse continue;
            if (command != .input) return error.Refused;
            try given.append(a, command.input);
        }
        if (given.items.len > 0) try t.play.startWith(given.items);
    }

    pub fn deinit(t: *Teller) void {
        t.play.deinit();
        t.loaded.deinit();
        t.arena.deinit();
        t.* = undefined;
    }

    /// What was told since the last input, up to what is waited for. Valid until the next call.
    pub fn screen(t: *Teller) error{OutOfMemory}!Screen {
        _ = t.arena.reset(.retain_capacity);
        const a = t.arena.allocator();
        var told: std.ArrayList(Told) = .empty;
        while (try t.play.next()) |e| switch (e) {
            .line => |l| try told.append(a, try t.line(l)),
            // what a player is told of it: a journal's words
            .news => |n| for (n.news.words) |words| try told.append(a, .{ .is = .news, .name = words }),
            .stopped => |s| try told.append(a, .{ .is = .stopped, .name = s.why orelse transcript.describe(s.failure) }),
            // the choices and the action asked about are what is waited for, below; the rest is the game's to know
            .choices, .asks, .section, .effects, .outcome, .asked, .rule, .end => {},
        };
        const offered = t.play.choices();
        const list = try a.alloc(Choice, offered.len);
        for (offered, list) |c, *to| to.* = .{ .row = try a.print("{d}", .{c.number}), .open = c.open, .runs = try runsOf(a, c.text, c.marks), .tags = try t.tags(&.{c.tags}) };
        const s = &t.loaded.story;
        const section = t.play.section;
        return .{
            .told = told.items,
            .waits = t.play.waitingFor(),
            .choices = list,
            .asks = if (t.play.asking()) |call| try t.asks(call) else null,
            .at = if (section) |id| .{
                .name = s.section(t.play.part orelse id).name,
                .tags = try t.tags(&.{ s.section(id).tags, if (t.play.part) |part| s.section(part).tags else .empty }),
            } else null,
        };
    }

    /// Takes `row`, as a player types it: a choice's number, an outcome, `:back`. The screen it leads to, or why it
    /// is refused.
    pub fn take(t: *Teller, row: []const u8) error{OutOfMemory}!Screen {
        _ = t.arena.reset(.retain_capacity);
        const a = t.arena.allocator();
        var why: []const u8 = "";
        const command = (script.read(a, &t.play, row, &why) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Refused => return .{ .refused = why },
        }) orelse return .{ .refused = "nothing was given" };
        switch (command) {
            .input => |input| t.play.give(input) catch |e| switch (e) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Refused => return .{ .refused = t.play.refusal },
            },
            .back => if (!try t.play.back()) return .{ .refused = "there is nothing to go back to" },
            .restart => try t.play.restart(),
            .facts, .help, .quit => return .{ .refused = "this page takes no such command" },
        }
        return t.screen();
    }

    fn line(t: *Teller, l: runtime.run.Line) error{OutOfMemory}!Told {
        const a = t.arena.allocator();
        const s = &t.loaded.story;
        const how = if (t.play.options.delivery) |key| s.tagNamed(l.tags, key) else null;
        return .{
            .is = .line,
            .name = if (l.speaker) |who| try t.loaded.strings.words(a, s.castMember(who).display) else null,
            .how = if (how) |d| if (d.values.len > 0) s.tagValue(d.values.start).text else null else null,
            .section = s.section(l.part orelse l.section).name,
            .runs = try runsOf(a, l.text, l.marks),
            .tags = try t.tags(&.{l.tags}),
        };
    }

    fn tags(t: *Teller, ranges: []const story.Range) error{OutOfMemory}![]const Key {
        const a = t.arena.allocator();
        const s = &t.loaded.story;
        var out: std.ArrayList(Key) = .empty;
        for (ranges) |r| for (0..r.len) |i| {
            const tag = s.tag(r.start + @as(u32, @intCast(i))); // safe: below a u32 length
            const values = try a.alloc([]const u8, tag.values.len);
            for (values, 0..) |*v, k| {
                const value = s.tagValue(tag.values.start + @as(u32, @intCast(k))); // safe: below a u32 length
                // words a player reads are in the string table
                v.* = if (value.line) |id| try t.loaded.strings.words(a, id) orelse value.text else value.text;
            }
            try out.append(a, .{ .key = tag.key, .values = values });
        };
        return out.items;
    }

    fn asks(t: *Teller, call: runtime.facts.Call) error{OutOfMemory}!Asks {
        const a = t.arena.allocator();
        const s = &t.loaded.story;
        const d = s.fact(call.result.?);
        const as: transcript.Transcript = .{ .play = &t.play };
        var what: Writer.Allocating = .init(a);
        as.callText(&what.writer, call) catch return error.OutOfMemory;
        const values: []const []const u8 = if (d.enumeration) |e| blk: {
            const r = s.items(e);
            const names = try a.alloc([]const u8, r.len);
            for (names, 0..) |*n, k| n.* = s.item(r.start + @as(u32, @intCast(k))); // safe: below a u32 length
            break :blk names;
        } else if (d.kind == .boolean) &.{ "true", "false" } else &.{};
        return .{ .what = what.written(), .kind = d.kind, .values = values };
    }
};

/// `text` cut where a mark opens or ends, each piece with the marks it is in, in the order they open.
pub fn runsOf(a: std.mem.Allocator, text: []const u8, marks: []const runtime.run.Mark) error{OutOfMemory}![]const Run {
    var out: std.ArrayList(Run) = .empty;
    var from: usize = 0;
    while (true) {
        for (marks) |m| if (m.start == from and m.end == from) try out.append(a, .{ .text = "", .marks = try a.dupe(Key, &.{.{ .key = m.key, .values = m.values }}) });
        if (from == text.len) return out.items;
        var to = text.len;
        for (marks) |m| for ([_]usize{ m.start, m.end }) |at| {
            if (at > from) to = @min(to, at);
        };
        var within: std.ArrayList(Key) = .empty;
        for (marks) |m| if (m.start <= from and m.end >= to) try within.append(a, .{ .key = m.key, .values = m.values });
        try out.append(a, .{ .text = text[from..to], .marks = within.items });
        from = to;
    }
}
