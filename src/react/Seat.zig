//! A watch's place among the watches of one store: what of a `(moment)` is
//! shared between them, and what is each one's own.
//!
//! A moment holds what the host wrote until every watch over the store has
//! seen it, and the last to see it puts it back where it starts. To a watch
//! that has seen it the moment is over at once, though the store holds it on
//! for another: `view` is the facts as this watch is to read them, so nothing
//! a watch does hangs on which of them stepped first. A moment set again, to
//! another value, is one that no watch has seen.
//!
//! Watches find each other by the store's `Changes`, which each joins as a
//! reader, so a host that runs several has nothing to hand between them.

const std = @import("std");
const facts = @import("../facts.zig");
const story_ = @import("../story.zig");

const Seat = @This();
const FactId = facts.FactId;

store: facts.Store,
story: *const story_.Story,
/// How far this watch has read the store's changes, to the end of its last whole step.
reader: facts.Reader = .{},
/// The story's moments.
moments: []const FactId,
/// The moments this watch has seen and the store still holds for another; its room is for them all.
over: std.ArrayList(FactId),

/// A seat at `store`, which has seen nothing yet: a moment on now waits for it. The store and the story outlive it.
/// It stays where it is, on the heap, for the store's changes know it by its address.
pub fn init(gpa: std.mem.Allocator, s: *const story_.Story, store: facts.Store) error{OutOfMemory}!*Seat {
    var moments: std.ArrayList(FactId) = .empty;
    errdefer moments.deinit(gpa);
    for (0..s.len(.facts)) |i| {
        const f: FactId = .fromRaw(@intCast(i)); // safe: below max_facts
        if (s.fact(f).role == .moment) try moments.append(gpa, f);
    }
    var over: std.ArrayList(FactId) = try .initCapacity(gpa, moments.items.len);
    errdefer over.deinit(gpa);
    const seat = try gpa.create(Seat);
    errdefer gpa.destroy(seat);
    seat.* = .{ .store = store, .story = s, .moments = try moments.toOwnedSlice(gpa), .over = over };
    store.changes().join(&seat.reader);
    return seat;
}

/// Given up: a moment waits for this watch no more, and ends at the next step of any other.
pub fn deinit(seat: *Seat, gpa: std.mem.Allocator) void {
    seat.store.changes().leave(&seat.reader);
    gpa.free(seat.moments);
    seat.over.deinit(gpa);
    gpa.destroy(seat);
}

/// The facts as this watch reads them: the store's, but for a moment it has seen, which is over. What is written
/// goes to the store. Good for as long as the seat.
pub fn view(seat: *Seat) facts.Store {
    return .{ .ptr = seat, .vtable = &vtable };
}

/// This watch has seen every change to the stamp `read`: each moment all have seen is put back where it starts, and
/// each still held for another is over here. Where the store refuses one, nothing more is seen than was.
pub fn seen(seat: *Seat, read: u64) facts.SetError!void {
    const changes = seat.store.changes();
    const before = seat.reader.read;
    seat.reader.read = read;
    errdefer seat.reader.read = before;
    for (seat.moments) |m| if (seat.held(m) and changes.readByAll(m)) try seat.store.set(m, seat.start(m));
    seat.over.clearRetainingCapacity();
    for (seat.moments) |m| if (seat.held(m) and !changes.changedSince(m, read)) seat.over.appendAssumeCapacity(m);
}

fn start(seat: *const Seat, m: FactId) facts.Value {
    return seat.story.fact(m).start();
}

fn held(seat: *const Seat, m: FactId) bool {
    return !seat.store.get(m).eql(seat.start(m));
}

// Whether `fact` is a moment over for this watch alone: one set again since is not.
fn isOver(seat: *const Seat, fact: FactId) bool {
    for (seat.over.items) |m| if (m.eql(fact)) return !seat.store.changes().changedSince(m, seat.reader.read);
    return false;
}

const vtable: facts.Store.VTable = .{
    .get = struct {
        fn f(ptr: *anyopaque, fact: FactId) facts.Value {
            const seat = from(ptr);
            return if (seat.isOver(fact)) seat.start(fact) else seat.store.get(fact);
        }
    }.f,
    .set = struct {
        fn f(ptr: *anyopaque, fact: FactId, v: facts.Value) facts.SetError!void {
            return from(ptr).store.set(fact, v);
        }
    }.f,
    .changes = struct {
        fn f(ptr: *anyopaque) *const facts.Changes {
            return from(ptr).store.changes();
        }
    }.f,
    // a moment is never kept per thing
    .getKey = struct {
        fn f(ptr: *anyopaque, fact: FactId, key: facts.Key) facts.Value {
            return from(ptr).store.getKey(fact, key);
        }
    }.f,
    .setKey = struct {
        fn f(ptr: *anyopaque, fact: FactId, key: facts.Key, v: facts.Value) facts.SetError!void {
            return from(ptr).store.setKey(fact, key, v);
        }
    }.f,
    .keyStamp = struct {
        fn f(ptr: *anyopaque, fact: FactId, key: facts.Key) u64 {
            return from(ptr).store.keyStamp(fact, key);
        }
    }.f,
    .bounds = struct {
        fn f(ptr: *anyopaque, fact: FactId) ?facts.Bounds {
            return from(ptr).store.bounds(fact);
        }
    }.f,
};

fn from(ptr: *anyopaque) *Seat {
    return @ptrCast(@alignCast(ptr)); // safe: made by `view` from a *Seat
}
