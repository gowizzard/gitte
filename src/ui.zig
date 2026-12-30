const std = @import("std");
const Allocator = std.mem.Allocator;
const vaxis = @import("vaxis");
const Window = vaxis.Window;
const Style = vaxis.Style;
const text_rules = @import("gitte").text;

pub var scratch: ?Allocator = null;

const cluster_limit = 64;

pub fn safe(text: []const u8, mode: text_rules.Mode) []const u8 {
    if (text_rules.isClean(text, mode) and !hasWideCluster(text)) return text;
    const arena = scratch orelse return "?";
    const cleaned = text_rules.clean(arena, text, mode) catch return "?";
    if (!hasWideCluster(cleaned)) return cleaned;
    var out: std.ArrayList(u8) = .empty;
    var clusters = vaxis.unicode.graphemeIterator(cleaned);
    while (clusters.next()) |cluster| {
        const bytes = cluster.bytes(cleaned);
        out.appendSlice(arena, if (bytes.len > cluster_limit) "\u{FFFD}" else bytes) catch return "?";
    }
    return out.items;
}

fn hasWideCluster(text: []const u8) bool {
    if (text.len <= cluster_limit) return false;
    var clusters = vaxis.unicode.graphemeIterator(text);
    while (clusters.next()) |cluster| {
        if (cluster.len > cluster_limit) return true;
    }
    return false;
}

pub fn put(win: Window, col: u16, row: u16, width: u16, text: []const u8, style: Style) u16 {
    if (width == 0 or col >= win.width or row >= win.height) return col;
    const area = win.child(.{
        .x_off = col,
        .y_off = row,
        .width = @min(width, win.width - col),
        .height = 1,
    });
    const result = area.print(&.{.{ .text = safe(text, .line), .style = style }}, .{ .wrap = .none });
    return col + result.col;
}

pub fn fit(arena: Allocator, win: Window, raw: []const u8, width: u16) []const u8 {
    if (width == 0) return "";
    const previous = scratch;
    scratch = arena;
    defer scratch = previous;
    const text = safe(raw, .line);
    if (win.gwidth(text) <= width) return text;
    var used: u16 = 0;
    var end: usize = 0;
    while (end < text.len) {
        const slice = text[end..][0..text_rules.step(text[end..])];
        const next = used + win.gwidth(slice);
        if (next + 1 > width) break;
        used = next;
        end += slice.len;
    }
    return std.fmt.allocPrint(arena, "{s}…", .{text[0..end]}) catch text[0..end];
}

pub fn wrapEnd(win: Window, text: []const u8, width: u16) usize {
    var used: u16 = 0;
    var end: usize = 0;
    var soft: usize = 0;
    while (end < text.len) {
        const slice = text[end..][0..text_rules.step(text[end..])];
        const next = used + win.gwidth(slice);
        if (next > width and end > 0) {
            const at_space = slice.len == 1 and slice[0] == ' ';
            if (at_space) return end + 1;
            return if (soft * 2 >= end) soft else end;
        }
        used = next;
        end += slice.len;
        if (slice.len == 1 and slice[0] == ' ') soft = end;
    }
    return text.len;
}

pub fn tailFit(win: Window, path: []const u8, width: u16) []const u8 {
    var text = path;
    while (win.gwidth(text) > width) {
        _, const rest = std.mem.cutScalar(u8, text, '/') orelse return text;
        text = rest;
    }
    return text;
}

pub fn fillRow(win: Window, row: u16, style: Style) void {
    if (row >= win.height) return;
    win.child(.{ .y_off = row, .height = 1 }).fill(.{ .style = style });
}
