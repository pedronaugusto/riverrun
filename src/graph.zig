//! A checked story as a graph, and how much it says: a node for each place
//! a flow comes to, an edge for each way written from one to another, and
//! the lines, choices and words of each node, of each speaker and of the
//! whole. The data a tool draws from; `graph.write` puts it in
//! words, for Graphviz, for Mermaid, and as a table.
//!
//! It is of the story as written, so it stands for one with errors in it
//! too: a flow the checker could not follow is no edge.

const std = @import("std");
const xenoglyph = @import("xenoglyph");
const syntax = @import("syntax.zig");
const check = @import("check.zig");

const ast = syntax.ast;
const sym = check.symbols;
const Allocator = std.mem.Allocator;

pub const write = @import("graph/write.zig");

pub const Graph = struct {
    nodes: []const Node,
    /// Those from one node beside one another, in the order they are written; then the tags'.
    edges: []const Edge,
    /// Who says how much: narration, then each speaker as declared.
    said: []const Said,
    whole: Counts,
};

/// A section, or a part of a scene.
pub const Node = struct {
    /// As the story names it from outside its file: `market`, `market.stall`, `fair.market.stall`.
    name: []const u8,
    kind: Kind,
    /// The section a part is of, by its node.
    part_of: ?u32 = null,
    /// The story starts here: the host's entry, or a section nothing else leads to.
    starts: bool = false,
    /// Its heading's name, where it is written.
    span: syntax.Span,
    /// What is said in it, a scene's parts apart from it.
    counts: Counts = .{},

    /// A registered kind is `other`.
    pub const Kind = enum { scene, part, pool, rules, other };
};

pub const Edge = struct {
    from: u32,
    /// Null for the story's end.
    to: ?u32,
    how: How,
    /// The words of the choice it is under, a place that varies as `…`; null where it is under none.
    choice: ?[]const u8 = null,
    /// A condition stands between where the node begins, or its choice is offered, and the flow; or on the choice.
    conditional: bool = false,
    /// The flow, or the heading of the part a scene opens with; null for a tag's.
    span: ?syntax.Span = null,

    pub const How = enum {
        /// `-> name`
        jump,
        /// `-> name ->`
        call,
        /// A tag names the section, and the game's mechanic goes there.
        tag,
        /// A scene with no body of its own opens with this part.
        opens,
    };
};

/// What is written to be said: every branch of words that vary once.
pub const Counts = struct {
    lines: u32 = 0,
    choices: u32 = 0,
    /// By UAX #29, a line's and a choice's together; a value is one.
    words: u32 = 0,

    fn add(c: *Counts, more: Counts) void {
        c.lines +|= more.lines;
        c.choices +|= more.choices;
        c.words +|= more.words;
    }
};

pub const Said = struct {
    /// Null for narration, the choices' words among it.
    speaker: ?sym.SpeakerId,
    /// How the speaker is shown; empty for narration.
    name: []const u8,
    counts: Counts = .{},
};

/// The graph of `checked`, held in `arena`; it borrows the story's names.
pub fn of(arena: Allocator, checked: *const check.Checked) error{OutOfMemory}!Graph {
    var w: Walk = .{ .arena = arena, .checked = checked, .first = try arena.alloc(u32, checked.sections.len), .said = try arena.alloc(Said, checked.speakers.len + 1) };
    w.said[0] = .{ .speaker = null, .name = "" };
    for (w.said[1..], checked.speakers, 0..) |*s, speaker, i| s.* = .{ .speaker = sym.idOf(sym.SpeakerId, i), .name = speaker.display };
    // every node first, since a flow goes to a section written after it
    for (checked.sections, w.first) |*s, *first| {
        first.* = @intCast(w.nodes.items.len); // safe: sections and parts are each numbered below 2^16
        try w.section(s, first.*);
    }
    for (checked.entries) |id| w.nodes.items[w.first[id.raw()]].starts = true;
    for (checked.sections, w.first, 0..) |*s, first, i| {
        try w.body(.{ .section = sym.idOf(sym.SectionId, i), .node = first }, s.node.body);
        if (s.kind == .scene and s.node.body.len == 0 and s.parts.len > 0) {
            try w.edges.append(arena, .{ .from = first, .to = first + 1, .how = .opens, .span = s.parts[0].node.name.span });
        }
        for (s.parts, 0..) |*p, k| {
            // a pool's, a rules section's and a registered kind's are the section's own
            const node = if (s.kind == .scene) first + 1 + @as(u32, @intCast(k)) else first; // safe: parts are numbered in 16 bits
            try w.body(.{ .section = sym.idOf(sym.SectionId, i), .node = node }, p.node.body);
        }
    }
    for (checked.edges) |e| if (e.how == .tag) {
        try w.edges.append(arena, .{ .from = w.first[e.from.raw()], .to = w.first[e.to.raw()], .how = .tag });
    };
    var whole: Counts = .{};
    for (w.said) |s| whole.add(s.counts);
    return .{ .nodes = w.nodes.items, .edges = w.edges.items, .said = w.said, .whole = whole };
}

/// Where the walk is: the section and its node, the choice it is under, and whether a condition was passed.
const At = struct {
    section: sym.SectionId,
    node: u32,
    choice: ?[]const u8 = null,
    conditional: bool = false,

    fn under(at: At, conditional: bool) At {
        var next = at;
        next.conditional = at.conditional or conditional;
        return next;
    }
};

const Walk = struct {
    arena: Allocator,
    checked: *const check.Checked,
    /// By section, its node; its parts' follow it.
    first: []u32,
    said: []Said,
    nodes: std.ArrayList(Node) = .empty,
    edges: std.ArrayList(Edge) = .empty,

    fn section(w: *Walk, s: *const sym.Section, first: u32) error{OutOfMemory}!void {
        const module = w.checked.modules[s.module.raw()];
        const name = if (module.len == 0) s.name else try std.mem.join(w.arena, ".", &.{ module, s.name });
        try w.nodes.append(w.arena, .{ .name = name, .span = s.node.name.span, .kind = switch (s.kind) {
            .scene => .scene,
            .pool => .pool,
            .rules => .rules,
            .other => .other,
        } });
        if (s.kind != .scene) return;
        for (s.parts) |*p| try w.nodes.append(w.arena, .{ .name = try std.mem.join(w.arena, ".", &.{ name, p.name }), .span = p.node.name.span, .kind = .part, .part_of = first });
    }

    // Nested as deep as the reader lets a story nest.
    fn body(w: *Walk, at: At, list: []const ast.Stmt) error{OutOfMemory}!void {
        for (list) |*s| try w.statement(at, s);
    }

    fn statement(w: *Walk, at: At, s: *const ast.Stmt) error{OutOfMemory}!void {
        switch (s.kind) {
            .line => |*l| w.count(at, if (l.speaker) |*who| who else null, .{ .lines = 1, .words = try w.words(l.text) }),
            .cond => |*c| {
                // a line whose first words are the braces' value
                if (w.checked.value_first.get(s)) |v| return w.count(at, null, .{ .lines = 1, .words = try w.words(v.text) });
                try w.body(at.under(true), c.body);
                try w.body(at.under(true), c.otherwise);
            },
            .choice => |*c| {
                w.count(at, null, .{ .choices = 1, .words = try w.words(c.text) });
                try w.body(.{ .section = at.section, .node = at.node, .choice = try w.plain(c.text), .conditional = c.cond != null }, c.body);
            },
            .gather => |g| if (g.then) |then| try w.statement(at, then),
            .effect => {},
            .flow => |*f| try w.flow(at, f),
            .flow_if => |*f| {
                try w.flow(at.under(true), &f.then);
                try w.flow(at.under(true), &f.otherwise);
            },
            .broken => |*b| try w.body(at, b.body),
        }
    }

    fn flow(w: *Walk, at: At, f: *const ast.Flow) error{OutOfMemory}!void {
        const name, const how: Edge.How = switch (f.kind) {
            .jump => |*n| .{ n, .jump },
            .call => |*n| .{ n, .call },
            .ret => return,
        };
        const ref = w.checked.names.get(name) orelse return;
        const to: ?u32 = switch (ref.target) {
            .end => null,
            .section => |id| w.first[id.raw()],
            // of this section, and a scene's: the checker lets no flow to another's
            .part => |p| if (w.checked.sections[p.section.raw()].kind == .scene) w.first[p.section.raw()] + 1 + p.index else w.first[p.section.raw()],
            .label => return,
        };
        try w.edges.append(w.arena, .{ .from = at.node, .to = to, .how = how, .choice = at.choice, .conditional = at.conditional, .span = f.span });
    }

    fn count(w: *Walk, at: At, speaker: ?*const ast.Name, counts: Counts) void {
        w.nodes.items[at.node].counts.add(counts);
        // one the story does not declare, which the check said, counts with narration
        const who: usize = if (speaker) |s| if (w.checked.names.get(s)) |ref| @as(usize, ref.speaker.raw()) + 1 else 0 else 0;
        w.said[who].counts.add(counts);
    }

    fn words(w: *Walk, text: ast.Text) error{OutOfMemory}!u32 {
        var n: u32 = 0;
        // what stands whole on either side of words that vary is read as it is written, up to them
        var run: std.ArrayList(u8) = .empty;
        for (text) |p| switch (p.kind) {
            .literal => |t| try run.appendSlice(w.arena, t),
            // a value is a word, or a part of the one it is written in: `{n}th`
            .value => try run.append(w.arena, '0'),
            .mark => {},
            .choose => |c| {
                try run.append(w.arena, ' ');
                n +|= try w.words(c.then);
                n +|= try w.words(c.otherwise);
            },
            .alternatives => |a| {
                try run.append(w.arena, ' ');
                for (a.options) |o| n +|= try w.words(o);
            },
            .select => |x| {
                try run.append(w.arena, ' ');
                for (x.branches) |b| n +|= try w.words(b.text);
            },
        };
        var it = xenoglyph.words(run.items);
        while (it.next()) |segment| n +|= @intFromBool(xenoglyph.word.isWordLike(segment));
        return n;
    }

    // A choice's words as a label: what varies is `…`.
    fn plain(w: *Walk, text: ast.Text) error{OutOfMemory}![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        for (text) |p| switch (p.kind) {
            .literal => |t| try out.appendSlice(w.arena, t),
            .mark => {},
            .value, .choose, .alternatives, .select => try out.appendSlice(w.arena, "…"),
        };
        return std.mem.trim(u8, out.items, " ");
    }
};

test {
    _ = write;
    _ = @import("graph/graph_test.zig");
}
