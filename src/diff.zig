const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Kind = enum { note, hunk, add, del, context };

pub const Line = struct {
    kind: Kind,
    text: []const u8,
    old: ?u32 = null,
    new: ?u32 = null,
};

pub const Status = enum { modified, added, deleted, renamed };

pub const File = struct {
    path: []const u8,
    status: Status = .modified,
    lines: []const Line = &.{},
    added: u32 = 0,
    deleted: u32 = 0,
};

pub const Diff = struct {
    files: []const File = &.{},
    added: u32 = 0,
    deleted: u32 = 0,
};

const hidden_prefixes = [_][]const u8{
    "index ",      "--- ",           "+++ ",         "old mode ",  "new mode ",
    "similarity ", "dissimilarity ", "rename from ", "copy from ", "copy to ",
};

const Builder = struct {
    arena: Allocator,
    files: std.ArrayList(File) = .empty,
    lines: std.ArrayList(Line) = .empty,
    current: ?File = null,
    old: u32 = 0,
    new: u32 = 0,
    in_hunk: bool = false,

    fn begin(self: *Builder, path: []const u8) Allocator.Error!void {
        try self.finish();
        self.current = .{ .path = path };
        self.in_hunk = false;
    }

    fn finish(self: *Builder) Allocator.Error!void {
        var file = self.current orelse return;
        file.lines = try self.lines.toOwnedSlice(self.arena);
        try self.files.append(self.arena, file);
        self.current = null;
    }

    fn add(self: *Builder, line: []const u8) Allocator.Error!void {
        const file = if (self.current) |*current| current else return;

        if (std.mem.startsWith(u8, line, "@@")) {
            self.in_hunk = true;
            const range = parseHunk(line);
            self.old = range.old;
            self.new = range.new;
            try self.lines.append(self.arena, .{ .kind = .hunk, .text = range.context });
            return;
        }
        if (self.in_hunk and line.len > 0) {
            const text = try expandTabs(self.arena, line[1..]);
            switch (line[0]) {
                '+' => {
                    try self.lines.append(self.arena, .{ .kind = .add, .text = text, .new = self.new });
                    self.new += 1;
                    file.added += 1;
                    return;
                },
                '-' => {
                    try self.lines.append(self.arena, .{ .kind = .del, .text = text, .old = self.old });
                    self.old += 1;
                    file.deleted += 1;
                    return;
                },
                ' ' => {
                    try self.lines.append(self.arena, .{
                        .kind = .context,
                        .text = text,
                        .old = self.old,
                        .new = self.new,
                    });
                    self.old += 1;
                    self.new += 1;
                    return;
                },
                '\\' => return,
                else => {},
            }
        }
        if (line.len == 0) return;
        if (std.mem.startsWith(u8, line, "new file mode")) {
            file.status = .added;
        } else if (std.mem.startsWith(u8, line, "deleted file mode")) {
            file.status = .deleted;
        } else if (std.mem.cutPrefix(u8, line, "rename to ")) |path| {
            file.status = .renamed;
            file.path = path;
        } else if (std.mem.startsWith(u8, line, "Binary files")) {
            try self.lines.append(self.arena, .{ .kind = .note, .text = "Binary file, no text to compare." });
        } else if (!isHidden(line)) {
            try self.lines.append(self.arena, .{ .kind = .note, .text = try expandTabs(self.arena, line) });
        }
    }
};

pub fn parse(arena: Allocator, bytes: []const u8) Allocator.Error!Diff {
    var builder: Builder = .{ .arena = arena };
    var it = std.mem.splitScalar(u8, bytes, '\n');
    while (it.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (std.mem.cutPrefix(u8, line, "diff --git ")) |rest| {
            try builder.begin(filePath(rest));
        } else {
            try builder.add(line);
        }
    }
    try builder.finish();

    var diff: Diff = .{ .files = try builder.files.toOwnedSlice(arena) };
    for (diff.files) |file| {
        diff.added += file.added;
        diff.deleted += file.deleted;
    }
    return diff;
}

const HunkRange = struct { old: u32 = 1, new: u32 = 1, context: []const u8 = "" };

fn parseHunk(line: []const u8) HunkRange {
    var range: HunkRange = .{};
    const body = std.mem.trimStart(u8, line, "@ ");
    const ranges, const context = std.mem.cut(u8, body, " @@") orelse .{ body, "" };
    var parts = std.mem.tokenizeScalar(u8, ranges, ' ');
    while (parts.next()) |part| {
        if (part.len < 2) continue;
        const number, _ = std.mem.cutScalar(u8, part[1..], ',') orelse .{ part[1..], "" };
        const value = std.fmt.parseInt(u32, number, 10) catch continue;
        if (part[0] == '-') range.old = value;
        if (part[0] == '+') range.new = value;
    }
    range.context = std.mem.trim(u8, context, " ");
    return range;
}

fn isHidden(line: []const u8) bool {
    for (hidden_prefixes) |prefix| {
        if (std.mem.startsWith(u8, line, prefix)) return true;
    }
    return false;
}

fn filePath(rest: []const u8) []const u8 {
    if (std.mem.findLast(u8, rest, " b/")) |index| return rest[index + 3 ..];
    return rest;
}

fn expandTabs(arena: Allocator, line: []const u8) Allocator.Error![]const u8 {
    if (std.mem.findScalar(u8, line, '\t') == null) return line;
    var out: std.ArrayList(u8) = .empty;
    for (line) |byte| {
        if (byte == '\t') try out.appendSlice(arena, "    ") else try out.append(arena, byte);
    }
    return out.toOwnedSlice(arena);
}

const testing = std.testing;

test "parse splits files and numbers lines" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const bytes =
        \\diff --git a/a.txt b/a.txt
        \\index 111..222 100644
        \\--- a/a.txt
        \\+++ b/a.txt
        \\@@ -10,3 +10,3 @@ fn main() void {
        \\ keep
        \\-old
        \\+new
        \\ tail
        \\diff --git a/dir/b.txt b/dir/b.txt
        \\new file mode 100644
        \\index 000..333
        \\--- /dev/null
        \\+++ b/dir/b.txt
        \\@@ -0,0 +1 @@
        \\
    ++ "+\ttabbed\n";
    const diff = try parse(arena, bytes);

    try testing.expectEqual(2, diff.files.len);
    try testing.expectEqual(2, diff.added);
    try testing.expectEqual(1, diff.deleted);

    const first = diff.files[0];
    try testing.expectEqualStrings("a.txt", first.path);
    try testing.expectEqual(Status.modified, first.status);
    try testing.expectEqual(Kind.hunk, first.lines[0].kind);
    try testing.expectEqualStrings("fn main() void {", first.lines[0].text);
    try testing.expectEqual(10, first.lines[1].old.?);
    try testing.expectEqual(10, first.lines[1].new.?);
    try testing.expectEqual(11, first.lines[2].old.?);
    try testing.expectEqual(null, first.lines[2].new);
    try testing.expectEqual(11, first.lines[3].new.?);
    try testing.expectEqual(12, first.lines[4].old.?);
    try testing.expectEqual(12, first.lines[4].new.?);

    const second = diff.files[1];
    try testing.expectEqualStrings("dir/b.txt", second.path);
    try testing.expectEqual(Status.added, second.status);
    try testing.expectEqualStrings("    tabbed", second.lines[1].text);
    try testing.expectEqual(1, second.lines[1].new.?);
}

test "parse reads deletions, renames and binary files" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();

    const bytes =
        \\diff --git a/gone.txt b/gone.txt
        \\deleted file mode 100644
        \\@@ -1 +0,0 @@
        \\-bye
        \\diff --git a/old.txt b/new.txt
        \\similarity index 100%
        \\rename from old.txt
        \\rename to new.txt
        \\diff --git a/logo.png b/logo.png
        \\Binary files a/logo.png and b/logo.png differ
        \\
    ;
    const diff = try parse(arena_state.allocator(), bytes);

    try testing.expectEqual(3, diff.files.len);
    try testing.expectEqual(Status.deleted, diff.files[0].status);
    try testing.expectEqual(Status.renamed, diff.files[1].status);
    try testing.expectEqualStrings("new.txt", diff.files[1].path);
    try testing.expectEqual(0, diff.files[1].lines.len);
    try testing.expectEqual(Kind.note, diff.files[2].lines[0].kind);
}

test "parse returns no files for text without a diff" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const diff = try parse(arena_state.allocator(), "\n");
    try testing.expectEqual(0, diff.files.len);
}
