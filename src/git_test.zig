const std = @import("std");
const git = @import("git.zig");
const diff = @import("diff.zig");
const testing = std.testing;
const Allocator = std.mem.Allocator;

const Sandbox = struct {
    arena: Allocator,
    tmp: testing.TmpDir,
    root: []const u8,
    repo: git.Repo,

    fn init(arena: Allocator) !Sandbox {
        var tmp = testing.tmpDir(.{});
        errdefer tmp.cleanup();
        const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
        var box: Sandbox = .{ .arena = arena, .tmp = tmp, .root = root, .repo = .{ .io = testing.io, .root = root } };
        _ = try box.run(&.{ "init", "--quiet", "--initial-branch=main" });
        _ = try box.run(&.{ "config", "user.name", "Ada Example" });
        _ = try box.run(&.{ "config", "user.email", "ada@example.com" });
        _ = try box.run(&.{ "config", "commit.gpgsign", "false" });
        _ = try box.run(&.{ "config", "tag.gpgsign", "false" });
        return box;
    }

    fn deinit(self: *Sandbox) void {
        self.tmp.cleanup();
    }

    fn run(self: *Sandbox, args: []const []const u8) ![]const u8 {
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.append(self.arena, "git");
        try argv.appendSlice(self.arena, args);
        const out = try git.run(self.arena, testing.io, self.root, argv.items);
        return std.mem.trim(u8, out, "\r\n ");
    }

    fn write(self: *Sandbox, path: []const u8, data: []const u8) !void {
        try self.tmp.dir.writeFile(testing.io, .{ .sub_path = path, .data = data });
    }

    fn read(self: *Sandbox, path: []const u8) ![]const u8 {
        return self.tmp.dir.readFileAlloc(testing.io, path, self.arena, .limited(1 << 20));
    }

    fn exists(self: *Sandbox, path: []const u8) bool {
        self.tmp.dir.access(testing.io, path, .{}) catch return false;
        return true;
    }

    fn commit(self: *Sandbox, path: []const u8, data: []const u8, message: []const u8) ![]const u8 {
        try self.write(path, data);
        _ = try self.run(&.{ "add", "--", path });
        _ = try self.run(&.{ "commit", "--quiet", "-m", message });
        return self.run(&.{ "rev-parse", "HEAD" });
    }
};

fn expectRefused(outcome: git.Outcome, text: []const u8) !void {
    try testing.expect(!outcome.ok);
    try testing.expectEqualStrings(text, outcome.text);
}

fn expectOk(outcome: git.Outcome) !void {
    if (!outcome.ok) std.debug.print("git said: {s}\n", .{outcome.text});
    try testing.expect(outcome.ok);
}

const ten_lines = "1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n14\n15\n16\n17\n18\n19\n20\n";
const both_ends = "one\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n14\n15\n16\n17\n18\n19\ntwenty\n";

fn hunkIds(arena: Allocator, repo: git.Repo) ![]const u64 {
    var ids: std.ArrayList(u64) = .empty;
    const parsed = try diff.parse(arena, try repo.patch(arena, null, &.{}));
    for (parsed.files) |file| for (file.lines) |line| {
        if (line.kind == .hunk) try ids.append(arena, line.id);
    };
    return ids.items;
}

test "pick copies a commit of another branch onto the current one" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();

    _ = try box.commit("a.txt", "a\n", "base");
    _ = try box.run(&.{ "switch", "--quiet", "--create", "side" });
    const wanted = try box.commit("b.txt", "b\n", "feat: add b");
    _ = try box.run(&.{ "switch", "--quiet", "main" });

    try expectOk(try box.repo.pick(arena, wanted));
    try testing.expectEqualStrings("feat: add b", try box.run(&.{ "log", "-1", "--format=%s" }));
    try testing.expectEqualStrings("b\n", try box.read("b.txt"));
    try expectRefused(try box.repo.pick(arena, "main"), git.pick_empty);
    try expectRefused(try box.repo.pick(arena, "--abort"), git.no_commit);
    try expectRefused(try box.repo.pick(arena, "nothing-like-this"), git.no_commit);
}

test "pick changes nothing when the commit conflicts or is a merge" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();

    _ = try box.commit("a.txt", "base\n", "base");
    _ = try box.run(&.{ "switch", "--quiet", "--create", "side" });
    const theirs = try box.commit("a.txt", "theirs\n", "theirs");
    _ = try box.commit("c.txt", "c\n", "more");
    _ = try box.run(&.{ "switch", "--quiet", "main" });
    const mine = try box.commit("a.txt", "mine\n", "mine");

    try expectRefused(try box.repo.pick(arena, theirs), git.pick_conflict);
    try testing.expectEqualStrings(mine, try box.run(&.{ "rev-parse", "HEAD" }));
    try testing.expectEqualStrings("", try box.run(&.{ "status", "--porcelain" }));
    try testing.expectEqualStrings("mine\n", try box.read("a.txt"));
    try testing.expectEqual(null, try box.repo.openOperation(arena));

    _ = try box.run(&.{ "switch", "--quiet", "--create", "third", "HEAD~1" });
    _ = try box.commit("d.txt", "d\n", "d");
    _ = try box.run(&.{ "merge", "--quiet", "--no-edit", "--no-ff", "-X", "ours", "side" });
    const merge = try box.run(&.{ "rev-parse", "HEAD" });
    _ = try box.run(&.{ "switch", "--quiet", "main" });
    try expectRefused(try box.repo.pick(arena, merge), git.merge_pick);
}

test "pick refuses to replace an ignored file" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();

    _ = try box.commit(".gitignore", "local.env\n", "base");
    _ = try box.run(&.{ "switch", "--quiet", "--create", "side" });
    try box.write("local.env", "theirs\n");
    _ = try box.run(&.{ "add", "--force", "local.env" });
    _ = try box.run(&.{ "commit", "--quiet", "-m", "add env" });
    const wanted = try box.run(&.{ "rev-parse", "HEAD" });
    _ = try box.run(&.{ "switch", "--quiet", "main" });
    try box.write("local.env", "MINE\n");

    const outcome = try box.repo.pick(arena, wanted);
    try testing.expect(!outcome.ok);
    try testing.expect(std.mem.find(u8, outcome.text, "local.env is an ignored file") != null);
    try testing.expectEqualStrings("MINE\n", try box.read("local.env"));
}

test "tags are created, listed and deleted, and strange names are refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();

    const first = try box.commit("a.txt", "a\n", "one");
    const second = try box.commit("a.txt", "b\n", "two");

    try expectOk(try box.repo.createTag(arena, "v1.0.0", first, null));
    try expectOk(try box.repo.createTag(arena, "v1.1.0", null, "Release 1.1.0"));
    try expectRefused(try box.repo.createTag(arena, "v1.0.0", null, null), git.tag_exists);
    for ([_][]const u8{ "", "-d", "--force", "a..b", "with space", "end.lock", "a\x1b[2Jb", "a\nb", "@{1}", "~x" }) |name| {
        try expectRefused(try box.repo.createTag(arena, name, null, null), git.invalid_tag);
    }
    try expectRefused(try box.repo.createTag(arena, "v2", "no-such-commit", null), git.no_commit);

    const list = try box.repo.tags(arena);
    try testing.expectEqual(2, list.len);
    var seen: usize = 0;
    for (list) |tag| {
        if (std.mem.eql(u8, tag.name, "v1.0.0")) {
            try testing.expectEqualStrings(first, tag.hash);
            seen += 1;
        }
        if (std.mem.eql(u8, tag.name, "v1.1.0")) {
            try testing.expectEqualStrings(second, tag.hash);
            seen += 1;
        }
    }
    try testing.expectEqual(2, seen);
    try testing.expectEqualStrings("tag", try box.run(&.{ "cat-file", "-t", "v1.1.0" }));
    try testing.expectEqualStrings("commit", try box.run(&.{ "cat-file", "-t", "v1.0.0" }));

    try expectOk(try box.repo.deleteTag(arena, "v1.0.0"));
    try expectRefused(try box.repo.deleteTag(arena, "v1.0.0"), git.no_tag);
    try expectRefused(try box.repo.deleteTag(arena, "--all"), git.invalid_tag);
    try testing.expectEqual(1, (try box.repo.tags(arena)).len);
}

test "a tag is pushed to the remote as a tag and nothing else" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();

    _ = try box.run(&.{ "init", "--quiet", "--bare", "--initial-branch=main", "remote.git" });
    try box.write(".gitignore", "remote.git\n");
    const head = try box.commit("a.txt", "a\n", "one");
    try expectRefused(try box.repo.pushTag(arena, "v1"), git.no_tag);
    try expectOk(try box.repo.createTag(arena, "v1", null, null));
    try expectRefused(try box.repo.pushTag(arena, "v1"), "no remote to push to");

    _ = try box.run(&.{ "remote", "add", "origin", "./remote.git" });
    try expectOk(try box.repo.pushTag(arena, "v1"));
    try testing.expectEqualStrings(head, try box.run(&.{ "--git-dir=remote.git", "rev-parse", "refs/tags/v1" }));
    try testing.expectEqualStrings("", try box.run(&.{ "--git-dir=remote.git", "for-each-ref", "refs/heads" }));
}

test "moveBack goes back to an earlier commit and keeps uncommitted changes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();

    const first = try box.commit("a.txt", "a\n", "one");
    _ = try box.commit("b.txt", "b\n", "two");
    const third = try box.commit("c.txt", "c\n", "three");
    try box.write("notes.txt", "not committed\n");
    try box.write("a.txt", "a\nedited\n");

    try expectRefused(try box.repo.moveBack(arena, third), git.not_behind);
    try expectRefused(try box.repo.moveBack(arena, "--hard"), git.no_commit);
    try expectOk(try box.repo.moveBack(arena, first));
    try testing.expectEqualStrings(first, try box.run(&.{ "rev-parse", "HEAD" }));
    try testing.expectEqualStrings("a\nedited\n", try box.read("a.txt"));
    try testing.expectEqualStrings("not committed\n", try box.read("notes.txt"));
    try testing.expect(!box.exists("c.txt"));

    const gone = try box.repo.lost(arena, 20);
    try testing.expectEqual(2, gone.len);
    try testing.expectEqualStrings(third, gone[0].hash);
    try testing.expectEqualStrings("three", gone[0].subject);

    try expectOk(try box.repo.createBranch(arena, "restored", third));
    try testing.expectEqual(0, (try box.repo.lost(arena, 20)).len);
    try testing.expectEqualStrings("c\n", try box.read("c.txt"));
}

test "moveBack refuses when it would lose changes or drop pushed commits" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();

    _ = try box.run(&.{ "init", "--quiet", "--bare", "--initial-branch=main", "remote.git" });
    try box.write(".gitignore", "remote.git\n");
    const first = try box.commit("a.txt", "a\n", "one");
    const second = try box.commit("a.txt", "b\n", "two");
    _ = try box.run(&.{ "remote", "add", "origin", "./remote.git" });
    _ = try box.run(&.{ "push", "--quiet", "--set-upstream", "origin", "main" });
    const third = try box.commit("a.txt", "c\n", "three");

    try expectRefused(try box.repo.moveBack(arena, first), git.pushed_commits);
    try testing.expectEqualStrings(third, try box.run(&.{ "rev-parse", "HEAD" }));

    try box.write("a.txt", "c\nlocal edit\n");
    const outcome = try box.repo.moveBack(arena, second);
    try testing.expect(!outcome.ok);
    try testing.expectEqualStrings(third, try box.run(&.{ "rev-parse", "HEAD" }));
    try testing.expectEqualStrings("c\nlocal edit\n", try box.read("a.txt"));

    _ = try box.run(&.{ "checkout", "--quiet", "--", "a.txt" });
    try expectOk(try box.repo.moveBack(arena, second));
    try testing.expectEqualStrings(second, try box.run(&.{ "rev-parse", "HEAD" }));
}

test "fileHistory lists the commits that touched a file, also with a strange name" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();

    const first = try box.commit("a.txt", "a\n", "one");
    _ = try box.commit("b.txt", "b\n", "two");
    const third = try box.commit("a.txt", "c\n", "three");
    const odd = try box.commit("-n *.txt", "x\n", "odd");

    const history = try box.repo.fileHistory(arena, "a.txt", 100);
    try testing.expectEqual(2, history.len);
    try testing.expectEqualStrings(third, history[0]);
    try testing.expectEqualStrings(first, history[1]);
    const strange = try box.repo.fileHistory(arena, "-n *.txt", 100);
    try testing.expectEqual(1, strange.len);
    try testing.expectEqualStrings(odd, strange[0]);
    try testing.expectEqual(0, (try box.repo.fileHistory(arena, "missing.txt", 100)).len);
    try testing.expectEqual(1, (try box.repo.fileHistory(arena, "a.txt", 1)).len);
}

test "blame names the commit of every line and marks lines that are not committed" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();

    const first = try box.commit("a.txt", "one\ntwo\n", "feat: start");
    const second = try box.commit("a.txt", "one\nTWO\n", "fix: shout");
    try box.write("a.txt", "one\nTWO\nthree\n");

    const committed = try box.repo.blame(arena, "HEAD", "a.txt", 1, 2);
    try testing.expectEqual(2, committed.len);
    try testing.expectEqualStrings(first, committed[0].hash);
    try testing.expectEqualStrings("feat: start", committed[0].subject);
    try testing.expectEqualStrings("Ada Example", committed[0].author);
    try testing.expectEqualStrings(second, committed[1].hash);
    try testing.expectEqual(2, committed[1].line);
    try testing.expect(committed[1].committed());
    try testing.expect(committed[1].time > 0);

    const working = try box.repo.blame(arena, null, "a.txt", 3, 3);
    try testing.expectEqual(1, working.len);
    try testing.expect(!working[0].committed());

    try testing.expectEqual(0, (try box.repo.blame(arena, "HEAD", "missing.txt", 1, 1)).len);
    try testing.expectEqual(0, (try box.repo.blame(arena, "HEAD", "a.txt", 0, 1)).len);
    try testing.expectEqual(0, (try box.repo.blame(arena, "--output=x", "a.txt", 1, 1)).len);
    try testing.expectEqual(3, try box.repo.lineCountAt(arena, null, "a.txt"));
    try testing.expectEqual(2, try box.repo.lineCountAt(arena, "HEAD", "a.txt"));
    try testing.expectEqual(0, try box.repo.lineCountAt(arena, null, "../a.txt"));
    try testing.expectEqualStrings("2026-12-30", &git.dayOf(1798588800));
}

fn startConflict(box: *Sandbox) !void {
    _ = try box.commit("a.txt", "top\nbase\nbottom\n", "base");
    _ = try box.commit("gone.txt", "base\n", "gone base");
    _ = try box.run(&.{ "switch", "--quiet", "--create", "side" });
    _ = try box.commit("a.txt", "top by them\nbase\ntheirs\n", "theirs");
    _ = try box.run(&.{ "rm", "--quiet", "gone.txt" });
    _ = try box.run(&.{ "commit", "--quiet", "-m", "remove" });
    _ = try box.run(&.{ "switch", "--quiet", "main" });
    _ = try box.commit("a.txt", "top\nbase\nmine\n", "mine");
    _ = try box.commit("gone.txt", "changed by me\n", "keep");
    const merged = try box.repo.mergeBranch(box.arena, "side");
    try testing.expect(!merged.ok);
}

test "resolveConflict keeps my lines only where both sides changed" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    try startConflict(&box);

    try expectRefused(try box.repo.resolveConflict(arena, "missing.txt", .mine), git.not_in_conflict);
    try expectRefused(try box.repo.resolveConflict(arena, "--ours", .mine), git.not_in_conflict);
    try expectOk(try box.repo.resolveConflict(arena, "a.txt", .mine));
    try testing.expectEqualStrings("top by them\nbase\nmine\n", try box.read("a.txt"));
    try expectRefused(try box.repo.resolveConflict(arena, "a.txt", .mine), git.not_in_conflict);

    try expectOk(try box.repo.resolveConflict(arena, "gone.txt", .mine));
    try testing.expectEqualStrings("changed by me\n", try box.read("gone.txt"));
    try testing.expectEqualStrings("", try box.run(&.{ "ls-files", "--unmerged" }));
    try testing.expectEqual(0, (try box.repo.mergeState(arena)).conflicts.len);
}

test "resolveConflict takes their lines and their deletion" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    try startConflict(&box);

    try expectOk(try box.repo.resolveConflict(arena, "a.txt", .theirs));
    try testing.expectEqualStrings("top by them\nbase\ntheirs\n", try box.read("a.txt"));
    try expectOk(try box.repo.resolveConflict(arena, "gone.txt", .theirs));
    try testing.expect(!box.exists("gone.txt"));
    try testing.expectEqualStrings("", try box.run(&.{ "ls-files", "--unmerged" }));
}

test "resolveConflict falls back to one whole side when the markers are gone" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    try startConflict(&box);

    try box.write("a.txt", "half edited by hand\n");
    try expectOk(try box.repo.resolveConflict(arena, "a.txt", .theirs));
    try testing.expectEqualStrings("top by them\nbase\ntheirs\n", try box.read("a.txt"));
}

test "commitSelection leaves the chosen lines out and keeps them in the folder" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();

    _ = try box.commit("a.txt", ten_lines, "base");
    _ = try box.commit("b.txt", "b\n", "b");
    try box.write("a.txt", both_ends);
    try box.write("b.txt", "b changed\n");
    try box.write("new.txt", "new\n");

    const ids = try hunkIds(arena, box.repo);
    try testing.expectEqual(4, ids.len);
    const paths = [_][]const u8{ "a.txt", "b.txt", "new.txt" };
    try expectOk(try box.repo.commitSelection(arena, "feat: only the end", &paths, &.{ids[0]}));

    const committed = try box.run(&.{ "show", "HEAD:a.txt" });
    try testing.expect(std.mem.startsWith(u8, committed, "1\n2\n"));
    try testing.expect(std.mem.endsWith(u8, committed, "19\ntwenty"));
    try testing.expectEqualStrings("b changed", try box.run(&.{ "show", "HEAD:b.txt" }));
    try testing.expectEqualStrings("new", try box.run(&.{ "show", "HEAD:new.txt" }));
    try testing.expectEqualStrings(both_ends, try box.read("a.txt"));
    try testing.expectEqualStrings("M a.txt", try box.run(&.{ "status", "--porcelain" }));
    try testing.expect(!box.exists(".git/gitte/selection.patch"));
}

test "commitSelection skips a file whose lines are all left out and refuses stale choices" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();

    _ = try box.commit("a.txt", ten_lines, "base");
    const head = try box.commit("b.txt", "b\n", "b");
    try box.write("a.txt", both_ends);
    try box.write("b.txt", "b changed\n");
    const ids = try hunkIds(arena, box.repo);
    const paths = [_][]const u8{ "a.txt", "b.txt" };

    try expectRefused(try box.repo.commitSelection(arena, "x", &paths, &.{ ids[0], 12345 }), git.lines_changed);
    try testing.expectEqualStrings(head, try box.run(&.{ "rev-parse", "HEAD" }));
    try expectRefused(try box.repo.commitSelection(arena, "x", &paths, ids), "nothing to commit");
    try testing.expectEqualStrings(head, try box.run(&.{ "rev-parse", "HEAD" }));

    try expectOk(try box.repo.commitSelection(arena, "fix: b only", &paths, &.{ ids[0], ids[1] }));
    try testing.expectEqualStrings("b.txt", try box.run(&.{ "show", "--name-only", "--format=", "HEAD" }));
    try testing.expectEqualStrings("M a.txt", try box.run(&.{ "status", "--porcelain" }));
}

test "commitSelection puts the index back when the commit fails" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();

    const head = try box.commit("a.txt", ten_lines, "base");
    try box.write("a.txt", both_ends);
    try box.write("staged.txt", "staged before\n");
    _ = try box.run(&.{ "add", "staged.txt" });
    try box.tmp.dir.writeFile(testing.io, .{ .sub_path = ".git/hooks/pre-commit", .data = "#!/bin/sh\nexit 1\n", .flags = .{ .permissions = .executable_file } });

    const ids = try hunkIds(arena, box.repo);
    const outcome = try box.repo.commitSelection(arena, "x", &.{"a.txt"}, &.{ids[0]});
    try testing.expect(!outcome.ok);
    try testing.expectEqualStrings(head, try box.run(&.{ "rev-parse", "HEAD" }));
    try testing.expectEqualStrings("M a.txt\nA  staged.txt", try box.run(&.{ "status", "--porcelain" }));
    try testing.expectEqualStrings(both_ends, try box.read("a.txt"));
}
