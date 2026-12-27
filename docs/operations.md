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

## Workflow rules

- Actions are pinned to a full commit ID with the version as a comment behind it. Dependabot (`.github/dependabot.yml`) keeps both up to date, so do not replace a pin by a tag.
- Third-party actions (`setup-zig`, `git-cliff-action`) only run in jobs with `contents: read` and without secrets. Anything that needs write access or a secret belongs into `publish`.
- The checkout runs with `persist-credentials: false`.
- The tap token never goes into a URL or a command argument. Git gets it from a credential helper that reads `HOMEBREW_TAP_TOKEN` from the environment of that one step.

Changed on 2026-12-27 after the audit in `docs/audits/2026-12-27.md` (S7). Not verified: the split release workflow has not run yet, the first release after this change is the test. If `publish` fails, the release exists without archives and the tap is unchanged; fix the workflow and run the failed job again from the Actions page.
