const std = @import("std");
const logo = @import("mascot_shapes.zig");

pub const Tone = enum { none, body, edge, accent, glint };
pub const Cell = struct { char: u8 = ' ', tone: Tone = .none };

const Matrix = [6]f32;
const subsamples = 4;
const empty_below = 0.12;
const solid_from = 0.8;
const edge_ramp = ".:~+=*";
const fill_ramp = "ox*%$@@";
const yarn_ramp = "~=+*%";
const layers = std.enums.values(logo.Layer).len;

fn multiply(m: Matrix, n: Matrix) Matrix {
    return .{
        m[0] * n[0] + m[2] * n[1],
        m[1] * n[0] + m[3] * n[1],
        m[0] * n[2] + m[2] * n[3],
        m[1] * n[2] + m[3] * n[3],
        m[0] * n[4] + m[2] * n[5] + m[4],
        m[1] * n[4] + m[3] * n[5] + m[5],
    };
}

fn rotateAbout(degrees: f32, cx: f32, cy: f32) Matrix {
    const radians = degrees * std.math.pi / 180.0;
    const cos = @cos(radians);
    const sin = @sin(radians);
    return .{ cos, sin, -sin, cos, cx - cos * cx + sin * cy, cy - sin * cx - cos * cy };
}

fn scaleAbout(factor: f32, cx: f32, cy: f32) Matrix {
    return .{ factor, 0, 0, factor, cx - factor * cx, cy - factor * cy };
}

fn pose(time: f32) [layers]Matrix {
    const bob: Matrix = .{ 1, 0, 0, 1, 0, @sin(time * 1.1) * 6 };
    const sway = rotateAbout(@sin(time * 0.7) * 1.6, 256, 420);
    const base = multiply(bob, multiply(sway, scaleAbout(0.94, 256, 263)));
    const knit = @sin(time * 2.6) * (0.55 + 0.45 * @sin(time * 0.45)) * 5;
    const center = logo.bun_center;
    var result: [layers]Matrix = undefined;
    result[@backingInt(logo.Layer.hair)] = base;
    result[@backingInt(logo.Layer.glasses)] = base;
    result[@backingInt(logo.Layer.bun)] = multiply(base, rotateAbout(@sin(time * 2.6 + 0.8) * 2.5, center[0], center[1]));
    result[@backingInt(logo.Layer.needle_left)] = multiply(base, rotateAbout(knit, center[0], center[1]));
    result[@backingInt(logo.Layer.needle_right)] = multiply(base, rotateAbout(-knit, center[0], center[1]));
    return result;
}

fn rasterize(
    arena: std.mem.Allocator,
    polygons: []const []const f32,
    matrix: Matrix,
    target: []f32,
    cols: usize,
    rows: usize,
) std.mem.Allocator.Error!void {
    const cell_width = logo.view_box / @as(f32, @floatFromInt(cols));
    const line_height = logo.view_box / @as(f32, @floatFromInt(rows * subsamples));
    const scanlines = try arena.alloc(std.ArrayList(f32), rows * subsamples);
    @memset(scanlines, .empty);
    for (polygons) |polygon| {
        const count = polygon.len / 2;
        for (0..count) |index| {
            const next = (index + 1) % count;
            const x0 = matrix[0] * polygon[index * 2] + matrix[2] * polygon[index * 2 + 1] + matrix[4];
            const y0 = matrix[1] * polygon[index * 2] + matrix[3] * polygon[index * 2 + 1] + matrix[5];
            const x1 = matrix[0] * polygon[next * 2] + matrix[2] * polygon[next * 2 + 1] + matrix[4];
            const y1 = matrix[1] * polygon[next * 2] + matrix[3] * polygon[next * 2 + 1] + matrix[5];
            const first: usize = @intFromFloat(std.math.clamp(@ceil(@min(y0, y1) / line_height - 0.5), 0, @as(f32, @floatFromInt(scanlines.len))));
            const end: usize = @intFromFloat(std.math.clamp(@ceil(@max(y0, y1) / line_height - 0.5), 0, @as(f32, @floatFromInt(scanlines.len))));
            for (first..end) |line| {
                const y = (@as(f32, @floatFromInt(line)) + 0.5) * line_height;
                try scanlines[line].append(arena, x0 + (y - y0) / (y1 - y0) * (x1 - x0));
            }
        }
    }
    for (scanlines, 0..) |*crossings, line| {
        if (crossings.items.len < 2) continue;
        std.mem.sort(f32, crossings.items, {}, std.sort.asc(f32));
        const row = line / subsamples * cols;
        var k: usize = 0;
        while (k + 1 < crossings.items.len) : (k += 2) {
            const from = @max(0, crossings.items[k] / cell_width);
            const to = @min(@as(f32, @floatFromInt(cols)), crossings.items[k + 1] / cell_width);
            var col: usize = @intFromFloat(@floor(from));
            while (@as(f32, @floatFromInt(col)) < to) : (col += 1) {
                const left: f32 = @floatFromInt(col);
                target[row + col] += (@min(to, left + 1) - @max(from, left)) / subsamples;
            }
        }
    }
}

fn hash(x: u32, y: u32, seed: u32) f32 {
    var h = x *% 374761393 +% y *% 668265263 +% seed *% 1274126177;
    h = (h ^ (h >> 13)) *% 1274126177;
    return @as(f32, @floatFromInt((h ^ (h >> 16)) >> 8)) / 16777216.0;
}

fn pick(ramp: []const u8, value: f32) u8 {
    const index: usize = @intFromFloat(std.math.clamp(@floor(value * @as(f32, @floatFromInt(ramp.len))), 0, @as(f32, @floatFromInt(ramp.len - 1))));
    return ramp[index];
}

pub fn render(arena: std.mem.Allocator, cols: usize, rows: usize, time: f32) std.mem.Allocator.Error![]Cell {
    const cells = try arena.alloc(Cell, cols * rows);
    @memset(cells, .{});
    if (cols == 0 or rows == 0) return cells;
    const matrices = pose(time);
    var coverage: [layers][]f32 = undefined;
    for (&coverage) |*layer| {
        layer.* = try arena.alloc(f32, cols * rows);
        @memset(layer.*, 0);
    }
    for (logo.shapes) |shape| {
        const index = @backingInt(shape.layer);
        try rasterize(arena, shape.polygons, matrices[index], coverage[index], cols, rows);
    }

    const scale = 100.0 / @as(f32, @floatFromInt(cols));
    const cycle = @mod(time, 6);
    const span: f32 = @floatFromInt(cols + rows * 2 + 24);
    const glint_at: f32 = if (cycle < 1.4) -12 + cycle / 1.4 * span else -1000;
    const twinkle: u32 = @intFromFloat(@floor(time * 5));

    for (0..rows) |row| {
        for (0..cols) |col| {
            const cell = row * cols + col;
            const hair = coverage[@backingInt(logo.Layer.hair)][cell];
            const bun = coverage[@backingInt(logo.Layer.bun)][cell];
            const needles = coverage[@backingInt(logo.Layer.needle_left)][cell] + coverage[@backingInt(logo.Layer.needle_right)][cell];
            const glasses = coverage[@backingInt(logo.Layer.glasses)][cell];
            const total = @min(1, hair + bun + needles + glasses);
            if (total < empty_below) continue;
            if (total < solid_from) {
                cells[cell] = .{ .char = pick(edge_ramp, (total - empty_below) / (solid_from - empty_below)), .tone = .edge };
                continue;
            }
            const x: f32 = @floatFromInt(col);
            const y: f32 = @floatFromInt(row);
            const shimmer = @abs(x + y * 2 - glint_at) < 4.5 / scale;
            const flow = 0.5 + 0.5 * @sin(x * scale * 0.17 + y * scale * 0.26 - time * 1.5 + 2 * @sin(y * scale * 0.15 + time * 0.5));
            const noise = 0.7 * flow + 0.3 * hash(@intCast(col), @intCast(row), twinkle);
            cells[cell] = if (bun >= hair and bun >= needles and bun >= glasses)
                .{ .char = pick(yarn_ramp, noise), .tone = .accent }
            else if (glasses >= hair and glasses >= needles)
                (if (shimmer) Cell{ .char = '#', .tone = .glint } else Cell{ .char = if (noise > 0.35) '@' else '$', .tone = .body })
            else if (shimmer and hair > needles)
                .{ .char = pick(fill_ramp, noise), .tone = .glint }
            else
                .{ .char = pick(fill_ramp, noise), .tone = .body };
        }
    }
    return cells;
}

test "the logo fills the middle, leaves the corners empty and moves over time" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    for ([_][2]usize{ .{ 100, 50 }, .{ 40, 20 }, .{ 20, 10 } }) |size| {
        const cols = size[0];
        const rows = size[1];
        const first = try render(arena.allocator(), cols, rows, 0);
        try std.testing.expectEqual(Tone.none, first[0].tone);
        try std.testing.expectEqual(Tone.none, first[cols * rows - 1].tone);
        var filled: usize = 0;
        var yarn: usize = 0;
        var body: usize = 0;
        for (first) |cell| {
            filled += @intFromBool(cell.tone != .none);
            yarn += @intFromBool(cell.tone == .accent);
            body += @intFromBool(cell.tone == .body);
        }
        try std.testing.expect(filled > cols * rows / 5);
        try std.testing.expect(yarn > 0 and body > yarn);
        const later = try render(arena.allocator(), cols, rows, 1.3);
        var changed: usize = 0;
        for (first, later) |a, b| changed += @intFromBool(a.char != b.char);
        try std.testing.expect(changed > 0);
    }
    try std.testing.expectEqual(0, (try render(arena.allocator(), 0, 0, 0)).len);
}
