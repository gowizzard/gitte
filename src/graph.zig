const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Cell = struct {
    up: bool = false,
    down: bool = false,
    left: bool = false,
    right: bool = false,
    node: bool = false,
    merge: bool = false,
    lane: u16 = 0,

    pub fn isEmpty(self: Cell) bool {
        return !(self.up or self.down or self.left or self.right or self.node);
    }

    pub fn edges(self: Cell) u4 {
        return @as(u4, @intFromBool(self.up)) << 3 |
            @as(u4, @intFromBool(self.down)) << 2 |
            @as(u4, @intFromBool(self.left)) << 1 |
            @as(u4, @intFromBool(self.right));
    }

    pub fn glyph(self: Cell) []const u8 {
        if (self.node) return if (self.merge) "◉" else "●";
        return switch (self.edges()) {
            0b0000 => " ",
            0b1100, 0b1000, 0b0100 => "│",
            0b0011, 0b0010, 0b0001 => "─",
            0b1010 => "╯",
            0b1001 => "╰",
            0b0110 => "╮",
            0b0101 => "╭",
            0b1110 => "┤",
            0b1101 => "├",
            0b1011 => "┴",
            0b0111 => "┬",
            0b1111 => "┼",
        };
    }
};

pub const Row = struct {
    cells: []const Cell,
    lane: u16,
    below: []const bool = &.{},
};

pub const Graph = struct {
    rows: []const Row,
    width: u16,
};

pub const Node = struct {
    hash: []const u8,
    parents: []const []const u8,
};

pub const max_lanes = 256;

pub fn layout(arena: Allocator, nodes: []const Node) Allocator.Error!Graph {
    var lanes: std.ArrayList(?[]const u8) = .empty;
    var rows: std.ArrayList(Row) = try .initCapacity(arena, nodes.len);
    var width: u16 = 0;

    for (nodes) |node| {
        const own = findLane(lanes.items, node.hash) orelse blk: {
            const free = try allocLane(arena, &lanes);
            break :blk free;
        };

        const before = lanes.items.len;
        var cells: std.ArrayList(Cell) = .empty;
        try ensureCells(arena, &cells, before * 2);
        cells.items[own * 2] = .{
            .node = true,
            .merge = node.parents.len > 1,
            .lane = @intCast(own),
            .up = lanes.items[own] != null,
            .down = node.parents.len > 0,
        };

        for (lanes.items, 0..) |waiting, index| {
            const target = waiting orelse continue;
            if (index == own) continue;
            if (std.mem.eql(u8, target, node.hash)) {
                connect(cells.items, own, index, .up);
                lanes.items[index] = null;
            } else {
                cells.items[index * 2].up = true;
                cells.items[index * 2].down = true;
                cells.items[index * 2].lane = @intCast(index);
            }
        }

        lanes.items[own] = null;
        for (node.parents, 0..) |parent, parent_index| {
            if (parent_index == 0) {
                lanes.items[own] = parent;
                continue;
            }
            if (findLane(lanes.items, parent)) |existing| {
                if (existing == own) continue;
                try ensureCells(arena, &cells, (existing + 1) * 2);
                connect(cells.items, own, existing, .down);
                continue;
            }
            if (lanes.items.len >= max_lanes and !hasFreeLane(lanes.items)) continue;
            const free = try allocLane(arena, &lanes);
            lanes.items[free] = parent;
            try ensureCells(arena, &cells, (free + 1) * 2);
            connect(cells.items, own, free, .down);
        }

        while (lanes.items.len > 0 and lanes.items[lanes.items.len - 1] == null) _ = lanes.pop();
        var used = cells.items.len;
        while (used > 0 and cells.items[used - 1].isEmpty()) used -= 1;
        width = @max(width, @as(u16, @intCast(used)));
        const below = try arena.alloc(bool, lanes.items.len);
        for (lanes.items, below) |waiting, *open| open.* = waiting != null;
        try rows.append(arena, .{ .cells = cells.items[0..used], .lane = @intCast(own), .below = below });
    }

    return .{ .rows = try rows.toOwnedSlice(arena), .width = width };
}

fn findLane(lanes: []const ?[]const u8, hash: []const u8) ?usize {
    for (lanes, 0..) |waiting, index| {
        const target = waiting orelse continue;
        if (std.mem.eql(u8, target, hash)) return index;
    }
    return null;
}

fn hasFreeLane(lanes: []const ?[]const u8) bool {
    for (lanes) |waiting| {
        if (waiting == null) return true;
    }
    return false;
}

fn allocLane(arena: Allocator, lanes: *std.ArrayList(?[]const u8)) Allocator.Error!usize {
    for (lanes.items, 0..) |waiting, index| {
        if (waiting == null) return index;
    }
    try lanes.append(arena, null);
    return lanes.items.len - 1;
}

fn ensureCells(arena: Allocator, cells: *std.ArrayList(Cell), len: usize) Allocator.Error!void {
    while (cells.items.len < len) try cells.append(arena, .{});
}

const Direction = enum { up, down };

fn connect(cells: []Cell, own: usize, other: usize, direction: Direction) void {
    const start = &cells[own * 2];
    if (other > own) start.right = true else start.left = true;
    const end = &cells[other * 2];
    switch (direction) {
        .up => end.up = true,
        .down => end.down = true,
    }
    if (other > own) end.left = true else end.right = true;
    if (!end.node) end.lane = @intCast(other);

    const low = @min(own, other) * 2 + 1;
    const high = @max(own, other) * 2;
    for (cells[low..high]) |*cell| {
        const vertical = cell.up or cell.down;
        cell.left = true;
        cell.right = true;
        if (!vertical) cell.lane = @intCast(other);
    }
}

const testing = std.testing;

test "node edges follow parents through adjacent commits, merges and independent tips" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const history = try layout(arena.allocator(), &.{
        .{ .hash = "tip", .parents = &.{"merge"} },
        .{ .hash = "merge", .parents = &.{ "main", "topic" } },
        .{ .hash = "topic", .parents = &.{"base"} },
        .{ .hash = "main", .parents = &.{"base"} },
        .{ .hash = "base", .parents = &.{} },
        .{ .hash = "unrelated", .parents = &.{} },
    });
    const rows = history.rows;
    try testing.expectEqual(0b0100, rows[0].cells[0].edges());
    try testing.expectEqual(0b1101, rows[1].cells[0].edges());
    try testing.expectEqual(0b1100, rows[2].cells[2].edges());
    try testing.expectEqual(0b1100, rows[3].cells[0].edges());
    try testing.expectEqual(0b1001, rows[4].cells[0].edges());
    try testing.expectEqual(0, rows[5].cells[0].edges());
}

fn render(arena: Allocator, graph: Graph) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (graph.rows) |row| {
        for (row.cells) |cell| try out.appendSlice(arena, cell.glyph());
        try out.append(arena, '\n');
    }
    return out.toOwnedSlice(arena);
}

fn expectGraph(nodes: []const Node, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const graph = try layout(arena, nodes);
    try testing.expectEqualStrings(expected, try render(arena, graph));
}

test "linear history stays in one lane" {
    try expectGraph(&.{
        .{ .hash = "c", .parents = &.{"b"} },
        .{ .hash = "b", .parents = &.{"a"} },
        .{ .hash = "a", .parents = &.{} },
    },
        \\●
        \\●
        \\●
        \\
    );
}

test "feature branch forks and merges back" {
    try expectGraph(&.{
        .{ .hash = "m", .parents = &.{ "c", "f" } },
        .{ .hash = "f", .parents = &.{"b"} },
        .{ .hash = "c", .parents = &.{"b"} },
        .{ .hash = "b", .parents = &.{"a"} },
        .{ .hash = "a", .parents = &.{} },
    },
        \\◉─╮
        \\│ ●
        \\● │
        \\●─╯
        \\●
        \\
    );
}

test "two branch tips share a base" {
    try expectGraph(&.{
        .{ .hash = "x", .parents = &.{"a"} },
        .{ .hash = "y", .parents = &.{"a"} },
        .{ .hash = "a", .parents = &.{} },
    },
        \\●
        \\│ ●
        \\●─╯
        \\
    );
}

test "merge into a lane that already waits for the parent" {
    try expectGraph(&.{
        .{ .hash = "x", .parents = &.{"b"} },
        .{ .hash = "m", .parents = &.{ "a", "b" } },
        .{ .hash = "b", .parents = &.{"a"} },
        .{ .hash = "a", .parents = &.{} },
    },
        \\●
        \\├─◉
        \\● │
        \\●─╯
        \\
    );
}

test "crossing a passing lane keeps the vertical line" {
    try expectGraph(&.{
        .{ .hash = "t1", .parents = &.{"a"} },
        .{ .hash = "t2", .parents = &.{"b"} },
        .{ .hash = "t3", .parents = &.{"a"} },
        .{ .hash = "a", .parents = &.{"b"} },
        .{ .hash = "b", .parents = &.{} },
    },
        \\●
        \\│ ●
        \\│ │ ●
        \\●─┼─╯
        \\●─╯
        \\
    );
}

test "rows know which lanes continue below them" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const graph = try layout(arena_state.allocator(), &.{
        .{ .hash = "x", .parents = &.{"a"} },
        .{ .hash = "y", .parents = &.{"a"} },
        .{ .hash = "a", .parents = &.{} },
    });
    try testing.expectEqualSlices(bool, &.{true}, graph.rows[0].below);
    try testing.expectEqualSlices(bool, &.{ true, true }, graph.rows[1].below);
    try testing.expectEqualSlices(bool, &.{}, graph.rows[2].below);
}

test "a commit that names the same parent twice is laid out" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const graph = try layout(arena_state.allocator(), &.{
        .{ .hash = "b", .parents = &.{ "a", "a" } },
        .{ .hash = "a", .parents = &.{} },
    });
    try std.testing.expectEqual(2, graph.rows.len);
    try std.testing.expectEqual(1, graph.width);
}

test "a commit with very many parents stays within the lane limit" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parents = try arena.alloc([]const u8, 40000);
    for (parents, 0..) |*parent, index| parent.* = try std.fmt.allocPrint(arena, "p{d}", .{index});
    const graph = try layout(arena, &.{.{ .hash = "top", .parents = parents }});
    try std.testing.expect(graph.width <= max_lanes * 2);
}
