# GitLab and GitHub

What `src/forge.zig` asks the two services and how they answer. Checked on 2026-12-27 against github.com and a self-hosted GitLab.

## Requests

| Service | Question | Request |
|---|---|---|
| GitHub | pipeline | `GET /repos/{owner}/{repo}/commits/{sha}/check-runs?per_page=100` |
| GitHub | pull request | `GET /repos/{owner}/{repo}/pulls?head={owner}:{branch}&state=open&per_page=1` |
| GitLab | pipeline | `GET /api/v4/projects/{path}/pipelines?sha={sha}&per_page=1` |
| GitLab | merge request | `GET /api/v4/projects/{path}/merge_requests?source_branch={branch}&state=opened&per_page=1` |
| GitHub | new pull request | `POST /repos/{owner}/{repo}/pulls` with `title`, `head`, `base`, `body`, `draft` |
| GitLab | new merge request | `POST /api/v4/projects/{path}/merge_requests` with `source_branch`, `target_branch`, `title`, `description` |

The base is `https://api.github.com` for github.com, `https://{host}/api/v3` for GitHub Enterprise and `https://{host}` for GitLab. GitLab wants the project path as one percent-encoded segment (`team%2Fshop`). The token goes out as `Authorization: Bearer`, which both services accept for personal access tokens and OAuth tokens. Redirects are not followed.

A new request is sent as JSON. Both services answer `201 Created` with the request. GitLab has no field for a draft in this call, a title that starts with `Draft: ` makes one.

## Findings

- **GitHub check runs** only exist for a commit when a workflow ran for it. A repository whose workflows only run on pull requests has none on its default branch, and the answer is an empty list, not an error.
- **GitHub without a login** answers for public repositories, limited to 60 requests per hour and address. That is why gitte only asks again while a pipeline runs or right after a push.
- **GitHub pull requests** from a fork are not found: the request filters by the owner of the remote, and gitte does not know the fork's owner.
- **GitLab hides a project it will not show** behind `404 Not Found`, also when the login is the problem. Up to 0.3.2 our self-hosted GitLab answered this way because gitte never sent the token (see `docs/architecture.md`, audit S4). With the token on the wire, the login git has stored for HTTPS was accepted there and the pipeline came back as `passed` (checked 2026-12-27). If a stored login may still not read the API, the way out is a token with `read_api` in `GITLAB_TOKEN`, together with `GITLAB_HOST` for a host other than gitlab.com.
- **A repository cloned over SSH** has no HTTPS login in git at all, unless the person also stored one. Then only the environment variables help.
- **`git credential fill`** needs its question on stdin, so it runs through `std.process.spawn` with a pipe and not through `std.process.run`, which closes stdin. With `GIT_TERMINAL_PROMPT=0` it fails instead of asking when no helper knows the host.

- **A refused request** comes back as `409` on GitLab and `422` on GitHub, with the reason in `message` (GitLab: a text, a list or a map of lists) or in `errors[].message` (GitHub), for example that a request for the branch already exists or that the branch has no new commits. gitte shows that text. Written from the documentation of both services, not from an observed answer.
- **GitLab push options** (`git push -o merge_request.create`) would need no API call, but GitLab only acts on them when the push changes something. A branch that is already pushed gets no request that way, so gitte uses the API for both services.

- **Creating a pull request on github.com** worked on 2026-12-28 with the login git has stored, once with `gitte request` and once from the interface. Asking again returned the open request with `created: false`.

- **Creating a merge request on a self-hosted GitLab** worked on 2026-12-29 with gitte 0.5.1 and the login git has stored, without `GITLAB_TOKEN`: `gitte request --draft --target main --title … --text …` created a draft, asking again returned it with `created: false`, and `gitte remote` showed it together with the running pipeline.

- **Requests are sent as HTTP/1.0 with `Accept-Encoding: identity`, and each has 20 seconds** (`forge.exchange`, `forge.send`, since 2026-12-30). `std.http.Client.fetch` of Zig 0.17.1 aborts the program on a read error inside a compressed body (`bodyErr().?`), and its chunked reader overflows on a very large chunk length. An HTTP/1.0 client gets no chunked answer, and gitte refuses an answer that is compressed or chunked anyway. Both github.com and our GitLab answered HTTP/1.0 on 2026-12-30. When the Zig defects are fixed this can go back to HTTP/1.1. A cancellation is passed on as `error.Canceled`; turned into "not reachable" it left the background task waiting forever and gitte could not be closed while a host stayed silent.
- **What the host sends is not trusted.** The title and the reason of a refusal are cleaned with `text.clean`. The address of a request is only kept when it starts with `https://`, the host of the remote and `/`, and holds only printable ASCII (`forge.safeUrl`); it goes to the clipboard. Consequence: when the web address of a host differs from the host of the remote, the link is missing. `textOf` follows a refusal four levels deep.
- **Creating a request from the interface still runs in the interface thread.** With the limit it ends after 40 seconds at the latest, but no key works meanwhile, and `git credential fill` before it has no limit.

Not checked: creating a merge request from the interface on GitLab, gitlab.com, an observed refusal of either service, GitHub Enterprise, GitLab pipelines for merge requests from forks, and commit statuses of services that still use the old status API of GitHub instead of check runs.
