"""Exercise the private forge request builder against a loopback-only HTTP stub."""

import http.server
import os
from pathlib import Path
import subprocess
import tempfile
import threading


class Stub(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        print("Authorization header count", len(self.headers.get_all("Authorization", [])))
        print("Expected Accept header", self.headers.get("Accept") == "application/json")
        print("Expected Authorization header",
              self.headers.get_all("Authorization") == ["Bearer placeholder"])
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"[]")

    def log_message(self, *args):
        pass


probe = """
test "offline audit of forge headers" {
    var map = std.process.Environ.Map.init(std.testing.allocator);
    defer map.deinit();
    try map.put("GITLAB_HOST", "git.example.invalid");
    try map.put("GITLAB_TOKEN", "placeholder");
    for ([_][]const u8{ "git.example.invalid", "gitlab.com", "other.example.invalid" }) |host| {
        const selected = envToken(&map, .{ .kind = .gitlab, .host = host, .path = "demo/repo" });
        std.debug.print("{s} selected={}\\n", .{ host, selected != null });
    }

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var client: std.http.Client = .{ .allocator = arena.allocator(), .io = std.testing.io };
    defer client.deinit();
    const result = get(arena.allocator(), &client, "http://127.0.0.1:PORT/", .gitlab, "placeholder");
    try std.testing.expect(result == .body);
}
"""

if __name__ == "__main__":
    source = Path(__file__).resolve().parents[2] / "src" / "forge.zig"
    with tempfile.TemporaryDirectory(prefix="gitte-headers-") as directory:
        with http.server.HTTPServer(("127.0.0.1", 0), Stub) as server:
            path = Path(directory) / "forge.zig"
            path.write_text(source.read_text() + probe.replace("PORT", str(server.server_port)))
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                subprocess.run(["zig", "test", str(path), "--test-filter", "offline audit"],
                               cwd=directory, check=True, timeout=180,
                               env=dict(PATH=os.environ["PATH"], HOME=directory,
                                        ZIG_GLOBAL_CACHE_DIR=os.environ.get(
                                            "ZIG_GLOBAL_CACHE_DIR", directory + "/cache")))
            finally:
                server.shutdown()
                thread.join()
