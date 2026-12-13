# Sourcemark privacy scan for GitHub Actions

Find the places in your code that store or send personal data, keep your GDPR data map in
[Sourcemark](https://sourcemark.bnder.net) up to date on every push, and stop pull requests that add personal fields
nobody has decided on yet.

```yaml
- uses: bndernet/sourcemark-action@v1
  with:
    token: ${{ secrets.SOURCEMARK_INGEST_TOKEN }}
    pull-request-token: ${{ secrets.SOURCEMARK_PR_TOKEN }}
```

- **Finds** database writes and deletes, HTTP requests, log lines and device storage that may carry personal data,
  in TypeScript/JavaScript (also Vue and Svelte), Python and Java. It reads the declared data model too: Prisma,
  TypeORM, Drizzle, Django, SQLAlchemy, JPA, JDBC, SQL schemas, Firestore and more.
- **Compares** every scan with the decisions in your Sourcemark data manifest and lists what is new: a field that looks
  personal, a whole new table, a changed category.
- **Gates** pull requests: a new personal field fails the check until someone decides it in Sourcemark (personal or
  not, category, purpose, retention). The default branch never fails on it; it registers the field as "open" instead.
- **Reports** in the job summary, as annotations on the lines that declare the fields, and optionally as one pull
  request comment that is updated in place.
- **Reads, never runs** your code. No Node, Python or Java needed on the runner: the scanner is one signed binary.

New here? The [10-minute tutorial](docs/TUTORIAL.md) goes from zero to a working pull request gate.

## Quick start

1. In Sourcemark, open **Data model › Scanner access** of your code source and create two accesses:
   a **Default branch** access and a **Pull request** access. Copy each key when it is shown (keys start with `smk1.`).
2. In GitHub, add them as repository secrets (**Settings › Secrets and variables › Actions**):
   `SOURCEMARK_INGEST_TOKEN` (default branch) and `SOURCEMARK_PR_TOKEN` (pull request).
3. Add `.github/workflows/sourcemark.yml`:

```yaml
name: sourcemark
on:
  push:
    branches: [main]
  pull_request:

permissions:
  contents: read
  pull-requests: write # only for the comment; remove it together with `comment:`

jobs:
  privacy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: bndernet/sourcemark-action@v1
        with:
          token: ${{ secrets.SOURCEMARK_INGEST_TOKEN }}
          pull-request-token: ${{ secrets.SOURCEMARK_PR_TOKEN }}
          comment: on-drift
```

The first push to `main` uploads the first scan, which becomes the baseline of your data manifest. From then on every
pull request shows exactly the personal fields it introduces.

More workflows: [examples/](examples/) (minimal, monorepo, fork pull requests, nightly, report only, self-hosted and
GitHub Enterprise).

## What you get

**Job summary** of a pull request that adds two fields:

> ## Sourcemark privacy scan · ❌ Gate not met
>
> | | |
> |---|---|
> | Findings | 3, 3 with a personal-data hint (1 database write, 1 HTTP request, 1 log line) |
> | Code analysis scope | complete |
> | Declared data model | 1 entity, 5 fields; model analysis scope complete |
> | Data manifest | revision 7 (current) |
> | Gate | `new-personal-field,new-entity-with-personal-field`: **not met** (2 items) |
>
> | Change | Field | Category hint | Write evidence | Declared at |
> |---|---|---|---|---|
> | New personal field | `User.phone` | contact details | written | `prisma/schema.prisma:4` |
> | New personal field | `User.birthDate` | demographic | no write found | `prisma/schema.prisma:6` |
>
> **What to do:** decide these fields in Sourcemark (Data model) …

**Annotations** on `prisma/schema.prisma` line 4 and 6 in the pull request's *Files changed* view, and with
`comment: on-drift` a single comment that is updated on every push and marked resolved once the fields are decided.

The scan report, its explanation and the drift report are kept as a workflow artifact (`sourcemark-<job>`).

## How it works

```
install (signed, verified) ──► scan the checkout ──► upload findings + data model ──► compare with the manifest ──► gate
```

1. **Install.** Downloads the scanner for the runner's platform from `cdn.bnder.net`, verifies the Ed25519 signature of
   the release manifest and the archive checksum, and runs `sourcemark doctor`. The install is cached by version.
2. **Scan.** `sourcemark run` analyses the checkout statically. Test files, vendored code and developer tooling are
   skipped by default.
3. **Upload.** Findings and the declared data model (names of entities and fields, never values or source code) go to
   the code source of your key. Short redacted code excerpts are uploaded only with `upload-snippets: true` on a paid plan.
4. **Compare.** The scanner reads the data manifest (your decisions) and writes the drift report.
5. **Gate.** On pull requests, `fail-on` decides when the check fails. On the default branch the manifest gates do not
   apply (`gate-on: pull-request`); with a *Default branch* access, Sourcemark registers new fields as "open" so someone
   can decide them.

**Which key when.** A *Pull request* access uploads and compares but never changes the manifest; a *Default branch*
access may also register new fields. The action uses `pull-request-token` on `pull_request` events and `token`
everywhere else. Pull requests from forks get no secrets from GitHub: with `mode: auto` they are scanned locally,
nothing is uploaded, and the manifest gates are reported as not evaluated unless you pass an exported manifest file
(see [fork pull requests](docs/RECIPES.md#pull-requests-from-forks)).

## Inputs

| Input | Default | Description |
|---|---|---|
| `token` | | Scanner key of a **Default branch** access. Used on every event except pull requests. Falls back to the `SOURCEMARK_INGEST_TOKEN` environment variable. |
| `pull-request-token` | | Scanner key of a **Pull request** access, used on `pull_request` events. Without it pull requests use `token` (with a notice). |
| `mode` | `auto` | `auto`: `run` with a key, `scan` on fork pull requests, otherwise fail. `run`: scan, upload, compare. `scan`: local analysis only, nothing uploaded, no key needed. |
| `version` | `latest` | Scanner version, e.g. `0.1.20261212074842`. Pin it for reproducible builds; the summary tells you when a newer one exists. |
| `path` | `.` | Directory to scan, relative to the workspace. |
| `fail-on` | `new-personal-field,new-entity-with-personal-field` | Gate conditions (comma separated): `new-personal-field`, `new-entity-with-personal-field`, `suggestion-changed` (compare with the manifest); `schema-partial`, `schema-partial=fixable`, `write-coverage-under=high\|medium` (need no manifest). Empty: no gate. |
| `gate-on` | `pull-request` | `pull-request`: the manifest gates apply to pull requests only. `always`: to every event. |
| `manifest` | `auto` | `auto` (read from Sourcemark with the key), `off`, or the path of a manifest file downloaded from Sourcemark (Data model › Setup › Download manifest). |
| `require-manifest` | `false` | `true`: fail when the manifest cannot be used instead of reporting the manifest gates as not evaluated. |
| `include` | | Only these paths (one per line or comma separated). |
| `exclude` | | Leave these paths out. |
| `languages` | all | `typescript`, `python`, `java`, comma separated. |
| `include-tests` | `false` | Also analyse test files. |
| `upload-snippets` | `false` | Also upload short redacted code excerpts around findings (paid plan, and the setting must be on for the code source). |
| `args` | | Further scanner flags, e.g. `--scan-timeout 20m --exclude-seeds`. `sourcemark run --help` lists them all. |
| `api-base` | | Sourcemark API origin; empty for the one the release was built for. |
| `base-url` | `https://cdn.bnder.net/scanner` | Download location of the scanner. |
| `installer` | | Path of a reviewed, committed copy of the scanner's `install.sh`, used instead of downloading it (pins the trust anchor; see [Security](docs/SECURITY.md#supply-chain)). |
| `cache` | `true` | Keep the installed scanner in the Actions cache. |
| `summary` | `true` | Write the job summary. |
| `annotations` | `drift` | `drift`: annotate changes against the manifest. `findings`: also findings with a personal-data hint (at most 40). `none`. |
| `comment` | `false` | Pull request comment: `false`, `true` (always) or `on-drift` (only when there is something to decide; resolved in place afterwards). Needs `pull-requests: write`. |
| `comment-id` | job + path | Tells comments of several Sourcemark steps apart. |
| `github-token` | `${{ github.token }}` | Token for the comment. |
| `artifact` | `true` | Upload report, explanation, drift report and log as an artifact. |
| `artifact-name` | `sourcemark-<job>[-<path>]` | Set it in a matrix that scans the same path twice. |
| `artifact-retention-days` | | Days to keep the artifact (1-90); empty for the repository default. |
| `fail-on-incomplete` | `true` | Fail when the scan hit its time or size budget (exit status 3). |
| `fail-job` | `true` | `false`: report only; gates and incomplete scans never fail the job (errors still do). |

## Outputs

| Output | Description |
|---|---|
| `result` | `passed`, `gate-failed`, `incomplete` or `error` |
| `exit-code` | Scanner exit status: 0 passed, 1 error, 2 invalid usage, 3 incomplete, 4 gate not met |
| `version` | Installed scanner version |
| `mode` | `run` or `scan` |
| `fail-on` | Gates that applied to this event |
| `findings`, `personal-findings` | Number of findings, and of those with a personal-data hint |
| `code-scope`, `model-scope` | Code analysis scope (complete, high, medium, low) and model analysis scope (complete, partial, none) |
| `drift-evaluated` | `true` when the scan was compared with the data manifest |
| `drift-items` | Changes against the data manifest |
| `awaiting-decision` | Fields already waiting for a decision in Sourcemark |
| `gate-failed` | `true` when a gate was not met |
| `report-dir` | Folder with `report.json`, `explain.json`, `drift.json` and `scanner.log` |

```yaml
- uses: bndernet/sourcemark-action@v1
  id: sourcemark
  with:
    token: ${{ secrets.SOURCEMARK_INGEST_TOKEN }}
- run: echo "${{ steps.sourcemark.outputs.personal-findings }} findings with a personal-data hint"
```

## Runners

| Runner | Supported |
|---|---|
| `ubuntu-*` (x86-64), `ubuntu-*-arm` | yes |
| `macos-latest`, `macos-14`+ (Apple silicon) | yes |
| Self-hosted Linux with glibc (Debian, Ubuntu, RHEL family) | yes, with `curl`, `tar`, OpenSSL 3 and Node.js 18+ for the summary |
| `container:` jobs with a Debian/Ubuntu image | yes, install `curl ca-certificates openssl` first |
| Alpine / musl containers, Windows, macOS on Intel | no: run the job on `ubuntu-latest` (the result does not depend on the runner OS) |

## Permissions

```yaml
permissions:
  contents: read        # checkout
  pull-requests: write  # only with comment: true or on-drift
```

The scanner key never needs GitHub permissions. Do not use `pull_request_target` to give fork pull requests your
secrets; see [Security](docs/SECURITY.md).

## Exit codes

| Code | Meaning | Job |
|---|---|---|
| 0 | Done; every gate met, or none asked for | passes |
| 1 | Error: unreadable path, upload failed, manifest required but unusable, scanner error | fails |
| 2 | Invalid usage (unknown flag or gate); nothing was scanned | fails |
| 3 | Scan incomplete (time or size budget); the report states what is missing | fails unless `fail-on-incomplete: false` |
| 4 | A gate was not met; report and upload were still made | fails unless `fail-job: false` |

## What the result means

A finding is a place where data **may** leave your code. A category (contact details, name, …) is a hint from names
and data flow, not proof that personal data is processed. A field without a finding is not proven harmless, and the
code analysis scope says how much of your code the scan could follow. Sourcemark helps you find what to document; it
does not establish GDPR compliance by itself.

## Documentation

- [Tutorial: your first privacy gate in 10 minutes](docs/TUTORIAL.md)
- [Recipes](docs/RECIPES.md): monorepos, fork pull requests, pinning, nightly scans, path filters, report-only mode,
  self-hosted runners, GitHub Enterprise Server, Sourcemark development environment
- [Troubleshooting](docs/TROUBLESHOOTING.md)
- [Security and data](docs/SECURITY.md): what leaves the runner, key handling, supply chain
- [Changelog](CHANGELOG.md)
- [Contributing](CONTRIBUTING.md)

## Versioning

Use `bndernet/sourcemark-action@v1`: the major tag moves with compatible releases. For maximum supply-chain safety pin a
full commit SHA (`@<sha> # v1.0.0`) and let Dependabot update it. The scanner itself is versioned separately through the
`version` input.

## License

The action (this repository) is released under the [MIT License](LICENSE). The Sourcemark scanner it installs is
distributed by Bnder under its own terms (see `licenses/` in the installed bundle).
