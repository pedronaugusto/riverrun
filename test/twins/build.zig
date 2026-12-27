const std = @import("std");
const riverrun = @import("riverrun");

/// Two stories in files of one name, and one of them with another vocabulary, each installed as compiled. `--fuzz`
/// needs a fuzz test to run.
pub fn build(b: *std.Build) void {
    const river = b.dependency("riverrun", riverrun.building(b));
    for ([_][3][]const u8{
        .{ "here", "here/story.river", "vocabulary.zig" },
        .{ "there", "there/story.river", "vocabulary.zig" },
        .{ "other", "here/story.river", "other_vocabulary.zig" },
    }) |of| {
        const vocabulary = b.addWriteFiles().addCopyFile(b.path("vocabulary.zig"), of[2]);
        const story = riverrun.addStory(b, river, .{ .files = &.{b.path(of[1])}, .vocabulary = vocabulary });
        b.getInstallStep().dependOn(&b.addInstallFile(story.words, b.fmt("{s}.words", .{of[0]})).step);
        b.getInstallStep().dependOn(&b.addInstallFile(story.graph, b.fmt("{s}.graph", .{of[0]})).step);
    }
    // Zig's own backend, which builds a Debug program for x86_64 Linux, records no coverage, and `--fuzz` fails on that.
    const fuzz = b.addTest(.{
        .root_module = b.createModule(.{ .root_source_file = b.path("fuzz.zig"), .target = b.graph.host }),
        .use_llvm = true,
    });
    b.getInstallStep().dependOn(&b.addRunArtifact(fuzz).step);
}
