const std = @import("std");
const text_rules = @import("text.zig");
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub const Kind = enum { github, gitlab };

pub const Remote = struct {
    kind: Kind,
    host: []const u8,
    path: []const u8,

    pub fn owner(self: Remote) []const u8 {
        const slash = std.mem.findScalar(u8, self.path, '/') orelse return self.path;
        return self.path[0..slash];
    }
};

pub const Pipeline = enum { none, running, passed, failed, canceled };

pub const Request = struct {
    number: u32,
    title: []const u8,
    url: []const u8,
    draft: bool = false,
};

pub const Status = struct {
    kind: Kind,
    host: []const u8,
    pipeline: Pipeline = .none,
    request: ?Request = null,

    pub fn sign(self: Status) []const u8 {
        return if (self.kind == .gitlab) "!" else "#";
    }

    pub fn requestName(self: Status) []const u8 {
        return if (self.kind == .gitlab) "merge request" else "pull request";
    }

    pub fn pipelineText(self: Status) []const u8 {
        return switch (self.pipeline) {
            .none => "",
            .running => "running",
            .passed => "passed",
            .failed => "failed",
            .canceled => "canceled",
        };
    }
};

pub const Error = error{ NoRemote, NotReachable, NoLogin, LoginRefused, NotFound } || Allocator.Error || Io.Cancelable;

pub fn parseRemote(url: []const u8, forced: ?Kind) ?Remote {
    var rest = std.mem.trim(u8, url, " \r\n\t");
    var host: []const u8 = "";
    var keep_port = false;
    if (std.mem.cutPrefix(u8, rest, "https://")) |tail| {
        rest = tail;
        keep_port = true;
    } else if (std.mem.cutPrefix(u8, rest, "ssh://")) |tail| {
        rest = tail;
    } else if (std.mem.find(u8, rest, "://") != null) {
        return null;
    } else {
        const colon = std.mem.findScalar(u8, rest, ':') orelse return null;
        host = rest[0..colon];
        rest = rest[colon + 1 ..];
    }
    if (host.len == 0) {
        const slash = std.mem.findScalar(u8, rest, '/') orelse return null;
        host = rest[0..slash];
        rest = rest[slash + 1 ..];
    }
    if (std.mem.findScalarLast(u8, host, '@')) |at| host = host[at + 1 ..];
    if (!keep_port) {
        if (std.mem.findScalar(u8, host, ':')) |colon| host = host[0..colon];
    }
    var path = std.mem.trim(u8, rest, "/");
    if (std.mem.cutSuffix(u8, path, ".git")) |short| path = short;
    if (host.len == 0 or path.len == 0 or std.mem.findScalar(u8, path, '/') == null) return null;
    for (host) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '.' and byte != '-' and byte != ':') return null;
    }
    const kind: Kind = forced orelse if (std.ascii.eqlIgnoreCase(host, "github.com")) .github else .gitlab;
    return .{ .kind = kind, .host = host, .path = path };
}

fn unreserved(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '-' or byte == '.' or byte == '_' or byte == '~';
}

fn encode(arena: Allocator, raw: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (raw) |byte| {
        if (unreserved(byte)) try out.append(arena, byte) else try out.print(arena, "%{X:0>2}", .{byte});
    }
    return out.items;
}

pub fn pipelineUrl(arena: Allocator, remote: Remote, head: []const u8) Allocator.Error![]const u8 {
    return switch (remote.kind) {
        .github => std.fmt.allocPrint(arena, "{s}/repos/{s}/commits/{s}/check-runs?per_page=100", .{
            try githubBase(arena, remote.host), remote.path, try encode(arena, head),
        }),
        .gitlab => std.fmt.allocPrint(arena, "https://{s}/api/v4/projects/{s}/pipelines?sha={s}&per_page=1", .{
            remote.host, try encode(arena, remote.path), try encode(arena, head),
        }),
    };
}

pub fn requestUrl(arena: Allocator, remote: Remote, branch: []const u8) Allocator.Error![]const u8 {
    return switch (remote.kind) {
        .github => std.fmt.allocPrint(arena, "{s}/repos/{s}/pulls?head={s}%3A{s}&state=open&per_page=1", .{
            try githubBase(arena, remote.host), remote.path, try encode(arena, remote.owner()), try encode(arena, branch),
        }),
        .gitlab => std.fmt.allocPrint(arena, "https://{s}/api/v4/projects/{s}/merge_requests?source_branch={s}&state=opened&per_page=1", .{
            remote.host, try encode(arena, remote.path), try encode(arena, branch),
        }),
    };
}

fn githubBase(arena: Allocator, host: []const u8) Allocator.Error![]const u8 {
    if (std.ascii.eqlIgnoreCase(host, "github.com")) return "https://api.github.com";
    return std.fmt.allocPrint(arena, "https://{s}/api/v3", .{host});
}

pub fn parsePipeline(arena: Allocator, kind: Kind, body: []const u8) Pipeline {
    const options: std.json.ParseOptions = .{ .ignore_unknown_fields = true };
    switch (kind) {
        .github => {
            const Run = struct { status: []const u8 = "", conclusion: ?[]const u8 = null };
            const Runs = struct { check_runs: []const Run = &.{} };
            const parsed = std.json.parseFromSliceLeaky(Runs, arena, body, options) catch return .none;
            var result: Pipeline = .none;
            for (parsed.check_runs) |run| {
                const state: Pipeline = if (!std.mem.eql(u8, run.status, "completed"))
                    .running
                else
                    conclusion(run.conclusion orelse "");
                if (rank(state) > rank(result)) result = state;
            }
            return result;
        },
        .gitlab => {
            const Entry = struct { status: []const u8 = "" };
            const parsed = std.json.parseFromSliceLeaky([]const Entry, arena, body, options) catch return .none;
            if (parsed.len == 0) return .none;
            const status = parsed[0].status;
            if (std.mem.eql(u8, status, "success")) return .passed;
            if (std.mem.eql(u8, status, "failed")) return .failed;
            if (std.mem.eql(u8, status, "canceled") or std.mem.eql(u8, status, "canceling")) return .canceled;
            if (std.mem.eql(u8, status, "skipped")) return .none;
            return .running;
        },
    }
}

fn conclusion(text: []const u8) Pipeline {
    if (std.mem.eql(u8, text, "success") or std.mem.eql(u8, text, "neutral") or std.mem.eql(u8, text, "skipped")) return .passed;
    if (std.mem.eql(u8, text, "cancelled")) return .canceled;
    return .failed;
}

fn rank(pipeline: Pipeline) u8 {
    return switch (pipeline) {
        .none => 0,
        .passed => 1,
        .canceled => 2,
        .running => 3,
        .failed => 4,
    };
}

pub fn safeUrl(url: []const u8, host: []const u8) []const u8 {
    const rest = std.mem.cutPrefix(u8, url, "https://") orelse return "";
    if (!std.ascii.startsWithIgnoreCase(rest, host)) return "";
    if (rest.len <= host.len or rest[host.len] != '/') return "";
    for (url) |char| {
        if (char <= ' ' or char >= 0x7f) return "";
    }
    return url;
}

pub fn parseRequest(arena: Allocator, kind: Kind, host: []const u8, body: []const u8) ?Request {
    const options: std.json.ParseOptions = .{ .ignore_unknown_fields = true };
    switch (kind) {
        .github => {
            const Entry = struct { number: u32 = 0, title: []const u8 = "", html_url: []const u8 = "", draft: bool = false };
            const parsed = std.json.parseFromSliceLeaky([]const Entry, arena, body, options) catch return null;
            if (parsed.len == 0) return null;
            return .{
                .number = parsed[0].number,
                .title = text_rules.clean(arena, parsed[0].title, .line) catch return null,
                .url = safeUrl(parsed[0].html_url, host),
                .draft = parsed[0].draft,
            };
        },
        .gitlab => {
            const Entry = struct { iid: u32 = 0, title: []const u8 = "", web_url: []const u8 = "", draft: bool = false };
            const parsed = std.json.parseFromSliceLeaky([]const Entry, arena, body, options) catch return null;
            if (parsed.len == 0) return null;
            return .{
                .number = parsed[0].iid,
                .title = text_rules.clean(arena, parsed[0].title, .line) catch return null,
                .url = safeUrl(parsed[0].web_url, host),
                .draft = parsed[0].draft,
            };
        },
    }
}

pub fn parseCredential(output: []const u8) ?[]const u8 {
    var lines = std.mem.tokenizeAny(u8, output, "\r\n");
    while (lines.next()) |line| {
        if (std.mem.cutPrefix(u8, line, "password=")) |secret| {
            if (secret.len > 0) return secret;
        }
    }
    return null;
}

pub fn envToken(env: ?*const std.process.Environ.Map, remote: Remote) ?[]const u8 {
    const map = env orelse return null;
    const names: []const []const u8 = switch (remote.kind) {
        .github => if (std.ascii.eqlIgnoreCase(remote.host, "github.com"))
            &.{ "GITHUB_TOKEN", "GH_TOKEN" }
        else if (hostIs(map, "GH_HOST", remote.host))
            &.{ "GH_ENTERPRISE_TOKEN", "GITHUB_ENTERPRISE_TOKEN" }
        else
            &.{},
        .gitlab => if (hostIs(map, "GITLAB_HOST", remote.host) or
            (!isSet(map, "GITLAB_HOST") and std.ascii.eqlIgnoreCase(remote.host, "gitlab.com")))
            &.{"GITLAB_TOKEN"}
        else
            &.{},
    };
    for (names) |name| {
        const secret = map.get(name) orelse continue;
        if (secret.len > 0) return secret;
    }
    return null;
}

fn isSet(map: *const std.process.Environ.Map, name: []const u8) bool {
    const value = map.get(name) orelse return false;
    return std.mem.trim(u8, value, " /").len > 0;
}

fn hostIs(map: *const std.process.Environ.Map, name: []const u8, host: []const u8) bool {
    var configured = map.get(name) orelse return false;
    if (std.mem.cutPrefix(u8, configured, "https://")) |tail| configured = tail;
    return std.ascii.eqlIgnoreCase(std.mem.trim(u8, configured, "/"), host);
}

fn credential(arena: Allocator, io: Io, cwd: []const u8, env: ?*const std.process.Environ.Map, host: []const u8) ?[]const u8 {
    var child = std.process.spawn(io, .{
        .argv = &.{ "git", "credential", "fill" },
        .cwd = .{ .path = cwd },
        .environ_map = env,
        .stdin = .pipe,
        .stdout = .pipe,
        .stderr = .ignore,
    }) catch return null;
    defer child.kill(io);

    const request = std.fmt.allocPrint(arena, "protocol=https\nhost={s}\n\n", .{host}) catch return null;
    if (child.stdin) |stdin| {
        stdin.writeStreamingAll(io, request) catch {};
        stdin.close(io);
        child.stdin = null;
    }
    const stdout = child.stdout orelse return null;
    var buffer: [512]u8 = undefined;
    var reader = stdout.readerStreaming(io, &buffer);
    const output = reader.interface.allocRemaining(arena, .limited(16 * 1024)) catch return null;
    const term = child.wait(io) catch return null;
    switch (term) {
        .exited => |code| if (code != 0) return null,
        else => return null,
    }
    return parseCredential(output);
}

const Answer = union(enum) {
    body: []const u8,
    refused: Refusal,
    unreachable_host,
};

const Refusal = struct {
    code: std.http.Status,
    body: []const u8,
};

const body_limit = 1024 * 1024;

const request_limit: Io.Duration = .fromSeconds(20);

fn get(arena: Allocator, io: Io, client: *std.http.Client, url: []const u8, kind: Kind, token: ?[]const u8) Io.Cancelable!Answer {
    return send(arena, io, client, url, kind, token, null);
}

fn send(
    arena: Allocator,
    io: Io,
    client: *std.http.Client,
    url: []const u8,
    kind: Kind,
    token: ?[]const u8,
    payload: ?[]const u8,
) Io.Cancelable!Answer {
    const Raced = union(enum) { answer: Io.Cancelable!Answer, late: Io.Cancelable!void };
    var results: [2]Raced = undefined;
    var select: Io.Select(Raced) = .init(io, &results);
    defer select.cancelDiscard();
    select.concurrent(.answer, exchange, .{ arena, client, url, kind, token, payload }) catch {
        return exchange(arena, client, url, kind, token, payload);
    };
    const limit: Io.Timeout = .{ .duration = .{ .raw = request_limit, .clock = .awake } };
    select.concurrent(.late, Io.Timeout.sleep, .{ limit, io }) catch {};
    return switch (try select.await()) {
        .answer => |answer| answer,
        .late => .unreachable_host,
    };
}

fn gaveUp(err: anyerror) Io.Cancelable!Answer {
    if (err == error.Canceled) return error.Canceled;
    return .unreachable_host;
}

fn exchange(
    arena: Allocator,
    client: *std.http.Client,
    url: []const u8,
    kind: Kind,
    token: ?[]const u8,
    payload: ?[]const u8,
) Io.Cancelable!Answer {
    const buffer = arena.alloc(u8, body_limit) catch return .unreachable_host;
    var body: std.Io.Writer = .fixed(buffer);
    var authorization: std.http.Client.Request.Headers.Value = .default;
    if (token) |secret| {
        authorization = .{ .override = std.fmt.allocPrint(arena, "Bearer {s}", .{secret}) catch return .unreachable_host };
    }
    const accept: []const u8 = if (kind == .github) "application/vnd.github+json" else "application/json";
    const uri = std.Uri.parse(url) catch return .unreachable_host;
    var request = client.request(if (payload == null) .GET else .POST, uri, .{
        .version = .@"HTTP/1.0",
        .keep_alive = false,
        .redirect_behavior = .not_allowed,
        .headers = .{
            .authorization = authorization,
            .accept_encoding = .{ .override = "identity" },
            .content_type = if (payload == null) .default else .{ .override = "application/json" },
        },
        .extra_headers = &.{.{ .name = "Accept", .value = accept }},
    }) catch |err| return gaveUp(err);
    defer request.deinit();

    if (payload) |bytes| {
        request.transfer_encoding = .{ .content_length = bytes.len };
        var out = request.sendBodyUnflushed(&.{}) catch |err| return gaveUp(err);
        out.writer.writeAll(bytes) catch |err| return gaveUp(err);
        out.end() catch |err| return gaveUp(err);
        request.connection.?.flush() catch |err| return gaveUp(err);
    } else {
        request.sendBodiless() catch |err| return gaveUp(err);
    }

    var response = request.receiveHead(&.{}) catch |err| return gaveUp(err);
    if (response.head.content_encoding != .identity) return .unreachable_host;
    if (response.head.transfer_encoding != .none) return .unreachable_host;
    const status = response.head.status;
    var transfer: [64]u8 = undefined;
    const reader = response.reader(&transfer);
    _ = reader.streamRemaining(&body) catch |err| {
        if (response.bodyErr()) |cause| return gaveUp(cause);
        return gaveUp(err);
    };
    if (status != .ok and status != .created) return .{ .refused = .{ .code = status, .body = body.buffered() } };
    return .{ .body = body.buffered() };
}

pub const Query = struct {
    root: []const u8,
    env: ?*const std.process.Environ.Map = null,
    remote_url: []const u8,
    forced: ?Kind = null,
    branch: []const u8,
    head: []const u8,
};

pub fn load(arena: Allocator, io: Io, query: Query) Error!Status {
    const remote = parseRemote(query.remote_url, query.forced) orelse return error.NoRemote;
    const token = envToken(query.env, remote) orelse credential(arena, io, query.root, query.env, remote.host);

    var client: std.http.Client = .{ .allocator = arena, .io = io };
    defer client.deinit();

    var status: Status = .{ .kind = remote.kind, .host = remote.host };
    var reached = false;
    var refused: ?std.http.Status = null;
    if (query.head.len > 0) {
        switch (try get(arena, io, &client, try pipelineUrl(arena, remote, query.head), remote.kind, token)) {
            .body => |body| {
                reached = true;
                status.pipeline = parsePipeline(arena, remote.kind, body);
            },
            .refused => |refusal| refused = refusal.code,
            .unreachable_host => return error.NotReachable,
        }
    }
    if (query.branch.len > 0) {
        switch (try get(arena, io, &client, try requestUrl(arena, remote, query.branch), remote.kind, token)) {
            .body => |body| {
                reached = true;
                status.request = parseRequest(arena, remote.kind, remote.host, body);
            },
            .refused => |refusal| refused = refusal.code,
            .unreachable_host => return error.NotReachable,
        }
    }
    if (reached) return status;
    return failure(refused orelse return error.NotReachable, token != null);
}

fn failure(code: std.http.Status, signed_in: bool) Error {
    return switch (code) {
        .unauthorized, .forbidden => if (signed_in) error.LoginRefused else error.NoLogin,
        .not_found => if (signed_in) error.NotFound else error.NoLogin,
        else => error.NotReachable,
    };
}

pub const Draft = struct {
    root: []const u8,
    env: ?*const std.process.Environ.Map = null,
    remote_url: []const u8,
    forced: ?Kind = null,
    source: []const u8,
    target: []const u8,
    title: []const u8,
    text: []const u8 = "",
    draft: bool = false,
};

pub const Created = struct {
    kind: Kind,
    host: []const u8,
    created: bool = false,
    request: ?Request = null,
    problem: []const u8 = "",

    pub fn sign(self: Created) []const u8 {
        return if (self.kind == .gitlab) "!" else "#";
    }

    pub fn requestName(self: Created) []const u8 {
        return if (self.kind == .gitlab) "merge request" else "pull request";
    }
};

pub fn createUrl(arena: Allocator, remote: Remote) Allocator.Error![]const u8 {
    return switch (remote.kind) {
        .github => std.fmt.allocPrint(arena, "{s}/repos/{s}/pulls", .{ try githubBase(arena, remote.host), remote.path }),
        .gitlab => std.fmt.allocPrint(arena, "https://{s}/api/v4/projects/{s}/merge_requests", .{ remote.host, try encode(arena, remote.path) }),
    };
}

pub fn createBody(arena: Allocator, kind: Kind, draft: Draft) Allocator.Error![]const u8 {
    return switch (kind) {
        .github => std.json.Stringify.valueAlloc(arena, .{
            .title = draft.title,
            .head = draft.source,
            .base = draft.target,
            .body = draft.text,
            .draft = draft.draft,
        }, .{}),
        .gitlab => std.json.Stringify.valueAlloc(arena, .{
            .source_branch = draft.source,
            .target_branch = draft.target,
            .title = if (draft.draft) try std.fmt.allocPrint(arena, "Draft: {s}", .{draft.title}) else draft.title,
            .description = draft.text,
        }, .{}),
    };
}

pub fn parseCreated(arena: Allocator, kind: Kind, host: []const u8, body: []const u8) ?Request {
    const wrapped = std.fmt.allocPrint(arena, "[{s}]", .{body}) catch return null;
    const request = parseRequest(arena, kind, host, wrapped) orelse return null;
    if (request.number == 0) return null;
    return request;
}

pub fn parseProblem(arena: Allocator, body: []const u8) []const u8 {
    const root = std.json.parseFromSliceLeaky(std.json.Value, arena, body, .{}) catch return "";
    if (root != .object) return "";
    if (root.object.get("errors")) |errors| {
        if (errors == .array) for (errors.array.items) |item| {
            if (item != .object) continue;
            const reason = item.object.get("message") orelse continue;
            if (reason == .string and reason.string.len > 0) return text_rules.clean(arena, reason.string, .line) catch "";
        };
    }
    const message = root.object.get("message") orelse return "";
    return text_rules.clean(arena, textOf(message, 0), .line) catch "";
}

const text_depth = 4;

fn textOf(value: std.json.Value, depth: u8) []const u8 {
    if (depth > text_depth) return "";
    return switch (value) {
        .string => |text| text,
        .array => |list| for (list.items) |item| {
            const found = textOf(item, depth + 1);
            if (found.len > 0) break found;
        } else "",
        .object => |map| blk: {
            if (map.get("message")) |inner| {
                const found = textOf(inner, depth + 1);
                if (found.len > 0) break :blk found;
            }
            var entries = map.iterator();
            while (entries.next()) |entry| {
                if (std.mem.eql(u8, entry.key_ptr.*, "message")) continue;
                const found = textOf(entry.value_ptr.*, depth + 1);
                if (found.len > 0) break :blk found;
            }
            break :blk "";
        },
        else => "",
    };
}

pub fn create(arena: Allocator, io: Io, draft: Draft) Error!Created {
    const remote = parseRemote(draft.remote_url, draft.forced) orelse return error.NoRemote;
    const token = envToken(draft.env, remote) orelse credential(arena, io, draft.root, draft.env, remote.host) orelse return error.NoLogin;

    var client: std.http.Client = .{ .allocator = arena, .io = io };
    defer client.deinit();

    var result: Created = .{ .kind = remote.kind, .host = remote.host };
    switch (try get(arena, io, &client, try requestUrl(arena, remote, draft.source), remote.kind, token)) {
        .body => |body| if (parseRequest(arena, remote.kind, remote.host, body)) |existing| {
            result.request = existing;
            return result;
        },
        .refused => |refusal| return failure(refusal.code, true),
        .unreachable_host => return error.NotReachable,
    }
    switch (try send(arena, io, &client, try createUrl(arena, remote), remote.kind, token, try createBody(arena, remote.kind, draft))) {
        .body => |body| {
            result.request = parseCreated(arena, remote.kind, remote.host, body) orelse return error.NotReachable;
            result.created = true;
        },
        .refused => |refusal| switch (refusal.code) {
            .bad_request, .conflict, .unprocessable_entity => result.problem = parseProblem(arena, refusal.body),
            else => return failure(refusal.code, true),
        },
        .unreachable_host => return error.NotReachable,
    }
    return result;
}

test "parseRemote reads https, ssh and scp style addresses" {
    const https = parseRemote("https://github.com/example/shop.git\n", null).?;
    try std.testing.expectEqual(Kind.github, https.kind);
    try std.testing.expectEqualStrings("github.com", https.host);
    try std.testing.expectEqualStrings("example/shop", https.path);
    try std.testing.expectEqualStrings("example", https.owner());

    const scp = parseRemote("git@git.example.com:team/sub/shop.git", null).?;
    try std.testing.expectEqual(Kind.gitlab, scp.kind);
    try std.testing.expectEqualStrings("git.example.com", scp.host);
    try std.testing.expectEqualStrings("team/sub/shop", scp.path);

    const ssh = parseRemote("ssh://git@git.example.com:2222/team/shop", .github).?;
    try std.testing.expectEqual(Kind.github, ssh.kind);
    try std.testing.expectEqualStrings("git.example.com", ssh.host);

    const with_user = parseRemote("https://user@git.example.com:8443/team/shop.git", null).?;
    try std.testing.expectEqualStrings("git.example.com:8443", with_user.host);

    try std.testing.expect(parseRemote("/srv/git/shop.git", null) == null);
    try std.testing.expect(parseRemote("http://git.example.com/team/shop.git", null) == null);
    try std.testing.expect(parseRemote("file:///srv/git/shop.git", null) == null);
}

test "request addresses encode the project path and the branch" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const gitlab: Remote = .{ .kind = .gitlab, .host = "git.example.com", .path = "team/shop" };
    try std.testing.expectEqualStrings(
        "https://git.example.com/api/v4/projects/team%2Fshop/merge_requests?source_branch=fix%2Flogin&state=opened&per_page=1",
        try requestUrl(arena, gitlab, "fix/login"),
    );
    try std.testing.expectEqualStrings(
        "https://git.example.com/api/v4/projects/team%2Fshop/pipelines?sha=abc123&per_page=1",
        try pipelineUrl(arena, gitlab, "abc123"),
    );

    const github: Remote = .{ .kind = .github, .host = "github.com", .path = "example/shop" };
    try std.testing.expectEqualStrings(
        "https://api.github.com/repos/example/shop/pulls?head=example%3Afix%2Flogin&state=open&per_page=1",
        try requestUrl(arena, github, "fix/login"),
    );
    try std.testing.expectEqualStrings(
        "https://api.github.com/repos/example/shop/commits/abc123/check-runs?per_page=100",
        try pipelineUrl(arena, github, "abc123"),
    );
}

test "parsePipeline takes the worst state of all checks" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try std.testing.expectEqual(Pipeline.passed, parsePipeline(arena, .github,
        \\{"total_count":2,"check_runs":[{"status":"completed","conclusion":"success"},{"status":"completed","conclusion":"skipped"}]}
    ));
    try std.testing.expectEqual(Pipeline.failed, parsePipeline(arena, .github,
        \\{"check_runs":[{"status":"completed","conclusion":"success"},{"status":"in_progress","conclusion":null},{"status":"completed","conclusion":"failure"}]}
    ));
    try std.testing.expectEqual(Pipeline.running, parsePipeline(arena, .github,
        \\{"check_runs":[{"status":"queued","conclusion":null},{"status":"completed","conclusion":"success"}]}
    ));
    try std.testing.expectEqual(Pipeline.none, parsePipeline(arena, .github, "{\"check_runs\":[]}"));
    try std.testing.expectEqual(Pipeline.passed, parsePipeline(arena, .gitlab, "[{\"id\":7,\"status\":\"success\"}]"));
    try std.testing.expectEqual(Pipeline.running, parsePipeline(arena, .gitlab, "[{\"status\":\"pending\"}]"));
    try std.testing.expectEqual(Pipeline.failed, parsePipeline(arena, .gitlab, "[{\"status\":\"failed\"}]"));
    try std.testing.expectEqual(Pipeline.none, parsePipeline(arena, .gitlab, "[]"));
    try std.testing.expectEqual(Pipeline.none, parsePipeline(arena, .gitlab, "not json"));
}

test "parseRequest reads the number, the title and the address" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const pull = parseRequest(arena, .github, "github.com",
        \\[{"number":12,"title":"Fix the login","html_url":"https://github.com/example/shop/pull/12","draft":true,"user":{"login":"x"}}]
    ).?;
    try std.testing.expectEqual(@as(u32, 12), pull.number);
    try std.testing.expectEqualStrings("Fix the login", pull.title);
    try std.testing.expect(pull.draft);

    const merge = parseRequest(arena, .gitlab, "git.example.com",
        \\[{"iid":4,"id":900,"title":"Round totals","web_url":"https://git.example.com/team/shop/-/merge_requests/4"}]
    ).?;
    try std.testing.expectEqual(@as(u32, 4), merge.number);
    try std.testing.expectEqualStrings("https://git.example.com/team/shop/-/merge_requests/4", merge.url);
    try std.testing.expect(parseRequest(arena, .gitlab, "git.example.com", "[]") == null);
}

test "parseCredential finds the secret and ignores an empty one" {
    try std.testing.expectEqualStrings("placeholder", parseCredential("protocol=https\nhost=git.example.com\nusername=someone\npassword=placeholder\n").?);
    try std.testing.expect(parseCredential("protocol=https\nhost=git.example.com\npassword=\n") == null);
    try std.testing.expect(parseCredential("") == null);
}

test "createBody names the branches the way each service wants them" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const draft: Draft = .{ .root = "", .remote_url = "", .source = "fix/login", .target = "main", .title = "Fix the \"login\"", .draft = true };
    try std.testing.expectEqualStrings(
        "{\"title\":\"Fix the \\\"login\\\"\",\"head\":\"fix/login\",\"base\":\"main\",\"body\":\"\",\"draft\":true}",
        try createBody(arena, .github, draft),
    );
    try std.testing.expectEqualStrings(
        "{\"source_branch\":\"fix/login\",\"target_branch\":\"main\",\"title\":\"Draft: Fix the \\\"login\\\"\",\"description\":\"\"}",
        try createBody(arena, .gitlab, draft),
    );

    const gitlab: Remote = .{ .kind = .gitlab, .host = "git.example.com", .path = "team/shop" };
    try std.testing.expectEqualStrings("https://git.example.com/api/v4/projects/team%2Fshop/merge_requests", try createUrl(arena, gitlab));
    const github: Remote = .{ .kind = .github, .host = "github.com", .path = "example/shop" };
    try std.testing.expectEqualStrings("https://api.github.com/repos/example/shop/pulls", try createUrl(arena, github));
}

test "parseCreated reads the new request and parseProblem the reason of a refusal" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const merge = parseCreated(arena, .gitlab, "git.example.com",
        \\{"iid":5,"title":"Draft: Round totals","web_url":"https://git.example.com/team/shop/-/merge_requests/5","draft":true}
    ).?;
    try std.testing.expectEqual(@as(u32, 5), merge.number);
    try std.testing.expect(merge.draft);
    try std.testing.expect(parseCreated(arena, .github, "github.com", "{\"message\":\"Not Found\"}") == null);

    try std.testing.expectEqualStrings(
        "Another open merge request already exists for this source branch: !9",
        parseProblem(arena, "{\"message\":[\"Another open merge request already exists for this source branch: !9\"]}"),
    );
    try std.testing.expectEqualStrings(
        "A pull request already exists for example:fix.",
        parseProblem(arena, "{\"message\":\"Validation Failed\",\"errors\":[{\"resource\":\"PullRequest\",\"code\":\"custom\",\"message\":\"A pull request already exists for example:fix.\"}]}"),
    );
    try std.testing.expectEqualStrings("can't be blank", parseProblem(arena, "{\"message\":{\"title\":[\"can't be blank\"]}}"));
    try std.testing.expectEqualStrings("Validation Failed", parseProblem(arena, "{\"message\":\"Validation Failed\",\"errors\":[{\"field\":\"head\",\"code\":\"invalid\"}]}"));
    try std.testing.expectEqualStrings("", parseProblem(arena, "not json"));
}

test "the address of a request must be on the host of the remote" {
    try std.testing.expectEqualStrings("https://git.example.com/a/-/merge_requests/1", safeUrl("https://git.example.com/a/-/merge_requests/1", "git.example.com"));
    try std.testing.expectEqualStrings("", safeUrl("https://other.invalid/1\necho PASTED\n", "git.example.com"));
    try std.testing.expectEqualStrings("", safeUrl("https://git.example.com.other.invalid/1", "git.example.com"));
    try std.testing.expectEqualStrings("", safeUrl("https://git.example.com/1\necho", "git.example.com"));
    try std.testing.expectEqualStrings("", safeUrl("http://git.example.com/1", "git.example.com"));
}

test "the title and the reason from the host lose their control characters" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const found = parseRequest(arena, .gitlab, "git.example.com",
        \\[{"iid":7,"title":"T\u001b]0;X\u0007E","web_url":"https://other.invalid/1\necho PASTED\n"}]
    ).?;
    try std.testing.expectEqualStrings("T\u{FFFD}]0;X\u{FFFD}E", found.title);
    try std.testing.expectEqualStrings("", found.url);
}

test "a deeply nested refusal is read without running away" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var body: std.ArrayList(u8) = .empty;
    try body.appendSlice(arena, "{\"message\":");
    for (0..2000) |_| try body.append(arena, '[');
    try body.appendSlice(arena, "\"deep\"");
    for (0..2000) |_| try body.append(arena, ']');
    try body.append(arena, '}');
    try std.testing.expectEqualStrings("", parseProblem(arena, body.items));
    try std.testing.expectEqualStrings("taken", parseProblem(arena, "{\"message\":{\"source\":[\"taken\"]}}"));
}
