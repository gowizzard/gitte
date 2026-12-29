const std = @import("std");
const vaxis = @import("vaxis");
const graph = @import("gitte").graph;
const Theme = @import("theme.zig").Theme;

pub const Size = struct { width: u16, height: u16 };
pub const Side = enum { left, right };

const fallback: Size = .{ .width = 12, .height = 24 };
const line_columns = 32;
const columns = line_columns + 3;
const lanes = Theme.lane_count;
const rows = lanes * 2 + 4;
const samples = 4;
const font = @embedFile("label_font.bin");
const font_size: Size = .{ .width = 24, .height = 48 };
const font_first = 33;
const font_count = 94;
const inks = lanes * 2 + 2;

pub const Links = struct {
    image: ?vaxis.Image = null,
    tile: Size = fallback,
    colors: [rows][3]u8 = @splat(.{ 0, 0, 0 }),
    ink: [inks][3]u8 = @splat(.{ 0, 0, 0 }),
    disabled: bool = false,

    pub fn prepare(self: *Links, alloc: std.mem.Allocator, vx: *vaxis.Vaxis, writer: *std.Io.Writer, theme: *const Theme) void {
        if (self.disabled or !vx.caps.kitty_graphics or vx.caps.no_color or vx.screen.image_placeholders) return;
        const tile = cellSize(vx.screen.width_pix, vx.screen.height_pix, vx.screen.width, vx.screen.height);
        const colors = palette(theme);
        const ink = inkPalette(theme);
        if (self.image != null and std.meta.eql(tile, self.tile) and std.meta.eql(colors, self.colors) and std.meta.eql(ink, self.ink)) return;
        self.clear(vx, writer);
        self.tile = tile;
        self.colors = colors;
        self.ink = ink;
        const width = @as(usize, font_count) * tile.width;
        const height = @as(usize, rows + inks) * tile.height;
        const pixels = alloc.alloc([4]u8, width * height) catch return;
        defer alloc.free(pixels);
        for (0..height) |y| {
            const row = y / tile.height;
            if (row >= rows) {
                const body = colors[row - rows];
                const color = ink[row - rows];
                const alpha = capCoverage(.left, tile.width - 1, y % tile.height, tile);
                for (0..width) |x| {
                    const share = glyphCoverage(x / tile.width, x % tile.width, y % tile.height, tile);
                    pixels[y * width + x] = .{ mix(body[0], color[0], share), mix(body[1], color[1], share), mix(body[2], color[2], share), alpha };
                }
                continue;
            }
            const color = colors[row];
            for (0..width) |x| {
                if (x >= @as(usize, columns) * tile.width) {
                    pixels[y * width + x] = .{ 0, 0, 0, 0 };
                    continue;
                }
                const column: u16 = @intCast(x / tile.width);
                const alpha = if (column == line_columns + 2)
                    255 - capCoverage(.left, tile.width - 1, y % tile.height, tile)
                else if (column >= line_columns)
                    capCoverage(if (column == line_columns) .left else .right, x % tile.width, y % tile.height, tile)
                else if (row < lanes)
                    coverage(@intCast(column % 16), column < 16, x % tile.width, y % tile.height, tile)
                else
                    0;
                pixels[y * width + x] = .{ color[0], color[1], color[2], alpha };
            }
        }
        self.image = vx.transmit(alloc, writer, .{ .bytes = std.mem.sliceAsBytes(pixels) }, .{
            .format = .rgba,
            .width = @intCast(width),
            .height = @intCast(height),
            .compress = true,
        }) catch {
            self.disabled = true;
            return;
        };
    }

    pub fn prepareColors(self: *Links, theme: *const Theme) void {
        self.colors = palette(theme);
        self.ink = inkPalette(theme);
    }

    pub fn clear(self: *Links, vx: *vaxis.Vaxis, writer: *std.Io.Writer) void {
        if (self.image) |image| vx.freeImage(writer, image.id);
        self.image = null;
    }

    pub fn draw(self: Links, win: vaxis.Window, col: u16, row: u16, cell: graph.Cell) void {
        if (cell.edges() == 0) return;
        const column = @as(u16, cell.edges()) + (if (cell.node) @as(u16, 0) else 16);
        self.place(win, col, row, column, cell.lane % lanes, 0);
    }

    pub fn hasCap(self: Links, color: [3]u8) bool {
        return self.image != null and self.rowOf(color) != null;
    }

    pub fn cap(self: Links, win: vaxis.Window, col: u16, row: u16, color: [3]u8, side: Side) void {
        const tile_row = self.rowOf(color) orelse return;
        self.place(win, col, row, if (side == .left) line_columns else line_columns + 1, tile_row, 0);
    }

    pub fn trim(self: Links, win: vaxis.Window, col: u16, row: u16, width: u16, background: [3]u8) void {
        const tile_row = self.rowOf(background) orelse return;
        for (0..width) |offset| self.place(win, col + @as(u16, @intCast(offset)), row, line_columns + 2, tile_row, -1);
    }

    pub fn hasText(self: Links, body: [3]u8, color: [3]u8) bool {
        return self.image != null and self.inkOf(body, color) != null;
    }

    pub fn text(self: Links, win: vaxis.Window, col: u16, row: u16, char: u8, body: [3]u8, color: [3]u8) void {
        const ink_row = self.inkOf(body, color) orelse return;
        if (char < font_first or char >= font_first + font_count) return;
        self.place(win, col, row, char - font_first, rows + ink_row, 0);
    }

    fn inkOf(self: Links, body: [3]u8, color: [3]u8) ?u16 {
        for (self.ink, 0..) |known, index| {
            if (std.mem.eql(u8, &known, &color) and std.mem.eql(u8, &self.colors[index], &body)) return @intCast(index);
        }
        return null;
    }

    fn rowOf(self: Links, color: [3]u8) ?u16 {
        for (self.colors, 0..) |known, index| {
            if (std.mem.eql(u8, &known, &color)) return @intCast(index);
        }
        return null;
    }

    fn place(self: Links, win: vaxis.Window, col: u16, row: u16, column: u16, tile_row: u16, z_index: i32) void {
        const image = self.image orelse return;
        image.draw(win.child(.{ .x_off = col, .y_off = row, .width = 1, .height = 1 }), .{
            .scale = .fill,
            .z_index = z_index,
            .clip_region = .{
                .x = column * self.tile.width,
                .y = tile_row * self.tile.height,
                .width = self.tile.width,
                .height = self.tile.height,
            },
        }) catch return;
    }
};

fn cellSize(width_pix: u16, height_pix: u16, width: u16, height: u16) Size {
    if (width == 0 or height == 0) return fallback;
    const tile: Size = .{ .width = width_pix / width, .height = height_pix / height };
    if (tile.width < 6 or tile.width > 48 or tile.height < 12 or tile.height > 96) return fallback;
    return tile;
}

fn palette(theme: *const Theme) [rows][3]u8 {
    var colors: [rows][3]u8 = undefined;
    for (0..lanes) |index| {
        const color = theme.lane(@intCast(index));
        colors[index] = color;
        colors[lanes + index] = rgb(theme.tint(color), theme.bg);
    }
    colors[lanes * 2] = rgb(theme.selection(false), theme.bg);
    colors[lanes * 2 + 1] = rgb(theme.tint(theme.warning_rgb), theme.bg);
    colors[lanes * 2 + 2] = theme.bg;
    colors[lanes * 2 + 3] = rgb(theme.selection(true), theme.bg);
    return colors;
}

fn inkPalette(theme: *const Theme) [inks][3]u8 {
    var colors: [inks][3]u8 = undefined;
    for (0..lanes) |index| {
        colors[index] = theme.bg;
        colors[lanes + index] = theme.lane(@intCast(index));
    }
    colors[lanes * 2] = rgb(theme.muted(), theme.bg);
    colors[lanes * 2 + 1] = rgb(theme.warning(), theme.bg);
    return colors;
}

fn mix(from: u8, to: u8, share: u8) u8 {
    return @intCast((@as(u32, from) * (255 - share) + @as(u32, to) * share) / 255);
}

fn glyphCoverage(glyph: usize, x: usize, y: usize, tile: Size) u8 {
    const from_x = x * font_size.width / tile.width;
    const to_x = @max(from_x + 1, (x + 1) * font_size.width / tile.width);
    const from_y = y * font_size.height / tile.height;
    const to_y = @max(from_y + 1, (y + 1) * font_size.height / tile.height);
    const base = glyph * font_size.width * font_size.height;
    var sum: usize = 0;
    for (from_y..to_y) |source_y| {
        for (from_x..to_x) |source_x| sum += font[base + source_y * font_size.width + source_x];
    }
    return @intCast(sum / ((to_y - from_y) * (to_x - from_x)));
}

pub fn rgb(color: vaxis.Cell.Color, default: [3]u8) [3]u8 {
    return switch (color) {
        .rgb => |value| value,
        else => default,
    };
}

fn thickness(tile: Size) u16 {
    return @max(1, (tile.width + 4) / 8);
}

fn coverage(edges: u4, node: bool, x: usize, y: usize, tile: Size) u8 {
    const t = thickness(tile);
    const left = (tile.width - t) / 2;
    const top = (tile.height - t) / 2;
    const in_column = x >= left and x < left + t;
    const in_row = y >= top and y < top + t;
    const up = edges & 8 != 0;
    const down = edges & 4 != 0;
    const west = edges & 2 != 0;
    const east = edges & 1 != 0;
    if (node) {
        const gap_x = tile.width / 2;
        const gap_y = tile.height / 4;
        if (in_column and up and y < (tile.height - gap_y) / 2) return 255;
        if (in_column and down and y >= (tile.height + gap_y) / 2) return 255;
        if (in_row and west and x < (tile.width - gap_x) / 2) return 255;
        if (in_row and east and x >= (tile.width + gap_x) / 2) return 255;
        return 0;
    }
    const vertical = up or down;
    const horizontal = west or east;
    if (vertical and horizontal and up != down and west != east) return corner(up, east, x, y, tile);
    if (in_column and vertical and (!horizontal or (up and y < top + t) or (down and y >= top))) return 255;
    if (in_row and horizontal and (!vertical or (west and x < left + t) or (east and x >= left))) return 255;
    return 0;
}

fn corner(up: bool, east: bool, x: usize, y: usize, tile: Size) u8 {
    const t: f32 = @floatFromInt(thickness(tile));
    const width: f32 = @floatFromInt(tile.width);
    const height: f32 = @floatFromInt(tile.height);
    const line_x = @as(f32, @floatFromInt((tile.width - thickness(tile)) / 2)) + t / 2;
    const line_y = @as(f32, @floatFromInt((tile.height - thickness(tile)) / 2)) + t / 2;
    const radius = @min(if (east) width - line_x else line_x, if (up) line_y else height - line_y);
    const center_x = if (east) line_x + radius else line_x - radius;
    const center_y = if (up) line_y - radius else line_y + radius;
    var hits: u32 = 0;
    for (0..samples) |sub_y| {
        for (0..samples) |sub_x| {
            const sx = @as(f32, @floatFromInt(x)) + (@as(f32, @floatFromInt(sub_x)) + 0.5) / samples;
            const sy = @as(f32, @floatFromInt(y)) + (@as(f32, @floatFromInt(sub_y)) + 0.5) / samples;
            const beyond_x = if (east) sx >= center_x else sx <= center_x;
            const beyond_y = if (up) sy <= center_y else sy >= center_y;
            const on_stem = beyond_y and @abs(sx - line_x) <= t / 2;
            const on_arm = beyond_x and @abs(sy - line_y) <= t / 2;
            const distance = @sqrt((sx - center_x) * (sx - center_x) + (sy - center_y) * (sy - center_y));
            const on_arc = !beyond_x and !beyond_y and @abs(distance - radius) <= t / 2;
            if (on_stem or on_arm or on_arc) hits += 1;
        }
    }
    return @intCast(hits * 255 / (samples * samples));
}

fn capCoverage(side: Side, x: usize, y: usize, tile: Size) u8 {
    const width: f32 = @floatFromInt(tile.width);
    const inset: f32 = @floatFromInt(@max(1, (tile.height + 6) / 12));
    const height = @as(f32, @floatFromInt(tile.height)) - 2 * inset;
    const body: f32 = @floatFromInt((tile.width + 1) / 2);
    const radius = @min(body, @max(2, height / 5));
    var hits: u32 = 0;
    for (0..samples) |sub_y| {
        for (0..samples) |sub_x| {
            const raw_x = @as(f32, @floatFromInt(x)) + (@as(f32, @floatFromInt(sub_x)) + 0.5) / samples;
            const sy = @as(f32, @floatFromInt(y)) + (@as(f32, @floatFromInt(sub_y)) + 0.5) / samples - inset;
            const sx = (if (side == .left) raw_x else width - raw_x) - (width - body);
            if (sx < 0 or sy < 0 or sy > height) continue;
            const edge_y = @min(sy, height - sy);
            if (sx >= radius or edge_y >= radius) {
                hits += 1;
                continue;
            }
            const dx = radius - sx;
            const dy = radius - edge_y;
            if (dx * dx + dy * dy <= radius * radius) hits += 1;
        }
    }
    return @intCast(hits * 255 / (samples * samples));
}

test "links reach exactly the edges of the node and leave its glyph visible" {
    const middle = fallback.width / 2;
    const bottom = fallback.height - 1;
    const tip: graph.Cell = .{ .node = true, .down = true };
    const root: graph.Cell = .{ .node = true, .up = true };
    const fork: graph.Cell = .{ .node = true, .up = true, .down = true, .right = true };
    try std.testing.expectEqual(0, coverage(tip.edges(), true, middle, 0, fallback));
    try std.testing.expectEqual(255, coverage(tip.edges(), true, middle, bottom, fallback));
    try std.testing.expectEqual(255, coverage(root.edges(), true, middle, 0, fallback));
    try std.testing.expectEqual(0, coverage(root.edges(), true, middle, bottom, fallback));
    try std.testing.expectEqual(0, coverage(fork.edges(), true, middle, fallback.height / 2, fallback));
    try std.testing.expectEqual(0, coverage(fork.edges(), true, 0, fallback.height / 2, fallback));
    try std.testing.expectEqual(255, coverage(fork.edges(), true, fallback.width - 1, fallback.height / 2, fallback));
}

test "lines between commits are as thick as the ones at a commit and meet at every edge" {
    for ([_]Size{ fallback, .{ .width = 17, .height = 35 }, .{ .width = 9, .height = 18 } }) |tile| {
        const middle = (tile.width - thickness(tile)) / 2;
        const center = (tile.height - thickness(tile)) / 2;
        var through: u16 = 0;
        var at_node: u16 = 0;
        for (0..tile.width) |x| {
            through += @intFromBool(coverage(0b1100, false, x, 0, tile) == 255);
            at_node += @intFromBool(coverage(0b1100, true, x, 0, tile) == 255);
        }
        try std.testing.expectEqual(thickness(tile), through);
        try std.testing.expectEqual(through, at_node);
        try std.testing.expectEqual(255, coverage(0b1000, false, middle, tile.height - 1, tile));
        try std.testing.expectEqual(255, coverage(0b1011, false, 0, center, tile));
        try std.testing.expectEqual(0, coverage(0b1011, false, middle, tile.height - 1, tile));
        try std.testing.expectEqual(255, coverage(0b1001, false, middle, 0, tile));
        try std.testing.expectEqual(255, coverage(0b1001, false, tile.width - 1, center, tile));
        try std.testing.expectEqual(0, coverage(0b1001, false, 0, center, tile));
        try std.testing.expectEqual(0, coverage(0b1001, false, middle, tile.height - 1, tile));
    }
}

test "labels leave a gap above and below and round only the outer corners" {
    const tile: Size = .{ .width = 16, .height = 34 };
    try std.testing.expectEqual(0, capCoverage(.left, 0, 17, tile));
    try std.testing.expectEqual(0, capCoverage(.left, 15, 0, tile));
    try std.testing.expectEqual(0, capCoverage(.left, 15, 33, tile));
    try std.testing.expectEqual(255, capCoverage(.left, 15, 5, tile));
    try std.testing.expectEqual(255, capCoverage(.left, 8, 17, tile));
    try std.testing.expectEqual(0, capCoverage(.left, 8, 0, tile));
    try std.testing.expectEqual(255, capCoverage(.right, 0, 28, tile));
    try std.testing.expectEqual(0, capCoverage(.right, 7, 30, tile));
    try std.testing.expectEqual(0, capCoverage(.right, 15, 17, tile));
}

test "label letters keep clear of the top and bottom of a cell at every size" {
    for ([_]Size{ fallback, .{ .width = 17, .height = 35 }, .{ .width = 8, .height = 16 } }) |tile| {
        var ink: usize = 0;
        for (0..tile.width) |x| {
            try std.testing.expectEqual(0, glyphCoverage('p' - font_first, x, 0, tile));
            try std.testing.expectEqual(0, glyphCoverage('f' - font_first, x, tile.height - 1, tile));
            try std.testing.expectEqual(0, glyphCoverage('p' - font_first, x, tile.height - tile.height / 8, tile));
            ink += glyphCoverage('p' - font_first, x, tile.height / 2, tile);
        }
        try std.testing.expect(ink > 0);
    }
}
