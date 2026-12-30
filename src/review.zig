const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Dir = std.Io.Dir;

pub const Side = enum { old, new };

pub const Comment = struct {
    revision: []const u8 = "",
    file: []const u8,
    line: u32,
    side: Side = .new,
    code: []const u8 = "",
    text: []const u8,

    pub fn at(self: Comment, revision: []const u8, file: []const u8, line: u32, side: Side) bool {
        return self.line == line and self.side == side and
            std.mem.eql(u8, self.file, file) and std.mem.eql(u8, self.revision, revision);
    }
};

pub const id_len = 12;

pub fn id(comment: Comment) [id_len]u8 {
    var hasher = std.hash.Wyhash.init(0);
    for ([_][]const u8{ comment.revision, comment.file, comment.code, comment.text }) |part| {
        hasher.update(part);
        hasher.update("\x00");
    }
    hasher.update(std.mem.asBytes(&comment.line));
    hasher.update(if (comment.side == .old) "o" else "n");
    var out: [id_len]u8 = undefined;
    _ = std.fmt.bufPrint(&out, "{x:0>12}", .{hasher.final() & 0xffff_ffff_ffff}) catch unreachable;
    return out;
}

pub fn without(arena: Allocator, comments: []const Comment, ids: []const []const u8) Allocator.Error![]const Comment {
    var list: std.ArrayList(Comment) = .empty;
    outer: for (comments) |comment| {
        const own = id(comment);
        for (ids) |given| {
            if (std.mem.eql(u8, given, &own)) continue :outer;
        }
        try list.append(arena, comment);
    }
    return list.items;
}

pub fn path(arena: Allocator, git_dir: []const u8) Allocator.Error![]const u8 {
    return std.fs.path.join(arena, &.{ git_dir, "gitte", "review.jsonl" });
}

pub fn parse(arena: Allocator, bytes: []const u8) Allocator.Error![]const Comment {
    var list: std.ArrayList(Comment) = .empty;
    var lines = std.mem.tokenizeAny(u8, bytes, "\r\n");
    while (lines.next()) |line| {
        const comment = std.json.parseFromSliceLeaky(Comment, arena, line, .{
            .ignore_unknown_fields = true,
            .allocate = .alloc_always,
        }) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        if (comment.file.len == 0 or comment.text.len == 0) continue;
        try list.append(arena, comment);
    }
    return list.items;
}

pub fn serialize(arena: Allocator, comments: []const Comment) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (comments) |comment| {
        try out.appendSlice(arena, try std.json.Stringify.valueAlloc(arena, comment, .{}));
        try out.append(arena, '\n');
    }
    return out.items;
}

pub fn set(arena: Allocator, comments: []const Comment, comment: Comment) Allocator.Error![]const Comment {
    var list: std.ArrayList(Comment) = .empty;
    var placed = false;
    const text = std.mem.trim(u8, comment.text, " \t\r\n");
    for (comments) |existing| {
        if (!existing.at(comment.revision, comment.file, comment.line, comment.side)) {
            try list.append(arena, existing);
            continue;
        }
        if (text.len > 0 and !placed) {
            var changed = comment;
            changed.text = text;
            try list.append(arena, changed);
        }
        placed = true;
    }
    if (!placed and text.len > 0) {
        var added = comment;
        added.text = text;
        try list.append(arena, added);
    }
    return list.items;
}

pub fn find(comments: []const Comment, revision: []const u8, file: []const u8, line: u32, side: Side) ?Comment {
    for (comments) |comment| {
        if (comment.at(revision, file, line, side)) return comment;
    }
    return null;
}

pub fn count(comments: []const Comment, revision: []const u8) usize {
    var total: usize = 0;
    for (comments) |comment| {
        if (std.mem.eql(u8, comment.revision, revision)) total += 1;
    }
    return total;
}

pub fn describe(arena: Allocator, comments: []const Comment) Allocator.Error![]const u8 {
    return describeWith(arena, comments, false);
}

pub fn describeWith(arena: Allocator, comments: []const Comment, ids: bool) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (comments, 0..) |comment, index| {
        if (index > 0) try out.append(arena, '\n');
        try out.print(arena, "{s}:{d}", .{ comment.file, comment.line });
        if (comment.side == .old) try out.appendSlice(arena, " (removed line)");
        if (comment.revision.len > 0) try out.print(arena, " in {s}", .{comment.revision[0..@min(comment.revision.len, 12)]});
        if (ids) try out.print(arena, "  [{s}]", .{id(comment)});
        try out.append(arena, '\n');
        const code = std.mem.trim(u8, comment.code, " \t");
        if (code.len > 0) try out.print(arena, "  > {s}\n", .{code});
        try out.print(arena, "  {s}\n", .{comment.text});
    }
    return out.items;
}

pub const LoadError = error{Unreadable} || Allocator.Error;

pub fn load(arena: Allocator, io: Io, git_dir: []const u8) LoadError![]const Comment {
    const file = try path(arena, git_dir);
    const bytes = Dir.cwd().readFileAlloc(io, file, arena, .limited(4 * 1024 * 1024)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.FileNotFound => return &.{},
        else => return error.Unreadable,
    };
    return parse(arena, bytes);
}

pub fn save(arena: Allocator, io: Io, git_dir: []const u8, comments: []const Comment) !void {
    const file = try path(arena, git_dir);
    if (comments.len == 0) {
        Dir.cwd().deleteFile(io, file) catch |err| switch (err) {
            error.FileNotFound => {},
            else => |e| return e,
        };
        return;
    }
    try Dir.cwd().createDirPath(io, std.fs.path.dirname(file) orelse ".");
    const draft = try std.fmt.allocPrint(arena, "{s}.draft", .{file});
    try Dir.cwd().writeFile(io, .{ .sub_path = draft, .data = try serialize(arena, comments) });
    try Dir.renameAbsolute(draft, file, io);
}

test "set adds, replaces and removes a comment on a line" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var list: []const Comment = &.{};
    list = try set(arena, list, .{ .file = "src/cart.ts", .line = 12, .text = "  round to cents  " });
    list = try set(arena, list, .{ .file = "src/cart.ts", .line = 12, .side = .old, .text = "why removed?" });
    try std.testing.expectEqual(@as(usize, 2), list.len);
    try std.testing.expectEqualStrings("round to cents", list[0].text);

    list = try set(arena, list, .{ .file = "src/cart.ts", .line = 12, .text = "round half up" });
    try std.testing.expectEqual(@as(usize, 2), list.len);
    try std.testing.expectEqualStrings("round half up", find(list, "", "src/cart.ts", 12, .new).?.text);

    list = try set(arena, list, .{ .file = "src/cart.ts", .line = 12, .text = " " });
    try std.testing.expectEqual(@as(usize, 1), list.len);
    try std.testing.expect(find(list, "", "src/cart.ts", 12, .new) == null);
    try std.testing.expectEqual(@as(usize, 1), count(list, ""));
    try std.testing.expectEqual(@as(usize, 0), count(list, "abc"));
}

test "comments survive writing and reading, also with quotes and line breaks" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const list = [_]Comment{
        .{ .file = "src/cart.ts", .line = 12, .code = "const total = \"a\";", .text = "use \"sum\" here" },
        .{ .revision = "abc123", .file = "docs/a b.md", .line = 3, .side = .old, .text = "keep this" },
    };
    const bytes = try serialize(arena, &list);
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, bytes, "\n"));
    const back = try parse(arena, bytes);
    try std.testing.expectEqual(@as(usize, 2), back.len);
    try std.testing.expectEqualStrings("use \"sum\" here", back[0].text);
    try std.testing.expectEqualStrings("const total = \"a\";", back[0].code);
    try std.testing.expectEqual(Side.old, back[1].side);
    try std.testing.expectEqualStrings("abc123", back[1].revision);

    const skipped = try parse(arena, "not json\n{\"file\":\"a\",\"line\":1,\"text\":\"ok\"}\n");
    try std.testing.expectEqual(@as(usize, 1), skipped.len);
}

test "describe prints the place, the line and the comment" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const list = [_]Comment{.{ .file = "src/cart.ts", .line = 12, .code = "  const total = sum;", .text = "round to cents" }};
    try std.testing.expectEqualStrings(
        "src/cart.ts:12\n  > const total = sum;\n  round to cents\n",
        try describe(arena_state.allocator(), &list),
    );
}

test "a comment is removed by its id and a changed comment keeps away from it" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const read: Comment = .{ .file = "a.txt", .line = 1, .text = "first" };
    const later: Comment = .{ .file = "a.txt", .line = 2, .text = "second" };
    const changed: Comment = .{ .file = "a.txt", .line = 1, .text = "first, and more" };
    const seen = id(read);
    try std.testing.expectEqual(@as(usize, 1), (try without(arena, &.{ read, later }, &.{&seen})).len);
    try std.testing.expectEqual(@as(usize, 2), (try without(arena, &.{ changed, later }, &.{&seen})).len);
}
