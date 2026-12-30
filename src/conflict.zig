const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Side = enum { mine, theirs };

const Marker = enum { start, base, middle, end };

fn markerOf(line: []const u8) ?Marker {
    if (line.len < 7) return null;
    const sign = line[0];
    for (line[0..7]) |byte| if (byte != sign) return null;
    const rest = line[7..];
    const bare = rest.len == 0 or (rest.len == 1 and rest[0] == '\r');
    const labelled = rest.len > 0 and rest[0] == ' ';
    return switch (sign) {
        '<' => if (labelled) .start else null,
        '|' => if (labelled or bare) .base else null,
        '=' => if (bare) .middle else null,
        '>' => if (labelled) .end else null,
        else => null,
    };
}

pub fn count(bytes: []const u8) usize {
    var total: usize = 0;
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    while (lines.next()) |line| {
        if (markerOf(line) == .start) total += 1;
    }
    return total;
}

pub fn resolve(arena: Allocator, bytes: []const u8, side: Side) Allocator.Error!?[]u8 {
    const Part = enum { outside, mine, base, theirs };
    var out: std.ArrayList(u8) = .empty;
    var part: Part = .outside;
    var resolved: usize = 0;
    var rest = bytes;
    while (rest.len > 0) {
        const end = if (std.mem.findScalar(u8, rest, '\n')) |at| at + 1 else rest.len;
        const whole = rest[0..end];
        rest = rest[end..];
        const line = std.mem.trimEnd(u8, whole, "\n");
        const marker = markerOf(line);
        switch (part) {
            .outside => if (marker == .start) {
                part = .mine;
            } else {
                try out.appendSlice(arena, whole);
            },
            .mine => if (marker == .base) {
                part = .base;
            } else if (marker == .middle) {
                part = .theirs;
            } else if (marker == .start or marker == .end) {
                return null;
            } else if (side == .mine) {
                try out.appendSlice(arena, whole);
            },
            .base => if (marker == .middle) {
                part = .theirs;
            } else if (marker == .start or marker == .end) {
                return null;
            },
            .theirs => if (marker == .end) {
                part = .outside;
                resolved += 1;
            } else if (marker == .start) {
                return null;
            } else if (side == .theirs) {
                try out.appendSlice(arena, whole);
            },
        }
    }
    if (part != .outside or resolved == 0) return null;
    return try out.toOwnedSlice(arena);
}

const testing = std.testing;

const sample =
    "one\n" ++
    "<<<<<<< HEAD\n" ++
    "mine\n" ++
    "=======\n" ++
    "theirs\n" ++
    ">>>>>>> feature\n" ++
    "two\n";

test "resolve keeps one side of every conflict and everything around it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try testing.expectEqual(1, count(sample));
    try testing.expectEqualStrings("one\nmine\ntwo\n", (try resolve(arena, sample, .mine)).?);
    try testing.expectEqualStrings("one\ntheirs\ntwo\n", (try resolve(arena, sample, .theirs)).?);
}

test "resolve drops the base part of a diff3 conflict" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const bytes = "<<<<<<< HEAD\nmine\n||||||| base\nold\n=======\ntheirs\n>>>>>>> other\nlast";
    try testing.expectEqualStrings("mine\nlast", (try resolve(arena, bytes, .mine)).?);
    try testing.expectEqualStrings("theirs\nlast", (try resolve(arena, bytes, .theirs)).?);
}

test "resolve keeps carriage returns and an empty side" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const bytes = "a\r\n<<<<<<< HEAD\r\n=======\r\ntheirs\r\n>>>>>>> other\r\nb\r\n";
    try testing.expectEqualStrings("a\r\nb\r\n", (try resolve(arena, bytes, .mine)).?);
    try testing.expectEqualStrings("a\r\ntheirs\r\nb\r\n", (try resolve(arena, bytes, .theirs)).?);
}

test "resolve refuses text without a complete conflict" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try testing.expectEqual(null, try resolve(arena, "plain\ntext\n", .mine));
    try testing.expectEqual(null, try resolve(arena, "<<<<<<< HEAD\nmine\n=======\ntheirs\n", .mine));
    try testing.expectEqual(null, try resolve(arena, "<<<<<<< HEAD\n<<<<<<< HEAD\n=======\n>>>>>>> x\n", .mine));
    try testing.expectEqual(null, try resolve(arena, "=======\n>>>>>>> x\n", .theirs));
    try testing.expectEqual(0, count("<<<<<<<HEAD\n======= not a marker\n"));
}

test "a line of equal signs outside a conflict stays" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const bytes = "Title\n=======\n<<<<<<< HEAD\na\n=======\nb\n>>>>>>> x\n";
    try testing.expectEqualStrings("Title\n=======\nb\n", (try resolve(arena, bytes, .theirs)).?);
}
