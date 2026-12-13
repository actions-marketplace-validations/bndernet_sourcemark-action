# Contributing

Bug reports and pull requests are welcome. For security issues, please follow [docs/SECURITY.md](docs/SECURITY.md#reporting-a-vulnerability)
instead of opening an issue.

## Layout

| Path | What |
|---|---|
| `action.yml` | Composite action: resolve → cache → install → scan → report → artifact → result |
| `scripts/resolve.sh` | Platform, mode (`run`/`scan`), key choice, gates after `gate-on`, version, folders and names |
| `scripts/install.sh` | Runs the release host's `install.sh` (or a committed one): signature, checksum, doctor |
| `scripts/scan.sh` | Builds the scanner flags, runs `sourcemark run`/`scan`, writes `explain.json`, records the exit code |
| `scripts/render.mjs` | Pure rendering: summary, comment, annotations, outputs (unit tested) |
| `scripts/report.mjs` | I/O around `render.mjs`: files, `$GITHUB_OUTPUT`, step summary, GitHub API for the comment |
| `scripts/result.sh` | Maps the exit code to the step result after summary and artifact |
| `test/` | `render.test.mjs` (node:test), `steps.test.sh` (stub scanner), `run-steps.sh` (real local run), fixtures, demo repo |
| `.github/workflows/test.yml` | CI: unit tests, shellcheck, actionlint, and real runs on Ubuntu x64, Ubuntu arm64 and macOS |

No runtime dependencies besides bash, curl and Node.js 18+ (for the summary). `actions/cache` and
`actions/upload-artifact` are pinned by commit SHA in `action.yml`; update the SHA and the version comment together.
The scripts must keep working with the bash 3.2 that macOS ships (no `mapfile`, no associative arrays).

## Test

```bash
node --test test/render.test.mjs && test/steps.test.sh
```

```bash
shellcheck scripts/*.sh test/*.sh
```

A real run against the published scanner (installs into a throwaway HOME, needs network):

```bash
test/run-steps.sh INPUT_MODE=scan INPUT_PATH=test/demo-repo INPUT_MANIFEST=test/fixtures/manifest.json
```

It prints the outputs and the job summary and should end with `result exit 4` (three new personal fields). `run` mode
needs a scanner key of a code source (`INPUT_TOKEN=…`); never commit one.

The fixtures under `test/fixtures/` are real scanner output (scanner 0.1.20261208130919 on `test/demo-repo`). When the
explain or drift formats change, regenerate them with `sourcemark explain --report … --format json` and
`sourcemark scan --manifest-file test/fixtures/manifest.json --drift-output …`. The manifest's `vocabularyVersion` must
match the scanner's vocabulary (`grep -o '"vocabularyVersion":"[^"]*"' report.json`).

## Scanner behaviour the action relies on

A scanner release that changes any of these breaks the action; the e2e jobs (also run weekly) catch most of them.

- Exit codes 0/1/2/3/4/130 of `sourcemark run` and `scan`.
- `run --scan-report-file` writes a report that `explain --report … --format json` reads, also when the upload fails.
- `scan` refuses `--drift-output` without a manifest source.
- The drift report `scanner-drift-report-1`: `evaluated`, `manifest.state`, `items[]` with `kind`, `key`, `field`,
  `suggestion`, `source`, `writeState`, and `gate.failed`.
- `explain --format json` (schemaVersion 1): `summary`, `files[].findings[]`, `coverageGrade`, `declaredModel`,
  `notAnalysed`.
- The one-line failure message starting with `run failed: ` / `scan failed: `.
- `install.sh` options `--version --base-url --dir --bin-dir`, the install layout `<dir>/sourcemark`, and `<base>/LATEST`.
- Sourcemark's two access kinds: a "Pull request" access never changes the data manifest, a "Default branch" access
  registers new fields as "open". Pull requests gate; the default branch registers.

## Release (maintainers)

1. Move the *unreleased* entry in `CHANGELOG.md` to the version and date.
2. Merge to `main` and wait for the `test` workflow to pass on all runners.
3. Tag `vX.Y.Z` and move the major tag: `git tag -a vX.Y.Z -m … && git tag -fa v1 -m … && git push origin vX.Y.Z && git push -f origin v1`.
4. Publish a GitHub release for `vX.Y.Z` (it lists the action on the GitHub Marketplace).

Breaking input or output changes need a new major tag (`v2`); keep `v1` working.
