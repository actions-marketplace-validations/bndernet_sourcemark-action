# Tutorial: your first privacy gate in 10 minutes

By the end of this tutorial:

- every push to `main` keeps the data model in Sourcemark up to date,
- every pull request that adds a personal field (say `phone` on your `User` table) gets a failing check, an annotation
  on the line that declares the field and a comment that says what to do,
- and the check turns green once someone has decided the field in Sourcemark.

You need a GitHub repository with application code in TypeScript/JavaScript, Python or Java, admin rights on it (to add
secrets), and a Sourcemark account ([start a trial](https://sourcemark.bnder.net/pricing)).

> **No account yet, just curious?** Skip to [Try it without an account](#try-it-without-an-account): the action can scan
> locally and write the job summary without uploading anything.

## 1. Create the code source and two keys (Sourcemark, 3 minutes)

1. Sign in to Sourcemark and open **Set up the scanner**. Enter the repository name as it is called on GitHub, for
   example `online-shop`. This creates the *code source*: the place your scans are filed under.
2. Open **Data model › Scanner access** and create two accesses for that code source:

   | Access | Can | Use it for | GitHub secret |
   |---|---|---|---|
   | **Default branch** | upload scans, read the manifest, register new fields as "open" | pushes to `main` | `SOURCEMARK_INGEST_TOKEN` |
   | **Pull request** (never writes) | upload scans, read the manifest | pull requests | `SOURCEMARK_PR_TOKEN` |

   Each key is shown **once**, starts with `smk1.` and is valid for up to 90 days (30 by default). Copy it straight
   into the next step. Note the expiry date: you will create a new access and replace the secret before then.

Why two? A pull request is a proposal. If it could register its new fields in your data manifest, they would show up as
"open" there before anyone reviewed the code, and the next pull request with the same field would no longer be flagged.
The *Pull request* access compares without changing anything.

## 2. Add the secrets (GitHub, 1 minute)

In your repository: **Settings › Secrets and variables › Actions › New repository secret**.

- Name `SOURCEMARK_INGEST_TOKEN`, value: the *Default branch* key.
- Name `SOURCEMARK_PR_TOKEN`, value: the *Pull request* key.

With the GitHub CLI instead:

```bash
gh secret set SOURCEMARK_INGEST_TOKEN
```

```bash
gh secret set SOURCEMARK_PR_TOKEN
```

(each command asks for the value, so it never ends up in your shell history).

## 3. Add the workflow (1 minute)

Create `.github/workflows/sourcemark.yml` on a branch and merge it into `main` (or commit it to `main` directly):

```yaml
name: sourcemark
on:
  push:
    branches: [main]
  pull_request:

permissions:
  contents: read
  pull-requests: write

jobs:
  privacy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: bndernet/sourcemark-action@v1
        with:
          token: ${{ secrets.SOURCEMARK_INGEST_TOKEN }}
          pull-request-token: ${{ secrets.SOURCEMARK_PR_TOKEN }}
          comment: on-drift
```

If your default branch is not `main`, change `branches:`.

## 4. The first run on `main`: the baseline (2 minutes)

Open **Actions › sourcemark** and the run for your push. The job summary shows something like:

| | |
|---|---|
| Mode | run: scanned and uploaded to Sourcemark |
| Findings | 42, 17 with a personal-data hint (9 database writes, 5 HTTP requests, 3 log lines) |
| Code analysis scope | high |
| Declared data model | 12 entities, 96 fields; model analysis scope complete |
| Data manifest | no baseline yet: open the data model in Sourcemark and accept it once … |
| Pull request gates | `new-personal-field,new-entity-with-personal-field` apply to pull requests only … |

That is expected. The data manifest is the list of decisions your team makes about each field. An empty manifest would
report every field as new, so the first complete scan uploaded with the *Default branch* access becomes the
**baseline** automatically: all entities and fields are registered as "open". (If automatic registration is off, use
**Data model › Setup › Adopt the current scan as the baseline**.)

Now open **Data model** in Sourcemark. You will see your tables and collections, each field with a category hint
(contact details, name, financial / contract, …) and where the code writes it. You do not have to decide everything
today: open fields are "waiting for a decision", not failures. Pull requests are only checked for what *they* add.

> **The numbers are hints.** The scanner reads the code statically. A category comes from names and data flow; it is
> not proof that a field holds personal data, and a field without a hint is not proven harmless. The code analysis
> scope tells you how much of your code it could follow.

## 5. A pull request that adds a personal field (2 minutes)

Create a branch and add a field that clearly holds personal data. With Prisma:

```prisma
model User {
  id    Int     @id @default(autoincrement())
  email String  @unique
  phone String? // new
}
```

The same works for a TypeORM `@Column() phone: string`, a Django `phone = models.CharField(...)`, an SQLAlchemy
`Column(String)`, a JPA `@Column private String phone;`, a `CREATE TABLE`/`ALTER TABLE` in your SQL schema, or a new key
written to a Firestore document.

Push and open the pull request. Within a minute or two:

- The **sourcemark** check fails: *Gate not met*.
- **Files changed** shows an annotation on the `phone` line: *User.phone (contact details) is new and not in the data
  manifest yet. Decide it in Sourcemark → Data model.*
- A **comment** appears on the pull request with the table of changes and a link to Sourcemark.
- The **job summary** has the full picture, including the findings with a personal-data hint and what the scan could not
  analyse.

## 6. Decide the field, re-run, merge (1 minute)

In Sourcemark, open **Data model**, find `User.phone` and decide it: personal or not personal, the category, and if
you like the purpose and retention. Your decision is now part of the manifest.

Back in GitHub, re-run the failed job (**Re-run jobs › Re-run failed jobs**), or push another commit. The check is
green, and the comment changes to *No open changes*. Merge.

That is the loop: code introduces data, the check asks for a decision, the decision documents it, your records stay true.

## 7. Make it yours

- **Pin the scanner version** so a scanner update never changes a pipeline unnoticed:
  `version: 0.1.20261212074842`. The job summary and a notice tell you when a newer one exists.
- **Monorepo?** One step per app with `path:`, or `include:`. See [Recipes › Monorepos](RECIPES.md#monorepos).
- **Open-source project with fork pull requests?** See [Recipes › Fork pull requests](RECIPES.md#pull-requests-from-forks).
- **Stricter gates:** add `suggestion-changed` (a decided category no longer matches the code) or
  `write-coverage-under=medium` (fail when the scanner could follow too little of the code).
- **Just report, never block:** `fail-job: false`.
- **Key expiry:** add a calendar reminder a week before the expiry date. A run with an expired key fails with an
  authentication error; [Troubleshooting](TROUBLESHOOTING.md#the-key-was-refused) shows the fix.

## Try it without an account

`mode: scan` analyses the checkout on the runner and uploads nothing. No secret needed:

```yaml
name: sourcemark-local
on: [push, pull_request]
jobs:
  privacy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: bndernet/sourcemark-action@v1
        with:
          mode: scan
          fail-on: ''
```

The job summary lists the findings with a personal-data hint, the declared data model and the limits of the scan; the
artifact holds the full report (`sourcemark explain --report report.json --all` prints everything). Without Sourcemark
there is no data manifest, so there is nothing to compare and no drift gate. Locally the same scan is one command:

```bash
curl -fsSL https://cdn.bnder.net/scanner/install.sh | sh && ~/.local/bin/sourcemark
```
