//! A consumer imports `riverrun`, and the compiler and the tools from the
//! functions of build.zig that make them, with only what they need fetched:
//! a story read, checked, compiled and told.
const std = @import("std");
const riverrun = @import("riverrun");
const river = @import("riverrun-compiler");
const tools = @import("riverrun-tools");

const text =
    \\== landing
    \\The boat is tied up under the lantern.
    \\-> end
    \\
;

pub fn main(init: std.process.Init) !void {
    var manuscript: tools.Manuscript = try .read(init.gpa, &.{.{ .path = "landing.river", .text = text }});
    defer manuscript.deinit();
    const options: river.check.Options = .{};
    try manuscript.check(options);
    var compiled = (try manuscript.compile(&.{})).?;
    defer compiled.deinit(init.gpa);

    const story: riverrun.story.Story = try .init(compiled.graph, .{});
    const words: riverrun.story.Strings = try .init(compiled.words, .{});
    var facts: riverrun.facts.Memory = try .init(init.gpa, try story.schema(init.arena.allocator()));
    defer facts.deinit();
    var session: riverrun.run.Session = try .init(init.gpa, &story, &words, facts.store(), &riverrun.run.Host.none, .{});
    defer session.deinit();
    try session.start(.fromRaw(0), story.sectionNamed("landing").?);
    const told = try session.next(.fromRaw(0));
    std.debug.assert(std.mem.eql(u8, told.line.text, "The boat is tied up under the lantern."));
}
