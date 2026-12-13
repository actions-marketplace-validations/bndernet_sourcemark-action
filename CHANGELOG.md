# Changelog

All notable changes to this action. The scanner has its own versions (input `version`).

## v1.0.1 (2026-12-13)

- Shorter action description, within the GitHub Marketplace limit of 125 characters. No change in behaviour.

## v1.0.0 (2026-12-13)

First release.

- `run` mode: scan, upload findings and the declared data model to Sourcemark, compare with the data manifest, gate.
- `scan` mode: local analysis without upload or key; chosen automatically for pull requests from forks.
- Two keys: `token` (default-branch access) and `pull-request-token` (pull request access, never writes).
- `gate-on: pull-request` (default): manifest gates apply to pull requests; the default branch registers new fields.
- Signed install from `cdn.bnder.net` with version pinning, cached per version and platform; optional committed
  installer (`installer`).
- Job summary, annotations at the declaring line, optional pull request comment updated in place (`comment`).
- Artifact with report, explanation, drift report and log; step outputs for findings, scopes, drift and gate.
- Honest reporting: gates that could not be evaluated are said to have checked nothing.
