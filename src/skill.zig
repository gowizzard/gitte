const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Dir = std.Io.Dir;

pub const text = @embedFile("skill");

const Agent = enum { claude, codex, gemini, opencode, copilot };

const usage =
    \\Print the skill that teaches a coding agent to work with gitte, or
    \\install it. Without AGENT it is installed for all of them. Claude Code
    \\reads ~/.claude/skills; Codex, Gemini CLI, OpenCode and GitHub Copilot
    \\read ~/.agents/skills. With --project the skill goes into the current
    \\directory instead, so that it can be committed with the project.
    \\
    \\Examples:
    \\  gitte skill
    \\  gitte skill install
    \\  gitte skill install claude
    \\  gitte skill install codex --project
    \\
    \\Usage:
    \\  gitte skill
    \\  gitte skill install [AGENT...] [options]
    \\
    \\Agents:
    \\  claude, codex, gemini, opencode, copilot
    \\
    \\Options:
    \\      --project  install into the current directory, not the home directory
    \\      --json     print the result as JSON
    \\  -h, --help     show this help
    \\
;

pub fn folder(agent: Agent) []const u8 {
    return switch (agent) {
        .claude => ".claude",
        .codex, .gemini, .opencode, .copilot => ".agents",
    };
}

pub fn run(init: std.process.Init, args: []const [:0]const u8) !void {
    const arena = init.arena.allocator();
    const io = init.io;

    var json = false;
    var project = false;
    var install = false;
    var folders: std.ArrayList([]const u8) = .empty;
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--json")) json = true;
    }
    for (args, 0..) |arg, index| {
        if (std.mem.eql(u8, arg, "--json")) continue;
        if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) return print(io, usage);
        if (std.mem.eql(u8, arg, "--project")) {
            project = true;
        } else if (index == 0 and std.mem.eql(u8, arg, "install")) {
            install = true;
        } else if (install and std.meta.stringToEnum(Agent, arg) != null) {
            try add(arena, &folders, folder(std.meta.stringToEnum(Agent, arg).?));
        } else if (install) {
            fail(arena, io, json, try std.fmt.allocPrint(arena, "{s} is not an agent, see gitte skill --help", .{arg}));
        } else {
            fail(arena, io, json, try std.fmt.allocPrint(arena, "unexpected argument {s}, see gitte skill --help", .{arg}));
        }
    }
    if (!install) {
        if (project) fail(arena, io, json, "--project belongs to gitte skill install");
        return print(io, text);
    }
    if (folders.items.len == 0) {
        try add(arena, &folders, folder(.claude));
        try add(arena, &folders, folder(.codex));
    }

    const base = if (project) "." else init.environ_map.get("HOME") orelse
        fail(arena, io, json, "HOME is not set, use --project");

    var installed: std.ArrayList([]const u8) = .empty;
    for (folders.items) |name| {
        const dir = try std.fs.path.join(arena, &.{ base, name, "skills", "gitte" });
        const path = try std.fs.path.join(arena, &.{ dir, "SKILL.md" });
        if (project) {
            var walked: []const u8 = base;
            for ([_][]const u8{ name, "skills", "gitte", "SKILL.md" }) |part| {
                walked = try std.fs.path.join(arena, &.{ walked, part });
                const stat = Dir.cwd().statFile(io, walked, .{ .follow_symlinks = false }) catch break;
                if (stat.kind == .sym_link) {
                    fail(arena, io, json, try std.fmt.allocPrint(arena, "{s} is a link, gitte does not write through links in a project", .{walked}));
                }
            }
        }
        Dir.cwd().createDirPath(io, dir) catch
            fail(arena, io, json, try std.fmt.allocPrint(arena, "could not create {s}", .{dir}));
        Dir.cwd().writeFile(io, .{ .sub_path = path, .data = text }) catch
            fail(arena, io, json, try std.fmt.allocPrint(arena, "could not write {s}", .{path}));
        try installed.append(arena, path);
    }

    if (json) {
        const body = try std.json.Stringify.valueAlloc(arena, .{ .ok = true, .installed = installed.items }, .{ .whitespace = .indent_2 });
        try print(io, body);
        return print(io, "\n");
    }
    var out: std.ArrayList(u8) = .empty;
    for (installed.items) |path| try out.print(arena, "installed {s}\n", .{path});
    try print(io, out.items);
}

fn add(arena: Allocator, folders: *std.ArrayList([]const u8), name: []const u8) !void {
    for (folders.items) |existing| {
        if (std.mem.eql(u8, existing, name)) return;
    }
    try folders.append(arena, name);
}

fn fail(arena: Allocator, io: Io, json: bool, message: []const u8) noreturn {
    if (json) {
        const body = std.json.Stringify.valueAlloc(arena, .{ .ok = false, .@"error" = message }, .{ .whitespace = .indent_2 }) catch "";
        print(io, body) catch {};
        print(io, "\n") catch {};
    } else {
        std.debug.print("gitte: {s}\n", .{message});
    }
    std.process.exit(1);
}

fn print(io: Io, bytes: []const u8) !void {
    var buffer: [4096]u8 = undefined;
    var writer: Io.File.Writer = .initStreaming(.stdout(), io, &buffer);
    try writer.interface.writeAll(bytes);
    try writer.interface.flush();
}

test "the skill names itself and its commands" {
    try std.testing.expect(std.mem.startsWith(u8, text, "---\nname: gitte\n"));
    try std.testing.expect(std.mem.find(u8, text, "gitte status --json") != null);
}

test "agents share a folder unless they read their own" {
    try std.testing.expectEqualStrings(".claude", folder(.claude));
    try std.testing.expectEqualStrings(folder(.codex), folder(.gemini));
    try std.testing.expectEqualStrings(folder(.codex), folder(.copilot));
}
