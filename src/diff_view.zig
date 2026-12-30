const std = @import("std");
const Allocator = std.mem.Allocator;
const vaxis = @import("vaxis");
const gitte = @import("gitte");
const model = gitte.diff;
const git = gitte.git;
const review = gitte.review;
const selection = gitte.selection;
const Theme = @import("theme.zig").Theme;
const ui = @import("ui.zig");

const Window = vaxis.Window;
const Style = vaxis.Style;
const Color = vaxis.Color;
const Key = vaxis.Key;

const panel_threshold = 100;

pub const DiffView = struct {
    diff: model.Diff,
    title: []const u8,
    info: ?git.Details = null,
    file: usize = 0,
    top: usize = 0,
    page: usize = 10,

    list_x: u16 = 0,
    list_y: u16 = 0,
    list_first: usize = 0,
    list_rows: u16 = 0,

    comments: []const review.Comment = &.{},
    revision: []const u8 = "",
    code_rows: [256]u32 = undefined,
    code_row_count: u16 = 0,
    code_y: u16 = 0,
    code_width: u16 = 0,
    left_out: []const selection.Entry = &.{},
    selectable: bool = false,

    pub fn pickable(self: *const DiffView) bool {
        if (!self.selectable or self.file >= self.diff.files.len) return false;
        return self.diff.files[self.file].status == .modified;
    }

    pub fn hunkAt(self: *const DiffView, col: u16, row: u16) ?usize {
        if (!self.pickable() or col >= self.code_width or row < self.code_y) return null;
        const offset = row - self.code_y;
        if (offset >= self.code_row_count) return null;
        const index = self.code_rows[offset];
        const lines = self.currentLines();
        return if (index < lines.len and lines[index].kind == .hunk) index else null;
    }

    pub fn hunkNear(self: *const DiffView) ?usize {
        if (!self.pickable()) return null;
        const lines = self.currentLines();
        if (lines.len == 0) return null;
        var index = @min(self.top, lines.len - 1) + 1;
        while (index > 0) {
            index -= 1;
            if (lines[index].kind == .hunk) return index;
        }
        for (lines, 0..) |line, position| {
            if (line.kind == .hunk) return position;
        }
        return null;
    }

    pub fn leftOut(self: *const DiffView, index: usize) bool {
        const lines = self.currentLines();
        return index < lines.len and selection.has(self.left_out, lines[index].id);
    }

    pub const Place = struct { line: u32, side: review.Side };

    pub fn place(self: *const DiffView, index: usize) ?Place {
        const lines = self.currentLines();
        if (index >= lines.len) return null;
        const line = lines[index];
        return switch (line.kind) {
            .add, .context => .{ .line = line.new orelse return null, .side = .new },
            .del => .{ .line = line.old orelse return null, .side = .old },
            else => null,
        };
    }

    pub fn lineAt(self: *const DiffView, col: u16, row: u16) ?usize {
        if (col >= self.code_width or row < self.code_y) return null;
        const offset = row - self.code_y;
        if (offset >= self.code_row_count) return null;
        const index = self.code_rows[offset];
        if (self.place(index) == null) return null;
        return index;
    }

    pub fn firstVisible(self: *const DiffView) ?usize {
        const lines = self.currentLines();
        var index = self.top;
        while (index < lines.len) : (index += 1) {
            if (self.place(index) != null) return index;
        }
        return null;
    }

    pub fn commentFor(self: *const DiffView, index: usize) ?review.Comment {
        if (self.comments.len == 0 or self.file >= self.diff.files.len) return null;
        const spot = self.place(index) orelse return null;
        return review.find(self.comments, self.revision, self.diff.files[self.file].path, spot.line, spot.side);
    }

    pub fn scroll(self: *DiffView, delta: i64) void {
        const lines = self.currentLines();
        if (lines.len == 0) return;
        const last: i64 = @intCast(lines.len - 1);
        self.top = @intCast(std.math.clamp(@as(i64, @intCast(self.top)) + delta, 0, last));
    }

    pub fn nextFile(self: *DiffView) void {
        if (self.file + 1 < self.diff.files.len) self.selectFile(self.file + 1);
    }

    pub fn previousFile(self: *DiffView) void {
        if (self.file > 0) self.selectFile(self.file - 1);
    }

    pub fn selectFile(self: *DiffView, index: usize) void {
        if (index >= self.diff.files.len) return;
        self.file = index;
        self.top = 0;
    }

    pub fn handleKey(self: *DiffView, key: Key) void {
        const page: i64 = @intCast(@max(1, self.page -| 2));
        if (key.matches('j', .{}) or key.matches(Key.down, .{})) {
            self.scroll(1);
        } else if (key.matches('k', .{}) or key.matches(Key.up, .{})) {
            self.scroll(-1);
        } else if (key.matches(Key.page_down, .{}) or key.matches(Key.space, .{}) or key.matches('d', .{ .ctrl = true })) {
            self.scroll(page);
        } else if (key.matches(Key.page_up, .{}) or key.matches('u', .{ .ctrl = true })) {
            self.scroll(-page);
        } else if (key.matches('g', .{}) or key.matches(Key.home, .{})) {
            self.top = 0;
        } else if (key.matches('G', .{}) or key.matches(Key.end, .{})) {
            self.scroll(std.math.maxInt(i32));
        } else if (key.matches(Key.tab, .{ .shift = true }) or key.matches('p', .{}) or key.matches(Key.left, .{})) {
            self.previousFile();
        } else if (key.matches(Key.tab, .{}) or key.matches('n', .{}) or key.matches(Key.right, .{})) {
            self.nextFile();
        }
    }

    pub fn handleClick(self: *DiffView, col: u16, row: u16) void {
        if (self.list_rows == 0 or col < self.list_x) return;
        if (row < self.list_y or row >= self.list_y + self.list_rows) return;
        self.selectFile(self.list_first + (row - self.list_y));
    }

    pub fn draw(self: *DiffView, win: Window, theme: *const Theme, arena: Allocator) void {
        self.list_rows = 0;
        self.code_row_count = 0;
        if (win.height < 2) return;

        const panel_width: u16 = if (win.width >= panel_threshold) std.math.clamp(win.width / 3, 36, 56) else 0;
        const code = win.child(.{ .width = win.width - panel_width });
        self.drawCode(code, theme, arena, panel_width == 0);
        if (panel_width == 0) return;
        self.drawPanel(win.child(.{ .x_off = code.width, .width = panel_width }), code.width, theme, arena);
    }

    fn currentLines(self: *const DiffView) []const model.Line {
        if (self.file >= self.diff.files.len) return &.{};
        return self.diff.files[self.file].lines;
    }

    fn drawCode(self: *DiffView, win: Window, theme: *const Theme, arena: Allocator, counter: bool) void {
        const bg = theme.surface();
        ui.fillRow(win, 0, .{ .bg = bg });
        const body = win.child(.{ .y_off = 1, .height = win.height - 1 });
        self.page = body.height;

        if (self.diff.files.len == 0) {
            _ = ui.put(win, 1, 0, win.width, self.title, .{ .bg = bg, .bold = true });
            _ = ui.put(body, 2, 1, body.width, "No changes.", .{ .fg = theme.muted() });
            return;
        }
        const file = self.diff.files[self.file];

        var right: u16 = win.width;
        const minus = std.fmt.allocPrint(arena, "−{d}", .{file.deleted}) catch return;
        right -|= win.gwidth(minus) + 1;
        _ = ui.put(win, right, 0, win.width, minus, .{ .fg = theme.negative(), .bg = bg });
        const plus = std.fmt.allocPrint(arena, "+{d}", .{file.added}) catch return;
        right -|= win.gwidth(plus) + 1;
        _ = ui.put(win, right, 0, win.width, plus, .{ .fg = theme.positive(), .bg = bg });

        var col: u16 = 1;
        if (counter and self.diff.files.len > 1) {
            const text = std.fmt.allocPrint(arena, "{d}/{d}", .{ self.file + 1, self.diff.files.len }) catch return;
            col = ui.put(win, col, 0, right, text, .{ .fg = theme.muted(), .bg = bg }) + 1;
        }
        col = ui.put(win, col, 0, right, statusIcon(file.status), .{
            .fg = statusColor(theme, file.status),
            .bg = bg,
            .bold = true,
        }) + 1;
        const room = right -| (col + 1);
        _ = ui.put(win, col, 0, room, ui.tailFit(win, file.path, room), .{ .bg = bg, .bold = true });

        if (file.lines.len == 0) {
            _ = ui.put(body, 2, 1, body.width, "No text changes in this file.", .{ .fg = theme.muted() });
            return;
        }

        var highest: u32 = 1;
        for (file.lines) |line| highest = @max(highest, @max(line.old orelse 0, line.new orelse 0));
        const digits: u16 = @max(3, countDigits(highest));
        const gutter: Gutter = if (body.width >= 72) .both else if (body.width >= 34) .single else .none;

        self.code_y = 1;
        self.code_width = win.width;
        const pick = self.pickable();
        var out = if (self.hunkNear()) |near| near <= self.top and self.leftOut(near) else false;
        var row: u16 = 0;
        var index = self.top;
        while (row < body.height and index < file.lines.len) : (index += 1) {
            const line = file.lines[index];
            if (line.kind == .hunk) out = pick and self.leftOut(index);
            const state: Pick = if (!pick) .none else if (out) .out else .in;
            var used = drawLine(body, row, line, gutter, digits, theme, arena, state);
            if (self.commentFor(index)) |comment| used += drawComment(body, row + used, comment.text, theme);
            var covered: u16 = 0;
            while (covered < used and row + covered < self.code_rows.len) : (covered += 1) {
                self.code_rows[row + covered] = @intCast(index);
            }
            row += used;
            self.code_row_count = @min(row, @as(u16, @intCast(self.code_rows.len)));
        }
    }

    fn drawPanel(self: *DiffView, win: Window, x: u16, theme: *const Theme, arena: Allocator) void {
        var y: u16 = 0;
        while (y < win.height) : (y += 1) {
            win.writeCell(0, y, .{ .char = .{ .grapheme = "│", .width = 1 }, .style = .{ .fg = theme.line() } });
        }
        const left: u16 = 2;
        const width = win.width -| 3;

        _ = ui.put(win, left, 0, width, ui.fit(arena, win, self.title, width), .{ .fg = theme.accent(), .bold = true });
        y = 2;
        if (self.info) |info| {
            const subject, _ = std.mem.cutScalar(u8, info.message, '\n') orelse .{ info.message, "" };
            const area = win.child(.{ .x_off = left, .y_off = y, .width = width, .height = @min(3, win.height -| y) });
            const end = area.print(&.{.{ .text = ui.safe(subject, .line), .style = .{ .bold = true } }}, .{ .wrap = .word });
            y += @as(u16, @min(end.row + 1, 3)) + 1;
            _ = ui.put(win, left, y, width, info.author, .{});
            _ = ui.put(win, left, y + 1, width, info.date, .{ .fg = theme.muted() });
            y += 3;
        }
        if (y >= win.height) return;

        const noun: []const u8 = if (self.diff.files.len == 1) "file changed" else "files changed";
        const summary = std.fmt.allocPrint(arena, "{d} {s}", .{ self.diff.files.len, noun }) catch return;
        var col = ui.put(win, left, y, width, summary, .{ .fg = theme.faint(), .bold = true });
        const plus = std.fmt.allocPrint(arena, "+{d}", .{self.diff.added}) catch return;
        col = ui.put(win, col + 2, y, width, plus, .{ .fg = theme.positive() });
        const minus = std.fmt.allocPrint(arena, "−{d}", .{self.diff.deleted}) catch return;
        _ = ui.put(win, col + 1, y, width, minus, .{ .fg = theme.negative() });
        y += 2;
        if (y >= win.height) return;

        const rows = win.height - y;
        var first: usize = 0;
        if (self.file >= rows) first = self.file + 1 - rows;
        self.list_x = x + 1;
        self.list_y = y;
        self.list_first = first;

        var shown: u16 = 0;
        while (shown < rows and first + shown < self.diff.files.len) : (shown += 1) {
            const index = first + shown;
            const file = self.diff.files[index];
            const selected = index == self.file;
            const bg: Color = if (selected) theme.selection(true) else .default;
            if (selected) win.child(.{ .x_off = 1, .y_off = y + shown, .height = 1 }).fill(.{ .style = .{ .bg = bg } });
            _ = ui.put(win, left, y + shown, width, statusIcon(file.status), .{
                .fg = statusColor(theme, file.status),
                .bg = bg,
                .bold = true,
            });
            const room = width -| 2;
            _ = ui.put(win, left + 2, y + shown, room, ui.tailFit(win, file.path, room), .{ .bg = bg, .bold = selected });
        }
        self.list_rows = shown;
    }
};

const Gutter = enum { none, single, both };
const Pick = enum { none, in, out };

fn drawLine(
    win: Window,
    row: u16,
    line: model.Line,
    gutter: Gutter,
    digits: u16,
    theme: *const Theme,
    arena: Allocator,
    pick: Pick,
) u16 {
    const gutter_width: u16 = switch (gutter) {
        .none => 0,
        .single => digits + 1,
        .both => digits * 2 + 2,
    };
    const text_x = gutter_width + 2;
    if (text_x + 4 > win.width) return 1;

    if (line.kind == .hunk or line.kind == .note) {
        const label = if (line.kind == .hunk)
            std.fmt.allocPrint(arena, "··· {s}", .{line.text}) catch line.text
        else
            line.text;
        const room = win.width - gutter_width - 1;
        if (line.kind == .hunk and pick != .none) {
            _ = ui.put(win, 1, row, 2, if (pick == .out) "○" else "✓", .{
                .fg = if (pick == .out) theme.faint() else theme.positive(),
            });
            const words = if (pick == .out)
                std.fmt.allocPrint(arena, "left out  {s}", .{line.text}) catch line.text
            else
                label;
            const start: u16 = @max(gutter_width + 1, 3);
            _ = ui.put(win, start, row, win.width -| (start + 1), ui.fit(arena, win, words, win.width -| (start + 1)), .{
                .fg = theme.faint(),
                .italic = true,
            });
            return 1;
        }
        _ = ui.put(win, gutter_width + 1, row, room, ui.fit(arena, win, label, room), .{
            .fg = theme.faint(),
            .italic = line.kind == .hunk,
        });
        return 1;
    }

    const bg: Color = if (pick == .out) .default else switch (line.kind) {
        .add => theme.tint(theme.positive_rgb),
        .del => theme.tint(theme.negative_rgb),
        else => .default,
    };
    const fg: Color = if (pick == .out) theme.faint() else switch (line.kind) {
        .add => theme.positive(),
        .del => theme.negative(),
        else => .default,
    };
    const marker: []const u8 = switch (line.kind) {
        .add => "+",
        .del => "−",
        else => " ",
    };

    const width = win.width - text_x;
    const text_style: Style = .{ .fg = fg, .bg = bg };
    var rest = line.text;
    var used: u16 = 0;
    while (used == 0 or rest.len > 0) : (used += 1) {
        if (row + used >= win.height) break;
        if (line.kind != .context) ui.fillRow(win, row + used, .{ .bg = bg });
        const len = ui.wrapEnd(win, rest, width);
        _ = ui.put(win, text_x, row + used, width, rest[0..len], text_style);
        rest = rest[len..];
    }

    const number_style: Style = .{ .fg = theme.faint(), .bg = bg };
    switch (gutter) {
        .none => {},
        .single => putNumber(win, 0, row, digits, line.new orelse line.old, number_style, arena),
        .both => {
            putNumber(win, 0, row, digits, line.old, number_style, arena);
            putNumber(win, digits + 1, row, digits, line.new, number_style, arena);
        },
    }
    _ = ui.put(win, gutter_width, row, 1, marker, .{ .fg = fg, .bg = bg, .bold = true });
    return @max(used, 1);
}

fn drawComment(win: Window, row: u16, text: []const u8, theme: *const Theme) u16 {
    if (win.width < 12) return 0;
    const bg = theme.selection(false);
    const width = win.width - 6;
    var rest = text;
    var used: u16 = 0;
    while (rest.len > 0 and row + used < win.height) : (used += 1) {
        ui.fillRow(win, row + used, .{ .bg = bg });
        _ = ui.put(win, 2, row + used, 2, if (used == 0) "╰" else " ", .{ .fg = theme.accent(), .bg = bg, .bold = true });
        const len = ui.wrapEnd(win, rest, width);
        if (len == 0) break;
        _ = ui.put(win, 4, row + used, width, rest[0..len], .{ .fg = theme.accent(), .bg = bg });
        rest = rest[len..];
    }
    return used;
}

fn putNumber(win: Window, col: u16, row: u16, digits: u16, number: ?u32, style: Style, arena: Allocator) void {
    const value = number orelse return;
    const text = std.fmt.allocPrint(arena, "{d}", .{value}) catch return;
    const width: u16 = @intCast(@min(text.len, digits));
    _ = ui.put(win, col + digits - width, row, width, text, style);
}

fn countDigits(value: u32) u16 {
    var digits: u16 = 1;
    var rest = value / 10;
    while (rest > 0) : (rest /= 10) digits += 1;
    return digits;
}

fn statusIcon(status: model.Status) []const u8 {
    return switch (status) {
        .modified => "~",
        .added => "+",
        .deleted => "−",
        .renamed => "→",
    };
}

fn statusColor(theme: *const Theme, status: model.Status) Color {
    return switch (status) {
        .modified => theme.warning(),
        .added => theme.positive(),
        .deleted => theme.negative(),
        .renamed => theme.accent(),
    };
}

test "countDigits" {
    try std.testing.expectEqual(1, countDigits(0));
    try std.testing.expectEqual(1, countDigits(9));
    try std.testing.expectEqual(3, countDigits(120));
}
