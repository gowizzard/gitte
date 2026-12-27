# GitLab and GitHub

What `src/forge.zig` asks the two services and how they answer. Checked on 2026-12-27 against github.com and a self-hosted GitLab.

## Requests

| Service | Question | Request |
|---|---|---|
| GitHub | pipeline | `GET /repos/{owner}/{repo}/commits/{sha}/check-runs?per_page=100` |
| GitHub | pull request | `GET /repos/{owner}/{repo}/pulls?head={owner}:{branch}&state=open&per_page=1` |
| GitLab | pipeline | `GET /api/v4/projects/{path}/pipelines?sha={sha}&per_page=1` |
| GitLab | merge request | `GET /api/v4/projects/{path}/merge_requests?source_branch={branch}&state=opened&per_page=1` |

The base is `https://api.github.com` for github.com, `https://{host}/api/v3` for GitHub Enterprise and `https://{host}` for GitLab. GitLab wants the project path as one percent-encoded segment (`team%2Fshop`). The token goes out as `Authorization: Bearer`, which both services accept for personal access tokens and OAuth tokens. Redirects are not followed.

## Findings

- **GitHub check runs** only exist for a commit when a workflow ran for it. A repository whose workflows only run on pull requests has none on its default branch, and the answer is an empty list, not an error.
- **GitHub without a login** answers for public repositories, limited to 60 requests per hour and address. That is why gitte only asks again while a pipeline runs or right after a push.
- **GitHub pull requests** from a fork are not found: the request filters by the owner of the remote, and gitte does not know the fork's owner.
- **GitLab hides a project it will not show** behind `404 Not Found`, also when the login is the problem. Up to 0.3.2 our self-hosted GitLab answered this way because gitte never sent the token (see `docs/architecture.md`, audit S4). With the token on the wire, the login git has stored for HTTPS was accepted there and the pipeline came back as `passed` (checked 2026-12-27). If a stored login may still not read the API, the way out is a token with `read_api` in `GITLAB_TOKEN`, together with `GITLAB_HOST` for a host other than gitlab.com.
- **A repository cloned over SSH** has no HTTPS login in git at all, unless the person also stored one. Then only the environment variables help.
- **`git credential fill`** needs its question on stdin, so it runs through `std.process.spawn` with a pipe and not through `std.process.run`, which closes stdin. With `GIT_TERMINAL_PROMPT=0` it fails instead of asking when no helper knows the host.

Not checked: GitHub Enterprise, GitLab pipelines for merge requests from forks, and commit statuses of services that still use the old status API of GitHub instead of check runs.
