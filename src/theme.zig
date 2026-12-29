const std = @import("std");
const vaxis = @import("vaxis");
const Color = vaxis.Color;

const lane_palette = [_][3]u8{
    .{ 0x2e, 0xb8, 0xd6 },
    .{ 0x4c, 0x8d, 0xff },
    .{ 0xb0, 0x6b, 0xff },
    .{ 0xe0, 0x5a, 0xd0 },
    .{ 0xf0, 0x4f, 0x88 },
    .{ 0xf2, 0x6b, 0x3a },
    .{ 0xf2, 0xca, 0x33 },
    .{ 0x7b, 0xd9, 0x38 },
    .{ 0x2e, 0xce, 0x9d },
};

pub const Theme = struct {
    pub const lane_count: u16 = lane_palette.len;

    bg: [3]u8 = .{ 0x1c, 0x1e, 0x26 },
    dark: bool = true,
    reported: bool = false,

    accent_rgb: [3]u8 = .{ 0x2e, 0xce, 0x9d },
    warning_rgb: [3]u8 = .{ 0xf2, 0xca, 0x33 },
    positive_rgb: [3]u8 = .{ 0x7b, 0xd9, 0x38 },
    negative_rgb: [3]u8 = .{ 0xf0, 0x4f, 0x88 },

    pub fn setBackground(self: *Theme, rgb: [3]u8) void {
        self.bg = rgb;
        self.reported = true;
        const luminance = @as(u32, rgb[0]) * 299 + @as(u32, rgb[1]) * 587 + @as(u32, rgb[2]) * 114;
        self.dark = luminance < 128_000;
    }

    pub fn lane(self: *const Theme, index: u16) [3]u8 {
        const color = lane_palette[index % lane_palette.len];
        return if (self.dark) color else blend(color, .{ 0, 0, 0 }, 25);
    }

    pub fn selection(self: *const Theme, active: bool) Color {
        return self.towardContrast(if (active) 16 else 8);
    }

    pub fn surface(self: *const Theme) Color {
        return self.towardContrast(6);
    }

    pub fn line(self: *const Theme) Color {
        return self.towardContrast(18);
    }

    pub fn faint(self: *const Theme) Color {
        return self.towardContrast(40);
    }

    pub fn muted(self: *const Theme) Color {
        return self.towardContrast(62);
    }

    pub fn accent(self: *const Theme) Color {
        return self.readable(self.accent_rgb);
    }

    pub fn warning(self: *const Theme) Color {
        return self.readable(self.warning_rgb);
    }

    pub fn positive(self: *const Theme) Color {
        return self.readable(self.positive_rgb);
    }

    pub fn negative(self: *const Theme) Color {
        return self.readable(self.negative_rgb);
    }

    pub fn tint(self: *const Theme, color: [3]u8) Color {
        return .{ .rgb = blend(self.bg, color, 24) };
    }

    pub fn dimmed(self: *const Theme, color: [3]u8) Color {
        return .{ .rgb = blend(self.bg, color, 45) };
    }

    fn readable(self: *const Theme, color: [3]u8) Color {
        return .{ .rgb = if (self.dark) color else blend(color, .{ 0, 0, 0 }, 35) };
    }

    fn towardContrast(self: *const Theme, percent: u8) Color {
        const target: [3]u8 = if (self.dark) .{ 0xff, 0xff, 0xff } else .{ 0, 0, 0 };
        return .{ .rgb = blend(self.bg, target, percent) };
    }
};

pub fn blend(from: [3]u8, to: [3]u8, percent: u8) [3]u8 {
    var out: [3]u8 = undefined;
    for (&out, from, to) |*channel, a, b| {
        const mixed = (@as(u32, a) * (100 - percent) + @as(u32, b) * percent) / 100;
        channel.* = @intCast(mixed);
    }
    return out;
}

test "blend moves a color toward its target" {
    try std.testing.expectEqual([3]u8{ 0, 0, 0 }, blend(.{ 0, 0, 0 }, .{ 255, 255, 255 }, 0));
    try std.testing.expectEqual([3]u8{ 255, 255, 255 }, blend(.{ 0, 0, 0 }, .{ 255, 255, 255 }, 100));
    try std.testing.expectEqual([3]u8{ 50, 100, 125 }, blend(.{ 0, 0, 0 }, .{ 100, 200, 250 }, 50));
}

test "setBackground detects a light theme" {
    var theme: Theme = .{};
    theme.setBackground(.{ 0xfa, 0xfa, 0xfa });
    try std.testing.expect(!theme.dark);
    theme.setBackground(.{ 0x10, 0x10, 0x14 });
    try std.testing.expect(theme.dark);
}
