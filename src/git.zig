const std = @import("std");
const text_rules = @import("text.zig");
const conflict = @import("conflict.zig");
const diff = @import("diff.zig");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const field_sep = "\x1f";

pub const log_format = "--format=%H%x00%P%x00%an%x00%ar%x00%aI%x00%D%x00%s%x00";
pub const show_format = "--format=%an%x00%ae%x00%ad%x00%B%x00";

pub const Error = error{ GitFailed, NotARepository, NoSuchFolder, GitMissing } || Allocator.Error || std.process.RunError;

pub const Commit = struct {
    hash: []const u8,
    parents: []const []const u8,
    author: []const u8,
    age: []const u8,
    date: []const u8 = "",
    refs: []const Ref,
    subject: []const u8,
    kind: Kind = .commit,

    pub const Kind = enum { commit, stash, changes };

    pub fn short(self: Commit) []const u8 {
        return self.hash[0..@min(self.hash.len, 7)];
    }
};

pub const Ref = struct {
    kind: Kind,
    name: []const u8,
    head: bool = false,

    pub const Kind = enum { head, local, remote, tag, stash };
};

pub const Worktree = struct {
    path: []const u8,
    head: []const u8 = "",
    branch: ?[]const u8 = null,
    bare: bool = false,
    status: Status = .{},

    pub fn name(self: Worktree) []const u8 {
        return std.fs.path.basename(self.path);
    }
};

pub const Status = struct {
    changes: u32 = 0,
    ahead: u32 = 0,
    behind: u32 = 0,
    upstream: bool = false,
};

pub const Branch = struct {
    name: []const u8,
    hash: []const u8,
    current: bool = false,
    ahead: u32 = 0,
    behind: u32 = 0,
    upstream: []const u8 = "",
};

const stash_refs = [_]Ref{.{ .kind = .stash, .name = "stash" }};

pub const FileChange = struct {
    added: ?u32,
    deleted: ?u32,
    path: []const u8,
};

pub const Details = struct {
    author: []const u8,
    email: []const u8,
    date: []const u8,
    message: []const u8,
    files: []const FileChange,
};

pub const Merge = struct {
    active: bool = false,
    conflicts: []const []const u8 = &.{},
};

pub const diverged = "both sides changed, this needs a merge";
pub const invalid_name = "that is not a valid branch name";
pub const no_stash = "that stash no longer exists";
pub const no_commit = "that is not a commit in this repository";
pub const merge_revert = "a merge cannot be undone here, undo its commits one by one";
pub const nothing_to_undo = "this branch does not contain the changes of that commit, there is nothing to undo";
pub const folder_exists = "that folder already exists";
pub const merge_first = "finish or abort the merge first";
pub const own_folder = "you are in this folder, it cannot be removed";

pub const merge_pick = "a merge cannot be copied here, copy its commits one by one";
pub const pick_conflict = "that commit does not fit here without conflicts, nothing was changed";
pub const pick_empty = "this branch already has the changes of that commit";
pub const invalid_tag = "that is not a valid tag name";
pub const tag_exists = "a tag with that name already exists";
pub const no_tag = "there is no tag with that name";
pub const not_behind = "that commit is not behind the current one, there is nothing to go back to";
pub const pushed_commits = "some of the commits after it are already pushed, undo them one by one instead";
pub const not_in_conflict = "that file is not in conflict";
pub const lines_changed = "the lines you left out have changed, look at them again";
const plain_folders = "merge.directoryRenames=false";
pub const half_settled = "this file was edited by hand since the conflict, finish it by hand";
pub const tag_holds = "only this tag still holds its commits, make a branch there first";
pub const staged_apart = "some staged changes differ from the files, commit or unstage them first";
pub const untracked_in_the_way = "a new file here would be replaced, move it away or commit it first";
pub const wrong_side = "during a rebase the sides are swapped, settle this file by hand";
pub const no_lines = "this file cannot be settled line by line here, settle it by hand";
pub const removed_file = "removed";
pub const outside_repository = "that file is not part of this repository";

pub const Tag = struct {
    name: []const u8,
    hash: []const u8,
};

pub const Lost = struct {
    hash: []const u8,
    subject: []const u8,
    age: []const u8,
    how: []const u8,
};

pub const Blame = struct {
    line: u32 = 0,
    hash: []const u8 = "",
    author: []const u8 = "",
    time: i64 = 0,
    subject: []const u8 = "",

    pub fn committed(self: Blame) bool {
        return std.mem.findNone(u8, self.hash, "0") != null;
    }
};

pub const Outcome = struct {
    ok: bool,
    text: []const u8,
};

pub const Repo = struct {
    io: Io,
    root: []const u8,
    env: ?*const std.process.Environ.Map = null,
    config: ?[]const u8 = null,
    remote_heads: ?[]const u8 = null,
    git_dir: ?[]const u8 = null,
    home: ?[]const u8 = null,

    pub fn commitAll(self: Repo, arena: Allocator, message: []const u8) Error!Outcome {
        const kept = self.keepIndex(arena);
        const staged = try self.act(arena, &.{ "git", "add", "-A" });
        if (!staged.ok) return self.settle(kept, staged);
        return self.settle(kept, try self.act(arena, &.{ "git", "commit", "-m", message }));
    }

    const KeptIndex = struct { index: []const u8, copy: []const u8, mtime: Io.Timestamp };

    fn keepIndex(self: Repo, arena: Allocator) ?KeptIndex {
        const out = self.read(arena, &.{ "git", "rev-parse", "--path-format=absolute", "--git-path", "index" }) catch return null;
        const index = std.mem.trim(u8, out, "\r\n");
        if (index.len == 0) return null;
        const stat = std.Io.Dir.cwd().statFile(self.io, index, .{}) catch return null;
        const copy = std.fmt.allocPrint(arena, "{s}.gitte", .{index}) catch return null;
        std.Io.Dir.copyFileAbsolute(index, copy, self.io, .{}) catch return null;
        return .{ .index = index, .copy = copy, .mtime = stat.mtime };
    }

    fn settle(self: Repo, kept: ?KeptIndex, outcome: Outcome) Outcome {
        const saved = kept orelse return outcome;
        const cwd = std.Io.Dir.cwd();
        if (outcome.ok) {
            cwd.deleteFile(self.io, saved.copy) catch {};
            return outcome;
        }
        var lock_buf: [std.fs.max_path_bytes]u8 = undefined;
        const lock = std.fmt.bufPrint(&lock_buf, "{s}.lock", .{saved.index}) catch return outcome;
        const taken = if (cwd.access(self.io, lock, .{})) true else |_| false;
        if (taken) {
            cwd.deleteFile(self.io, saved.copy) catch {};
            return outcome;
        }
        cwd.setTimestamps(self.io, saved.copy, .{ .modify_timestamp = .{ .new = saved.mtime } }) catch {};
        std.Io.Dir.renameAbsolute(saved.copy, lock, self.io) catch return outcome;
        std.Io.Dir.renameAbsolute(lock, saved.index, self.io) catch {};
        return outcome;
    }

    pub fn mergedPaths(self: Repo, arena: Allocator) Error![]const []const u8 {
        const out = self.read(arena, &.{ "git", "diff", "--cached", "--name-only", "--no-renames", "-z", "HEAD", "--" }) catch return &.{};
        var paths: std.ArrayList([]const u8) = .empty;
        var names = std.mem.tokenizeScalar(u8, out, 0);
        while (names.next()) |name| try paths.append(arena, name);
        return paths.items;
    }

    pub fn commitMerge(self: Repo, arena: Allocator, message: []const u8, left_out: []const []const u8) Error!Outcome {
        const merged = try self.mergedPaths(arena);
        const all = try self.changes(arena);
        var paths: std.ArrayList([]const u8) = .empty;
        for (all.files) |file| {
            const kept_out = for (left_out) |path| {
                if (std.mem.eql(u8, path, file.path)) break true;
            } else false;
            const brought = for (merged) |path| {
                if (std.mem.eql(u8, path, file.path)) break true;
            } else false;
            if (!kept_out or brought) try paths.append(arena, file.path);
        }
        const kept = self.keepIndex(arena);
        const staged = try self.stage(arena, paths.items);
        if (staged.failed) |outcome| return self.settle(kept, outcome);
        return self.settle(kept, try self.act(arena, &.{ "git", "commit", "-m", message }));
    }

    fn stage(self: Repo, arena: Allocator, paths: []const []const u8) Error!Staged {
        var specs: std.ArrayList([]const u8) = .empty;
        var add: std.ArrayList([]const u8) = .empty;
        try add.appendSlice(arena, &.{ "git", "add", "-A", "--" });
        for (paths) |path| {
            const spec = try std.fmt.allocPrint(arena, ":(top,literal){s}", .{path});
            try specs.append(arena, spec);
            const known = self.read(arena, &.{ "git", "ls-files", "--cached", "--others", "--", spec }) catch "";
            if (std.mem.trim(u8, known, "\r\n ").len > 0) try add.append(arena, spec);
        }
        if (add.items.len > 4) {
            const staged = try self.act(arena, add.items);
            if (!staged.ok) return .{ .specs = specs.items, .failed = staged };
        }
        return .{ .specs = specs.items };
    }

    pub fn commitPaths(self: Repo, arena: Allocator, message: []const u8, paths: []const []const u8) Error!Outcome {
        const kept = self.keepIndex(arena);
        const staged = try self.stage(arena, paths);
        if (staged.failed) |outcome| return self.settle(kept, outcome);

        var commit: std.ArrayList([]const u8) = .empty;
        try commit.appendSlice(arena, &.{ "git", "commit", "-m", message, "--" });
        try commit.appendSlice(arena, staged.specs);
        return self.settle(kept, try self.act(arena, commit.items));
    }

    pub fn pushRemote(self: Repo, arena: Allocator, branch: []const u8) Error!?[]const u8 {
        const keys = [_][]const u8{
            try std.fmt.allocPrint(arena, "branch.{s}.pushRemote", .{branch}),
            "remote.pushDefault",
            try std.fmt.allocPrint(arena, "branch.{s}.remote", .{branch}),
        };
        for (keys) |key| {
            const name = try self.setting(arena, key) orelse continue;
            if (!std.mem.eql(u8, name, ".")) return name;
        }
        const remotes = self.read(arena, &.{ "git", "remote" }) catch |err| switch (err) {
            error.GitFailed => "",
            else => |e| return e,
        };
        return chooseRemote(remotes);
    }

    pub fn push(self: Repo, arena: Allocator, branch: []const u8, upstream: bool) Error!Outcome {
        const remotes = self.read(arena, &.{ "git", "remote" }) catch |err| switch (err) {
            error.GitFailed => "",
            else => |e| return e,
        };
        if (std.mem.trim(u8, remotes, "\r\n ").len == 0) return .{ .ok = false, .text = "no remote to push to" };
        const remote = try self.pushRemote(arena, branch) orelse return .{ .ok = false, .text = several_remotes };
        const ref = try std.fmt.allocPrint(arena, "refs/heads/{s}", .{branch});
        const merge_key = try std.fmt.allocPrint(arena, "branch.{s}.merge", .{branch});
        const tracked = try self.setting(arena, merge_key) orelse "";
        const tip = try self.commitOf(arena, ref) orelse return .{ .ok = false, .text = no_commit };
        const spec = try std.fmt.allocPrint(arena, "{s}:{s}", .{ tip, ref });
        const pushed = try self.act(arena, &.{ "git", "push", remote, spec });
        if (!pushed.ok or (upstream and std.mem.eql(u8, tracked, ref))) return pushed;
        const remote_key = try std.fmt.allocPrint(arena, "branch.{s}.remote", .{branch});
        _ = try self.act(arena, &.{ "git", "config", "--local", remote_key, remote });
        _ = try self.act(arena, &.{ "git", "config", "--local", merge_key, ref });
        return pushed;
    }

    pub fn pull(self: Repo, arena: Allocator) Error!Outcome {
        return self.takeUpstream(arena, false);
    }

    pub fn pullMerge(self: Repo, arena: Allocator) Error!Outcome {
        return self.takeUpstream(arena, true);
    }

    fn takeUpstream(self: Repo, arena: Allocator, merge: bool) Error!Outcome {
        const named = self.read(arena, &.{ "git", "rev-parse", "--abbrev-ref", "@{upstream}" }) catch |err| switch (err) {
            error.GitFailed => return .{ .ok = false, .text = "nothing to pull yet, push first" },
            else => |e| return e,
        };
        const upstream = std.mem.trim(u8, named, "\r\n ");
        const current = std.mem.trim(u8, self.read(arena, &.{ "git", "symbolic-ref", "--short", "HEAD" }) catch "", "\r\n ");
        const remote = try self.setting(arena, try std.fmt.allocPrint(arena, "branch.{s}.remote", .{current})) orelse ".";
        if (!std.mem.eql(u8, remote, ".")) {
            const fetched = try self.act(arena, &.{ "git", "fetch", "--no-write-fetch-head", "--quiet", "--end-of-options", remote });
            if (!fetched.ok) return fetched;
        }
        const resolved = self.read(arena, &.{ "git", "rev-parse", "--verify", "--quiet", "@{upstream}^{commit}" }) catch |err| switch (err) {
            error.GitFailed => return .{ .ok = false, .text = "nothing to pull yet, push first" },
            else => |e| return e,
        };
        const target = std.mem.trim(u8, resolved, "\r\n ");
        if (try self.ignoredInTheWay(arena, target)) |refusal| return refusal;
        if (!merge) return self.act(arena, &.{ "git", "merge", "--ff-only", target });
        const message = try std.fmt.allocPrint(arena, "Merge remote-tracking branch '{s}'", .{upstream});
        return self.act(arena, &.{ "git", "-c", plain_folders, "merge", "--no-edit", "-m", message, target });
    }

    fn ignoredInTheWay(self: Repo, arena: Allocator, target: []const u8) Error!?Outcome {
        const range = try std.fmt.allocPrint(arena, "HEAD...{s}", .{target});
        const touched = self.read(arena, &.{
            "git", "diff", "--name-only", "--no-renames", "-z", "--end-of-options", range, "--",
        }) catch return null;
        return self.refuseIgnored(arena, touched);
    }

    fn refuseIgnored(self: Repo, arena: Allocator, incoming: []const u8) Error!?Outcome {
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(arena, &.{ "git", "ls-files", "--others", "--ignored", "--exclude-standard", "-z", "--" });
        const fixed = argv.items.len;
        var seen: Folders = .empty;
        var names = std.mem.tokenizeScalar(u8, incoming, 0);
        while (true) {
            const next = names.next();
            if (next) |name| {
                var parts = std.mem.splitScalar(u8, name, '/');
                var real: []const u8 = "";
                while (parts.next()) |part| {
                    const folder = try std.fs.path.join(arena, &.{ self.root, real });
                    const full = try std.fs.path.join(arena, &.{ folder, part });
                    const stat = std.Io.Dir.cwd().statFile(self.io, full, .{ .follow_symlinks = false }) catch break;
                    const found = self.namesOnDisk(arena, &seen, folder, part, stat.inode) orelse
                        return .{ .ok = false, .text = "the ignored files could not be checked, nothing was changed" };
                    if (parts.peek() != null and stat.kind == .directory) {
                        real = try std.fs.path.join(arena, &.{ real, found[0] });
                        continue;
                    }
                    for (found) |entry| {
                        try argv.append(arena, try std.fmt.allocPrint(arena, ":(top,literal){s}", .{try std.fs.path.join(arena, &.{ real, entry })}));
                    }
                    break;
                }
            }
            const full_batch = argv.items.len - fixed >= 500;
            if (next != null and !full_batch) continue;
            if (argv.items.len > fixed) {
                const listed = self.read(arena, argv.items) catch
                    return .{ .ok = false, .text = "the ignored files could not be checked, nothing was changed" };
                var ignored = std.mem.tokenizeScalar(u8, listed, 0);
                if (ignored.next()) |first| return .{ .ok = false, .text = try std.fmt.allocPrint(
                    arena,
                    "{s} is an ignored file here and would be replaced, move it away first",
                    .{first},
                ) };
                argv.shrinkRetainingCapacity(fixed);
            }
            if (next == null) return null;
        }
    }

    const Folder = struct {
        names: std.StringArrayHashMapUnmanaged(void) = .empty,
        inodes: ?[]const ?std.Io.File.INode = null,
    };
    const Folders = std.StringHashMapUnmanaged(*Folder);

    fn namesOnDisk(self: Repo, arena: Allocator, seen: *Folders, folder: []const u8, wanted: []const u8, inode: std.Io.File.INode) ?[]const []const u8 {
        const listed = seen.get(folder) orelse read: {
            var dir = std.Io.Dir.cwd().openDir(self.io, folder, .{ .iterate = true }) catch return null;
            defer dir.close(self.io);
            const fresh = arena.create(Folder) catch return null;
            fresh.* = .{};
            var entries = dir.iterate();
            while (entries.next(self.io) catch return null) |entry| {
                fresh.names.put(arena, arena.dupe(u8, entry.name) catch return null, {}) catch return null;
            }
            seen.put(arena, folder, fresh) catch return null;
            break :read fresh;
        };
        if (listed.names.getKey(wanted)) |name| return arena.dupe([]const u8, &.{name}) catch null;
        const inodes = listed.inodes orelse load: {
            const loaded = arena.alloc(?std.Io.File.INode, listed.names.count()) catch return null;
            for (listed.names.keys(), loaded) |name, *slot| {
                const full = std.fs.path.join(arena, &.{ folder, name }) catch return null;
                slot.* = if (std.Io.Dir.cwd().statFile(self.io, full, .{ .follow_symlinks = false })) |stat| stat.inode else |_| null;
            }
            listed.inodes = loaded;
            break :load loaded;
        };
        var same: std.ArrayList([]const u8) = .empty;
        for (listed.names.keys(), inodes) |name, known| {
            if (known == inode) same.append(arena, name) catch return null;
        }
        return if (same.items.len == 0) null else same.items;
    }

    fn stagedApart(self: Repo, arena: Allocator, besides: []const []const u8) Error!bool {
        const staged = self.read(arena, &.{ "git", "diff", "--cached", "--name-only", "--no-renames", "-z", "--" }) catch return false;
        if (staged.len == 0) return false;
        const loose = self.read(arena, &.{ "git", "diff", "--name-only", "--no-renames", "-z", "--" }) catch return false;
        var names = std.mem.tokenizeScalar(u8, staged, 0);
        while (names.next()) |name| {
            if (matchesExactly(name, besides)) continue;
            var others = std.mem.tokenizeScalar(u8, loose, 0);
            while (others.next()) |other| {
                if (std.mem.eql(u8, name, other)) return true;
            }
        }
        return false;
    }

    pub fn abortMerge(self: Repo, arena: Allocator) Error!Outcome {
        return self.act(arena, &.{ "git", "merge", "--abort" });
    }

    pub fn mergeSubject(self: Repo, arena: Allocator) ?[]const u8 {
        const dir = self.gitDir(arena) catch return null;
        const full = std.fs.path.join(arena, &.{ dir, "MERGE_MSG" }) catch return null;
        const bytes = std.Io.Dir.cwd().readFileAlloc(self.io, full, arena, .limited(1 << 20)) catch return null;
        var lines = std.mem.splitScalar(u8, bytes, '\n');
        const first = std.mem.trim(u8, lines.first(), "\r\t ");
        if (first.len == 0 or first.len > 200 or first[0] == '#') return null;
        if (!text_rules.isClean(first, .line)) return null;
        return first;
    }

    const steering = [_][]const u8{ "GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_CEILING_DIRECTORIES", "GIT_DISCOVERY_ACROSS_FILESYSTEM", "GIT_TEST_ASSUME_DIFFERENT_OWNER" };

    fn discover(arena: Allocator, io: Io, env: *const std.process.Environ.Map, cwd: []const u8) Error!?Repo {
        for (steering) |name| if (env.get(name) != null) return null;
        if (!gitOnPath(arena, io, env)) return null;
        const start = std.Io.Dir.cwd().realPathFileAlloc(io, cwd, arena) catch return null;
        if (std.mem.endsWith(u8, start, "/.git") or std.mem.find(u8, start, "/.git/") != null) return null;
        var dir: []const u8 = start;
        while (true) {
            if (looksLikeGitDir(arena, io, dir)) return null;
            const marker = try std.fs.path.join(arena, &.{ dir, ".git" });
            if (std.Io.Dir.cwd().statFile(io, marker, .{})) |stat| switch (stat.kind) {
                .directory => {
                    if (!looksLikeGitDir(arena, io, marker)) return null;
                    if (!ownedByUser(arena, dir) or !ownedByUser(arena, marker)) return null;
                    return .{ .io = io, .root = dir, .home = marker };
                },
                .file => {
                    const bytes = std.Io.Dir.cwd().readFileAlloc(io, marker, arena, .limited(4096)) catch return null;
                    const named = std.mem.trim(u8, std.mem.cutPrefix(u8, bytes, "gitdir: ") orelse return null, "\r\n");
                    if (named.len == 0 or std.mem.findScalar(u8, named, '\n') != null) return null;
                    const joined = if (std.fs.path.isAbsolute(named)) named else try std.fs.path.join(arena, &.{ dir, named });
                    const home = std.Io.Dir.cwd().realPathFileAlloc(io, joined, arena) catch return null;
                    const head = try std.fs.path.join(arena, &.{ home, "HEAD" });
                    std.Io.Dir.cwd().access(io, head, .{}) catch return null;
                    if (!ownedByUser(arena, dir) or !ownedByUser(arena, marker) or !ownedByUser(arena, home)) return null;
                    return .{ .io = io, .root = dir, .home = home };
                },
                else => return null,
            } else |_| {}
            const parent = std.fs.path.dirname(dir) orelse return null;
            if (parent.len == dir.len) return null;
            dir = parent;
        }
    }

    fn looksLikeGitDir(arena: Allocator, io: Io, dir: []const u8) bool {
        for ([_][]const u8{ "HEAD", "objects", "refs" }) |name| {
            const full = std.fs.path.join(arena, &.{ dir, name }) catch return false;
            std.Io.Dir.cwd().access(io, full, .{}) catch return false;
        }
        return true;
    }

    fn ownedByUser(arena: Allocator, path: []const u8) bool {
        const native = @import("builtin").os.tag;
        const name = arena.dupeSentinel(u8, path, 0) catch return false;
        switch (native) {
            .macos => {
                const me = std.c.geteuid();
                if (me == 0) return false;
                var stat: std.c.Stat = undefined;
                if (std.c.fstatat(std.c.AT.FDCWD, name, &stat, 0) != 0) return false;
                return stat.uid == me;
            },
            .linux => {
                const linux = std.os.linux;
                const me = linux.geteuid();
                if (me == 0) return false;
                var stat: linux.Statx = undefined;
                if (linux.errno(linux.statx(linux.AT.FDCWD, name, 0, .{ .UID = true }, &stat)) != .SUCCESS) return false;
                return stat.mask.UID and stat.uid == me;
            },
            else => return false,
        }
    }

    fn gitOnPath(arena: Allocator, io: Io, env: *const std.process.Environ.Map) bool {
        var folders = std.mem.tokenizeScalar(u8, env.get("PATH") orelse return false, ':');
        while (folders.next()) |folder| {
            const full = std.fs.path.join(arena, &.{ folder, "git" }) catch return false;
            std.Io.Dir.cwd().access(io, full, .{ .execute = true }) catch continue;
            return true;
        }
        return false;
    }

    fn shared(self: Repo, arena: Allocator) ?[]const u8 {
        const home = self.home orelse return null;
        const pointer = std.fs.path.join(arena, &.{ home, "commondir" }) catch return null;
        const bytes = std.Io.Dir.cwd().readFileAlloc(self.io, pointer, arena, .limited(4096)) catch return home;
        const named = std.mem.trim(u8, bytes, "\r\n ");
        if (named.len == 0) return null;
        return if (std.fs.path.isAbsolute(named)) named else std.fs.path.join(arena, &.{ home, named }) catch null;
    }

    fn merging(self: Repo, arena: Allocator) Error!bool {
        if (self.home) |home| {
            const full = try std.fs.path.join(arena, &.{ home, "MERGE_HEAD" });
            std.Io.Dir.cwd().access(self.io, full, .{}) catch return false;
            return true;
        }
        _ = self.read(arena, &merge_argv) catch |err| switch (err) {
            error.GitFailed => return false,
            else => |e| return e,
        };
        return true;
    }

    fn mayHaveStashes(self: Repo, arena: Allocator) bool {
        const common = self.shared(arena) orelse return true;
        const tables = std.fs.path.join(arena, &.{ common, "reftable" }) catch return true;
        if (std.Io.Dir.cwd().access(self.io, tables, .{})) |_| return true else |_| {}
        const loose = std.fs.path.join(arena, &.{ common, "refs", "stash" }) catch return true;
        if (std.Io.Dir.cwd().access(self.io, loose, .{})) |_| return true else |_| {}
        const packed_path = std.fs.path.join(arena, &.{ common, "packed-refs" }) catch return true;
        const bytes = std.Io.Dir.cwd().readFileAlloc(self.io, packed_path, arena, .limited(64 << 20)) catch |err| switch (err) {
            error.FileNotFound => return false,
            else => return true,
        };
        return std.mem.find(u8, bytes, " refs/stash\n") != null;
    }

    pub fn mergeState(self: Repo, arena: Allocator) Error!Merge {
        if (!try self.merging(arena)) return .{};
        const unmerged = try self.read(arena, &.{
            "git", "diff", "--name-only", "--diff-filter=U", "-z",
        });
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(arena, &.{ "git", "grep", "-l", "-z", "--no-color", "-e", "^<<<<<<<<* ", "--" });
        const fixed = argv.items.len;
        var paths = std.mem.tokenizeScalar(u8, unmerged, 0);
        while (paths.next()) |path| try argv.append(arena, try std.fmt.allocPrint(arena, ":(top,literal){s}", .{path}));
        if (argv.items.len == fixed) return .{ .active = true };

        const marked = try self.readAllowing(arena, argv.items, 1);
        var conflicts: std.ArrayList([]const u8) = .empty;
        var names = std.mem.tokenizeScalar(u8, marked, 0);
        while (names.next()) |name| try conflicts.append(arena, name);
        return .{ .active = true, .conflicts = try conflicts.toOwnedSlice(arena) };
    }

    pub fn switchTo(self: Repo, arena: Allocator, branch: []const u8) Error!Outcome {
        if (branch.len == 0 or branch[0] == '-') return .{ .ok = false, .text = invalid_name };
        const local = try std.fmt.allocPrint(arena, "refs/heads/{s}", .{branch});
        const remote = try std.fmt.allocPrint(arena, "refs/remotes/{s}", .{branch});
        const is_local = try self.act(arena, &.{ "git", "show-ref", "--verify", "--quiet", local });
        const is_remote = try self.act(arena, &.{ "git", "show-ref", "--verify", "--quiet", remote });
        if (!is_local.ok and is_remote.ok) return self.act(arena, &.{ "git", "switch", "--no-overwrite-ignore", "--track", branch });
        return self.act(arena, &.{ "git", "switch", "--no-overwrite-ignore", branch });
    }

    pub fn createBranch(self: Repo, arena: Allocator, branch: []const u8, start: ?[]const u8) Error!Outcome {
        if (branch.len == 0 or branch[0] == '-') return .{ .ok = false, .text = invalid_name };
        if (start) |named| {
            const tracking = try std.fmt.allocPrint(arena, "refs/remotes/{s}", .{named});
            const local = try std.fmt.allocPrint(arena, "refs/heads/{s}", .{named});
            const point = if (!try self.has(arena, local) and try self.has(arena, tracking))
                tracking
            else
                try self.resolve(arena, named) orelse return .{ .ok = false, .text = no_commit };
            return self.act(arena, &.{ "git", "switch", "--no-overwrite-ignore", "--create", branch, point });
        }
        return self.act(arena, &.{ "git", "switch", "--no-overwrite-ignore", "--create", branch });
    }

    pub fn inHead(self: Repo, arena: Allocator, path: []const u8) Error!bool {
        const object = try std.fmt.allocPrint(arena, "HEAD:{s}", .{path});
        const known = try self.act(arena, &.{ "git", "cat-file", "-e", object });
        return known.ok;
    }

    pub fn fetch(self: Repo, arena: Allocator) Error!Outcome {
        const prune: []const u8 = if (try self.mirrors(arena)) "--no-prune" else "--prune";
        return self.act(arena, &.{ "git", "fetch", "--all", prune, "--no-write-fetch-head", "--quiet" });
    }

    pub fn fetchQuietly(self: Repo, arena: Allocator) Error!Outcome {
        if (try self.mirrors(arena)) return .{ .ok = true, .text = "" };
        return self.act(arena, &.{
            "git", "-c", "core.sshCommand=ssh -o BatchMode=yes", "fetch", "--all", "--prune", "--no-write-fetch-head", "--quiet",
        });
    }

    fn mirrors(self: Repo, arena: Allocator) Error!bool {
        const out = self.read(arena, &.{ "git", "config", "--get-regexp", "^remote\\..*\\.fetch$" }) catch return false;
        return writesOutsideRemotes(out);
    }

    pub fn isPushed(self: Repo, arena: Allocator) Error!bool {
        const upstream = try self.act(arena, &.{ "git", "rev-parse", "--verify", "--quiet", "@{upstream}" });
        if (!upstream.ok) return false;
        const contained = try self.act(arena, &.{ "git", "merge-base", "--is-ancestor", "HEAD", "@{upstream}" });
        return contained.ok;
    }

    pub fn amend(self: Repo, arena: Allocator, message: ?[]const u8, paths: ?[]const []const u8) Error!Outcome {
        if (try self.isPushed(arena)) return .{ .ok = false, .text = "that commit is already pushed, make a new one" };
        var commit: std.ArrayList([]const u8) = .empty;
        try commit.appendSlice(arena, &.{ "git", "commit", "--amend" });
        var specs: []const []const u8 = &.{};
        const kept = self.keepIndex(arena);
        if (paths) |list| {
            const staged = try self.stage(arena, list);
            if (staged.failed) |outcome| return self.settle(kept, outcome);
            specs = staged.specs;
            try commit.append(arena, "--only");
        } else {
            const staged = try self.act(arena, &.{ "git", "add", "-A" });
            if (!staged.ok) return self.settle(kept, staged);
        }
        if (message) |text| {
            try commit.appendSlice(arena, &.{ "-m", text });
            const body = std.mem.trim(u8, self.read(arena, &.{ "git", "log", "-1", "--format=%b" }) catch "", "\r\n ");
            if (body.len > 0) try commit.appendSlice(arena, &.{ "-m", body });
        } else {
            try commit.append(arena, "--no-edit");
        }
        try commit.append(arena, "--");
        try commit.appendSlice(arena, specs);
        return self.settle(kept, try self.act(arena, commit.items));
    }

    pub fn stashPush(self: Repo, arena: Allocator, name: []const u8) Error!Outcome {
        if (try self.has(arena, "MERGE_HEAD")) return .{ .ok = false, .text = merge_first };
        if (name.len == 0) return self.act(arena, &.{ "git", "stash", "push", "--include-untracked" });
        return self.act(arena, &.{ "git", "stash", "push", "--include-untracked", "-m", name });
    }

    fn stashRef(self: Repo, arena: Allocator, hash: []const u8) Error!?[]const u8 {
        const out = self.read(arena, &.{ "git", "stash", "list", "--format=%H" }) catch |err| switch (err) {
            error.GitFailed => return null,
            else => |e| return e,
        };
        var lines = std.mem.tokenizeAny(u8, out, "\r\n");
        var index: usize = 0;
        while (lines.next()) |line| : (index += 1) {
            if (std.mem.eql(u8, line, hash)) return try std.fmt.allocPrint(arena, "stash@{{{d}}}", .{index});
        }
        return null;
    }

    pub fn stashPop(self: Repo, arena: Allocator, hash: []const u8) Error!Outcome {
        const ref = try self.stashRef(arena, hash) orelse return .{ .ok = false, .text = no_stash };
        const touched = self.read(arena, &.{
            "git", "diff", "--name-only", "--no-renames", "-z", "--end-of-options", try std.fmt.allocPrint(arena, "{s}^", .{hash}), hash, "--",
        }) catch return .{ .ok = false, .text = no_stash };
        if (try self.refuseIgnored(arena, touched)) |refusal| return refusal;
        return self.act(arena, &.{ "git", "-c", plain_folders, "stash", "pop", ref });
    }

    pub fn stashDrop(self: Repo, arena: Allocator, hash: []const u8) Error!Outcome {
        const ref = try self.stashRef(arena, hash) orelse return .{ .ok = false, .text = no_stash };
        return self.act(arena, &.{ "git", "stash", "drop", ref });
    }

    pub fn mergeBranch(self: Repo, arena: Allocator, branch: []const u8) Error!Outcome {
        if (branch.len == 0 or branch[0] == '-') return .{ .ok = false, .text = invalid_name };
        const local = try std.fmt.allocPrint(arena, "refs/heads/{s}", .{branch});
        const remote = try std.fmt.allocPrint(arena, "refs/remotes/{s}", .{branch});
        const tag = try std.fmt.allocPrint(arena, "refs/tags/{s}", .{branch});
        const is_local = try self.has(arena, local);
        const exact = (try self.has(arena, tag)) and (is_local or try self.has(arena, remote));
        const target = if (!exact) branch else if (is_local) local else remote;
        if (try self.ignoredInTheWay(arena, target)) |refusal| return refusal;
        if (!exact) return self.act(arena, &.{ "git", "-c", plain_folders, "merge", "--no-edit", branch });
        const message = try std.fmt.allocPrint(arena, "Merge {s} '{s}'", .{
            if (is_local) "branch" else "remote-tracking branch",
            branch,
        });
        return self.act(arena, &.{ "git", "-c", plain_folders, "merge", "--no-edit", "-m", message, target });
    }

    pub fn revert(self: Repo, arena: Allocator, named: []const u8) Error!Outcome {
        const revision = try self.resolve(arena, named) orelse return .{ .ok = false, .text = no_commit };
        const second = try std.fmt.allocPrint(arena, "{s}^2", .{revision});
        const merged = try self.act(arena, &.{ "git", "rev-parse", "--verify", "--quiet", second });
        if (merged.ok) return .{ .ok = false, .text = merge_revert };
        if (try self.openOperation(arena)) |name| {
            return .{ .ok = false, .text = try std.fmt.allocPrint(arena, "finish or abort the open {s} first", .{name}) };
        }
        const touched = self.read(arena, &.{
            "git", "diff-tree", "--root", "-r", "--no-commit-id", "--name-only", "--no-renames", "-z", "--end-of-options", revision,
        }) catch return .{ .ok = false, .text = no_commit };
        if (try self.refuseIgnored(arena, touched)) |refusal| return refusal;
        const outcome = try self.act(arena, &.{ "git", "-c", plain_folders, "revert", "--no-edit", "--end-of-options", revision });
        if (outcome.ok) return outcome;
        if (try self.has(arena, "REVERT_HEAD")) _ = try self.act(arena, &.{ "git", "revert", "--abort" });
        if (std.mem.eql(u8, outcome.text, "nothing to commit")) return .{ .ok = false, .text = nothing_to_undo };
        return outcome;
    }

    pub fn addWorktree(self: Repo, arena: Allocator, branch: []const u8, path: []const u8, start: ?[]const u8) Error!Outcome {
        if (branch.len == 0 or branch[0] == '-') return .{ .ok = false, .text = invalid_name };
        if (path.len == 0 or path[0] == '-') return .{ .ok = false, .text = "that is not a folder name" };
        const taken = if (std.Io.Dir.cwd().access(self.io, path, .{})) true else |_| false;
        if (taken) return .{ .ok = false, .text = folder_exists };

        const local = try std.fmt.allocPrint(arena, "refs/heads/{s}", .{branch});
        const remote = try std.fmt.allocPrint(arena, "refs/remotes/{s}", .{branch});
        if ((try self.act(arena, &.{ "git", "show-ref", "--verify", "--quiet", local })).ok) {
            return self.act(arena, &.{ "git", "worktree", "add", "--quiet", path, branch });
        }
        if ((try self.act(arena, &.{ "git", "show-ref", "--verify", "--quiet", remote })).ok) {
            return self.act(arena, &.{ "git", "worktree", "add", "--quiet", "--track", "-b", localName(branch), path, branch });
        }
        if (start) |point| return self.act(arena, &.{ "git", "worktree", "add", "--quiet", "-b", branch, path, point });
        return self.act(arena, &.{ "git", "worktree", "add", "--quiet", "-b", branch, path });
    }

    pub fn remoteName(self: Repo, arena: Allocator, branch: ?[]const u8) Error![]const u8 {
        const current = branch orelse return "origin";
        const key = try std.fmt.allocPrint(arena, "branch.{s}.remote", .{current});
        const configured = try self.setting(arena, key) orelse return "origin";
        return if (std.mem.eql(u8, configured, ".")) "origin" else configured;
    }

    pub fn remoteUrl(self: Repo, arena: Allocator, branch: ?[]const u8) Error!?[]const u8 {
        const key = try std.fmt.allocPrint(arena, "remote.{s}.url", .{try self.remoteName(arena, branch)});
        return self.setting(arena, key);
    }

    pub fn remoteBranch(self: Repo, arena: Allocator, branch: []const u8) Error![]const u8 {
        const key = try std.fmt.allocPrint(arena, "branch.{s}.merge", .{branch});
        const tracked = try self.setting(arena, key) orelse return branch;
        return std.mem.cutPrefix(u8, tracked, "refs/heads/") orelse branch;
    }

    pub fn mainBranch(self: Repo, arena: Allocator, remote: []const u8) Error!?[]const u8 {
        const ref = try std.fmt.allocPrint(arena, "refs/remotes/{s}/HEAD", .{remote});
        if (self.remote_heads) |list| return remoteHead(list, ref, remote);
        const out = self.read(arena, &.{ "git", "symbolic-ref", "--quiet", "--short", ref }) catch |err| switch (err) {
            error.GitFailed => return null,
            else => |e| return e,
        };
        return branchOf(std.mem.trim(u8, out, "\r\n "), remote);
    }

    pub fn lastSubject(self: Repo, arena: Allocator) Error![]const u8 {
        const out = self.read(arena, &.{ "git", "log", "-1", "--format=%s" }) catch |err| switch (err) {
            error.GitFailed => return "",
            else => |e| return e,
        };
        return std.mem.trim(u8, out, "\r\n ");
    }

    pub fn setting(self: Repo, arena: Allocator, key: []const u8) Error!?[]const u8 {
        if (self.config) |list| return configValue(list, key);
        const out = self.read(arena, &.{ "git", "config", "--get", key }) catch |err| switch (err) {
            error.GitFailed => return null,
            else => |e| return e,
        };
        const text = std.mem.trim(u8, out, "\r\n ");
        return if (text.len == 0) null else text;
    }

    pub fn onlyOnRemote(self: Repo, arena: Allocator, branch: []const u8) Error!bool {
        if (branch.len == 0 or branch[0] == '-') return false;
        const local = try std.fmt.allocPrint(arena, "refs/heads/{s}", .{branch});
        const remote = try std.fmt.allocPrint(arena, "refs/remotes/{s}", .{branch});
        if ((try self.act(arena, &.{ "git", "show-ref", "--verify", "--quiet", local })).ok) return false;
        return (try self.act(arena, &.{ "git", "show-ref", "--verify", "--quiet", remote })).ok;
    }

    pub fn removeWorktree(self: Repo, arena: Allocator, path: []const u8) Error!Outcome {
        if (path.len == 0 or path[0] == '-') return .{ .ok = false, .text = "that is not a worktree" };
        const cwd = std.Io.Dir.cwd();
        const target = cwd.realPathFileAlloc(self.io, path, arena) catch return .{ .ok = false, .text = "there is no worktree at that folder" };
        const own = cwd.realPathFileAlloc(self.io, self.root, arena) catch return .{ .ok = false, .text = own_folder };
        for (try self.worktrees(arena)) |entry| {
            const listed = cwd.realPathFileAlloc(self.io, entry.path, arena) catch continue;
            if (!std.mem.eql(u8, listed, target)) continue;
            const inside = std.mem.startsWith(u8, own, listed) and (own.len == listed.len or own[listed.len] == '/');
            if (inside) return .{ .ok = false, .text = own_folder };
            return self.act(arena, &.{ "git", "-c", "status.showUntrackedFiles=normal", "worktree", "remove", entry.path });
        }
        return .{ .ok = false, .text = "there is no worktree at that folder" };
    }

    pub fn deleteBranch(self: Repo, arena: Allocator, branch: []const u8) Error!Outcome {
        if (branch.len == 0 or branch[0] == '-') return .{ .ok = false, .text = invalid_name };
        const ref = try std.fmt.allocPrint(arena, "refs/heads/{s}", .{branch});
        const listed = self.read(arena, &.{ "git", "for-each-ref", "--format=%(refname)%00%(symref)", ref }) catch "";
        const exact = try std.fmt.allocPrint(arena, "{s}\x00\n", .{ref});
        if (!std.mem.eql(u8, listed, exact)) return .{ .ok = false, .text = "there is no branch with that name" };
        for (try self.worktrees(arena)) |entry| {
            const open_branch = entry.branch orelse continue;
            if (std.mem.eql(u8, open_branch, branch)) return .{ .ok = false, .text = "that branch is open in a worktree, switch to another branch there first" };
        }
        const exclude = try std.fmt.allocPrint(arena, "--exclude={s}", .{branch});
        const left = self.read(arena, &.{ "git", "rev-list", "-1", ref, "--not", exclude, "--branches", "--remotes" }) catch {
            return .{ .ok = false, .text = "git failed" };
        };
        const only_here = std.mem.trim(u8, left, "\r\n ");
        if (only_here.len > 0) {
            return .{ .ok = false, .text = try std.fmt.allocPrint(
                arena,
                "that branch has commits that are nowhere else, the newest is {s}; merge it first",
                .{only_here[0..@min(only_here.len, 7)]},
            ) };
        }
        return self.act(arena, &.{ "git", "branch", "--delete", "--force", "--", branch });
    }

    pub fn discard(self: Repo, arena: Allocator, path: []const u8) Error!Outcome {
        if (try self.has(arena, "MERGE_HEAD")) return .{ .ok = false, .text = merge_first };
        const spec = try std.fmt.allocPrint(arena, ":(top,literal){s}", .{path});
        const entry = self.read(arena, &.{ "git", "ls-files", "--stage", "-z", "--", spec }) catch "";
        const committed = self.read(arena, &.{ "git", "ls-tree", "-z", "HEAD", "--", path }) catch "";
        if (std.mem.startsWith(u8, entry, "160000 ") or std.mem.startsWith(u8, committed, "160000 ")) {
            return .{ .ok = false, .text = "that is a submodule, gitte leaves it alone" };
        }
        if (self.blocked(arena, path)) {
            return .{ .ok = false, .text = "a file and a folder swapped places there, discarding would delete other files; sort it out by hand" };
        }
        if (try self.inHead(arena, path)) {
            return self.act(arena, &.{ "git", "restore", "--source=HEAD", "--staged", "--worktree", "--", spec });
        }
        const unstaged = try self.act(arena, &.{ "git", "rm", "--cached", "--force", "--quiet", "--ignore-unmatch", "--", spec });
        if (!unstaged.ok) return unstaged;
        return self.act(arena, &.{ "git", "clean", "--force", "--quiet", "--", spec });
    }

    fn refuseOpen(self: Repo, arena: Allocator) Error!?Outcome {
        const name = try self.openOperation(arena) orelse return null;
        return .{ .ok = false, .text = try std.fmt.allocPrint(arena, "finish or abort the open {s} first", .{name}) };
    }

    pub fn pick(self: Repo, arena: Allocator, revision: []const u8) Error!Outcome {
        const hash = try self.resolve(arena, revision) orelse return .{ .ok = false, .text = no_commit };
        const second = try std.fmt.allocPrint(arena, "{s}^2", .{hash});
        const merged = try self.act(arena, &.{ "git", "rev-parse", "--verify", "--quiet", second });
        if (merged.ok) return .{ .ok = false, .text = merge_pick };
        if (try self.refuseOpen(arena)) |refusal| return refusal;
        const contained = try self.act(arena, &.{ "git", "merge-base", "--is-ancestor", hash, "HEAD" });
        if (contained.ok) return .{ .ok = false, .text = pick_empty };

        const touched = self.read(arena, &.{
            "git", "diff-tree", "--root", "-r", "--no-commit-id", "--name-only", "--no-renames", "-z", "--end-of-options", hash,
        }) catch return .{ .ok = false, .text = no_commit };
        if (try self.refuseIgnored(arena, touched)) |refusal| return refusal;

        const outcome = try self.act(arena, &.{ "git", "-c", plain_folders, "cherry-pick", "--end-of-options", hash });
        if (outcome.ok) return outcome;
        const stopped = try self.has(arena, "CHERRY_PICK_HEAD");
        const unmerged = self.read(arena, &.{ "git", "ls-files", "--unmerged", "-z" }) catch "";
        if (stopped) _ = try self.act(arena, &.{ "git", "cherry-pick", "--abort" });
        if (!stopped) return outcome;
        return .{ .ok = false, .text = if (unmerged.len > 0) pick_conflict else pick_empty };
    }

    fn tagRef(arena: Allocator, name: []const u8) Allocator.Error!?[]const u8 {
        if (name.len == 0 or name.len > 200 or name[0] == '-' or !text_rules.isClean(name, .line)) return null;
        return try std.fmt.allocPrint(arena, "refs/tags/{s}", .{name});
    }

    fn mayHaveTags(self: Repo, arena: Allocator) bool {
        const common = self.shared(arena) orelse return true;
        const tables = std.fs.path.join(arena, &.{ common, "reftable" }) catch return true;
        if (std.Io.Dir.cwd().access(self.io, tables, .{})) |_| return true else |_| {}
        const packed_path = std.fs.path.join(arena, &.{ common, "packed-refs" }) catch return true;
        if (std.Io.Dir.cwd().readFileAlloc(self.io, packed_path, arena, .limited(64 << 20))) |bytes| {
            if (std.mem.find(u8, bytes, " refs/tags/") != null) return true;
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => return true,
        }
        const loose = std.fs.path.join(arena, &.{ common, "refs", "tags" }) catch return true;
        var dir = std.Io.Dir.cwd().openDir(self.io, loose, .{ .iterate = true }) catch |err| switch (err) {
            error.FileNotFound => return false,
            else => return true,
        };
        defer dir.close(self.io);
        var entries = dir.iterate();
        const first = entries.next(self.io) catch return true;
        return first != null;
    }

    fn onlyWorktree(self: Repo, arena: Allocator) bool {
        const home = self.home orelse return false;
        const inside = std.fs.path.join(arena, &.{ self.root, ".git" }) catch return false;
        if (!std.mem.eql(u8, home, inside)) return false;
        const linked = std.fs.path.join(arena, &.{ home, "worktrees" }) catch return false;
        std.Io.Dir.cwd().access(self.io, linked, .{}) catch |err| return err == error.FileNotFound;
        return false;
    }

    pub fn tags(self: Repo, arena: Allocator) Error![]const Tag {
        if (!self.mayHaveTags(arena)) return &.{};
        const out = self.read(arena, &.{
            "git", "for-each-ref", "--sort=-creatordate", "--format=%(refname:lstrip=2)%00%(objectname)%00%(*objectname)", "refs/tags",
        }) catch |err| switch (err) {
            error.GitFailed => return &.{},
            else => |e| return e,
        };
        var list: std.ArrayList(Tag) = .empty;
        var lines = std.mem.tokenizeScalar(u8, out, '\n');
        while (lines.next()) |line| {
            var fields = std.mem.splitScalar(u8, line, 0);
            const name = fields.next() orelse continue;
            const object = fields.next() orelse continue;
            const peeled = fields.next() orelse "";
            try list.append(arena, .{
                .name = try text_rules.clean(arena, name, .line),
                .hash = if (peeled.len > 0) peeled else object,
            });
        }
        return list.items;
    }

    pub fn createTag(self: Repo, arena: Allocator, name: []const u8, revision: ?[]const u8, message: ?[]const u8) Error!Outcome {
        const ref = try tagRef(arena, name) orelse return .{ .ok = false, .text = invalid_tag };
        const valid = try self.act(arena, &.{ "git", "check-ref-format", ref });
        if (!valid.ok or std.mem.eql(u8, name, "@") or std.mem.endsWith(u8, name, "HEAD")) return .{ .ok = false, .text = invalid_tag };
        for ([_][]const u8{ "refs/", "heads/", "tags/", "remotes/" }) |prefix| {
            if (std.mem.startsWith(u8, name, prefix)) return .{ .ok = false, .text = invalid_tag };
        }
        if (try self.has(arena, try std.fmt.allocPrint(arena, "refs/remotes/{s}", .{name}))) {
            return .{ .ok = false, .text = "a branch has that name already, choose another one for the tag" };
        }
        if (isHash(name)) return .{ .ok = false, .text = invalid_tag };
        if (isHex(name) and name.len >= 4) {
            const taken = self.read(arena, &.{ "git", "rev-parse", try std.fmt.allocPrint(arena, "--disambiguate={s}", .{name}) }) catch "";
            if (std.mem.trim(u8, taken, "\r\n ").len > 0) {
                return .{ .ok = false, .text = "a commit id starts like that, choose another name for the tag" };
            }
        }
        if (try self.has(arena, ref)) return .{ .ok = false, .text = tag_exists };
        if (try self.has(arena, try std.fmt.allocPrint(arena, "refs/heads/{s}", .{name}))) {
            return .{ .ok = false, .text = "a branch has that name already, choose another one for the tag" };
        }
        const hash = try self.resolve(arena, revision orelse "HEAD") orelse return .{ .ok = false, .text = no_commit };
        if (message) |words| {
            return self.act(arena, &.{ "git", "tag", "--annotate", "--message", words, "--end-of-options", name, hash });
        }
        return self.act(arena, &.{ "git", "tag", "--no-sign", "--end-of-options", name, hash });
    }

    pub fn deleteTag(self: Repo, arena: Allocator, name: []const u8) Error!Outcome {
        const ref = try tagRef(arena, name) orelse return .{ .ok = false, .text = invalid_tag };
        if (!try self.has(arena, ref)) return .{ .ok = false, .text = no_tag };
        const only = self.read(arena, &.{
            "git", "rev-list", "--max-count=1", ref, "--not", try std.fmt.allocPrint(arena, "--exclude={s}", .{ref}), "--all",
        }) catch return .{ .ok = false, .text = no_tag };
        if (std.mem.trim(u8, only, "\r\n ").len > 0) return .{ .ok = false, .text = tag_holds };
        return self.act(arena, &.{ "git", "tag", "--delete", "--end-of-options", name });
    }

    pub fn pushTag(self: Repo, arena: Allocator, name: []const u8) Error!Outcome {
        const ref = try tagRef(arena, name) orelse return .{ .ok = false, .text = invalid_tag };
        if (!try self.has(arena, ref)) return .{ .ok = false, .text = no_tag };
        const current = std.mem.trim(u8, self.read(arena, &.{ "git", "symbolic-ref", "--short", "--quiet", "HEAD" }) catch "", "\r\n ");
        const remotes = self.read(arena, &.{ "git", "remote" }) catch "";
        if (std.mem.trim(u8, remotes, "\r\n ").len == 0) return .{ .ok = false, .text = "no remote to push to" };
        const remote = try self.pushRemote(arena, current) orelse return .{ .ok = false, .text = several_remotes };
        const spec = try std.fmt.allocPrint(arena, "{s}:{s}", .{ ref, ref });
        return self.act(arena, &.{ "git", "push", "--end-of-options", remote, spec });
    }

    pub fn moveBack(self: Repo, arena: Allocator, revision: []const u8) Error!Outcome {
        const hash = try self.resolve(arena, revision) orelse return .{ .ok = false, .text = no_commit };
        if (try self.refuseOpen(arena)) |refusal| return refusal;
        const head = try self.resolve(arena, "HEAD") orelse return .{ .ok = false, .text = no_commit };
        const behind = try self.act(arena, &.{ "git", "merge-base", "--is-ancestor", hash, "HEAD" });
        if (!behind.ok or std.mem.eql(u8, hash, head)) return .{ .ok = false, .text = not_behind };

        const range = try std.fmt.allocPrint(arena, "{s}..HEAD", .{hash});
        const unpushed = try std.fmt.allocPrint(arena, "^{s}", .{hash});
        const all = std.mem.trim(u8, try self.read(arena, &.{ "git", "rev-list", "--count", range }), "\r\n ");
        const local = std.mem.trim(u8, try self.read(arena, &.{ "git", "rev-list", "--count", "HEAD", unpushed, "--not", "--remotes" }), "\r\n ");
        if (!std.mem.eql(u8, all, local)) return .{ .ok = false, .text = pushed_commits };
        if (try self.stagedApart(arena, &.{})) return .{ .ok = false, .text = staged_apart };
        const differing = self.read(arena, &.{
            "git", "diff", "--name-only", "--no-renames", "-z", "--end-of-options", "HEAD", hash, "--",
        }) catch return .{ .ok = false, .text = no_commit };
        if (try self.refuseIgnored(arena, differing)) |refusal| return refusal;
        return self.act(arena, &.{ "git", "reset", "--keep", "--end-of-options", hash });
    }

    pub fn lost(self: Repo, arena: Allocator, limit: usize) Error![]const Lost {
        var reached: Job = .start(self.io, self.root, self.env, &.{ "git", "rev-list", "--all" });
        defer reached.drop(self.io);
        const out = self.read(arena, &.{
            "git", "log", "--walk-reflogs", "-n", "400", "--format=%H%x00%gs%x00%ar%x00%s%x00", "HEAD", "--",
        }) catch |err| switch (err) {
            error.GitFailed => return &.{},
            else => |e| return e,
        };
        var seen: std.ArrayList(Lost) = .empty;
        var fields = std.mem.splitScalar(u8, out, 0);
        while (true) {
            const raw = fields.next() orelse break;
            const hash = std.mem.trimStart(u8, raw, "\r\n");
            if (!isHash(hash)) break;
            const how = fields.next() orelse break;
            const age = fields.next() orelse break;
            const subject = fields.next() orelse break;
            var known = false;
            for (seen.items) |entry| {
                if (std.mem.eql(u8, entry.hash, hash)) known = true;
            }
            if (known) continue;
            try seen.append(arena, .{
                .hash = hash,
                .subject = try text_rules.clean(arena, subject, .line),
                .age = std.mem.trimEnd(u8, try text_rules.clean(arena, age, .line), " ago"),
                .how = try text_rules.clean(arena, how, .line),
            });
        }
        if (seen.items.len == 0) return &.{};
        const reachable_out = reached.finish(arena, self.io) catch return &.{};
        var reachable: std.StringHashMapUnmanaged(void) = .empty;
        var known_lines = std.mem.tokenizeAny(u8, reachable_out, "\r\n");
        while (known_lines.next()) |line| try reachable.put(arena, line, {});

        var list: std.ArrayList(Lost) = .empty;
        for (seen.items) |entry| {
            if (list.items.len >= limit) break;
            if (!reachable.contains(entry.hash)) try list.append(arena, entry);
        }
        return list.items;
    }

    pub fn fileHistory(self: Repo, arena: Allocator, path: []const u8, limit: u32) Error![]const []const u8 {
        var limit_buf: [16]u8 = undefined;
        const limit_arg = std.fmt.bufPrint(&limit_buf, "{d}", .{limit}) catch unreachable;
        const spec = try std.fmt.allocPrint(arena, ":(top,literal){s}", .{path});
        const out = self.read(arena, &.{
            "git", "log", "--exclude=refs/stash", "--all", "--format=%H", "-n", limit_arg, "HEAD", "--", spec,
        }) catch |err| switch (err) {
            error.GitFailed => return &.{},
            else => |e| return e,
        };
        var list: std.ArrayList([]const u8) = .empty;
        var lines = std.mem.tokenizeAny(u8, out, "\r\n");
        while (lines.next()) |line| {
            if (isHash(line)) try list.append(arena, line);
        }
        return list.items;
    }

    pub fn blame(self: Repo, arena: Allocator, revision: ?[]const u8, path: []const u8, first: u32, last: u32) Error![]const Blame {
        if (first == 0 or last < first) return &.{};
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(arena, &.{ "git", "blame", "--line-porcelain", "-L", try std.fmt.allocPrint(arena, "{d},{d}", .{ first, last }) });
        if (revision) |name| {
            const hash = try self.resolve(arena, name) orelse return &.{};
            try argv.append(arena, hash);
        }
        try argv.appendSlice(arena, &.{ "--", path });
        var job: Job = .start(self.io, self.root, self.env, argv.items);
        defer job.drop(self.io);
        const out = job.finishWithin(arena, self.io, .limited(details_limit)) catch |err| switch (err) {
            error.GitFailed => return &.{},
            else => |e| return e,
        };
        return parseBlame(arena, out);
    }

    pub fn lineCountAt(self: Repo, arena: Allocator, revision: ?[]const u8, path: []const u8) Error!u32 {
        if (revision) |name| {
            const hash = try self.resolve(arena, name) orelse return 0;
            const object = try std.fmt.allocPrint(arena, "{s}:{s}", .{ hash, path });
            var job: Job = .start(self.io, self.root, self.env, &.{ "git", "cat-file", "blob", object });
            defer job.drop(self.io);
            const bytes = job.finishWithin(arena, self.io, .limited(details_limit)) catch return 0;
            return @intCast(std.mem.countScalar(u8, bytes, '\n') + @intFromBool(bytes.len > 0 and bytes[bytes.len - 1] != '\n'));
        }
        const full = try self.plainFile(arena, path) orelse return 0;
        const bytes = std.Io.Dir.cwd().readFileAlloc(self.io, full, arena, .limited(details_limit)) catch return 0;
        return @intCast(std.mem.countScalar(u8, bytes, '\n') + @intFromBool(bytes.len > 0 and bytes[bytes.len - 1] != '\n'));
    }

    fn plainFile(self: Repo, arena: Allocator, path: []const u8) Error!?[]const u8 {
        if (path.len == 0 or std.fs.path.isAbsolute(path)) return null;
        var parts = std.mem.splitScalar(u8, path, '/');
        while (parts.next()) |part| {
            if (std.mem.eql(u8, part, "..")) return null;
        }
        const full = try std.fs.path.join(arena, &.{ self.root, path });
        const stat = std.Io.Dir.cwd().statFile(self.io, full, .{ .follow_symlinks = false }) catch return null;
        if (stat.kind != .file) return null;
        return full;
    }

    pub fn resolveConflict(self: Repo, arena: Allocator, path: []const u8, side: conflict.Side) Error!Outcome {
        if (path.len == 0 or path[0] == '-') return .{ .ok = false, .text = not_in_conflict };
        const spec = try std.fmt.allocPrint(arena, ":(top,literal){s}", .{path});
        const listed = self.read(arena, &.{ "git", "ls-files", "--unmerged", "-z", "--", spec }) catch "";
        var mine: ?[]const u8 = null;
        var theirs: ?[]const u8 = null;
        var origin: ?[]const u8 = null;
        var mode: []const u8 = "100644";
        var plain = true;
        var entries = std.mem.tokenizeScalar(u8, listed, 0);
        while (entries.next()) |entry| {
            const tab = std.mem.findScalar(u8, entry, '\t') orelse continue;
            if (!std.mem.eql(u8, entry[tab + 1 ..], path)) continue;
            var words = std.mem.tokenizeScalar(u8, entry[0..tab], ' ');
            const kind = words.next() orelse continue;
            const object = words.next() orelse continue;
            const slot = words.next() orelse continue;
            if (!isHash(object)) continue;
            if (!std.mem.startsWith(u8, kind, "100")) plain = false;
            if (std.mem.eql(u8, slot, "1")) origin = object;
            if (std.mem.eql(u8, slot, "2")) mine = object;
            if (std.mem.eql(u8, slot, "3")) theirs = object;
            if (std.mem.eql(u8, slot, if (side == .mine) "2" else "3")) mode = kind;
        }
        if (mine == null and theirs == null) return .{ .ok = false, .text = not_in_conflict };
        if (try self.openOperation(arena)) |name| {
            if (std.mem.eql(u8, name, "rebase")) return .{ .ok = false, .text = wrong_side };
        }

        const wanted = if (side == .mine) mine else theirs;
        if (wanted == null) {
            const gone = try self.act(arena, &.{ "git", "rm", "--quiet", "--force", "--", spec });
            return if (gone.ok) .{ .ok = true, .text = removed_file } else gone;
        }

        const driver = self.read(arena, &.{ "git", "check-attr", "-z", "merge", "--", path }) catch "";
        var fields = std.mem.splitScalar(u8, driver, 0);
        _ = fields.next();
        _ = fields.next();
        const rule = fields.next() orelse "unspecified";
        const by_lines = std.mem.eql(u8, rule, "unspecified") or std.mem.eql(u8, rule, "set") or std.mem.eql(u8, rule, "text");

        const on_disk = try std.fs.path.join(arena, &.{ self.root, path });
        if (std.Io.Dir.cwd().statFile(self.io, on_disk, .{ .follow_symlinks = false })) |stat| {
            if (stat.kind == .directory) return .{ .ok = false, .text = no_lines };
        } else |_| {}

        if (mine != null and theirs != null and plain and by_lines) lines: {
            const start = origin orelse std.mem.trim(u8, self.read(arena, &.{ "git", "hash-object", "-w", "-t", "blob", "/dev/null" }) catch
                return .{ .ok = false, .text = no_lines }, "\r\n");
            const merged = try std.process.run(arena, self.io, .{
                .argv = &.{ "git", "merge-file", "--diff-algorithm", "histogram", if (side == .mine) "--ours" else "--theirs", "--object-id", mine.?, start, theirs.? },
                .cwd = .{ .path = self.root },
                .environ_map = self.env,
            });
            const object = std.mem.trim(u8, merged.stdout, "\r\n ");
            const done = switch (merged.term) {
                .exited => |code| code == 0 and isHash(object),
                else => false,
            };
            if (!done) {
                if (std.mem.find(u8, merged.stderr, "binary") == null) return .{ .ok = false, .text = no_lines };
                break :lines;
            }
            if (try self.plainFile(arena, path)) |full| {
                const bytes = std.Io.Dir.cwd().readFileAlloc(self.io, full, arena, .limited(details_limit)) catch
                    return .{ .ok = false, .text = no_lines };
                if (conflict.count(bytes) == 0 and conflict.count(try self.asStored(arena, path, full)) == 0) {
                    return .{ .ok = false, .text = not_in_conflict };
                }
                if (!try self.asGitWroteIt(arena, path, full, bytes, mine.?, start, theirs.?)) return .{ .ok = false, .text = half_settled };
            }
            const entry = try std.fmt.allocPrint(arena, "{s},{s},{s}", .{ mode, object, path });
            const placed = try self.act(arena, &.{ "git", "update-index", "--cacheinfo", entry });
            if (!placed.ok) return placed;
            const written = try self.act(arena, &.{ "git", "checkout-index", "--force", "--", path });
            if (!written.ok) _ = try self.act(arena, &.{ "git", "update-index", "--unresolve", "--", path });
            return written;
        }
        const taken = try self.act(arena, &.{ "git", "checkout", if (side == .mine) "--ours" else "--theirs", "--", spec });
        if (!taken.ok) return taken;
        return self.act(arena, &.{ "git", "add", "--", spec });
    }

    fn asStored(self: Repo, arena: Allocator, path: []const u8, full: []const u8) Error![]const u8 {
        const pathed = try std.fmt.allocPrint(arena, "--path={s}", .{path});
        const id = std.mem.trim(u8, self.read(arena, &.{ "git", "hash-object", "-w", pathed, "--", full }) catch "", "\r\n ");
        return if (isHash(id)) self.read(arena, &.{ "git", "cat-file", "blob", id }) catch "" else "";
    }

    fn asGitWroteIt(self: Repo, arena: Allocator, path: []const u8, full: []const u8, bytes: []const u8, mine: []const u8, start: []const u8, theirs: []const u8) Error!bool {
        var stored: ?[]const u8 = null;
        const styles = [_][]const u8{ "merge.conflictStyle=merge", "merge.conflictStyle=diff3", "merge.conflictStyle=zdiff3" };
        for (styles) |style| {
            const fresh = try std.process.run(arena, self.io, .{
                .argv = &.{ "git", "-c", style, "merge-file", "--diff-algorithm", "histogram", "-p", "--object-id", mine, start, theirs },
                .cwd = .{ .path = self.root },
                .environ_map = self.env,
            });
            if (conflict.untouched(bytes, fresh.stdout)) return true;
            if (stored == null) {
                stored = try self.asStored(arena, path, full);
            }
            if (stored.?.len > 0 and conflict.untouched(stored.?, fresh.stdout)) return true;
        }
        return false;
    }

    pub fn hunkIds(self: Repo, arena: Allocator) Error![]const u64 {
        const bytes = self.read(arena, &.{
            "git", "diff", "--no-color", "--no-ext-diff", "--src-prefix=a/", "--dst-prefix=b/", "--patch", "--no-renames", "--no-textconv", "HEAD", "--",
        }) catch |err| switch (err) {
            error.GitFailed => return &.{},
            else => |e| return e,
        };
        var ids: std.ArrayList(u64) = .empty;
        const parsed = try diff.parse(arena, bytes);
        for (parsed.files) |file| for (file.lines) |line| {
            if (line.kind == .hunk) try ids.append(arena, line.id);
        };
        return ids.items;
    }

    pub fn commitSelection(
        self: Repo,
        arena: Allocator,
        message: []const u8,
        paths: []const []const u8,
        left_out: []const u64,
    ) Error!Outcome {
        if (left_out.len == 0) return self.commitPaths(arena, message, paths);
        if (try self.refuseOpen(arena)) |refusal| return refusal;

        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(arena, &.{
            "git", "diff", "--no-color", "--no-ext-diff", "--src-prefix=a/", "--dst-prefix=b/", "--patch", "--no-renames", "--no-textconv", "--binary", "--full-index", "HEAD", "--",
        });
        for (paths) |path| try argv.append(arena, try std.fmt.allocPrint(arena, ":(top,literal){s}", .{path}));
        if (paths.len == 0) return .{ .ok = false, .text = "nothing to commit" };
        const patch_bytes = self.read(arena, argv.items) catch |err| switch (err) {
            error.GitFailed => return self.commitPaths(arena, message, paths),
            else => |e| return e,
        };
        const chosen = try diff.withoutHunks(arena, patch_bytes, left_out);
        if (chosen.matched.len != left_out.len) return .{ .ok = false, .text = lines_changed };
        if (chosen.partial.len == 0 and chosen.emptied.len == 0) return self.commitPaths(arena, message, paths);

        var whole: std.ArrayList([]const u8) = .empty;
        for (paths) |path| {
            if (matchesExactly(path, chosen.partial) or matchesExactly(path, chosen.emptied)) continue;
            try whole.append(arena, path);
        }
        if (whole.items.len == 0 and chosen.partial.len == 0) return .{ .ok = false, .text = "nothing to commit" };

        const dir = try std.fs.path.join(arena, &.{ try self.gitDir(arena), "gitte" });
        const patch_file = try std.fs.path.join(arena, &.{ dir, "selection.patch" });
        std.Io.Dir.cwd().createDirPath(self.io, dir) catch return .{ .ok = false, .text = "the selection could not be written" };

        if (try self.stagedApart(arena, paths)) return .{ .ok = false, .text = staged_apart };
        const kept = self.keepIndex(arena);
        const cleared = try self.act(arena, &.{ "git", "reset", "--quiet" });
        if (!cleared.ok) return self.settle(kept, cleared);
        const staged = try self.stage(arena, whole.items);
        if (staged.failed) |outcome| return self.settle(kept, outcome);
        if (chosen.partial.len > 0) {
            std.Io.Dir.cwd().writeFile(self.io, .{ .sub_path = patch_file, .data = chosen.patch }) catch
                return self.settle(kept, .{ .ok = false, .text = "the selection could not be written" });
            defer std.Io.Dir.cwd().deleteFile(self.io, patch_file) catch {};
            const applied = try self.act(arena, &.{ "git", "apply", "--cached", "--whitespace=nowarn", "--", patch_file });
            if (!applied.ok) return self.settle(kept, .{ .ok = false, .text = lines_changed });
        }
        return self.settle(kept, try self.act(arena, &.{ "git", "commit", "-m", message }));
    }

    fn read(self: Repo, arena: Allocator, argv: []const []const u8) Error![]u8 {
        return runWith(arena, self.io, self.root, self.env, argv, 0);
    }

    fn readAllowing(self: Repo, arena: Allocator, argv: []const []const u8, max_code: u8) Error![]u8 {
        return runWith(arena, self.io, self.root, self.env, argv, max_code);
    }

    fn has(self: Repo, arena: Allocator, ref: []const u8) Error!bool {
        return (try self.act(arena, &.{ "git", "show-ref", "--verify", "--quiet", ref })).ok;
    }

    pub fn openOperation(self: Repo, arena: Allocator) Error!?[]const u8 {
        if (try self.has(arena, "MERGE_HEAD")) return "merge";
        if (try self.has(arena, "REVERT_HEAD")) return "revert";
        if (try self.has(arena, "CHERRY_PICK_HEAD")) return "cherry-pick";
        const folders = [_]struct { []const u8, []const u8 }{
            .{ "sequencer", "revert or cherry-pick" },
            .{ "rebase-merge", "rebase" },
            .{ "rebase-apply", "rebase" },
        };
        for (folders) |folder| {
            const out = self.read(arena, &.{ "git", "rev-parse", "--path-format=absolute", "--git-path", folder[0] }) catch continue;
            const path = std.mem.trim(u8, out, "\r\n");
            if (path.len == 0) continue;
            if (std.Io.Dir.cwd().access(self.io, path, .{})) return folder[1] else |_| {}
        }
        return null;
    }

    fn blocked(self: Repo, arena: Allocator, path: []const u8) bool {
        var parts = std.mem.splitScalar(u8, path, '/');
        var walked: std.ArrayList(u8) = .empty;
        walked.appendSlice(arena, self.root) catch return true;
        while (parts.next()) |part| {
            walked.append(arena, '/') catch return true;
            walked.appendSlice(arena, part) catch return true;
            const last = parts.peek() == null;
            const stat = std.Io.Dir.cwd().statFile(self.io, walked.items, .{ .follow_symlinks = false }) catch return false;
            if (last) {
                if (stat.kind != .directory) return false;
                var dir = std.Io.Dir.cwd().openDir(self.io, walked.items, .{ .iterate = true }) catch return true;
                defer dir.close(self.io);
                var entries = dir.iterate();
                const first = entries.next(self.io) catch return true;
                return first != null;
            }
            if (stat.kind != .directory) return true;
        }
        return false;
    }

    fn act(self: Repo, arena: Allocator, argv: []const []const u8) Error!Outcome {
        const result = try std.process.run(arena, self.io, .{
            .argv = argv,
            .cwd = .{ .path = self.root },
            .environ_map = self.env,
        });
        const ok = switch (result.term) {
            .exited => |code| code == 0,
            else => false,
        };
        const output = if (std.mem.trim(u8, result.stderr, "\r\n ").len > 0) result.stderr else result.stdout;
        return .{ .ok = ok, .text = if (ok) "" else explain(output) };
    }

    pub fn open(arena: Allocator, io: Io, env: ?*const std.process.Environ.Map, cwd: []const u8) Error!Repo {
        std.Io.Dir.cwd().access(io, cwd, .{}) catch return error.NoSuchFolder;
        if (env) |known| {
            if (try discover(arena, io, known, cwd)) |found| return found;
        }
        const out = run(arena, io, cwd, &.{ "git", "rev-parse", "--show-toplevel" }) catch |err| switch (err) {
            error.GitFailed => return error.NotARepository,
            error.FileNotFound => return error.GitMissing,
            else => |e| return e,
        };
        return .{ .io = io, .root = std.mem.trim(u8, out, "\r\n") };
    }

    pub fn log(self: Repo, arena: Allocator, limit: u32) Error![]Commit {
        var job = self.logJob(limit);
        defer job.drop(self.io);
        return self.logFrom(arena, &job);
    }

    fn logJob(self: Repo, limit: u32) Job {
        var limit_buf: [16]u8 = undefined;
        const limit_arg = std.fmt.bufPrint(&limit_buf, "{d}", .{limit}) catch unreachable;
        return .start(self.io, self.root, self.env, &.{
            "git", "log",     "--exclude=refs/stash", "--all", "--date-order", "--decorate=full",
            "-n",  limit_arg, log_format,             "HEAD",
        });
    }

    fn logFrom(self: Repo, arena: Allocator, job: *Job) Error![]Commit {
        const out = job.finish(arena, self.io) catch |err| switch (err) {
            error.GitFailed => return &.{},
            else => |e| return e,
        };
        return parseLog(arena, out);
    }

    const first_page = 300;

    pub fn search(self: Repo, arena: Allocator, query: []const u8, depth: u32, limit: usize) Error![]Commit {
        var whole = self.logJob(depth);
        defer whole.drop(self.io);
        var found: std.ArrayList(Commit) = .empty;
        if (depth > first_page) {
            var early = self.logJob(first_page);
            defer early.drop(self.io);
            for (try self.logFrom(arena, &early)) |entry| {
                if (found.items.len >= limit) return found.items;
                if (matches(entry, query)) try found.append(arena, entry);
            }
            if (found.items.len >= limit) return found.items;
            found.clearRetainingCapacity();
        }
        for (try self.logFrom(arena, &whole)) |entry| {
            if (found.items.len >= limit) break;
            if (matches(entry, query)) try found.append(arena, entry);
        }
        return found.items;
    }

    pub fn logOfFile(self: Repo, arena: Allocator, path: []const u8, limit: u32) Error![]Commit {
        var limit_buf: [16]u8 = undefined;
        const limit_arg = std.fmt.bufPrint(&limit_buf, "{d}", .{limit}) catch unreachable;
        const spec = try std.fmt.allocPrint(arena, ":(top,literal){s}", .{path});
        var job: Job = .start(self.io, self.root, self.env, &.{
            "git", "log",     "--exclude=refs/stash", "--all", "--date-order", "--decorate=full",
            "-n",  limit_arg, log_format,             "HEAD",  "--",           spec,
        });
        defer job.drop(self.io);
        return self.logFrom(arena, &job);
    }

    pub const Touched = struct { commits: []Commit, hashes: []const []const u8 };

    pub fn touching(self: Repo, arena: Allocator, path: []const u8, depth: u32) Error!Touched {
        var whole = self.logJob(depth);
        defer whole.drop(self.io);
        const hashes = try self.fileHistory(arena, path, depth);
        return .{ .commits = try self.logFrom(arena, &whole), .hashes = hashes };
    }

    pub fn gitDir(self: Repo, arena: Allocator) Error![]const u8 {
        if (self.git_dir) |known| return known;
        if (self.home) |known| return known;
        const out = try self.read(arena, &.{ "git", "rev-parse", "--absolute-git-dir" });
        return std.mem.trim(u8, out, "\r\n");
    }

    pub fn resolve(self: Repo, arena: Allocator, revision: []const u8) Error!?[]const u8 {
        if (revision.len == 0 or revision[0] == '-' or revision[0] == '^') return null;
        if (isHash(revision)) return self.commitOf(arena, revision);
        if (std.mem.findAny(u8, revision, "~^")) |cut| {
            if (cut > 0 and std.mem.findAny(u8, revision[0..cut], "@{:") == null) {
                const stem = try self.resolve(arena, revision[0..cut]) orelse return null;
                return self.commitOf(arena, try std.fmt.allocPrint(arena, "{s}{s}", .{ stem, revision[cut..] }));
            }
        }
        for ([_][]const u8{ "refs/heads/", "refs/remotes/" }) |prefix| {
            const ref = try std.fmt.allocPrint(arena, "{s}{s}", .{ prefix, revision });
            if (try self.has(arena, ref)) return self.commitOf(arena, ref);
        }
        if (isHex(revision) and revision.len >= 4) {
            const prefix = try std.fmt.allocPrint(arena, "--disambiguate={s}", .{revision});
            const listed = self.read(arena, &.{ "git", "rev-parse", prefix }) catch "";
            var found: ?[]const u8 = null;
            var objects = std.mem.tokenizeAny(u8, listed, "\r\n");
            while (objects.next()) |object| {
                const commit = try self.commitOf(arena, object) orelse continue;
                if (found != null) return null;
                found = commit;
            }
            if (found) |commit| return commit;
        }
        return self.commitOf(arena, revision);
    }

    fn commitOf(self: Repo, arena: Allocator, name: []const u8) Error!?[]const u8 {
        const commit = try std.fmt.allocPrint(arena, "{s}^{{commit}}", .{name});
        const out = self.read(arena, &.{
            "git", "rev-parse", "--verify", "--quiet", "--end-of-options", commit,
        }) catch |err| switch (err) {
            error.GitFailed => return null,
            else => |e| return e,
        };
        const hash = std.mem.trim(u8, out, "\r\n");
        return if (isHash(hash)) hash else null;
    }

    pub fn worktrees(self: Repo, arena: Allocator) Error![]Worktree {
        const out = try self.read(arena, &.{ "git", "worktree", "list", "--porcelain" });
        const list = try parseWorktrees(arena, out);
        const jobs = try arena.alloc(Job, list.len);
        for (jobs) |*job| job.* = .{};
        defer for (jobs) |*job| job.drop(self.io);
        for (list, jobs) |wt, *job| {
            if (!wt.bare) job.* = .start(self.io, wt.path, self.env, &status_argv);
        }
        for (list, jobs) |*wt, *job| {
            if (job.child == null) continue;
            wt.status = parseStatus(job.finish(arena, self.io) catch continue);
        }
        return list;
    }

    pub const Overview = struct { worktree: Worktree, changes: Details, stashes: []Commit, merge: Merge };

    pub fn overview(self: Repo, arena: Allocator) Error!Overview {
        var current: Job = .start(self.io, self.root, self.env, &status_argv);
        defer current.drop(self.io);
        var changing: ChangeJobs = .start(self);
        defer changing.drop(self.io);
        var stashed: Job = if (self.mayHaveStashes(arena)) .start(self.io, self.root, self.env, &stash_argv) else .{};
        defer stashed.drop(self.io);
        const worktree = self.worktreeFrom(try current.finish(arena, self.io));
        const changed = try self.finishChanges(arena, &changing);
        const stash_list: []Commit = if (stashed.child == null and stashed.failure == null) &.{} else if (stashed.finish(arena, self.io)) |out| try parseStashes(arena, out) else |err| switch (err) {
            error.GitFailed => &.{},
            else => |e| return e,
        };
        return .{ .worktree = worktree, .changes = changed, .stashes = stash_list, .merge = try self.mergeState(arena) };
    }

    pub const Listing = struct { worktrees: []Worktree, local: []Branch, remote_only: []Branch };

    pub fn listing(self: Repo, arena: Allocator) Error!Listing {
        var named: Job = .start(self.io, self.root, self.env, &refs_argv);
        defer named.drop(self.io);
        const list = if (self.onlyWorktree(arena)) alone: {
            const single = try arena.alloc(Worktree, 1);
            single[0] = try self.currentWorktree(arena);
            break :alone single;
        } else try self.worktrees(arena);
        const refs = try splitRefs(arena, try named.finish(arena, self.io));
        const local = try parseBranches(arena, refs.heads);
        return .{ .worktrees = list, .local = local, .remote_only = try parseRemoteBranches(arena, refs.remotes, local) };
    }

    pub fn currentWorktree(self: Repo, arena: Allocator) Error!Worktree {
        return self.worktreeFrom(try self.read(arena, &status_argv));
    }

    fn worktreeFrom(self: Repo, out: []const u8) Worktree {
        var current: Worktree = .{ .path = self.root, .status = parseStatus(out) };
        var lines = std.mem.tokenizeAny(u8, out, "\r\n");
        while (lines.next()) |line| {
            if (line[0] != '#') break;
            if (std.mem.cutPrefix(u8, line, "# branch.oid ")) |oid| {
                current.head = if (std.mem.eql(u8, oid, "(initial)")) unborn_head else oid;
            } else if (std.mem.cutPrefix(u8, line, "# branch.head ")) |name| {
                if (!std.mem.eql(u8, name, "(detached)")) current.branch = name;
            }
        }
        return current;
    }

    pub fn snapshot(self: Repo, arena: Allocator, limit: u32, scope: Snapshot.Scope) Error!Snapshot {
        return self.snapshotFrom(arena, limit, scope, null);
    }

    pub fn snapshotFrom(self: Repo, arena: Allocator, limit: u32, scope: Snapshot.Scope, recorded: ?Tape) Error!Snapshot {
        const replay: ?Tape = if (self.home != null and scope == .first_frame) recorded else null;
        var limit_buf: [16]u8 = undefined;
        const limit_arg = std.fmt.bufPrint(&limit_buf, "{d}", .{limit}) catch unreachable;
        var logged: Job = .from(self, replay, .log, &.{
            "git", "log",     "--exclude=refs/stash", "--all", "--date-order", "--decorate=full",
            "-n",  limit_arg, log_format,             "HEAD",
        });
        defer logged.drop(self.io);
        var current: Job = .from(self, replay, .status, &status_argv);
        defer current.drop(self.io);
        var changing: ChangeJobs = if (replay) |tape| .{
            .others = .{ .canned = tape.get(.untracked) },
            .against_head = .{ .canned = tape.get(.tracked) },
        } else .start(self);
        defer changing.drop(self.io);
        var shown: Job = .from(self, replay, .shown, &(show_argv ++ .{ "--end-of-options", "HEAD" }));
        defer shown.drop(self.io);
        var listed: Job = .from(self, replay, .worktrees, &.{ "git", "worktree", "list", "--porcelain" });
        defer listed.drop(self.io);
        var named: Job = .from(self, replay, .refs, &refs_argv);
        defer named.drop(self.io);
        const stash_asked = replay != null or self.mayHaveStashes(arena);
        var stashed: Job = if (stash_asked) .from(self, replay, .stashes, &stash_argv) else .{};
        defer stashed.drop(self.io);
        var settings: Job = if (replay != null) .{ .canned = "" } else .start(self.io, self.root, self.env, &.{ "git", "config", "--list", "-z" });
        defer settings.drop(self.io);
        var located: Job = if (self.home == null) .start(self.io, self.root, self.env, &.{ "git", "rev-parse", "--absolute-git-dir" }) else .{};
        defer located.drop(self.io);

        const list = try parseWorktrees(arena, try listed.finish(arena, self.io));
        const jobs = try arena.alloc(Job, list.len);
        for (jobs) |*job| job.* = .{};
        defer for (jobs) |*job| job.drop(self.io);
        var late = false;
        for (list, jobs) |wt, *job| {
            if (wt.bare or std.mem.eql(u8, wt.path, self.root)) continue;
            if (scope == .first_frame) late = true else job.* = .start(self.io, wt.path, self.env, &status_argv);
        }

        const in_merge = try self.merging(arena);
        const refs = try splitRefs(arena, try named.finish(arena, self.io));
        const local = try parseBranches(arena, refs.heads);
        const remote = try parseRemoteBranches(arena, refs.remotes, local);
        const commits = try parseLog(arena, logged.finish(arena, self.io) catch |err| switch (err) {
            error.GitFailed => "",
            else => |e| return e,
        });
        const stash_list = try parseStashes(arena, stashed.finish(arena, self.io) catch |err| switch (err) {
            error.GitFailed => "",
            else => |e| return e,
        });
        const config: ?[]const u8 = settings.finish(arena, self.io) catch |err| switch (err) {
            error.GitFailed => null,
            else => |e| return e,
        };
        const remote_heads: ?[]const u8 = refs.pointing;
        const git_dir: ?[]const u8 = self.home orelse if (located.finish(arena, self.io)) |out| std.mem.trim(u8, out, "\r\n") else |_| null;
        const own_status: ?[]const u8 = current.finish(arena, self.io) catch null;
        const head: ?Details = if (shown.finish(arena, self.io)) |out| parseDetails(arena, out) catch null else |_| null;
        const changed: ?Details = self.finishChanges(arena, &changing) catch null;
        for (list, jobs) |*wt, *job| {
            if (wt.bare) continue;
            if (std.mem.eql(u8, wt.path, self.root)) {
                if (own_status) |out| wt.status = parseStatus(out);
            } else if (!late) {
                wt.status = parseStatus(job.finish(arena, self.io) catch continue);
            }
        }
        const merge: Merge = if (in_merge) try self.mergeState(arena) else .{};
        var tape: ?Tape = null;
        if (replay == null and scope == .everything) record: {
            var fresh: Tape = .{};
            fresh.set(.log, logged.seen orelse break :record);
            fresh.set(.status, current.seen orelse break :record);
            fresh.set(.tracked, changing.against_head.seen orelse break :record);
            fresh.set(.untracked, changing.others.seen orelse break :record);
            fresh.set(.shown, shown.seen orelse break :record);
            fresh.set(.worktrees, listed.seen orelse break :record);
            fresh.set(.refs, named.seen orelse break :record);
            fresh.set(.stashes, stashed.seen orelse if (stash_asked) break :record else "");
            tape = fresh;
        }
        return .{
            .tape = tape,
            .replayed = replay != null,
            .merge = merge,
            .worktrees = list,
            .branches = local,
            .remotes = remote,
            .commits = commits,
            .stashes = stash_list,
            .config = config,
            .remote_heads = remote_heads,
            .git_dir = git_dir,
            .changes = changed,
            .head = head,
            .late = late,
        };
    }

    pub fn otherStatuses(self: Repo, arena: Allocator, known: []const Worktree) Error![]Worktree {
        const list = try arena.dupe(Worktree, known);
        const jobs = try arena.alloc(Job, list.len);
        for (jobs) |*job| job.* = .{};
        defer for (jobs) |*job| job.drop(self.io);
        for (list, jobs) |wt, *job| {
            if (wt.bare or std.mem.eql(u8, wt.path, self.root)) continue;
            job.* = .start(self.io, wt.path, self.env, &status_argv);
        }
        for (list, jobs) |*wt, *job| {
            if (job.child == null and job.failure == null) continue;
            wt.status = parseStatus(job.finish(arena, self.io) catch continue);
        }
        return list;
    }

    pub fn stashes(self: Repo, arena: Allocator) Error![]Commit {
        if (!self.mayHaveStashes(arena)) return &.{};
        const out = self.read(arena, &stash_argv) catch |err| switch (err) {
            error.GitFailed => return &.{},
            else => |e| return e,
        };
        return parseStashes(arena, out);
    }

    fn parseStashes(arena: Allocator, out: []const u8) Allocator.Error![]Commit {
        const list = try parseLog(arena, out);
        for (list) |*stash| {
            stash.kind = .stash;
            stash.parents = stash.parents[0..@min(stash.parents.len, 1)];
            stash.refs = &stash_refs;
            stash.subject = try stashSubject(arena, stash.subject);
        }
        return list;
    }

    pub fn branches(self: Repo, arena: Allocator) Error![]Branch {
        return parseBranches(arena, try self.read(arena, &branches_argv));
    }

    pub fn remoteBranches(self: Repo, arena: Allocator, local: []const Branch) Error![]Branch {
        return parseRemoteBranches(arena, try self.read(arena, &remotes_argv), local);
    }

    pub fn changes(self: Repo, arena: Allocator) Error!Details {
        var jobs: ChangeJobs = .start(self);
        defer jobs.drop(self.io);
        return self.finishChanges(arena, &jobs);
    }

    fn finishChanges(self: Repo, arena: Allocator, jobs: *ChangeJobs) Error!Details {
        var files: std.ArrayList(FileChange) = .empty;
        const tracked = jobs.against_head.finish(arena, self.io) catch |err| switch (err) {
            error.GitFailed => try self.read(arena, &.{
                "git", "diff", "--numstat", "-z", "--no-renames", try self.base(arena), "--",
            }),
            else => |e| return e,
        };
        var records = std.mem.tokenizeScalar(u8, tracked, 0);
        while (records.next()) |record| try parseNumstatLine(arena, record, &files);

        const untracked = try jobs.others.finish(arena, self.io);
        var paths = std.mem.tokenizeScalar(u8, untracked, 0);
        while (paths.next()) |path| {
            try files.append(arena, .{ .added = self.lineCount(arena, path), .deleted = 0, .path = path });
        }
        return .{ .author = "", .email = "", .date = "", .message = "", .files = try files.toOwnedSlice(arena) };
    }

    fn base(self: Repo, arena: Allocator) Error![]const u8 {
        const born = try self.act(arena, &.{ "git", "rev-parse", "--verify", "--quiet", "HEAD" });
        if (born.ok) return "HEAD";
        const empty = try self.read(arena, &.{ "git", "hash-object", "-t", "tree", "/dev/null" });
        return std.mem.trim(u8, empty, "\r\n ");
    }

    fn lineCount(self: Repo, arena: Allocator, path: []const u8) ?u32 {
        const full = std.fs.path.join(arena, &.{ self.root, path }) catch return null;
        const bytes = std.Io.Dir.cwd().readFileAlloc(self.io, full, arena, .limited(count_limit)) catch return null;
        return countLines(bytes);
    }

    pub fn changedPaths(self: Repo, arena: Allocator, target: ?[]const u8) Error![]const []const u8 {
        var paths: std.ArrayList([]const u8) = .empty;
        if (target) |revision| {
            const out = if (isRange(revision))
                try self.read(arena, &.{ "git", "diff", "--name-only", "-z", "--end-of-options", revision, "--" })
            else
                try self.read(arena, &.{
                    "git", "show", "--name-only", "-z", "--format=", "--diff-merges=first-parent", "--end-of-options", revision, "--",
                });
            var names = std.mem.tokenizeScalar(u8, out, 0);
            while (names.next()) |name| try paths.append(arena, name);
            return paths.items;
        }
        const tracked = try self.read(arena, &.{
            "git", "diff", "--name-only", "-z", "--no-renames", try self.base(arena), "--",
        });
        var names = std.mem.tokenizeScalar(u8, tracked, 0);
        while (names.next()) |name| try paths.append(arena, name);
        const untracked = try self.read(arena, &.{
            "git", "ls-files", "--others", "--exclude-standard", "-z",
        });
        var others = std.mem.tokenizeScalar(u8, untracked, 0);
        while (others.next()) |name| try paths.append(arena, name);
        return paths.items;
    }

    pub fn hasChanges(self: Repo, arena: Allocator) Error!bool {
        const out = try self.read(arena, &.{ "git", "status", "--porcelain" });
        return std.mem.trim(u8, out, "\r\n ").len > 0;
    }

    pub fn isRevision(self: Repo, arena: Allocator, revision: []const u8) Error!bool {
        if (revision.len == 0 or revision[0] == '-') return false;
        const separator: []const u8 = if (std.mem.find(u8, revision, "...") != null) "..." else "..";
        var sides = std.mem.splitSequence(u8, revision, separator);
        while (sides.next()) |side| {
            if (side.len == 0) continue;
            const commit = try std.fmt.allocPrint(arena, "{s}^{{commit}}", .{side});
            _ = self.read(arena, &.{
                "git", "rev-parse", "--verify", "--quiet", "--end-of-options", commit,
            }) catch |err| switch (err) {
                error.GitFailed => return false,
                else => |e| return e,
            };
        }
        return true;
    }

    pub fn patch(self: Repo, arena: Allocator, target: ?[]const u8, only: []const []const u8) Error![]const u8 {
        var argv: std.ArrayList([]const u8) = .empty;
        if (target) |revision| {
            if (isRange(revision)) {
                try argv.appendSlice(arena, &.{ "git", "diff", "--no-color", "--no-ext-diff", "--src-prefix=a/", "--dst-prefix=b/", "--patch", "--end-of-options", revision, "--" });
            } else {
                try argv.appendSlice(arena, &.{
                    "git",       "show",                       "--no-color",       "--no-ext-diff", "--src-prefix=a/", "--dst-prefix=b/", "--patch",
                    "--format=", "--diff-merges=first-parent", "--end-of-options", revision,        "--",
                });
            }
        } else {
            try argv.appendSlice(arena, &.{
                "git", "diff", "--no-color", "--no-ext-diff", "--src-prefix=a/", "--dst-prefix=b/", "--patch", "--no-renames", "--no-textconv", "HEAD", "--",
            });
        }
        const base_at = argv.items.len - 2;
        for (only) |path| try argv.append(arena, try std.fmt.allocPrint(arena, ":(top,literal){s}", .{path}));
        if (target != null) return self.read(arena, argv.items);

        var others: Job = .start(self.io, self.root, self.env, &.{ "git", "ls-files", "--others", "--exclude-standard", "-z" });
        defer others.drop(self.io);
        var against_head: Job = .start(self.io, self.root, self.env, argv.items);
        defer against_head.drop(self.io);

        var out: std.ArrayList(u8) = .empty;
        try out.appendSlice(arena, against_head.finish(arena, self.io) catch |err| switch (err) {
            error.GitFailed => unborn: {
                argv.items[base_at] = try self.base(arena);
                break :unborn try self.read(arena, argv.items);
            },
            else => |e| return e,
        });

        const untracked = try others.finish(arena, self.io);
        var paths = std.mem.tokenizeScalar(u8, untracked, 0);
        while (paths.next()) |path| {
            if (only.len > 0 and !matchesAny(path, only)) continue;
            const added = try self.readAllowing(arena, &.{
                "git", "diff", "--no-color", "--no-ext-diff", "--src-prefix=a/", "--dst-prefix=b/", "--no-index", "--patch", "--", "/dev/null", path,
            }, 1);
            try out.appendSlice(arena, added);
        }
        return out.toOwnedSlice(arena);
    }

    pub const details_limit = 8 * 1024 * 1024;

    pub fn detailsRaw(self: Repo, gpa: Allocator, hash: []const u8) Error![]u8 {
        if (hash.len == 0 or hash[0] == '-') return error.GitFailed;
        var job: Job = .start(self.io, self.root, self.env, &(show_argv ++ .{ "--end-of-options", hash }));
        defer job.drop(self.io);
        return job.finishWithin(gpa, self.io, .limited(details_limit));
    }

    pub fn details(self: Repo, arena: Allocator, hash: []const u8) Error!Details {
        if (hash.len == 0 or hash[0] == '-') return error.GitFailed;
        return parseDetails(arena, try self.read(arena, &(show_argv ++ .{ "--end-of-options", hash })));
    }
};

const show_argv = [_][]const u8{ "git", "show", "--numstat", "--diff-merges=first-parent", "--date=format:%Y-%m-%d %H:%M", show_format };
const merge_argv = [_][]const u8{ "git", "show-ref", "--verify", "--quiet", "MERGE_HEAD" };
const status_argv = [_][]const u8{ "git", "status", "--porcelain=v2", "--branch", "--untracked-files=all" };
const stash_argv = [_][]const u8{ "git", "log", "-g", "--first-parent", log_format, "refs/stash", "--" };
const refs_argv = [_][]const u8{
    "git",                                                                                                                       "for-each-ref", "--sort=-committerdate",
    "--format=%(refname)\x1f%(HEAD)\x1f%(objectname)\x1f%(upstream:lstrip=2)\x1f%(upstream:track,nobracket)\x1f%(symref:short)", "refs/heads",   "refs/remotes",
};

const Refs = struct { heads: []const u8, remotes: []const u8, pointing: []const u8 };

fn splitRefs(arena: Allocator, bytes: []const u8) Allocator.Error!Refs {
    var heads: std.ArrayList(u8) = .empty;
    var remotes: std.ArrayList(u8) = .empty;
    var pointing: std.ArrayList(u8) = .empty;
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        var fields = std.mem.splitSequence(u8, line, field_sep);
        const ref = fields.next() orelse continue;
        const marker = fields.next() orelse continue;
        const hash = fields.next() orelse continue;
        const upstream = fields.next() orelse "";
        const track = fields.next() orelse "";
        const symref = fields.next() orelse "";
        if (std.mem.cutPrefix(u8, ref, "refs/heads/")) |name| {
            for ([_][]const u8{ marker, field_sep, name, field_sep, hash, field_sep, upstream, field_sep, track, "\n" }) |part| try heads.appendSlice(arena, part);
        } else if (std.mem.cutPrefix(u8, ref, "refs/remotes/")) |name| {
            for ([_][]const u8{ name, field_sep, hash, "\n" }) |part| try remotes.appendSlice(arena, part);
            if (std.mem.endsWith(u8, name, "/HEAD") and std.mem.countScalar(u8, name, '/') == 1) {
                for ([_][]const u8{ ref, field_sep, symref, "\n" }) |part| try pointing.appendSlice(arena, part);
            }
        }
    }
    return .{ .heads = heads.items, .remotes = remotes.items, .pointing = pointing.items };
}

const branches_argv = [_][]const u8{ "git", "for-each-ref", "--sort=-committerdate", branch_format, "refs/heads" };
const remotes_argv = [_][]const u8{
    "git",                                           "for-each-ref", "--sort=-committerdate",
    "--format=%(refname:lstrip=2)\x1f%(objectname)", "refs/remotes",
};

pub const Snapshot = struct {
    merge: Merge = .{},
    worktrees: []Worktree,
    branches: []Branch,
    remotes: []Branch,
    commits: []Commit,
    stashes: []Commit,
    config: ?[]const u8,
    remote_heads: ?[]const u8,
    git_dir: ?[]const u8,
    changes: ?Details,
    head: ?Details,
    late: bool,
    tape: ?Tape = null,
    replayed: bool = false,

    pub const Scope = enum { everything, first_frame };
};

const ChangeJobs = struct {
    others: Job,
    against_head: Job,

    fn start(repo: Repo) ChangeJobs {
        return .{
            .others = .start(repo.io, repo.root, repo.env, &.{ "git", "ls-files", "--others", "--exclude-standard", "-z" }),
            .against_head = .start(repo.io, repo.root, repo.env, &.{ "git", "diff", "--numstat", "-z", "--no-renames", "HEAD", "--" }),
        };
    }

    fn drop(jobs: *ChangeJobs, io: Io) void {
        jobs.others.drop(io);
        jobs.against_head.drop(io);
    }
};

pub const Tape = struct {
    parts: [count][]const u8 = @splat(""),

    pub const Part = enum { log, status, tracked, untracked, shown, worktrees, refs, stashes, note };
    pub const commits = 300;
    const count = 9;
    const header = "gitte start\n" ++ log_format ++ "\n" ++ show_format ++ "\n" ++ refs_argv[3] ++ "\n";
    const largest = 16 << 20;

    pub fn get(tape: Tape, part: Part) []const u8 {
        return tape.parts[@backingInt(part)];
    }

    pub fn set(tape: *Tape, part: Part, bytes: []const u8) void {
        tape.parts[@backingInt(part)] = bytes;
    }

    fn firstCommits(bytes: []const u8) []const u8 {
        var seen: usize = 0;
        for (bytes, 0..) |byte, index| {
            if (byte != 0) continue;
            seen += 1;
            if (seen == commits * 7) return bytes[0 .. index + 1];
        }
        return bytes;
    }

    pub fn encode(tape: Tape, arena: Allocator) Allocator.Error![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        try out.appendSlice(arena, header);
        for (tape.parts, 0..) |part, index| {
            const bytes = if (index == @backingInt(Part.log)) firstCommits(part) else part;
            try out.print(arena, "{d}\n", .{bytes.len});
            try out.appendSlice(arena, bytes);
        }
        return out.items;
    }

    pub fn decode(bytes: []const u8) ?Tape {
        var rest = std.mem.cutPrefix(u8, bytes, header) orelse return null;
        var tape: Tape = .{};
        for (&tape.parts) |*part| {
            const digits, const after = std.mem.cutScalar(u8, rest, '\n') orelse return null;
            const len = std.fmt.parseInt(usize, digits, 10) catch return null;
            if (len > after.len) return null;
            part.* = after[0..len];
            rest = after[len..];
        }
        return if (rest.len == 0) tape else null;
    }

    pub fn path(arena: Allocator, git_dir: []const u8) Allocator.Error![]const u8 {
        return std.fs.path.join(arena, &.{ git_dir, "gitte", "start" });
    }

    pub fn load(arena: Allocator, io: Io, git_dir: []const u8) ?Tape {
        const file = path(arena, git_dir) catch return null;
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, file, arena, .limited(largest)) catch return null;
        return decode(bytes);
    }

    pub fn save(tape: Tape, arena: Allocator, io: Io, git_dir: []const u8) void {
        const file = path(arena, git_dir) catch return;
        const bytes = tape.encode(arena) catch return;
        if (bytes.len > largest) return;
        std.Io.Dir.cwd().createDirPath(io, std.fs.path.dirname(file) orelse return) catch return;
        const draft = std.fmt.allocPrint(arena, "{s}.draft", .{file}) catch return;
        std.Io.Dir.cwd().writeFile(io, .{ .sub_path = draft, .data = bytes }) catch return;
        std.Io.Dir.renameAbsolute(draft, file, io) catch {};
    }
};

const Job = struct {
    child: ?std.process.Child = null,
    failure: ?std.process.SpawnError = null,
    canned: ?[]const u8 = null,
    seen: ?[]const u8 = null,

    fn from(repo: Repo, replay: ?Tape, part: Tape.Part, argv: []const []const u8) Job {
        if (replay) |tape| return .{ .canned = tape.get(part) };
        return .start(repo.io, repo.root, repo.env, argv);
    }

    fn start(io: Io, cwd: []const u8, env: ?*const std.process.Environ.Map, argv: []const []const u8) Job {
        const child = std.process.spawn(io, .{
            .argv = argv,
            .cwd = .{ .path = cwd },
            .environ_map = env,
            .stdin = .ignore,
            .stdout = .pipe,
            .stderr = .ignore,
        }) catch |err| return .{ .failure = err };
        return .{ .child = child };
    }

    fn finish(job: *Job, arena: Allocator, io: Io) Error![]u8 {
        return job.finishWithin(arena, io, .unlimited);
    }

    fn finishWithin(job: *Job, arena: Allocator, io: Io, limit: Io.Limit) Error![]u8 {
        if (job.canned) |bytes| {
            job.seen = bytes;
            return arena.dupe(u8, bytes);
        }
        if (job.failure) |err| return err;
        const child = &(job.child orelse return error.GitFailed);
        var buffer: [4096]u8 = undefined;
        var reader = child.stdout.?.readerStreaming(io, &buffer);
        const out = reader.interface.allocRemaining(arena, limit) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.GitFailed,
        };
        const term = child.wait(io) catch return error.GitFailed;
        job.child = null;
        switch (term) {
            .exited => |code| if (code != 0) return error.GitFailed,
            else => return error.GitFailed,
        }
        job.seen = out;
        return out;
    }

    fn drop(job: *Job, io: Io) void {
        if (job.child) |*child| child.kill(io);
        job.child = null;
    }
};

fn branchOf(name: []const u8, remote: []const u8) ?[]const u8 {
    if (name.len <= remote.len + 1 or !std.mem.startsWith(u8, name, remote) or name[remote.len] != '/') return null;
    return name[remote.len + 1 ..];
}

pub fn remoteHead(list: []const u8, ref: []const u8, remote: []const u8) ?[]const u8 {
    var lines = std.mem.tokenizeAny(u8, list, "\r\n");
    while (lines.next()) |line| {
        const name, const target = std.mem.cutScalar(u8, line, '\x1f') orelse continue;
        if (std.mem.eql(u8, name, ref)) return branchOf(target, remote);
    }
    return null;
}

test "the main branch of a remote is read from the listed remote heads" {
    const list = "refs/remotes/origin/HEAD\x1forigin/main\nrefs/remotes/fork/HEAD\x1ffork/release/1\n";
    try std.testing.expectEqualStrings("main", remoteHead(list, "refs/remotes/origin/HEAD", "origin").?);
    try std.testing.expectEqualStrings("release/1", remoteHead(list, "refs/remotes/fork/HEAD", "fork").?);
    try std.testing.expectEqual(null, remoteHead(list, "refs/remotes/other/HEAD", "other"));
}

fn sameKey(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    const first = std.mem.findScalar(u8, a, '.') orelse return std.ascii.eqlIgnoreCase(a, b);
    const last = std.mem.findScalarLast(u8, a, '.') orelse first;
    if (!std.ascii.eqlIgnoreCase(a[0..first], b[0..first])) return false;
    if (!std.ascii.eqlIgnoreCase(a[last..], b[last..])) return false;
    return std.mem.eql(u8, a[first..last], b[first..last]);
}

test "config keys compare like git compares them" {
    const list = "remote.pushdefault\nfork\x00branch.Fix.pushremote\nmine\x00core.sshcommand\nssh -i key\x00";
    try testing.expectEqualStrings("fork", configValue(list, "remote.pushDefault").?);
    try testing.expectEqualStrings("mine", configValue(list, "branch.Fix.pushRemote").?);
    try testing.expectEqual(null, configValue(list, "branch.fix.pushRemote"));
    try testing.expectEqualStrings("ssh -i key", configValue(list, "core.sshCommand").?);
}

pub fn configValue(list: []const u8, key: []const u8) ?[]const u8 {
    var found: ?[]const u8 = null;
    var entries = std.mem.tokenizeScalar(u8, list, 0);
    while (entries.next()) |entry| {
        const name, const value = std.mem.cutScalar(u8, entry, '\n') orelse .{ entry, "" };
        if (!sameKey(name, key)) continue;
        const text = std.mem.trim(u8, value, "\r\n ");
        found = if (text.len == 0) null else text;
    }
    return found;
}

test "a setting is read from the listed configuration and the last value wins" {
    const list = "core.bare\nfalse\x00branch.main.remote\nupstream\x00gitte.forge\ngitlab\x00branch.main.remote\norigin\x00empty.key\x00";
    try std.testing.expectEqualStrings("origin", configValue(list, "branch.main.remote").?);
    try std.testing.expectEqualStrings("gitlab", configValue(list, "gitte.forge").?);
    try std.testing.expectEqual(null, configValue(list, "empty.key"));
    try std.testing.expectEqual(null, configValue(list, "remote.origin.url"));
}

const branch_format = "--format=%(HEAD)\x1f%(refname:lstrip=2)\x1f%(objectname)\x1f%(upstream:lstrip=2)\x1f%(upstream:track,nobracket)";

pub fn stashSubject(arena: Allocator, subject: []const u8) Allocator.Error![]const u8 {
    if (std.mem.cutPrefix(u8, subject, "On ")) |rest| {
        _, const text = std.mem.cut(u8, rest, ": ") orelse return subject;
        return text;
    }
    if (std.mem.cutPrefix(u8, subject, "WIP on ")) |rest| {
        const branch, _ = std.mem.cutScalar(u8, rest, ':') orelse return subject;
        return std.fmt.allocPrint(arena, "changes set aside on {s}", .{branch});
    }
    return subject;
}

pub fn withStashes(arena: Allocator, commits: []const Commit, stashes: []const Commit) Allocator.Error![]Commit {
    var out: std.ArrayList(Commit) = try .initCapacity(arena, commits.len + stashes.len);
    for (commits) |commit| {
        for (stashes) |stash| {
            if (stash.parents.len == 1 and std.mem.eql(u8, stash.parents[0], commit.hash)) out.appendAssumeCapacity(stash);
        }
        out.appendAssumeCapacity(commit);
    }
    return out.toOwnedSlice(arena);
}

pub fn matchesPath(file: []const u8, given: []const u8) bool {
    var spec = given;
    while (std.mem.cutPrefix(u8, spec, "./")) |rest| spec = rest;
    spec = std.mem.trimEnd(u8, spec, "/");
    if (spec.len == 0) return false;
    if (std.mem.eql(u8, file, spec)) return true;
    if (file.len <= spec.len) return false;
    if (std.mem.startsWith(u8, file, spec) and file[spec.len] == '/') return true;
    return std.mem.endsWith(u8, file, spec) and file[file.len - spec.len - 1] == '/';
}

pub fn matchesAny(file: []const u8, given: []const []const u8) bool {
    for (given) |spec| {
        if (matchesPath(file, spec)) return true;
    }
    return false;
}

pub fn localName(branch: []const u8) []const u8 {
    const slash = std.mem.findScalar(u8, branch, '/') orelse return branch;
    return branch[slash + 1 ..];
}

pub fn worktreePath(arena: Allocator, root: []const u8, branch: []const u8) Allocator.Error![]const u8 {
    const slug = try arena.dupe(u8, branch);
    for (slug) |*byte| {
        if (byte.* == '/' or byte.* == ' ') byte.* = '-';
    }
    const parent = std.fs.path.dirname(root) orelse ".";
    return std.fmt.allocPrint(arena, "{s}{c}{s}-{s}", .{ parent, std.fs.path.sep, std.fs.path.basename(root), slug });
}

pub fn matches(commit: Commit, query: []const u8) bool {
    const text = std.mem.trim(u8, query, " ");
    if (text.len == 0) return true;
    if (commit.kind == .changes) return false;
    if (std.ascii.findIgnoreCase(commit.subject, text) != null) return true;
    if (std.ascii.findIgnoreCase(commit.author, text) != null) return true;
    if (std.ascii.startsWithIgnoreCase(commit.hash, text)) return true;
    for (commit.refs) |ref| {
        if (std.ascii.findIgnoreCase(ref.name, text) != null) return true;
    }
    return false;
}

pub fn explain(output: []const u8) []const u8 {
    if (std.mem.find(u8, output, "could not revert") != null) {
        return "later commits changed the same lines, this commit cannot be undone on its own";
    }
    if (std.mem.find(u8, output, "contains modified or untracked files") != null) {
        return "that worktree has uncommitted changes, commit or discard them first";
    }
    if (std.mem.find(u8, output, "is a main working tree") != null) {
        return "the main folder of the repository cannot be removed";
    }
    if (std.mem.find(u8, output, "is not a working tree") != null) return "there is no worktree at that folder";
    if (std.mem.find(u8, output, "without `workflow` scope") != null) {
        return "the login for git may not change workflows, it lacks the workflow scope";
    }
    if (std.mem.find(u8, output, "matches more than one") != null) {
        return "the remote has a tag and a branch that Git cannot tell apart, delete that tag on the remote";
    }
    if (std.mem.find(u8, output, "[rejected]") != null or std.mem.find(u8, output, "non-fast-forward") != null) {
        return "pull first, the remote is ahead";
    }
    if (std.mem.find(u8, output, "fast-forward") != null or std.mem.find(u8, output, "ivergent") != null) {
        return diverged;
    }
    if (std.mem.find(u8, output, "Automatic merge failed") != null) {
        return "merge stopped, fix the conflicts and commit";
    }
    if (std.mem.find(u8, output, "CONFLICT") != null) {
        return "it conflicts with your changes, fix the files by hand";
    }
    if (std.mem.find(u8, output, "not fully merged") != null) {
        return "that branch has commits that are nowhere else, merge it first";
    }
    if (std.mem.find(u8, output, "not something we can merge") != null) return "there is no branch with that name";
    if (std.mem.find(u8, output, "you have unmerged files") != null) return "finish or abort the merge first";
    if (std.mem.find(u8, output, "untracked working tree files would be overwritten") != null) {
        return "a file that git does not track here would be replaced, move it away first";
    }
    if (std.mem.find(u8, output, "Untracked working tree file") != null) return untracked_in_the_way;
    if (std.mem.find(u8, output, "would be overwritten") != null) {
        return "commit or discard your changes first";
    }
    if (std.mem.find(u8, output, "used by worktree") != null or std.mem.find(u8, output, "already checked out") != null) {
        return "that branch is open in another worktree";
    }
    if (std.mem.find(u8, output, "already exists") != null) return "a branch with that name already exists";
    if (std.mem.find(u8, output, "not a valid branch name") != null) return invalid_name;
    if (std.mem.find(u8, output, "invalid reference") != null) return "there is no branch with that name";
    if (std.mem.find(u8, output, "no merge to abort") != null or std.mem.find(u8, output, "MERGE_HEAD missing") != null) {
        return "no merge is in progress";
    }
    if (std.mem.find(u8, output, "no tracking information") != null) {
        return "nothing to pull yet, push first";
    }
    if (std.mem.find(u8, output, "nothing to commit") != null) return "nothing to commit";
    if (std.mem.find(u8, output, "Permission denied (") != null) {
        return "ssh could not sign in without asking, add the key to the ssh agent or run the command once in a terminal";
    }
    if (std.mem.find(u8, output, "Host key verification failed") != null) {
        return "ssh does not know this host yet, connect to it once in a terminal";
    }

    var last: []const u8 = "git failed";
    var lines = std.mem.tokenizeAny(u8, output, "\r\n");
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        if (line.len == 0) continue;
        if (std.mem.cutPrefix(u8, line, "fatal: ")) |text| return text;
        if (std.mem.cutPrefix(u8, line, "error: ")) |text| return text;
        last = line;
    }
    return last;
}

fn matchesExactly(path: []const u8, list: []const []const u8) bool {
    for (list) |entry| {
        if (std.mem.eql(u8, entry, path)) return true;
    }
    return false;
}

pub fn parseBlame(arena: Allocator, bytes: []const u8) Allocator.Error![]const Blame {
    var list: std.ArrayList(Blame) = .empty;
    var current: ?Blame = null;
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    while (lines.next()) |line| {
        if (current) |*entry| {
            if (line.len > 0 and line[0] == '\t') {
                try list.append(arena, entry.*);
                current = null;
            } else if (std.mem.cutPrefix(u8, line, "author ")) |name| {
                entry.author = try text_rules.clean(arena, name, .line);
            } else if (std.mem.cutPrefix(u8, line, "author-time ")) |seconds| {
                entry.time = std.fmt.parseInt(i64, seconds, 10) catch 0;
            } else if (std.mem.cutPrefix(u8, line, "summary ")) |subject| {
                entry.subject = try text_rules.clean(arena, subject, .line);
            }
            continue;
        }
        var words = std.mem.tokenizeScalar(u8, line, ' ');
        const hash = words.next() orelse continue;
        if (!isHash(hash)) continue;
        _ = words.next();
        const number = std.fmt.parseInt(u32, words.next() orelse continue, 10) catch continue;
        current = .{ .line = number, .hash = hash };
    }
    return list.items;
}

pub fn dayOf(seconds: i64) [10]u8 {
    const epoch: std.time.epoch.EpochSeconds = .{ .secs = @intCast(std.math.clamp(seconds, 0, 253402300799)) };
    const year_day = epoch.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    var buf: [10]u8 = undefined;
    _ = std.fmt.bufPrint(&buf, "{d:0>4}-{d:0>2}-{d:0>2}", .{ year_day.year, month_day.month.numeric(), month_day.day_index + 1 }) catch unreachable;
    return buf;
}

pub fn isRange(revision: []const u8) bool {
    return std.mem.find(u8, revision, "..") != null;
}

fn runWith(
    arena: Allocator,
    io: Io,
    cwd: []const u8,
    env: ?*const std.process.Environ.Map,
    argv: []const []const u8,
    max_code: u8,
) Error![]u8 {
    const result = try std.process.run(arena, io, .{ .argv = argv, .cwd = .{ .path = cwd }, .environ_map = env });
    switch (result.term) {
        .exited => |code| if (code > max_code) return error.GitFailed,
        else => return error.GitFailed,
    }
    return result.stdout;
}

pub fn run(arena: Allocator, io: Io, cwd: []const u8, argv: []const []const u8) Error![]u8 {
    return runWith(arena, io, cwd, null, argv, 0);
}

fn isHex(text: []const u8) bool {
    if (text.len == 0 or text.len > 64) return false;
    for (text) |char| {
        if (!std.ascii.isHex(char)) return false;
    }
    return true;
}

pub fn isHash(text: []const u8) bool {
    if (text.len != 40 and text.len != 64) return false;
    for (text) |char| {
        if (!std.ascii.isHex(char)) return false;
    }
    return true;
}

pub fn parseLog(arena: Allocator, bytes: []const u8) Allocator.Error![]Commit {
    var commits: std.ArrayList(Commit) = .empty;
    var fields = std.mem.splitScalar(u8, bytes, 0);
    while (true) {
        const hash = std.mem.trimStart(u8, fields.next() orelse break, "\r\n");
        const parents_raw = fields.next() orelse break;
        const author = fields.next() orelse break;
        const age = fields.next() orelse break;
        const date = fields.next() orelse break;
        const refs_raw = fields.next() orelse break;
        const subject = fields.next() orelse break;
        if (!isHash(hash)) break;

        var parents: std.ArrayList([]const u8) = .empty;
        var parent_it = std.mem.tokenizeScalar(u8, parents_raw, ' ');
        while (parent_it.next()) |parent| {
            if (isHash(parent)) try parents.append(arena, parent);
        }

        try commits.append(arena, .{
            .hash = hash,
            .parents = try parents.toOwnedSlice(arena),
            .author = try text_rules.clean(arena, author, .line),
            .age = try text_rules.clean(arena, std.mem.cutSuffix(u8, age, " ago") orelse age, .line),
            .date = try text_rules.clean(arena, date, .line),
            .refs = try parseRefs(arena, refs_raw),
            .subject = try text_rules.clean(arena, subject, .line),
        });
    }
    return commits.toOwnedSlice(arena);
}

pub fn parseRefs(arena: Allocator, raw: []const u8) Allocator.Error![]Ref {
    var refs: std.ArrayList(Ref) = .empty;
    var it = std.mem.splitSequence(u8, raw, ", ");
    while (it.next()) |entry| {
        if (std.mem.cutPrefix(u8, entry, "HEAD -> refs/heads/")) |branch| {
            try refs.append(arena, .{ .kind = .local, .name = branch, .head = true });
        } else if (std.mem.eql(u8, entry, "HEAD")) {
            try refs.append(arena, .{ .kind = .head, .name = entry, .head = true });
        } else if (std.mem.cutPrefix(u8, entry, "tag: refs/tags/")) |tag| {
            try refs.append(arena, .{ .kind = .tag, .name = tag });
        } else if (std.mem.cutPrefix(u8, entry, "refs/heads/")) |branch| {
            try refs.append(arena, .{ .kind = .local, .name = branch });
        } else if (std.mem.cutPrefix(u8, entry, "refs/remotes/")) |remote| {
            if (std.mem.endsWith(u8, remote, "/HEAD")) continue;
            try refs.append(arena, .{ .kind = .remote, .name = remote });
        }
    }
    return refs.toOwnedSlice(arena);
}

pub fn parseWorktrees(arena: Allocator, bytes: []const u8) Allocator.Error![]Worktree {
    var list: std.ArrayList(Worktree) = .empty;
    var current: ?Worktree = null;
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (line.len == 0) {
            if (current) |wt| try list.append(arena, wt);
            current = null;
            continue;
        }
        if (std.mem.cutPrefix(u8, line, "worktree ")) |path| {
            if (current) |wt| try list.append(arena, wt);
            current = .{ .path = path };
            continue;
        }
        const wt = if (current) |*c| c else continue;
        if (std.mem.cutPrefix(u8, line, "HEAD ")) |head| {
            wt.head = head;
        } else if (std.mem.cutPrefix(u8, line, "branch ")) |ref| {
            wt.branch = std.mem.cutPrefix(u8, ref, "refs/heads/") orelse ref;
        } else if (std.mem.eql(u8, line, "bare")) {
            wt.bare = true;
        }
    }
    if (current) |wt| try list.append(arena, wt);
    return list.toOwnedSlice(arena);
}

pub fn parseStatus(bytes: []const u8) Status {
    var status: Status = .{};
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        if (std.mem.cutPrefix(u8, line, "# branch.ab ")) |ab| {
            status.upstream = true;
            var parts = std.mem.tokenizeScalar(u8, ab, ' ');
            if (parts.next()) |ahead| status.ahead = parseCount(ahead);
            if (parts.next()) |behind| status.behind = parseCount(behind);
        } else if (line[0] != '#') {
            status.changes += 1;
        }
    }
    return status;
}

fn parseCount(text: []const u8) u32 {
    const digits = std.mem.trimStart(u8, text, "+-");
    return std.fmt.parseInt(u32, digits, 10) catch 0;
}

pub fn parseBranches(arena: Allocator, bytes: []const u8) Allocator.Error![]Branch {
    var list: std.ArrayList(Branch) = .empty;
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    while (lines.next()) |raw| {
        var fields = std.mem.splitSequence(u8, std.mem.trimEnd(u8, raw, "\r"), field_sep);
        const marker = fields.next() orelse continue;
        const name = fields.next() orelse continue;
        const hash = fields.next() orelse continue;
        var branch: Branch = .{
            .name = name,
            .hash = hash,
            .current = std.mem.eql(u8, marker, "*"),
            .upstream = fields.next() orelse "",
        };
        var track = std.mem.splitSequence(u8, fields.next() orelse "", ", ");
        while (track.next()) |part| {
            if (std.mem.cutPrefix(u8, part, "ahead ")) |count| branch.ahead = parseCount(count);
            if (std.mem.cutPrefix(u8, part, "behind ")) |count| branch.behind = parseCount(count);
        }
        try list.append(arena, branch);
    }
    return list.toOwnedSlice(arena);
}

pub fn parseRemoteBranches(arena: Allocator, bytes: []const u8, local: []const Branch) Allocator.Error![]Branch {
    var list: std.ArrayList(Branch) = .empty;
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    outer: while (lines.next()) |raw| {
        const name, const hash = std.mem.cut(u8, std.mem.trimEnd(u8, raw, "\r"), field_sep) orelse continue;
        _, const short = std.mem.cutScalar(u8, name, '/') orelse continue;
        if (std.mem.eql(u8, short, "HEAD")) continue;
        for (local) |branch| {
            if (std.mem.eql(u8, branch.upstream, name) or std.mem.eql(u8, branch.name, short)) continue :outer;
        }
        try list.append(arena, .{ .name = name, .hash = hash });
    }
    return list.toOwnedSlice(arena);
}

pub fn parseDetails(arena: Allocator, bytes: []const u8) Allocator.Error!Details {
    var fields = std.mem.splitScalar(u8, bytes, 0);
    const author = fields.next() orelse "";
    const email = fields.next() orelse "";
    const date = fields.next() orelse "";
    const message = std.mem.trim(u8, fields.next() orelse "", "\r\n ");
    const tail = fields.rest();

    var files: std.ArrayList(FileChange) = .empty;
    try parseNumstat(arena, tail, &files);
    return .{
        .author = try text_rules.clean(arena, author, .line),
        .email = try text_rules.clean(arena, email, .line),
        .date = try text_rules.clean(arena, date, .line),
        .message = try text_rules.clean(arena, message, .block),
        .files = try files.toOwnedSlice(arena),
    };
}

const Staged = struct {
    specs: []const []const u8,
    failed: ?Outcome = null,
};

pub const several_remotes = "there are several remotes and none is chosen for pushing, choose one with: git config remote.pushDefault NAME";

const unborn_head = "0000000000000000000000000000000000000000";

const count_limit = 8 * 1024 * 1024;

pub fn chooseRemote(remotes: []const u8) ?[]const u8 {
    var names = std.mem.tokenizeAny(u8, remotes, "\r\n");
    const first = names.next() orelse return null;
    var count: usize = 1;
    var origin = std.mem.eql(u8, first, "origin");
    while (names.next()) |name| {
        count += 1;
        if (std.mem.eql(u8, name, "origin")) origin = true;
    }
    if (count == 1) return first;
    return if (origin) "origin" else null;
}

pub fn countLines(bytes: []const u8) ?u32 {
    if (std.mem.findScalar(u8, bytes[0..@min(bytes.len, 8000)], 0) != null) return null;
    var lines: u32 = @intCast(std.mem.count(u8, bytes, "\n"));
    if (bytes.len > 0 and bytes[bytes.len - 1] != '\n') lines += 1;
    return lines;
}

fn parseNumstat(arena: Allocator, bytes: []const u8, files: *std.ArrayList(FileChange)) Allocator.Error!void {
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    while (lines.next()) |line| try parseNumstatLine(arena, line, files);
}

fn parseNumstatLine(arena: Allocator, line: []const u8, files: *std.ArrayList(FileChange)) Allocator.Error!void {
    var cols = std.mem.splitScalar(u8, line, '\t');
    const added = cols.next() orelse return;
    const deleted = cols.next() orelse return;
    const path = cols.rest();
    if (path.len == 0) return;
    try files.append(arena, .{
        .added = std.fmt.parseInt(u32, added, 10) catch null,
        .deleted = std.fmt.parseInt(u32, deleted, 10) catch null,
        .path = path,
    });
}

test "a file name with a line break stays one entry" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var files: std.ArrayList(FileChange) = .empty;
    try parseNumstatLine(arena_state.allocator(), "1\t0\tREADME\n1\t1\tsrc", &files);
    try testing.expectEqual(1, files.items.len);
    try testing.expectEqualStrings("README\n1\t1\tsrc", files.items[0].path);
}

const testing = std.testing;

test "parseLog reads commits with parents and refs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const c0 = "c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0";
    const c1 = "c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1";
    const c2 = "c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2";
    const c3 = "c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3";
    const bytes =
        c3 ++ "\x00" ++ c2 ++ " " ++ c1 ++ "\x00Ada\x002 hours ago\x002026-12-01T10:00:00+01:00\x00HEAD -> refs/heads/main, refs/remotes/gitlab/main, tag: refs/tags/v1.0, refs/stash\x00Merge feature\x00\n" ++
        c2 ++ "\x00" ++ c0 ++ "\x00Grace\x003 days ago\x002026-11-28T10:00:00+01:00\x00refs/heads/origin/login\x00Add login\x00\n" ++
        c1 ++ "\x00" ++ c0 ++ "\x00Ada\x004 days ago\x002026-11-27T10:00:00+01:00\x00\x00Fix typo\x00\n" ++
        c0 ++ "\x00\x00Ada\x005 days ago\x002026-11-26T10:00:00+01:00\x00\x00Initial commit\x00\n";
    const commits = try parseLog(arena, bytes);

    try testing.expectEqual(4, commits.len);
    try testing.expectEqualStrings(c3, commits[0].hash);
    try testing.expectEqual(2, commits[0].parents.len);
    try testing.expectEqualStrings(c1, commits[0].parents[1]);
    try testing.expectEqualStrings("2 hours", commits[0].age);
    try testing.expectEqualStrings("2026-12-01T10:00:00+01:00", commits[0].date);
    try testing.expectEqual(3, commits[0].refs.len);
    try testing.expect(commits[0].refs[0].head);
    try testing.expectEqualStrings("main", commits[0].refs[0].name);
    try testing.expectEqual(Ref.Kind.remote, commits[0].refs[1].kind);
    try testing.expectEqualStrings("gitlab/main", commits[0].refs[1].name);
    try testing.expectEqualStrings("origin/login", commits[1].refs[0].name);
    try testing.expectEqual(Ref.Kind.tag, commits[0].refs[2].kind);
    try testing.expectEqual(Ref.Kind.local, commits[1].refs[0].kind);
    try testing.expectEqual(0, commits[3].parents.len);
    try testing.expectEqualStrings("Initial commit", commits[3].subject);
}

test "parseWorktrees reads branch, detached and bare entries" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const bytes =
        "worktree /repo\nHEAD aaa\nbranch refs/heads/main\n\n" ++
        "worktree /repo-feature\nHEAD bbb\ndetached\n\n" ++
        "worktree /repo.git\nbare\n";
    const list = try parseWorktrees(arena, bytes);

    try testing.expectEqual(3, list.len);
    try testing.expectEqualStrings("main", list[0].branch.?);
    try testing.expectEqualStrings("repo-feature", list[1].name());
    try testing.expectEqual(null, list[1].branch);
    try testing.expect(list[2].bare);
}

test "parseStatus counts changes and reads ahead and behind" {
    const status = parseStatus(
        "# branch.oid abc\n# branch.head main\n# branch.upstream origin/main\n# branch.ab +2 -1\n" ++
            "1 .M N... 100644 100644 100644 a b src/main.zig\n? notes.txt\n",
    );
    try testing.expectEqual(2, status.changes);
    try testing.expectEqual(2, status.ahead);
    try testing.expectEqual(1, status.behind);
    try testing.expect(status.upstream);
}

test "parseDetails splits message and file changes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const bytes = "Ada\x00ada@example.com\x002026-12-01 10:00\x00Add graph\n\nWith lanes.\n\x00\n" ++
        "12\t3\tsrc/graph.zig\n-\t-\tassets/logo.png\n";
    const details = try parseDetails(arena, bytes);

    try testing.expectEqualStrings("Ada", details.author);
    try testing.expectEqualStrings("Add graph\n\nWith lanes.", details.message);
    try testing.expectEqual(2, details.files.len);
    try testing.expectEqual(12, details.files[0].added.?);
    try testing.expectEqual(null, details.files[1].added);
    try testing.expectEqualStrings("assets/logo.png", details.files[1].path);
}

test "parseBranches reads the distance to the upstream" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const bytes = "*\x1fmain\x1faaa\x1forigin/main\x1fahead 2\n" ++
        " \x1ffeature/coupons\x1fbbb\x1forigin/feature/coupons\x1fahead 1, behind 3\n" ++
        " \x1fspike\x1fccc\x1f\x1f\n";
    const list = try parseBranches(arena, bytes);

    try testing.expectEqual(3, list.len);
    try testing.expect(list[0].current);
    try testing.expectEqual(2, list[0].ahead);
    try testing.expectEqual(1, list[1].ahead);
    try testing.expectEqual(3, list[1].behind);
    try testing.expectEqualStrings("", list[2].upstream);
}

test "parseRemoteBranches keeps only branches without a local one" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const local = [_]Branch{
        .{ .name = "main", .hash = "aaa", .upstream = "origin/main" },
        .{ .name = "topic", .hash = "bbb" },
    };
    const bytes = "origin/HEAD\x1faaa\norigin/main\x1faaa\norigin/topic\x1fbbb\norigin/renovate/eslint\x1fccc\n";
    const list = try parseRemoteBranches(arena, bytes, &local);

    try testing.expectEqual(1, list.len);
    try testing.expectEqualStrings("origin/renovate/eslint", list[0].name);
}

test "withStashes puts each stash above the commit it was made on" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const commits = [_]Commit{
        .{ .hash = "b", .parents = &.{"a"}, .author = "", .age = "", .refs = &.{}, .subject = "second" },
        .{ .hash = "a", .parents = &.{}, .author = "", .age = "", .refs = &.{}, .subject = "first" },
    };
    const stashes = [_]Commit{
        .{ .hash = "s", .parents = &.{"a"}, .author = "", .age = "", .refs = &.{}, .subject = "saved", .kind = .stash },
    };
    const list = try withStashes(arena, &commits, &stashes);

    try testing.expectEqual(3, list.len);
    try testing.expectEqualStrings("b", list[0].hash);
    try testing.expectEqualStrings("s", list[1].hash);
    try testing.expectEqualStrings("a", list[2].hash);
}

test "stashSubject drops the prefix git adds" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try testing.expectEqualStrings("wip: gift wrapping", try stashSubject(arena, "On main: wip: gift wrapping"));
    try testing.expectEqualStrings("changes set aside on main", try stashSubject(arena, "WIP on main: 45439e2 fix: weekends"));
}

test "explain turns git output into one plain sentence" {
    try testing.expectEqualStrings(
        "pull first, the remote is ahead",
        explain("To origin.git\n ! [rejected]        main -> main (fetch first)\nerror: failed to push some refs\n"),
    );
    try testing.expectEqualStrings(
        "both sides changed, this needs a merge",
        explain("hint: Diverging branches can't be fast-forwarded\nfatal: Not possible to fast-forward, aborting.\n"),
    );
    try testing.expectEqualStrings("unable to access the remote", explain("fatal: unable to access the remote\n"));
    try testing.expectEqualStrings("hook said no", explain("running checks\nhook said no\n"));
}

test "explain names the cases of switch, branch and merge" {
    try testing.expectEqualStrings(
        "commit or discard your changes first",
        explain("error: Your local changes to the following files would be overwritten by checkout:\n\tsrc/a.ts\nAborting\n"),
    );
    try testing.expectEqualStrings(
        "that branch is open in another worktree",
        explain("fatal: 'feature/search' is already used by worktree at '/tmp/shop-search'\n"),
    );
    try testing.expectEqualStrings(
        "a branch with that name already exists",
        explain("fatal: a branch named 'main' already exists\n"),
    );
    try testing.expectEqualStrings(
        "merge stopped, fix the conflicts and commit",
        explain("CONFLICT (content): Merge conflict in src/money.ts\nAutomatic merge failed; fix conflicts and then commit the result.\n"),
    );
    try testing.expectEqualStrings("no merge is in progress", explain("fatal: There is no merge to abort (MERGE_HEAD missing).\n"));
}

test "explain names the cases of stash and delete" {
    try testing.expectEqualStrings(
        "it conflicts with your changes, fix the files by hand",
        explain("Auto-merging src/a.ts\nCONFLICT (content): Merge conflict in src/a.ts\nThe stash entry is kept in case you need it again.\n"),
    );
    try testing.expectEqualStrings(
        "that branch has commits that are nowhere else, merge it first",
        explain("error: the branch 'spike' is not fully merged\nhint: If you are sure you want to delete it, run 'git branch -D spike'\n"),
    );
    try testing.expectEqualStrings(
        "that branch is open in another worktree",
        explain("error: cannot delete branch 'feature/search' used by worktree at '/tmp/shop-search'\n"),
    );
}

test "explain names a push that the token may not make" {
    try testing.expectEqualStrings(
        "the login for git may not change workflows, it lacks the workflow scope",
        explain(" ! [remote rejected] main -> main (refusing to allow a Personal Access Token to create or update workflow `.github/workflows/release.yml` without `workflow` scope)\nerror: failed to push some refs\n"),
    );
}

test "matches finds text in subject, author, hash and branch names" {
    const refs = [_]Ref{.{ .kind = .local, .name = "fix/tax-rounding" }};
    const commit: Commit = .{
        .hash = "a1b2c3d4e5",
        .parents = &.{},
        .author = "Ada Example",
        .age = "2 days",
        .refs = &refs,
        .subject = "fix: round totals to cents",
    };
    try std.testing.expect(matches(commit, "TOTALS"));
    try std.testing.expect(matches(commit, "ada"));
    try std.testing.expect(matches(commit, "A1B2"));
    try std.testing.expect(matches(commit, "tax-round"));
    try std.testing.expect(matches(commit, "  "));
    try std.testing.expect(!matches(commit, "b2c3"));
    try std.testing.expect(!matches(commit, "wishlist"));
}

test "worktreePath puts the folder next to the repository" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const path = try worktreePath(arena_state.allocator(), "/work/shop", "feature/gift wrap");
    try std.testing.expectEqualStrings("/work/shop-feature-gift-wrap", path);
    try std.testing.expectEqualStrings("feature/search", localName("origin/feature/search"));
}

test "explain names a commit that cannot be reverted and a worktree with changes" {
    try std.testing.expectEqualStrings(
        "later commits changed the same lines, this commit cannot be undone on its own",
        explain("error: could not revert 1a2b3c4... feat: add cart\nhint: After resolving the conflicts\n"),
    );
    try std.testing.expectEqualStrings(
        "that worktree has uncommitted changes, commit or discard them first",
        explain("fatal: '/tmp/shop-search' contains modified or untracked files, use --force to delete it\n"),
    );
}

test "matchesPath takes a full path, a folder or the end of a path" {
    try std.testing.expect(matchesPath("src/cart/total.ts", "src/cart/total.ts"));
    try std.testing.expect(matchesPath("src/cart/total.ts", "./src/cart/"));
    try std.testing.expect(matchesPath("src/cart/total.ts", "total.ts"));
    try std.testing.expect(matchesPath("src/cart/total.ts", "cart/total.ts"));
    try std.testing.expect(!matchesPath("src/cart/total.ts", "otal.ts"));
    try std.testing.expect(!matchesPath("src/cart/total.ts", "src/car"));
    try std.testing.expect(!matchesPath("src/cart/total.ts", ""));
    try std.testing.expect(matchesAny("README.md", &.{ "docs", "README.md" }));
}

test "chooseRemote takes the only remote, then origin, and refuses to guess" {
    try testing.expectEqualStrings("backup", chooseRemote("backup\n").?);
    try testing.expectEqualStrings("origin", chooseRemote("archive\norigin\n").?);
    try testing.expect(chooseRemote("archive\nmirror\n") == null);
    try testing.expect(chooseRemote("") == null);
}

test "countLines counts like git and leaves binary files open" {
    try testing.expectEqual(@as(?u32, 0), countLines(""));
    try testing.expectEqual(@as(?u32, 2), countLines("a\nb\n"));
    try testing.expectEqual(@as(?u32, 2), countLines("a\nb"));
    try testing.expect(countLines("a\x00b") == null);
}

test "a commit cannot add entries or options to the log through its author or subject" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const real = "abababababababababababababababababababab";
    const forged = real ++ "\x00\x00#\x1e--output=.git/config\x1f\x1fEve\x1f2 days ago\x1f2026-01-01\x1f\x1fy\x002 days ago\x002026-01-01T00:00:00+00:00\x00\x00subject\x1e\x1f\x00\n";
    const commits = try parseLog(arena, forged);
    try testing.expectEqual(1, commits.len);
    try testing.expectEqualStrings(real, commits[0].hash);

    const option = "--output=x\x00\x00a\x00b\x00c\x00\x00s\x00\n" ++ real ++ "\x00\x00a\x00b\x00c\x00\x00s\x00\n";
    try testing.expectEqual(0, (try parseLog(arena, option)).len);
    try testing.expect(!isHash("--output=.git/config"));
    try testing.expect(!isHash("abc"));
    try testing.expect(isHash(real));
}

pub fn writesOutsideRemotes(refspecs: []const u8) bool {
    var lines = std.mem.tokenizeAny(u8, refspecs, "\r\n");
    while (lines.next()) |line| {
        _, const spec = std.mem.cutScalar(u8, line, ' ') orelse continue;
        _, const target = std.mem.cutScalar(u8, spec, ':') orelse continue;
        if (target.len > 0 and !std.mem.startsWith(u8, target, "refs/remotes/")) return true;
    }
    return false;
}

test "a fetch into refs outside refs/remotes is recognised" {
    try testing.expect(!writesOutsideRemotes("remote.origin.fetch +refs/heads/*:refs/remotes/origin/*\n"));
    try testing.expect(writesOutsideRemotes("remote.origin.fetch +refs/*:refs/*\n"));
    try testing.expect(writesOutsideRemotes("remote.a.fetch +refs/heads/*:refs/remotes/a/*\nremote.b.fetch +refs/heads/*:refs/heads/*\n"));
    try testing.expect(!writesOutsideRemotes(""));
}
