const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const gitte = @import("gitte");
const git = gitte.git;
const forge = gitte.forge;
const review = gitte.review;
const control = @import("control.zig");

pub const Command = enum { status, log, branches, diff, commit, push, pull, @"switch", merge, delete, discard, abort, stash, fetch, reload, select, revert, worktree, remote, review, request, pick, tag, reset, lost, blame, resolve };

const Options = struct {
    path: []const u8 = ".",
    json: bool = false,
    help: bool = false,
    message: ?[]const u8 = null,
    limit: u32 = 20,
    revision: ?[]const u8 = null,
    paths: []const []const u8 = &.{},
    create: bool = false,
    merge: bool = false,
    amend: bool = false,
    search: ?[]const u8 = null,
    paths_only: bool = false,
    title: ?[]const u8 = null,
    text: ?[]const u8 = null,
    target: ?[]const u8 = null,
    draft: bool = false,
    file: ?[]const u8 = null,
    lines: ?[]const u8 = null,
    mine: bool = false,
    theirs: bool = false,
};

const search_depth = 3000;

const global_options =
    \\  -C PATH        use the repository at PATH
    \\      --json     print the result as JSON
    \\  -h, --help     show this help
    \\
;

pub fn find(name: []const u8) ?Command {
    return std.meta.stringToEnum(Command, name);
}

fn help(command: Command) []const u8 {
    return switch (command) {
        .status =>
        \\Print the branch, its distance to the remote and the uncommitted changes.
        \\
        \\Examples:
        \\  gitte status
        \\  gitte status --json -C ~/work/shop
        \\
        \\Usage:
        \\  gitte status [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .log =>
        \\Print the newest commits of all branches, newest first.
        \\
        \\Examples:
        \\  gitte log
        \\  gitte log -n 50 --json
        \\  gitte log --search "tax" --json
        \\  gitte log --file src/cart.ts
        \\
        \\Usage:
        \\  gitte log [options]
        \\
        \\Options:
        \\  -n, --limit N      print at most N commits (default 20)
        \\      --file PATH    only commits that changed this file
        \\      --search TEXT  only commits with TEXT in the message, the author or a
        \\                     branch name, or whose id starts with TEXT; searches
        \\                     the newest 3000 commits and ignores case
        \\
        ++ global_options,
        .branches =>
        \\Print worktrees, local branches with their distance to the remote, and
        \\branches that exist only on a remote.
        \\
        \\Examples:
        \\  gitte branches
        \\  gitte branches --json
        \\
        \\Usage:
        \\  gitte branches [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .diff =>
        \\Print changes as a patch. Without REVISION these are the uncommitted
        \\changes, including new files. With --json the result lists the changed
        \\files with their added and deleted lines instead of the patch.
        \\
        \\Examples:
        \\  gitte diff
        \\  gitte diff HEAD~1
        \\  gitte diff main..feature --json
        \\  gitte diff cart.ts
        \\  gitte diff HEAD~1 src/tax README.md
        \\
        \\With PATH only the changes to these files are printed. PATH is a file
        \\or a folder, relative to the root of the repository, or just the end
        \\of a path such as the file name. Put -- before PATH when a file is
        \\named like a branch.
        \\
        \\Usage:
        \\  gitte diff [REVISION] [PATH...] [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .commit =>
        \\Commit all uncommitted changes, including new files. With PATH only
        \\those files are committed and the rest stays as it is. PATH is relative
        \\to the root of the repository, as gitte status prints it. Hooks and
        \\signing apply as in the shell. No editor is started.
        \\
        \\Examples:
        \\  gitte commit -m "fix: round totals to cents"
        \\  gitte commit -m "docs: add setup notes" README.md docs/setup.md
        \\  gitte commit -m "docs: describe the release" --json
        \\
        \\  gitte commit --amend -m "fix: round totals to full cents"
        \\
        \\Usage:
        \\  gitte commit -m MESSAGE [PATH...] [options]
        \\  gitte commit --amend [-m MESSAGE] [PATH...] [options]
        \\
        \\Options:
        \\  -m, --message MESSAGE  use MESSAGE as the commit message
        \\      --amend            add the changes to the last commit instead of making
        \\                         a new one, only while that commit is not pushed
        \\
        ++ global_options,
        .push =>
        \\Push the current branch. The first push creates the branch on the remote
        \\Git is set to push to, else on the only remote, else on origin. Nothing
        \\on the remote is ever overwritten.
        \\
        \\Examples:
        \\  gitte push
        \\  gitte push --json
        \\
        \\Usage:
        \\  gitte push [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .reload =>
        \\Tell every gitte that is open for this repository to load its data again.
        \\commit, push and pull do this on their own.
        \\
        \\Examples:
        \\  gitte reload
        \\  gitte reload --json
        \\
        \\Usage:
        \\  gitte reload [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .select =>
        \\Tell every gitte that is open for this repository to select a commit, so
        \\that the person looking at it sees what you mean.
        \\
        \\Examples:
        \\  gitte select HEAD~2
        \\  gitte select feature/search --json
        \\
        \\Usage:
        \\  gitte select REVISION [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .pull =>
        \\Pull the current branch. Without --merge this only succeeds when the
        \\branch can move forward without a merge, otherwise nothing changes.
        \\With --merge both sides are merged. When the merge stops at conflicts,
        \\gitte status lists them: fix the files and run gitte commit, or run
        \\gitte abort.
        \\
        \\Examples:
        \\  gitte pull
        \\  gitte pull --merge --json
        \\
        \\Usage:
        \\  gitte pull [options]
        \\
        \\Options:
        \\      --merge    merge when both sides have new commits
        \\
        ++ global_options,
        .@"switch" =>
        \\Switch to a branch. A branch that exists only on a remote is created
        \\locally and follows the remote one. With --create a new branch starts
        \\at START, or at the current commit. Uncommitted changes come along
        \\unless they would be overwritten.
        \\
        \\Examples:
        \\  gitte switch main
        \\  gitte switch origin/feature/search
        \\  gitte switch -c fix/rounding
        \\  gitte switch -c hotfix/tax v0.2.1
        \\
        \\Usage:
        \\  gitte switch BRANCH [options]
        \\  gitte switch -c BRANCH [START] [options]
        \\
        \\Options:
        \\  -c, --create   create BRANCH and switch to it
        \\
        ++ global_options,
        .merge =>
        \\Merge a branch into the current one. When the merge stops at conflicts,
        \\gitte status lists them: fix the files and run gitte commit, or run
        \\gitte abort.
        \\
        \\Examples:
        \\  gitte merge feature/search
        \\  gitte merge origin/main --json
        \\
        \\Usage:
        \\  gitte merge BRANCH [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .delete =>
        \\Delete a local branch. This fails when the branch has commits that are
        \\on no other branch, so nothing is lost. The remote branch stays.
        \\
        \\Examples:
        \\  gitte delete fix/rounding
        \\
        \\Usage:
        \\  gitte delete BRANCH [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .stash =>
        \\Set all uncommitted changes aside, including new files, or bring a
        \\stash back. list prints every stash with its index, hash and name.
        \\INDEX counts from 0, the newest stash, in the order of that list; the
        \\graph orders stashes by their commit instead. A hash of at least seven
        \\characters names a stash as well and stays valid when the list
        \\changes. apply removes the stash once it is back.
        \\
        \\Examples:
        \\  gitte stash
        \\  gitte stash -m "half-done search"
        \\  gitte stash list
        \\  gitte stash apply
        \\  gitte stash drop 4f1c2ab
        \\
        \\Usage:
        \\  gitte stash [-m NAME] [options]
        \\  gitte stash list [options]
        \\  gitte stash apply [INDEX|HASH] [options]
        \\  gitte stash drop INDEX|HASH [options]
        \\
        \\Options:
        \\  -m, --message NAME  name the stash
        \\
        ++ global_options,
        .remote =>
        \\Print the state of the pipeline for the newest commit of the current
        \\branch and its open merge or pull request. gitte asks the HTTP API of
        \\GitLab or GitHub on the host of the remote. It signs in with the login
        \\git has stored for that host, or with GITHUB_TOKEN or GITLAB_TOKEN. A
        \\host other than github.com counts as GitLab; set
        \\`git config gitte.forge github` for GitHub Enterprise, or `none` to
        \\turn this off.
        \\
        \\Examples:
        \\  gitte remote
        \\  gitte remote --json
        \\
        \\Usage:
        \\  gitte remote [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .request =>
        \\Open a merge request on GitLab or a pull request on GitHub for the
        \\current branch. The branch must be pushed. When the branch already has
        \\an open request, that one is printed and nothing is created. gitte
        \\signs in the same way as gitte remote; the login must be allowed to
        \\write.
        \\
        \\Examples:
        \\  gitte request
        \\  gitte request --title "Round totals to cents" --draft --json
        \\  gitte request --target release --text "Closes the rounding issue."
        \\
        \\Usage:
        \\  gitte request [options]
        \\
        \\Options:
        \\      --title TEXT     title (default: the subject of the newest commit)
        \\      --text TEXT      description
        \\      --target BRANCH  branch to merge into (default: the main branch of
        \\                       the remote)
        \\      --draft          mark the request as a draft
        \\
        ++ global_options,
        .review =>
        \\Print the comments a person left on lines of a diff in gitte, each with
        \\its file, line number and the line itself. side is "new" for a line of
        \\the new version and "old" for a removed line. revision is empty for the
        \\uncommitted changes. Every comment has an id. clear with ids removes
        \\only those comments, so that one written or changed in the meantime
        \\stays; clear without ids removes all of them.
        \\
        \\Examples:
        \\  gitte review
        \\  gitte review --json
        \\  gitte review clear 3f9a1c0b72de 0a41d2c9e7b3
        \\  gitte review clear
        \\
        \\Usage:
        \\  gitte review [options]
        \\  gitte review clear [ID...] [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .revert =>
        \\Undo one commit with a new commit that takes its changes back. Nothing
        \\is removed from the history, so this is safe for pushed commits. If
        \\later commits changed the same lines, nothing happens and the command
        \\fails. A merge commit cannot be undone this way.
        \\
        \\Examples:
        \\  gitte revert 1a2b3c4
        \\  gitte revert HEAD --json
        \\
        \\Usage:
        \\  gitte revert REVISION [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .pick =>
        \\Copy one commit of another branch onto the current branch, as a new
        \\commit with the same message. If it does not fit without conflicts,
        \\nothing is changed and the command fails. A merge commit cannot be
        \\copied this way.
        \\
        \\Examples:
        \\  gitte pick 1a2b3c4
        \\  gitte pick feature/search --json
        \\
        \\Usage:
        \\  gitte pick REVISION [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .tag =>
        \\List the tags, or give a commit a name such as a version. A new tag
        \\exists only here until it is pushed. delete removes the tag here, not
        \\on the remote.
        \\
        \\Examples:
        \\  gitte tag
        \\  gitte tag v1.2.0
        \\  gitte tag v1.2.0 1a2b3c4 -m "Release 1.2.0"
        \\  gitte tag push v1.2.0
        \\  gitte tag delete v1.2.0
        \\
        \\Usage:
        \\  gitte tag [options]
        \\  gitte tag NAME [REVISION] [options]
        \\  gitte tag push NAME [options]
        \\  gitte tag delete NAME [options]
        \\
        \\Options:
        \\  -m, --message TEXT  store a message with the tag
        \\
        ++ global_options,
        .reset =>
        \\Move the current branch back to an earlier commit of its own history.
        \\Uncommitted changes stay; if they would be lost, nothing happens. It
        \\refuses when one of the commits after REVISION is already pushed, use
        \\gitte revert for those. The commits that are left behind are listed
        \\by gitte lost.
        \\
        \\Examples:
        \\  gitte reset 1a2b3c4
        \\  gitte reset HEAD~1 --json
        \\
        \\Usage:
        \\  gitte reset REVISION [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .lost =>
        \\List commits the current folder was on lately that no branch or tag
        \\contains any more, for example after gitte reset or a deleted branch.
        \\Bring one back with gitte switch -c NAME HASH.
        \\
        \\Examples:
        \\  gitte lost
        \\  gitte lost --json
        \\
        \\Usage:
        \\  gitte lost [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .blame =>
        \\Print for every line of a file the commit that changed it last. At
        \\most 2000 lines are printed, choose a range for longer files.
        \\
        \\Examples:
        \\  gitte blame src/cart.ts
        \\  gitte blame src/cart.ts -L 40,60 --json
        \\  gitte blame src/cart.ts --at v1.2.0
        \\
        \\Usage:
        \\  gitte blame FILE [options]
        \\
        \\Options:
        \\  -L, --lines FIRST[,LAST]  only these lines, counted from 1
        \\      --at REVISION         the file as it was in that commit
        \\
        ++ global_options,
        .resolve =>
        \\Settle the conflicts of files after a merge stopped. Where both sides
        \\changed the same lines, the chosen side is kept; everything else the
        \\merge brought stays. --mine is the branch you are on, --theirs is what
        \\comes in. Commit afterwards to complete the merge.
        \\
        \\Examples:
        \\  gitte resolve src/cart.ts --mine
        \\  gitte resolve src/cart.ts src/tax.ts --theirs --json
        \\
        \\Usage:
        \\  gitte resolve FILE... --mine|--theirs [options]
        \\
        \\Options:
        \\      --mine     keep the lines of the current branch
        \\      --theirs   keep the lines that come in
        \\
        ++ global_options,
        .worktree =>
        \\Open a branch in a second folder, or remove such a folder. Without PATH
        \\the folder is created next to the repository and named after it and
        \\the branch. A branch that does not exist yet is created from the current
        \\commit. remove takes the folder or its branch, keeps the branch, and
        \\refuses while the folder has uncommitted changes.
        \\
        \\Examples:
        \\  gitte worktree add feature/search
        \\  gitte worktree add fix/login ../shop-login --json
        \\  gitte worktree remove feature/search
        \\
        \\Usage:
        \\  gitte worktree add BRANCH [PATH] [options]
        \\  gitte worktree remove PATH|BRANCH [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .fetch =>
        \\Ask every remote for new commits and branches. Nothing in your branches
        \\or files changes; status and branches show the new distance afterwards.
        \\
        \\Examples:
        \\  gitte fetch
        \\
        \\Usage:
        \\  gitte fetch [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .discard =>
        \\Throw away the uncommitted changes of the named files. A changed or
        \\deleted file goes back to the last commit, a new file is deleted.
        \\This cannot be undone. PATH is relative to the root of the repository,
        \\as gitte status prints it.
        \\
        \\Examples:
        \\  gitte discard src/cart.ts
        \\  gitte discard notes/todo.md src/tax/ch.ts --json
        \\
        \\Usage:
        \\  gitte discard PATH... [options]
        \\
        \\Options:
        \\
        ++ global_options,
        .abort =>
        \\Abort a merge that stopped at conflicts. The branch goes back to where
        \\it was before the pull.
        \\
        \\Examples:
        \\  gitte abort
        \\  gitte abort --json
        \\
        \\Usage:
        \\  gitte abort [options]
        \\
        \\Options:
        \\
        ++ global_options,
    };
}

const Context = struct {
    arena: Allocator,
    io: Io,
    options: Options,
    repo: git.Repo,

    fn fail(self: Context, comptime fmt: []const u8, args: anytype) noreturn {
        const text = std.fmt.allocPrint(self.arena, fmt, args) catch "out of memory";
        failWith(self.arena, self.io, self.options.json, text);
    }

    fn emit(self: Context, result: anytype, text: []const u8) !void {
        if (!self.options.json) return print(self.io, try gitte.text.clean(self.arena, text, .block));
        const json = try std.json.Stringify.valueAlloc(self.arena, result, .{ .whitespace = .indent_2 });
        try print(self.io, try gitte.text.clean(self.arena, json, .block));
        try print(self.io, "\n");
    }

    fn tell(self: Context, command: control.Command) usize {
        const git_dir = self.repo.gitDir(self.arena) catch return 0;
        const dir = control.directory(self.arena, git_dir) catch return 0;
        return control.send(self.arena, self.io, dir, command) catch 0;
    }

    fn current(self: Context) !git.Worktree {
        return self.repo.currentWorktree(self.arena) catch |err| switch (err) {
            error.GitFailed => self.fail("{s} is not a worktree of this repository", .{self.repo.root}),
            else => |e| return e,
        };
    }
};

fn failWith(arena: Allocator, io: Io, json: bool, text: []const u8) noreturn {
    if (json) {
        const body = std.json.Stringify.valueAlloc(arena, .{ .ok = false, .@"error" = text }, .{ .whitespace = .indent_2 }) catch "";
        print(io, gitte.text.clean(arena, body, .block) catch "") catch {};
        print(io, "\n") catch {};
    } else {
        std.debug.print("gitte: {s}\n", .{gitte.text.clean(arena, text, .block) catch "the message cannot be shown"});
    }
    std.process.exit(1);
}

pub fn run(init: std.process.Init, command: Command, args: []const [:0]const u8) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const options = parse(arena, io, command, args);
    if (options.help) return print(io, help(command));

    try init.environ_map.put("GIT_TERMINAL_PROMPT", "0");
    var repo = git.Repo.open(arena, io, init.environ_map, options.path) catch |err| switch (err) {
        error.NotARepository => failWith(arena, io, options.json, try std.fmt.allocPrint(
            arena,
            "{s} is not inside a Git repository",
            .{options.path},
        )),
        error.NoSuchFolder => failWith(arena, io, options.json, try std.fmt.allocPrint(arena, "{s} does not exist", .{options.path})),
        error.GitMissing => failWith(arena, io, options.json, "git is not installed or not on the PATH"),
        else => |e| return e,
    };
    repo.env = init.environ_map;

    const context: Context = .{ .arena = arena, .io = io, .options = options, .repo = repo };
    switch (command) {
        .status => try status(context),
        .log => try log(context),
        .branches => try branches(context),
        .diff => try diff(context),
        .commit => try commit(context),
        .push => try push(context),
        .pull => try pull(context),
        .@"switch" => try switchBranch(context),
        .merge => try mergeBranch(context),
        .delete => try deleteBranch(context),
        .stash => try stash(context),
        .fetch => try fetch(context),
        .discard => try discard(context),
        .abort => try abort(context),
        .reload => try reload(context),
        .select => try select(context),
        .remote => try remote(context),
        .review => try reviewCommand(context),
        .request => try requestCommand(context),
        .revert => try revert(context),
        .pick => try pick(context),
        .tag => try tagCommand(context),
        .reset => try reset(context),
        .lost => try lost(context),
        .blame => try blame(context),
        .resolve => try resolve(context),
        .worktree => try worktreeCommand(context),
    }
}

fn parse(arena: Allocator, io: Io, command: Command, args: []const [:0]const u8) Options {
    var options: Options = .{};
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--json")) options.json = true;
    }
    var paths: std.ArrayList([]const u8) = .empty;
    var index: usize = 0;
    while (index < args.len) : (index += 1) {
        const arg: []const u8 = args[index];
        if (std.mem.eql(u8, arg, "--json")) continue;
        if (options.paths_only) {
            paths.append(arena, arg) catch failWith(arena, io, options.json, "out of memory");
        } else if (command == .diff and std.mem.eql(u8, arg, "--")) {
            options.paths_only = true;
        } else if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            options.help = true;
        } else if (std.mem.eql(u8, arg, "-C")) {
            options.path = value(arena, io, options.json, args, &index);
        } else if (command == .commit and std.mem.eql(u8, arg, "--amend")) {
            options.amend = true;
        } else if ((command == .commit or command == .stash or command == .tag) and (std.mem.eql(u8, arg, "-m") or std.mem.eql(u8, arg, "--message"))) {
            options.message = value(arena, io, options.json, args, &index);
        } else if (command == .log and (std.mem.eql(u8, arg, "-n") or std.mem.eql(u8, arg, "--limit"))) {
            const text = value(arena, io, options.json, args, &index);
            options.limit = std.fmt.parseInt(u32, text, 10) catch
                failWith(arena, io, options.json, "--limit needs a number");
        } else if (command == .log and std.mem.eql(u8, arg, "--file")) {
            options.file = value(arena, io, options.json, args, &index);
        } else if (command == .blame and (std.mem.eql(u8, arg, "-L") or std.mem.eql(u8, arg, "--lines"))) {
            options.lines = value(arena, io, options.json, args, &index);
        } else if (command == .blame and std.mem.eql(u8, arg, "--at")) {
            options.revision = value(arena, io, options.json, args, &index);
        } else if (command == .resolve and std.mem.eql(u8, arg, "--mine")) {
            options.mine = true;
        } else if (command == .resolve and std.mem.eql(u8, arg, "--theirs")) {
            options.theirs = true;
        } else if (command == .log and std.mem.eql(u8, arg, "--search")) {
            options.search = value(arena, io, options.json, args, &index);
        } else if (command == .request and std.mem.eql(u8, arg, "--title")) {
            options.title = value(arena, io, options.json, args, &index);
        } else if (command == .request and std.mem.eql(u8, arg, "--text")) {
            options.text = value(arena, io, options.json, args, &index);
        } else if (command == .request and std.mem.eql(u8, arg, "--target")) {
            options.target = value(arena, io, options.json, args, &index);
        } else if (command == .request and std.mem.eql(u8, arg, "--draft")) {
            options.draft = true;
        } else if (command == .pull and std.mem.eql(u8, arg, "--merge")) {
            options.merge = true;
        } else if (command == .@"switch" and (std.mem.eql(u8, arg, "-c") or std.mem.eql(u8, arg, "--create"))) {
            options.create = true;
        } else if (takesNames(command) and arg.len > 0 and arg[0] != '-') {
            paths.append(arena, arg) catch failWith(arena, io, options.json, "out of memory");
        } else if ((command == .select or command == .revert or command == .pick or command == .reset) and options.revision == null and arg.len > 0 and arg[0] != '-') {
            options.revision = arg;
        } else {
            const text = std.fmt.allocPrint(arena, "unexpected argument {s}, see gitte {s} --help", .{
                arg, @tagName(command),
            }) catch "unexpected argument";
            failWith(arena, io, options.json, text);
        }
    }
    options.paths = paths.items;
    return options;
}

fn takesNames(command: Command) bool {
    return switch (command) {
        .commit, .discard, .@"switch", .merge, .delete, .stash, .worktree, .review, .diff, .tag, .blame, .resolve => true,
        else => false,
    };
}

fn value(arena: Allocator, io: Io, json: bool, args: []const [:0]const u8, index: *usize) []const u8 {
    const name = args[index.*];
    index.* += 1;
    if (index.* >= args.len) {
        const text = std.fmt.allocPrint(arena, "{s} needs a value", .{name}) catch "an option needs a value";
        failWith(arena, io, json, text);
    }
    return args[index.*];
}

fn status(context: Context) !void {
    const arena = context.arena;
    const seen = context.repo.overview(arena) catch |err| switch (err) {
        error.GitFailed => context.fail("{s} is not a worktree of this repository", .{context.repo.root}),
        else => |e| return e,
    };
    const worktree = seen.worktree;
    const changes = seen.changes;
    const stashes = seen.stashes;
    const merge = seen.merge;

    var text: std.ArrayList(u8) = .empty;
    try text.print(arena, "branch   {s}\n", .{worktree.branch orelse "none, detached"});
    if (worktree.status.upstream) {
        try text.print(arena, "remote   {d} ahead, {d} behind\n", .{ worktree.status.ahead, worktree.status.behind });
    } else {
        try text.appendSlice(arena, "remote   no remote branch yet\n");
    }
    if (merge.active) try text.print(arena, "merge    in progress, conflicts left: {d}\n", .{merge.conflicts.len});
    for (merge.conflicts) |path| try text.print(arena, "  conflict  {s}\n", .{path});
    if (stashes.len > 0) try text.print(arena, "stashes  {d}\n", .{stashes.len});
    for (stashes, 0..) |entry, index| try text.print(arena, "  {d}  {s}  {s}\n", .{ index, entry.short(), entry.subject });
    try text.print(arena, "changes  {d}\n", .{changes.files.len});
    for (changes.files) |file| try appendFile(arena, &text, file.added, file.deleted, file.path);

    try context.emit(.{
        .repository = context.repo.root,
        .branch = worktree.branch,
        .head = worktree.head,
        .upstream = worktree.status.upstream,
        .ahead = worktree.status.ahead,
        .behind = worktree.status.behind,
        .stashes = stashes.len,
        .merging = merge.active,
        .conflicts = merge.conflicts,
        .changes = changes.files,
    }, text.items);
}

fn appendFile(arena: Allocator, text: *std.ArrayList(u8), added: ?u32, deleted: ?u32, path: []const u8) !void {
    if (added) |count| {
        try text.print(arena, "  +{d} -{d}  {s}\n", .{ count, deleted orelse 0, path });
    } else {
        try text.print(arena, "  binary  {s}\n", .{path});
    }
}

fn log(context: Context) !void {
    const arena = context.arena;
    const commits = if (context.options.file) |path|
        try fileLog(context, path)
    else if (context.options.search) |query|
        try search(context, query)
    else
        try context.repo.log(arena, context.options.limit);

    var text: std.ArrayList(u8) = .empty;
    for (commits) |entry| {
        try text.print(arena, "{s}  {s}  {s}  {s}", .{ entry.short(), entry.date, entry.author, entry.subject });
        for (entry.refs, 0..) |ref, index| {
            try text.appendSlice(arena, if (index == 0) "  (" else ", ");
            try text.appendSlice(arena, ref.name);
            if (index + 1 == entry.refs.len) try text.append(arena, ')');
        }
        try text.append(arena, '\n');
    }
    try context.emit(.{ .commits = commits }, text.items);
}

fn fileLog(context: Context, path: []const u8) ![]git.Commit {
    const arena = context.arena;
    if (context.options.search == null) return context.repo.logOfFile(arena, path, context.options.limit);
    const history = try context.repo.touching(arena, path, search_depth);
    const hashes = history.hashes;
    var found: std.ArrayList(git.Commit) = .empty;
    for (history.commits) |entry| {
        if (found.items.len >= context.options.limit) break;
        const touched = for (hashes) |hash| {
            if (std.mem.eql(u8, hash, entry.hash)) break true;
        } else false;
        if (!touched) continue;
        if (context.options.search) |query| {
            if (!git.matches(entry, query)) continue;
        }
        try found.append(arena, entry);
    }
    return found.items;
}

fn pick(context: Context) !void {
    const arena = context.arena;
    const revision = context.options.revision orelse context.fail("pick needs a commit, see gitte log", .{});
    const hash = try context.repo.resolve(arena, revision) orelse context.fail("{s} is not a commit in this repository", .{revision});
    const outcome = try context.repo.pick(arena, hash);
    _ = context.tell(.reload);
    if (!outcome.ok) context.fail("{s}", .{outcome.text});
    const current = try context.current();
    const text = try std.fmt.allocPrint(arena, "copied {s} here as the new commit {s}\n", .{
        hash[0..@min(hash.len, 7)],
        current.head[0..@min(current.head.len, 7)],
    });
    try context.emit(.{ .ok = true, .picked = hash, .head = current.head }, text);
}

fn reset(context: Context) !void {
    const arena = context.arena;
    const revision = context.options.revision orelse context.fail("reset needs a commit, see gitte log", .{});
    const hash = try context.repo.resolve(arena, revision) orelse context.fail("{s} is not a commit in this repository", .{revision});
    const before = try context.current();
    const outcome = try context.repo.moveBack(arena, hash);
    _ = context.tell(.reload);
    if (!outcome.ok) context.fail("{s}", .{outcome.text});
    const text = try std.fmt.allocPrint(arena, "went back to {s}, the commits after it are listed by gitte lost (was {s})\n", .{
        hash[0..@min(hash.len, 7)],
        before.head[0..@min(before.head.len, 7)],
    });
    try context.emit(.{ .ok = true, .head = hash, .was = before.head }, text);
}

fn lost(context: Context) !void {
    const arena = context.arena;
    const list = try context.repo.lost(arena, 50);
    var lines: std.ArrayList(u8) = .empty;
    for (list) |entry| {
        try lines.print(arena, "{s}  {s}  {s}\n", .{ entry.hash[0..@min(entry.hash.len, 7)], entry.age, entry.subject });
    }
    try context.emit(.{ .commits = list }, if (list.len == 0) "nothing is lost\n" else lines.items);
}

fn tagCommand(context: Context) !void {
    const arena = context.arena;
    const words = context.options.paths;
    if (words.len == 0) {
        const list = try context.repo.tags(arena);
        var lines: std.ArrayList(u8) = .empty;
        for (list) |entry| try lines.print(arena, "{s}  {s}\n", .{ entry.hash[0..@min(entry.hash.len, 7)], entry.name });
        return context.emit(.{ .tags = list }, if (list.len == 0) "no tags\n" else lines.items);
    }
    const removes = std.mem.eql(u8, words[0], "delete");
    const pushes = std.mem.eql(u8, words[0], "push");
    if (removes or pushes) {
        if (words.len != 2) context.fail("{s} needs the name of one tag, see gitte tag", .{words[0]});
        const outcome = if (removes) try context.repo.deleteTag(arena, words[1]) else try context.repo.pushTag(arena, words[1]);
        _ = context.tell(.reload);
        if (!outcome.ok) context.fail("{s}", .{outcome.text});
        const text = try std.fmt.allocPrint(arena, "{s} the tag {s}\n", .{ if (removes) "deleted" else "pushed", words[1] });
        if (removes) return context.emit(.{ .ok = true, .deleted = words[1] }, text);
        return context.emit(.{ .ok = true, .pushed = words[1] }, text);
    }
    if (words.len > 2) context.fail("tag takes a name and at most one commit", .{});
    const outcome = try context.repo.createTag(arena, words[0], if (words.len == 2) words[1] else null, context.options.message);
    _ = context.tell(.reload);
    if (!outcome.ok) context.fail("{s}", .{outcome.text});
    const hash = try context.repo.resolve(arena, try std.fmt.allocPrint(arena, "refs/tags/{s}", .{words[0]})) orelse "";
    const text = try std.fmt.allocPrint(arena, "tagged {s} as {s}, push it with gitte tag push {s}\n", .{
        hash[0..@min(hash.len, 7)], words[0], words[0],
    });
    try context.emit(.{ .ok = true, .tag = words[0], .hash = hash }, text);
}

const blame_lines = 2000;

fn blame(context: Context) !void {
    const arena = context.arena;
    const words = context.options.paths;
    if (words.len != 1) context.fail("blame needs one file, see gitte blame --help", .{});
    var first: u32 = 1;
    var last: u32 = 0;
    if (context.options.lines) |range| {
        var parts = std.mem.splitScalar(u8, range, ',');
        first = std.fmt.parseInt(u32, parts.next() orelse "", 10) catch context.fail("--lines needs FIRST or FIRST,LAST", .{});
        last = if (parts.next()) |end| std.fmt.parseInt(u32, end, 10) catch context.fail("--lines needs FIRST or FIRST,LAST", .{}) else first;
        if (first == 0 or last < first) context.fail("--lines needs FIRST or FIRST,LAST, counted from 1", .{});
    } else {
        last = try context.repo.lineCountAt(arena, context.options.revision, words[0]);
        if (last == 0) context.fail("{s} is not a file with lines here", .{words[0]});
    }
    if (last - first >= blame_lines) last = first + blame_lines - 1;
    const list = try context.repo.blame(arena, context.options.revision, words[0], first, last);
    if (list.len == 0) context.fail("{s} has no such lines", .{words[0]});

    const Row = struct { line: u32, hash: ?[]const u8, author: []const u8, date: []const u8, subject: []const u8 };
    const rows = try arena.alloc(Row, list.len);
    var lines: std.ArrayList(u8) = .empty;
    for (list, rows) |entry, *row| {
        const committed = entry.committed();
        row.* = .{
            .line = entry.line,
            .hash = if (committed) entry.hash else null,
            .author = if (committed) entry.author else "",
            .date = if (committed) try arena.dupe(u8, &git.dayOf(entry.time)) else "",
            .subject = if (committed) entry.subject else "not committed yet",
        };
        try lines.print(arena, "{d: >5}  {s}  {s}  {s}  {s}\n", .{
            row.line, if (committed) entry.hash[0..7] else "       ", row.date, row.author, row.subject,
        });
    }
    try context.emit(.{ .file = words[0], .lines = rows }, lines.items);
}

fn resolve(context: Context) !void {
    const arena = context.arena;
    const paths = context.options.paths;
    if (context.options.mine == context.options.theirs) context.fail("resolve needs --mine or --theirs", .{});
    if (paths.len == 0) context.fail("resolve needs at least one file, see gitte status", .{});
    const side: gitte.conflict.Side = if (context.options.mine) .mine else .theirs;
    var removed: std.ArrayList([]const u8) = .empty;
    for (paths) |path| {
        const outcome = try context.repo.resolveConflict(arena, path, side);
        if (!outcome.ok) {
            _ = context.tell(.reload);
            context.fail("{s}: {s}", .{ path, outcome.text });
        }
        if (std.mem.eql(u8, outcome.text, git.removed_file)) try removed.append(arena, path);
    }
    _ = context.tell(.reload);
    const left = (try context.repo.mergeState(arena)).conflicts;
    const text = try std.fmt.allocPrint(arena, "settled for {s} side: {s}\n{s}{s}{s}{d} {s} still in conflict\n", .{
        if (side == .mine) "my" else "their",
        try std.mem.join(arena, ", ", paths),
        if (removed.items.len > 0) "removed, because that side deleted it: " else "",
        try std.mem.join(arena, ", ", removed.items),
        if (removed.items.len > 0) "\n" else "",
        left.len,
        if (left.len == 1) "file is" else "files are",
    });
    try context.emit(.{ .ok = true, .resolved = paths, .removed = removed.items, .side = @tagName(side), .conflicts = left }, text);
}

fn search(context: Context, query: []const u8) ![]git.Commit {
    return context.repo.search(context.arena, query, search_depth, context.options.limit);
}

fn reviewCommand(context: Context) !void {
    const arena = context.arena;
    const words = context.options.paths;
    const git_dir = try context.repo.gitDir(arena);
    const clearing = words.len >= 1 and std.mem.eql(u8, words[0], "clear");
    const comments = review.load(arena, context.io, git_dir) catch |err| switch (err) {
        error.OutOfMemory => return err,
        error.Unreadable => if (clearing) &.{} else context.fail("the comments could not be read, the file is damaged or too large: {s}", .{try review.path(arena, git_dir)}),
    };
    if (clearing) {
        const kept: []const review.Comment = if (words.len == 1) &.{} else try review.without(arena, comments, words[1..]);
        review.save(arena, context.io, git_dir, kept) catch context.fail("the comments could not be removed", .{});
        const cleared = comments.len - kept.len;
        const text = try std.fmt.allocPrint(arena, "cleared {d} {s}, {d} left\n", .{ cleared, if (cleared == 1) "comment" else "comments", kept.len });
        return context.emit(.{ .ok = true, .cleared = cleared, .left = kept.len }, text);
    }
    if (words.len != 0) context.fail("see gitte review --help", .{});
    const Listed = struct { id: []const u8, revision: []const u8, file: []const u8, line: u32, side: review.Side, code: []const u8, text: []const u8 };
    const listed = try arena.alloc(Listed, comments.len);
    for (comments, listed) |comment, *entry| {
        entry.* = .{
            .id = try arena.dupe(u8, &review.id(comment)),
            .revision = comment.revision,
            .file = comment.file,
            .line = comment.line,
            .side = comment.side,
            .code = comment.code,
            .text = comment.text,
        };
    }
    try context.emit(.{ .comments = listed }, if (comments.len == 0) "no comments\n" else try review.describeWith(arena, comments, true));
}

fn remote(context: Context) !void {
    const arena = context.arena;
    const current = try context.current();
    const branch = current.branch orelse context.fail("no branch is checked out", .{});
    const url = try context.repo.remoteUrl(arena, branch) orelse context.fail("this repository has no remote", .{});
    const forced = forgeSetting(try context.repo.setting(arena, "gitte.forge")) catch context.fail("the remote status is turned off with gitte.forge", .{});
    const found = forge.load(arena, context.io, .{
        .root = context.repo.root,
        .env = context.repo.env,
        .remote_url = url,
        .forced = forced,
        .branch = try context.repo.remoteBranch(arena, branch),
        .head = if (current.status.upstream and current.status.ahead == 0) current.head else "",
    }) catch |err| switch (err) {
        error.NoRemote => context.fail("the remote is not on GitLab or GitHub over HTTPS or SSH", .{}),
        error.NotReachable => context.fail("the host of the remote did not answer", .{}),
        error.NoLogin => context.fail("the host asks for a login and git has none stored for it over HTTPS; set GITLAB_TOKEN or GITHUB_TOKEN, see gitte remote --help", .{}),
        error.LoginRefused => context.fail("the host did not accept the login git has stored for it; it needs a token that may read the API", .{}),
        error.NotFound => context.fail("the host does not know this project, or the stored login may not read it", .{}),
        else => |e| return e,
    };

    var text: std.ArrayList(u8) = .empty;
    try text.print(arena, "branch    {s}\n", .{branch});
    if (found.pipeline != .none) {
        try text.print(arena, "pipeline  {s}\n", .{found.pipelineText()});
    } else if (current.status.ahead > 0 or !current.status.upstream) {
        try text.appendSlice(arena, "pipeline  none yet, the newest commit is not pushed\n");
    } else {
        try text.appendSlice(arena, "pipeline  none\n");
    }
    if (found.request) |request| {
        try text.print(arena, "request   {s}{d} {s}{s}\n          {s}\n", .{
            found.sign(), request.number, request.title, if (request.draft) " (draft)" else "", request.url,
        });
    } else {
        try text.print(arena, "request   no open {s}\n", .{found.requestName()});
    }
    try context.emit(.{
        .branch = branch,
        .host = found.host,
        .kind = found.kind,
        .pipeline = if (found.pipeline == .none) null else @as(?forge.Pipeline, found.pipeline),
        .request = found.request,
    }, text.items);
}

fn requestCommand(context: Context) !void {
    const arena = context.arena;
    const current = try context.current();
    const branch = current.branch orelse context.fail("no branch is checked out", .{});
    const url = try context.repo.remoteUrl(arena, branch) orelse context.fail("this repository has no remote", .{});
    const forced = forgeSetting(try context.repo.setting(arena, "gitte.forge")) catch context.fail("the remote status is turned off with gitte.forge", .{});
    if (!current.status.upstream or current.status.ahead > 0) context.fail("push the branch first, the remote does not have its newest commit", .{});
    const target = context.options.target orelse
        try context.repo.mainBranch(arena, try context.repo.remoteName(arena, branch)) orelse
        context.fail("the main branch of the remote is not known, name one with --target", .{});
    const source = try context.repo.remoteBranch(arena, branch);
    if (std.mem.eql(u8, target, source)) context.fail("{s} is the branch the request would merge into, switch to another branch or name one with --target", .{source});
    const title = std.mem.trim(u8, context.options.title orelse try context.repo.lastSubject(arena), " \t\r\n");
    if (title.len == 0) context.fail("the request needs a title, pass one with --title", .{});

    const made = forge.create(arena, context.io, .{
        .root = context.repo.root,
        .env = context.repo.env,
        .remote_url = url,
        .forced = forced,
        .source = source,
        .target = target,
        .title = title,
        .text = context.options.text orelse "",
        .draft = context.options.draft,
    }) catch |err| switch (err) {
        error.NoRemote => context.fail("the remote is not on GitLab or GitHub over HTTPS or SSH", .{}),
        error.NotReachable => context.fail("the host of the remote did not answer", .{}),
        error.NoLogin => context.fail("git has no login stored for the host over HTTPS; set GITLAB_TOKEN or GITHUB_TOKEN, see gitte remote --help", .{}),
        error.LoginRefused => context.fail("the host did not accept the login; it needs a token that may write to the project", .{}),
        error.NotFound => context.fail("the host does not know this project, or the login may not write to it", .{}),
        else => |e| return e,
    };
    const found = made.request orelse context.fail("the host refused the {s}: {s}", .{
        made.requestName(), if (made.problem.len > 0) made.problem else "it gave no reason",
    });
    const text = try std.fmt.allocPrint(arena, "{s} {s} {s}{d} {s}{s}\n{s}\n", .{
        if (made.created) "created" else "already open:", made.requestName(), made.sign(), found.number, found.title, if (found.draft) " (draft)" else "", found.url,
    });
    try context.emit(.{
        .ok = true,
        .created = made.created,
        .branch = branch,
        .target = target,
        .host = made.host,
        .kind = made.kind,
        .request = found,
    }, text);
}

pub fn forgeSetting(value_text: ?[]const u8) error{Off}!?forge.Kind {
    const text = value_text orelse return null;
    if (std.ascii.eqlIgnoreCase(text, "none") or std.ascii.eqlIgnoreCase(text, "off")) return error.Off;
    return std.meta.stringToEnum(forge.Kind, text);
}

fn revert(context: Context) !void {
    const arena = context.arena;
    const revision = context.options.revision orelse context.fail("revert needs a commit, see gitte log", .{});
    const hash = try context.repo.resolve(arena, revision) orelse context.fail("{s} is not a commit in this repository", .{revision});
    const outcome = try context.repo.revert(arena, hash);
    _ = context.tell(.reload);
    if (!outcome.ok) context.fail("{s}", .{outcome.text});
    const current = try context.current();
    const text = try std.fmt.allocPrint(arena, "undid {s} with the new commit {s}\n", .{
        hash[0..@min(hash.len, 7)],
        current.head[0..@min(current.head.len, 7)],
    });
    try context.emit(.{ .ok = true, .reverted = hash, .head = current.head }, text);
}

fn worktreeCommand(context: Context) !void {
    const arena = context.arena;
    const words = context.options.paths;
    if (words.len < 2 or words.len > 3) context.fail("see gitte worktree --help", .{});
    if (std.mem.eql(u8, words[0], "add")) {
        const branch = words[1];
        const remote_only = try context.repo.onlyOnRemote(arena, branch);
        const target = if (words.len == 3)
            words[2]
        else
            try git.worktreePath(arena, context.repo.root, if (remote_only) git.localName(branch) else branch);
        const outcome = try context.repo.addWorktree(arena, branch, target, null);
        _ = context.tell(.reload);
        if (!outcome.ok) context.fail("{s}", .{outcome.text});
        const text = try std.fmt.allocPrint(arena, "opened {s} in {s}\n", .{ branch, target });
        return context.emit(.{ .ok = true, .branch = branch, .path = target }, text);
    }
    if (!std.mem.eql(u8, words[0], "remove") or words.len != 2) context.fail("see gitte worktree --help", .{});
    var target: []const u8 = words[1];
    for (try context.repo.worktrees(arena)) |entry| {
        const branch = entry.branch orelse continue;
        if (std.mem.eql(u8, branch, words[1])) target = entry.path;
    }
    const outcome = try context.repo.removeWorktree(arena, target);
    _ = context.tell(.reload);
    if (!outcome.ok) context.fail("{s}", .{outcome.text});
    const text = try std.fmt.allocPrint(arena, "removed the worktree {s}\n", .{target});
    try context.emit(.{ .ok = true, .removed = target }, text);
}

fn branches(context: Context) !void {
    const arena = context.arena;
    const listed = try context.repo.listing(arena);
    const worktrees = listed.worktrees;
    const local = listed.local;
    const remote_only = listed.remote_only;

    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(arena, "worktrees\n");
    for (worktrees) |worktree| {
        const marker: []const u8 = if (std.mem.eql(u8, worktree.path, context.repo.root)) "*" else " ";
        try text.print(arena, "{s} {s}  {s}  {d} changes\n", .{
            marker,
            worktree.branch orelse worktree.head[0..@min(worktree.head.len, 7)],
            worktree.path,
            worktree.status.changes,
        });
    }
    try text.appendSlice(arena, "\nbranches\n");
    for (local) |branch| {
        try text.print(arena, "{s} {s}", .{ if (branch.current) "*" else " ", branch.name });
        if (branch.upstream.len == 0) {
            try text.appendSlice(arena, "  local only\n");
        } else {
            try text.print(arena, "  {d} ahead, {d} behind {s}\n", .{ branch.ahead, branch.behind, branch.upstream });
        }
    }
    if (remote_only.len > 0) try text.appendSlice(arena, "\nonly on remote\n");
    for (remote_only) |branch| try text.print(arena, "  {s}\n", .{branch.name});

    try context.emit(.{
        .worktrees = worktrees,
        .branches = local,
        .remote_only = remote_only,
    }, text.items);
}

fn diff(context: Context) !void {
    const arena = context.arena;
    const scope = scopeOf(arena, context.repo, context.options.paths, context.options.paths_only) catch |err| switch (err) {
        error.NoMatch => context.fail("{s}", .{no_match}),
        else => |e| return e,
    };
    const patch = try context.repo.patch(arena, scope.target, scope.only);
    if (!context.options.json) return printText(arena, context.io, patch);

    const parsed = try gitte.diff.parse(arena, patch);
    const File = struct { path: []const u8, status: gitte.diff.Status, added: u32, deleted: u32 };
    const files = try arena.alloc(File, parsed.files.len);
    for (parsed.files, files) |file, *out| {
        out.* = .{ .path = file.path, .status = file.status, .added = file.added, .deleted = file.deleted };
    }
    try context.emit(.{ .added = parsed.added, .deleted = parsed.deleted, .files = files }, "");
}

pub const Scope = struct {
    target: ?[]const u8 = null,
    only: []const []const u8 = &.{},
};

pub var no_match: []const u8 = "";

pub fn scopeOf(arena: Allocator, repo: git.Repo, words: []const []const u8, paths_only: bool) !Scope {
    var scope: Scope = .{};
    var given = words;
    if (!paths_only and words.len > 0 and try repo.isRevision(arena, words[0])) {
        for (try repo.changedPaths(arena, null)) |changed| {
            if (!git.matchesAny(changed, words[0..1])) continue;
            no_match = try std.fmt.allocPrint(
                arena,
                "{s} is a revision and a file with changes, write -- {s} for the file or the full name of the revision",
                .{ words[0], words[0] },
            );
            return error.NoMatch;
        }
        scope.target = words[0];
        given = words[1..];
    }
    if (given.len == 0) return scope;

    var only: std.ArrayList([]const u8) = .empty;
    for (try repo.changedPaths(arena, scope.target)) |changed| {
        if (git.matchesAny(changed, given)) try only.append(arena, changed);
    }
    if (only.items.len == 0) {
        no_match = if (scope.target) |revision|
            try std.fmt.allocPrint(arena, "{s} has no changes to {s}", .{ revision, given[0] })
        else if (words.len == 1 and !paths_only)
            try std.fmt.allocPrint(arena, "{s} is neither a revision nor a file with changes", .{given[0]})
        else
            try std.fmt.allocPrint(arena, "there are no uncommitted changes to {s}", .{given[0]});
        return error.NoMatch;
    }
    scope.only = only.items;
    return scope;
}

fn commit(context: Context) !void {
    const arena = context.arena;
    const message = std.mem.trim(u8, context.options.message orelse "", " \t\r\n");
    if (context.options.amend) return amend(context, message);
    if (message.len == 0) context.fail("commit needs a message, use -m MESSAGE", .{});
    const merge = try context.repo.mergeState(arena);
    if (merge.conflicts.len > 0) context.fail("fix the conflicts first, {d} left, see gitte status", .{merge.conflicts.len});
    if (merge.active and context.options.paths.len > 0) context.fail("a merge is committed as a whole, leave out the paths", .{});
    if (!merge.active and !try context.repo.hasChanges(arena)) context.fail("nothing to commit", .{});

    const git_dir = try context.repo.gitDir(arena);
    const chosen = gitte.selection.load(arena, context.io, git_dir) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Unreadable => context.fail("the lines left out in the interface could not be read, nothing was committed", .{}),
    };
    const whole = context.options.paths.len > 0;
    var outcome: git.Outcome = undefined;
    if (whole) {
        outcome = try context.repo.commitPaths(arena, message, context.options.paths);
    } else if (chosen.len == 0) {
        outcome = try context.repo.commitAll(arena, message);
    } else if (merge.active) {
        var kept_out: std.ArrayList([]const u8) = .empty;
        for (chosen) |entry| try kept_out.append(arena, entry.path);
        outcome = try context.repo.commitMerge(arena, message, kept_out.items);
    } else {
        var paths: std.ArrayList([]const u8) = .empty;
        for ((try context.repo.changes(arena)).files) |file| try paths.append(arena, file.path);
        var ids: std.ArrayList(u64) = .empty;
        for (chosen) |entry| try ids.append(arena, entry.id);
        outcome = try context.repo.commitSelection(arena, message, paths.items, ids.items);
        if (!outcome.ok and std.mem.eql(u8, outcome.text, git.lines_changed)) {
            const kept = try gitte.selection.keep(arena, chosen, try context.repo.hunkIds(arena));
            gitte.selection.save(arena, context.io, git_dir, kept) catch {};
            context.fail("lines were left out in the interface and have changed since, that choice is dropped now; run the commit again", .{});
        }
    }
    if (!outcome.ok) context.fail("{s}", .{outcome.text});
    const left_out: usize = if (whole) 0 else chosen.len;
    if (!whole and !merge.active) gitte.selection.save(arena, context.io, git_dir, &.{}) catch {};
    if (whole and chosen.len > 0) {
        const kept = try gitte.selection.keep(arena, chosen, try context.repo.hunkIds(arena));
        gitte.selection.save(arena, context.io, git_dir, kept) catch {};
    }

    _ = context.tell(.reload);
    const head = std.mem.trim(u8, try git.run(arena, context.io, context.repo.root, &.{ "git", "rev-parse", "HEAD" }), "\r\n");
    const worktree = try context.current();
    const text = try std.fmt.allocPrint(arena, "committed {s} on {s}\n", .{
        head[0..@min(head.len, 7)],
        worktree.branch orelse "a detached commit",
    });
    const note = if (left_out == 0) text else try std.fmt.allocPrint(
        arena,
        "{s}{d} {s} left out in the interface stayed uncommitted\n",
        .{ text, left_out, if (left_out == 1) "block of lines" else "blocks of lines" },
    );
    try context.emit(.{ .ok = true, .commit = head, .branch = worktree.branch, .message = message, .left_out = left_out }, note);
}

fn amend(context: Context, message: []const u8) !void {
    const arena = context.arena;
    const merge = try context.repo.mergeState(arena);
    if (merge.active) context.fail("finish or abort the merge first", .{});
    const chosen = gitte.selection.load(arena, context.io, try context.repo.gitDir(arena)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Unreadable => context.fail("the lines left out in the interface could not be read, nothing was committed", .{}),
    };
    if (chosen.len > 0 and try context.repo.hasChanges(arena)) {
        context.fail("lines are left out in the interface and changing the last commit takes whole files, use gitte commit instead", .{});
    }
    const paths: ?[]const []const u8 = if (context.options.paths.len > 0) context.options.paths else null;
    const outcome = try context.repo.amend(arena, if (message.len > 0) message else null, paths);
    _ = context.tell(.reload);
    if (!outcome.ok) context.fail("{s}", .{outcome.text});
    const head = std.mem.trim(u8, try git.run(arena, context.io, context.repo.root, &.{ "git", "rev-parse", "HEAD" }), "\r\n");
    const text = try std.fmt.allocPrint(arena, "changed the last commit, now {s}\n", .{head[0..@min(head.len, 7)]});
    try context.emit(.{ .ok = true, .commit = head, .amended = true }, text);
}

fn mergeBranch(context: Context) !void {
    const arena = context.arena;
    const names = context.options.paths;
    if (names.len != 1) context.fail("merge takes one branch, see gitte branches", .{});
    const outcome = try context.repo.mergeBranch(arena, names[0]);
    _ = context.tell(.reload);
    if (!outcome.ok) context.fail("{s}", .{outcome.text});
    const worktree = try context.current();
    const text = try std.fmt.allocPrint(arena, "merged {s} into {s}\n", .{ names[0], worktree.branch orelse "this commit" });
    try context.emit(.{ .ok = true, .merged = names[0], .head = worktree.head }, text);
}

fn deleteBranch(context: Context) !void {
    const arena = context.arena;
    const names = context.options.paths;
    if (names.len != 1) context.fail("delete takes one branch, see gitte branches", .{});
    const outcome = try context.repo.deleteBranch(arena, names[0]);
    _ = context.tell(.reload);
    if (!outcome.ok) context.fail("{s}", .{outcome.text});
    const text = try std.fmt.allocPrint(arena, "deleted {s}\n", .{names[0]});
    try context.emit(.{ .ok = true, .deleted = names[0] }, text);
}

fn stash(context: Context) !void {
    const arena = context.arena;
    const words = context.options.paths;
    if (words.len == 0) {
        if (!try context.repo.hasChanges(arena)) context.fail("nothing to set aside", .{});
        const outcome = try context.repo.stashPush(arena, std.mem.trim(u8, context.options.message orelse "", " \t\r\n"));
        _ = context.tell(.reload);
        if (!outcome.ok) context.fail("{s}", .{outcome.text});
        return context.emit(.{ .ok = true, .stashed = true }, "set the changes aside\n");
    }
    const list = try context.repo.stashes(arena);
    if (std.mem.eql(u8, words[0], "list") and words.len == 1) {
        const Listed = struct { index: usize, hash: []const u8, subject: []const u8, age: []const u8 };
        const listed = try arena.alloc(Listed, list.len);
        var lines: std.ArrayList(u8) = .empty;
        for (list, listed, 0..) |entry, *out, index| {
            out.* = .{ .index = index, .hash = entry.hash, .subject = entry.subject, .age = entry.age };
            try lines.print(arena, "{d}  {s}  {s}  {s}\n", .{ index, entry.short(), entry.age, entry.subject });
        }
        return context.emit(.{ .stashes = listed }, if (list.len == 0) "no stashes\n" else lines.items);
    }
    const apply = std.mem.eql(u8, words[0], "apply");
    const drop = std.mem.eql(u8, words[0], "drop");
    if ((!apply and !drop) or words.len > 2) context.fail("see gitte stash --help", .{});
    if (drop and words.len != 2) context.fail("drop needs the index or the hash of a stash, see gitte stash list", .{});
    const index = if (words.len == 2) stashIndex(list, words[1]) orelse
        context.fail("{s} is neither the index nor the hash of one stash, see gitte stash list", .{words[1]}) else 0;
    if (index >= list.len) context.fail("there is no stash {d}, see gitte stash list", .{index});
    const outcome = if (apply)
        try context.repo.stashPop(arena, list[index].hash)
    else
        try context.repo.stashDrop(arena, list[index].hash);
    _ = context.tell(.reload);
    if (!outcome.ok) context.fail("{s}", .{outcome.text});
    const text = try std.fmt.allocPrint(arena, "{s} stash {d} ({s}): {s}\n", .{
        if (apply) "brought back" else "deleted",
        index,
        list[index].short(),
        list[index].subject,
    });
    try context.emit(.{ .ok = true, .index = index, .hash = list[index].hash, .subject = list[index].subject }, text);
}

fn stashIndex(list: []const git.Commit, word: []const u8) ?usize {
    if (word.len < 7) return std.fmt.parseInt(usize, word, 10) catch null;
    var found: ?usize = null;
    for (list, 0..) |entry, index| {
        if (!std.mem.startsWith(u8, entry.hash, word)) continue;
        if (found != null) return null;
        found = index;
    }
    return found;
}

fn fetch(context: Context) !void {
    const outcome = try context.repo.fetch(context.arena);
    _ = context.tell(.reload);
    if (!outcome.ok) context.fail("{s}", .{outcome.text});
    const worktree = try context.current();
    const text = try std.fmt.allocPrint(context.arena, "fetched, {d} ahead, {d} behind\n", .{ worktree.status.ahead, worktree.status.behind });
    try context.emit(.{ .ok = true, .ahead = worktree.status.ahead, .behind = worktree.status.behind }, text);
}

fn push(context: Context) !void {
    const arena = context.arena;
    const worktree = try context.current();
    const branch = worktree.branch orelse context.fail("switch to a branch before pushing", .{});
    const outcome = try context.repo.push(arena, branch, worktree.status.upstream);
    _ = context.tell(.reload);
    if (!outcome.ok) context.fail("{s}", .{outcome.text});
    const text = try std.fmt.allocPrint(arena, "pushed {s}\n", .{branch});
    try context.emit(.{ .ok = true, .branch = branch }, text);
}

fn pull(context: Context) !void {
    const arena = context.arena;
    const before = try context.current();
    var outcome = try context.repo.pull(arena);
    const needs_merge = !outcome.ok and std.mem.eql(u8, outcome.text, git.diverged);
    if (needs_merge and context.options.merge) outcome = try context.repo.pullMerge(arena);
    _ = context.tell(.reload);
    if (needs_merge and !context.options.merge) context.fail("{s}, run gitte pull --merge", .{outcome.text});
    if (!outcome.ok) context.fail("{s}", .{outcome.text});
    const after = try context.current();
    const moved = !std.mem.eql(u8, before.head, after.head);
    const text: []const u8 = if (moved) "pulled new commits\n" else "already up to date\n";
    try context.emit(.{ .ok = true, .updated = moved, .head = after.head }, text);
}

fn switchBranch(context: Context) !void {
    const arena = context.arena;
    const paths = context.options.paths;
    if (paths.len == 0) context.fail("switch needs a branch, see gitte branches", .{});
    if (paths.len > 2 or (paths.len == 2 and !context.options.create)) context.fail("switch takes one branch", .{});
    const outcome = if (context.options.create)
        try context.repo.createBranch(arena, paths[0], if (paths.len == 2) paths[1] else null)
    else
        try context.repo.switchTo(arena, paths[0]);
    _ = context.tell(.reload);
    if (!outcome.ok) context.fail("{s}", .{outcome.text});
    const worktree = try context.current();
    const branch = worktree.branch orelse paths[0];
    const text = try std.fmt.allocPrint(arena, "{s} {s}\n", .{
        if (context.options.create) "created and switched to" else "switched to",
        branch,
    });
    try context.emit(.{ .ok = true, .branch = branch, .created = context.options.create, .head = worktree.head }, text);
}

fn discard(context: Context) !void {
    const arena = context.arena;
    const paths = context.options.paths;
    if (paths.len == 0) context.fail("discard needs at least one path, see gitte status", .{});
    const changes = try context.repo.changes(arena);
    for (paths) |path| {
        const changed = for (changes.files) |file| {
            if (std.mem.eql(u8, file.path, path)) break true;
        } else false;
        if (!changed) context.fail("{s} has no uncommitted changes", .{path});
    }
    for (paths) |path| {
        const outcome = try context.repo.discard(arena, path);
        if (!outcome.ok) {
            _ = context.tell(.reload);
            context.fail("{s}", .{outcome.text});
        }
    }
    _ = context.tell(.reload);
    const text = try std.fmt.allocPrint(arena, "discarded the changes of: {s}\n", .{try std.mem.join(arena, ", ", paths)});
    try context.emit(.{ .ok = true, .discarded = paths }, text);
}

fn abort(context: Context) !void {
    const outcome = try context.repo.abortMerge(context.arena);
    _ = context.tell(.reload);
    if (!outcome.ok) context.fail("{s}", .{outcome.text});
    try context.emit(.{ .ok = true }, "merge aborted\n");
}

fn reload(context: Context) !void {
    const count = context.tell(.reload);
    if (count == 0) context.fail("no gitte is open for this repository", .{});
    const text = try std.fmt.allocPrint(context.arena, "reloaded {d} open gitte\n", .{count});
    try context.emit(.{ .ok = true, .instances = count }, text);
}

fn select(context: Context) !void {
    const arena = context.arena;
    const revision = context.options.revision orelse context.fail("select needs a revision, for example HEAD~1", .{});
    const hash = try context.repo.resolve(arena, revision) orelse
        context.fail("{s} is not a revision in this repository", .{revision});
    const count = context.tell(.{ .select = hash });
    if (count == 0) context.fail("no gitte is open for this repository", .{});
    const text = try std.fmt.allocPrint(arena, "selected {s} in {d} open gitte\n", .{ hash[0..@min(hash.len, 7)], count });
    try context.emit(.{ .ok = true, .commit = hash, .instances = count }, text);
}

fn printText(arena: Allocator, io: Io, text: []const u8) !void {
    const terminal = Io.File.stdout().isTty(io) catch false;
    return print(io, if (terminal) try gitte.text.clean(arena, text, .block) else text);
}

pub fn print(io: Io, text: []const u8) !void {
    var buffer: [4096]u8 = undefined;
    var writer: Io.File.Writer = .initStreaming(.stdout(), io, &buffer);
    try writer.interface.writeAll(text);
    try writer.interface.flush();
}
