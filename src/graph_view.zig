const std = @import("std");
const vaxis = @import("vaxis");
const graph = @import("gitte").graph;
const Theme = @import("theme.zig").Theme;

const tile_width = 12;
const tile_height = 24;
const width = 16 * tile_width;
const height: usize = Theme.lane_count * tile_height;

pub const Links = struct {
    image: ?vaxis.Image = null,
    dark: bool = true,
    disabled: bool = false,

    pub fn prepare(self: *Links, alloc: std.mem.Allocator, vx: *vaxis.Vaxis, writer: *std.Io.Writer, theme: *const Theme) void {
        if (self.disabled or !vx.caps.kitty_graphics or vx.caps.no_color or vx.screen.image_placeholders) return;
        if (self.image != null and self.dark == theme.dark) return;
        self.clear(vx, writer);
        self.dark = theme.dark;
        const pixels = alloc.alloc([4]u8, width * height) catch return;
        defer alloc.free(pixels);
        for (0..height) |y| {
            const color = theme.lane(@intCast(y / tile_height));
            for (0..width) |x| {
                const alpha = coverage(@intCast(x / tile_width), x % tile_width, y % tile_height);
                pixels[y * width + x] = .{ color[0], color[1], color[2], alpha };
            }
        }
        self.image = vx.transmit(alloc, writer, .{ .bytes = std.mem.sliceAsBytes(pixels) }, .{
            .format = .rgba,
            .width = width,
            .height = height,
            .compress = true,
        }) catch {
            self.disabled = true;
            return;
        };
    }

    pub fn clear(self: *Links, vx: *vaxis.Vaxis, writer: *std.Io.Writer) void {
        if (self.image) |image| vx.freeImage(writer, image.id);
        self.image = null;
    }

    pub fn draw(self: Links, win: vaxis.Window, col: u16, row: u16, cell: graph.Cell) void {
        const image = self.image orelse return;
        if (cell.edges() == 0) return;
        image.draw(win.child(.{ .x_off = col, .y_off = row, .width = 1, .height = 1 }), .{
            .scale = .fill,
            .clip_region = .{
                .x = @as(u16, cell.edges()) * tile_width,
                .y = (cell.lane % Theme.lane_count) * tile_height,
                .width = tile_width,
                .height = tile_height,
            },
        }) catch return;
    }
};

fn coverage(edges: u4, x: usize, y: usize) u8 {
    const dx = @abs(@as(i32, @intCast(x)) * 2 + 1 - tile_width);
    const dy = @abs(@as(i32, @intCast(y)) * 2 + 1 - tile_height);
    if (dx <= 1 and dy >= 7 and edges & @as(u4, if (y < tile_height / 2) 8 else 4) != 0) return 255;
    if (dy <= 1 and dx >= 7 and edges & @as(u4, if (x < tile_width / 2) 2 else 1) != 0) return 255;
    return 0;
}

test "links reach exactly the edges of the node and leave its glyph visible" {
    const middle = tile_width / 2;
    const bottom = tile_height - 1;
    const tip: graph.Cell = .{ .node = true, .down = true };
    const root: graph.Cell = .{ .node = true, .up = true };
    const fork: graph.Cell = .{ .node = true, .up = true, .down = true, .right = true };
    try std.testing.expectEqual(0, coverage(tip.edges(), middle, 0));
    try std.testing.expectEqual(255, coverage(tip.edges(), middle, bottom));
    try std.testing.expectEqual(255, coverage(root.edges(), middle, 0));
    try std.testing.expectEqual(0, coverage(root.edges(), middle, bottom));
    try std.testing.expectEqual(0, coverage(fork.edges(), middle, tile_height / 2));
    try std.testing.expectEqual(0, coverage(fork.edges(), 0, tile_height / 2));
    try std.testing.expectEqual(255, coverage(fork.edges(), tile_width - 1, tile_height / 2));
}
