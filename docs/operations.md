# Operations

## Publishing a release

1. Bump the version in `build.zig.zon`, commit and push. `gitte --version` reads it from there at build time.
2. Create and publish a release on GitHub with the tag `v<version>`.
3. The workflow `.github/workflows/release.yml` runs two jobs. `build` may only read the repository: it checks that tag and version match, runs the tests, builds the archives for macOS and Linux (ARM64 and x86_64 each) with `scripts/package.sh`, writes the formula with `scripts/formula.sh` and the release notes from the commits with git-cliff (`cliff.toml`), and hands all of it over as an artifact.
4. `publish` runs in the environment `release` with write access and without a checkout or third-party code. It attaches the archives and `checksums.txt` to the release and sets the release notes.
5. If the secret `HOMEBREW_TAP_TOKEN` is set and the release is not a pre-release, `publish` copies the formula to `Formula/gitte.rb` in the repository `gowizzard/homebrew-tap`. Without the secret it prints a warning and leaves the tap unchanged.

`scripts/package.sh` also runs locally and puts everything under `dist/`. The Linux binaries are statically linked against musl and run without further libraries.

## One-time setup for Homebrew

- Create the repository `gowizzard/homebrew-tap` as public. The name must start with `homebrew-` so that `brew install gowizzard/tap/gitte` works.
- Create a fine-grained token with write access to the contents of only that repository and store it in `gowizzard/gitte` as the secret `HOMEBREW_TAP_TOKEN` in the environment `release`.
- The release archives can only be downloaded while `gowizzard/gitte` is public.

Verified on 2026-12-27 with the release `v0.1.0`: the workflow ran, the formula is in the tap, and `brew install gowizzard/tap/gitte` was confirmed on macOS ARM64. Not verified: installation on macOS x86_64 and on Linux.

## Homebrew rules

The tap follows what Homebrew documents and checks, not our own taste. Before changing `scripts/formula.sh` or the tap, run Homebrew's own checks against the tap and fix what they report:

```sh
brew style gowizzard/tap
brew audit --strict --online --formula gowizzard/tap/gitte
brew livecheck --formula gowizzard/tap/gitte
```

- The formula has no `version` line. Homebrew reads the version from the archive name, and `brew audit` reports an explicit one as redundant.
- No `livecheck` block: the default strategy finds the newest tag by itself, and Homebrew says to leave the block out in that case.
- The formula keeps a `test do` block, the archives are verified with `sha256`, and the layout is `Formula/gitte.rb` in a repository named `homebrew-tap`, as `brew tap-new` creates it.
- A version update in the tap is committed as `gitte <version>`, the format Homebrew asks for.
- The tap carries the workflows `tests.yml` and `publish.yml` and the Dependabot settings unchanged from `brew tap-new`. `tests.yml` runs `brew test-bot` on every push and pull request, on macOS and Linux.
- The tap has no `autobump.yml`. `brew bump-formula-pr` stops with `Could not find 'url' stanza!` on a formula with one archive per platform, so the release workflow keeps writing the formula itself.
- gitte stays a formula and is not a cask. A cask was tried on 2026-12-27: style, audit, livecheck, `brew bump-cask-pr` and the installation on Linux ARM64 all worked, but Homebrew marks cask downloads on macOS as quarantined and the binary, which is only signed ad hoc, did not start. A cask needs binaries signed with an Apple Developer ID and notarized. The cause was not seen on screen, only the quarantine attribute and the hanging start.

Checked on 2026-12-27 with Homebrew 7.0.22: `brew style`, `brew livecheck` and the first `brew test-bot` run in the tap passed for the formula without a `version` line. Not verified: a release through the changed workflow.

## Workflow rules

- Actions are pinned to a full commit ID with the version as a comment behind it. Dependabot (`.github/dependabot.yml`) keeps both up to date, so do not replace a pin by a tag.
- Third-party actions (`setup-zig`, `git-cliff-action`) only run in jobs with `contents: read` and without secrets. Anything that needs write access or a secret belongs into `publish`.
- The checkout runs with `persist-credentials: false`.
- The tap token never goes into a URL or a command argument. Git gets it from a credential helper that reads `HOMEBREW_TAP_TOKEN` from the environment of that one step.

Changed on 2026-12-27 after the audit in `docs/audits/2026-12-27.md` (S7). Not verified: the split release workflow has not run yet, the first release after this change is the test. If `publish` fails, the release exists without archives and the tap is unchanged; fix the workflow and run the failed job again from the Actions page.
