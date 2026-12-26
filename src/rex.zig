const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const shell_flavor = "com.superlogical.terminal.shell";

pub const Placement = enum { split, float, float_full };

pub const Rex = struct {
    io: Io,
    block: ?[]const u8,
    view_buf: [96]u8 = undefined,
    view_len: usize = 0,

    pub fn init(io: Io, env: *const std.process.Environ.Map) Rex {
        return .{ .io = io, .block = env.get("REX_BLOCK") };
    }

    pub fn available(self: *const Rex) bool {
        return self.block != null;
    }

    pub fn open(
        self: *Rex,
        arena: Allocator,
        placement: Placement,
        cwd: []const u8,
        label: []const u8,
        command: []const []const u8,
    ) !void {
        const anchor = self.block orelse return error.NotInRex;
        self.close(arena);
        const stdout = switch (placement) {
            .split => try self.openSplit(arena, anchor, cwd, label, command),
            .float => try self.openFloat(arena, .{ 0.1, 0.08, 0.8, 0.84 }, cwd, label, command),
            .float_full => try self.openFloat(arena, .{ 0.02, 0.03, 0.96, 0.94 }, cwd, label, command),
        };
        self.remember(arena, stdout);
    }

    pub fn closeLabeled(self: *Rex, arena: Allocator, prefix: []const u8) void {
        const listing = runRex(arena, self.io, &.{ "rex", "block", "list", "--json" }) catch return;
        const ids = parseLabeled(arena, listing, prefix) catch return;
        for (ids) |id| {
            _ = runRex(arena, self.io, &.{ "rex", "block", "close", id }) catch continue;
        }
    }

    pub fn close(self: *Rex, arena: Allocator) void {
        if (self.view_len == 0) return;
        const id = self.view_buf[0..self.view_len];
        self.view_len = 0;
        _ = std.process.run(arena, self.io, .{ .argv = &.{ "rex", "block", "close", id } }) catch return;
    }

    fn openSplit(
        self: *Rex,
        arena: Allocator,
        anchor: []const u8,
        cwd: []const u8,
        label: []const u8,
        command: []const []const u8,
    ) ![]const u8 {
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(arena, &.{
            "rex",     "split", "--block", anchor,  "--split", "right",  "--ratio", "55",
            "--cwd",   cwd,     "--label", label,   "--json",  "--",
        });
        try argv.appendSlice(arena, command);
        return runRex(arena, self.io, argv.items);
    }

    fn openFloat(
        self: *Rex,
        arena: Allocator,
        bounds: [4]f32,
        cwd: []const u8,
        label: []const u8,
        command: []const []const u8,
    ) ![]const u8 {
        const whoami = try runRex(arena, self.io, &.{ "rex", "whoami", "--json" });
        const place = std.json.parseFromSliceLeaky(Location, arena, whoami, .{
            .ignore_unknown_fields = true,
        }) catch return error.RexFailed;

        const request = try std.json.Stringify.valueAlloc(arena, .{
            .session_id = place.session_id,
            .window_id = place.window_id,
            .bounds = bounds,
            .focus = true,
            .layout = .{ .block = .{
                .flavor = shell_flavor,
                .label = label,
                .options = .{ .cwd = cwd, .command = command },
            } },
        }, .{});
        return runRex(arena, self.io, &.{ "rex", "api", "call", "session.new_layer", request });
    }

    fn remember(self: *Rex, arena: Allocator, json: []const u8) void {
        const id = parseBlockId(arena, json) orelse return;
        if (id.len > self.view_buf.len) return;
        @memcpy(self.view_buf[0..id.len], id);
        self.view_len = id.len;
    }
};

const Location = struct {
    session_id: []const u8,
    window_id: []const u8,
};

fn runRex(arena: Allocator, io: Io, argv: []const []const u8) ![]const u8 {
    const result = try std.process.run(arena, io, .{ .argv = argv });
    switch (result.term) {
        .exited => |code| if (code != 0) return error.RexFailed,
        else => return error.RexFailed,
    }
    return result.stdout;
}

const Listing = struct {
    blocks: []const struct {
        block_id: []const u8,
        label: []const u8 = "",
    } = &.{},
};

pub fn parseLabeled(arena: Allocator, json: []const u8, prefix: []const u8) ![]const []const u8 {
    const listing = try std.json.parseFromSliceLeaky(Listing, arena, json, .{ .ignore_unknown_fields = true });
    var ids: std.ArrayList([]const u8) = .empty;
    for (listing.blocks) |block| {
        if (std.mem.startsWith(u8, block.label, prefix)) try ids.append(arena, block.block_id);
    }
    return ids.toOwnedSlice(arena);
}

pub fn parseBlockId(arena: Allocator, json: []const u8) ?[]const u8 {
    const parsed = std.json.parseFromSliceLeaky(std.json.Value, arena, json, .{}) catch return null;
    const object = switch (parsed) {
        .object => |object| object,
        else => return null,
    };
    const ids = switch (object.get("block_ids") orelse return null) {
        .array => |array| array,
        else => return null,
    };
    if (ids.items.len == 0) return null;
    return switch (ids.items[0]) {
        .string => |text| text,
        else => null,
    };
}

const testing = std.testing;

test "parseBlockId reads the first created block" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const json = "{\"anchor_id\":\"block:a\",\"block_ids\":[\"block:b\"],\"revision\":1}";
    try testing.expectEqualStrings("block:b", parseBlockId(arena, json).?);
    try testing.expectEqual(null, parseBlockId(arena, "{\"block_ids\":[]}"));
    try testing.expectEqual(null, parseBlockId(arena, "not json"));
}

test "parseLabeled returns only blocks with the label prefix" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const json =
        \\{"blocks":[
        \\{"block_id":"block:a","label":"shell","placement":"placed"},
        \\{"block_id":"block:b","label":"gitte show: HEAD"},
        \\{"block_id":"block:c","label":"gitte-notes"}]}
    ;
    const ids = try parseLabeled(arena, json, "gitte show: ");
    try testing.expectEqual(1, ids.len);
    try testing.expectEqualStrings("block:b", ids[0]);
}
