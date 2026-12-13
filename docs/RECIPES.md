# Recipes

Every recipe is a complete job; the files in [examples/](../examples/) are the same workflows ready to copy.

- [Pin the scanner version](#pin-the-scanner-version)
- [Monorepos](#monorepos)
- [Pull requests from forks](#pull-requests-from-forks)
- [Only one key](#only-one-key)
- [Run only when code changes](#run-only-when-code-changes)
- [Nightly scan](#nightly-scan)
- [Report only, never block](#report-only-never-block)
- [Stricter gates](#stricter-gates)
- [Use the outputs](#use-the-outputs)
- [Merge queues](#merge-queues)
- [Self-hosted runners and containers](#self-hosted-runners-and-containers)
- [GitHub Enterprise Server](#github-enterprise-server)
- [Sourcemark development environment](#sourcemark-development-environment)
- [Pin the action by commit](#pin-the-action-by-commit)

## Pin the scanner version

`version: latest` installs the newest scanner on every run. A new scanner version can find more, so a pipeline may fail
after an update without any change in your code. Pin it and update deliberately:

```yaml
- uses: bndernet/sourcemark-action@v1
  with:
    token: ${{ secrets.SOURCEMARK_INGEST_TOKEN }}
    pull-request-token: ${{ secrets.SOURCEMARK_PR_TOKEN }}
    version: 0.1.20261212074842
```

`https://cdn.bnder.net/scanner/LATEST` names the newest version. When a newer one exists, the run shows a notice and
the job summary says `(newer: …)`. Keep the version in a repository variable to update all workflows at once:
`version: ${{ vars.SOURCEMARK_VERSION }}`.

## Monorepos

Two ways, depending on how the code sources are set up in Sourcemark.

**One code source for the whole repository** (one data model): scan from the root and limit the scan to the code that
runs in production.

```yaml
- uses: bndernet/sourcemark-action@v1
  with:
    token: ${{ secrets.SOURCEMARK_INGEST_TOKEN }}
    pull-request-token: ${{ secrets.SOURCEMARK_PR_TOKEN }}
    include: |
      apps/api
      apps/web
      packages/db
    exclude: apps/api/legacy
```

**One code source per app** (separate data models, separate keys): a matrix with one secret pair per app.

```yaml
jobs:
  privacy:
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      matrix:
        include:
          - app: api
            token: SOURCEMARK_API_TOKEN
            pr-token: SOURCEMARK_API_PR_TOKEN
          - app: web
            token: SOURCEMARK_WEB_TOKEN
            pr-token: SOURCEMARK_WEB_PR_TOKEN
    steps:
      - uses: actions/checkout@v7
      - uses: bndernet/sourcemark-action@v1
        with:
          path: apps/${{ matrix.app }}
          token: ${{ secrets[matrix.token] }}
          pull-request-token: ${{ secrets[matrix.pr-token] }}
          comment: on-drift
```

Each matrix job gets its own artifact (`sourcemark-privacy-apps-api`, …) and its own pull request comment, because the
default `artifact-name` and `comment-id` include the path. A shared package used by both apps belongs to the scan of
each app that imports it: use `include:` with the app and its packages from the repository root rather than `path:` if
the analysis has to follow calls into `packages/`.

## Pull requests from forks

GitHub gives pull requests from forks no secrets. With the default `mode: auto` the action then scans locally and uploads
nothing; the manifest gates are reported as **not evaluated** (a pass checks nothing for them).

To compare fork pull requests with your decisions anyway, commit the manifest to the repository:

1. In Sourcemark: **Data model › Setup › Download manifest**. The file contains structured decisions only (field names,
   decisions, categories), no notes and no free text.
2. Commit it, for example as `.sourcemark/manifest.json`, and refresh it now and then (or from a scheduled workflow
   run by a maintainer).
3. Point fork runs at it:

```yaml
- uses: bndernet/sourcemark-action@v1
  with:
    token: ${{ secrets.SOURCEMARK_INGEST_TOKEN }}
    pull-request-token: ${{ secrets.SOURCEMARK_PR_TOKEN }}
    # Forks have no key: compare with the committed export instead of the live manifest.
    manifest: ${{ github.event.pull_request.head.repo.fork && '.sourcemark/manifest.json' || 'auto' }}
```

A pull request could edit the committed file to hide its own changes. Read it from the **base** branch instead, as
[examples/forks.yml](../examples/forks.yml) does (`git show FETCH_HEAD:.sourcemark/manifest.json` into the runner's
temp folder), and protect `.sourcemark/` with `CODEOWNERS`.

Never switch to `pull_request_target` to hand your keys to fork builds. See [Security](SECURITY.md#fork-pull-requests).

## Only one key

If you created just one access, pass it as `token`. Pull requests then use it too, and the run shows a notice. That is
fine for a **Pull request** access (it never writes; but then the default branch never registers new fields either, so
they stay "changes" until someone decides them). Avoid using a **Default branch** access on pull requests: it
registers the pull request's new fields as "open" before review.

## Run only when code changes

```yaml
on:
  pull_request:
    paths-ignore:
      - '**/*.md'
      - 'docs/**'
      - '.github/**'
```

Do not filter so narrowly that a pull request changing a schema file skips the check. If the check is *required* in
branch protection, skipped workflows block merging; use a path filter step instead (for example
`dorny/paths-filter`, pinned by SHA) and run the action conditionally inside an always-running job.

## Nightly scan

A scheduled scan of `main` keeps Sourcemark current when the scanner improves, even without new commits:

```yaml
on:
  schedule:
    - cron: '17 3 * * *'
  workflow_dispatch:

jobs:
  privacy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: bndernet/sourcemark-action@v1
        with:
          token: ${{ secrets.SOURCEMARK_INGEST_TOKEN }}
          version: latest
```

Scheduled runs use `token` (they are not pull requests), and the manifest gates do not apply (`gate-on: pull-request`).

## Report only, never block

```yaml
- uses: bndernet/sourcemark-action@v1
  with:
    token: ${{ secrets.SOURCEMARK_INGEST_TOKEN }}
    pull-request-token: ${{ secrets.SOURCEMARK_PR_TOKEN }}
    fail-job: false
    comment: on-drift
```

Gates and incomplete scans become warnings; the summary and the comment still list everything. Scanner errors (exit 1
and 2) still fail the job, so a broken setup does not go unnoticed. To skip gates entirely, set `fail-on: ''`.

## Stricter gates

```yaml
fail-on: new-personal-field,new-entity-with-personal-field,suggestion-changed,write-coverage-under=medium
require-manifest: true
```

- `suggestion-changed`: an accepted category no longer matches what the code suggests (useful after scanner updates).
- `write-coverage-under=medium`: fail when the scanner could follow less than a medium share of the write calls. Needs
  no manifest, so it applies on every event.
- `schema-partial=fixable`: fail while the declared data model has a gap you can fix (a filter, an unparsable file).
- `require-manifest: true`: fail when Sourcemark is unreachable or the key may not read the manifest, instead of
  reporting the gates as not evaluated. The scanner keeps an ETag cache only when `--manifest-cache` is passed via `args`.

## Use the outputs

```yaml
- uses: bndernet/sourcemark-action@v1
  id: sourcemark
  with:
    token: ${{ secrets.SOURCEMARK_INGEST_TOKEN }}
    pull-request-token: ${{ secrets.SOURCEMARK_PR_TOKEN }}
    fail-job: false
- name: Label the pull request
  if: github.event_name == 'pull_request' && steps.sourcemark.outputs.drift-items != '0'
  env:
    GH_TOKEN: ${{ github.token }}
  run: gh pr edit ${{ github.event.pull_request.number }} --add-label "privacy review"
```

`steps.sourcemark.outputs.report-dir` holds `report.json` (the full scan report), `explain.json` (the structured
explanation behind the summary), `drift.json` (`scanner-drift-report-1`) and `scanner.log`.

## Merge queues

`merge_group` runs are not pull request events, so by default they use `token` and skip the manifest gates. To gate
the queue as well, give it the *Pull request* access and every gate:

```yaml
on:
  pull_request:
  merge_group:

jobs:
  privacy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: bndernet/sourcemark-action@v1
        with:
          token: ${{ github.event_name == 'merge_group' && secrets.SOURCEMARK_PR_TOKEN || secrets.SOURCEMARK_INGEST_TOKEN }}
          pull-request-token: ${{ secrets.SOURCEMARK_PR_TOKEN }}
          gate-on: ${{ github.event_name == 'merge_group' && 'always' || 'pull-request' }}
```

## Self-hosted runners and containers

The runner needs Linux with glibc (x86-64 or arm64) or macOS on Apple silicon, plus `bash`, `curl`, `tar`, `gzip`,
`sha256sum` or `shasum`, OpenSSL 3, and Node.js 18+ for the job summary and comment (the scan works without Node; the
summary step then only warns).

In a `container:` job with a slim Debian or Ubuntu image, install the tools first:

```yaml
jobs:
  privacy:
    runs-on: ubuntu-latest
    container: debian:bookworm-slim
    steps:
      - run: apt-get update -qq && apt-get install -y -qq --no-install-recommends ca-certificates curl openssl git nodejs >/dev/null
      - uses: actions/checkout@v7
      - uses: bndernet/sourcemark-action@v1
        with:
          token: ${{ secrets.SOURCEMARK_INGEST_TOKEN }}
          pull-request-token: ${{ secrets.SOURCEMARK_PR_TOKEN }}
```

Alpine/musl images are not supported. Behind a proxy, set `HTTPS_PROXY` (and `NO_PROXY`) as job environment
variables; both the download and the scanner use them. Runners without access to `cdn.bnder.net` can mirror a release
(the folder with `install.sh`, `LATEST` and `<version>/`) and set `base-url:`; the signature check stays the same.

## GitHub Enterprise Server

Not tested on GHES yet. The action uses `actions/cache` and `actions/upload-artifact` (v4 and later of the artifact
action are not available on GHES): set `artifact: false`, and `cache: false` if the cache service is not set up. The
action itself must be available to the instance (GitHub Connect or a synced copy), and the runner must reach
`cdn.bnder.net` and `api.sourcemark.bnder.net`.

## Sourcemark development environment

Only for Bnder's own development and staging setups:

```yaml
base-url: https://cdn.bnder.dev/scanner      # releases signed with the development key
api-base: https://api.sourcemark.bnder.dev
```

A development release is signed with a different key than a production one and installs only with the installer of
its own host.

## Pin the action by commit

```yaml
- uses: bndernet/sourcemark-action@<full-commit-sha> # v1.0.0
```

and let Dependabot keep it current:

```yaml
# .github/dependabot.yml
version: 2
updates:
  - package-ecosystem: github-actions
    directory: /
    schedule:
      interval: weekly
```
