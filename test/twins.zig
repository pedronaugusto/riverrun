//! `twins <zig> <project> <out>`: the project, which compiles three stories of one name, built under `--fuzz`
//! twice over one cache. Zig then compiles each story again in each build, asking no cache. Each must have an output
//! of its own, and a file a reader still has open from the first build must not be written to by the second.

const std = @import("std");
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    try Io.Dir.cwd().deleteTree(io, args[3]);
    var out = try Io.Dir.cwd().createDirPathOpen(io, args[3], .{});
    defer out.close(io);
    const argv = [_][]const u8{
        args[1],                                              "build",                                             "--fuzz=100",
        "--cache-dir",                                        try Io.Dir.path.join(arena, &.{ args[3], "cache" }), "--prefix",
        try Io.Dir.path.join(arena, &.{ args[3], "prefix" }),
    };
    try build(io, arena, &argv, args[2]);
    try expectWords(io, arena, out, "prefix/here.words", "under the lantern");
    try expectWords(io, arena, out, "prefix/there.words", "to the mill side");
    try expectWords(io, arena, out, "prefix/other.words", "under the lantern");

    const files = try compiled(io, arena, out);
    defer for (files) |file| file.handle.close(io);
    // The graph and the words of three stories.
    if (files.len != 6) {
        for (files) |file| std.debug.print("{s}\n", .{file.path});
        return error.StoriesShareAnOutput;
    }
    try build(io, arena, &argv, args[2]);
    for (files) |file| {
        const now = try file.handle.stat(io);
        if (now.mtime.nanoseconds == file.stat.mtime.nanoseconds and now.size == file.stat.size) continue;
        std.debug.print("{s} was written to while it was open\n", .{file.path});
        return error.WrittenInPlace;
    }
}

fn build(io: Io, arena: std.mem.Allocator, argv: []const []const u8, project: []const u8) !void {
    const result = try std.process.run(arena, io, .{ .argv = argv, .cwd = .{ .path = project } });
    if (result.term.success()) return;
    std.debug.print("the build failed:\n{s}\n", .{result.stderr});
    return error.BuildFailed;
}

fn expectWords(io: Io, arena: std.mem.Allocator, out: Io.Dir, path: []const u8, text: []const u8) !void {
    if (std.mem.find(u8, try out.readFileAlloc(io, path, arena, .limited(1 << 20)), text) != null) return;
    std.debug.print("{s} is of another story: it has no `{s}`\n", .{ path, text });
    return error.AnotherStory;
}

const Compiled = struct { path: []const u8, handle: Io.File, stat: Io.File.Stat };

/// Every compiled story's files in the cache's outputs, open.
fn compiled(io: Io, arena: std.mem.Allocator, out: Io.Dir) ![]const Compiled {
    var files: std.ArrayList(Compiled) = .empty;
    var dir = try out.openDir(io, "cache/o", .{ .iterate = true });
    defer dir.close(io);
    var outputs = dir.iterate();
    while (try outputs.next(io)) |output| {
        if (output.kind != .directory) continue;
        for ([_][]const u8{ "story.graph", "story.words" }) |name| {
            const path = try Io.Dir.path.join(arena, &.{ output.name, name });
            // The copies a game embeds are in a folder with the Zig file that embeds them.
            const handle = dir.openFile(io, path, .{}) catch |err| switch (err) {
                error.FileNotFound => continue,
                else => |e| return e,
            };
            if (dir.access(io, try Io.Dir.path.join(arena, &.{ output.name, "story.zig" }), .{})) |_| {
                handle.close(io);
                continue;
            } else |_| {}
            try files.append(arena, .{ .path = path, .handle = handle, .stat = try handle.stat(io) });
        }
    }
    return files.items;
}
