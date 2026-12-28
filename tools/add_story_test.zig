//! A story compiled by `addStory` while riverrun builds, with a package
//! registered, embedded and told: what a game's build does.

const std = @import("std");
const expect = @import("shakedown").expect;
const riverrun = @import("riverrun");
const story = @import("story");

test "a story compiled at build time is embedded and told" {
    const gpa = std.testing.allocator;
    const s: riverrun.story.Story = try .init(story.graph, .{});
    const words: riverrun.story.Strings = try .init(story.words, .{});
    try riverrun.story.checkStrings(&s, &words);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var memory: riverrun.facts.Memory = try .init(gpa, try s.schema(arena.allocator()));
    defer memory.deinit();
    var session: riverrun.run.Session = try .init(gpa, &s, &words, memory.store(), &riverrun.run.Host.none, .{});
    defer session.deinit();
    const flow: riverrun.run.FlowId = .fromRaw(0);
    try session.start(flow, s.sectionNamed("market").?);
    try std.testing.expectEqualStrings("Ten pelts before the frost.", (try session.next(flow)).line.text);
    try expect.equal(@as(usize, 2), (try session.next(flow)).choices.len);
    try session.choose(flow, 0);
    for ((try session.next(flow)).effects) |e| _ = try riverrun.facts.apply(memory.store(), e);
    try expect.equal(@as(i64, 10), memory.get(s.factNamed("pelts").?).int);
    try std.testing.expectEqualStrings("Good.", (try session.next(flow)).line.text);
    try expect.equal(riverrun.run.Step.end, try session.next(flow));
}

test "a package registered through addStory declared its facts and wrote its block" {
    const s: riverrun.story.Story = try .init(story.graph, .{});
    const furs = s.factNamed("furs").?;
    try expect.equal(riverrun.facts.Role.game, s.fact(furs).role);
    try std.testing.expectEqualStrings("world", s.scope(s.fact(furs).scope));
    try expect.equalSlices(u8, &.{2}, s.block("stall").?.bytes);
}

test "a translation given to addStory is embedded by its name, and a session tells the story in it" {
    const gpa = std.testing.allocator;
    const ferry = @import("ferry");
    try expect.equal(@as(usize, 1), ferry.translations.len);
    try std.testing.expectEqualStrings("nb", ferry.translations[0].name);
    const s: riverrun.story.Story = try .init(ferry.graph, .{});
    const words: riverrun.story.Strings = try .init(ferry.translations[0].words, .{});
    try riverrun.story.checkStrings(&s, &words);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var memory: riverrun.facts.Memory = try .init(gpa, try s.schema(arena.allocator()));
    defer memory.deinit();
    try memory.set(s.factNamed("hands").?, .{ .int = 4 });
    var session: riverrun.run.Session = try .init(gpa, &s, &words, memory.store(), &riverrun.run.Host.none, .{});
    defer session.deinit();
    const flow: riverrun.run.FlowId = .fromRaw(0);
    try session.start(flow, s.sectionNamed("ferry").?);
    try std.testing.expectEqualStrings("Elva har steget 4 håndsbredder.", (try session.next(flow)).line.text);
}
