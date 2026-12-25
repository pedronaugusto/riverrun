//! What changed: a stamp per fact, so a reader of a few facts learns which of
//! them changed without the store keeping a list of who is listening, and a
//! log of the latest marks, so a reader that keeps up learns what changed
//! without asking every fact it reads.
//!
//! A store marks a fact each time its value changes, a fact kept per thing
//! with the key that changed. A `Watcher` holds the facts it reads and the
//! stamp it last saw, and takes the ones changed since into the caller's
//! buffer; a reader of many facts reads the log since its stamp instead, while
//! the log still holds it. Any number of readers read one `Changes`, and
//! nothing is allocated after `init`. The quest package re-evaluates only the
//! conditions that read a fact that changed this way.
//!
//! What is over once everyone has seen it, a `(moment)`, asks one thing more:
//! who everyone is. A `Reader` that joins says how far it has read, and
//! `readByAll` whether a fact's latest change has reached each of them.

const std = @import("std");
const expect = @import("shakedown").expect;
const aegis = @import("aegis");
const value = @import("value.zig");
const FactId = value.FactId;

/// The most marks the log keeps: a reader further behind asks the stamps.
pub const log_size = 4096;

/// Where the mark at stamp `t` is kept in the log.
fn slot(t: u64) usize {
    return @intCast(t % log_size); // safe: below log_size
}

/// One mark: the fact that changed, and for a fact kept per thing the key that did, where the store said.
pub const Mark = struct { fact: FactId, key: ?value.Key = null };

/// One of those a fact's latest change is to reach (`Changes.readByAll`): kept by whoever reads, where it stays until
/// it leaves, and brought up by them to the stamp they have read to.
pub const Reader = struct {
    read: u64 = 0,
    node: std.DoublyLinkedList.Node = .{},
};

pub const Changes = struct {
    stamps: []u64,
    /// By fact: the latest stamp when a restore last gave it its value.
    restored: []u64,
    clock: u64 = 0,
    /// The latest marks, the one at stamp `t` at `t % log_size`.
    log: []Mark,
    /// The readers joined: whoever may read the stamps may join, and only the store marks.
    readers: *std.DoublyLinkedList,

    pub fn init(gpa: std.mem.Allocator, facts: usize) error{OutOfMemory}!Changes {
        const stamps = try gpa.alloc(u64, facts);
        errdefer gpa.free(stamps);
        @memset(stamps, 0);
        const restored = try gpa.alloc(u64, facts);
        errdefer gpa.free(restored);
        @memset(restored, 0);
        const log = try gpa.alloc(Mark, log_size);
        errdefer gpa.free(log);
        const readers = try gpa.create(std.DoublyLinkedList);
        readers.* = .{};
        return .{ .stamps = stamps, .restored = restored, .log = log, .readers = readers };
    }

    /// Every reader has left by now: what watches a store is let go before it.
    pub fn deinit(c: *Changes, gpa: std.mem.Allocator) void {
        aegis.assert.invariant(c.readers.first == null, "what watches a store is let go before the store");
        gpa.destroy(c.readers);
        gpa.free(c.stamps);
        gpa.free(c.restored);
        gpa.free(c.log);
        c.* = undefined;
    }

    /// Called by a store when `fact`'s value changes.
    pub fn mark(c: *Changes, fact: FactId) void {
        c.clock += 1;
        c.stamps[fact.raw()] = c.clock;
        c.log[slot(c.clock)] = .{ .fact = fact };
    }

    /// Called by a store when a fact kept per thing changes for `key`: what reads that key alone is told.
    pub fn markKey(c: *Changes, fact: FactId, key: value.Key) void {
        c.mark(fact);
        c.log[slot(c.clock)].key = key;
    }

    /// Called by a store once `fact` holds the value a save gave back to it, any mark for it made: what reads it is
    /// told as of any change, while what counts from the fact's last change goes on counting from where the save did.
    pub fn putBack(c: *Changes, fact: FactId) void {
        c.restored[fact.raw()] = c.clock;
    }

    /// Whether `fact` has changed since a restore last gave it its value.
    pub fn changedSinceRestored(c: *const Changes, fact: FactId) bool {
        return c.stamps[fact.raw()] > c.restored[fact.raw()];
    }

    /// The marks since stamp `since`, oldest first, while the log holds them all with room to spare for what
    /// the reader marks as it reads; null when it does not, and the stamps must be asked.
    pub fn marksSince(c: *const Changes, from: u64) ?Marks {
        if (from > c.clock or c.clock - from > log_size / 2) return null;
        return .{ .changes = c, .at = from, .to = c.clock };
    }

    pub const Marks = struct {
        changes: *const Changes,
        at: u64,
        to: u64,

        pub fn next(m: *Marks) ?Mark {
            if (m.at == m.to) return null;
            m.at += 1;
            return m.changes.log[slot(m.at)];
        }
    };

    /// The stamp of the latest change: a watcher that saw it has seen everything.
    pub fn now(c: *const Changes) u64 {
        return c.clock;
    }

    pub fn changedSince(c: *const Changes, fact: FactId, since: u64) bool {
        return c.stamps[fact.raw()] > since;
    }

    /// Counts `reader` among those a change is to reach, until it leaves.
    pub fn join(c: *const Changes, reader: *Reader) void {
        c.readers.append(&reader.node);
    }

    /// `reader`, which joined, is waited for no more.
    pub fn leave(c: *const Changes, reader: *Reader) void {
        c.readers.remove(&reader.node);
    }

    /// Whether every reader joined has read as far as `fact`'s latest change.
    pub fn readByAll(c: *const Changes, fact: FactId) bool {
        var at = c.readers.first;
        while (at) |node| : (at = node.next) {
            const reader: *const Reader = @alignCast(@fieldParentPtr("node", node)); // safe: `join` takes a reader's node alone
            if (c.changedSince(fact, reader.read)) return false;
        }
        return true;
    }
};

pub const Watcher = struct {
    /// The facts this watcher reads.
    interest: []const FactId,
    seen: u64,

    /// A watcher that will be told of changes from now on.
    pub fn init(interest: []const FactId, changes: *const Changes) Watcher {
        return .{ .interest = interest, .seen = changes.now() };
    }

    /// The facts of its interest changed since the last take, in the order of its interest.
    /// `out` holds as many ids as the interest, so every change fits.
    pub fn take(w: *Watcher, changes: *const Changes, out: []FactId) error{BufferTooSmall}![]FactId {
        if (out.len < w.interest.len) return error.BufferTooSmall;
        var n: usize = 0;
        for (w.interest) |fact| {
            if (!changes.changedSince(fact, w.seen)) continue;
            out[n] = fact;
            n += 1;
        }
        w.seen = changes.now();
        return out[0..n];
    }
};

test "a watcher is told only of the facts it reads, once each" {
    const gpa = std.testing.allocator;
    var changes: Changes = try .init(gpa, 8);
    defer changes.deinit(gpa);
    changes.mark(.fromRaw(1));
    const reads = [_]FactId{ .fromRaw(2), .fromRaw(5) };
    var quest: Watcher = .init(&reads, &changes);
    var other: Watcher = .init(&.{.fromRaw(1)}, &changes);
    changes.mark(.fromRaw(5));
    changes.mark(.fromRaw(1));
    var out: [2]FactId = undefined;
    const changed = try quest.take(&changes, &out);
    try expect.equal(@as(usize, 1), changed.len);
    try expect.equal(@as(u16, 5), changed[0].raw());
    try expect.equal(@as(usize, 0), (try quest.take(&changes, &out)).len);
    try expect.equal(@as(usize, 1), (try other.take(&changes, &out)).len);
    var small: [1]FactId = undefined;
    try expect.failure(error.BufferTooSmall, quest.take(&changes, &small));
}

test "the log gives the marks since a stamp, with their keys, while it holds them" {
    const gpa = std.testing.allocator;
    var changes: Changes = try .init(gpa, 8);
    defer changes.deinit(gpa);
    const from = changes.now();
    changes.mark(.fromRaw(3));
    changes.markKey(.fromRaw(4), 41);
    var marks = changes.marksSince(from).?;
    try expect.equal(@as(u16, 3), marks.next().?.fact.raw());
    try expect.equal(@as(?value.Key, 41), marks.next().?.key);
    try expect.equal(@as(?Mark, null), marks.next());
    // too far behind, the reader asks the stamps
    for (0..log_size) |_| changes.mark(.fromRaw(1));
    try expect.equal(@as(?Changes.Marks, null), changes.marksSince(from));
}

test "a change has reached all once each reader joined has read as far, and one that left is not waited for" {
    const gpa = std.testing.allocator;
    var changes: Changes = try .init(gpa, 2);
    defer changes.deinit(gpa);
    const bell: FactId = .fromRaw(1);
    var rules: Reader = .{};
    changes.join(&rules);
    defer changes.leave(&rules);
    var quests: Reader = .{};
    changes.join(&quests);
    changes.mark(bell);
    try std.testing.expect(!changes.readByAll(bell));
    rules.read = changes.now();
    try std.testing.expect(!changes.readByAll(bell));
    quests.read = changes.now();
    try std.testing.expect(changes.readByAll(bell));
    // another change is anew to reach them both, and another fact's is not this one's
    changes.mark(bell);
    rules.read = changes.now();
    changes.mark(.fromRaw(0));
    try std.testing.expect(!changes.readByAll(bell));
    changes.leave(&quests);
    try std.testing.expect(changes.readByAll(bell));
}

test "a fact a restore put back is marked, and has not changed since until it is set again" {
    const gpa = std.testing.allocator;
    var changes: Changes = try .init(gpa, 2);
    defer changes.deinit(gpa);
    const boat: FactId = .fromRaw(1);
    try std.testing.expect(!changes.changedSinceRestored(boat));
    changes.mark(boat);
    try std.testing.expect(changes.changedSinceRestored(boat));
    changes.mark(boat);
    changes.putBack(boat);
    try std.testing.expect(changes.changedSince(boat, 1));
    try std.testing.expect(!changes.changedSinceRestored(boat));
    changes.mark(boat);
    try std.testing.expect(changes.changedSinceRestored(boat));
}
