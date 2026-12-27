"""Offline observations for the gitte 0.3.2 audit. Run with a local gitte binary."""

import json
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import time


def git(repo, *args):
    return subprocess.check_output(["git", *args], cwd=repo, env=env).decode().strip()


def fixture(name, *files):
    repo = root / name
    repo.mkdir()
    git(repo, "init", "-q", "-b", "main")
    git(repo, "config", "user.name", "Audit")
    git(repo, "config", "user.email", "audit@example.invalid")
    for path in files:
        (repo / path).write_bytes(b"base\n")
    git(repo, "add", "-A")
    git(repo, "commit", "-qm", "base")
    return repo


def gitte(repo, *args, extra_env=None):
    return json.loads(subprocess.check_output(
        [binary, *args, "--json"], cwd=repo, env={**env, **(extra_env or {})}
    ))


def observe():
    repo = fixture("publish", "code")
    for name in ("origin", "archive"):
        destination = root / f"{name}.git"
        git(repo, "init", "-q", "--bare", str(destination))
        git(repo, "remote", "add", name, str(destination))
    git(repo, "config", "remote.pushDefault", "origin")
    gitte(repo, "push")
    print("first push to", [name for name in ("origin", "archive")
                            if git(root / f"{name}.git", "branch", "--list", "main")])

    repo = fixture("selection", "selected", "other")
    before = git(repo, "rev-parse", "HEAD")
    (repo / "other").write_bytes(b"staged\n")
    git(repo, "add", "other")
    (repo / "selected").write_bytes(b"wanted\n")
    gitte(repo, "commit", "--amend", "selected")
    print("amend changed", git(repo, "diff", "--name-only", before, "HEAD").splitlines())
    print("still staged", git(repo, "diff", "--cached", "--name-only").splitlines())

    repo = fixture("literal", "note[1].txt", "note1.txt")
    for name in ("note[1].txt", "note1.txt"):
        (repo / name).write_bytes(b"changed\n")
    gitte(repo, "commit", "-m", "selection", "note[1].txt")
    print("literal commit changed", git(repo, "diff", "--name-only", "HEAD^", "HEAD").splitlines())

    repo = fixture("paths", "old.txt", "café.txt")
    git(repo, "mv", "old.txt", "new.txt")
    (repo / "café.txt").write_bytes(b"changed\n")
    print("reported paths", [f["path"] for f in gitte(repo, "status")["changes"]])

    repo = root / "initial"
    repo.mkdir()
    git(repo, "init", "-q", "-b", "main")
    (repo / "first").write_bytes(b"first\n")
    git(repo, "add", "first")
    print("before first commit", git(repo, "status", "--short"),
          "status", gitte(repo, "status")["changes"], "diff", gitte(repo, "diff")["files"])

    repo = fixture("review", "code")
    comments = repo / ".git" / "gitte" / "review.jsonl"
    comments.parent.mkdir()
    row = json.dumps(dict(file="code", line=1, text="x" * 1024)) + "\n"
    for count in (1, 4096):
        comments.write_text(row * count)
        result = subprocess.run([binary, "review", "--json"], cwd=repo, env=env, stdout=subprocess.PIPE)
        answer = json.loads(result.stdout)
        print("review rows", count, "returned", len(answer.get("comments", [])),
              "error" if "error" in answer else "ok")


def measure(repo, label, *args):
    trace = root / "trace.jsonl"
    trace.write_bytes(b"")
    result = gitte(repo, *args, extra_env={"GIT_TRACE2_EVENT": str(trace)})
    starts = [event["argv"] for event in map(json.loads, trace.read_text().splitlines())
              if event["event"] == "start"]
    count = len(result["changes"] if args[0] == "status" else result["files"])
    times, peaks = [], []
    for _ in range(5):
        start = time.perf_counter()
        with subprocess.Popen([binary, *args, "--json"], cwd=repo, env=env,
                              stdout=subprocess.DEVNULL) as child:
            _, status, usage = os.wait4(child.pid, 0)
            child.returncode = os.waitstatus_to_exitcode(status)
            if child.returncode:
                raise RuntimeError((label, child.returncode))
        times.append((time.perf_counter() - start) * 1000)
        peaks.append(usage.ru_maxrss / (1048576 if sys.platform == "darwin" else 1024))
    print(label, *args, "files", count, "starts", len(starts),
          "no-index", sum("--no-index" in argv for argv in starts),
          "ms", round(statistics.median(times), 1), "MiB", round(statistics.median(peaks), 1),
          flush=True)


def benchmark():
    repo = fixture("worktrees", "code")
    measure(repo, "1 checkout", "status")
    for i in range(1, 8):
        git(repo, "worktree", "add", "-q", "--detach", str(root / f"wt{i}"), "HEAD")
    measure(repo, "8 checkouts", "status")

    repo = fixture("files", "code")
    (repo / "code").write_bytes(b"edited\n")
    for count in (0, 25, 100):
        for i in range(count):
            (repo / f"file{i}").write_bytes(b"added\n")
        for args in (("status",), ("diff",), ("diff", "--", "code")):
            measure(repo, f"{count} untracked", *args)

    repo = fixture("lines", "code", "large")
    (repo / "code").write_bytes(b"edited\n")
    for lines in (10000, 100000):
        (repo / "large").write_bytes(b"new line\n" * lines)
        for args in (("status",), ("diff",), ("diff", "--", "code")):
            measure(repo, f"{lines} lines", *args)

    repo = fixture("notifications", "code")
    channel = repo / ".git" / "gitte"
    channel.mkdir()
    for count in (1, 3):
        for i in range(count):
            (channel / f"{i + 1}.open").touch()
        start = time.perf_counter()
        result = subprocess.run([binary, "reload", "--json"], cwd=repo, env=env,
                                stdout=subprocess.PIPE, timeout=20)
        elapsed = time.perf_counter() - start
        print("stale instances", count, "seconds", round(elapsed, 2), json.loads(result.stdout))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Pass the path to the gitte binary")
    binary = Path(sys.argv[1]).resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="gitte-audit-") as directory:
        root = Path(directory).resolve()
        env = dict(PATH=os.environ["PATH"], HOME=str(root), GIT_CONFIG_NOSYSTEM="1",
                   GIT_CONFIG_GLOBAL=os.devnull, LC_ALL="C", GIT_ALLOW_PROTOCOL="file")
        observe()
        benchmark()
