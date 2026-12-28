//! A page's player: `riverrun-tools`' `page.Teller` with a game's
//! vocabulary, compiled to WebAssembly by `addPlayer` for `riverrun page` to
//! put in the file. `src/tools/page/page.js` calls what is exported here.
//!
//! Bytes go in through `room`: it gives a place for them, which the next
//! call reads. What was told comes out as JSON, at `told` for `toldLen`
//! bytes, until the next call. A call gives 0 where memory ran out.

const std = @import("std");
const river = @import("riverrun-compiler");
const tools = @import("riverrun-tools");
const vocabulary = @import("vocabulary");

const joined = river.join(vocabulary);
const gpa = std.heap.wasm_allocator;

var given: []u8 = &.{};
/// The story's bytes, which the teller reads as long as it lasts.
var held: []u8 = &.{};
var teller: ?tools.page.Teller = null;
var said: std.Io.Writer.Allocating = .init(gpa);

/// A place for `len` bytes; 0 where there is no memory for them.
export fn room(len: usize) usize {
    gpa.free(given);
    given = &.{};
    // never none, whose place would read as no memory
    given = gpa.alloc(u8, @max(len, 1)) catch return 0;
    return @intFromPtr(given.ptr);
}

/// Begins the story whose graph, words and start `room` was given, one after another, over whatever was told.
export fn begin(graph: usize, words: usize, seed: u32) u32 {
    if (teller) |*t| t.deinit();
    teller = null;
    gpa.free(held);
    held = given;
    given = &.{};
    // the page's own script gives the lengths of what it wrote there
    const start = held[graph + words ..];
    teller = @as(tools.page.Teller, undefined);
    teller.?.init(gpa, held[0..graph], held[graph..][0..words], start, seed, joined) catch |e| {
        teller = null;
        return failed(e);
    };
    return tell(teller.?.screen());
}

/// Takes the row `room` was given.
export fn take() u32 {
    const t = if (teller) |*t| t else return 0;
    return tell(t.take(given));
}

export fn told() usize {
    return @intFromPtr(said.written().ptr);
}

export fn toldLen() usize {
    return said.written().len;
}

fn tell(screen: error{OutOfMemory}!tools.page.Screen) u32 {
    said.clearRetainingCapacity();
    const s = screen catch return 0;
    s.write(&said.writer) catch return 0;
    return 1;
}

// A story that cannot begin, said as one that stopped: `riverrun page` began this one before it wrote it.
fn failed(e: tools.page.TellError) u32 {
    if (e == error.OutOfMemory) return 0;
    return tell(.{ .told = &.{.{ .is = .stopped, .name = "this page's story cannot be read" }}, .waits = .stopped });
}
