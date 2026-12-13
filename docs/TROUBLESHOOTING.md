# Troubleshooting

Start with the log of the **Scan** step: the scanner prints one line that says what failed and usually what to do. The
artifact (`sourcemark-<job>`) contains `scanner.log` and, when the scan finished, `report.json`.

## No scanner key for this event

```
Error: No scanner key for this event. Create the repository secret SOURCEMARK_INGEST_TOKEN …
```

The secret is missing, misspelled, or not available to this workflow:

- Repository secrets are under **Settings › Secrets and variables › Actions › Repository secrets**, not *Variables*.
- Environment secrets are only available to jobs that declare `environment:`.
- Organisation secrets must be shared with the repository.
- Dependabot pull requests read *Dependabot* secrets, not Actions secrets. Add the keys there too, or let Dependabot runs
  use `mode: scan`.

Pull requests from forks never get secrets; they are scanned locally automatically (`mode: auto`).

## The key was refused

```
run failed: Sourcemark refused … (HTTP 401 …); the key is not valid for this code source (revoked, expired, or for another source or Sourcemark); create a new key in Sourcemark
```

Keys expire after at most 90 days. In Sourcemark, open **Data model › Scanner access**, check the expiry date, create a
new access of the same kind and replace the GitHub secret. `HTTP 403` means the key may not do this (an older
upload-only access, for example); create a new one. `HTTP 404` usually means a wrong `api-base`.

`… no active trial or subscription for this application …`: the workspace's plan has ended or does not include this
code source. Check **Subscription and billing** in Sourcemark.

## Sourcemark could not be reached

```
run failed: Sourcemark could not be reached for batch 1 of 1 (…); retry with sourcemark upload --bundle "…"
```

The scan itself finished; the upload failed after several retries. The batches are kept in the artifact
(`sourcemark-retry-*.ndjson`). Re-run the job, or upload them later with `sourcemark upload --bundle FILE`. Behind a
proxy, set `HTTPS_PROXY` for the job.

## The manifest gates were not evaluated

```
WARNING: --fail-on new-personal-field was NOT evaluated: …
```

The scan could not be compared with the data manifest, so those gates checked nothing. The job summary says why:

| Data manifest says | Cause | Fix |
|---|---|---|
| no baseline yet | No complete scan was uploaded with a *Default branch* access, or automatic registration is off. | Push to the default branch with `token` set to a *Default branch* access, or **Data model › Setup › Adopt the current scan as the baseline**. |
| the scanner key may not read it | An older upload-only access. | Create a new access. |
| not reachable | Network problem or outage. | Re-run; `require-manifest: true` turns this into a failure. |
| not compared (mode scan …) | Fork pull request or `mode: scan` without a manifest file. | Pass an exported manifest as `manifest:` ([Recipes](RECIPES.md#pull-requests-from-forks)). |

## The check fails on fields that were already decided

The decision was saved for another code source, or the entity was renamed. Open the field in Sourcemark: a renamed
table or model can be linked to its old name (**Rename**), which keeps the decision. Make sure the workflow uses the keys
of the code source you are looking at.

## Every field shows up as new on the first pull request

The manifest has no baseline yet. Merge the workflow into the default branch first and let the push run upload a
complete scan (see the first row above).

## The scan was incomplete (exit status 3)

The scanner stopped at its time budget (30 minutes) or file limit (10,000 files per language). The report names what is
missing. Narrow the scan to production code with `include:`/`exclude:` (generated code, fixtures, vendored copies), or
split a monorepo into one job per app. `fail-on-incomplete: false` keeps the job green while you tune it.

## Install failed

- `This job runs in a musl (Alpine) container` / `Windows runners are not supported` / `macOS on Intel`: use
  `runs-on: ubuntu-latest` (or a Debian/Ubuntu container).
- `openssl … -rawin` / `Ed25519 self-test`: the image has OpenSSL 1.1 (Debian 11, Ubuntu 20.04). Use a newer image, or on
  macOS self-hosted runners `brew install openssl@3`.
- `Could not read the newest scanner version` / download errors: the runner cannot reach `cdn.bnder.net`. Check the
  proxy and firewall, or mirror the release and set `base-url:`.
- `signature` or `checksum` errors: do not work around them. Re-run once; if it persists, report it
  ([Security](SECURITY.md#reporting-a-vulnerability)).

## No pull request comment

- The job needs `permissions: pull-requests: write` (the run shows a warning with HTTP 403 otherwise).
- Fork pull requests never get write permissions; the summary and annotations still work.
- `comment: on-drift` writes only when there is something to decide, a gate failed, or the gates could not be
  evaluated; it updates an earlier comment to *No open changes* afterwards.

## No annotations in Files changed

Annotations are attached to the line that declares the field. GitHub shows at most 10 warning annotations per step in
the *Files changed* view and 50 per job; the job summary always has the full list. Paths are relative to the
repository root: if you scan a sub folder with `path:`, the action prefixes it.

## The summary says "Could not be written (is Node.js on this runner?)"

The summary and comment need Node.js 18 or later on `PATH`. GitHub-hosted runners have it; on self-hosted runners and
in containers install it, or ignore the warning (the scan, gates, outputs from the scan step and the artifact work
without it).

## A matrix fails with "an artifact with this name already exists"

Two matrix jobs scan the same `path`. Set `artifact-name: sourcemark-${{ matrix.app }}` (and `comment-id:` if both
comment).

## Still stuck?

Run the same scan locally to see the full explanation:

```bash
curl -fsSL https://cdn.bnder.net/scanner/install.sh | sh
```

```bash
~/.local/bin/sourcemark explain --root . --all
```

and contact support from Sourcemark (**Help**) with the scanner version and the failing line of the log. Do not send the
key.
