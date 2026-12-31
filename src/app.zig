const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const vaxis = @import("vaxis");
const gitte = @import("gitte");
const git = gitte.git;
const graph = gitte.graph;
const graph_view = @import("graph_view.zig");
const Links = graph_view.Links;
const forge = gitte.forge;
const review = gitte.review;
const selection = gitte.selection;
const Rex = @import("rex.zig").Rex;
const Theme = @import("theme.zig").Theme;
const DiffView = @import("diff_view.zig").DiffView;
const ui = @import("ui.zig");
const control = @import("control.zig");
const cliForge = @import("cli.zig").forgeSetting;
const put = ui.put;
const fit = ui.fit;
const tailFit = ui.tailFit;

const Color = vaxis.Color;
const Style = vaxis.Style;
const Window = vaxis.Window;
const Key = vaxis.Key;

const log_limit = 3000;
const first_limit = 300;
const sidebar_width = 36;
const detail_threshold = 110;
const wheel_step = 3;
const max_list_width = 150;
const two_line_width = 60;

const DetailsResult = struct { bytes: ?[]u8, serial: u32 };

const Event = union(enum) {
    details,
    key_press: Key,
    mouse: vaxis.Mouse,
    winsize: vaxis.Winsize,
    paste: []const u8,
    color_report: Color.Report,
    cap_kitty_graphics,
    graphics_reply: vaxis.graphics.kitty.Status,
    control,
    refresh,
    remote,
};

const RemoteQuery = struct {
    serial: u32 = 0,
    pushed: bool = false,
    forced: ?forge.Kind = null,
    url_buf: [512]u8 = undefined,
    url_len: usize = 0,
    branch_buf: [256]u8 = undefined,
    branch_len: usize = 0,
    head_buf: [64]u8 = undefined,
    head_len: usize = 0,
};

const RemoteInfo = struct {
    serial: u32 = 0,
    loaded: bool = false,
    kind: forge.Kind = .github,
    pipeline: forge.Pipeline = .none,
    number: u32 = 0,
    draft: bool = false,
    title_buf: [160]u8 = undefined,
    title_len: usize = 0,
    url_buf: [400]u8 = undefined,
    url_len: usize = 0,

    fn sign(self: *const RemoteInfo) []const u8 {
        return if (self.kind == .gitlab) "!" else "#";
    }

    fn noun(self: *const RemoteInfo) []const u8 {
        return if (self.kind == .gitlab) "merge request" else "pull request";
    }
};

const Focus = enum { sidebar, graph, files };

const Action = enum {
    activate,
    toggle_focus,
    focus_files,
    toggle_file,
    switch_branch,
    new_branch,
    discard,
    abort_merge,
    merge_branch,
    amend,
    stash,
    reload,
    quit,
    close_diff,
    next_file,
    previous_file,
    commit,
    submit,
    cancel,
    push,
    pull,
    copy_link,
    comment,
    copy_comments,
    more,
    search,
    clear_search,
    copy,
    revert,
    add_worktree,
    request,
    pick,
    tag,
    push_tag,
    delete_tag,
    go_back,
    lost,
    restore,
    file_history,
    keep_mine,
    keep_theirs,
    toggle_hunk,
};

pub const Start = union(enum) {
    browse,
    diff: DiffStart,
};

pub const DiffStart = struct {
    target: ?[]const u8,
    file: usize = 0,
    only: []const []const u8 = &.{},
};

const Input = struct {
    kind: Kind = .commit,
    buf: [240]u8 = undefined,
    len: usize = 0,
    subject_buf: [std.fs.max_path_bytes]u8 = undefined,
    subject_len: usize = 0,

    fresh: bool = false,

    const Kind = enum { commit, branch, discard, merge, abort, amend, stash, merge_branch, delete_branch, drop_stash, search, revert, worktree, remove_worktree, comment, request, pick, tag, delete_tag, go_back, keep_mine, keep_theirs };

    fn asks(self: *const Input) bool {
        return switch (self.kind) {
            .commit, .branch, .amend, .stash, .search, .worktree, .comment, .request, .tag => true,
            else => false,
        };
    }

    fn subject(self: *const Input) []const u8 {
        return self.subject_buf[0..self.subject_len];
    }

    fn setSubject(self: *Input, bytes: []const u8) void {
        std.debug.assert(bytes.len <= self.subject_buf.len);
        @memcpy(self.subject_buf[0..bytes.len], bytes);
        self.subject_len = bytes.len;
    }

    fn primary(self: *const Input) []const u8 {
        return switch (self.kind) {
            .commit => "commit",
            .branch => "create",
            .discard => "discard",
            .merge, .merge_branch => "merge",
            .abort => "abort merge",
            .amend => "save",
            .stash => "stash",
            .delete_branch, .drop_stash => "delete",
            .search => "show",
            .revert => "undo",
            .worktree => "create",
            .remove_worktree => "remove",
            .comment => "save",
            .request => "create",
            .pick => "copy",
            .tag => "create",
            .delete_tag => "delete",
            .go_back => "go back",
            .keep_mine, .keep_theirs => "keep",
        };
    }

    fn destructive(self: *const Input) bool {
        return switch (self.kind) {
            .discard, .abort, .delete_branch, .drop_stash, .remove_worktree, .delete_tag, .go_back, .keep_mine, .keep_theirs => true,
            else => false,
        };
    }

    fn text(self: *const Input) []const u8 {
        return self.buf[0..self.len];
    }

    fn append(self: *Input, bytes: []const u8) void {
        if (self.len + bytes.len > self.buf.len) return;
        @memcpy(self.buf[self.len..][0..bytes.len], bytes);
        self.len += bytes.len;
    }

    fn deleteLast(self: *Input) void {
        while (self.len > 0) {
            self.len -= 1;
            if (self.buf[self.len] & 0xc0 != 0x80) break;
        }
    }
};

const Hint = struct {
    key: ?[]const u8 = null,
    label: []const u8,
    action: ?Action = null,
    danger: bool = false,
    rule: bool = false,
};

const Hit = struct {
    choice: usize = 0,
    start: u16 = 0,
    end: u16 = 0,
    row: u16 = 0,
    last_row: u16 = 0,
    action: Action = .quit,
};

const SideItem = union(enum) {
    worktree: usize,
    branch: usize,
    remote: usize,
};

const Layout = struct {
    body_top: u16 = 0,
    body_height: u16 = 0,
    side_width: u16 = 0,
    list_x: u16 = 0,
    list_width: u16 = 0,
    list_top: u16 = 0,
    list_height: u16 = 0,
    footer_row: u16 = 0,
    footer_height: u16 = 1,
    row_step: u16 = 1,
    detail_x: u16 = 0,
    detail_width: u16 = 0,
    files_x: u16 = 0,
    files_end: u16 = 0,
    files_y: u16 = 0,
    files_first: usize = 0,
    files_rows: u16 = 0,
    check_x: u16 = 0,
    check_end: u16 = 0,
    compact: bool = false,
    row_buttons: bool = false,
    menu_top: u16 = 0,
};

pub const App = struct {
    gpa: Allocator,
    io: Io,
    env: *std.process.Environ.Map,

    data_arena: std.heap.ArenaAllocator,
    frame_arena: std.heap.ArenaAllocator,
    details_arena: std.heap.ArenaAllocator,
    diff_arena: std.heap.ArenaAllocator,
    filter_arena: std.heap.ArenaAllocator,
    diff_view: ?DiffView = null,
    start: Start = .browse,

    repo: git.Repo,
    root_buf: [std.fs.max_path_bytes]u8 = undefined,
    root_len: usize = 0,
    home_buf: [std.fs.max_path_bytes]u8 = undefined,
    home_len: usize = 0,
    catch_up: bool = false,
    replayed: bool = false,
    commits: []const git.Commit = &.{},
    lanes: graph.Graph = .{ .rows = &.{}, .width = 0 },
    all_commits: []const git.Commit = &.{},
    all_lanes: graph.Graph = .{ .rows = &.{}, .width = 0 },
    filter_buf: [240]u8 = undefined,
    filter_len: usize = 0,
    menu: ?usize = null,
    menu_choice: usize = 0,
    hunk_target: ?usize = null,
    blame_buf: [200]u8 = undefined,
    blame_len: usize = 0,
    left_out: []const selection.Entry = &.{},
    selection_changed: bool = false,
    lost: ?[]const git.Lost = null,
    lost_arena: std.heap.ArenaAllocator,
    own: std.StringHashMapUnmanaged(void) = .empty,
    history_path_buf: [240]u8 = undefined,
    history_path_len: usize = 0,
    history: []const []const u8 = &.{},
    history_arena: std.heap.ArenaAllocator,
    details_lock: Io.Mutex = .init,
    details_wake: Io.Event = .unset,
    details_done: Io.Event = .unset,
    details_hash_buf: [64]u8 = undefined,
    details_hash_len: usize = 0,
    details_serial: u32 = 0,
    details_result: ?DetailsResult = null,
    details_pending: bool = false,
    details_worker: bool = false,
    details_failed: bool = false,
    remote_lock: Io.Mutex = .init,
    remote_wake: Io.Event = .unset,
    remote_query: RemoteQuery = .{},
    remote_inbox: RemoteInfo = .{},
    remote_info: RemoteInfo = .{},
    remote_key: u64 = 0,
    target_buf: [256]u8 = undefined,
    target_len: usize = 0,
    remote_pushed: bool = false,
    comment_index: usize = 0,
    comment_target: ?usize = null,
    worktrees: []const git.Worktree = &.{},
    branches: []const git.Branch = &.{},
    remotes: []const git.Branch = &.{},

    details: ?git.Details = null,
    details_index: ?usize = null,

    focus: Focus = .graph,
    selected: usize = 0,
    top: usize = 0,
    side_selected: usize = 0,
    side_top: usize = 0,
    side_rows: []const ?usize = &.{},
    file_selected: usize = 0,
    skipped: std.ArrayList([]u8) = .empty,
    skipped_present: usize = 0,
    input: ?Input = null,
    merge: git.Merge = .{},
    preferred_buf: [256]u8 = undefined,
    preferred_len: usize = 0,

    theme: Theme = .{},
    seen_head_buf: [64]u8 = undefined,
    seen_head_len: usize = 0,
    seen_branch_buf: [256]u8 = undefined,
    seen_branch_len: usize = 0,
    seen_merge: bool = false,
    first_load: bool = false,
    late_statuses: bool = false,
    loaded_changes: ?git.Details = null,
    loaded_head: ?git.Details = null,
    links: Links = .{},
    layout: Layout = .{},
    hits: [40]Hit = @splat(.{}),
    hit_count: usize = 0,
    rex: Rex,
    quit: bool = false,

    message_buf: [200]u8 = undefined,
    message_len: usize = 0,
    message_error: bool = false,

    inbox: []const u8 = "",

    vx: *vaxis.Vaxis = undefined,
    tty: *vaxis.Tty = undefined,
    loop: *vaxis.Loop(Event) = undefined,

    pub fn init(gpa: Allocator, io: Io, env: *std.process.Environ.Map, path: []const u8, start: Start) !App {
        var app: App = .{
            .gpa = gpa,
            .io = io,
            .env = env,
            .data_arena = .init(gpa),
            .frame_arena = .init(gpa),
            .details_arena = .init(gpa),
            .diff_arena = .init(gpa),
            .filter_arena = .init(gpa),
            .lost_arena = .init(gpa),
            .history_arena = .init(gpa),
            .start = start,
            .repo = undefined,
            .rex = .init(io, env),
        };
        errdefer app.deinit();

        const repo = try git.Repo.open(app.frame_arena.allocator(), io, env, path);
        if (repo.root.len > app.root_buf.len) return error.NameTooLong;
        @memcpy(app.root_buf[0..repo.root.len], repo.root);
        app.root_len = repo.root.len;
        if (repo.home) |home| {
            if (home.len <= app.home_buf.len) {
                @memcpy(app.home_buf[0..home.len], home);
                app.home_len = home.len;
            }
        }
        try env.put("GIT_TERMINAL_PROMPT", "0");
        app.repo = .{ .io = io, .root = "", .env = env };
        return app;
    }

    pub fn deinit(self: *App) void {
        for (self.skipped.items) |path| self.gpa.free(path);
        self.skipped.deinit(self.gpa);
        self.data_arena.deinit();
        self.frame_arena.deinit();
        self.details_arena.deinit();
        self.diff_arena.deinit();
        self.filter_arena.deinit();
        self.lost_arena.deinit();
        self.history_arena.deinit();
    }

    pub fn run(self: *App) !void {
        self.repo.root = self.root_buf[0..self.root_len];
        if (self.home_len > 0) self.repo.home = self.home_buf[0..self.home_len];

        var tty_buf: [4096]u8 = undefined;
        var tty = try vaxis.Tty.init(self.io, &tty_buf);
        defer tty.deinit();

        var vx = try vaxis.init(self.io, self.gpa, self.env, .{});
        defer vx.deinit(self.gpa, tty.writer());

        var loop: vaxis.Loop(Event) = .init(self.io, &tty, &vx);
        try loop.installResizeHandler();
        defer loop.uninstallResizeHandler();
        try loop.start();
        defer loop.stop();

        self.vx = &vx;
        self.tty = &tty;
        self.loop = &loop;

        var details_task: ?std.Io.Future(void) = null;
        if (self.start == .browse) {
            details_task = self.io.concurrent(App.detailsInBackground, .{@as(*anyopaque, self)}) catch null;
            self.details_worker = details_task != null;
        }
        defer if (details_task) |*task| {
            task.cancel(self.io);
            if (self.details_result) |left| if (left.bytes) |unused| self.gpa.free(unused);
            self.details_result = null;
        };
        try self.enterScreen();
        if (self.start == .browse) {
            self.first_load = true;
            try self.reload();
            if (self.replayed) {
                if (tty.getWinsize()) |size| {
                    try vx.resize(self.gpa, tty.writer(), size);
                    self.loadDetails();
                    self.draw();
                    try vx.render(tty.writer());
                } else |_| {}
                try self.reload();
            }
            self.loadDetails();
            self.keepSshQuiet();
        }
        defer self.links.clear(&vx, tty.writer());
        defer self.reportStatus(null);

        var watcher: ?std.Io.Future(void) = null;
        var control_dir: []const u8 = "";
        var registration: ?std.Io.File = null;
        const process_id: u32 = @intCast(if (builtin.os.tag == .linux) std.os.linux.getpid() else std.c.getpid());
        if (self.start == .browse) listen: {
            const arena = self.diff_arena.allocator();
            const git_dir = self.repo.gitDir(arena) catch break :listen;
            control_dir = self.gpa.dupe(u8, control.directory(arena, git_dir) catch break :listen) catch break :listen;
            registration = control.register(arena, self.io, control_dir, process_id) catch break :listen;
            self.inbox = self.gpa.dupe(u8, control.inboxPath(arena, control_dir, process_id) catch break :listen) catch break :listen;
            watcher = self.io.concurrent(control.watch, .{ self.io, self.inbox, @as(*anyopaque, self), App.wake }) catch null;
        }
        var fetcher: ?std.Io.Future(void) = null;
        if (self.start == .browse) {
            fetcher = self.io.concurrent(App.fetchInBackground, .{ self.backgroundRepo(), @as(*anyopaque, self) }) catch null;
        }
        defer if (fetcher) |*task| task.cancel(self.io);
        var remote_task: ?std.Io.Future(void) = null;
        if (self.start == .browse) {
            remote_task = self.io.concurrent(App.remoteInBackground, .{@as(*anyopaque, self)}) catch null;
        }
        defer if (remote_task) |*task| task.cancel(self.io);
        defer {
            if (watcher) |*task| task.cancel(self.io);
            if (registration) |file| file.close(self.io);
            if (control_dir.len > 0) {
                control.unregister(self.frame_arena.allocator(), self.io, control_dir, process_id);
                self.gpa.free(control_dir);
            }
            if (self.inbox.len > 0) self.gpa.free(self.inbox);
        }

        switch (self.start) {
            .browse => {},
            .diff => |diff| {
                self.reportStatus(.working);
                try self.showDiffOf(diff.target, diff.file, diff.only);
            },
        }
        self.reportStatus(.idle);

        while (!self.quit) {
            const first = try loop.nextEvent();
            try self.handle(first);
            while (try loop.tryEvent()) |event| try self.handle(event);
            if (self.quit) break;

            if (self.diff_view == null) {
                self.loadDetails();
                self.links.prepare(self.gpa, &vx, tty.writer(), &self.theme);
            }
            self.draw();
            try vx.render(tty.writer());
            if (self.catch_up) {
                self.late_statuses = false;
                try self.reload();
                self.loadDetails();
                self.draw();
                try vx.render(tty.writer());
            } else if (self.late_statuses) {
                self.late_statuses = false;
                self.worktrees = self.repo.otherStatuses(self.data_arena.allocator(), self.worktrees) catch self.worktrees;
                self.draw();
                try vx.render(tty.writer());
            }
        }
        self.rex.close(self.frame_arena.allocator());
    }

    fn keepSshQuiet(self: *App) void {
        if (self.env.get("GIT_SSH") != null) return;
        const arena = self.frame_arena.allocator();
        const configured = self.env.get("GIT_SSH_COMMAND") orelse (self.repo.setting(arena, "core.sshCommand") catch null) orelse "ssh";
        if (std.mem.find(u8, configured, "BatchMode") != null) return;
        const quiet = std.fmt.allocPrint(arena, "{s} -o BatchMode=yes", .{configured}) catch return;
        self.env.put("GIT_SSH_COMMAND", quiet) catch {};
    }

    fn fetchInBackground(repo: git.Repo, context: *anyopaque) void {
        var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena_state.deinit();
        const outcome = repo.fetchQuietly(arena_state.allocator()) catch return;
        if (!outcome.ok) return;
        const self: *App = @ptrCast(@alignCast(context));
        _ = self.loop.tryPostEvent(.refresh) catch {};
    }

    fn remoteInBackground(context: *anyopaque) void {
        const self: *App = @ptrCast(@alignCast(context));
        var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena_state.deinit();
        while (true) {
            self.remote_wake.wait(self.io) catch return;
            self.remote_wake.reset();
            var tries: u8 = 0;
            while (true) : (tries += 1) {
                _ = arena_state.reset(.retain_capacity);
                self.remote_lock.lockUncancelable(self.io);
                const query = self.remote_query;
                self.remote_lock.unlock(self.io);

                var info: RemoteInfo = .{ .serial = query.serial };
                if (query.url_len > 0) {
                    if (forge.load(arena_state.allocator(), self.io, .{
                        .root = self.repo.root,
                        .env = self.env,
                        .remote_url = query.url_buf[0..query.url_len],
                        .forced = query.forced,
                        .branch = query.branch_buf[0..query.branch_len],
                        .head = query.head_buf[0..query.head_len],
                    })) |status| {
                        info.loaded = true;
                        info.kind = status.kind;
                        info.pipeline = status.pipeline;
                        if (status.request) |request| {
                            info.number = request.number;
                            info.draft = request.draft;
                            info.title_len = @min(request.title.len, info.title_buf.len);
                            @memcpy(info.title_buf[0..info.title_len], request.title[0..info.title_len]);
                            if (request.url.len <= info.url_buf.len) {
                                info.url_len = request.url.len;
                                @memcpy(info.url_buf[0..info.url_len], request.url);
                            }
                        }
                    } else |err| switch (err) {
                        error.Canceled => return,
                        else => {},
                    }
                }
                self.remote_lock.lockUncancelable(self.io);
                self.remote_inbox = info;
                self.remote_lock.unlock(self.io);
                _ = self.loop.tryPostEvent(.remote) catch {};

                const waiting = info.pipeline == .none and query.pushed and query.head_len > 0 and tries < 5;
                const running = info.pipeline == .running and tries < 90;
                if (!info.loaded or !(waiting or running)) break;
                self.remote_wake.waitTimeout(self.io, .{ .duration = .{ .raw = .fromSeconds(10), .clock = .awake } }) catch |err| switch (err) {
                    error.Timeout => continue,
                    error.Canceled => return,
                };
                break;
            }
        }
    }

    fn backgroundRepo(self: *const App) git.Repo {
        var repo = self.repo;
        repo.config = null;
        repo.remote_heads = null;
        repo.git_dir = null;
        return repo;
    }

    fn askRemote(self: *App) void {
        if (self.start != .browse) return;
        const arena = self.frame_arena.allocator();
        var query: RemoteQuery = .{ .pushed = self.remote_pushed };
        var hasher = std.hash.Wyhash.init(0);
        if (self.currentWorktree()) |current| ask: {
            const branch = current.branch orelse break :ask;
            const forced = cliForge(self.repo.setting(arena, "gitte.forge") catch null) catch break :ask;
            const url = (self.repo.remoteUrl(arena, branch) catch null) orelse break :ask;
            const source = self.repo.remoteBranch(arena, branch) catch branch;
            if (url.len > query.url_buf.len or source.len > query.branch_buf.len) break :ask;
            query.forced = forced;
            query.url_len = url.len;
            @memcpy(query.url_buf[0..url.len], url);
            query.branch_len = source.len;
            @memcpy(query.branch_buf[0..source.len], source);
            if (current.status.upstream and current.status.ahead == 0 and current.head.len <= query.head_buf.len) {
                query.head_len = current.head.len;
                @memcpy(query.head_buf[0..current.head.len], current.head);
            }
            hasher.update(url);
            hasher.update(branch);
            hasher.update(query.head_buf[0..query.head_len]);
            hasher.update(if (current.status.upstream) "u" else "-");
        }
        self.target_len = 0;
        if (query.url_len > 0) {
            const branch = query.branch_buf[0..query.branch_len];
            const remote_name = self.repo.remoteName(arena, branch) catch "origin";
            if (self.repo.mainBranch(arena, remote_name) catch null) |target| {
                if (target.len <= self.target_buf.len) {
                    @memcpy(self.target_buf[0..target.len], target);
                    self.target_len = target.len;
                }
            }
        }
        const key = hasher.final() | 1;
        if (key == self.remote_key and !self.remote_pushed) return;
        if (key != self.remote_key) self.remote_info = .{};
        self.remote_key = key;
        self.remote_pushed = false;

        self.remote_lock.lockUncancelable(self.io);
        query.serial = self.remote_query.serial +% 1;
        self.remote_query = query;
        self.remote_lock.unlock(self.io);
        self.remote_wake.set(self.io);
    }

    fn takeRemote(self: *App) void {
        self.remote_lock.lockUncancelable(self.io);
        const info = self.remote_inbox;
        const serial = self.remote_query.serial;
        self.remote_lock.unlock(self.io);
        if (info.serial == serial and (info.loaded or !self.remote_info.loaded)) self.remote_info = info;
    }

    fn wake(context: *anyopaque) void {
        const self: *App = @ptrCast(@alignCast(context));
        _ = self.loop.tryPostEvent(.control) catch {};
    }

    fn handleControl(self: *App) !void {
        if (self.inbox.len == 0) return;
        const command = control.take(self.frame_arena.allocator(), self.io, self.inbox) orelse return;
        switch (command) {
            .reload => try self.reload(),
            .select => |hash| {
                try self.reload();
                if (self.findCommit(hash)) |index| {
                    self.selected = index;
                    self.focus = .graph;
                } else {
                    self.setMessage("that commit is outside the loaded history", .{});
                }
            },
        }
    }

    fn enterScreen(self: *App) !void {
        const writer = self.tty.writer();
        try self.vx.enterAltScreen(writer);
        try self.vx.queryTerminal(writer, .fromMilliseconds(500));
        try self.vx.setMouseMode(writer, true);
        self.vx.setPasteAllocator(self.gpa);
        try self.vx.setBracketedPaste(writer, true);
        try self.vx.queryColor(writer, .bg);
    }

    fn reportStatus(self: *App, state: ?vaxis.Vaxis.ProgramStatus.State) void {
        if (!self.vx.caps.program_status) return;
        const writer = self.tty.writer();
        if (state) |value| {
            self.vx.reportProgramStatus(writer, .{
                .state = value,
                .app = "gitte",
                .title = std.fs.path.basename(self.repo.root),
            }) catch return;
        } else {
            self.vx.clearProgramStatus(writer, null) catch return;
        }
    }

    fn reload(self: *App) !void {
        var keep_buf: [64]u8 = undefined;
        var keep: ?[]const u8 = null;
        if (self.selected < self.commits.len) {
            const hash = self.commits[self.selected].hash;
            if (hash.len <= keep_buf.len) {
                @memcpy(keep_buf[0..hash.len], hash);
                keep = keep_buf[0..hash.len];
            }
        }

        self.commits = &.{};
        self.lanes = .{ .rows = &.{}, .width = 0 };
        self.all_commits = &.{};
        self.all_lanes = .{ .rows = &.{}, .width = 0 };
        self.worktrees = &.{};
        self.branches = &.{};
        self.remotes = &.{};
        self.details = null;
        self.details_index = null;
        self.merge = .{};
        self.own = .empty;
        self.left_out = &.{};
        self.repo.config = null;
        self.repo.remote_heads = null;
        self.repo.git_dir = null;
        self.loaded_changes = null;
        self.loaded_head = null;
        self.history_path_len = 0;
        _ = self.data_arena.reset(.retain_capacity);
        const arena = self.data_arena.allocator();

        const recorded: ?git.Tape = if (self.first_load) recorded: {
            break :recorded git.Tape.load(arena, self.io, self.repo.home orelse break :recorded null);
        } else null;
        const loaded = try self.repo.snapshotFrom(arena, if (self.first_load) first_limit else log_limit, if (self.first_load) .first_frame else .everything, recorded);
        self.replayed = loaded.replayed;
        if (loaded.replayed) {
            const note = recorded.?.get(.note);
            if (note.len == 3 and !self.theme.reported) self.theme.setBackground(note[0..3].*);
        }
        if (loaded.tape) |fresh| save: {
            var tape = fresh;
            if (self.theme.reported) tape.set(.note, &self.theme.bg);
            tape.save(self.frame_arena.allocator(), self.io, loaded.git_dir orelse break :save);
        }
        self.catch_up = self.first_load and !loaded.replayed;
        self.first_load = false;
        self.loaded_changes = loaded.changes;
        self.loaded_head = loaded.head;
        self.late_statuses = loaded.late;
        self.merge = loaded.merge;
        self.worktrees = loaded.worktrees;
        self.branches = loaded.branches;
        self.remotes = loaded.remotes;
        self.repo.config = loaded.config;
        self.repo.remote_heads = loaded.remote_heads;
        self.repo.git_dir = loaded.git_dir;

        const history = try git.withStashes(arena, loaded.commits, loaded.stashes);
        self.commits = try self.withChanges(arena, history);
        try self.syncSkips(arena);
        const nodes = try arena.alloc(graph.Node, self.commits.len);
        for (self.commits, nodes) |commit, *node| {
            node.* = .{ .hash = commit.hash, .parents = commit.parents };
        }
        self.lanes = try graph.layout(arena, nodes);
        self.all_commits = self.commits;
        self.all_lanes = self.lanes;
        if (loaded.git_dir) |git_dir| self.left_out = selection.load(arena, self.io, git_dir) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Unreadable => &.{},
        };
        try self.markOwn(arena);
        try self.applyFilter();

        self.selected = 0;
        if (keep) |hash| {
            if (self.findCommit(hash)) |index| self.selected = index;
        }
        self.side_selected = @min(self.side_selected, self.sideCount() -| 1);
        if (!self.replayed) self.askRemote();
    }

    fn markOwn(self: *App, arena: Allocator) !void {
        const current = self.currentWorktree() orelse return;
        var places: std.StringHashMapUnmanaged(usize) = .empty;
        for (self.all_commits, 0..) |commit, index| {
            if (commit.kind == .commit) try places.put(arena, commit.hash, index);
        }
        var open: std.ArrayList([]const u8) = .empty;
        try open.append(arena, current.head);
        while (open.pop()) |hash| {
            const index = places.get(hash) orelse continue;
            const slot = try self.own.getOrPut(arena, hash);
            if (slot.found_existing) continue;
            for (self.all_commits[index].parents) |parent| try open.append(arena, parent);
        }
    }

    fn isOwn(self: *const App, hash: []const u8) bool {
        return self.own.contains(hash);
    }

    fn tagOf(commit: git.Commit) ?[]const u8 {
        for (commit.refs) |ref| {
            if (ref.kind == .tag) return ref.name;
        }
        return null;
    }

    fn canGoBack(self: *const App, commit: git.Commit) bool {
        const current = self.currentWorktree() orelse return false;
        if (self.merge.active or commit.kind != .commit or !self.isOwn(commit.hash)) return false;
        if (std.mem.eql(u8, commit.hash, current.head)) return false;
        if (!current.status.upstream) return true;
        var after: usize = 0;
        for (self.commits) |listed| {
            if (std.mem.eql(u8, listed.hash, commit.hash)) break;
            if (listed.kind == .commit and self.isOwn(listed.hash)) after += 1;
        }
        return after > 0 and after <= current.status.ahead;
    }

    fn historyOf(query: []const u8) ?[]const u8 {
        const path = std.mem.cutPrefix(u8, query, "file:") orelse return null;
        const trimmed = std.mem.trim(u8, path, " ");
        return if (trimmed.len > 0) trimmed else null;
    }

    fn loadHistory(self: *App, path: []const u8) !void {
        if (std.mem.eql(u8, self.history_path_buf[0..self.history_path_len], path) and self.history_path_len > 0) return;
        _ = self.history_arena.reset(.retain_capacity);
        self.history = &.{};
        self.history_path_len = 0;
        if (path.len > self.history_path_buf.len) return;
        self.history = self.repo.fileHistory(self.history_arena.allocator(), path, log_limit) catch &.{};
        @memcpy(self.history_path_buf[0..path.len], path);
        self.history_path_len = path.len;
    }

    fn inHistory(self: *const App, hash: []const u8) bool {
        for (self.history) |entry| {
            if (std.mem.eql(u8, entry, hash)) return true;
        }
        return false;
    }

    fn filter(self: *const App) []const u8 {
        return std.mem.trim(u8, self.filter_buf[0..self.filter_len], " ");
    }

    fn setFilter(self: *App, text: []const u8) !void {
        var keep_buf: [64]u8 = undefined;
        var keep: ?[]const u8 = null;
        if (self.selected < self.commits.len) {
            const hash = self.commits[self.selected].hash;
            if (hash.len > 0 and hash.len <= keep_buf.len) {
                @memcpy(keep_buf[0..hash.len], hash);
                keep = keep_buf[0..hash.len];
            }
        }
        self.filter_len = @min(text.len, self.filter_buf.len);
        @memcpy(self.filter_buf[0..self.filter_len], text[0..self.filter_len]);
        try self.applyFilter();
        self.selected = 0;
        self.top = 0;
        if (keep) |hash| {
            if (self.findCommit(hash)) |index| self.selected = index;
        }
    }

    fn applyFilter(self: *App) !void {
        _ = self.filter_arena.reset(.retain_capacity);
        self.details = null;
        self.details_index = null;
        const query = self.filter();
        if (query.len == 0) {
            self.commits = self.all_commits;
            self.lanes = self.all_lanes;
            return;
        }
        const arena = self.filter_arena.allocator();
        var found: std.ArrayList(git.Commit) = .empty;
        if (historyOf(query)) |path| {
            try self.loadHistory(path);
            for (self.all_commits) |commit| {
                if (self.inHistory(commit.hash)) try found.append(arena, commit);
            }
        } else for (self.all_commits) |commit| {
            if (git.matches(commit, query)) try found.append(arena, commit);
        }
        const nodes = try arena.alloc(graph.Node, found.items.len);
        for (found.items, nodes) |commit, *node| {
            node.* = .{ .hash = commit.hash, .parents = &.{} };
        }
        self.commits = found.items;
        self.lanes = try graph.layout(arena, nodes);
    }

    fn withChanges(self: *const App, arena: Allocator, history: []const git.Commit) ![]const git.Commit {
        const current = self.currentWorktree() orelse return history;
        const count = current.status.changes;
        if (count == 0) return history;

        const parents = try arena.alloc([]const u8, if (history.len > 0 and current.head.len > 0) 1 else 0);
        if (parents.len > 0) parents[0] = current.head;
        const noun: []const u8 = if (count == 1) "change" else "changes";
        const list = try arena.alloc(git.Commit, history.len + 1);
        list[0] = .{
            .hash = "",
            .parents = parents,
            .author = "",
            .age = "now",
            .refs = &.{},
            .subject = if (self.merge.conflicts.len > 0)
                try std.fmt.allocPrint(arena, "merge stopped, conflicts in {d} {s}", .{
                    self.merge.conflicts.len,
                    if (self.merge.conflicts.len == 1) "file" else "files",
                })
            else if (self.merge.active)
                "merge is ready, commit it"
            else
                try std.fmt.allocPrint(arena, "{d} uncommitted {s}", .{ count, noun }),
            .kind = .changes,
        };
        @memcpy(list[1..], history);
        return list;
    }

    fn findCommit(self: *const App, hash: []const u8) ?usize {
        for (self.commits, 0..) |commit, index| {
            if (std.mem.eql(u8, commit.hash, hash)) return index;
        }
        return null;
    }

    fn loadDetails(self: *App) void {
        if (self.commits.len == 0) return;
        if (self.details_index == self.selected) return;
        self.details = null;
        self.details_index = self.selected;
        self.file_selected = 0;
        _ = self.details_arena.reset(.retain_capacity);
        const arena = self.details_arena.allocator();
        const commit = self.commits[self.selected];
        self.details_pending = false;
        self.details_failed = false;
        self.details_lock.lockUncancelable(self.io);
        self.details_serial +%= 1;
        self.details_lock.unlock(self.io);
        if (commit.kind == .changes) {
            self.details = self.loaded_changes orelse (self.repo.changes(arena) catch null);
            return;
        }
        if (self.headDetails(commit.hash)) |known| {
            self.details = known;
            return;
        }
        if (!self.details_worker or commit.hash.len > self.details_hash_buf.len) {
            self.details = self.repo.details(arena, commit.hash) catch null;
            return;
        }
        self.details_lock.lockUncancelable(self.io);
        @memcpy(self.details_hash_buf[0..commit.hash.len], commit.hash);
        self.details_hash_len = commit.hash.len;
        self.details_lock.unlock(self.io);
        self.details_pending = true;
        self.details_done.reset();
        self.details_wake.set(self.io);
        self.details_done.waitTimeout(self.io, .{ .duration = .{ .raw = .fromMilliseconds(40), .clock = .awake } }) catch {};
        self.takeDetails();
    }

    fn takeDetails(self: *App) void {
        self.details_lock.lockUncancelable(self.io);
        const result = self.details_result;
        self.details_result = null;
        self.details_lock.unlock(self.io);
        const found = result orelse return;
        defer if (found.bytes) |bytes| self.gpa.free(bytes);
        if (found.serial != self.details_serial or !self.details_pending) return;
        self.details_pending = false;
        const bytes = found.bytes orelse {
            self.details_failed = true;
            return;
        };
        const arena = self.details_arena.allocator();
        const copy = arena.dupe(u8, bytes) catch return;
        self.details = git.parseDetails(arena, copy) catch null;
    }

    fn detailsInBackground(context: *anyopaque) void {
        const self: *App = @ptrCast(@alignCast(context));
        const repo = self.backgroundRepo();
        const Raced = union(enum) { output: git.Error![]u8, late: Io.Cancelable!void, again: Io.Cancelable!void };
        self.details_wake.wait(self.io) catch return;
        while (true) {
            self.details_wake.reset();
            var hash_buf: [64]u8 = undefined;
            self.details_lock.lockUncancelable(self.io);
            const serial = self.details_serial;
            const hash = hash_buf[0..self.details_hash_len];
            @memcpy(hash, self.details_hash_buf[0..hash.len]);
            self.details_lock.unlock(self.io);

            var results: [3]Raced = undefined;
            var select: Io.Select(Raced) = .init(self.io, &results);
            select.concurrent(.output, git.Repo.detailsRaw, .{ repo, self.gpa, hash }) catch return;
            select.concurrent(.late, Io.Timeout.sleep, .{ Io.Timeout{ .duration = .{ .raw = .fromSeconds(10), .clock = .awake } }, self.io }) catch {};
            select.concurrent(.again, Io.Event.wait, .{ &self.details_wake, self.io }) catch {};
            const first = select.await() catch {
                dropOutputs(self, &select);
                return;
            };
            var bytes: ?[]u8 = null;
            var again = false;
            switch (first) {
                .output => |output| bytes = output catch null,
                .late => {},
                .again => again = true,
            }
            dropOutputs(self, &select);
            if (again) {
                if (bytes) |unused| self.gpa.free(unused);
                continue;
            }
            self.details_lock.lockUncancelable(self.io);
            if (self.details_result) |old| if (old.bytes) |unused| self.gpa.free(unused);
            self.details_result = .{ .bytes = bytes, .serial = serial };
            self.details_lock.unlock(self.io);
            self.details_done.set(self.io);
            _ = self.loop.tryPostEvent(.details) catch {};
            self.details_wake.wait(self.io) catch return;
        }
    }

    fn dropOutputs(self: *App, select: anytype) void {
        while (select.cancel()) |left| switch (left) {
            .output => |output| if (output) |unused| self.gpa.free(unused) else |_| {},
            else => {},
        };
    }

    fn headDetails(self: *const App, hash: []const u8) ?git.Details {
        const current = self.currentWorktree() orelse return null;
        return if (std.mem.eql(u8, current.head, hash)) self.loaded_head else null;
    }

    fn setMessage(self: *App, comptime fmt: []const u8, args: anytype) void {
        self.message_error = false;
        const text = std.fmt.bufPrint(&self.message_buf, fmt, args) catch {
            self.message_len = 0;
            return;
        };
        self.message_len = text.len;
    }

    fn setError(self: *App, text: []const u8) void {
        const len = @min(text.len, self.message_buf.len);
        @memcpy(self.message_buf[0..len], text[0..len]);
        self.message_len = len;
        self.message_error = true;
    }

    fn busy(self: *App, comptime text: []const u8) void {
        self.setMessage(text, .{});
        self.reportStatus(.working);
        self.draw();
        self.vx.render(self.tty.writer()) catch {};
    }

    fn finish(self: *App, outcome: git.Outcome, comptime done: []const u8) !void {
        var failure_buf: [200]u8 = undefined;
        const len = @min(outcome.text.len, failure_buf.len);
        @memcpy(failure_buf[0..len], outcome.text[0..len]);
        try self.reload();
        self.reportStatus(.idle);
        if (outcome.ok) self.setMessage(done, .{}) else self.setError(failure_buf[0..len]);
    }

    fn onChanges(self: *const App) bool {
        return self.selected < self.commits.len and self.commits[self.selected].kind == .changes;
    }

    fn selectedCommit(self: *const App) ?git.Commit {
        if (self.focus == .sidebar or self.selected >= self.commits.len) return null;
        return self.commits[self.selected];
    }

    fn lostItems(self: *App, entries: []const git.Lost) []const Hint {
        const arena = self.frame_arena.allocator();
        const list = arena.alloc(Hint, entries.len) catch return &.{};
        for (entries, list) |entry, *hint| {
            hint.* = .{
                .label = std.fmt.allocPrint(arena, "{s}  {s}  {s}", .{ entry.hash[0..@min(entry.hash.len, 7)], entry.age, entry.subject }) catch return &.{},
                .action = .restore,
            };
        }
        return list;
    }

    fn primaryWrite(self: *const App) ?Hint {
        if (self.hasChanges() or self.merge.active) return .{ .key = "c", .label = "commit", .action = .commit };
        const current = self.currentWorktree() orelse return null;
        if (current.status.behind > 0) return .{ .key = "u", .label = "pull", .action = .pull };
        if (self.canPush()) return .{ .key = "p", .label = "push", .action = .push };
        return null;
    }

    fn menuItems(self: *App) []const Hint {
        const arena = self.frame_arena.allocator();
        var list: std.ArrayList(Hint) = .empty;
        if (self.lost) |entries| return self.lostItems(entries);
        const current_branch: []const u8 = if (self.currentWorktree()) |wt| wt.branch orelse "here" else "here";
        const primary: ?Action = if (self.primaryWrite()) |hint| hint.action else null;
        if (self.focus == .sidebar) {
            if (self.sideCount() > 0) switch (self.sideItem(self.side_selected)) {
                .worktree => |index| {
                    list.append(arena, .{ .key = "y", .label = "copy the folder path", .action = .copy }) catch return &.{};
                    if (!std.mem.eql(u8, self.worktrees[index].path, self.repo.root)) {
                        list.append(arena, .{ .key = "x", .label = "remove this worktree", .action = .discard, .danger = true }) catch return &.{};
                    }
                },
                .branch, .remote => {
                    list.appendSlice(arena, self.spoken(self.branchActions(), current_branch)) catch return &.{};
                    list.appendSlice(arena, &.{
                        .{ .key = "y", .label = "copy the branch name", .action = .copy },
                        .{ .key = "w", .label = "open in a new worktree", .action = .add_worktree },
                    }) catch return &.{};
                },
            };
            list.append(arena, .{ .key = "n", .label = "new branch", .action = .new_branch }) catch return &.{};
        } else if (self.focus == .files) {
            if (self.selectedFile()) |path| {
                if (self.hasConflict(path)) list.appendSlice(arena, &.{
                    .{ .key = "1", .label = "keep my lines", .action = .keep_mine },
                    .{ .key = "2", .label = "keep their lines", .action = .keep_theirs },
                }) catch return &.{};
            }
            list.appendSlice(arena, &.{
                .{ .label = "history of this file", .action = .file_history },
                .{ .key = "y", .label = "copy the file path", .action = .copy },
            }) catch return &.{};
            if (self.picking()) list.append(arena, .{ .key = "x", .label = "discard this file", .action = .discard, .danger = true }) catch return &.{};
            if (self.merge.active) list.append(arena, .{ .key = "a", .label = "abort merge", .action = .abort_merge, .danger = true }) catch return &.{};
        } else {
            if (self.layout.detail_width == 0 and self.filesAvailable()) {
                list.append(arena, .{ .key = "→", .label = "view all files", .action = .focus_files }) catch return &.{};
            }
            if (!self.layout.row_buttons) {
                list.appendSlice(arena, self.spoken(self.rowActions(), current_branch)) catch return &.{};
            }
            if (self.selectedCommit()) |commit| switch (commit.kind) {
                .commit => {
                    list.append(arena, .{ .key = "y", .label = "copy the commit id", .action = .copy }) catch return &.{};
                    if (self.isOwn(commit.hash)) {
                        list.append(arena, .{ .key = "v", .label = "undo this commit", .action = .revert }) catch return &.{};
                    } else if (!self.merge.active) {
                        list.append(arena, .{
                            .key = "i",
                            .label = if (self.layout.compact) "copy to my branch" else std.fmt.allocPrint(arena, "copy this commit to {s}", .{current_branch}) catch return &.{},
                            .action = .pick,
                        }) catch return &.{};
                    }
                    if (tagOf(commit)) |name| {
                        list.appendSlice(arena, &.{
                            .{ .key = "t", .label = std.fmt.allocPrint(arena, "push the tag {s}", .{name}) catch return &.{}, .action = .push_tag },
                            .{ .label = std.fmt.allocPrint(arena, "delete the tag {s}", .{name}) catch return &.{}, .action = .delete_tag, .danger = true },
                        }) catch return &.{};
                    } else {
                        list.append(arena, .{ .key = "t", .label = "tag this commit", .action = .tag }) catch return &.{};
                    }
                    list.append(arena, .{ .key = "n", .label = "new branch from here", .action = .new_branch }) catch return &.{};
                    if (self.switchTarget() != null) {
                        list.append(arena, .{ .key = "w", .label = "new worktree from here", .action = .add_worktree }) catch return &.{};
                    }
                    if (self.canGoBack(commit)) list.append(arena, .{
                        .key = "b",
                        .label = if (self.layout.compact) "go back to here" else std.fmt.allocPrint(arena, "move {s} back to this commit", .{current_branch}) catch return &.{},
                        .action = .go_back,
                        .danger = true,
                    }) catch return &.{};
                },
                .stash => list.append(arena, .{ .key = "y", .label = "copy the commit id", .action = .copy }) catch return &.{},
                .changes => list.append(arena, .{ .key = "n", .label = "new branch", .action = .new_branch }) catch return &.{},
            };
        }
        if (self.focus == .files) return list.items;
        if (list.items.len > 0) list.append(arena, .{ .label = "", .rule = true }) catch return &.{};
        if (self.focus == .graph) list.append(arena, if (self.filter().len > 0)
            .{ .label = "show all commits again", .action = .clear_search }
        else
            .{ .key = "/", .label = "search commits", .action = .search }) catch return &.{};
        if (self.remote_info.url_len > 0) {
            const info = &self.remote_info;
            const label = std.fmt.allocPrint(arena, "copy the link to {s} {s}{d}: {s}", .{
                info.noun(), info.sign(), info.number, info.title_buf[0..info.title_len],
            }) catch return &.{};
            list.append(arena, .{ .key = "Y", .label = label, .action = .copy_link }) catch return &.{};
        } else if (self.canRequest()) {
            const label: []const u8 = if (self.remote_info.kind == .gitlab) "open a merge request" else "open a pull request";
            list.append(arena, .{ .key = "o", .label = label, .action = .request }) catch return &.{};
        }
        if (!self.merge.active and self.focus == .graph) {
            if (primary != .push and self.canPush()) list.append(arena, .{ .key = "p", .label = "push", .action = .push }) catch return &.{};
            const behind = if (self.currentWorktree()) |wt| wt.status.behind > 0 else false;
            if (primary != .pull and behind) list.append(arena, .{ .key = "u", .label = "pull from the remote", .action = .pull }) catch return &.{};
        }
        list.append(arena, .{ .key = "r", .label = "fetch from the remote", .action = .reload }) catch return &.{};
        if (self.focus == .graph and (self.onChanges() or self.onHead())) {
            list.append(arena, .{ .label = "find lost commits", .action = .lost }) catch return &.{};
        }
        if (self.layout.compact) list.append(arena, .{ .key = "q", .label = "quit", .action = .quit }) catch return &.{};
        return list.items;
    }

    fn selectedFile(self: *const App) ?[]const u8 {
        const details = self.details orelse return null;
        if (self.file_selected >= details.files.len) return null;
        return details.files[self.file_selected].path;
    }

    fn canRequest(self: *const App) bool {
        const info = &self.remote_info;
        if (!info.loaded or info.number != 0 or self.target_len == 0) return false;
        const current = self.currentWorktree() orelse return false;
        const branch = current.branch orelse return false;
        if (!current.status.upstream or current.status.ahead > 0) return false;
        return !std.mem.eql(u8, branch, self.target_buf[0..self.target_len]);
    }

    fn copySelection(self: *App) void {
        var text: []const u8 = "";
        var shown: []const u8 = "";
        if (self.focus == .sidebar) {
            if (self.sideCount() == 0) return;
            text = switch (self.sideItem(self.side_selected)) {
                .worktree => |index| self.worktrees[index].path,
                .branch => |index| self.branches[index].name,
                .remote => |index| self.remotes[index].name,
            };
            shown = text;
        } else if (self.focus == .files) {
            const details = self.details orelse return;
            if (self.file_selected >= details.files.len) return;
            text = details.files[self.file_selected].path;
            shown = text;
        } else {
            const commit = self.selectedCommit() orelse return;
            if (commit.kind == .changes) return self.setMessage("select a commit first", .{});
            text = commit.hash;
            shown = commit.short();
        }
        self.vx.copyToSystemClipboard(self.tty.writer(), .{ .text = text }, null) catch
            return self.setMessage("the terminal did not take the copy", .{});
        self.setMessage("copied {s}", .{shown});
    }

    fn noteAuthor(self: *App, view: *const DiffView, index: usize) void {
        self.blame_len = 0;
        if (view.file >= view.diff.files.len or git.isRange(view.revision)) return;
        const file = view.diff.files[view.file];
        if (index >= file.lines.len or file.status == .added) return;
        const line = file.lines[index];
        if (line.kind == .add) return;
        const number = line.old orelse return;
        const arena = self.diff_arena.allocator();
        const revision: []const u8 = if (view.revision.len == 0)
            "HEAD"
        else
            std.fmt.allocPrint(arena, "{s}^", .{view.revision}) catch return;

        const Raced = union(enum) { found: git.Error![]const git.Blame, late: Io.Cancelable!void };
        var results: [2]Raced = undefined;
        var select: Io.Select(Raced) = .init(self.io, &results);
        select.concurrent(.found, git.Repo.blame, .{ self.backgroundRepo(), arena, @as(?[]const u8, revision), file.path, number, number }) catch return;
        select.concurrent(.late, Io.Timeout.sleep, .{ Io.Timeout{ .duration = .{ .raw = .fromMilliseconds(400), .clock = .awake } }, self.io }) catch {};
        const first = select.await() catch {
            select.cancelDiscard();
            return;
        };
        select.cancelDiscard();
        const list = switch (first) {
            .found => |answer| answer catch return,
            .late => return,
        };
        if (list.len == 0 or !list[0].committed()) return;
        const day = git.dayOf(list[0].time);
        const text = std.fmt.bufPrint(&self.blame_buf, " {s}, {s}: {s}", .{ list[0].author, day, list[0].subject }) catch
            (std.fmt.bufPrint(&self.blame_buf, " {s}, {s}", .{ list[0].author[0..@min(list[0].author.len, 80)], day }) catch return);
        self.blame_len = text.len;
    }

    fn freshLeftOut(self: *App, arena: Allocator) selection.LoadError![]const selection.Entry {
        const git_dir = self.repo.gitDir(arena) catch return &.{};
        return selection.load(arena, self.io, git_dir);
    }

    fn leftOutIds(self: *App, arena: Allocator, paths: []const []const u8) ![]const u64 {
        var ids: std.ArrayList(u64) = .empty;
        for (try self.freshLeftOut(arena)) |entry| {
            const included = for (paths) |path| {
                if (std.mem.eql(u8, path, entry.path)) break true;
            } else false;
            if (included) try ids.append(arena, entry.id);
        }
        return ids.items;
    }

    fn pruneLeftOut(self: *App, arena: Allocator) !void {
        const git_dir = self.repo.gitDir(arena) catch return;
        const present = try self.repo.hunkIds(arena);
        const known = selection.load(arena, self.io, git_dir) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Unreadable => return,
        };
        const kept = try selection.keep(arena, known, present);
        selection.save(arena, self.io, git_dir, kept) catch {};
    }

    fn partly(self: *const App, path: []const u8) bool {
        return selection.countFor(self.left_out, path) > 0;
    }

    fn isSkipped(self: *const App, path: []const u8) bool {
        for (self.skipped.items) |skipped| {
            if (std.mem.eql(u8, skipped, path)) return true;
        }
        return false;
    }

    fn picking(self: *const App) bool {
        return self.onChanges() and !self.merge.active;
    }

    fn hasConflict(self: *const App, path: []const u8) bool {
        for (self.merge.conflicts) |conflict| {
            if (std.mem.eql(u8, conflict, path)) return true;
        }
        return false;
    }

    fn switchTarget(self: *const App) ?[]const u8 {
        const current: []const u8 = if (self.currentWorktree()) |wt| wt.branch orelse "" else "";
        if (self.focus == .sidebar) {
            if (self.sideCount() == 0) return null;
            return switch (self.sideItem(self.side_selected)) {
                .worktree => null,
                .branch => |index| if (self.branches[index].current) null else self.branches[index].name,
                .remote => |index| self.remotes[index].name,
            };
        }
        if (self.commits.len == 0) return null;
        const commit = self.commits[self.selected];
        if (commit.kind != .commit) return null;
        const preferred = self.preferred_buf[0..self.preferred_len];
        var found: ?[]const u8 = null;
        for (commit.refs) |ref| {
            const usable = switch (ref.kind) {
                .local => !std.mem.eql(u8, ref.name, current),
                .remote => self.isRemoteOnly(ref.name),
                else => false,
            };
            if (!usable) continue;
            if (std.mem.eql(u8, ref.name, preferred)) return ref.name;
            if (found == null or (ref.kind == .local and self.isRemoteOnly(found.?))) found = ref.name;
        }
        return found;
    }

    fn isRemoteOnly(self: *const App, name: []const u8) bool {
        for (self.remotes) |remote| {
            if (std.mem.eql(u8, remote.name, name)) return true;
        }
        return false;
    }

    fn headCommit(self: *const App) ?git.Commit {
        const current = self.currentWorktree() orelse return null;
        const index = self.findCommit(current.head) orelse return null;
        return self.commits[index];
    }

    fn canAmend(self: *const App) bool {
        const current = self.currentWorktree() orelse return false;
        if (current.branch == null or self.merge.active) return false;
        if (current.status.upstream and current.status.ahead == 0) return false;
        return self.headCommit() != null;
    }

    fn onHead(self: *const App) bool {
        const current = self.currentWorktree() orelse return false;
        if (self.commits.len == 0) return false;
        const commit = self.commits[self.selected];
        return commit.kind == .commit and std.mem.eql(u8, commit.hash, current.head);
    }

    fn branchActions(self: *const App) []const Hint {
        const target = self.switchTarget() orelse return &.{};
        const actions = &[_]Hint{
            .{ .key = "s", .label = "switch", .action = .switch_branch },
            .{ .key = "m", .label = "merge", .action = .merge_branch },
            .{ .key = "x", .label = "delete", .action = .discard, .danger = true },
        };
        if (self.merge.active) return &.{};
        return if (self.isRemoteOnly(target)) actions[0..2] else actions;
    }

    fn spoken(self: *App, short: []const Hint, current_branch: []const u8) []const Hint {
        const arena = self.frame_arena.allocator();
        const list = arena.dupe(Hint, short) catch return short;
        const target = self.switchTarget() orelse "";
        const on_stash = if (self.focus == .graph) if (self.selectedCommit()) |commit| commit.kind == .stash else false else false;
        const room = self.vx.screen.width -| 6;
        for (list) |*hint| {
            const action = hint.action orelse continue;
            const brief = hint.label;
            defer if (hint.label.len > room and brief.len < hint.label.len) {
                hint.label = brief;
            };
            hint.label = switch (action) {
                .switch_branch => std.fmt.allocPrint(arena, "switch to {s}", .{target}) catch continue,
                .merge_branch => std.fmt.allocPrint(arena, "merge {s} into {s}", .{ target, current_branch }) catch continue,
                .discard => if (on_stash) "delete these stashed changes" else std.fmt.allocPrint(arena, "delete the branch {s}", .{target}) catch continue,
                .stash => if (on_stash) "bring these changes back" else "set the changes aside",
                .amend => "change the last commit",
                else => continue,
            };
        }
        return list;
    }

    fn rowActions(self: *App) []const Hint {
        const arena = self.frame_arena.allocator();
        var list: std.ArrayList(Hint) = .empty;
        if (self.commits.len == 0 or self.focus == .sidebar) return &.{};
        const commit = self.commits[self.selected];
        switch (commit.kind) {
            .changes => if (!self.merge.active) {
                list.append(arena, .{ .key = "z", .label = "stash", .action = .stash }) catch return &.{};
            },
            .stash => list.appendSlice(arena, &.{
                .{ .key = "z", .label = "apply", .action = .stash },
                .{ .key = "x", .label = "delete", .action = .discard, .danger = true },
            }) catch return &.{},
            .commit => {
                list.appendSlice(arena, self.branchActions()) catch return &.{};
                if (self.onHead() and self.canAmend()) {
                    list.append(arena, .{ .key = "e", .label = "amend", .action = .amend }) catch return &.{};
                }
            },
        }
        return list.items;
    }

    fn drawButtons(self: *App, win: Window, y: u16, origin_x: u16, origin_y: u16) u16 {
        const actions = self.rowActions();
        if (actions.len == 0) return 0;
        const bg = self.theme.selection(false);
        const spread = self.layout.compact and actions.len > 1;
        const keys = !self.layout.compact;

        const count: u16 = @intCast(actions.len);
        var total: u16 = 0;
        var widest: u16 = 0;
        for (actions) |hint| {
            total += win.gwidth(hint.label) + 3 + (if (keys) @as(u16, 2) else 0);
            widest = @max(widest, win.gwidth(hint.label));
        }
        if (spread) {
            if ((widest + 1) * count + 1 > win.width) return 0;
        } else if (total + 1 > win.width) return 0;

        var col: u16 = if (spread) 1 else win.width - total;
        for (actions) |hint| {
            const text_width = win.gwidth(hint.label) + (if (keys) @as(u16, 2) else 0);
            const width: u16 = if (spread) (win.width - 1 - count) / count else text_width + 2;
            win.child(.{ .x_off = col, .y_off = y, .width = width, .height = 1 }).fill(.{ .style = .{ .bg = bg } });
            var text_x = col + (width -| text_width) / 2;
            if (keys) {
                text_x = put(win, text_x, y, width, hint.key orelse "", .{ .fg = self.theme.accent(), .bg = bg, .bold = true }) + 1;
            }
            _ = put(win, text_x, y, width, hint.label, .{
                .fg = if (hint.danger) self.theme.negative() else self.theme.muted(),
                .bg = bg,
            });
            if (hint.action) |action| self.addHit(origin_x + col, origin_x + col + width, origin_y + y, action);
            col += width + 1;
        }
        self.layout.row_buttons = true;
        return total;
    }

    fn toggleFile(self: *App, index: usize) !void {
        if (!self.picking()) return;
        const details = self.details orelse return;
        if (index >= details.files.len) return;
        const path = details.files[index].path;
        for (self.skipped.items, 0..) |skipped, slot| {
            if (!std.mem.eql(u8, skipped, path)) continue;
            self.gpa.free(self.skipped.swapRemove(slot));
            self.skipped_present -|= 1;
            return;
        }
        const copy = try self.gpa.dupe(u8, path);
        errdefer self.gpa.free(copy);
        try self.skipped.append(self.gpa, copy);
        self.skipped_present += 1;
    }

    fn syncSkips(self: *App, arena: Allocator) !void {
        self.skipped_present = 0;
        if (self.skipped.items.len == 0) return;
        if (self.merge.active) {
            const merged = try self.repo.mergedPaths(arena);
            var slot: usize = 0;
            while (slot < self.skipped.items.len) {
                const brought = for (merged) |path| {
                    if (std.mem.eql(u8, path, self.skipped.items[slot])) break true;
                } else false;
                if (brought) self.gpa.free(self.skipped.swapRemove(slot)) else slot += 1;
            }
        }
        const changes = self.loaded_changes orelse try self.repo.changes(arena);
        for (changes.files) |file| {
            if (self.isSkipped(file.path)) self.skipped_present += 1;
        }
    }

    fn hasChanges(self: *const App) bool {
        return self.all_commits.len > 0 and self.all_commits[0].kind == .changes;
    }

    fn canPush(self: *const App) bool {
        const current = self.currentWorktree() orelse return false;
        if (current.branch == null) return false;
        if (current.status.behind > 0) return false;
        return current.status.ahead > 0 or !current.status.upstream;
    }

    fn filesAvailable(self: *const App) bool {
        const details = self.details orelse return false;
        return details.files.len > 0;
    }

    fn message(self: *const App) []const u8 {
        return self.message_buf[0..self.message_len];
    }

    fn sideCount(self: *const App) usize {
        return self.worktrees.len + self.branches.len + self.remotes.len;
    }

    fn sideItem(self: *const App, index: usize) SideItem {
        if (index < self.worktrees.len) return .{ .worktree = index };
        const rest = index - self.worktrees.len;
        if (rest < self.branches.len) return .{ .branch = rest };
        return .{ .remote = rest - self.branches.len };
    }

    fn handle(self: *App, event: Event) !void {
        if (self.input == null) self.rememberState();
        switch (event) {
            .winsize => |size| try self.vx.resize(self.gpa, self.tty.writer(), size),
            .color_report => |report| if (report.kind == .bg) self.theme.setBackground(report.value),
            .cap_kitty_graphics => {},
            .graphics_reply => |reply| {
                const image = self.links.image orelse return;
                if (reply.image_id == image.id and reply.err != null) {
                    self.links.clear(self.vx, self.tty.writer());
                    self.links.disabled = true;
                }
            },
            .details => self.takeDetails(),
            .key_press => |key| try self.handleKey(key),
            .paste => |pasted| {
                defer self.gpa.free(pasted);
                try self.handlePaste(pasted);
            },
            .mouse => |mouse| try self.handleMouse(mouse),
            .control => try self.handleControl(),
            .refresh => if (self.input == null and self.diff_view == null) try self.reload(),
            .remote => self.takeRemote(),
        }
    }

    fn handleInput(self: *App, key: Key) !void {
        const input = if (self.input) |*value| value else return;
        if (key.matches(Key.escape, .{}) or key.matches('c', .{ .ctrl = true })) return self.perform(.cancel);
        if (key.matches(Key.enter, .{})) return self.perform(.submit);
        if (!input.asks()) return;
        if (key.matches(Key.backspace, .{})) {
            input.deleteLast();
        } else {
            if (key.mods.ctrl or key.mods.alt or key.mods.super) return;
            const text = key.text orelse return;
            const dashed = (input.kind == .branch or input.kind == .worktree or input.kind == .tag) and std.mem.eql(u8, text, " ");
            input.append(if (dashed) "-" else text);
        }
        if (input.kind == .search) {
            var query_buf: [240]u8 = undefined;
            const query = input.text();
            @memcpy(query_buf[0..query.len], query);
            try self.setFilter(query_buf[0..query.len]);
        }
    }

    fn handlePaste(self: *App, pasted: []const u8) !void {
        const input = if (self.input) |*value| value else return;
        if (!input.asks()) return;
        const dashed = input.kind == .branch or input.kind == .worktree;
        var gap = false;
        var index: usize = 0;
        while (index < pasted.len) {
            const slice = pasted[index..][0..gitte.text.step(pasted[index..])];
            index += slice.len;
            const blank = slice.len == 1 and (slice[0] == ' ' or slice[0] == '\n' or slice[0] == '\r' or slice[0] == '\t');
            if (blank) {
                gap = input.text().len > 0;
                continue;
            }
            if (!gitte.text.isClean(slice, .line)) continue;
            if (gap) input.append(if (dashed) "-" else " ");
            gap = false;
            input.append(slice);
        }
        if (input.kind == .search) {
            var query_buf: [240]u8 = undefined;
            const query = input.text();
            @memcpy(query_buf[0..query.len], query);
            try self.setFilter(query_buf[0..query.len]);
        }
    }

    fn handleMenu(self: *App, key: Key, selected: usize) !void {
        const items = self.menuItems();
        if (items.len == 0 or key.matches(Key.escape, .{}) or key.matches('.', .{}) or key.matches('q', .{})) {
            self.menu = null;
            self.lost = null;
        } else if (key.matches('c', .{ .ctrl = true })) {
            try self.perform(.quit);
        } else if (key.matches('j', .{}) or key.matches(Key.down, .{})) {
            var next = @min(selected + 1, items.len - 1);
            if (items[next].rule and next + 1 < items.len) next += 1;
            if (!items[next].rule) self.menu = next;
        } else if (key.matches('k', .{}) or key.matches(Key.up, .{})) {
            var next = @min(selected, items.len - 1) -| 1;
            if (items[next].rule and next > 0) next -= 1;
            if (!items[next].rule) self.menu = next;
        } else if (key.matches(Key.right, .{}) and self.lost == null and self.focus == .graph and self.filesAvailable()) {
            self.menu = null;
            try self.perform(.focus_files);
        } else if (key.matches(Key.enter, .{})) {
            const action = items[@min(selected, items.len - 1)].action orelse return;
            self.menu = null;
            self.menu_choice = @min(selected, items.len - 1);
            try self.perform(action);
        } else {
            const text = key.text orelse return;
            for (items) |item| {
                const item_key = item.key orelse continue;
                if (!std.mem.eql(u8, item_key, text)) continue;
                const action = item.action orelse return;
                self.menu = null;
                return self.perform(action);
            }
        }
    }

    fn handleKey(self: *App, key: Key) !void {
        self.message_len = 0;
        if (self.input != null) return self.handleInput(key);
        if (self.menu) |selected| return self.handleMenu(key, selected);
        if (self.diff_view) |*view| {
            if (key.matches('c', .{ .ctrl = true })) return self.perform(.quit);
            if (key.matches('q', .{}) or key.matches(Key.escape, .{})) return self.perform(.close_diff);
            if (key.matches('c', .{})) return self.perform(.comment);
            if (key.matches('y', .{})) return self.perform(.copy_comments);
            if (key.matches(Key.space, .{}) and view.pickable()) return self.perform(.toggle_hunk);
            view.handleKey(key);
            return;
        }
        if (key.matches('q', .{}) or key.matches('c', .{ .ctrl = true })) {
            try self.perform(.quit);
        } else if (key.matches(Key.escape, .{})) {
            if (self.focus == .graph and self.filter().len > 0) return self.perform(.clear_search);
            self.focus = .graph;
        } else if (key.matches('.', .{})) {
            try self.perform(.more);
        } else if (key.matches('/', .{})) {
            try self.perform(.search);
        } else if (key.matches('y', .{})) {
            try self.perform(.copy);
        } else if (key.matches('Y', .{}) or key.matches('y', .{ .shift = true })) {
            try self.perform(.copy_link);
        } else if (key.matches('v', .{})) {
            try self.perform(.revert);
        } else if (key.matches('o', .{})) {
            try self.perform(.request);
        } else if (key.matches('w', .{})) {
            try self.perform(.add_worktree);
        } else if (key.matches('i', .{}) and self.focus == .graph) {
            try self.perform(.pick);
        } else if (key.matches('t', .{}) and self.focus == .graph) {
            const tagged = if (self.selectedCommit()) |commit| tagOf(commit) != null else false;
            try self.perform(if (tagged) .push_tag else .tag);
        } else if (key.matches('b', .{}) and self.focus == .graph) {
            try self.perform(.go_back);
        } else if (key.matches('1', .{}) and self.focus == .files) {
            try self.perform(.keep_mine);
        } else if (key.matches('2', .{}) and self.focus == .files) {
            try self.perform(.keep_theirs);
        } else if (key.matches('j', .{}) or key.matches(Key.down, .{})) {
            self.move(1);
        } else if (key.matches('k', .{}) or key.matches(Key.up, .{})) {
            self.move(-1);
        } else if (key.matches(Key.page_down, .{}) or key.matches('d', .{ .ctrl = true })) {
            self.move(self.pageStep());
        } else if (key.matches(Key.page_up, .{}) or key.matches('u', .{ .ctrl = true })) {
            self.move(-self.pageStep());
        } else if (key.matches('g', .{}) or key.matches(Key.home, .{})) {
            self.move(-std.math.maxInt(i32));
        } else if (key.matches('G', .{}) or key.matches(Key.end, .{})) {
            self.move(std.math.maxInt(i32));
        } else if (key.matches(Key.tab, .{}) or key.matches(Key.tab, .{ .shift = true })) {
            try self.perform(.toggle_focus);
        } else if (key.matches('h', .{}) or key.matches(Key.left, .{})) {
            self.focus = if (self.focus == .files) .graph else .sidebar;
        } else if (key.matches('l', .{}) or key.matches(Key.right, .{})) {
            if (self.focus == .sidebar) self.focus = .graph else try self.perform(.focus_files);
        } else if (key.matches(Key.enter, .{})) {
            try self.perform(.activate);
        } else if (key.matches(' ', .{})) {
            try self.perform(.toggle_file);
        } else if (key.matches('s', .{})) {
            try self.perform(.switch_branch);
        } else if (key.matches('n', .{})) {
            try self.perform(.new_branch);
        } else if (key.matches('x', .{})) {
            try self.perform(.discard);
        } else if (key.matches('a', .{})) {
            try self.perform(.abort_merge);
        } else if (key.matches('m', .{})) {
            try self.perform(.merge_branch);
        } else if (key.matches('e', .{})) {
            try self.perform(.amend);
        } else if (key.matches('z', .{})) {
            try self.perform(.stash);
        } else if (key.matches('c', .{})) {
            try self.perform(.commit);
        } else if (key.matches('p', .{})) {
            try self.perform(.push);
        } else if (key.matches('u', .{})) {
            try self.perform(.pull);
        } else if (key.matches('r', .{})) {
            try self.perform(.reload);
        }
    }

    fn perform(self: *App, action: Action) !void {
        switch (action) {
            .quit => self.quit = true,
            .more => self.menu = if (self.menu == null) 0 else null,
            .search => {
                self.focus = .graph;
                var input: Input = .{ .kind = .search };
                input.append(self.filter_buf[0..self.filter_len]);
                self.input = input;
            },
            .clear_search => {
                self.focus = .graph;
                try self.setFilter("");
            },
            .copy => self.copySelection(),
            .pick => {
                const commit = self.selectedCommit() orelse return;
                if (commit.kind != .commit) return self.setMessage("select a commit first", .{});
                if (self.merge.active) return self.setMessage("finish or abort the merge first", .{});
                var input: Input = .{ .kind = .pick };
                input.setSubject(commit.hash);
                input.append(commit.subject[0..@min(commit.subject.len, input.buf.len)]);
                self.input = input;
            },
            .tag => {
                const commit = self.selectedCommit() orelse return;
                if (commit.kind != .commit) return self.setMessage("select a commit first", .{});
                var input: Input = .{ .kind = .tag };
                input.setSubject(commit.hash);
                self.input = input;
            },
            .delete_tag => {
                const commit = self.selectedCommit() orelse return;
                const name = tagOf(commit) orelse return self.setMessage("this commit has no tag", .{});
                var input: Input = .{ .kind = .delete_tag };
                if (name.len > input.subject_buf.len) return self.setError("tag name too long");
                input.setSubject(name);
                self.input = input;
            },
            .push_tag => {
                const commit = self.selectedCommit() orelse return;
                const name = tagOf(commit) orelse return self.setMessage("this commit has no tag", .{});
                var name_buf: [256]u8 = undefined;
                if (name.len > name_buf.len) return self.setError("tag name too long");
                @memcpy(name_buf[0..name.len], name);
                self.busy("pushing…");
                try self.finish(try self.repo.pushTag(self.frame_arena.allocator(), name_buf[0..name.len]), "tag pushed");
            },
            .go_back => {
                const commit = self.selectedCommit() orelse return;
                if (!self.canGoBack(commit)) return self.setMessage("there is nothing after this commit that could be left behind", .{});
                var input: Input = .{ .kind = .go_back };
                input.setSubject(commit.hash);
                input.append(commit.subject[0..@min(commit.subject.len, input.buf.len)]);
                self.input = input;
            },
            .lost => {
                _ = self.lost_arena.reset(.retain_capacity);
                const found = try self.repo.lost(self.lost_arena.allocator(), 30);
                if (found.len == 0) return self.setMessage("nothing is lost, every commit is on a branch or tag", .{});
                self.lost = found;
                self.menu = 0;
            },
            .restore => {
                const entries = self.lost orelse return;
                self.lost = null;
                if (self.menu_choice >= entries.len) return;
                var input: Input = .{ .kind = .branch };
                input.setSubject(entries[self.menu_choice].hash);
                input.append("restored");
                self.input = input;
            },
            .file_history => {
                const path = self.selectedFile() orelse return;
                var query_buf: [240]u8 = undefined;
                const query = std.fmt.bufPrint(&query_buf, "file:{s}", .{path}) catch return self.setError("file path too long");
                self.focus = .graph;
                try self.setFilter(query);
                if (self.commits.len == 0) {
                    try self.setFilter("");
                    return self.setMessage("no commit has changed this file yet", .{});
                }
                self.selected = 0;
            },
            .keep_mine, .keep_theirs => {
                const path = self.selectedFile() orelse return;
                if (!self.hasConflict(path)) return self.setMessage("this file is not in conflict", .{});
                var input: Input = .{ .kind = if (action == .keep_mine) .keep_mine else .keep_theirs };
                if (path.len > input.subject_buf.len) return self.setError("file path too long");
                input.setSubject(path);
                self.input = input;
            },
            .copy_link => {
                const info = &self.remote_info;
                if (info.url_len == 0) return;
                self.vx.copyToSystemClipboard(self.tty.writer(), .{ .text = info.url_buf[0..info.url_len] }, null) catch
                    return self.setMessage("the terminal did not take the copy", .{});
                self.setMessage("copied the link to {s}{d}", .{ info.sign(), info.number });
            },
            .request => {
                if (self.remote_info.number != 0) return self.setMessage("this branch already has an open {s}", .{self.remote_info.noun()});
                if (!self.remote_info.loaded) return self.setMessage("the remote has not answered yet, try again in a moment", .{});
                if (!self.canRequest()) return self.setMessage("push a branch other than the main one first", .{});
                var input: Input = .{ .kind = .request };
                const subject = self.repo.lastSubject(self.frame_arena.allocator()) catch "";
                input.append(subject[0..@min(subject.len, input.buf.len)]);
                self.input = input;
            },
            .revert => {
                const commit = self.selectedCommit() orelse return;
                if (commit.kind != .commit) return self.setMessage("select a commit first", .{});
                if (self.merge.active) return self.setMessage("finish or abort the merge first", .{});
                if (!self.isOwn(commit.hash)) return self.setMessage("not on your branch, nothing to undo", .{});
                var input: Input = .{ .kind = .revert };
                input.setSubject(commit.hash);
                input.append(commit.subject[0..@min(commit.subject.len, input.buf.len)]);
                self.input = input;
            },
            .add_worktree => {
                var input: Input = .{ .kind = .worktree };
                if (self.focus == .sidebar) {
                    if (self.sideCount() > 0) switch (self.sideItem(self.side_selected)) {
                        .worktree => {},
                        .branch => |index| input.append(self.branches[index].name),
                        .remote => |index| input.append(self.remotes[index].name),
                    };
                } else if (self.selectedCommit()) |commit| {
                    if (commit.kind == .commit) input.setSubject(commit.hash);
                }
                self.input = input;
            },
            .toggle_focus => self.focus = if (self.focus == .graph) .sidebar else .graph,
            .focus_files => {
                self.loadDetails();
                if (self.filesAvailable()) self.focus = .files;
            },
            .toggle_file => if (self.focus == .files) try self.toggleFile(self.file_selected),
            .switch_branch => {
                const target = self.switchTarget() orelse return self.setMessage("select another branch first", .{});
                var name_buf: [256]u8 = undefined;
                if (target.len > name_buf.len) return;
                @memcpy(name_buf[0..target.len], target);
                self.busy("switching…");
                const outcome = try self.repo.switchTo(self.frame_arena.allocator(), name_buf[0..target.len]);
                if (outcome.ok) self.focus = .graph;
                try self.finish(outcome, "switched");
                if (outcome.ok) {
                    const head: []const u8 = if (self.currentWorktree()) |wt| wt.head else "";
                    if (self.findCommit(head)) |index| self.selected = index;
                }
            },
            .new_branch => {
                var input: Input = .{ .kind = .branch };
                if (self.focus != .sidebar and self.commits.len > 0 and self.commits[self.selected].kind == .commit) {
                    input.setSubject(self.commits[self.selected].hash);
                }
                self.input = input;
            },
            .discard => {
                if (self.focus == .sidebar and self.sideCount() > 0) switch (self.sideItem(self.side_selected)) {
                    .worktree => |index| {
                        const wt = self.worktrees[index];
                        if (std.mem.eql(u8, wt.path, self.repo.root)) return self.setMessage("you are in this folder, it cannot be removed", .{});
                        var input: Input = .{ .kind = .remove_worktree };
                        if (wt.path.len > input.subject_buf.len) return self.setError("folder path too long");
                        input.setSubject(wt.path);
                        input.append(wt.branch orelse "");
                        self.input = input;
                        return;
                    },
                    else => {},
                };
                if (self.focus != .files) {
                    if (self.focus == .graph and self.commits.len > 0 and self.commits[self.selected].kind == .stash) {
                        var input: Input = .{ .kind = .drop_stash };
                        input.setSubject(self.commits[self.selected].hash);
                        self.input = input;
                        return;
                    }
                    const target = self.switchTarget() orelse return;
                    if (self.isRemoteOnly(target)) return self.setMessage("that branch exists only on the remote", .{});
                    var input: Input = .{ .kind = .delete_branch };
                    if (target.len > input.subject_buf.len) return self.setError("branch name too long");
                    input.setSubject(target);
                    self.input = input;
                    return;
                }
                self.confirmDiscard();
            },
            .merge_branch => {
                if (self.merge.active) return self.setMessage("finish or abort the merge first", .{});
                const target = self.switchTarget() orelse return self.setMessage("select another branch first", .{});
                var input: Input = .{ .kind = .merge_branch };
                if (target.len > input.subject_buf.len) return self.setError("branch name too long");
                input.setSubject(target);
                self.input = input;
            },
            .amend => {
                if (!self.canAmend()) return self.setMessage("the last commit is already pushed", .{});
                const head = self.headCommit() orelse return;
                var input: Input = .{ .kind = .amend };
                input.append(head.subject);
                self.input = input;
            },
            .stash => {
                if (self.focus == .graph and self.commits.len > 0 and self.commits[self.selected].kind == .stash) {
                    var hash_buf: [64]u8 = undefined;
                    const hash = self.commits[self.selected].hash;
                    if (hash.len > hash_buf.len) return;
                    @memcpy(hash_buf[0..hash.len], hash);
                    self.busy("bringing back…");
                    const outcome = try self.repo.stashPop(self.frame_arena.allocator(), hash_buf[0..hash.len]);
                    try self.finish(outcome, "stash is back");
                    if (outcome.ok) self.selected = 0;
                    return;
                }
                if (self.merge.active) return self.setMessage("finish or abort the merge first", .{});
                if (!self.hasChanges()) return self.setMessage("nothing to set aside", .{});
                self.input = .{ .kind = .stash };
            },
            .abort_merge => if (self.merge.active) {
                self.input = .{ .kind = .abort };
            },
            .activate => switch (self.focus) {
                .graph => try self.openDiff(0),
                .files => try self.openDiff(self.file_selected),
                .sidebar => try self.jumpToSideItem(),
            },
            .commit => {
                if (!self.hasChanges() and !self.merge.active) return self.setMessage("nothing to commit", .{});
                const current = self.currentWorktree() orelse return;
                if (self.merge.conflicts.len > 0) {
                    return self.setMessage("fix conflicts first ({d})", .{self.merge.conflicts.len});
                }
                if (self.merge.active) {
                    var input: Input = .{};
                    if (self.repo.mergeSubject(self.frame_arena.allocator())) |subject| {
                        input.append(subject[0..@min(subject.len, input.buf.len)]);
                    } else {
                        input.append("Merge remote changes into ");
                        input.append(current.branch orelse "this branch");
                    }
                    self.input = input;
                    return;
                }
                if (self.skipped_present >= current.status.changes) {
                    return self.setMessage("every file is left out, include one first", .{});
                }
                self.input = .{};
            },
            .cancel => {
                const searching = if (self.input) |input| input.kind == .search else false;
                self.input = null;
                if (searching) try self.setFilter("");
            },
            .submit => {
                const input = self.input orelse return;
                const text = std.mem.trim(u8, input.text(), " ");
                switch (input.kind) {
                    .commit => {},
                    .branch => {
                        if (text.len == 0) return self.setMessage("type a name first", .{});
                        self.busy("creating…");
                        const start: ?[]const u8 = if (input.subject_len > 0) input.subject() else null;
                        const outcome = try self.repo.createBranch(self.frame_arena.allocator(), text, start);
                        if (outcome.ok) self.input = null;
                        return self.finish(outcome, "created and switched");
                    },
                    .discard => {
                        self.input = null;
                        self.busy("discarding…");
                        return self.finish(try self.repo.discard(self.frame_arena.allocator(), input.subject()), "discarded");
                    },
                    .merge => {
                        self.input = null;
                        self.busy("merging…");
                        try self.finish(try self.repo.pullMerge(self.frame_arena.allocator()), "merged");
                        if (self.merge.active) self.selected = 0;
                        return;
                    },
                    .abort => {
                        self.input = null;
                        self.busy("aborting…");
                        return self.finish(try self.repo.abortMerge(self.frame_arena.allocator()), "merge aborted");
                    },
                    .amend => {
                        if (text.len == 0) return self.setMessage("type a message first", .{});
                        if (try self.movedOn()) return;
                        const chosen = self.freshLeftOut(self.frame_arena.allocator()) catch |err| switch (err) {
                            error.OutOfMemory => return error.OutOfMemory,
                            error.Unreadable => return self.setError("the lines you left out could not be read, nothing was committed"),
                        };
                        if (self.hasChanges() and chosen.len > 0) {
                            return self.setMessage("changing the last commit takes whole files, put the left out lines back in first", .{});
                        }
                        self.busy("saving…");
                        const arena = self.frame_arena.allocator();
                        var paths: ?[]const []const u8 = null;
                        if (!self.hasChanges()) {
                            paths = &.{};
                        } else if (self.skipped_present > 0) {
                            const changes = try self.repo.changes(arena);
                            var list: std.ArrayList([]const u8) = .empty;
                            for (changes.files) |file| {
                                if (!self.isSkipped(file.path)) try list.append(arena, file.path);
                            }
                            paths = list.items;
                        }
                        const outcome = try self.repo.amend(arena, text, paths);
                        if (outcome.ok) {
                            self.input = null;
                            for (self.skipped.items) |path| self.gpa.free(path);
                            self.skipped.clearRetainingCapacity();
                            self.skipped_present = 0;
                        }
                        return self.finish(outcome, "last commit changed");
                    },
                    .stash => {
                        self.input = null;
                        self.busy("setting aside…");
                        return self.finish(try self.repo.stashPush(self.frame_arena.allocator(), text), "set aside");
                    },
                    .merge_branch => {
                        self.input = null;
                        self.busy("merging…");
                        try self.finish(try self.repo.mergeBranch(self.frame_arena.allocator(), input.subject()), "merged");
                        if (self.merge.active) self.selected = 0;
                        return;
                    },
                    .delete_branch => {
                        self.input = null;
                        self.busy("deleting…");
                        return self.finish(try self.repo.deleteBranch(self.frame_arena.allocator(), input.subject()), "branch deleted");
                    },
                    .drop_stash => {
                        self.input = null;
                        self.busy("deleting…");
                        return self.finish(try self.repo.stashDrop(self.frame_arena.allocator(), input.subject()), "stash deleted");
                    },
                    .comment => {
                        const view = if (self.diff_view) |*value| value else return;
                        const spot = view.place(self.comment_index) orelse return;
                        const arena = self.diff_arena.allocator();
                        const file = view.diff.files[view.file];
                        const git_dir = try self.repo.gitDir(arena);
                        const known = review.load(arena, self.io, git_dir) catch |err| switch (err) {
                            error.OutOfMemory => return err,
                            error.Unreadable => return self.setError("the comments could not be read, nothing was changed"),
                        };
                        const next = try review.set(arena, known, .{
                            .revision = view.revision,
                            .file = file.path,
                            .line = spot.line,
                            .side = spot.side,
                            .code = file.lines[self.comment_index].text,
                            .text = try arena.dupe(u8, text),
                        });
                        self.input = null;
                        review.save(arena, self.io, git_dir, next) catch return self.setError("the comment could not be saved");
                        view.comments = next;
                        self.setMessage("{s}", .{if (text.len == 0) "comment removed" else "comment saved for your agent"});
                        return;
                    },
                    .search => {
                        self.input = null;
                        if (self.filter().len > 0 and self.commits.len == 0) {
                            try self.setFilter("");
                            self.setMessage("no commit matches that", .{});
                        }
                        return;
                    },
                    .request => {
                        if (text.len == 0) return self.setMessage("type a title first", .{});
                        const current = self.currentWorktree() orelse return;
                        const branch = current.branch orelse return;
                        self.busy("creating…");
                        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
                        defer arena_state.deinit();
                        const arena = arena_state.allocator();
                        const url = (self.repo.remoteUrl(arena, branch) catch null) orelse {
                            self.reportStatus(.idle);
                            self.input = null;
                            return self.setError("this repository has no remote");
                        };
                        const forced = cliForge(self.repo.setting(arena, "gitte.forge") catch null) catch null;
                        const made = forge.create(arena, self.io, .{
                            .root = self.repo.root,
                            .env = self.env,
                            .remote_url = url,
                            .forced = forced,
                            .source = self.repo.remoteBranch(arena, branch) catch branch,
                            .target = self.target_buf[0..self.target_len],
                            .title = text,
                        }) catch |err| {
                            self.reportStatus(.idle);
                            return self.setError(switch (err) {
                                error.OutOfMemory => return err,
                                error.NoLogin => "git has no login stored for the host, see gitte remote --help",
                                error.LoginRefused, error.NotFound => "the login may not write to this project",
                                error.NoRemote => "the remote is not on GitLab or GitHub",
                                else => "the host of the remote did not answer",
                            });
                        };
                        self.reportStatus(.idle);
                        const found = made.request orelse {
                            var reason_buf: [160]u8 = undefined;
                            const reason = if (made.problem.len > 0) made.problem else "the host refused it without a reason";
                            const len = @min(reason.len, reason_buf.len);
                            @memcpy(reason_buf[0..len], reason[0..len]);
                            return self.setError(reason_buf[0..len]);
                        };
                        self.input = null;
                        self.setMessage("{s} {s}{d}", .{ if (made.created) "created" else "already open:", made.sign(), found.number });
                        self.remote_pushed = true;
                        self.askRemote();
                        return;
                    },
                    .pick => {
                        self.input = null;
                        self.busy("copying…");
                        try self.finish(try self.repo.pick(self.frame_arena.allocator(), input.subject()), "copied as a new commit");
                        const head: []const u8 = if (self.currentWorktree()) |wt| wt.head else "";
                        if (self.findCommit(head)) |index| self.selected = index;
                        return;
                    },
                    .tag => {
                        if (text.len == 0) return self.setMessage("type a name first", .{});
                        self.busy("tagging…");
                        const outcome = try self.repo.createTag(self.frame_arena.allocator(), text, input.subject(), null);
                        if (outcome.ok) self.input = null;
                        return self.finish(outcome, "tagged, push the tag from more when it is ready");
                    },
                    .delete_tag => {
                        self.input = null;
                        self.busy("deleting…");
                        return self.finish(try self.repo.deleteTag(self.frame_arena.allocator(), input.subject()), "tag deleted");
                    },
                    .go_back => {
                        self.input = null;
                        self.busy("going back…");
                        try self.finish(try self.repo.moveBack(self.frame_arena.allocator(), input.subject()), "went back, find lost commits brings them back");
                        const head: []const u8 = if (self.currentWorktree()) |wt| wt.head else "";
                        if (self.findCommit(head)) |index| self.selected = index;
                        return;
                    },
                    .keep_mine, .keep_theirs => {
                        self.input = null;
                        self.busy("settling…");
                        const side: gitte.conflict.Side = if (input.kind == .keep_mine) .mine else .theirs;
                        return self.finish(try self.repo.resolveConflict(self.frame_arena.allocator(), input.subject(), side), "conflicts settled in this file");
                    },
                    .revert => {
                        self.input = null;
                        self.busy("undoing…");
                        try self.finish(try self.repo.revert(self.frame_arena.allocator(), input.subject()), "undone with a new commit");
                        const head: []const u8 = if (self.currentWorktree()) |wt| wt.head else "";
                        if (self.findCommit(head)) |index| self.selected = index;
                        return;
                    },
                    .worktree => {
                        if (text.len == 0) return self.setMessage("type a branch name first", .{});
                        self.busy("creating…");
                        const arena = self.frame_arena.allocator();
                        const known = self.isRemoteOnly(text);
                        const path = try git.worktreePath(arena, self.repo.root, if (known) git.localName(text) else text);
                        var name_buf: [256]u8 = undefined;
                        const name = std.fs.path.basename(path);
                        const name_len = @min(name.len, name_buf.len);
                        @memcpy(name_buf[0..name_len], name[0..name_len]);
                        const start: ?[]const u8 = if (input.subject_len > 0) input.subject() else null;
                        const outcome = try self.repo.addWorktree(arena, text, path, start);
                        if (outcome.ok) self.input = null;
                        try self.finish(outcome, "created");
                        if (outcome.ok) self.setMessage("created the folder {s}", .{name_buf[0..name_len]});
                        return;
                    },
                    .remove_worktree => {
                        self.input = null;
                        self.busy("removing…");
                        return self.finish(try self.repo.removeWorktree(self.frame_arena.allocator(), input.subject()), "worktree removed");
                    },
                }
                if (text.len == 0) return self.setMessage("type a message first", .{});
                if (try self.movedOn()) return;
                self.busy("committing…");
                const arena = self.frame_arena.allocator();
                var outcome: git.Outcome = undefined;
                const chosen = self.freshLeftOut(arena) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.Unreadable => return self.setError("the lines you left out could not be read, nothing was committed"),
                };
                if (self.skipped_present == 0 and chosen.len == 0) {
                    outcome = try self.repo.commitAll(arena, text);
                } else if (self.merge.active) {
                    var left_out: std.ArrayList([]const u8) = .empty;
                    try left_out.appendSlice(arena, self.skipped.items);
                    for (chosen) |entry| try left_out.append(arena, entry.path);
                    outcome = try self.repo.commitMerge(arena, text, left_out.items);
                } else {
                    const changes = try self.repo.changes(arena);
                    var paths: std.ArrayList([]const u8) = .empty;
                    for (changes.files) |file| {
                        if (!self.isSkipped(file.path)) try paths.append(arena, file.path);
                    }
                    if (paths.items.len == 0) return self.setMessage("every file is left out, include one first", .{});
                    outcome = try self.repo.commitSelection(arena, text, paths.items, try self.leftOutIds(arena, paths.items));
                }
                if (!outcome.ok and std.mem.eql(u8, outcome.text, git.lines_changed)) try self.pruneLeftOut(arena);
                if (outcome.ok and !self.merge.active) {
                    if (self.repo.gitDir(arena)) |git_dir| selection.save(arena, self.io, git_dir, &.{}) catch {} else |_| {}
                }
                if (outcome.ok) {
                    self.input = null;
                    for (self.skipped.items) |path| self.gpa.free(path);
                    self.skipped.clearRetainingCapacity();
                    self.skipped_present = 0;
                }
                try self.finish(outcome, "committed");
            },
            .push => {
                const current = self.currentWorktree() orelse return;
                const branch = current.branch orelse return self.setMessage("switch to a branch before pushing", .{});
                var name_buf: [256]u8 = undefined;
                if (branch.len > name_buf.len) return;
                @memcpy(name_buf[0..branch.len], branch);
                const upstream = current.status.upstream;
                self.busy("pushing…");
                const outcome = try self.repo.push(self.frame_arena.allocator(), name_buf[0..branch.len], upstream);
                self.remote_pushed = outcome.ok;
                try self.finish(outcome, "pushed");
            },
            .pull => {
                if (self.merge.active) return self.setMessage("finish or abort the merge first", .{});
                self.busy("pulling…");
                const outcome = try self.repo.pull(self.frame_arena.allocator());
                if (!outcome.ok and std.mem.eql(u8, outcome.text, git.diverged)) {
                    try self.reload();
                    self.reportStatus(.idle);
                    self.message_len = 0;
                    self.input = .{ .kind = .merge };
                    return;
                }
                try self.finish(outcome, "up to date with the remote");
            },
            .close_diff => {
                self.diff_view = null;
                _ = self.diff_arena.reset(.retain_capacity);
                const changed = self.selection_changed;
                self.selection_changed = false;
                if (self.start == .diff) {
                    self.quit = true;
                    if (changed) {
                        const arena = self.frame_arena.allocator();
                        const git_dir = self.repo.gitDir(arena) catch return;
                        _ = control.send(arena, self.io, control.directory(arena, git_dir) catch return, .reload) catch 0;
                    }
                } else if (changed) {
                    try self.reload();
                }
            },
            .toggle_hunk => {
                const view = if (self.diff_view) |*value| value else return;
                const index = self.hunk_target orelse view.hunkNear() orelse
                    return self.setMessage("only lines of a changed file can be left out", .{});
                self.hunk_target = null;
                const arena = self.diff_arena.allocator();
                const file = view.diff.files[view.file];
                if (index >= file.lines.len or file.lines[index].kind != .hunk) return;
                const git_dir = try self.repo.gitDir(arena);
                const known = selection.load(arena, self.io, git_dir) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.Unreadable => return self.setError("the choice could not be read"),
                };
                const next = try selection.toggle(arena, known, file.lines[index].id, file.path);
                selection.save(arena, self.io, git_dir, next) catch return self.setError("the choice could not be saved");
                view.left_out = next;
                self.selection_changed = true;
                self.setMessage("{s}", .{if (selection.has(next, file.lines[index].id)) "these lines stay out of the next commit" else "these lines are in the next commit again"});
            },
            .comment => {
                const view = if (self.diff_view) |*value| value else return;
                const index = self.comment_target orelse view.firstVisible() orelse
                    return self.setMessage("there is no line to comment on here", .{});
                self.comment_target = null;
                self.comment_index = index;
                self.message_len = 0;
                self.noteAuthor(view, index);
                var input: Input = .{ .kind = .comment };
                if (view.commentFor(index)) |existing| input.append(existing.text[0..@min(existing.text.len, input.buf.len)]);
                self.input = input;
            },
            .copy_comments => {
                const view = if (self.diff_view) |*value| value else return;
                if (view.comments.len == 0) return self.setMessage("there are no comments yet", .{});
                const text = try review.describe(self.frame_arena.allocator(), view.comments);
                self.vx.copyToSystemClipboard(self.tty.writer(), .{ .text = text }, null) catch
                    return self.setMessage("the terminal did not take the copy", .{});
                self.setMessage("copied {d} {s}", .{ view.comments.len, if (view.comments.len == 1) "comment" else "comments" });
            },
            .next_file => if (self.diff_view) |*view| view.nextFile(),
            .previous_file => if (self.diff_view) |*view| view.previousFile(),
            .reload => {
                self.busy("fetching…");
                try self.finish(try self.repo.fetch(self.frame_arena.allocator()), "fetched");
            },
        }
    }

    fn confirmDiscard(self: *App) void {
        if (self.merge.active) return self.setMessage("abort the merge to throw its changes away", .{});
        if (!self.onChanges()) return;
        const details = self.details orelse return;
        if (self.file_selected >= details.files.len) return;
        const path = details.files[self.file_selected].path;
        var input: Input = .{ .kind = .discard };
        if (path.len > input.subject_buf.len) return self.setError("file path too long");
        input.setSubject(path);
        input.fresh = !(self.repo.inHead(self.frame_arena.allocator(), path) catch true);
        self.input = input;
    }

    fn pageStep(self: *const App) i32 {
        const rows = switch (self.focus) {
            .graph => (self.layout.list_height + self.layout.row_step - 1) / self.layout.row_step,
            .sidebar => self.layout.body_height,
            .files => self.layout.files_rows,
        };
        return @max(1, @as(i32, rows) - 1);
    }

    fn move(self: *App, delta: i32) void {
        switch (self.focus) {
            .graph => self.selected = shift(self.selected, delta, self.commits.len),
            .sidebar => self.side_selected = shift(self.side_selected, delta, self.sideCount()),
            .files => {
                const details = self.details orelse return;
                self.file_selected = shift(self.file_selected, delta, details.files.len);
            },
        }
    }

    fn shift(current: usize, delta: i32, len: usize) usize {
        if (len == 0) return 0;
        const next = @as(i64, @intCast(current)) + delta;
        return @intCast(std.math.clamp(next, 0, @as(i64, @intCast(len - 1))));
    }

    fn jumpToSideItem(self: *App) !void {
        if (self.sideCount() == 0) return;
        const hash, const name = switch (self.sideItem(self.side_selected)) {
            .worktree => |index| .{ self.worktrees[index].head, self.worktrees[index].name() },
            .branch => |index| .{ self.branches[index].hash, self.branches[index].name },
            .remote => |index| .{ self.remotes[index].hash, self.remotes[index].name },
        };
        self.preferred_len = @min(name.len, self.preferred_buf.len);
        @memcpy(self.preferred_buf[0..self.preferred_len], name[0..self.preferred_len]);
        if (self.filter().len > 0 and self.findCommit(hash) == null) try self.setFilter("");
        if (self.findCommit(hash)) |index| {
            self.selected = index;
            self.focus = .graph;
        } else {
            self.setMessage("{s} is outside the loaded history", .{name});
        }
    }

    fn openDiff(self: *App, file: usize) !void {
        if (self.commits.len == 0) return;
        const commit = self.commits[self.selected];
        const target: ?[]const u8 = if (commit.kind == .changes) null else commit.hash;
        if (!self.rex.available()) return self.showDiff(target, file);

        const arena = self.frame_arena.allocator();
        const exe = std.process.executablePathAlloc(self.io, arena) catch return self.showDiff(target, file);
        const number = try std.fmt.allocPrint(arena, "{d}", .{file});
        const label = if (target == null)
            commit.subject
        else
            try std.fmt.allocPrint(arena, "{s} {s}", .{ commit.short(), commit.subject });
        const command: []const []const u8 = if (target) |hash|
            &.{ exe, "show", "--here", "--file", number, hash }
        else
            &.{ exe, "show", "--here", "--file", number };
        const placement: @import("rex.zig").Placement = if (self.layout.compact) .float_full else .float;
        self.rex.open(arena, placement, self.repo.root, label, command) catch {
            try self.showDiff(target, file);
        };
    }

    fn showDiff(self: *App, target: ?[]const u8, file: usize) !void {
        return self.showDiffOf(target, file, &.{});
    }

    fn showDiffOf(self: *App, target: ?[]const u8, file: usize, only: []const []const u8) !void {
        self.diff_view = null;
        _ = self.diff_arena.reset(.retain_capacity);
        const arena = self.diff_arena.allocator();

        const bytes = self.repo.patch(arena, target, only) catch |err| switch (err) {
            error.GitFailed => {
                self.setMessage("git could not produce the diff", .{});
                return;
            },
            else => |e| return e,
        };
        const title = if (target) |revision|
            try arena.dupe(u8, if (revision.len == 40) revision[0..7] else revision)
        else
            "uncommitted changes";
        var info: ?git.Details = null;
        if (target) |revision| {
            if (!git.isRange(revision)) info = self.repo.details(arena, revision) catch null;
        }
        var revision: []const u8 = "";
        if (target) |given| {
            revision = if (git.isRange(given)) given else (self.repo.resolve(arena, given) catch null) orelse given;
        }
        const comments: []const review.Comment = if (self.repo.gitDir(arena)) |git_dir|
            review.load(arena, self.io, git_dir) catch |err| switch (err) {
                error.OutOfMemory => return err,
                error.Unreadable => &.{},
            }
        else |_|
            &.{};
        const selectable = target == null and (self.repo.openOperation(arena) catch null) == null;
        self.diff_view = .{
            .diff = try gitte.diff.parse(arena, bytes),
            .title = title,
            .info = info,
            .comments = comments,
            .revision = revision,
            .selectable = selectable,
            .left_out = if (selectable) selection.load(arena, self.io, self.repo.gitDir(arena) catch "") catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Unreadable => &.{},
            } else &.{},
        };
        if (self.diff_view) |*view| view.selectFile(file);
    }

    fn hitAt(self: *const App, col: u16, row: u16) ?Action {
        for (self.hits[0..self.hit_count]) |hit| {
            if (row >= hit.row and row <= hit.last_row and col >= hit.start and col < hit.end) return hit.action;
        }
        return null;
    }

    fn addHit(self: *App, start: u16, end: u16, row: u16, action: Action) void {
        if (self.hit_count >= self.hits.len) return;
        self.hits[self.hit_count] = .{ .start = start, .end = end, .row = row, .last_row = row, .action = action };
        self.hit_count += 1;
    }

    fn handleMouse(self: *App, mouse: vaxis.Mouse) !void {
        if (mouse.col < 0 or mouse.row < 0) return;
        const col: u16 = @intCast(mouse.col);
        const row: u16 = @intCast(mouse.row);
        const in_side = col < self.layout.side_width;
        const in_list = col >= self.layout.list_x and col < self.layout.list_x + self.layout.list_width;
        const on_file = self.layout.files_rows > 0 and
            col >= self.layout.files_x and col < self.layout.files_end and
            row >= self.layout.files_y and row < self.layout.files_y + self.layout.files_rows;

        if (self.input != null) {
            if (mouse.button != .left or mouse.type != .press) return;
            const action = self.hitAt(col, row) orelse return;
            if (action != .cancel and action != .submit) return;
            self.message_len = 0;
            return self.perform(action);
        }
        if (self.menu != null) {
            if (mouse.button != .left or mouse.type != .press) return;
            self.menu = null;
            if (row >= self.layout.menu_top) {
                for (self.hits[0..self.hit_count]) |hit| {
                    if (row < hit.row or row > hit.last_row or col < hit.start or col >= hit.end) continue;
                    self.menu_choice = hit.choice;
                    return self.perform(hit.action);
                }
            }
            self.lost = null;
            return;
        }
        if (self.diff_view) |*view| {
            switch (mouse.button) {
                .wheel_up => view.scroll(-wheel_step),
                .wheel_down => view.scroll(wheel_step),
                .left => if (mouse.type == .press) {
                    if (row < self.layout.footer_row) {
                        if (view.hunkAt(col, row)) |index| {
                            self.hunk_target = index;
                            return self.perform(.toggle_hunk);
                        }
                        if (view.lineAt(col, row)) |index| {
                            self.comment_target = index;
                            return self.perform(.comment);
                        }
                        return view.handleClick(col, row);
                    }
                    if (self.hitAt(col, row)) |action| return self.perform(action);
                },
                else => {},
            }
            return;
        }

        switch (mouse.button) {
            .wheel_up, .wheel_down => {
                const delta: i32 = if (mouse.button == .wheel_up) -wheel_step else wheel_step;
                if (in_side) {
                    self.side_selected = shift(self.side_selected, delta, self.sideCount());
                } else if (on_file or (self.focus == .files and self.layout.detail_width == 0)) {
                    self.focus = .files;
                    self.move(delta);
                } else {
                    self.focus = .graph;
                    self.selected = shift(self.selected, delta, self.commits.len);
                }
            },
            .left => {
                if (mouse.type != .press) return;
                self.message_len = 0;
                if (self.hitAt(col, row)) |action| {
                    return self.perform(action);
                } else if (on_file and !in_side) {
                    self.file_selected = self.layout.files_first + (row - self.layout.files_y);
                    if (self.layout.detail_width > 0) self.focus = .files;
                    if (col >= self.layout.check_x and col < self.layout.check_end) {
                        try self.toggleFile(self.file_selected);
                    } else {
                        try self.openDiff(self.file_selected);
                    }
                } else if (in_side) {
                    if (row < self.layout.body_top) return;
                    const index = row - self.layout.body_top;
                    if (index >= self.side_rows.len) return;
                    const item = self.side_rows[index] orelse return;
                    self.focus = .sidebar;
                    self.side_selected = item;
                    try self.jumpToSideItem();
                } else if (in_list) {
                    if (row < self.layout.list_top) return;
                    const offset = row - self.layout.list_top;
                    if (offset >= self.layout.list_height) return;
                    const index = self.top + offset / self.layout.row_step;
                    if (index >= self.commits.len) return;
                    const again = self.focus == .graph and self.selected == index;
                    self.focus = .graph;
                    self.selected = index;
                    if (again and self.layout.compact) try self.openDiff(0);
                }
            },
            else => {},
        }
    }

    fn draw(self: *App) void {
        _ = self.frame_arena.reset(.retain_capacity);
        ui.scratch = self.frame_arena.allocator();
        self.side_rows = &.{};
        self.hit_count = 0;
        const win = self.vx.window();
        win.clear();
        win.hideCursor();
        if (win.width < 16 or win.height < 5) {
            _ = put(win, 0, 0, win.width, "too small", .{});
            return;
        }

        const compact = win.width < 84;
        const footer_height: u16 = if (win.width < two_line_width and win.height >= 20) 3 else 1;
        const spacer: u16 = if (footer_height == 1 and (win.height >= 14 or self.message_len > 0)) 1 else 0;
        self.layout = .{
            .body_top = 1,
            .body_height = win.height - 1 - footer_height - spacer,
            .footer_row = win.height - footer_height,
            .footer_height = footer_height,
            .compact = compact,
        };
        if (self.diff_view) |*view| {
            view.draw(win.child(.{ .height = self.layout.body_top + self.layout.body_height }), &self.theme, self.frame_arena.allocator());
            if (self.input != null) self.drawInput(win) else self.drawFooter(win);
            return;
        }
        self.drawHeader(win);
        if (self.focus == .files and !self.filesAvailable()) self.focus = .graph;
        if (self.focus == .files and (win.width < detail_threshold or self.layout.body_height < 5)) {
            self.drawCardFiles(win.child(.{ .y_off = 1, .height = self.layout.body_height }), 0, 0, 1);
        } else if (self.layout.compact) self.drawCompact(win) else self.drawWide(win);
        if (self.input != null) return self.drawInput(win);
        self.drawFooter(win);
        self.drawMenu(win);
    }

    fn drawMenu(self: *App, win: Window) void {
        const selected = self.menu orelse return;
        const items = self.menuItems();
        if (items.len == 0 or self.input != null) {
            self.menu = null;
            self.lost = null;
            return;
        }
        const count: u16 = @intCast(items.len);
        const step: u16 = if (self.layout.compact and win.height >= count * 2 + 8) 2 else 1;
        const height: u16 = @min(win.height, count * step + 2);
        const y = win.height - height;
        const sheet = win.child(.{ .y_off = y, .width = win.width, .height = height });
        const bg = self.theme.surface();
        sheet.fill(.{ .style = .{ .bg = bg } });
        self.layout.menu_top = y;
        self.hit_count = 0;

        var col: u16 = 0;
        while (col < win.width) : (col += 1) {
            sheet.writeCell(col, 0, .{ .char = .{ .grapheme = "─", .width = 1 }, .style = .{ .fg = self.theme.accent(), .bg = bg } });
        }
        _ = put(sheet, 2, 0, win.width -| 4, if (self.lost != null) " Lost commits, pick one to bring it back " else " More ", .{ .fg = self.theme.accent(), .bg = bg, .bold = true });
        const close = " esc close ";
        if (!self.layout.compact and win.width > 30) {
            _ = put(sheet, win.width - 2 - sheet.gwidth(close), 0, win.width, close, .{ .fg = self.theme.faint(), .bg = bg });
        }

        const visible = (height - 1) / step;
        const first = (@min(selected, items.len - 1) + 1) -| visible;
        for (items[first..], first..) |item, position| {
            const index: u16 = @intCast(position - first);
            const row = 1 + index * step;
            if (row + step > height) break;
            if (item.rule) {
                var rule_col: u16 = 3;
                while (rule_col + 3 < win.width) : (rule_col += 1) {
                    sheet.writeCell(rule_col, row + (step - 1) / 2, .{ .char = .{ .grapheme = "─", .width = 1 }, .style = .{ .fg = self.theme.faint(), .bg = bg } });
                }
                continue;
            }
            const active = position == @min(selected, items.len - 1);
            const row_bg: Color = if (active) self.theme.selection(true) else bg;
            if (active) sheet.child(.{ .y_off = row, .width = win.width, .height = step }).fill(.{ .style = .{ .bg = row_bg } });
            const text_row = row + (step - 1) / 2;
            const key_text: []const u8 = if (self.layout.compact) "" else item.key orelse "";
            const label_x: u16 = if (self.layout.compact or self.lost != null) 3 else 8;
            const room = win.width -| (label_x + 2);
            if (key_text.len > 0) _ = put(sheet, 3, text_row, label_x - 1, key_text, .{
                .fg = self.theme.accent(),
                .bg = row_bg,
                .bold = true,
            });
            _ = put(sheet, label_x, text_row, room, fit(self.frame_arena.allocator(), sheet, item.label, room), .{
                .fg = if (item.danger) self.theme.negative() else .default,
                .bg = row_bg,
            });
            const action = item.action orelse continue;
            if (self.hit_count >= self.hits.len) continue;
            self.hits[self.hit_count] = .{ .choice = position, .start = 0, .end = win.width, .row = y + row, .last_row = y + row + step - 1, .action = action };
            self.hit_count += 1;
        }
    }

    fn drawInput(self: *App, win: Window) void {
        const input = if (self.input) |*value| value else return;
        self.hit_count = 0;
        if (win.height < 5 or win.width < 16) return;
        const arena = self.frame_arena.allocator();
        const roomy = win.height >= 13;
        const width = win.width;
        const inner = width - 4;
        const room = inner - 2;
        const asks = input.asks();

        const current = self.currentWorktree();
        const branch: []const u8 = if (current) |wt| wt.branch orelse "this commit" else "this folder";
        const count: u32 = if (current) |wt| wt.status.changes else 0;
        const left_out: u32 = @intCast(@min(self.skipped_present, count));

        const body: []const u8 = switch (input.kind) {
            .commit, .branch, .amend, .stash, .search, .worktree, .comment, .request, .tag => input.text(),
            .pick => std.fmt.allocPrint(arena, "A new commit on {s} repeats \"{s}\". The original stays where it is.", .{ branch, input.text() }) catch return,
            .delete_tag => std.fmt.allocPrint(arena, "The tag {s} is deleted on this computer. On the remote it stays.", .{input.subject()}) catch return,
            .go_back => std.fmt.allocPrint(arena, "{s} goes back to \"{s}\". The commits after it leave the branch; find lost commits brings them back. Your uncommitted changes stay.", .{ branch, input.text() }) catch return,
            .keep_mine => std.fmt.allocPrint(arena, "Where both sides changed the same lines of {s}, the lines of {s} are kept and the incoming ones are dropped.", .{ input.subject(), branch }) catch return,
            .keep_theirs => std.fmt.allocPrint(arena, "Where both sides changed the same lines of {s}, the incoming lines are kept and the ones of {s} are dropped.", .{ input.subject(), branch }) catch return,
            .revert => std.fmt.allocPrint(arena, "A new commit takes back \"{s}\". Nothing is deleted from the history.", .{input.text()}) catch return,
            .remove_worktree => if (input.len > 0)
                std.fmt.allocPrint(arena, "The folder {s} is removed from disk. The branch {s} stays.", .{ std.fs.path.basename(input.subject()), input.text() }) catch return
            else
                std.fmt.allocPrint(arena, "The folder {s} is removed from disk.", .{std.fs.path.basename(input.subject())}) catch return,
            .discard => if (input.fresh)
                std.fmt.allocPrint(arena, "{s} is new and will be deleted. This cannot be undone.", .{input.subject()}) catch return
            else
                std.fmt.allocPrint(arena, "{s} goes back to the last commit. This cannot be undone.", .{input.subject()}) catch return,
            .merge_branch => std.fmt.allocPrint(arena, "Merge {s} into {s}?", .{ input.subject(), branch }) catch return,
            .delete_branch => std.fmt.allocPrint(arena, "{s} is deleted on this computer. The remote branch stays.", .{input.subject()}) catch return,
            .drop_stash => "The changes in this stash are gone for good.",
            .merge => std.fmt.allocPrint(arena, "Both sides have new commits. Merge the remote ones into {s}?", .{branch}) catch return,
            .abort => std.fmt.allocPrint(arena, "{s} goes back to where it was before the merge.", .{branch}) catch return,
        };
        const body_room = if (asks) room else inner;

        const overhead: u16 = if (roomy) 4 else if (self.message_len > 0) 3 else 2;
        const max_lines = if (asks) @as(u16, if (roomy) 3 else 1) else win.height - overhead;
        const starts = arena.alloc(usize, max_lines) catch return;
        starts[0] = 0;
        var line_count: usize = 1;
        var offset: usize = 0;
        while (offset < body.len) {
            const len = ui.wrapEnd(win, body[offset..], body_room);
            if (len == 0 or offset + len >= body.len) break;
            offset += len;
            if (line_count < starts.len) {
                starts[line_count] = offset;
                line_count += 1;
            } else if (asks) {
                std.mem.copyForwards(usize, starts[0 .. starts.len - 1], starts[1..]);
                starts[starts.len - 1] = offset;
            } else {
                break;
            }
        }
        const field_rows: u16 = @intCast(line_count);
        const height = field_rows + overhead;
        const y = win.height - height;
        const sheet = win.child(.{ .y_off = y, .width = width, .height = height });
        const bg = self.theme.surface();
        const tone: Color = if (input.destructive()) self.theme.negative() else self.theme.accent();
        sheet.fill(.{ .style = .{ .bg = bg } });

        var col: u16 = 0;
        while (col < width) : (col += 1) {
            sheet.writeCell(col, 0, .{ .char = .{ .grapheme = "─", .width = 1 }, .style = .{ .fg = tone, .bg = bg } });
        }

        const summary: []const u8 = switch (input.kind) {
            .commit => if (left_out > 0)
                std.fmt.allocPrint(arena, " {d} of {d} changes ", .{ count - left_out, count }) catch return
            else if (count == 1)
                " 1 change "
            else
                std.fmt.allocPrint(arena, " {d} changes ", .{count}) catch return,
            .amend => if (count == 0)
                " message only "
            else
                std.fmt.allocPrint(arena, " adds {d} of {d} changes ", .{ count - left_out, count }) catch return,
            .stash => std.fmt.allocPrint(arena, " {d} changes ", .{count}) catch return,
            .search => if (self.filter().len == 0)
                ""
            else if (self.commits.len == 1)
                " 1 commit "
            else
                std.fmt.allocPrint(arena, " {d} commits ", .{self.commits.len}) catch return,
            .worktree => " a folder next to this one ",
            .comment => if (self.blame_len > 0)
                std.fmt.allocPrint(arena, "{s} ", .{fit(arena, sheet, self.blame_buf[0..self.blame_len], inner -| 4)}) catch return
            else
                "",
            .tag => std.fmt.allocPrint(arena, " on {s} ", .{input.subject()[0..@min(input.subject_len, 7)]}) catch return,
            .branch => if (input.subject_len >= 7)
                std.fmt.allocPrint(arena, " from {s} ", .{input.subject()[0..7]}) catch return
            else
                std.fmt.allocPrint(arena, " from {s} ", .{fit(arena, sheet, branch, 24)}) catch return,
            else => "",
        };
        const summary_width: u16 = if (width >= 36) sheet.gwidth(summary) else 0;
        const title: []const u8 = switch (input.kind) {
            .commit => title: {
                const verb = if (self.merge.active) "Commit merge to" else "Commit to";
                const available = inner -| (sheet.gwidth(verb) + 3);
                const branch_width = if (available >= summary_width + 6) available -| (summary_width + 1) else available;
                break :title std.fmt.allocPrint(arena, " {s} {s} ", .{ verb, fit(arena, sheet, branch, branch_width) }) catch return;
            },
            .branch => " New branch ",
            .amend => if (inner < 26) " Change last commit " else " Change the last commit ",
            .stash => " Set changes aside ",
            .merge_branch => " Merge a branch ",
            .delete_branch => " Delete branch ",
            .drop_stash => " Delete stash ",
            .discard => " Discard changes ",
            .merge => " Pull needs a merge ",
            .abort => " Abort the merge ",
            .search => " Search ",
            .revert => " Undo a commit ",
            .pick => " Copy a commit ",
            .tag => " New tag ",
            .delete_tag => " Delete tag ",
            .go_back => " Go back to a commit ",
            .keep_mine => " Keep my lines ",
            .keep_theirs => " Keep their lines ",
            .request => title: {
                const target = self.target_buf[0..self.target_len];
                const long = std.fmt.allocPrint(arena, " New {s} into {s} ", .{ self.remote_info.noun(), target }) catch return;
                if (sheet.gwidth(long) <= inner) break :title long;
                break :title std.fmt.allocPrint(arena, " Request into {s} ", .{fit(arena, sheet, target, inner -| 15)}) catch return;
            },
            .worktree => if (input.subject_len >= 7 and inner >= 28)
                std.fmt.allocPrint(arena, " New worktree from {s} ", .{input.subject()[0..7]}) catch return
            else
                " New worktree ",
            .remove_worktree => " Remove worktree ",
            .comment => title: {
                const view = if (self.diff_view) |*value| value else break :title " Comment ";
                const spot = view.place(self.comment_index) orelse break :title " Comment ";
                const name = std.fs.path.basename(view.diff.files[view.file].path);
                if (inner < 34) break :title std.fmt.allocPrint(arena, " {s}:{d} ", .{ fit(arena, sheet, name, inner -| 8), spot.line }) catch return;
                break :title std.fmt.allocPrint(arena, " Comment on {s}:{d} ", .{ fit(arena, sheet, name, inner -| 20), spot.line }) catch return;
            },
        };
        const title_end = put(sheet, 2, 0, inner, title, .{ .fg = tone, .bg = bg, .bold = true });
        const summary_x = width -| (2 + summary_width);
        if (summary_width > 0 and summary_x > title_end) {
            _ = put(sheet, summary_x, 0, width, summary, .{ .fg = self.theme.muted(), .bg = bg });
        } else if (roomy and (input.kind == .commit or input.kind == .amend or input.kind == .search or input.kind == .comment)) {
            _ = put(sheet, 2, 1, inner, fit(arena, sheet, summary, inner), .{ .fg = self.theme.muted(), .bg = bg });
        }

        const line: u16 = if (roomy) 2 else 1;
        const field_bg: Color = if (asks) self.theme.selection(true) else bg;
        const text_x: u16 = if (asks) 3 else 2;
        if (asks) sheet.child(.{ .x_off = 2, .y_off = line, .width = inner, .height = field_rows }).fill(.{ .style = .{ .bg = field_bg } });
        if (asks and input.len == 0) {
            const placeholder: []const u8 = switch (input.kind) {
                .branch => if (room < 27) "Name, like fix/login" else "Name, for example fix/login",
                .tag => if (room < 24) "Name, like v1.2.0" else "Name, for example v1.2.0",
                .stash => "Name, optional",
                .search => if (room < 36) "Message or author" else "Message, author, branch or commit id",
                .comment => if (room < 24) "What should change?" else "What should change here?",
                .worktree => if (room < 29) "Branch name" else "Branch, for example fix/login",
                .request => "Title",
                else => "What did you change?",
            };
            _ = put(sheet, 3, line, room, fit(arena, sheet, placeholder, room), .{ .fg = self.theme.faint(), .bg = field_bg });
            sheet.showCursor(3, line);
        } else {
            const text = arena.dupe(u8, body) catch return;
            var index: u16 = 0;
            while (index < field_rows) : (index += 1) {
                const from = starts[index];
                const to = if (index + 1 < line_count) starts[index + 1] else text.len;
                const end = put(sheet, text_x, line + index, body_room, text[from..to], .{ .bg = field_bg });
                if (asks and index + 1 == line_count) sheet.showCursor(@min(end, 3 + room), line + index);
            }
        }

        const buttons_row = height - 1;
        if (self.message_len > 0) {
            _ = put(sheet, 2, buttons_row - 1, inner, fit(arena, sheet, self.message(), inner), .{
                .fg = if (self.message_error) self.theme.negative() else self.theme.warning(),
                .bg = bg,
            });
        }
        const primary_label = std.fmt.allocPrint(arena, " {c}{s} ", .{
            std.ascii.toUpper(input.primary()[0]),
            input.primary()[1..],
        }) catch return;
        const cancel_label = " Cancel ";
        if (self.layout.compact) {
            const cancel_x: u16 = if (width < 20) 0 else 2;
            const half = (width - 2 * cancel_x - 1) / 2;
            const primary_x = cancel_x + half + 1;
            const cancel = "Cancel";
            const primary = if (input.kind == .abort and half < 11) "Abort" else std.mem.trim(u8, primary_label, " ");
            sheet.child(.{ .x_off = cancel_x, .y_off = buttons_row, .width = half, .height = 1 }).fill(.{ .style = .{ .bg = self.theme.selection(false) } });
            sheet.child(.{ .x_off = primary_x, .y_off = buttons_row, .width = half, .height = 1 }).fill(.{ .style = .{ .bg = tone } });
            _ = put(sheet, cancel_x + (half -| sheet.gwidth(cancel)) / 2, buttons_row, half, cancel, .{ .bg = self.theme.selection(false) });
            _ = put(sheet, primary_x + (half -| sheet.gwidth(primary)) / 2, buttons_row, half, primary, .{
                .fg = .{ .rgb = self.theme.bg },
                .bg = tone,
                .bold = true,
            });
            self.addHit(cancel_x, cancel_x + half, y + buttons_row, .cancel);
            self.addHit(primary_x, primary_x + half, y + buttons_row, .submit);
            return;
        }
        const primary_x = width -| (2 + sheet.gwidth(primary_label));
        const cancel_x = primary_x -| (1 + sheet.gwidth(cancel_label));
        const hint = std.fmt.allocPrint(arena, "enter {s}   esc cancel", .{input.primary()}) catch return;
        if (cancel_x > 4 + sheet.gwidth(hint)) {
            _ = put(sheet, 2, buttons_row, width, hint, .{ .fg = self.theme.faint(), .bg = bg });
        }
        _ = put(sheet, cancel_x, buttons_row, width, cancel_label, .{ .bg = self.theme.selection(false) });
        _ = put(sheet, primary_x, buttons_row, width, primary_label, .{
            .fg = .{ .rgb = self.theme.bg },
            .bg = tone,
            .bold = true,
        });
        self.addHit(cancel_x, cancel_x + sheet.gwidth(cancel_label), y + buttons_row, .cancel);
        self.addHit(primary_x, primary_x + sheet.gwidth(primary_label), y + buttons_row, .submit);
    }

    fn drawWide(self: *App, win: Window) void {
        const top = self.layout.body_top;
        const height = self.layout.body_height;
        const list_width: u16 = if (win.width >= detail_threshold) @min(win.width - 48, max_list_width) else win.width;
        const detail_width: u16 = win.width - list_width;

        self.layout.list_x = 0;
        self.layout.list_width = list_width;
        const card_height: u16 = if (detail_width == 0 and height >= 18) @min(9, height / 3) else 0;
        const list_height = height - card_height;
        self.layout.list_top = top + 1;
        self.layout.list_height = list_height - 1;

        self.drawList(win.child(.{ .y_off = top, .width = list_width, .height = list_height }));
        if (card_height > 0) self.drawCard(win.child(.{
            .y_off = top + list_height,
            .width = list_width,
            .height = card_height,
        }), 0, top + list_height);
        if (detail_width > 0) {
            self.layout.detail_x = list_width;
            self.layout.detail_width = detail_width;
            self.drawDetails(win.child(.{ .x_off = list_width, .y_off = top, .width = detail_width, .height = height }));
        }
        if (self.focus != .sidebar) return;

        const panel = win.child(.{ .y_off = top, .width = sidebar_width, .height = height });
        panel.fill(.{});
        self.layout.side_width = sidebar_width;
        self.drawSidebar(panel, true);
    }

    fn drawCompact(self: *App, win: Window) void {
        const top = self.layout.body_top;
        const height = self.layout.body_height;

        if (self.focus == .sidebar) {
            self.layout.side_width = win.width;
            self.drawSidebar(win.child(.{ .y_off = top, .height = height }), false);
            return;
        }

        const card_height: u16 = if (height >= 16) @min(9, height / 3) else 0;
        const list_height = height - card_height;
        self.layout.list_width = win.width;
        self.layout.list_top = top;
        self.layout.list_height = list_height;

        self.drawCompactList(win.child(.{ .y_off = top, .height = list_height }));
        if (card_height == 0) return;
        self.drawCard(win.child(.{ .y_off = top + list_height, .height = card_height }), 0, top + list_height);
    }

    fn drawHeader(self: *App, win: Window) void {
        const arena = self.frame_arena.allocator();
        const bar = win.child(.{ .height = 1 });
        const bg = .default;
        bar.fill(.{ .style = .{ .bg = bg } });

        var limit = bar.width;
        if (self.filter().len > 0) {
            const room = bar.width / 2;
            const label = std.fmt.allocPrint(arena, " {s} ✕ ", .{fit(arena, bar, self.filter(), room -| 4)}) catch return;
            const width = bar.gwidth(label);
            limit = bar.width - width - 1;
            _ = put(bar, limit, 0, bar.width, label, .{ .fg = .{ .rgb = self.theme.bg }, .bg = self.theme.accent(), .bold = true });
            self.addHit(limit, bar.width, 0, .clear_search);
            limit -|= 1;
        }

        const repo = std.fs.path.basename(self.repo.root);
        const current = self.currentWorktree() orelse {
            _ = put(bar, 1, 0, limit, fit(arena, bar, repo, limit -| 1), .{ .bold = true });
            return;
        };
        const branch = current.branch orelse current.head[0..@min(current.head.len, 7)];
        const repo_room = limit -| (5 + @min(bar.gwidth(branch), limit / 2));
        var col: u16 = 0;
        if (repo_room >= 3) col = put(bar, 1, 0, repo_room, fit(arena, bar, repo, repo_room), .{ .bold = true });
        const branch_start = col + 1;
        const branch_x = if (col == 0) 1 else col + 2;
        const branch_room = limit -| (branch_x + 2);
        col = put(bar, branch_x, 0, branch_room, fit(arena, bar, branch, branch_room), .{ .fg = self.theme.muted(), .bg = bg });
        col = put(bar, col + 1, 0, limit, if (self.focus == .sidebar) "▴" else "▾", .{ .fg = self.theme.accent(), .bg = bg });
        self.addHit(branch_start, col + 1, 0, .toggle_focus);

        const status = current.status;
        if (status.ahead > 0) {
            const text = std.fmt.allocPrint(arena, "↑{d}", .{status.ahead}) catch return;
            if (col + 2 + bar.gwidth(text) <= limit) col = put(bar, col + 2, 0, limit, text, .{ .fg = self.theme.positive(), .bg = bg });
        }
        if (status.behind > 0) {
            const text = std.fmt.allocPrint(arena, "↓{d}", .{status.behind}) catch return;
            if (col + 2 + bar.gwidth(text) <= limit) col = put(bar, col + 2, 0, limit, text, .{ .fg = self.theme.warning(), .bg = bg });
        }
        col = self.drawRemote(bar, col, limit, bg);
        if (self.merge.active) {
            const text = if (self.merge.conflicts.len > 0)
                std.fmt.allocPrint(arena, "● merging, conflicts in {d} {s}", .{
                    self.merge.conflicts.len,
                    if (self.merge.conflicts.len == 1) "file" else "files",
                }) catch return
            else
                "● merging, ready to commit";
            const short = if (self.merge.conflicts.len > 0) "conflict" else "merging";
            const room = limit -| (col + 2);
            _ = put(bar, col + 2, 0, room, if (bar.gwidth(text) <= room) text else fit(arena, bar, short, room), .{ .fg = self.theme.negative(), .bg = bg, .bold = true });
        } else if (status.changes > 0) {
            const noun: []const u8 = if (status.changes == 1) "change" else "changes";
            const text = std.fmt.allocPrint(arena, "● {d} {s}", .{ status.changes, noun }) catch return;
            const room = limit -| (col + 2);
            const shown = if (bar.gwidth(text) <= room) text else std.fmt.allocPrint(arena, "●{d}", .{status.changes}) catch return;
            if (bar.gwidth(shown) <= room) _ = put(bar, col + 2, 0, room, shown, .{ .fg = self.theme.warning(), .bg = bg });
        }
    }

    fn rememberState(self: *App) void {
        const shown = self.currentWorktree() orelse return;
        const branch = shown.branch orelse "";
        if (shown.head.len > self.seen_head_buf.len or branch.len > self.seen_branch_buf.len) return;
        @memcpy(self.seen_head_buf[0..shown.head.len], shown.head);
        self.seen_head_len = shown.head.len;
        @memcpy(self.seen_branch_buf[0..branch.len], branch);
        self.seen_branch_len = branch.len;
        self.seen_merge = self.merge.active;
    }

    fn movedOn(self: *App) !bool {
        const arena = self.frame_arena.allocator();
        const now = self.repo.currentWorktree(arena) catch return false;
        const state = try self.repo.mergeState(arena);
        const same = std.mem.eql(u8, self.seen_head_buf[0..self.seen_head_len], now.head) and
            std.mem.eql(u8, self.seen_branch_buf[0..self.seen_branch_len], now.branch orelse "") and
            state.active == self.seen_merge;
        if (same and state.conflicts.len == 0) return false;
        self.input = null;
        try self.reload();
        self.setError(if (same) "fix the conflicts first" else "the repository changed in the meantime, look at it and try again");
        return true;
    }

    fn currentWorktree(self: *const App) ?git.Worktree {
        for (self.worktrees) |wt| {
            if (std.mem.eql(u8, wt.path, self.repo.root)) return wt;
        }
        return null;
    }

    fn footerHints(self: *App, width: u16) []const Hint {
        const compact = self.layout.compact;
        const tiny = width < 36;
        if (self.menu != null) return &.{};
        if (self.diff_view) |*view| {
            const arena = self.frame_arena.allocator();
            const total = view.comments.len;
            var list: std.ArrayList(Hint) = .empty;
            if (compact) {
                list.appendSlice(arena, &.{
                    .{ .label = if (tiny) "‹ file" else "‹ previous file", .action = .previous_file },
                    .{ .label = if (tiny) "file ›" else "next file ›", .action = .next_file },
                }) catch return &.{};
                if (total > 0) list.append(arena, .{
                    .label = if (width < 60) "copy" else "copy comments",
                    .action = .copy_comments,
                }) catch return &.{};
                list.append(arena, .{ .label = "close", .action = .close_diff }) catch return &.{};
                return list.items;
            }
            list.append(arena, .{ .key = "← →", .label = "previous and next file" }) catch return &.{};
            if (view.pickable() and total == 0) list.append(arena, .{ .key = "space", .label = "lines in or out", .action = .toggle_hunk }) catch return &.{};
            list.append(arena, .{ .key = "c", .label = "comment", .action = .comment }) catch return &.{};
            if (total > 0) list.append(arena, .{
                .key = "y",
                .label = std.fmt.allocPrint(arena, "copy {d} {s}", .{ total, if (total == 1) "comment" else "comments" }) catch return &.{},
                .action = .copy_comments,
            }) catch return &.{};
            list.append(arena, .{ .key = "q", .label = "close", .action = .close_diff }) catch return &.{};
            return list.items;
        }

        const arena = self.frame_arena.allocator();
        var hints: std.ArrayList(Hint) = .empty;
        const write = self.primaryWrite();

        if (self.focus == .sidebar) {
            hints.appendSlice(arena, if (compact) &.{
                .{ .label = if (tiny) "go" else "go to commit", .action = .activate },
                .{ .label = "graph", .action = .toggle_focus },
                .{ .label = "more", .action = .more },
            } else &.{.{ .key = "enter", .label = "go to commit", .action = .activate }}) catch return &.{};
            if (!compact) {
                const actions = self.branchActions();
                if (actions.len > 0) hints.append(arena, actions[0]) catch return &.{};
                hints.appendSlice(arena, &.{
                    .{ .key = ".", .label = "more", .action = .more },
                    .{ .key = "esc", .label = "close", .action = .toggle_focus },
                }) catch return &.{};
            }
            return hints.items;
        }

        if (compact and self.focus == .files) {
            if (self.hasChanges() or self.merge.active) hints.append(arena, .{ .label = "commit", .action = .commit }) catch return &.{};
            hints.appendSlice(arena, &.{
                .{ .label = "diff", .action = .activate },
                .{ .label = "graph", .action = .toggle_focus },
                .{ .label = "more", .action = .more },
            }) catch return &.{};
            return hints.items;
        }

        if (compact) {
            if (write) |hint| hints.append(arena, .{ .label = hint.label, .action = hint.action }) catch return &.{};
            if (!tiny) hints.append(arena, .{ .label = "diff", .action = .activate }) catch return &.{};
            hints.append(arena, if (self.merge.active)
                .{ .label = "abort", .action = .abort_merge }
            else
                .{ .label = "branches", .action = .toggle_focus }) catch return &.{};
            hints.append(arena, .{ .label = "more", .action = .more }) catch return &.{};
            return hints.items;
        }

        if (self.focus == .files) {
            hints.append(arena, .{ .key = "enter", .label = "open file", .action = .activate }) catch return &.{};
            if (self.picking()) hints.append(arena, .{ .key = "space", .label = "in or out", .action = .toggle_file }) catch return &.{};
        } else {
            hints.append(arena, .{ .key = "enter", .label = "open diff", .action = .activate }) catch return &.{};
        }
        if (write) |hint| hints.append(arena, hint) catch return &.{};
        if (self.merge.active) hints.append(arena, .{ .key = "a", .label = "abort merge", .action = .abort_merge }) catch return &.{};
        if (self.focus == .graph and !self.merge.active) hints.append(arena, .{ .key = "tab", .label = "branches", .action = .toggle_focus }) catch return &.{};
        hints.append(arena, .{ .key = ".", .label = "more", .action = .more }) catch return &.{};
        return hints.items;
    }

    fn drawTabBar(self: *App, win: Window) void {
        const top = self.layout.footer_row;
        const bar = win.child(.{ .y_off = top, .height = self.layout.footer_height });
        const row = bar.height / 2;
        const bg = .default;
        bar.fill(.{ .style = .{ .bg = bg } });

        const hints = self.footerHints(bar.width);
        if (hints.len > 0) {
            const count: u16 = @intCast(hints.len);
            const cell = bar.width / count;
            var natural: u16 = 0;
            var cramped = false;
            for (hints, 0..) |hint, position| {
                const label_width = bar.gwidth(hint.label);
                const lead_width: u16 = if (position > 0) 1 else 0;
                natural += label_width + lead_width;
                if (label_width + lead_width + 2 > cell) cramped = true;
            }
            const weighted = cramped and natural <= bar.width;
            const padding: u16 = if (weighted) (bar.width - natural) / count else 0;
            var next_start: u16 = 0;
            for (hints, 0..) |hint, position| {
                const index: u16 = @intCast(position);
                const start = if (weighted) next_start else index * cell;
                const end = if (index + 1 == count) bar.width else if (weighted) start + bar.gwidth(hint.label) + (if (index > 0) @as(u16, 1) else 0) + padding else start + cell;
                next_start = end;
                if (index > 0) bar.writeCell(start, row, .{
                    .char = .{ .grapheme = "│", .width = 1 },
                    .style = .{ .fg = self.theme.line(), .bg = bg },
                });
                const lead: u16 = if (index > 0) 1 else 0;
                const room = end - start - lead;
                const label = fit(self.frame_arena.allocator(), bar, hint.label, room);
                const label_x = start + lead + (room -| bar.gwidth(label)) / 2;
                _ = put(bar, label_x, row, room, label, .{
                    .fg = if (index == 0) self.theme.accent() else .default,
                    .bg = bg,
                    .bold = index == 0,
                });
                const action = hint.action orelse continue;
                if (self.hit_count >= self.hits.len) continue;
                self.hits[self.hit_count] = .{ .start = start, .end = end, .row = top, .last_row = top + bar.height - 1, .action = action };
                self.hit_count += 1;
            }
        }

        const text = self.message();
        if (text.len == 0) return;
        const room = bar.width -| 2;
        const line: u16 = if (row == 0) top - 1 else top;
        var rest = text;
        if (bar.gwidth(text) > room and line > 2) {
            const end = ui.wrapEnd(bar, text, room);
            ui.fillRow(win, line - 1, .{});
            const head = std.mem.trimEnd(u8, text[0..end], " ");
            _ = put(win, 1 + (room -| bar.gwidth(head)) / 2, line - 1, room, head, .{
                .fg = if (self.message_error) self.theme.negative() else self.theme.muted(),
                .bg = bg,
                .bold = self.message_error,
            });
            rest = text[end..];
            ui.fillRow(win, line, .{});
        }
        const shown = fit(self.frame_arena.allocator(), bar, rest, room);
        _ = put(win, 1 + (room -| bar.gwidth(shown)) / 2, line, room, shown, .{
            .fg = if (self.message_error) self.theme.negative() else self.theme.muted(),
            .bg = bg,
            .bold = self.message_error,
        });
    }

    fn drawFooter(self: *App, win: Window) void {
        if (win.width < two_line_width) return self.drawTabBar(win);
        const bar = win.child(.{ .y_off = win.height - 1, .height = 1 });
        const bg = .default;
        bar.fill(.{ .style = .{ .bg = bg } });

        const buttons = self.layout.compact;
        var col: u16 = 1;
        const hints = self.footerHints(bar.width);
        var needed: usize = 2;
        for (hints) |hint| {
            if (hint.key) |key| needed += bar.gwidth(key) + 1;
            needed += bar.gwidth(hint.label);
        }
        const gap = @min(3, (bar.width -| needed) / @max(1, hints.len -| 1));
        const separator = switch (gap) {
            3 => if (buttons) " │ " else "   ",
            2 => "  ",
            else => " ",
        };
        for (hints, 0..) |hint, index| {
            if (index > 0) {
                col = put(bar, col, 0, bar.width, separator, .{ .fg = self.theme.line(), .bg = bg });
            }
            const start = col -| 1;
            if (hint.key) |key| {
                col = put(bar, col, 0, bar.width, key, .{ .fg = self.theme.accent(), .bg = bg, .bold = true });
                col += 1;
            }
            col = put(bar, col, 0, bar.width, hint.label, .{
                .fg = if (buttons) self.theme.accent() else self.theme.muted(),
                .bg = bg,
            });
            const action = hint.action orelse continue;
            if (self.hit_count >= self.hits.len) continue;
            self.hits[self.hit_count] = .{ .start = start, .end = col + 1, .row = self.layout.footer_row, .last_row = self.layout.footer_row, .action = action };
            self.hit_count += 1;
        }

        const text = self.message();
        if (text.len == 0) return;
        const width = bar.gwidth(text);
        if (self.message_error or width + col + 2 >= bar.width) {
            const room = bar.width -| 2;
            const row = self.layout.footer_row - 1;
            ui.fillRow(win, row, .{});
            _ = put(win, 1, row, room, fit(self.frame_arena.allocator(), bar, text, room), .{
                .fg = if (self.message_error) self.theme.negative() else self.theme.muted(),
                .bold = self.message_error,
            });
            return;
        }
        _ = put(bar, bar.width - width - 1, 0, bar.width, text, .{ .bg = bg });
    }

    fn drawSidebar(self: *App, win: Window, divider: bool) void {
        const arena = self.frame_arena.allocator();
        const inner_width = if (divider) win.width - 1 else win.width;
        var row: u16 = 0;
        while (divider and row < win.height) : (row += 1) {
            win.writeCell(inner_width, row, .{
                .char = .{ .grapheme = "│", .width = 1 },
                .style = .{ .fg = self.theme.line() },
            });
        }

        const Line = struct {
            item: ?usize = null,
            kind: enum { blank, title, create, worktree_head, worktree_meta, branch, remote } = .blank,
            index: usize = 0,
        };
        var lines: std.ArrayList(Line) = .empty;
        lines.append(arena, .{ .kind = .create }) catch return;
        lines.append(arena, .{}) catch return;
        lines.append(arena, .{ .kind = .title, .index = 0 }) catch return;
        for (self.worktrees, 0..) |_, index| {
            lines.append(arena, .{ .item = index, .kind = .worktree_head, .index = index }) catch return;
            lines.append(arena, .{ .item = index, .kind = .worktree_meta, .index = index }) catch return;
        }
        lines.append(arena, .{}) catch return;
        lines.append(arena, .{ .kind = .title, .index = 1 }) catch return;
        for (self.branches, 0..) |_, index| {
            lines.append(arena, .{
                .item = self.worktrees.len + index,
                .kind = .branch,
                .index = index,
            }) catch return;
        }
        if (self.remotes.len > 0) {
            lines.append(arena, .{}) catch return;
            lines.append(arena, .{ .kind = .title, .index = 2 }) catch return;
        }
        for (self.remotes, 0..) |_, index| {
            lines.append(arena, .{
                .item = self.worktrees.len + self.branches.len + index,
                .kind = .remote,
                .index = index,
            }) catch return;
        }

        var first: usize = 0;
        var last: usize = 0;
        for (lines.items, 0..) |line, index| {
            if (line.item != self.side_selected) continue;
            if (first == 0 and last == 0) first = index;
            last = index;
        }
        if (first < self.side_top + 1) self.side_top = if (first <= 3) 0 else first - 1;
        if (last >= self.side_top + win.height) self.side_top = last + 1 - win.height;
        if (lines.items.len <= win.height) self.side_top = 0;

        const rows = arena.alloc(?usize, win.height) catch return;
        @memset(rows, null);
        self.side_rows = rows;

        row = 0;
        while (row < win.height) : (row += 1) {
            const line_index = self.side_top + row;
            if (line_index >= lines.items.len) break;
            const line = lines.items[line_index];
            rows[row] = line.item;

            const selected = line.item != null and line.item.? == self.side_selected;
            const bg: Color = if (selected) self.theme.selection(self.focus == .sidebar) else .default;
            if (selected) win.child(.{ .y_off = row, .width = inner_width, .height = 1 }).fill(.{ .style = .{ .bg = bg } });

            switch (line.kind) {
                .blank => {},
                .create => {
                    const col = put(win, 1, row, inner_width, "+", .{ .fg = self.theme.accent(), .bold = true });
                    _ = put(win, col + 1, row, inner_width, "New branch", .{ .fg = self.theme.accent() });
                    self.addHit(0, inner_width, self.layout.body_top + row, .new_branch);
                },
                .title => {
                    const label: []const u8 = switch (line.index) {
                        0 => "WORKTREES",
                        1 => "BRANCHES",
                        else => "ONLY ON REMOTE",
                    };
                    const count = switch (line.index) {
                        0 => self.worktrees.len,
                        1 => self.branches.len,
                        else => self.remotes.len,
                    };
                    const col = put(win, 1, row, inner_width, label, .{ .fg = self.theme.muted(), .bold = true });
                    const text = std.fmt.allocPrint(arena, "{d}", .{count}) catch return;
                    _ = put(win, col + 1, row, inner_width, text, .{ .fg = self.theme.faint() });
                },
                .worktree_head => {
                    const wt = self.worktrees[line.index];
                    const current = std.mem.eql(u8, wt.path, self.repo.root);
                    const marker: []const u8 = if (current) "●" else "○";
                    const marker_fg: Color = if (current) self.theme.accent() else self.theme.muted();
                    const col = put(win, 1, row, inner_width, marker, .{ .fg = marker_fg, .bg = bg });
                    const label = wt.branch orelse if (wt.bare) "bare" else wt.head[0..@min(wt.head.len, 7)];
                    _ = put(win, col + 1, row, inner_width, label, .{ .bg = bg, .bold = current });
                },
                .worktree_meta => {
                    const wt = self.worktrees[line.index];
                    var col = put(win, 3, row, inner_width, wt.name(), .{ .fg = self.theme.muted(), .bg = bg });
                    if (wt.status.ahead > 0) {
                        const text = std.fmt.allocPrint(arena, "↑{d}", .{wt.status.ahead}) catch return;
                        col = put(win, col + 1, row, inner_width, text, .{ .fg = self.theme.positive(), .bg = bg });
                    }
                    if (wt.status.behind > 0) {
                        const text = std.fmt.allocPrint(arena, "↓{d}", .{wt.status.behind}) catch return;
                        col = put(win, col + 1, row, inner_width, text, .{ .fg = self.theme.warning(), .bg = bg });
                    }
                    if (wt.status.changes > 0) {
                        const text = std.fmt.allocPrint(arena, "●{d}", .{wt.status.changes}) catch return;
                        _ = put(win, col + 1, row, inner_width, text, .{ .fg = self.theme.warning(), .bg = bg });
                    }
                },
                .branch => {
                    const branch = self.branches[line.index];
                    const marker: []const u8 = if (branch.current) "✓" else " ";
                    var tail: u16 = 0;
                    if (branch.ahead > 0) tail += countWidth(branch.ahead) + 2;
                    if (branch.behind > 0) tail += countWidth(branch.behind) + 2;
                    const room = inner_width -| (3 + tail);
                    var col = put(win, 1, row, inner_width, marker, .{ .fg = self.theme.accent(), .bg = bg });
                    col = put(win, col + 1, row, room, fit(arena, win, branch.name, room), .{ .bg = bg, .bold = branch.current });
                    if (branch.ahead > 0) {
                        const text = std.fmt.allocPrint(arena, "↑{d}", .{branch.ahead}) catch return;
                        col = put(win, col + 1, row, inner_width, text, .{ .fg = self.theme.positive(), .bg = bg });
                    }
                    if (branch.behind > 0) {
                        const text = std.fmt.allocPrint(arena, "↓{d}", .{branch.behind}) catch return;
                        _ = put(win, col + 1, row, inner_width, text, .{ .fg = self.theme.warning(), .bg = bg });
                    }
                },
                .remote => {
                    const room = inner_width -| 3;
                    _ = put(win, 3, row, room, fit(arena, win, self.remotes[line.index].name, room), .{
                        .fg = self.theme.muted(),
                        .bg = bg,
                    });
                },
            }
        }
    }

    fn graphStep(self: *const App, height: u16) u16 {
        return if (height >= 4 and self.links.image == null and self.filter().len == 0) 2 else 1;
    }

    fn drawList(self: *App, win: Window) void {
        const refs_width: u16 = std.math.clamp(win.width / 4, 18, 30);
        const graph_cap: u16 = @max(4, win.width / 4);
        const graph_width: u16 = std.math.clamp(self.lanes.width + 1, 5, graph_cap);
        const age_width: u16 = if (win.width >= 72) 10 else 0;
        const author_width: u16 = if (win.width >= 96) 16 else 0;
        const graph_x = refs_width + 1;
        const subject_x = graph_x + graph_width + 1;
        const fixed = subject_x + author_width + age_width + 2;
        const subject_width: u16 = if (win.width > fixed) win.width - fixed else 0;
        const author_x = subject_x + subject_width + 1;
        const age_x = win.width -| (age_width + 1);

        const title_style: Style = .{ .fg = self.theme.faint(), .bold = true };
        _ = put(win, 1, 0, refs_width, "BRANCH / TAG", title_style);
        _ = put(win, graph_x, 0, graph_width, "GRAPH", title_style);
        _ = put(win, subject_x, 0, subject_width, "COMMIT MESSAGE", title_style);
        if (author_width > 0) _ = put(win, author_x, 0, author_width, "AUTHOR", title_style);
        _ = put(win, age_x, 0, age_width, "AGE", title_style);

        if (self.commits.len == 0) {
            _ = put(win, 1, 2, win.width, if (self.filter().len > 0) "No matches." else "No commits yet.", .{ .fg = self.theme.muted() });
            return;
        }

        const step = self.graphStep(win.height - 1);
        self.layout.row_step = step;
        const height: usize = (win.height - 2) / step + 1;
        if (self.selected < self.top) self.top = self.selected;
        if (self.selected >= self.top + height) self.top = self.selected + 1 - height;
        if (self.commits.len <= height) self.top = 0;

        var row: u16 = 0;
        while (row < height) : (row += 1) {
            const index = self.top + row;
            if (index >= self.commits.len) break;
            const y = row * step + 1;
            const commit = self.commits[index];
            const lane_row = self.lanes.rows[index];
            const selected = index == self.selected;
            const bg: Color = if (selected) self.theme.selection(self.focus == .graph) else .default;
            if (selected) win.child(.{ .y_off = y, .height = 1 }).fill(.{ .style = .{ .bg = bg } });

            const lane_color = self.theme.lane(lane_row.lane);
            const has_refs = commit.refs.len > 0;
            var col: u16 = 1;
            if (has_refs) col = self.drawRefs(win, y, 1, refs_width, commit.refs, lane_color, bg);

            if (has_refs) {
                const link: Style = .{ .fg = self.theme.dimmed(lane_color), .bg = bg };
                var x = col;
                while (x < graph_x) : (x += 1) {
                    win.writeCell(x, y, .{ .char = .{ .grapheme = "─", .width = 1 }, .style = link });
                }
            }

            self.drawLanes(win, graph_x, y, graph_width, lane_row, commit.kind, bg, has_refs);
            if (step == 2) self.drawLanesBelow(win, graph_x, y + 1, graph_width, lane_row, .default);

            const subject_style: Style = .{
                .fg = self.subjectColor(commit),
                .bg = bg,
                .bold = selected,
            };
            _ = put(win, subject_x, y, subject_width, fit(self.frame_arena.allocator(), win, commit.subject, subject_width), subject_style);
            if (author_width > 0) {
                _ = put(win, author_x, y, author_width, commit.author, .{ .fg = self.theme.muted(), .bg = bg });
            }
            _ = put(win, age_x, y, age_width, commit.age, .{ .fg = self.theme.faint(), .bg = bg });
        }
    }

    fn subjectColor(self: *const App, commit: git.Commit) Color {
        return switch (commit.kind) {
            .changes => self.theme.warning(),
            .stash => self.theme.muted(),
            .commit => if (commit.parents.len > 1) self.theme.muted() else .default,
        };
    }

    fn drawCompactList(self: *App, win: Window) void {
        const arena = self.frame_arena.allocator();
        if (self.commits.len == 0) {
            _ = put(win, 1, 1, win.width, if (self.filter().len > 0) "No matches." else "No commits yet.", .{ .fg = self.theme.muted() });
            return;
        }

        const step: u16 = if (win.width < two_line_width and win.height >= 6) 2 else self.graphStep(win.height);
        const tall = step == 2 and win.height >= 6;
        self.layout.row_step = step;
        if (tall) self.layout.list_height -= win.height % step;

        const graph_cap: u16 = @max(4, win.width / @as(u16, if (tall) 4 else 3));
        const graph_width: u16 = @min(self.lanes.width + 1, graph_cap);
        const graph_x: u16 = 1;
        const text_x = graph_x + graph_width + 1;
        if (text_x + 2 >= win.width) return;
        const text_width = win.width - text_x - 1;
        const refs_cap: u16 = @max(8, win.width / 3);

        const height: usize = if (tall) win.height / step else (win.height - 1) / step + 1;
        if (self.selected < self.top) self.top = self.selected;
        if (self.selected >= self.top + height) self.top = self.selected + 1 - height;
        if (self.commits.len <= height) self.top = 0;

        var slot: u16 = 0;
        while (slot < height) : (slot += 1) {
            const index = self.top + slot;
            if (index >= self.commits.len) break;
            const row = slot * step;
            const commit = self.commits[index];
            const lane_row = self.lanes.rows[index];
            const selected = index == self.selected;
            const bg: Color = if (selected) self.theme.selection(true) else .default;
            if (selected) win.child(.{ .y_off = row, .height = if (tall) 2 else 1 }).fill(.{ .style = .{ .bg = bg } });

            self.drawLanes(win, graph_x, row, graph_width, lane_row, commit.kind, bg, false);
            const subject_style: Style = .{ .fg = self.subjectColor(commit), .bg = bg, .bold = selected };

            if (!tall) {
                if (step == 2) self.drawLanesBelow(win, graph_x, row + 1, graph_width, lane_row, .default);
                var col = text_x;
                if (commit.refs.len > 0 and col + refs_cap < win.width) {
                    const end = self.drawRefs(win, row, col, col + refs_cap, commit.refs, self.theme.lane(lane_row.lane), bg);
                    if (end > col) col = end + 1;
                }
                if (col + 1 >= win.width) continue;
                const width = win.width - col - 1;
                _ = put(win, col, row, width, fit(arena, win, commit.subject, width), subject_style);
                continue;
            }

            const subject = if (commit.kind == .changes and !self.merge.active) short: {
                const current = self.currentWorktree() orelse break :short commit.subject;
                const count = current.status.changes;
                break :short std.fmt.allocPrint(arena, "{d} {s}", .{ count, if (count == 1) "change" else "changes" }) catch return;
            } else commit.subject;
            _ = put(win, text_x, row, text_width, fit(arena, win, subject, text_width), subject_style);
            self.drawLanesBelow(win, graph_x, row + 1, graph_width, lane_row, bg);

            var col = text_x;
            if (commit.refs.len > 0) {
                const end = self.drawRefs(win, row + 1, col, text_x + text_width, commit.refs, self.theme.lane(lane_row.lane), bg);
                if (end > col) col = end + 1;
            }
            const note: []const u8 = switch (commit.kind) {
                .changes => if (self.merge.active) "merge in progress" else "not committed yet",
                else => if (col == text_x)
                    std.fmt.allocPrint(arena, "{s} · {s}", .{ commit.author, commit.age }) catch commit.age
                else
                    commit.age,
            };
            const room = (text_x + text_width) -| col;
            if (win.gwidth(note) <= room or col == text_x) {
                _ = put(win, col, row + 1, room, fit(arena, win, note, room), .{ .fg = self.theme.faint(), .bg = bg });
            }
        }
    }

    fn laneStride(self: *const App, width: u16) u16 {
        return if (self.lanes.width > width) 1 else 2;
    }

    fn drawLanesBelow(self: *App, win: Window, x: u16, y: u16, width: u16, lane_row: graph.Row, bg: Color) void {
        const stride = self.laneStride(width);
        for (lane_row.below, 0..) |open, lane| {
            const offset: u16 = @intCast(lane * stride);
            if (!open or offset >= width) continue;
            win.writeCell(x + offset, y, .{
                .char = .{ .grapheme = "│", .width = 1 },
                .style = .{ .fg = .{ .rgb = self.theme.lane(@intCast(lane)) }, .bg = bg },
            });
        }
    }

    fn drawRemote(self: *App, bar: Window, start: u16, limit: u16, bg: Color) u16 {
        const info = &self.remote_info;
        if (!info.loaded or (info.pipeline == .none and info.url_len == 0)) return start;
        const arena = self.frame_arena.allocator();
        const wide = !self.layout.compact;
        var col = start;
        const first = col + 1;
        if (info.pipeline != .none) {
            const mark: []const u8 = switch (info.pipeline) {
                .passed => "✓",
                .failed => "✕",
                .canceled => "⊘",
                else => "↻",
            };
            const tone: Color = switch (info.pipeline) {
                .passed => self.theme.positive(),
                .failed => self.theme.negative(),
                .running => self.theme.warning(),
                else => self.theme.muted(),
            };
            const word: []const u8 = switch (info.pipeline) {
                .passed => "passed",
                .failed => "failed",
                .canceled => "canceled",
                else => "running",
            };
            const text = if (wide) std.fmt.allocPrint(arena, "{s} {s}", .{ mark, word }) catch return col else mark;
            if (col + 2 + bar.gwidth(text) > limit) return col;
            col = put(bar, col + 2, 0, limit, text, .{ .fg = tone, .bg = bg, .bold = info.pipeline == .failed });
        }
        if (info.url_len > 0) {
            const text = std.fmt.allocPrint(arena, "{s}{d}", .{ info.sign(), info.number }) catch return col;
            if (col + 2 + bar.gwidth(text) > limit) return col;
            col = put(bar, col + 2, 0, limit, text, .{ .fg = self.theme.accent(), .bg = bg });
            self.addHit(first, col + 1, 0, .copy_link);
        }
        return col;
    }

    fn drawCard(self: *App, win: Window, origin_x: u16, origin_y: u16) void {
        var x: u16 = 0;
        while (x < win.width) : (x += 1) {
            win.writeCell(x, 0, .{
                .char = .{ .grapheme = "─", .width = 1 },
                .style = .{ .fg = self.theme.line() },
            });
        }
        if (self.commits.len == 0 or win.width < 6) return;
        const commit = self.commits[self.selected];
        const width = win.width - 2;

        var buttons_row: u16 = 0;
        if (commit.kind == .changes) {
            _ = put(win, 1, 1, width, "NOT COMMITTED YET", .{ .fg = self.theme.warning(), .bold = true });
            if (win.width >= 27) _ = self.drawButtons(win, 1, origin_x, origin_y);
        } else {
            const name: []const u8 = if (commit.kind == .stash) "stash" else commit.short();
            var col = put(win, 1, 1, width, name, .{ .fg = self.theme.accent(), .bold = true });
            col = put(win, col + 1, 1, width -| col, commit.author, .{ .fg = self.theme.muted() });
            _ = put(win, col + 1, 1, width -| col, commit.age, .{ .fg = self.theme.faint() });
            if (win.height >= 6 and self.rowActions().len > 0) {
                if (self.drawButtons(win, 2, origin_x, origin_y) > 0) buttons_row = 1;
            }
        }

        if (win.height < 4) return;
        var y: u16 = 2 + buttons_row;
        if (commit.kind != .changes and y < win.height) {
            const subject_rows: u16 = if (buttons_row > 0) 1 else 2;
            const subject_area = win.child(.{ .x_off = 1, .y_off = y, .width = width, .height = @min(subject_rows, win.height - y) });
            const subject_end = subject_area.print(&.{.{ .text = ui.safe(commit.subject, .line), .style = .{ .bold = true } }}, .{ .wrap = if (buttons_row > 0) .none else .word });
            y += 1 + @as(u16, @min(subject_end.row, subject_rows - 1));
        }

        self.drawCardFiles(win, y, origin_x, origin_y);
    }

    fn drawCardFiles(self: *App, win: Window, start: u16, origin_x: u16, origin_y: u16) void {
        const arena = self.frame_arena.allocator();
        const details = self.details orelse return;
        var y = start;
        if (y >= win.height) return;
        const width = win.width - 2;
        const active = self.focus == .files;
        if (active and win.height >= 5) {
            const commit = self.commits[self.selected];
            const title = switch (commit.kind) {
                .changes => "Uncommitted changes",
                .stash => "Stash",
                .commit => std.fmt.allocPrint(arena, "{s}  {s}", .{ commit.short(), commit.subject }) catch return,
            };
            _ = put(win, 1, y, width, fit(arena, win, title, width), .{ .bold = true });
            y += 1;
        }
        var added: u32 = 0;
        var deleted: u32 = 0;
        for (details.files) |file| {
            added += file.added orelse 0;
            deleted += file.deleted orelse 0;
        }
        const noun: []const u8 = if (details.files.len == 1) "file" else "files";
        const left_out = if (self.onChanges()) @min(self.skipped_present, details.files.len) else 0;
        const summary = if (left_out > 0)
            std.fmt.allocPrint(arena, "{d} of {d} {s}", .{ details.files.len - left_out, details.files.len, noun }) catch return
        else
            std.fmt.allocPrint(arena, "{d} {s}", .{ details.files.len, noun }) catch return;
        var col = put(win, 1, y, width, summary, .{ .fg = self.theme.muted() });
        const plus = std.fmt.allocPrint(arena, "+{d}", .{added}) catch return;
        col = put(win, col + 1, y, width, plus, .{ .fg = self.theme.positive() });
        const minus = std.fmt.allocPrint(arena, "−{d}", .{deleted}) catch return;
        col = put(win, col + 1, y, width, minus, .{ .fg = self.theme.negative() });
        const hidden = !active and details.files.len + y + 1 > win.height;
        if (hidden) {
            const all = "all ›";
            const all_width = win.gwidth(all);
            if (col + 2 + all_width <= win.width - 1) _ = put(win, win.width - 1 - all_width, y, win.width, all, .{ .fg = self.theme.accent() });
            self.addHit(origin_x, origin_x + win.width, origin_y + y, .focus_files);
        }
        y += 1;

        self.layout.files_x = origin_x;
        self.layout.files_end = origin_x + win.width;
        self.layout.files_y = origin_y + y;
        const first = if (active) (self.file_selected + 1) -| (win.height - y) else 0;
        self.layout.files_first = first;
        self.layout.files_rows = @intCast(@min(win.height - y, details.files.len));
        const pick = self.picking();
        self.layout.check_x = origin_x;
        self.layout.check_end = if (pick) origin_x + 3 else origin_x;

        for (details.files[first..], first..) |file, index| {
            if (y >= win.height) break;
            const selected = active and index == self.file_selected;
            const bg: Color = if (selected) self.theme.selection(true) else .default;
            if (selected) ui.fillRow(win, y, .{ .bg = bg });
            const skipped = (pick or (self.onChanges() and self.merge.active)) and self.isSkipped(file.path);
            if (self.onChanges() and self.hasConflict(file.path)) {
                _ = put(win, 1, y, width, "!", .{ .fg = self.theme.negative(), .bold = true, .bg = bg });
            } else if (!pick) {
                _ = put(win, 1, y, width, "›", .{ .fg = self.theme.accent(), .bg = bg });
            } else if (skipped) {
                _ = put(win, 1, y, width, "○", .{ .fg = self.theme.faint(), .bg = bg });
            } else {
                _ = put(win, 1, y, width, if (self.partly(file.path)) "◐" else "✓", .{ .fg = self.theme.positive(), .bg = bg });
            }
            const room = width -| 2;
            _ = put(win, 3, y, room, fit(arena, win, tailFit(win, file.path, room), room), .{
                .fg = if (skipped) self.theme.faint() else if (selected) .default else self.theme.muted(),
                .bg = bg,
                .bold = selected,
            });
            y += 1;
        }
    }

    fn drawLanes(
        self: *App,
        win: Window,
        x: u16,
        y: u16,
        width: u16,
        lane_row: graph.Row,
        kind: git.Commit.Kind,
        bg: Color,
        link: bool,
    ) void {
        const lane_color = self.theme.lane(lane_row.lane);
        const stride = self.laneStride(width);
        const node_col = lane_row.lane * stride;
        const source_step: u16 = if (stride == 1) 2 else 1;
        var index: u16 = 0;
        while (index < width) : (index += 1) {
            const source = index * source_step;
            const cell: graph.Cell = if (source < lane_row.cells.len) lane_row.cells[source] else .{};
            if (cell.isEmpty()) {
                if (link and index < node_col) win.writeCell(x + index, y, .{
                    .char = .{ .grapheme = "─", .width = 1 },
                    .style = .{ .fg = self.theme.dimmed(lane_color), .bg = bg },
                });
                continue;
            }
            const drawn = self.links.image != null;
            const glyph: []const u8 = if (!cell.node) (if (drawn) " " else cell.glyph()) else switch (kind) {
                .commit => cell.glyph(),
                .stash => "◇",
                .changes => "○",
            };
            win.writeCell(x + index, y, .{
                .char = .{ .grapheme = glyph, .width = 1 },
                .style = .{ .fg = .{ .rgb = self.theme.lane(cell.lane) }, .bg = bg, .bold = cell.node },
            });
            self.links.draw(win, x + index, y, cell);
        }
        if (lane_row.cells.len > width * source_step and width > 0 and node_col != width - 1) win.writeCell(x + width - 1, y, .{
            .char = .{ .grapheme = "…", .width = 1 },
            .style = .{ .fg = self.theme.faint(), .bg = bg },
        });
    }

    fn drawRefs(
        self: *App,
        win: Window,
        y: u16,
        start: u16,
        limit: u16,
        refs: []const git.Ref,
        lane_color: [3]u8,
        bg: Color,
    ) u16 {
        const arena = self.frame_arena.allocator();
        const remote_style: Style = .{ .fg = .{ .rgb = lane_color }, .bg = self.theme.tint(lane_color) };
        var col = start;
        for (refs) |ref| {
            if (ref.kind == .remote and hasLocal(refs, ref.name)) continue;
            const prefix = if (ref.head) "✓ " else if (ref.kind == .tag) "◆ " else "";
            const gap: u16 = @intFromBool(col > start);
            const room = (limit -| col) -| (gap + win.gwidth(prefix) + 2);
            if (room == 0) break;
            const style: Style = switch (ref.kind) {
                .local, .head => .{ .fg = .{ .rgb = self.theme.bg }, .bg = .{ .rgb = lane_color }, .bold = true },
                .remote => remote_style,
                .stash => .{ .fg = self.theme.muted(), .bg = self.theme.selection(false) },
                .tag => .{ .fg = self.theme.warning(), .bg = self.theme.tint(self.theme.warning_rgb) },
            };
            const name = fit(arena, win, if (ref.kind == .stash) "stash" else ref.name, room);
            col = self.drawCap(win, col + gap, y, style.bg, bg, .left);
            const body = col;
            col = put(win, col, y, limit - col, prefix, style);
            col = put(win, col, y, room, name, style);
            var end_color = style.bg;
            if (ref.kind == .local) {
                if (pairedRemote(refs, ref.name)) |remote| {
                    const origin, _ = std.mem.cutScalar(u8, remote, '/') orelse unreachable;
                    if (col + win.gwidth(origin) + 3 <= limit) {
                        col = put(win, col, y, 1, " ", style);
                        col = put(win, col, y, 1, " ", remote_style);
                        col = put(win, col, y, limit - col - 1, origin, remote_style);
                        end_color = remote_style.bg;
                    }
                }
            }
            if (bg != .default or self.theme.reported) self.links.trim(win, body, y, col - body, graph_view.rgb(bg, self.theme.bg));
            col = self.drawCap(win, col, y, end_color, bg, .right);
        }
        return col;
    }

    fn drawCap(self: *App, win: Window, col: u16, y: u16, fill: Color, bg: Color, side: graph_view.Side) u16 {
        const color = graph_view.rgb(fill, self.theme.bg);
        const drawn = self.links.hasCap(color);
        const glyph: []const u8 = if (drawn) " " else if (side == .left) "▐" else "▌";
        win.writeCell(col, y, .{ .char = .{ .grapheme = glyph, .width = 1 }, .style = .{ .fg = fill, .bg = bg } });
        if (drawn) self.links.cap(win, col, y, color, side);
        return col + 1;
    }

    fn drawDetails(self: *App, win: Window) void {
        var row: u16 = 0;
        while (row < win.height) : (row += 1) {
            win.writeCell(0, row, .{
                .char = .{ .grapheme = "│", .width = 1 },
                .style = .{ .fg = self.theme.line() },
            });
        }
        if (self.commits.len == 0) return;
        const commit = self.commits[self.selected];
        const x: u16 = 2;
        const width = win.width -| 3;

        if (commit.kind == .changes) {
            _ = put(win, x, 0, width, "NOT COMMITTED YET", .{ .fg = self.theme.warning(), .bold = true });
            _ = put(win, x, 1, width, "Changes in your working folder.", .{ .fg = self.theme.muted() });
            const details = self.details orelse return;
            self.drawFiles(win, x, 3, width, details);
            return;
        }

        const title: []const u8 = if (commit.kind == .stash) "STASH" else "COMMIT";
        _ = put(win, x, 0, width, title, .{ .fg = self.theme.faint(), .bold = true });
        const col = put(win, x, 1, width, commit.short(), .{ .fg = self.theme.accent(), .bold = true });
        if (commit.hash.len > 7) {
            _ = put(win, col, 1, width -| 7, commit.hash[7..], .{ .fg = self.theme.faint() });
        }

        const base: u16 = 3;
        const details = self.details orelse {
            _ = put(win, x, base, width, commit.subject, .{ .bold = true });
            if (self.details_failed) _ = put(win, x, base + 2, width, "The changes of this commit take too long to show.", .{ .fg = self.theme.muted() });
            return;
        };

        if (self.focus == .files and win.height < 13) return self.drawFiles(win, x, 2, width, details);
        _ = put(win, x, base, width, details.author, .{ .bold = true });
        _ = put(win, x, base + 1, width, details.email, .{ .fg = self.theme.muted() });
        _ = put(win, x, base + 2, width, details.date, .{ .fg = self.theme.muted() });

        const subject, const body = std.mem.cutScalar(u8, details.message, '\n') orelse .{ details.message, "" };
        var y: u16 = base + 4;
        if (y >= win.height) return;
        const limit = if (self.focus == .files) win.height - 5 else win.height;
        const subject_area = win.child(.{ .x_off = x, .y_off = y, .width = width, .height = limit - y });
        const subject_end = subject_area.print(&.{.{ .text = ui.safe(subject, .line), .style = .{ .bold = true } }}, .{ .wrap = .word });
        y += @min(subject_end.row + 1, subject_area.height);

        const trimmed = std.mem.trim(u8, body, "\r\n");
        if (trimmed.len > 0 and y + 1 < limit) {
            y += 1;
            const max_body: u16 = @min(limit - y, 12);
            const body_area = win.child(.{ .x_off = x, .y_off = y, .width = width, .height = max_body });
            const body_end = body_area.print(&.{.{ .text = ui.safe(trimmed, .block) }}, .{ .wrap = .word });
            y += @min(body_end.row + 1, max_body);
        }

        self.drawFiles(win, x, y + 1, width, details);
    }

    fn drawFiles(self: *App, win: Window, x: u16, top: u16, width: u16, details: git.Details) void {
        const arena = self.frame_arena.allocator();
        var y = top;
        if (y >= win.height) return;
        var added: u32 = 0;
        var deleted: u32 = 0;
        for (details.files) |file| {
            added += file.added orelse 0;
            deleted += file.deleted orelse 0;
        }
        const noun: []const u8 = if (details.files.len == 1) "FILE" else "FILES";
        const left_out = if (self.onChanges()) @min(self.skipped_present, details.files.len) else 0;
        const title = if (left_out > 0)
            std.fmt.allocPrint(arena, "{d} OF {d} {s}", .{ details.files.len - left_out, details.files.len, noun }) catch return
        else
            std.fmt.allocPrint(arena, "{d} {s}", .{ details.files.len, noun }) catch return;
        var title_col = put(win, x, y, width, title, .{ .fg = self.theme.faint(), .bold = true });
        const plus = std.fmt.allocPrint(arena, "+{d}", .{added}) catch return;
        title_col = put(win, title_col + 2, y, width, plus, .{ .fg = self.theme.positive() });
        const minus = std.fmt.allocPrint(arena, "−{d}", .{deleted}) catch return;
        _ = put(win, title_col + 1, y, width, minus, .{ .fg = self.theme.negative() });
        y += 1;

        const rows = win.height - y;
        const active = self.focus == .files;
        const first: usize = if (active and self.file_selected >= rows) self.file_selected + 1 - rows else 0;
        self.layout.files_x = self.layout.detail_x;
        self.layout.files_end = self.layout.detail_x + self.layout.detail_width;
        self.layout.files_y = self.layout.body_top + y;
        self.layout.files_first = first;
        self.layout.files_rows = @intCast(@min(rows, details.files.len - first));
        const pick = self.picking();
        const marked = self.onChanges();
        const shift_x: u16 = if (marked) 2 else 0;
        self.layout.check_x = self.layout.detail_x;
        self.layout.check_end = if (pick) self.layout.detail_x + x + 2 else self.layout.detail_x;

        for (details.files[first..], first..) |file, index| {
            if (y >= win.height) break;
            const selected = active and index == self.file_selected;
            const bg: Color = if (selected) self.theme.selection(true) else .default;
            if (selected) win.child(.{ .x_off = 1, .y_off = y, .height = 1 }).fill(.{ .style = .{ .bg = bg } });
            const skipped = (pick or (self.onChanges() and self.merge.active)) and self.isSkipped(file.path);
            if (marked and self.hasConflict(file.path)) {
                _ = put(win, x, y, 2, "!", .{ .fg = self.theme.negative(), .bg = bg, .bold = true });
            } else if (marked) {
                _ = put(win, x, y, 2, if (skipped) "○" else if (pick and self.partly(file.path)) "◐" else "✓", .{
                    .fg = if (skipped) self.theme.faint() else self.theme.positive(),
                    .bg = bg,
                });
            }
            const counts = if (file.added) |a|
                std.fmt.allocPrint(arena, "+{d}", .{a}) catch return
            else
                "bin";
            const counts_col = put(win, x + shift_x, y, 6, counts, .{ .fg = self.theme.positive(), .bg = bg });
            if (file.deleted) |d| {
                const text = std.fmt.allocPrint(arena, "−{d}", .{d}) catch return;
                _ = put(win, counts_col + 1, y, 6, text, .{ .fg = self.theme.negative(), .bg = bg });
            }
            const path_x = x + 12 + shift_x;
            const path_room = width -| (12 + shift_x);
            if (path_room > 0) _ = put(win, path_x, y, path_room, tailFit(win, file.path, path_room), .{
                .fg = if (skipped) self.theme.faint() else .default,
                .bg = bg,
                .bold = selected,
            });
            y += 1;
        }
    }
};

fn countWidth(value: u32) u16 {
    var digits: u16 = 1;
    var rest = value / 10;
    while (rest > 0) : (rest /= 10) digits += 1;
    return digits;
}

fn pairedRemote(refs: []const git.Ref, local: []const u8) ?[]const u8 {
    for (refs) |ref| {
        if (ref.kind != .remote) continue;
        _, const name = std.mem.cutScalar(u8, ref.name, '/') orelse continue;
        if (std.mem.eql(u8, name, local)) return ref.name;
    }
    return null;
}

fn hasLocal(refs: []const git.Ref, remote: []const u8) bool {
    _, const name = std.mem.cutScalar(u8, remote, '/') orelse return false;
    for (refs) |ref| {
        if (ref.kind == .local and std.mem.eql(u8, ref.name, name)) return true;
    }
    return false;
}

fn testApp(vx: *vaxis.Vaxis, width: u16, height: u16) !App {
    const allocator = std.testing.allocator;
    var app: App = .{
        .gpa = allocator,
        .io = std.testing.io,
        .env = undefined,
        .data_arena = .init(allocator),
        .frame_arena = .init(allocator),
        .details_arena = .init(allocator),
        .lost_arena = .init(allocator),
        .history_arena = .init(allocator),
        .diff_arena = .init(allocator),
        .filter_arena = .init(allocator),
        .repo = .{ .root = "/shop", .io = std.testing.io },
        .rex = .{ .io = std.testing.io, .block = null },
        .vx = vx,
        .worktrees = &.{.{ .path = "/shop", .branch = "main", .status = .{ .changes = 8, .ahead = 2 } }},
    };
    errdefer app.deinit();
    vx.screen = try vaxis.Screen.init(allocator, .{ .cols = width, .rows = height, .x_pixel = 0, .y_pixel = 0 });
    return app;
}

fn findText(win: Window, row: u16, text: []const u8) !u16 {
    var col: u16 = 0;
    outer: while (col < win.width) : (col += 1) {
        var offset: u16 = 0;
        var it: std.unicode.Utf8Iterator = .{ .bytes = text, .i = 0 };
        while (it.nextCodepointSlice()) |glyph| {
            const cell = win.readCell(col + offset, row) orelse break :outer;
            if (!std.mem.eql(u8, cell.char.grapheme, glyph)) continue :outer;
            offset += cell.char.width;
        }
        return col;
    }
    std.debug.print("missing '{s}' on row {d} at {d}x{d}\n", .{ text, row, win.width, win.height });
    return error.MissingText;
}

test "only visible dialog buttons respond, including over the touch bar" {
    for ([_]u16{ 27, 45, 80, 120 }) |width| {
        var vx: vaxis.Vaxis = undefined;
        var app = try testApp(&vx, width, 20);
        defer vx.screen.deinit(std.testing.allocator);
        defer app.deinit();
        app.input = .{ .kind = .discard };
        app.input.?.setSubject("src/checkout.ts");
        app.draw();
        const win = vx.window();
        const cancel = try findText(win, 19, "Cancel");
        const submit = try findText(win, 19, "Discard");
        try std.testing.expectEqual(Action.cancel, app.hitAt(cancel, 19).?);
        try std.testing.expectEqual(Action.submit, app.hitAt(submit, 19).?);
        try std.testing.expectEqual(null, app.hitAt(cancel, 18));
        try std.testing.expectEqual(null, app.hitAt(9, 0));
        try app.handleMouse(.{ .col = @intCast(cancel), .row = 19, .button = .left, .mods = .{}, .type = .press });
        try std.testing.expect(app.input == null);
        app.input = .{ .kind = .branch };
        app.draw();
        const create = try findText(win, 19, "Create");
        try app.handleMouse(.{ .col = @intCast(create), .row = 19, .button = .left, .mods = .{}, .type = .press });
        app.draw();
        _ = try findText(win, 18, "type a name first");
    }
}

test "the search chip stays clear of status and empty results differ from empty history" {
    var vx: vaxis.Vaxis = undefined;
    var app = try testApp(&vx, 27, 20);
    defer vx.screen.deinit(std.testing.allocator);
    defer app.deinit();
    app.draw();
    _ = try findText(vx.window(), 2, "No commits yet.");
    try app.setFilter("search");
    app.draw();
    const chip = try findText(vx.window(), 0, "search ✕");
    try std.testing.expectEqual(Action.clear_search, app.hitAt(chip, 0).?);
    _ = try findText(vx.window(), 2, "No matches.");
}

test "files scroll to the last change at every width and return to the same graph row" {
    var files: [25]git.FileChange = @splat(.{ .path = "first", .added = 1, .deleted = 0 });
    files[24].path = "last";
    for ([_]u16{ 27, 45, 60, 84, 109, 110, 120 }) |width| {
        var vx: vaxis.Vaxis = undefined;
        var app = try testApp(&vx, width, 20);
        defer vx.screen.deinit(std.testing.allocator);
        defer app.deinit();
        app.commits = &.{.{ .hash = "", .kind = .changes, .parents = &.{}, .author = "", .age = "", .refs = &.{}, .subject = "changes" }};
        app.all_commits = app.commits;
        app.lanes = .{ .rows = &.{.{ .cells = &.{}, .lane = 0 }}, .width = 1 };
        app.details_index = 0;
        app.details = .{ .files = &files, .author = "", .email = "", .message = "", .date = "" };
        app.draw();
        try app.handleKey(.{ .codepoint = Key.right });
        app.draw();
        try app.handleKey(.{ .codepoint = Key.end });
        try app.handleKey(.{ .codepoint = Key.space });
        app.draw();
        try std.testing.expect(app.isSkipped("last"));
        _ = try findText(vx.window(), app.layout.files_y + app.layout.files_rows - 1, "last");
        _ = try findText(vx.window(), if (width < 60) 18 else 19, "more");
        try app.handleKey(.{ .codepoint = Key.left });
        try std.testing.expectEqual(Focus.graph, app.focus);
        try std.testing.expectEqual(0, app.selected);
        app.commits = &.{.{ .hash = "1234567", .parents = &.{}, .author = "", .age = "", .refs = &.{.{ .kind = .local, .name = "topic" }}, .subject = "topic" }};
        app.draw();
        _ = try findText(vx.window(), if (width < 60) 18 else 19, "more");
    }
}

test "rounded refs keep both ends, row background and paired remote" {
    var vx: vaxis.Vaxis = undefined;
    var app = try testApp(&vx, 27, 20);
    defer vx.screen.deinit(std.testing.allocator);
    defer app.deinit();
    const refs = [_]git.Ref{
        .{ .kind = .local, .name = "main", .head = true },
        .{ .kind = .remote, .name = "origin/main" },
    };
    const win = vx.window();
    const bg = app.theme.selection(true);
    const lane = app.theme.lane(1);
    const end = app.drawRefs(win, 0, 0, 27, &refs, lane, bg);
    _ = try findText(win, 0, "▐✓ main  origin▌");
    try std.testing.expectEqual(16, end);
    try std.testing.expectEqualDeep(bg, win.readCell(0, 0).?.style.bg);
    try std.testing.expectEqualDeep(bg, win.readCell(end - 1, 0).?.style.bg);
    try std.testing.expectEqualDeep(app.theme.tint(lane), win.readCell(end - 1, 0).?.style.fg);
    try std.testing.expectEqual(7, app.drawRefs(win, 1, 0, 7, &refs, lane, bg));
    _ = try findText(win, 1, "▐✓ ma…▌");
    try std.testing.expectEqual(0, app.drawRefs(win, 2, 0, 4, &refs, lane, bg));
}

test "text and graphic layouts connect adjacent commits and ignore filtered gaps" {
    var vx: vaxis.Vaxis = undefined;
    var app = try testApp(&vx, 120, 20);
    defer vx.screen.deinit(std.testing.allocator);
    defer app.deinit();
    app.commits = &.{
        .{ .hash = "a", .parents = &.{"b"}, .refs = &.{}, .subject = "first", .age = "", .author = "" },
        .{ .hash = "b", .parents = &.{}, .refs = &.{}, .subject = "second", .age = "", .author = "" },
    };
    app.lanes = try graph.layout(app.data_arena.allocator(), &.{
        .{ .hash = "a", .parents = &.{"b"} },
        .{ .hash = "b", .parents = &.{} },
    });
    app.draw();
    const win = vx.window();
    const x = try findText(win, 2, "●");
    try std.testing.expectEqual(x, try findText(win, 3, "│"));
    try std.testing.expectEqual(x, try findText(win, 4, "●"));
    try app.handleMouse(.{ .col = @intCast(x), .row = 4, .button = .left, .mods = .{}, .type = .press });
    try std.testing.expectEqual(1, app.selected);
    app.links.image = .init(7, 192, 216);
    app.draw();
    try std.testing.expectEqual(x, try findText(win, 3, "●"));
    const entries = vx.screen.images.entries.items;
    try std.testing.expectEqual(2, entries.len);
    try std.testing.expectEqual(2, entries[0].row);
    try std.testing.expectEqual(3, entries[1].row);
    try std.testing.expectEqual(x, entries[1].col);
    app.all_commits = app.commits;
    try app.setFilter("s");
    app.draw();
    try std.testing.expectEqual(2, app.commits.len);
    try std.testing.expectEqual(0, vx.screen.images.entries.items.len);
}

test "five lanes fit a phone by skipping gaps on both rows" {
    var vx: vaxis.Vaxis = undefined;
    var app = try testApp(&vx, 27, 20);
    defer vx.screen.deinit(std.testing.allocator);
    defer app.deinit();
    app.lanes = try graph.layout(app.data_arena.allocator(), &.{
        .{ .hash = "a", .parents = &.{"base"} },
        .{ .hash = "b", .parents = &.{"base"} },
        .{ .hash = "c", .parents = &.{"base"} },
        .{ .hash = "d", .parents = &.{"base"} },
        .{ .hash = "e", .parents = &.{"base"} },
    });
    const row = app.lanes.rows[4];
    const win = vx.window();
    app.drawLanes(win, 1, 0, 6, row, .commit, .default, false);
    app.drawLanesBelow(win, 1, 1, 6, row, .default);
    _ = try findText(win, 0, "││││●");
    _ = try findText(win, 1, "│││││");
}

const test_c1 = "c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1";
const test_c2 = "c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2";
const test_c3 = "c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3";
const test_c4 = "c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4";

const test_history = [_]git.Commit{
    .{ .hash = test_c4, .parents = &.{test_c1}, .author = "Grace", .age = "1 hour", .refs = &.{.{ .kind = .local, .name = "feature/search" }}, .subject = "feat: search" },
    .{ .hash = test_c3, .parents = &.{test_c2}, .author = "Ada", .age = "2 hours", .refs = &.{.{ .kind = .head, .name = "main", .head = true }}, .subject = "fix: total" },
    .{ .hash = test_c2, .parents = &.{test_c1}, .author = "Ada", .age = "3 hours", .refs = &.{.{ .kind = .tag, .name = "v1.0.0" }}, .subject = "feat: tax" },
    .{ .hash = test_c1, .parents = &.{}, .author = "Ada", .age = "4 hours", .refs = &.{}, .subject = "feat: cart" },
};

fn withHistory(app: *App, status: git.Status) !void {
    const arena = app.data_arena.allocator();
    const worktrees = try arena.alloc(git.Worktree, 1);
    worktrees[0] = .{ .path = "/shop", .branch = "main", .head = test_c3, .status = status };
    app.worktrees = worktrees;
    app.own = .empty;
    const history = try app.withChanges(arena, &test_history);
    app.commits = history;
    app.all_commits = history;
    const nodes = try arena.alloc(graph.Node, history.len);
    for (history, nodes) |commit, *node| node.* = .{ .hash = commit.hash, .parents = commit.parents };
    app.lanes = try graph.layout(arena, nodes);
    app.all_lanes = app.lanes;
    try app.markOwn(arena);
}

fn labelsOf(items: []const Hint, wanted: []const u8) bool {
    for (items) |item| {
        if (std.mem.find(u8, item.label, wanted) != null) return true;
    }
    return false;
}

test "the footer shows at most four actions at every width and in every focus" {
    for ([_]u16{ 27, 45, 80, 120, 200 }) |width| {
        var vx: vaxis.Vaxis = undefined;
        var app = try testApp(&vx, width, 24);
        defer vx.screen.deinit(std.testing.allocator);
        defer app.deinit();
        try withHistory(&app, .{ .changes = 3, .ahead = 2, .upstream = true });
        for ([_]Focus{ .graph, .files, .sidebar }) |focus| {
            app.focus = focus;
            for (0..app.commits.len) |row| {
                app.selected = row;
                app.draw();
                try std.testing.expect(app.footerHints(width).len <= 4);
            }
        }
        app.focus = .graph;
        app.merge = .{ .active = true };
        app.draw();
        try std.testing.expect(app.footerHints(width).len <= 4);
    }
}

test "the footer offers the one write action that is due" {
    var vx: vaxis.Vaxis = undefined;
    var app = try testApp(&vx, 120, 24);
    defer vx.screen.deinit(std.testing.allocator);
    defer app.deinit();

    try withHistory(&app, .{ .changes = 2, .ahead = 1, .behind = 1, .upstream = true });
    try std.testing.expectEqual(Action.commit, app.primaryWrite().?.action.?);
    try withHistory(&app, .{ .ahead = 1, .behind = 1, .upstream = true });
    try std.testing.expectEqual(Action.pull, app.primaryWrite().?.action.?);
    try std.testing.expect(!labelsOf(app.menuItems(), "push"));
    try withHistory(&app, .{ .ahead = 1, .upstream = true });
    try std.testing.expectEqual(Action.push, app.primaryWrite().?.action.?);
    try withHistory(&app, .{ .behind = 1, .upstream = true });
    try std.testing.expectEqual(Action.pull, app.primaryWrite().?.action.?);
    try withHistory(&app, .{ .upstream = true });
    try std.testing.expectEqual(null, app.primaryWrite());
}

test "more lists only what fits the selected commit" {
    var vx: vaxis.Vaxis = undefined;
    var app = try testApp(&vx, 120, 24);
    defer vx.screen.deinit(std.testing.allocator);
    defer app.deinit();
    try withHistory(&app, .{ .ahead = 2, .upstream = true });
    app.draw();

    app.selected = 0;
    var items = app.menuItems();
    try std.testing.expect(labelsOf(items, "copy this commit to main"));
    try std.testing.expect(!labelsOf(items, "undo this commit"));
    try std.testing.expect(!labelsOf(items, "back to this commit"));
    try std.testing.expect(!labelsOf(items, "find lost commits"));

    app.selected = 1;
    items = app.menuItems();
    try std.testing.expect(labelsOf(items, "undo this commit"));
    try std.testing.expect(labelsOf(items, "tag this commit"));
    try std.testing.expect(labelsOf(items, "find lost commits"));
    try std.testing.expect(!labelsOf(items, "copy this commit to"));
    try std.testing.expect(!labelsOf(items, "back to this commit"));

    app.selected = 2;
    items = app.menuItems();
    try std.testing.expect(labelsOf(items, "push the tag v1.0.0"));
    try std.testing.expect(labelsOf(items, "delete the tag v1.0.0"));
    try std.testing.expect(!labelsOf(items, "tag this commit"));
    try std.testing.expect(labelsOf(items, "move main back to this commit"));
    var rules: usize = 0;
    for (items) |item| {
        if (item.rule) rules += 1;
    }
    try std.testing.expectEqual(1, rules);

    try withHistory(&app, .{ .upstream = true });
    try std.testing.expect(!labelsOf(app.menuItems(), "back to this commit"));
    try withHistory(&app, .{ .ahead = 2, .upstream = true });
    app.merge = .{ .active = true };
    app.selected = 0;
    try std.testing.expect(!labelsOf(app.menuItems(), "copy this commit to"));
}

test "the more list skips its dividing line and opens the chosen dialog" {
    var vx: vaxis.Vaxis = undefined;
    var app = try testApp(&vx, 120, 24);
    defer vx.screen.deinit(std.testing.allocator);
    defer app.deinit();
    try withHistory(&app, .{ .ahead = 2, .upstream = true });
    app.selected = 2;
    app.draw();

    const items = app.menuItems();
    var rule: usize = 0;
    for (items, 0..) |item, index| {
        if (item.rule) rule = index;
    }
    app.menu = rule - 1;
    try app.handleMenu(.{ .codepoint = Key.down }, rule - 1);
    try std.testing.expectEqual(rule + 1, app.menu.?);
    try app.handleMenu(.{ .codepoint = Key.up }, rule + 1);
    try std.testing.expectEqual(rule - 1, app.menu.?);

    try app.perform(.go_back);
    try std.testing.expectEqual(Input.Kind.go_back, app.input.?.kind);
    try std.testing.expect(app.input.?.destructive());
    try std.testing.expectEqualStrings(test_c2, app.input.?.subject());
    app.draw();
    _ = try findText(vx.window(), 23, "Go back");
    app.input = null;

    try app.perform(.delete_tag);
    try std.testing.expectEqualStrings("v1.0.0", app.input.?.subject());
    try std.testing.expect(app.input.?.destructive());
    app.input = null;

    app.selected = 0;
    try app.perform(.pick);
    try std.testing.expectEqual(Input.Kind.pick, app.input.?.kind);
    try std.testing.expectEqualStrings(test_c4, app.input.?.subject());
    app.input = null;
    try app.perform(.tag);
    try std.testing.expectEqual(Input.Kind.tag, app.input.?.kind);
    try std.testing.expect(app.input.?.asks());
}

test "lost commits open as a list and the chosen one becomes a branch dialog" {
    for ([_]u16{ 27, 120 }) |width| {
        var vx: vaxis.Vaxis = undefined;
        var app = try testApp(&vx, width, 24);
        defer vx.screen.deinit(std.testing.allocator);
        defer app.deinit();
        try withHistory(&app, .{ .upstream = true });
        app.lost = &.{
            .{ .hash = test_c4, .subject = "feat: search", .age = "1 hour", .how = "reset" },
            .{ .hash = test_c2, .subject = "feat: tax", .age = "3 hours", .how = "commit" },
        };
        app.menu = 0;
        app.draw();
        const win = vx.window();
        _ = try findText(win, app.layout.menu_top, "Lost commits");
        var row: u16 = app.layout.menu_top;
        while (row < 24) : (row += 1) {
            if (findTextQuiet(win, row, "c2c2c2c")) |_| break else |_| {}
        }
        try std.testing.expect(row < 24);
        try app.handleMouse(.{ .col = 5, .row = @intCast(row), .button = .left, .mods = .{}, .type = .press });
        try std.testing.expectEqual(null, app.lost);
        try std.testing.expectEqual(Input.Kind.branch, app.input.?.kind);
        try std.testing.expectEqualStrings(test_c2, app.input.?.subject());
        try std.testing.expectEqualStrings("restored", app.input.?.text());
    }
}

test "a search for file: shows the commits of that file's history" {
    var vx: vaxis.Vaxis = undefined;
    var app = try testApp(&vx, 120, 24);
    defer vx.screen.deinit(std.testing.allocator);
    defer app.deinit();
    try withHistory(&app, .{ .upstream = true });

    try std.testing.expectEqualStrings("src/cart.ts", App.historyOf("file:src/cart.ts").?);
    try std.testing.expectEqualStrings("a b.txt", App.historyOf("file: a b.txt ").?);
    try std.testing.expectEqual(null, App.historyOf("file:"));
    try std.testing.expectEqual(null, App.historyOf("cart"));

    const path = "src/cart.ts";
    @memcpy(app.history_path_buf[0..path.len], path);
    app.history_path_len = path.len;
    app.history = &.{ test_c3, test_c1 };
    try app.setFilter("file:src/cart.ts");
    try std.testing.expectEqual(2, app.commits.len);
    try std.testing.expectEqualStrings(test_c3, app.commits[0].hash);
    try std.testing.expect(app.inHistory(test_c1) and !app.inHistory(test_c2));
    try std.testing.expectEqualStrings(test_c1, app.commits[1].hash);
    app.draw();
    _ = try findText(vx.window(), 0, "file:src/cart.ts ✕");
    try app.setFilter("");
    try std.testing.expectEqual(4, app.commits.len);
}

const test_patch =
    "diff --git a/src/cart.ts b/src/cart.ts\n" ++
    "index 1111111..2222222 100644\n" ++
    "--- a/src/cart.ts\n" ++
    "+++ b/src/cart.ts\n" ++
    "@@ -1,2 +1,3 @@\n" ++
    " first\n" ++
    "+added at the top\n" ++
    " second\n" ++
    "@@ -20,3 +21,3 @@\n" ++
    " before\n" ++
    "-old\n" ++
    "+new\n" ++
    " after\n" ++
    "diff --git a/new.ts b/new.ts\n" ++
    "new file mode 100644\n" ++
    "--- /dev/null\n" ++
    "+++ b/new.ts\n" ++
    "@@ -0,0 +1 @@\n" ++
    "+fresh\n";

test "a tap on the head of a block of lines offers it only for changed files of the working folder" {
    for ([_]u16{ 27, 45, 120 }) |width| {
        var vx: vaxis.Vaxis = undefined;
        var app = try testApp(&vx, width, 24);
        defer vx.screen.deinit(std.testing.allocator);
        defer app.deinit();
        const arena = app.diff_arena.allocator();
        const parsed = try gitte.diff.parse(arena, test_patch);
        const second = parsed.files[0].lines[4];
        try std.testing.expectEqual(gitte.diff.Kind.hunk, second.kind);

        app.diff_view = .{
            .diff = parsed,
            .title = "uncommitted changes",
            .selectable = true,
            .left_out = &.{.{ .id = second.id, .path = "src/cart.ts" }},
        };
        app.draw();
        const view = &app.diff_view.?;
        const win = vx.window();
        _ = try findText(win, 1, "✓");
        _ = try findText(win, 5, "○");
        if (width >= 45) _ = try findText(win, 5, "left out");
        try std.testing.expectEqual(0, view.hunkAt(2, 1).?);
        try std.testing.expectEqual(4, view.hunkAt(2, 5).?);
        try std.testing.expectEqual(null, view.hunkAt(2, 2));
        try std.testing.expect(view.leftOut(4) and !view.leftOut(0));
        try std.testing.expectEqual(0, view.hunkNear().?);
        view.top = 6;
        try std.testing.expectEqual(4, view.hunkNear().?);

        view.selectFile(1);
        try std.testing.expect(!view.pickable());
        try std.testing.expectEqual(null, view.hunkNear());
        view.selectFile(0);
        view.selectable = false;
        app.draw();
        try std.testing.expectEqual(null, view.hunkAt(2, 1));
        try std.testing.expectError(error.MissingText, findTextQuiet(win, 1, "✓"));
    }
}

fn findTextQuiet(win: Window, row: u16, text: []const u8) !u16 {
    var col: u16 = 0;
    outer: while (col < win.width) : (col += 1) {
        var offset: u16 = 0;
        var it: std.unicode.Utf8Iterator = .{ .bytes = text, .i = 0 };
        while (it.nextCodepointSlice()) |glyph| {
            const cell = win.readCell(col + offset, row) orelse break :outer;
            if (!std.mem.eql(u8, cell.char.grapheme, glyph)) continue :outer;
            offset += cell.char.width;
        }
        return col;
    }
    return error.MissingText;
}

test "files with lines left out carry their own mark and conflicts offer both sides" {
    var vx: vaxis.Vaxis = undefined;
    var app = try testApp(&vx, 120, 24);
    defer vx.screen.deinit(std.testing.allocator);
    defer app.deinit();
    try withHistory(&app, .{ .changes = 2, .upstream = true });
    app.left_out = &.{.{ .id = 7, .path = "src/cart.ts" }};
    try std.testing.expect(app.partly("src/cart.ts"));
    try std.testing.expect(!app.partly("README.md"));

    app.details = .{ .author = "", .email = "", .date = "", .message = "", .files = &.{
        .{ .added = 1, .deleted = 0, .path = "src/cart.ts" },
        .{ .added = 1, .deleted = 1, .path = "README.md" },
    } };
    app.focus = .files;
    app.merge = .{ .active = true, .conflicts = &.{"src/cart.ts"} };
    app.file_selected = 0;
    var items = app.menuItems();
    try std.testing.expect(labelsOf(items, "keep my lines"));
    try std.testing.expect(labelsOf(items, "keep their lines"));
    try std.testing.expect(labelsOf(items, "history of this file"));
    for (items) |item| try std.testing.expect(!item.rule);
    app.file_selected = 1;
    items = app.menuItems();
    try std.testing.expect(!labelsOf(items, "keep my lines"));

    app.file_selected = 0;
    try app.perform(.keep_theirs);
    try std.testing.expectEqual(Input.Kind.keep_theirs, app.input.?.kind);
    try std.testing.expectEqualStrings("src/cart.ts", app.input.?.subject());
    try std.testing.expect(app.input.?.destructive());
}

test "a more list that got shorter while open does not break the way up" {
    var vx: vaxis.Vaxis = undefined;
    var app = try testApp(&vx, 120, 24);
    defer vx.screen.deinit(std.testing.allocator);
    defer app.deinit();
    try withHistory(&app, .{ .ahead = 2, .upstream = true });
    app.selected = 2;
    app.draw();
    const count = app.menuItems().len;
    app.menu = count + 20;
    try app.handleMenu(.{ .codepoint = Key.up }, count + 20);
    try std.testing.expect(app.menu.? < count);
    app.menu = count + 20;
    try app.handleMenu(.{ .codepoint = Key.down }, count + 20);
    try std.testing.expect(app.menu.? < count + 21);
}

test "every key the more list shows also works with the list closed" {
    var vx: vaxis.Vaxis = undefined;
    var app = try testApp(&vx, 120, 24);
    defer vx.screen.deinit(std.testing.allocator);
    defer app.deinit();
    try withHistory(&app, .{ .ahead = 2, .upstream = true });
    app.draw();

    app.selected = 0;
    try app.handleKey(.{ .codepoint = 'i', .text = "i" });
    try std.testing.expectEqual(Input.Kind.pick, app.input.?.kind);
    app.input = null;
    app.selected = 1;
    try app.handleKey(.{ .codepoint = 't', .text = "t" });
    try std.testing.expectEqual(Input.Kind.tag, app.input.?.kind);
    app.input = null;
    app.selected = 3;
    try app.handleKey(.{ .codepoint = 'b', .text = "b" });
    try std.testing.expectEqual(Input.Kind.go_back, app.input.?.kind);
    app.input = null;

    for (0..app.commits.len) |row| {
        app.selected = row;
        for (app.menuItems()) |item| {
            const shown = item.key orelse continue;
            try std.testing.expect(!std.mem.eql(u8, shown, "l") and !std.mem.eql(u8, shown, "h") and !std.mem.eql(u8, shown, "d"));
        }
    }
}

test "the more list speaks in whole words and offers a pull only when there is one" {
    var vx: vaxis.Vaxis = undefined;
    var app = try testApp(&vx, 120, 24);
    defer vx.screen.deinit(std.testing.allocator);
    defer app.deinit();
    try withHistory(&app, .{ .ahead = 2, .upstream = true });
    app.draw();

    app.selected = 0;
    var items = app.menuItems();
    try std.testing.expect(labelsOf(items, "switch to feature/search"));
    try std.testing.expect(labelsOf(items, "merge feature/search into main"));
    try std.testing.expect(labelsOf(items, "delete the branch feature/search"));
    try std.testing.expect(labelsOf(items, "new worktree from here"));
    try std.testing.expect(!labelsOf(items, "pull from the remote"));
    try std.testing.expect(items.len <= 12);

    app.selected = 3;
    try std.testing.expect(!labelsOf(app.menuItems(), "worktree"));

    try withHistory(&app, .{ .changes = 1, .behind = 2, .upstream = true });
    app.selected = 0;
    items = app.menuItems();
    try std.testing.expect(labelsOf(items, "pull from the remote"));
    try std.testing.expect(labelsOf(items, "set the changes aside"));
}

test "going back is offered only over commits that are not pushed, undoing only on the own branch" {
    var vx: vaxis.Vaxis = undefined;
    var app = try testApp(&vx, 120, 24);
    defer vx.screen.deinit(std.testing.allocator);
    defer app.deinit();
    try withHistory(&app, .{ .ahead = 1, .upstream = true });
    app.draw();

    var offered: usize = 0;
    var held_back: usize = 0;
    for (app.commits, 0..) |commit, row| {
        if (commit.kind != .commit or !app.isOwn(commit.hash)) continue;
        app.selected = row;
        if (labelsOf(app.menuItems(), "back to this commit")) offered += 1 else held_back += 1;
    }
    try std.testing.expectEqual(1, offered);
    try std.testing.expect(held_back >= 2);

    app.selected = 0;
    try std.testing.expect(!app.isOwn(app.commits[0].hash));
    try app.handleKey(.{ .codepoint = 'v', .text = "v" });
    try std.testing.expect(app.input == null);
}
