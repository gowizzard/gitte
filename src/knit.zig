const std = @import("std");
const vaxis = @import("vaxis");
const mascot = @import("mascot.zig");
const Theme = @import("theme.zig").Theme;

const Event = union(enum) {
    key_press: vaxis.Key,
    winsize: vaxis.Winsize,
    color_report: vaxis.Cell.Color.Report,
    tick,
};

const frame_time: std.Io.Duration = .fromMilliseconds(66);
const brand: [3]u8 = .{ 0xff, 0x7a, 0x45 };

const Ticker = struct {
    io: std.Io,
    loop: *vaxis.Loop(Event),

    fn run(self: *Ticker) void {
        while (true) {
            std.Io.sleep(self.io, frame_time, .awake) catch return;
            _ = self.loop.tryPostEvent(.tick) catch {};
        }
    }
};

pub fn run(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    if (!(std.Io.File.stdout().isTty(io) catch false)) {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        return printStill(arena.allocator(), io);
    }

    var tty_buf: [4096]u8 = undefined;
    var tty = try vaxis.Tty.init(io, &tty_buf);
    defer tty.deinit();
    var vx = try vaxis.init(io, gpa, init.environ_map, .{});
    defer vx.deinit(gpa, tty.writer());
    var loop: vaxis.Loop(Event) = .init(io, &tty, &vx);
    try loop.installResizeHandler();
    defer loop.uninstallResizeHandler();
    try loop.start();
    defer loop.stop();

    try vx.enterAltScreen(tty.writer());
    try vx.queryTerminal(tty.writer(), .fromMilliseconds(500));
    try vx.queryColor(tty.writer(), .bg);

    var ticker: Ticker = .{ .io = io, .loop = &loop };
    var task = try io.concurrent(Ticker.run, .{&ticker});
    defer task.cancel(io);

    var theme: Theme = .{};
    var frame_arena: std.heap.ArenaAllocator = .init(gpa);
    defer frame_arena.deinit();
    var frame: u32 = 0;
    while (true) {
        switch (try loop.nextEvent()) {
            .key_press => break,
            .winsize => |size| try vx.resize(gpa, tty.writer(), size),
            .color_report => |report| if (report.kind == .bg) theme.setBackground(report.value),
            .tick => frame += 1,
        }
        _ = frame_arena.reset(.retain_capacity);
        try draw(frame_arena.allocator(), vx.window(), &theme, @as(f32, @floatFromInt(frame)) * 0.066);
        try vx.render(tty.writer());
    }
}

fn gridSize(width: usize, height: usize) [2]usize {
    const rows: usize = @min(height, width / 2, 50);
    return .{ rows * 2, rows };
}

fn draw(arena: std.mem.Allocator, win: vaxis.Window, theme: *const Theme, time: f32) !void {
    win.clear();
    win.hideCursor();
    const hint = "any key closes";
    const room = if (win.height > 6) win.height - 2 else win.height;
    const cols, const rows = gridSize(win.width, room);
    const cells = try mascot.render(arena, cols, rows, time);
    const left: u16 = @intCast((win.width - cols) / 2);
    const top: u16 = @intCast((room - rows) / 2);
    const accent: vaxis.Cell.Color = if (theme.dark) .{ .rgb = brand } else theme.warning();
    for (cells, 0..) |*cell, index| {
        if (cell.tone == .none) continue;
        const style: vaxis.Cell.Style = switch (cell.tone) {
            .none => unreachable,
            .body => .{},
            .edge => .{ .fg = accent, .dim = true },
            .accent => .{ .fg = accent, .bold = true },
            .glint => .{ .fg = accent },
        };
        win.writeCell(left + @as(u16, @intCast(index % cols)), top + @as(u16, @intCast(index / cols)), .{
            .char = .{ .grapheme = @as(*const [1]u8, &cell.char), .width = 1 },
            .style = style,
        });
    }
    if (room < win.height and win.width >= hint.len) {
        _ = win.printSegment(.{ .text = hint, .style = .{ .fg = theme.faint() } }, .{
            .row_offset = win.height - 1,
            .col_offset = @intCast((win.width - hint.len) / 2),
        });
    }
}

fn printStill(arena: std.mem.Allocator, io: std.Io) !void {
    const cols = 60;
    const rows = 30;
    const cells = try mascot.render(arena, cols, rows, 0);
    var out: std.ArrayList(u8) = .empty;
    for (0..rows) |row| {
        var end: usize = cols;
        while (end > 0 and cells[row * cols + end - 1].tone == .none) end -= 1;
        for (cells[row * cols ..][0..end]) |cell| try out.append(arena, cell.char);
        try out.append(arena, '\n');
    }
    var buf: [4096]u8 = undefined;
    var writer = std.Io.File.stdout().writerStreaming(io, &buf);
    try writer.interface.writeAll(out.items);
    try writer.interface.flush();
}

test "the grid keeps the logo square in cells twice as tall as wide" {
    try std.testing.expectEqual([2]usize{ 100, 50 }, gridSize(240, 70));
    try std.testing.expectEqual([2]usize{ 26, 13 }, gridSize(27, 20));
    try std.testing.expectEqual([2]usize{ 40, 20 }, gridSize(120, 20));
    try std.testing.expectEqual([2]usize{ 0, 0 }, gridSize(1, 5));
    _ = mascot;
}
