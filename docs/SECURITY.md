# Security and data

## What leaves the runner

| Mode | Sent to Sourcemark (`api.sourcemark.bnder.net`) | Never sent |
|---|---|---|
| `run` | Findings: file paths, line numbers, the kind of operation (database write, HTTP request, log line, …), category hints, names of fields and tables. The declared data model: names of entities and fields, their category hints and write evidence. The commit SHA. | Source code, values, secrets, environment variables. Code excerpts only with `upload-snippets: true` (paid plan, setting on in Sourcemark): at most 7 lines per finding, with string and number values, e-mail addresses, IBANs, phone numbers and key-like strings replaced before upload; files such as `.env`, `*.pem` and `*.key` are never read for excerpts. |
| `scan` | Nothing. | Everything. |

Other network requests: the scanner download from `cdn.bnder.net` (`install.sh`, `LATEST`, the release archive and its
signed manifest), and in `run` mode the scanner settings and the data manifest of your code source. The action itself
calls the GitHub API only to write the pull request comment when `comment` is set.

The workflow artifact (report, explanation, drift report, log) stays in your GitHub repository with its normal access
rules. It contains the same kind of information as the upload (paths, names, categories), no values. Turn it off with
`artifact: false` or shorten it with `artifact-retention-days`.

## The scanner reads, it never runs your code

The scanner parses the checkout. It does not install dependencies, run build scripts, hooks or tests, or evaluate
configuration files as code. That makes it safe to scan untrusted pull request code, as long as the rest of your
workflow does not run it with secrets present.

## Supply chain

- **Signed releases.** The installer verifies the Ed25519 signature of each release manifest against the publisher key
  it carries, checks the archive's SHA-256 and size against the signed values, rejects archive entries outside the
  bundle (absolute paths, `..`, hard links, devices, symlinks leaving the bundle), and runs `sourcemark doctor` before
  the scanner is used. A failed check installs nothing.
- **The installer is the trust anchor.** It carries the publisher key and is downloaded over HTTPS from the release host
  on each run. If that is not acceptable, vendor it: download `https://cdn.bnder.net/scanner/install.sh` once, review
  it, commit it, and pass its path as `installer: .github/sourcemark-install.sh`. The action then never downloads an
  installer; a key rotation by Bnder means updating that file.
- **Pinned dependencies.** The action's own dependencies (`actions/cache`, `actions/upload-artifact`) are pinned to full
  commit SHAs. Pin this action the same way (`uses: bndernet/sourcemark-action@<sha> # v1.0.0`).
- **Pin the scanner** with `version:`. The unpinned `LATEST` pointer is not signed; a compromised host could point it at
  an older signed release. Pinned versions are not affected.
- **Cache.** With `cache: true` the installed scanner is restored from the GitHub Actions cache on later runs and not
  re-verified. Caches written on the default branch are readable by all branches; caches written by a pull request are
  scoped to it. Writing to the default branch's cache requires a workflow run on that branch, that is, write access to
  the repository. Set `cache: false` to verify the download on every run.

## Keys

- Pass keys only from secrets: `token: ${{ secrets.SOURCEMARK_INGEST_TOKEN }}`. The action masks them in the log and
  hands them to the scanner through the environment, never on its command line. In `scan` mode the key is removed from
  the scanner's environment.
- A key can only upload scans for its code source and read that source's manifest (and, for a *Default branch* access,
  register new fields). It cannot read your findings, decisions or anything else in Sourcemark.
- Keys expire after at most 90 days. Revoke one in **Data model › Scanner access** at any time.
- Use a **Pull request** access for pull requests (`pull-request-token`). A *Default branch* access registers new fields
  in the manifest, which should only happen for reviewed code.

## Fork pull requests

GitHub does not pass secrets to workflows triggered by `pull_request` from a fork. The action detects this and scans
locally without uploading. **Do not** work around it with `pull_request_target`: that event runs with your secrets, and
any step that builds or runs the fork's code could read them. If you use `pull_request_target` anyway (for example to
comment), the action warns; never combine it with a step that runs the pull request's code. To compare fork pull
requests with your decisions, commit an exported manifest and pass it as `manifest:` (see
[Recipes](RECIPES.md#pull-requests-from-forks)).

## Reporting a vulnerability

Please do not open a public issue. Write to contact@bnder.net with the subject "Security" (see
[sourcemark.bnder.net/security](https://sourcemark.bnder.net/security)).
