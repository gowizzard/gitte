const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Dir = std.Io.Dir;

pub const Entry = struct {
    id: u64,
    path: []const u8,
};

const limit = 1024 * 1024;
const most = 4096;

pub fn file(arena: Allocator, git_dir: []const u8) Allocator.Error![]const u8 {
    return std.fs.path.join(arena, &.{ git_dir, "gitte", "left-out" });
}

pub const LoadError = Allocator.Error || error{Unreadable};

pub fn parse(arena: Allocator, bytes: []const u8) LoadError![]const Entry {
    var list: std.ArrayList(Entry) = .empty;
    var lines = std.mem.tokenizeScalar(u8, bytes, '\n');
    while (lines.next()) |line| {
        if (line.len < 18 or line[16] != ' ') return error.Unreadable;
        const id = std.fmt.parseInt(u64, line[0..16], 16) catch return error.Unreadable;
        if (has(list.items, id)) continue;
        if (list.items.len >= most) return error.Unreadable;
        try list.append(arena, .{ .id = id, .path = line[17..] });
    }
    return list.items;
}

pub fn serialize(arena: Allocator, entries: []const Entry) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (entries) |entry| try out.print(arena, "{x:0>16} {s}\n", .{ entry.id, entry.path });
    return out.items;
}

pub fn has(entries: []const Entry, id: u64) bool {
    for (entries) |entry| {
        if (entry.id == id) return true;
    }
    return false;
}

pub fn countFor(entries: []const Entry, path: []const u8) usize {
    var total: usize = 0;
    for (entries) |entry| {
        if (std.mem.eql(u8, entry.path, path)) total += 1;
    }
    return total;
}

pub fn toggle(arena: Allocator, entries: []const Entry, id: u64, path: []const u8) Allocator.Error![]const Entry {
    var list: std.ArrayList(Entry) = .empty;
    var found = false;
    for (entries) |entry| {
        if (entry.id == id) {
            found = true;
        } else {
            try list.append(arena, entry);
        }
    }
    const storable = path.len > 0 and std.mem.findAny(u8, path, "\r\n") == null;
    if (!found and storable) try list.append(arena, .{ .id = id, .path = try arena.dupe(u8, path) });
    return list.items;
}

pub fn keep(arena: Allocator, entries: []const Entry, present: []const u64) Allocator.Error![]const Entry {
    var list: std.ArrayList(Entry) = .empty;
    for (entries) |entry| {
        if (std.mem.findScalar(u64, present, entry.id) != null) try list.append(arena, entry);
    }
    return list.items;
}

pub fn load(arena: Allocator, io: Io, git_dir: []const u8) LoadError![]const Entry {
    const name = try file(arena, git_dir);
    const bytes = Dir.cwd().readFileAlloc(io, name, arena, .limited(limit)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.FileNotFound => return &.{},
        else => return error.Unreadable,
    };
    return parse(arena, bytes);
}

pub fn save(arena: Allocator, io: Io, git_dir: []const u8, entries: []const Entry) !void {
    const name = try file(arena, git_dir);
    if (entries.len == 0) {
        Dir.cwd().deleteFile(io, name) catch |err| switch (err) {
            error.FileNotFound => {},
            else => |e| return e,
        };
        return;
    }
    try Dir.cwd().createDirPath(io, std.fs.path.dirname(name) orelse ".");
    const draft = try std.fmt.allocPrint(arena, "{s}.draft", .{name});
    try Dir.cwd().writeFile(io, .{ .sub_path = draft, .data = try serialize(arena, entries) });
    try Dir.renameAbsolute(draft, name, io);
}

const testing = std.testing;

test "toggle adds an entry and takes it away again" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const one = try toggle(arena, &.{}, 7, "src/cart.ts");
    const two = try toggle(arena, one, 9, "src/cart.ts");
    const three = try toggle(arena, two, 11, "README.md");
    try testing.expectEqual(3, three.len);
    try testing.expectEqual(2, countFor(three, "src/cart.ts"));
    try testing.expect(has(three, 9));

    const back = try toggle(arena, three, 7, "src/cart.ts");
    try testing.expectEqual(2, back.len);
    try testing.expect(!has(back, 7));
    try testing.expectEqual(0, (try toggle(arena, &.{}, 1, "bad\nname")).len);
    try testing.expectEqual(1, (try keep(arena, three, &.{ 11, 12 })).len);
}

test "what serialize writes, parse reads, and a broken line makes the whole choice unreadable" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const entries = [_]Entry{ .{ .id = 0xfeed, .path = "a file.txt" }, .{ .id = std.math.maxInt(u64), .path = "b" } };
    const text = try serialize(arena, &entries);
    const read = try parse(arena, text);
    try testing.expectEqual(2, read.len);
    try testing.expectEqual(0xfeed, read[0].id);
    try testing.expectEqualStrings("a file.txt", read[0].path);
    try testing.expectEqual(std.math.maxInt(u64), read[1].id);

    const twice = try parse(arena, "000000000000feed x\n\n000000000000feed y\n");
    try testing.expectEqual(1, twice.len);
    try testing.expectEqualStrings("x", twice[0].path);
    for ([_][]const u8{ "nonsense\n", "000000000000feed\n", "zzzzzzzzzzzzzzzz q\n", "000000000000feed x\n000000" }) |broken| {
        try testing.expectError(error.Unreadable, parse(arena, broken));
    }
}

test "save and load keep the choice in the folder gitte of the git directory" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);

    try testing.expectEqual(0, (try load(arena, testing.io, dir)).len);
    try save(arena, testing.io, dir, &.{.{ .id = 5, .path = "a.txt" }});
    const read = try load(arena, testing.io, dir);
    try testing.expectEqual(1, read.len);
    try testing.expectEqualStrings("a.txt", read[0].path);
    try save(arena, testing.io, dir, &.{});
    try testing.expectEqual(0, (try load(arena, testing.io, dir)).len);
    try save(arena, testing.io, dir, &.{});
}

test "a choice that cannot be read is an error and a missing one is empty" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", arena);

    try std.testing.expectEqual(0, (try load(arena, std.testing.io, root)).len);
    try tmp.dir.createDirPath(std.testing.io, "gitte/left-out");
    try std.testing.expectError(error.Unreadable, load(arena, std.testing.io, root));

    var many: std.ArrayList(u8) = .empty;
    for (0..most + 50) |index| try many.print(arena, "{x:0>16} a.txt\n", .{index + 1});
    try std.testing.expectError(error.Unreadable, parse(arena, many.items));
    try std.testing.expectError(error.Unreadable, parse(arena, "0000000000000001 a.txt\nbroken\n"));
}
