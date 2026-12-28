//! A story's graph in words: for Graphviz (`dot`), for Mermaid (`mermaid`),
//! and what is said in it as a table (`counts`). A name and a choice's words
//! are the writer's and may hold anything, so each form writes every
//! character that means something to it as that form writes a character.

const std = @import("std");
const graph = @import("build.zig");

const Writer = std.Io.Writer;
const Graph = graph.Graph;

/// As a directed graph of the DOT language: a scene with its parts in a box of its own, where the story starts with
/// a second border, a call dashed.
pub fn dot(w: *Writer, g: *const Graph) Writer.Error!void {
    try w.writeAll("digraph story {\n  node [shape=box];\n");
    for (g.nodes, 0..) |n, i| if (drawn(n) and n.part_of == null) {
        const parts = partsOf(g, i);
        const inset = if (parts.len > 0) "    " else "  ";
        if (parts.len > 0) {
            try w.print("  subgraph cluster_{d} {{\n    label=\"", .{i});
            try dotted(w, n.name);
            try w.writeAll("\";\n");
        }
        try dotNode(w, inset, n, i);
        for (parts, i + 1..) |p, k| try dotNode(w, inset, p, k);
        if (parts.len > 0) try w.writeAll("  }\n");
    };
    if (ends(g)) try w.writeAll("  end [label=\"end\", shape=plaintext];\n");
    for (g.edges) |e| if (drawn(g.nodes[e.from])) {
        try w.print("  n{d} -> ", .{e.from});
        if (e.to) |to| try w.print("n{d}", .{to}) else try w.writeAll("end");
        try w.writeAll(" [label=\"");
        try label(w, e, dotted);
        try w.writeAll(if (e.how == .call) "\", style=dashed];\n" else "\"];\n");
    };
    try w.writeAll("}\n");
}

fn dotNode(w: *Writer, inset: []const u8, n: graph.Node, i: usize) Writer.Error!void {
    try w.print("{s}n{d} [label=\"", .{ inset, i });
    try dotted(w, n.name);
    try w.print("\\n{d} words\"{s}];\n", .{ n.counts.words, if (n.starts) ", peripheries=2" else "" });
}

// In DOT's quotes a backslash begins an escape, and `&` an HTML entity.
fn dotted(w: *Writer, s: []const u8) Writer.Error!void {
    for (s) |c| switch (c) {
        '"' => try w.writeAll("\\\""),
        '\\' => try w.writeAll("\\\\"),
        '&' => try w.writeAll("&amp;"),
        0...0x1f, 0x7f => try w.writeByte(' '),
        else => try w.writeByte(c),
    };
}

/// As a Mermaid flowchart: a scene with its parts in a box of its own, where the story starts round at its ends, a
/// call's line broken.
pub fn mermaid(w: *Writer, g: *const Graph) Writer.Error!void {
    try w.writeAll("flowchart TD\n");
    for (g.nodes, 0..) |n, i| if (drawn(n) and n.part_of == null) {
        const parts = partsOf(g, i);
        const inset = if (parts.len > 0) "    " else "  ";
        if (parts.len > 0) {
            try w.print("  subgraph s{d}[\"", .{i});
            try numbered(w, n.name);
            try w.writeAll("\"]\n");
        }
        try mermaidNode(w, inset, n, i);
        for (parts, i + 1..) |p, k| try mermaidNode(w, inset, p, k);
        if (parts.len > 0) try w.writeAll("  end\n");
    };
    // `end` is a word of Mermaid's own
    if (ends(g)) try w.writeAll("  over((\"end\"))\n");
    for (g.edges) |e| if (drawn(g.nodes[e.from])) {
        try w.print("  n{d} {s}", .{ e.from, if (e.how == .call) "-.->" else "-->" });
        if (labelled(e)) {
            try w.writeAll("|\"");
            try label(w, e, numbered);
            try w.writeAll("\"|");
        }
        if (e.to) |to| try w.print(" n{d}\n", .{to}) else try w.writeAll(" over\n");
    };
}

fn mermaidNode(w: *Writer, inset: []const u8, n: graph.Node, i: usize) Writer.Error!void {
    try w.print("{s}n{d}{s}\"", .{ inset, i, if (n.starts) "([" else "[" });
    try numbered(w, n.name);
    try w.print("<br/>{d} words\"{s}\n", .{ n.counts.words, if (n.starts) "])" else "]" });
}

// In Mermaid's quotes `#33;` is a character by its number, and Markdown and HTML are read: so every mark is written
// by its number, but for those a sentence is full of, which mean nothing there, and those within a word.
fn numbered(w: *Writer, s: []const u8) Writer.Error!void {
    for (s, 0..) |c, i| switch (c) {
        'a'...'z', 'A'...'Z', '0'...'9', ' ', ',', '?', '!', '\'', 0x80...0xff => try w.writeByte(c),
        '.', '_' => if (i > 0 and i + 1 < s.len and std.ascii.isAlphanumeric(s[i - 1]) and std.ascii.isAlphanumeric(s[i + 1])) {
            try w.writeByte(c);
        } else try w.print("#{d};", .{c}),
        0...0x1f, 0x7f => try w.writeByte(' '),
        else => try w.print("#{d};", .{c}),
    };
}

/// What is said, as a table: narration and each speaker, the whole, then each place anything is said in, in the
/// story's order.
pub fn counts(w: *Writer, g: *const Graph) Writer.Error!void {
    try w.writeAll("  lines  choices    words\n");
    for (g.said) |s| if (says(s.counts)) try row(w, s.counts, if (s.speaker == null) "(narration and choices)" else s.name);
    try row(w, g.whole, "(the whole story)");
    try w.writeByte('\n');
    for (g.nodes) |n| if (says(n.counts)) try row(w, n.counts, n.name);
}

fn row(w: *Writer, c: graph.Counts, name: []const u8) Writer.Error!void {
    try w.print("{d:>7}  {d:>7}  {d:>7}  {s}\n", .{ c.lines, c.choices, c.words, name });
}

fn says(c: graph.Counts) bool {
    return c.lines > 0 or c.choices > 0;
}

// Rules are no place: nothing goes to them, and they go nowhere.
fn drawn(n: graph.Node) bool {
    return n.kind != .rules;
}

// A section's parts follow it.
fn partsOf(g: *const Graph, section: usize) []const graph.Node {
    var end = section + 1;
    while (end < g.nodes.len and g.nodes[end].part_of != null) end += 1;
    return g.nodes[section + 1 .. end];
}

fn ends(g: *const Graph) bool {
    for (g.edges) |e| if (e.to == null and drawn(g.nodes[e.from])) return true;
    return false;
}

fn labelled(e: graph.Edge) bool {
    return e.how == .tag or e.conditional or if (e.choice) |c| c.len > 0 else false;
}

fn label(w: *Writer, e: graph.Edge, comptime words: fn (*Writer, []const u8) Writer.Error!void) Writer.Error!void {
    const said = e.choice orelse "";
    const after: []const u8 = if (e.how == .tag) "(tag)" else if (e.conditional) "(if)" else "";
    try words(w, said);
    if (said.len > 0 and after.len > 0) try w.writeByte(' ');
    try words(w, after);
}
