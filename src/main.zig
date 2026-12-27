const std = @import("std");
const vaxis = @import("vaxis");
const gitte = @import("gitte");
const app_module = @import("app.zig");
const App = app_module.App;
const Rex = @import("rex.zig").Rex;
const cli = @import("cli.zig");
const skill = @import("skill.zig");

pub const panic = vaxis.Panic;

const version = @import("build_options").version;
const show_label = "gitte show: ";

const usage =
    \\A simple Git client for the terminal.
    \\
    \\Usage:
    \\  gitte [PATH]
    \\  gitte COMMAND [options]
    \\
    \\Interface:
    \\  gitte [PATH]   browse the commit graph, review changes, commit, push and pull
    \\  show           show changes to a person; inside Rex they open in a floating pane
    \\
    \\Read:
    \\  status         print the branch, its distance to the remote and the changes
    \\  log            print the newest commits
    \\  branches       print worktrees and branches
    \\  diff           print changes as a patch
    \\  remote         print the pipeline and the merge or pull request of the branch
    \\  review         print the comments a person left on a diff, or clear them
    \\
    \\Write:
    \\  commit         commit all uncommitted changes
    \\  push           push the current branch
    \\  pull           pull the current branch
    \\  fetch          ask the remotes for new commits
    \\  switch         switch to a branch or create one
    \\  merge          merge a branch into the current one
    \\  delete         delete a local branch
    \\  stash          set changes aside or bring them back
    \\  discard        throw away the changes of files
    \\  abort          abort a merge that stopped at conflicts
    \\  revert         undo a commit with a new commit
    \\  worktree       open a branch in a second folder, or remove that folder
    \\
    \\Control an open gitte:
    \\  reload         load the data again
    \\  select         select a commit
    \\
    \\Agents:
    \\  skill          print the skill for coding agents, or install it
    \\
    \\Every command takes -C PATH, --json and --help. With --json a failed
    \\command prints {"ok": false, "error": "..."} and exits with status 1.
    \\
    \\Options:
    \\  -h, --help     show this help
    \\  -v, --version  show the version
    \\
;

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const rest = args[1..];
    if (rest.len > 0 and std.mem.eql(u8, rest[0], "show")) return show(init, rest[1..]);
    if (rest.len > 0 and std.mem.eql(u8, rest[0], "skill")) return skill.run(init, rest[1..]);
    if (rest.len > 0) {
        if (cli.find(rest[0])) |command| return cli.run(init, command, rest[1..]);
    }

    var path: []const u8 = ".";
    for (rest) |arg| {
        if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            return print(init.io, usage);
        } else if (std.mem.eql(u8, arg, "-v") or std.mem.eql(u8, arg, "--version")) {
            return print(init.io, "gitte " ++ version ++ "\n");
        } else {
            path = arg;
        }
    }
    try runApp(init, path, .browse);
}

fn runApp(init: std.process.Init, path: []const u8, start: app_module.Start) !void {
    var app = App.init(init.gpa, init.io, init.environ_map, path, start) catch |err| switch (err) {
        error.NotARepository => fail("{s} is not inside a Git repository", .{path}),
        else => |e| return e,
    };
    defer app.deinit();
    try app.run();
}

const show_usage =
    \\Show changes to a person. Without REVISION these are the uncommitted
    \\changes, including new files. Inside Rex they open in a floating pane
    \\and the command returns at once; another call replaces that pane.
    \\Outside Rex they are shown in this terminal, or printed as a patch
    \\when the output is redirected.
    \\
    \\Examples:
    \\  gitte show
    \\  gitte show HEAD~1
    \\  gitte show main..feature
    \\  gitte show src/cart.ts
    \\  gitte show HEAD~1 cart.ts docs
    \\
    \\With PATH only the changes to these files are shown. PATH is a file or
    \\a folder, relative to the root of the repository, or just the end of a
    \\path such as the file name. Put -- before PATH when a file is named like
    \\a branch.
    \\
    \\Usage:
    \\  gitte show [REVISION] [PATH...] [options]
    \\
    \\Options:
    \\      --here     show the changes in this terminal, also inside Rex
    \\      --file N   start at the file with this number, counted from 0
    \\  -C PATH        use the repository at PATH
    \\  -h, --help     show this help
    \\
;

fn show(init: std.process.Init, args: []const [:0]const u8) !void {
    const arena = init.arena.allocator();
    var path: []const u8 = ".";
    var target: ?[]const u8 = null;
    var here = false;
    var file: usize = 0;
    var only_paths = false;
    var words: std.ArrayList([]const u8) = .empty;
    var given: std.ArrayList([]const u8) = .empty;
    var index: usize = 0;
    while (index < args.len) : (index += 1) {
        const arg: []const u8 = args[index];
        if (only_paths) {
            try given.append(arena, arg);
        } else if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            return print(init.io, show_usage);
        } else if (std.mem.eql(u8, arg, "-C")) {
            index += 1;
            if (index >= args.len) fail("-C needs a path", .{});
            path = args[index];
        } else if (std.mem.eql(u8, arg, "--here")) {
            here = true;
        } else if (std.mem.eql(u8, arg, "--file")) {
            index += 1;
            if (index >= args.len) fail("--file needs a number", .{});
            file = std.fmt.parseInt(usize, args[index], 10) catch fail("--file needs a number", .{});
        } else if (std.mem.eql(u8, arg, "--")) {
            only_paths = true;
        } else if (arg.len > 0 and arg[0] == '-') {
            fail("unexpected argument {s}, see gitte show --help", .{arg});
        } else {
            try words.append(arena, arg);
        }
    }

    const repo = gitte.git.Repo.open(arena, init.io, path) catch |err| switch (err) {
        error.NotARepository => fail("{s} is not inside a Git repository", .{path}),
        else => |e| return e,
    };
    if (words.items.len > 0 and try repo.isRevision(arena, words.items[0])) {
        target = words.items[0];
        try given.insertSlice(arena, 0, words.items[1..]);
    } else {
        try given.insertSlice(arena, 0, words.items);
    }
    if (target == null and given.items.len == 0 and !try repo.hasChanges(arena)) {
        return print(init.io, "gitte: no uncommitted changes\n");
    }

    var only: std.ArrayList([]const u8) = .empty;
    if (given.items.len > 0) {
        const all = try gitte.diff.parse(arena, try repo.patch(arena, target, &.{}));
        for (all.files) |changed| {
            if (gitte.git.matchesAny(changed.path, given.items)) try only.append(arena, changed.path);
        }
        if (only.items.len == 0) {
            if (given.items.len == 1 and target == null and words.items.len == 1) {
                fail("{s} is neither a revision nor a file with changes", .{given.items[0]});
            }
            if (target) |revision| fail("{s} has no changes to {s}", .{ revision, given.items[0] });
            fail("there are no uncommitted changes to {s}", .{given.items[0]});
        }
    }

    var rex: Rex = .init(init.io, init.environ_map);
    if (rex.available() and !here) {
        const exe = try std.process.executablePathAlloc(init.io, arena);
        var command: std.ArrayList([]const u8) = .empty;
        try command.appendSlice(arena, &.{ exe, "show", "--here" });
        if (target) |revision| try command.append(arena, revision);
        if (only.items.len > 0) {
            try command.append(arena, "--");
            try command.appendSlice(arena, only.items);
        }

        const subject: []const u8 = if (only.items.len == 1) std.fs.path.basename(only.items[0]) else target orelse "uncommitted changes";
        const label = try std.fmt.allocPrint(arena, show_label ++ "{s}", .{subject});
        rex.closeLabeled(arena, show_label);
        rex.open(arena, .float, repo.root, label, command.items) catch fail("rex could not open the floating pane", .{});
        return print(init.io, "gitte: opened the changes in a floating pane\n");
    }

    const interactive = std.Io.File.stdout().isTty(init.io) catch false;
    if (interactive) return runApp(init, repo.root, .{ .diff = .{ .target = target, .file = file, .only = only.items } });
    return print(init.io, try repo.patch(arena, target, only.items));
}

fn fail(comptime fmt: []const u8, args: anytype) noreturn {
    std.debug.print("gitte: " ++ fmt ++ "\n", args);
    std.process.exit(1);
}

fn print(io: std.Io, text: []const u8) !void {
    var buffer: [4096]u8 = undefined;
    var writer: std.Io.File.Writer = .initStreaming(.stdout(), io, &buffer);
    try writer.interface.writeAll(text);
    try writer.interface.flush();
}

test {
    _ = @import("cli.zig");
    _ = @import("skill.zig");
    _ = @import("control.zig");
    _ = @import("rex.zig");
    _ = @import("theme.zig");
    _ = @import("ui.zig");
    _ = @import("diff_view.zig");
}
