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

    _ = try box.commit(".gitignore", "cache.dat\n", "base");
    _ = try box.run(&.{ "switch", "--quiet", "--create", "side" });
    try box.write("cache.dat", "theirs\n");
    _ = try box.run(&.{ "add", "--force", "cache.dat" });
    _ = try box.run(&.{ "commit", "--quiet", "-m", "add env" });
    const wanted = try box.run(&.{ "rev-parse", "HEAD" });
    _ = try box.run(&.{ "switch", "--quiet", "main" });
    try box.write("cache.dat", "MINE\n");

    const outcome = try box.repo.pick(arena, wanted);
    try testing.expect(!outcome.ok);
    try testing.expect(std.mem.find(u8, outcome.text, "cache.dat is an ignored file") != null);
    try testing.expectEqualStrings("MINE\n", try box.read("cache.dat"));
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

    try testing.expect(std.mem.startsWith(u8, box.repo.mergeSubject(arena).?, "Merge branch '"));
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

test "resolveConflict leaves a file alone that was settled by hand" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    try startConflict(&box);

    try box.write("a.txt", "settled by hand\n");
    try expectRefused(try box.repo.resolveConflict(arena, "a.txt", .theirs), git.not_in_conflict);
    try testing.expectEqualStrings("settled by hand\n", try box.read("a.txt"));
}

test "resolveConflict is not misled by markers and underlines inside the lines of a side" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    _ = try box.commit("doc.md", "top\nrun_safe()\nmiddle\n4\n5\n6\n7\n8\nbottom\n", "base");
    _ = try box.run(&.{ "switch", "--quiet", "--create", "side" });
    _ = try box.commit(
        "doc.md",
        "top\nrun_theirs()\n>>>>>>> side\n<<<<<<< HEAD\nsneaked in\n=======\nfiller\nmiddle\n4\n5\n6\n7\n8\nbottom by them\n",
        "theirs",
    );
    _ = try box.run(&.{ "switch", "--quiet", "main" });
    _ = try box.commit("doc.md", "top\nInstall\n=======\nmy steps\nmiddle\n4\n5\n6\n7\n8\nbottom\n", "mine");
    try testing.expect(!(try box.repo.mergeBranch(arena, "side")).ok);

    try expectOk(try box.repo.resolveConflict(arena, "doc.md", .mine));
    try testing.expectEqualStrings("top\nInstall\n=======\nmy steps\nmiddle\n4\n5\n6\n7\n8\nbottom by them\n", try box.read("doc.md"));
    try testing.expectEqualStrings("", try box.run(&.{ "ls-files", "--unmerged" }));
    try testing.expectEqualStrings(try box.read("doc.md"), try std.fmt.allocPrint(arena, "{s}\n", .{try box.run(&.{ "show", ":doc.md" })}));
}

test "resolveConflict keeps what merged cleanly with long markers and says when a file is removed" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    _ = try box.commit(".gitattributes", "a.txt conflict-marker-size=10\n", "attributes");
    try startConflict(&box);
    try testing.expect(std.mem.find(u8, try box.read("a.txt"), "<<<<<<<<<<") != null);

    try box.write(".git/info/attributes", "a.txt merge=special\n");
    try expectOk(try box.repo.resolveConflict(arena, "a.txt", .mine));
    try testing.expectEqualStrings("top\nbase\nmine\n", try box.read("a.txt"));
    _ = try box.run(&.{ "checkout", "--merge", "--", "a.txt" });
    try box.write(".git/info/attributes", "");
    try expectOk(try box.repo.resolveConflict(arena, "a.txt", .mine));
    try testing.expectEqualStrings("top by them\nbase\nmine\n", try box.read("a.txt"));
    const gone = try box.repo.resolveConflict(arena, "gone.txt", .theirs);
    try testing.expect(gone.ok);
    try testing.expectEqualStrings(git.removed_file, gone.text);
}

test "resolveConflict refuses during a rebase, where the sides are swapped" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    _ = try box.commit("a.txt", "base\n", "base");
    _ = try box.run(&.{ "switch", "--quiet", "--create", "side" });
    _ = try box.commit("a.txt", "my work\n", "mine");
    _ = try box.run(&.{ "switch", "--quiet", "main" });
    _ = try box.commit("a.txt", "upstream\n", "upstream");
    _ = try box.run(&.{ "switch", "--quiet", "side" });
    _ = git.run(arena, testing.io, box.root, &.{ "git", "rebase", "--quiet", "main" }) catch {};

    try expectRefused(try box.repo.resolveConflict(arena, "a.txt", .mine), git.wrong_side);
    try testing.expect(std.mem.find(u8, try box.read("a.txt"), "<<<<<<<") != null);
}

test "a tag does not stand in for a branch or a commit id of the same name" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    const first = try box.commit("a.txt", "one\n", "one");
    _ = try box.run(&.{ "switch", "--quiet", "--create", "feature" });
    const wanted = try box.commit("b.txt", "good\n", "good");
    _ = try box.run(&.{ "switch", "--quiet", "main" });
    _ = try box.run(&.{ "tag", "feature", first });
    _ = try box.run(&.{ "tag", wanted[0..7], first });

    try testing.expectEqualStrings(wanted, (try box.repo.resolve(arena, "feature")).?);
    try testing.expectEqualStrings(wanted, (try box.repo.resolve(arena, wanted[0..7])).?);
    try testing.expectEqualStrings(wanted, (try box.repo.resolve(arena, wanted)).?);
    try testing.expectEqualStrings(first, (try box.repo.resolve(arena, "HEAD")).?);
    try testing.expectEqualStrings(first, (try box.repo.resolve(arena, "main~0")).?);
    try testing.expectEqual(null, try box.repo.resolve(arena, "^HEAD"));
    try testing.expectEqual(null, try box.repo.resolve(arena, "-x"));
    try testing.expectEqual(null, try box.repo.resolve(arena, "0000"));

    try expectRefused(try box.repo.createTag(arena, "main", null, null), "a branch has that name already, choose another one for the tag");
    try expectRefused(try box.repo.createTag(arena, "refs/heads/main", null, null), git.invalid_tag);
    try expectRefused(try box.repo.createTag(arena, "@", null, null), git.invalid_tag);
    try expectRefused(try box.repo.createTag(arena, first[0..8], null, null), "a commit id starts like that, choose another name for the tag");
    try expectOk(try box.repo.createTag(arena, "20261230", null, null));
    try testing.expectEqualStrings(first, (try box.repo.resolve(arena, "feature~1")).?);
    try testing.expectEqualStrings(first, (try box.repo.resolve(arena, "feature^")).?);
    try expectOk(try box.repo.createBranch(arena, "at-short", wanted[0..7]));
    _ = try box.run(&.{ "switch", "--quiet", "main" });
    try expectOk(try box.repo.createBranch(arena, "at-parent", "feature~1"));
    try testing.expectEqualStrings(first, try box.run(&.{ "rev-parse", "refs/heads/at-parent" }));
    _ = try box.run(&.{ "switch", "--quiet", "main" });
    try expectOk(try box.repo.createBranch(arena, "at-branch", "feature"));
    try testing.expectEqualStrings(wanted, try box.run(&.{ "rev-parse", "refs/heads/at-branch" }));
    try expectRefused(try box.repo.createBranch(arena, "nowhere", "no-such-thing"), git.no_commit);
    try expectRefused(try box.repo.createTag(arena, "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", null, null), git.invalid_tag);
    try testing.expectEqualStrings(wanted, try box.run(&.{ "rev-parse", "refs/heads/at-short" }));
    _ = try box.run(&.{ "switch", "--quiet", "main" });
    try expectRefused(try box.repo.createTag(arena, "heads/main", null, null), git.invalid_tag);
    try expectRefused(try box.repo.createTag(arena, "FETCH_HEAD", null, null), git.invalid_tag);
    try expectOk(try box.repo.createTag(arena, "release/1.0", null, null));

    _ = try box.commit("c.txt", "later\n", "later");
    const undone = try box.commit("d.txt", "to undo\n", "to undo");
    _ = try box.run(&.{ "tag", undone[0..7], first });
    try expectOk(try box.repo.revert(arena, undone[0..7]));
    try testing.expect(!box.exists("d.txt"));
    try testing.expect(box.exists("a.txt"));
}

test "a tag that alone holds its commits is not deleted" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    _ = try box.commit("a.txt", "one\n", "one");
    _ = try box.run(&.{ "switch", "--quiet", "--create", "side" });
    _ = try box.commit("b.txt", "two\n", "two");
    try expectOk(try box.repo.createTag(arena, "v1", null, null));
    try expectOk(try box.repo.createTag(arena, "also", "main", null));
    _ = try box.run(&.{ "switch", "--quiet", "main" });
    _ = try box.run(&.{ "branch", "--quiet", "-D", "side" });

    try expectRefused(try box.repo.deleteTag(arena, "v1"), git.tag_holds);
    try testing.expectEqual(2, (try box.repo.tags(arena)).len);
    try expectOk(try box.repo.deleteTag(arena, "also"));
}

fn ignoredSetup(box: *Sandbox) ![]const u8 {
    _ = try box.commit("a.txt", "one\n", "one");
    const tracked = try box.commit("cache.dat", "tracked\n", "track env");
    _ = try box.run(&.{ "rm", "--quiet", "--cached", "cache.dat" });
    try box.write(".gitignore", "cache.dat\n");
    _ = try box.run(&.{ "add", ".gitignore" });
    _ = try box.run(&.{ "commit", "--quiet", "-m", "ignore env" });
    try box.write("cache.dat", "MINE\n");
    return tracked;
}

test "going back and a new branch refuse to replace an ignored file" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    const tracked = try ignoredSetup(&box);

    const back = try box.repo.moveBack(arena, tracked);
    try testing.expect(!back.ok);
    try testing.expect(std.mem.find(u8, back.text, "cache.dat is an ignored file") != null);
    try testing.expect(!(try box.repo.createBranch(arena, "old", tracked)).ok);
    try testing.expectEqualStrings("MINE\n", try box.read("cache.dat"));
    try testing.expectEqualStrings("main", try box.run(&.{ "branch", "--show-current" }));
}

test "pick refuses when a root commit or a changed file would replace an ignored file" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    const tracked = try ignoredSetup(&box);
    _ = try box.run(&.{ "branch", "--quiet", "older", tracked });
    _ = try box.run(&.{ "worktree", "add", "--quiet", "../other-for-pick", "older" });
    defer box.tmp.parent_dir.deleteTree(testing.io, "other-for-pick") catch {};
    const other = try std.fs.path.join(arena, &.{ box.root, "..", "other-for-pick" });
    try std.Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = try std.fs.path.join(arena, &.{ other, "cache.dat" }), .data = "changed there\n" });
    _ = try git.run(arena, testing.io, other, &.{ "git", "commit", "--quiet", "-am", "change env" });
    const changing = std.mem.trim(u8, try git.run(arena, testing.io, other, &.{ "git", "rev-parse", "HEAD" }), "\r\n");

    const outcome = try box.repo.pick(arena, changing);
    try testing.expect(!outcome.ok);
    try testing.expect(std.mem.find(u8, outcome.text, "cache.dat is an ignored file") != null);
    try testing.expectEqualStrings("MINE\n", try box.read("cache.dat"));

    const tree = try box.run(&.{ "rev-parse", try std.fmt.allocPrint(arena, "{s}^{{tree}}", .{tracked}) });
    const root = try box.run(&.{ "commit-tree", "-m", "root", tree });
    const rooted = try box.repo.pick(arena, root);
    try testing.expect(!rooted.ok);
    try testing.expect(std.mem.find(u8, rooted.text, "is an ignored file") != null);
    try testing.expectEqualStrings("MINE\n", try box.read("cache.dat"));
}

test "a merge refuses to turn an ignored file into a folder" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    _ = try box.commit(".gitignore", "build\n", "base");
    _ = try box.run(&.{ "switch", "--quiet", "--create", "side" });
    try box.tmp.dir.createDirPath(testing.io, "build");
    try box.write("build/out.txt", "theirs\n");
    _ = try box.run(&.{ "add", "--force", "build/out.txt" });
    _ = try box.run(&.{ "commit", "--quiet", "-m", "add build" });
    _ = try box.run(&.{ "switch", "--quiet", "main" });
    try box.tmp.dir.deleteTree(testing.io, "build");
    try box.write("build", "MINE\n");
    _ = try box.commit("a.txt", "one\n", "mine");

    const outcome = try box.repo.mergeBranch(arena, "side");
    try testing.expect(!outcome.ok);
    try testing.expect(std.mem.find(u8, outcome.text, "build is an ignored file") != null);
    try testing.expectEqualStrings("MINE\n", try box.read("build"));
}

test "going back and a commit of chosen lines refuse when staged content differs from the files" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    _ = try box.commit("a.txt", ten_lines, "base");
    _ = try box.commit("b.txt", "one\n", "second");
    try box.write("b.txt", "staged\n");
    _ = try box.run(&.{ "add", "b.txt" });
    try box.write("b.txt", "in the folder\n");
    try box.write("a.txt", both_ends);

    try expectRefused(try box.repo.moveBack(arena, "HEAD~1"), git.staged_apart);
    const ids = try hunkIds(arena, box.repo);
    try expectRefused(try box.repo.commitSelection(arena, "part", &.{"a.txt"}, ids[0..1]), git.staged_apart);
    try testing.expectEqualStrings("staged", try box.run(&.{ "show", ":b.txt" }));
}

test "two equal blocks of lines in one file are left out together" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    const block = "a\nb\nc\ntarget\nd\ne\nf\n";
    const changed = "a\nb\nc\nchanged\nd\ne\nf\n";
    const gap = "1\n2\n3\n4\n5\n6\n7\n8\n9\n";
    _ = try box.commit("a.txt", block ++ gap ++ block ++ gap ++ "end\n", "base");
    try box.write("a.txt", changed ++ gap ++ changed ++ gap ++ "end changed\n");

    const ids = try hunkIds(arena, box.repo);
    try testing.expectEqual(3, ids.len);
    try testing.expectEqual(ids[0], ids[1]);
    try expectOk(try box.repo.commitSelection(arena, "only the end", &.{"a.txt"}, ids[0..1]));
    try testing.expectEqualStrings(block ++ gap ++ block ++ gap ++ "end changed", try box.run(&.{ "show", "HEAD:a.txt" }));
    try testing.expectEqualStrings(changed ++ gap ++ changed ++ gap ++ "end changed\n", try box.read("a.txt"));
}

test "a text conversion filter does not reach a commit of chosen lines" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    _ = try box.run(&.{ "config", "diff.upper.textconv", "tr a-z A-Z <" });
    _ = try box.commit(".gitattributes", "a.txt diff=upper\n", "attributes");
    _ = try box.commit("a.txt", ten_lines, "base");
    try box.write("a.txt", both_ends);

    const ids = try hunkIds(arena, box.repo);
    try testing.expectEqual(2, ids.len);
    try expectOk(try box.repo.commitSelection(arena, "the end", &.{"a.txt"}, ids[0..1]));
    try testing.expect(std.mem.endsWith(u8, try box.run(&.{ "show", "HEAD:a.txt" }), "19\ntwenty"));
}

test "a date far in the future does not break the day" {
    try testing.expectEqualStrings("9999-12-31", &git.dayOf(253402300800));
    try testing.expectEqualStrings("9999-12-31", &git.dayOf(std.math.maxInt(i64)));
    try testing.expectEqualStrings("1970-01-01", &git.dayOf(-5));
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

test "push sends the branch although tags are named HEAD and like the branch ref" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    var remote = testing.tmpDir(.{});
    defer remote.cleanup();
    const bare = try remote.dir.realPathFileAlloc(testing.io, ".", arena);
    _ = try git.run(arena, testing.io, bare, &.{ "git", "init", "--quiet", "--bare" });
    const first = try box.commit("a.txt", "one\n", "one");
    const second = try box.commit("a.txt", "two\n", "two");
    _ = try box.run(&.{ "remote", "add", "origin", bare });
    _ = try box.run(&.{ "update-ref", "refs/tags/HEAD", first });
    _ = try box.run(&.{ "update-ref", "refs/tags/refs/heads/main", first });

    try expectOk(try box.repo.push(arena, "main", false));
    const there = std.mem.trim(u8, try git.run(arena, testing.io, bare, &.{ "git", "rev-parse", "refs/heads/main" }), "\r\n");
    try testing.expectEqualStrings(second, there);
    try testing.expectEqualStrings("origin", try box.run(&.{ "config", "branch.main.remote" }));
    try testing.expectEqualStrings("refs/heads/main", try box.run(&.{ "config", "branch.main.merge" }));
}

test "resolveConflict settles a binary file, leaves a half settled one alone and undoes a write that fails" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    _ = try box.commit("img.bin", "a\x00base\n", "binary base");
    try startConflict(&box);
    _ = try box.run(&.{ "merge", "--abort" });
    _ = try box.run(&.{ "switch", "--quiet", "side" });
    _ = try box.commit("img.bin", "a\x00theirs\n", "their binary");
    _ = try box.commit("two.txt", "1\n2\n3\n4\n5\n6\n7\n8\n9\n", "two base on side");
    _ = try box.run(&.{ "switch", "--quiet", "main" });
    _ = try box.commit("img.bin", "a\x00mine\n", "my binary");
    try testing.expect(!(try box.repo.mergeBranch(arena, "side")).ok);

    try expectOk(try box.repo.resolveConflict(arena, "img.bin", .theirs));
    try testing.expectEqualStrings("a\x00theirs\n", try box.read("img.bin"));

    const marked = try box.read("a.txt");
    try box.write("a.txt", try std.mem.concat(arena, u8, &.{ marked, "added by hand\n" }));
    try expectRefused(try box.repo.resolveConflict(arena, "a.txt", .mine), git.half_settled);
    try testing.expect(std.mem.endsWith(u8, try box.read("a.txt"), "added by hand\n"));
    _ = try box.run(&.{ "checkout", "--merge", "--", "a.txt" });
    const again = try box.read("a.txt");
    try testing.expect(std.mem.find(u8, again, "added by hand") == null);
    try testing.expectEqual(std.mem.count(u8, marked, "<<<<<<< "), std.mem.count(u8, again, "<<<<<<< "));

    try box.tmp.dir.deleteFile(testing.io, "a.txt");
    try box.tmp.dir.createDirPath(testing.io, "a.txt");
    try box.write("a.txt/notes", "mine\n");
    try expectRefused(try box.repo.resolveConflict(arena, "a.txt", .mine), git.no_lines);
    try testing.expectEqualStrings("mine\n", try box.read("a.txt/notes"));
    try testing.expect((try box.run(&.{ "ls-files", "--unmerged", "--", "a.txt" })).len > 0);
}

fn twoConflicts(box: *Sandbox) !void {
    const base = "top\nA\n3\n4\n5\n6\n7\n8\n9\nB\nend\n";
    _ = try box.commit("f.txt", base, "base");
    _ = try box.run(&.{ "switch", "--quiet", "--create", "side" });
    _ = try box.commit("f.txt", "top\nA theirs\n3\n4\n5\n6\n7\n8\n9\nB theirs\nend\n", "theirs");
    _ = try box.run(&.{ "switch", "--quiet", "main" });
    _ = try box.commit("f.txt", "top\nA mine\n3\n4\n5\n6\n7\n8\n9\nB mine\nend\n", "mine");
    try testing.expect(!(try box.repo.mergeBranch(box.arena, "side")).ok);
}

test "resolveConflict refuses a file where one of two conflicts is already settled by hand" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    try twoConflicts(&box);

    const marked = try box.read("f.txt");
    const first_end = std.mem.find(u8, marked, ">>>>>>> side\n").? + ">>>>>>> side\n".len;
    const first_start = std.mem.find(u8, marked, "<<<<<<< ").?;
    const edited = try std.mem.concat(arena, u8, &.{ marked[0..first_start], "A merged by hand\n", marked[first_end..] });
    try box.write("f.txt", edited);
    try expectRefused(try box.repo.resolveConflict(arena, "f.txt", .theirs), git.half_settled);
    try testing.expectEqualStrings(edited, try box.read("f.txt"));

    try box.write("f.txt", marked);
    try expectOk(try box.repo.resolveConflict(arena, "f.txt", .theirs));
    try testing.expectEqualStrings("top\nA theirs\n3\n4\n5\n6\n7\n8\n9\nB theirs\nend\n", try box.read("f.txt"));
}

test "undo and restoring a stash refuse to replace an ignored file, also one that differs only in case" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    _ = try box.commit("a.txt", "one\n", "one");
    _ = try box.run(&.{ "config", "core.ignorecase", "false" });
    _ = try box.run(&.{ "config", "core.precomposeunicode", "true" });
    _ = try box.commit("Out.dat", "v1\n", "track");
    const changing = try box.commit("Out.dat", "v2\n", "change");
    _ = try box.run(&.{ "rm", "--quiet", "--cached", "Out.dat" });
    try box.write(".gitignore", "*.dat\n");
    _ = try box.run(&.{ "add", ".gitignore" });
    _ = try box.run(&.{ "commit", "--quiet", "-m", "ignore" });
    try box.tmp.dir.deleteFile(testing.io, "Out.dat");
    try box.write("out.dat", "MINE\n");
    const same_file = box.exists("Out.dat");

    const undone = try box.repo.revert(arena, changing);
    try testing.expect(!undone.ok);
    if (same_file) try testing.expect(std.mem.find(u8, undone.text, "is an ignored file") != null);
    try testing.expectEqualStrings("MINE\n", try box.read("out.dat"));

    const back = try box.repo.moveBack(arena, changing);
    if (same_file) try testing.expect(!back.ok);
    try testing.expectEqualStrings("MINE\n", try box.read("out.dat"));
}

test "resolveConflict knows a file Git wrote in another conflict style" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    try startConflict(&box);
    _ = try box.run(&.{ "checkout", "--conflict=diff3", "--", "a.txt" });
    try testing.expect(std.mem.find(u8, try box.read("a.txt"), "|||||||") != null);
    const marked = try box.read("a.txt");
    try box.write("a.txt", try std.mem.concat(arena, u8, &.{ marked, "added by hand\n" }));
    try expectRefused(try box.repo.resolveConflict(arena, "a.txt", .mine), git.half_settled);
    try box.write("a.txt", marked);
    try expectOk(try box.repo.resolveConflict(arena, "a.txt", .mine));
    try testing.expectEqualStrings("top by them\nbase\nmine\n", try box.read("a.txt"));
}

fn openHere(arena: Allocator, env: *const std.process.Environ.Map, path: []const u8) !git.Repo {
    var found = try git.Repo.open(arena, testing.io, env, path);
    found.env = env;
    return found;
}

test "open finds the repository without asking Git and agrees with Git" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    _ = try box.commit("a.txt", "one\n", "feat: one");
    try box.tmp.dir.createDirPath(testing.io, "deep/er");
    var env = try testing.environ.createMap(arena);

    const top = try openHere(arena, &env, box.root);
    try testing.expectEqualStrings(try box.run(&.{ "rev-parse", "--show-toplevel" }), top.root);
    try testing.expectEqualStrings(try box.run(&.{ "rev-parse", "--absolute-git-dir" }), top.home.?);

    const nested = try openHere(arena, &env, try std.fs.path.join(arena, &.{ box.root, "deep", "er" }));
    try testing.expectEqualStrings(top.root, nested.root);
    try testing.expectEqualStrings(top.home.?, try nested.gitDir(arena));

    try testing.expectError(error.NotARepository, git.Repo.open(arena, testing.io, &env, try std.fs.path.join(arena, &.{ box.root, ".git" })));
}

test "open follows the pointer of a linked worktree" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    _ = try box.commit("a.txt", "one\n", "feat: one");
    _ = try box.run(&.{ "worktree", "add", "--quiet", "-b", "side", "linked" });
    var env = try testing.environ.createMap(arena);
    const linked_path = try std.fs.path.join(arena, &.{ box.root, "linked" });

    const linked = try openHere(arena, &env, linked_path);
    try testing.expectEqualStrings(linked_path, linked.root);
    const asked = try git.run(arena, testing.io, linked_path, &.{ "git", "rev-parse", "--absolute-git-dir" });
    try testing.expectEqualStrings(std.mem.trim(u8, asked, "\r\n"), linked.home.?);

    _ = try box.run(&.{ "stash", "list" });
    try box.write("linked/a.txt", "two\n");
    _ = try git.run(arena, testing.io, linked_path, &.{ "git", "stash", "push", "--quiet" });
    const seen = try linked.overview(arena);
    try testing.expectEqual(@as(usize, 1), seen.stashes.len);
    try testing.expectEqualStrings("side", seen.worktree.branch.?);
}

test "open leaves the decision to Git when the environment steers it, in a bare repository and in a broken one" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    _ = try box.commit("a.txt", "one\n", "feat: one");
    var env = try testing.environ.createMap(arena);

    _ = try box.run(&.{ "init", "--quiet", "--bare", "store.git" });
    try testing.expectError(error.NotARepository, git.Repo.open(arena, testing.io, &env, try std.fs.path.join(arena, &.{ box.root, "store.git" })));

    try box.tmp.dir.createDirPath(testing.io, "broken/.git");
    const broken = try openHere(arena, &env, try std.fs.path.join(arena, &.{ box.root, "broken" }));
    try testing.expectEqualStrings(box.root, broken.root);
    try testing.expect(broken.home == null);

    try testing.expect((try openHere(arena, &env, box.root)).home != null);
    try env.put("GIT_TEST_ASSUME_DIFFERENT_OWNER", "1");
    const steered = try openHere(arena, &env, box.root);
    try testing.expect(steered.home == null);
    try testing.expectEqualStrings(box.root, steered.root);
}

test "a repository found without Git sees stashes and a merge exactly as Git does" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    var env = try testing.environ.createMap(arena);
    try startConflict(&box);
    const found = try openHere(arena, &env, box.root);

    const merging = try found.snapshot(arena, 50, .everything);
    try testing.expect(merging.merge.active);
    try testing.expectEqual(@as(usize, 0), merging.stashes.len);
    try testing.expectEqualStrings(found.home.?, merging.git_dir.?);

    _ = try box.run(&.{ "merge", "--abort" });
    try testing.expect(!(try found.mergeState(arena)).active);

    try box.write("a.txt", "kept for later\n");
    _ = try box.run(&.{ "stash", "push", "--quiet" });
    try testing.expectEqual(@as(usize, 1), (try found.snapshot(arena, 50, .first_frame)).stashes.len);
    _ = try box.run(&.{ "pack-refs", "--all" });
    try testing.expectEqual(@as(usize, 1), (try found.overview(arena)).stashes.len);
    _ = try box.run(&.{ "stash", "drop", "--quiet" });
    try testing.expectEqual(@as(usize, 0), (try found.overview(arena)).stashes.len);
}

test "the snapshot reads branches, remote branches and the remote's main branch from one listing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    const head = try box.commit("a.txt", "one\n", "feat: one");
    _ = try box.run(&.{ "update-ref", "refs/remotes/origin/main", head });
    _ = try box.run(&.{ "update-ref", "refs/remotes/origin/feature/far", head });
    _ = try box.run(&.{ "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main" });
    _ = try box.run(&.{ "branch", "quiet" });

    const loaded = try box.repo.snapshot(arena, 50, .everything);
    const local = try box.repo.branches(arena);
    const remote = try box.repo.remoteBranches(arena, local);
    try testing.expectEqual(local.len, loaded.branches.len);
    for (local, loaded.branches) |want, got| {
        try testing.expectEqualStrings(want.name, got.name);
        try testing.expectEqualStrings(want.hash, got.hash);
        try testing.expectEqual(want.current, got.current);
    }
    try testing.expectEqual(remote.len, loaded.remotes.len);
    for (remote, loaded.remotes) |want, got| try testing.expectEqualStrings(want.name, got.name);

    var known = box.repo;
    known.remote_heads = loaded.remote_heads;
    try testing.expectEqualStrings((try box.repo.mainBranch(arena, "origin")).?, (try known.mainBranch(arena, "origin")).?);

    const listed = try box.repo.listing(arena);
    try testing.expectEqual(local.len, listed.local.len);
    try testing.expectEqual(remote.len, listed.remote_only.len);
    try testing.expectEqual(@as(usize, 1), listed.worktrees.len);
}

test "search stops at the first page when it already has enough and reads on when it has not" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    _ = try box.commit("a.txt", "one\n", "feat: needle at the bottom");
    var stream: std.ArrayList(u8) = .empty;
    for (0..320) |index| {
        try stream.print(arena, "commit refs/heads/main\ncommitter Ada Example <ada@example.com> {d} +0000\ndata 9\nfiller {d:0>2}\n", .{ 1700000000 + index, index % 100 });
        if (index == 0) try stream.appendSlice(arena, "from refs/heads/main^0\n");
        try stream.append(arena, '\n');
    }
    try box.write("stream", stream.items);
    _ = try git.run(arena, testing.io, box.root, &.{ "sh", "-c", "git fast-import --quiet --force < stream" });
    _ = try box.run(&.{ "reset", "--quiet", "--hard", "main" });
    _ = try box.commit("a.txt", "two\n", "feat: needle on top");

    const first = try box.repo.search(arena, "needle", 3000, 1);
    try testing.expectEqual(@as(usize, 1), first.len);
    try testing.expectEqualStrings("feat: needle on top", first[0].subject);

    const both = try box.repo.search(arena, "needle", 3000, 5);
    try testing.expectEqual(@as(usize, 2), both.len);
    try testing.expectEqualStrings("feat: needle at the bottom", both[1].subject);

    const touched = try box.repo.touching(arena, "a.txt", 3000);
    try testing.expectEqual(@as(usize, 2), touched.hashes.len);
    try testing.expectEqual(@as(usize, 322), touched.commits.len);
}

test "a repository found without Git lists tags and worktrees exactly as Git does" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    var env = try testing.environ.createMap(arena);
    const head = try box.commit("a.txt", "one\n", "feat: one");
    const found = try openHere(arena, &env, box.root);

    try testing.expectEqual(@as(usize, 0), (try found.tags(arena)).len);
    _ = try box.run(&.{ "tag", "v1" });
    try testing.expectEqual(@as(usize, 1), (try found.tags(arena)).len);
    _ = try box.run(&.{ "pack-refs", "--all" });
    try testing.expectEqualStrings("v1", (try found.tags(arena))[0].name);

    const alone = try found.listing(arena);
    const asked = try box.repo.worktrees(arena);
    try testing.expectEqual(@as(usize, 1), alone.worktrees.len);
    try testing.expectEqualStrings(asked[0].path, alone.worktrees[0].path);
    try testing.expectEqualStrings(head, alone.worktrees[0].head);
    try testing.expectEqualStrings(asked[0].head, alone.worktrees[0].head);
    try testing.expectEqualStrings(asked[0].branch.?, alone.worktrees[0].branch.?);

    _ = try box.run(&.{ "worktree", "add", "--quiet", "-b", "side", "linked" });
    try testing.expectEqual(@as(usize, 2), (try found.listing(arena)).worktrees.len);
}

test "logOfFile returns the commits of one file in the order of the log" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    _ = try box.commit("a.txt", "one\n", "feat: one");
    _ = try box.commit("b.txt", "other\n", "feat: other file");
    const last = try box.commit("a.txt", "two\n", "feat: two");
    try box.write("a[1].txt", "odd name\n");
    _ = try box.run(&.{ "add", "--", "a[1].txt" });
    _ = try box.run(&.{ "commit", "--quiet", "-m", "feat: odd name" });

    const both = try box.repo.logOfFile(arena, "a.txt", 20);
    try testing.expectEqual(@as(usize, 2), both.len);
    try testing.expectEqualStrings(last, both[0].hash);
    try testing.expectEqualStrings("feat: one", both[1].subject);
    try testing.expectEqual(@as(usize, 1), (try box.repo.logOfFile(arena, "a.txt", 1)).len);
    try testing.expectEqual(@as(usize, 1), (try box.repo.logOfFile(arena, "a[1].txt", 20)).len);
    try testing.expectEqual(@as(usize, 0), (try box.repo.logOfFile(arena, "missing.txt", 20)).len);
}

test "a tape survives the file, keeps the first commits only and refuses what it did not write" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var tape: git.Tape = .{};
    tape.set(.status, "# branch.head main\n");
    tape.set(.note, &.{ 1, 2, 3 });
    var log: std.ArrayList(u8) = .empty;
    for (0..git.Tape.commits + 5) |index| try log.print(arena, "{d:0>40}\x00\x00Ada Example\x002 days ago\x002026-01-01\x00\x00subject\x00\n", .{index});
    tape.set(.log, log.items);

    const bytes = try tape.encode(arena);
    const back = git.Tape.decode(bytes).?;
    try testing.expectEqualStrings("# branch.head main\n", back.get(.status));
    try testing.expectEqualSlices(u8, &.{ 1, 2, 3 }, back.get(.note));
    try testing.expectEqual(@as(usize, git.Tape.commits), (try git.parseLog(arena, back.get(.log))).len);

    try testing.expect(git.Tape.decode("") == null);
    try testing.expect(git.Tape.decode(bytes[0 .. bytes.len - 1]) == null);
    try testing.expect(git.Tape.decode(try std.mem.concat(arena, u8, &.{ bytes, "x" })) == null);
    try testing.expect(git.Tape.decode(try std.mem.concat(arena, u8, &.{ "other ", bytes })) == null);
    const huge = try std.mem.replaceOwned(u8, arena, bytes, "19\n# branch", "99999999999999999999999\n# branch");
    try testing.expect(git.Tape.decode(huge) == null);
}

test "a snapshot played back from its tape shows what the live one showed" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var box: Sandbox = try .init(arena);
    defer box.deinit();
    var env = try testing.environ.createMap(arena);
    _ = try box.commit("a.txt", "one\n", "feat: one");
    _ = try box.commit("a.txt", "two\n", "feat: two");
    _ = try box.run(&.{ "branch", "side" });
    try box.write("a.txt", "three\n");
    try box.write("new.txt", "fresh\nfile\n");
    _ = try box.run(&.{ "config", "gitte.forge", "only-in-the-settings" });
    const found = try openHere(arena, &env, box.root);

    try testing.expect((try found.snapshot(arena, 50, .first_frame)).tape == null);
    const live = try found.snapshot(arena, 50, .everything);
    live.tape.?.save(arena, testing.io, found.home.?);
    const tape = git.Tape.load(arena, testing.io, found.home.?).?;

    _ = try box.commit("a.txt", "four\n", "feat: made after the tape");
    const played = try found.snapshotFrom(arena, 50, .first_frame, tape);
    try testing.expect(played.replayed);
    try testing.expect(played.tape == null);
    try testing.expectEqual(live.commits.len, played.commits.len);
    try testing.expectEqualStrings(live.commits[0].hash, played.commits[0].hash);
    try testing.expectEqual(live.branches.len, played.branches.len);
    try testing.expectEqualStrings(live.worktrees[0].branch.?, played.worktrees[0].branch.?);
    try testing.expectEqual(live.worktrees[0].status.changes, played.worktrees[0].status.changes);
    try testing.expectEqual(live.changes.?.files.len, played.changes.?.files.len);
    try testing.expectEqualStrings(live.head.?.message, played.head.?.message);
    try testing.expectEqualStrings("", played.config.?);
    try testing.expect(std.mem.find(u8, live.config.?, "only-in-the-settings") != null);
    try testing.expect(std.mem.find(u8, try live.tape.?.encode(arena), "only-in-the-settings") == null);

    const fresh = try found.snapshotFrom(arena, 50, .everything, tape);
    try testing.expect(!fresh.replayed);
    try testing.expectEqualStrings("feat: made after the tape", fresh.commits[0].subject);

    try testing.expect(!(try box.repo.snapshotFrom(arena, 50, .first_frame, tape)).replayed);
}
