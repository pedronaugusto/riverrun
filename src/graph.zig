//! A checked story as a graph, and how much it says: a node for each place
//! a flow comes to, an edge for each way written from one to another, and
//! the lines, choices and words of each node, of each speaker and of the
//! whole. The data a tool draws from; `graph.write` puts it in
//! words, for Graphviz, for Mermaid, and as a table.
//!
//! It is of the story as written, so it stands for one with errors in it
//! too: a flow the checker could not follow is no edge.

const build = @import("graph/build.zig");

pub const write = @import("graph/write.zig");

pub const Graph = build.Graph;
pub const Node = build.Node;
pub const Edge = build.Edge;
pub const Counts = build.Counts;
pub const Said = build.Said;
pub const of = build.of;

test {
    _ = write;
    _ = @import("graph/graph_test.zig");
}
