# Operations

## Publishing a release

1. Bump the version in `build.zig.zon`, commit and push. `gitte --version` reads it from there at build time.
2. Create and publish a release on GitHub with the tag `v<version>`.
3. The workflow `.github/workflows/release.yml` checks that tag and version match, runs the tests, builds the archives for macOS and Linux (ARM64 and x86_64 each) with `scripts/package.sh`, attaches them to the release together with `checksums.txt`, and writes the release notes from the commits with git-cliff (`cliff.toml`).
4. If the secret `HOMEBREW_TAP_TOKEN` is set and the release is not a pre-release, the workflow writes the formula from `scripts/formula.sh` to `Formula/gitte.rb` in the repository `gowizzard/homebrew-tap`. Without the secret it prints a warning and leaves the tap unchanged.

`scripts/package.sh` also runs locally and puts everything under `dist/`. The Linux binaries are statically linked against musl and run without further libraries.

## One-time setup for Homebrew

- Create the repository `gowizzard/homebrew-tap` as public. The name must start with `homebrew-` so that `brew install gowizzard/tap/gitte` works.
- Create a fine-grained token with write access to the contents of only that repository and store it in `gowizzard/gitte` as the secret `HOMEBREW_TAP_TOKEN` in the environment `release`.
- The release archives can only be downloaded while `gowizzard/gitte` is public.

Not verified: the workflow has never run on GitHub before the first release. Verified locally are `scripts/package.sh`, `scripts/formula.sh` and the syntax of the formula (2026-12-26).
