const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Dir = std.Io.Dir;

const poll_ms = 100;
const wait_rounds = 15;

pub const Command = union(enum) {
    reload,
    select: []const u8,
};

pub fn directory(arena: Allocator, git_dir: []const u8) Allocator.Error![]const u8 {
    return std.fs.path.join(arena, &.{ git_dir, "gitte" });
}

pub fn inboxPath(arena: Allocator, dir: []const u8, id: u32) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(arena, "{s}/{d}.inbox", .{ dir, id });
}

fn openPath(arena: Allocator, dir: []const u8, id: u32) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(arena, "{s}/{d}.open", .{ dir, id });
}

pub fn register(arena: Allocator, io: Io, dir: []const u8, id: u32) !Io.File {
    try Dir.cwd().createDirPath(io, dir);
    const file = try Dir.cwd().createFile(io, try openPath(arena, dir, id), .{ .truncate = false });
    errdefer file.close(io);
    _ = try file.tryLock(io, .exclusive);
    return file;
}

fn alive(arena: Allocator, io: Io, dir: []const u8, id: u32) bool {
    const file = Dir.cwd().openFile(io, openPath(arena, dir, id) catch return false, .{ .mode = .read_write }) catch return false;
    defer file.close(io);
    const free = file.tryLock(io, .exclusive) catch return false;
    if (free) file.unlock(io);
    return !free;
}

pub fn unregister(arena: Allocator, io: Io, dir: []const u8, id: u32) void {
    Dir.deleteFileAbsolute(io, openPath(arena, dir, id) catch return) catch {};
    Dir.deleteFileAbsolute(io, inboxPath(arena, dir, id) catch return) catch {};
}

pub fn pending(io: Io, inbox: []const u8) bool {
    Dir.accessAbsolute(io, inbox, .{}) catch return false;
    return true;
}

pub fn take(arena: Allocator, io: Io, inbox: []const u8) ?Command {
    const bytes = Dir.cwd().readFileAlloc(io, inbox, arena, .limited(4096)) catch return null;
    Dir.deleteFileAbsolute(io, inbox) catch {};
    return parse(bytes);
}

pub fn parse(bytes: []const u8) ?Command {
    const line = std.mem.trim(u8, bytes, "\r\n ");
    if (std.mem.eql(u8, line, "reload")) return .reload;
    if (std.mem.cutPrefix(u8, line, "select ")) |revision| {
        if (revision.len > 0) return .{ .select = revision };
    }
    return null;
}

pub fn format(arena: Allocator, command: Command) Allocator.Error![]const u8 {
    return switch (command) {
        .reload => "reload\n",
        .select => |revision| std.fmt.allocPrint(arena, "select {s}\n", .{revision}),
    };
}

pub fn send(arena: Allocator, io: Io, dir: []const u8, command: Command) !usize {
    var handle = Dir.openDirAbsolute(io, dir, .{ .iterate = true }) catch return 0;
    defer handle.close(io);

    var ids: std.ArrayList(u32) = .empty;
    var entries = handle.iterate();
    while (try entries.next(io)) |entry| {
        const name = std.mem.cutSuffix(u8, entry.name, ".open") orelse continue;
        try ids.append(arena, std.fmt.parseInt(u32, name, 10) catch continue);
    }

    const text = try format(arena, command);
    for (ids.items) |id| {
        const draft = try std.fmt.allocPrint(arena, "{s}/{d}.draft", .{ dir, id });
        try Dir.cwd().writeFile(io, .{ .sub_path = draft, .data = text });
        try Dir.renameAbsolute(draft, try inboxPath(arena, dir, id), io);
    }

    var round: usize = 0;
    while (round < wait_rounds) : (round += 1) {
        var waiting = false;
        for (ids.items) |id| {
            if (pending(io, try inboxPath(arena, dir, id))) waiting = true;
        }
        if (!waiting) break;
        io.sleep(.fromMilliseconds(poll_ms), .awake) catch break;
    }

    var delivered: usize = 0;
    for (ids.items) |id| {
        const inbox = try inboxPath(arena, dir, id);
        if (pending(io, inbox)) {
            if (!alive(arena, io, dir, id)) unregister(arena, io, dir, id);
        } else {
            delivered += 1;
        }
    }
    return delivered;
}

pub fn watch(io: Io, inbox: []const u8, context: *anyopaque, notify: *const fn (*anyopaque) void) void {
    while (true) {
        io.sleep(.fromMilliseconds(poll_ms), .awake) catch return;
        if (pending(io, inbox)) notify(context);
    }
}

test "parse reads the commands format writes" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try std.testing.expectEqual(Command.reload, parse(try format(arena, .reload)).?);
    const select = parse(try format(arena, .{ .select = "abc123" })).?;
    try std.testing.expectEqualStrings("abc123", select.select);
    try std.testing.expectEqual(null, parse("select "));
    try std.testing.expectEqual(null, parse("delete everything"));
}
