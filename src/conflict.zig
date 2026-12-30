const std = @import("std");

pub const Side = enum { mine, theirs };

pub fn count(bytes: []const u8) usize {
    var total: usize = 0;
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    while (lines.next()) |line| {
        var length: usize = 0;
        while (length < line.len and line[length] == '<') length += 1;
        if (length >= 7 and length < line.len and line[length] == ' ') total += 1;
    }
    return total;
}

fn marker(line: []const u8) ?u8 {
    if (line.len < 7 or std.mem.findScalar(u8, "<|=>", line[0]) == null) return null;
    var length: usize = 0;
    while (length < line.len and line[length] == line[0]) length += 1;
    if (length < 7) return null;
    if (length < line.len and line[length] != ' ') return null;
    return line[0];
}

pub fn untouched(on_disk: []const u8, fresh: []const u8) bool {
    var left = std.mem.splitScalar(u8, on_disk, '\n');
    var right = std.mem.splitScalar(u8, fresh, '\n');
    while (true) {
        const a = left.next();
        const b = right.next();
        if (a == null and b == null) return true;
        const mine = std.mem.trimEnd(u8, a orelse "", "\r");
        const theirs = std.mem.trimEnd(u8, b orelse "", "\r");
        if (a == null or b == null) {
            if (mine.len + theirs.len > 0) return false;
            continue;
        }
        if (marker(mine)) |kind| {
            if (marker(theirs) != kind) return false;
            continue;
        }
        if (!std.mem.eql(u8, mine, theirs)) return false;
    }
}

const testing = std.testing;

test "untouched tells a file Git wrote from one a person edited" {
    const fresh = "a\n<<<<<<< .our\nmine\n=======\ntheirs\n>>>>>>> .their\nz\n";
    try testing.expect(untouched("a\r\n<<<<<<<<< HEAD\r\nmine\r\n=========\r\ntheirs\r\n>>>>>>>>> side\r\nz\r\n", fresh));
    try testing.expect(!untouched("a\n<<<<<<< HEAD\nmine\n=======\ntheirs\n>>>>>>> side\nz\nnew by hand\n", fresh));
    try testing.expect(!untouched("a\n<<<<<<< HEAD\nmine, edited\n=======\ntheirs\n>>>>>>> side\nz\n", fresh));
    try testing.expect(!untouched("a\nmine\nz\n", fresh));
}

test "count finds the start of every conflict, also with longer markers" {
    try testing.expectEqual(0, count(""));
    try testing.expectEqual(0, count("a\n=======\nb\n<<<<<<<\n<<<<<< short\n x <<<<<<< inside\n"));
    try testing.expectEqual(1, count("a\n<<<<<<< HEAD\nmine\n=======\ntheirs\n>>>>>>> side\n"));
    try testing.expectEqual(2, count("<<<<<<<<<< HEAD\r\nx\r\n<<<<<<< again\n"));
}
