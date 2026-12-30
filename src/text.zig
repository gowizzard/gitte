const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Mode = enum { line, block };

const replacement = "\u{FFFD}";

pub fn step(bytes: []const u8) usize {
    if (bytes.len == 0) return 0;
    const len = std.unicode.utf8ByteSequenceLength(bytes[0]) catch return 1;
    if (len > bytes.len) return 1;
    _ = std.unicode.utf8Decode(bytes[0..len]) catch return 1;
    return len;
}

fn harmful(slice: []const u8, mode: Mode) bool {
    if (slice.len == 1) {
        const byte = slice[0];
        if (byte >= 0x80 or byte == 0x7f) return true;
        if (byte >= 0x20) return false;
        return mode == .line or (byte != '\n' and byte != '\t');
    }
    return slice.len == 2 and slice[0] == 0xc2 and slice[1] < 0xa0;
}

pub fn isClean(bytes: []const u8, mode: Mode) bool {
    var index: usize = 0;
    while (index < bytes.len) {
        const len = step(bytes[index..]);
        if (harmful(bytes[index..][0..len], mode)) return false;
        index += len;
    }
    return true;
}

pub fn clean(arena: Allocator, bytes: []const u8, mode: Mode) Allocator.Error![]const u8 {
    if (isClean(bytes, mode)) return bytes;
    var out: std.ArrayList(u8) = .empty;
    var index: usize = 0;
    while (index < bytes.len) {
        const len = step(bytes[index..]);
        const slice = bytes[index..][0..len];
        index += len;
        if (!harmful(slice, mode)) {
            try out.appendSlice(arena, slice);
        } else if (slice.len == 1 and (slice[0] == '\n' or slice[0] == '\t')) {
            try out.append(arena, ' ');
        } else {
            try out.appendSlice(arena, replacement);
        }
    }
    return out.toOwnedSlice(arena);
}

test "control characters and broken encoding never reach the output" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try std.testing.expectEqualStrings("fix: grüße ✓", try clean(arena, "fix: grüße ✓", .line));
    try std.testing.expectEqualStrings("a\u{FFFD}]0;T\u{FFFD}b", try clean(arena, "a\x1b]0;T\x07b", .line));
    try std.testing.expectEqualStrings("t\u{FFFD}\u{FFFD}]0;T\u{FFFD}\u{FFFD}ok", try clean(arena, "t\xc3\x1b]0;T\xc3\x07ok", .line));
    try std.testing.expectEqualStrings("gr\u{FFFD}\u{FFFD}e", try clean(arena, "gr\xfc\xdfe", .line));
    try std.testing.expectEqualStrings("a\u{FFFD}b\u{FFFD}", try clean(arena, "a\u{9b}b\x7f", .block));
    try std.testing.expectEqualStrings("one two three", try clean(arena, "one\ntwo\tthree", .line));
    try std.testing.expectEqualStrings("one\ntwo\tthree", try clean(arena, "one\ntwo\tthree", .block));
    try std.testing.expectEqualStrings("cut \u{FFFD}\u{FFFD}", try clean(arena, "cut \xe2\x82", .block));
}

test "stepping through broken encoding always moves on" {
    try std.testing.expectEqual(1, step("\xfc\xdf"));
    try std.testing.expectEqual(2, step("ü"));
    try std.testing.expectEqual(1, step("\xe2\x82"));
    try std.testing.expectEqual(0, step(""));
}
