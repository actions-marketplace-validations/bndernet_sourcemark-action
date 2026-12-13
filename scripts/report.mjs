// Report step: reads the scanner output of this run, writes the job summary, annotations and step outputs, and
// (when asked) creates or updates the pull request comment. Never changes the result of the job: a failure here is a
// warning. Node 18+ (global fetch), no dependencies.
import { appendFileSync, existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import {
  analyse,
  annotations,
  appUrl,
  commentAction,
  commentMarker,
  failureLine,
  outputs,
  renderComment,
  renderResolvedComment,
  renderSummary,
} from './render.mjs';

const env = process.env;

function readJson(file) {
  if (!existsSync(file)) return null;
  try {
    return JSON.parse(readFileSync(file, 'utf8'));
  } catch (error) {
    console.log(`::warning title=Sourcemark::Could not read ${file}: ${error.message}`);
    return null;
  }
}

function setOutput(name, value) {
  if (!env.GITHUB_OUTPUT) return;
  const text = String(value ?? '');
  if (text.includes('\n')) {
    const delimiter = `sm_${Math.random().toString(36).slice(2)}`;
    appendFileSync(env.GITHUB_OUTPUT, `${name}<<${delimiter}\n${text}\n${delimiter}\n`);
  } else {
    appendFileSync(env.GITHUB_OUTPUT, `${name}=${text}\n`);
  }
}

async function github(method, path, body) {
  const api = env.GITHUB_API_URL || 'https://api.github.com';
  const response = await fetch(`${api}${path}`, {
    method,
    headers: {
      authorization: `Bearer ${env.SM_GITHUB_TOKEN}`,
      accept: 'application/vnd.github+json',
      'x-github-api-version': '2022-11-28',
      'content-type': 'application/json',
      'user-agent': 'sourcemark-action',
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!response.ok) {
    const text = await response.text().catch(() => '');
    const error = new Error(`${method} ${path}: HTTP ${response.status} ${text.slice(0, 200)}`);
    error.status = response.status;
    throw error;
  }
  return response.status === 204 ? null : response.json();
}

async function findComment(repo, number, marker) {
  for (let page = 1; page <= 20; page++) {
    const comments = await github('GET', `/repos/${repo}/issues/${number}/comments?per_page=100&page=${page}`);
    const found = comments.find((c) => typeof c.body === 'string' && c.body.startsWith(marker));
    if (found) return found;
    if (comments.length < 100) return null;
  }
  return null;
}

async function comment(ctx, a) {
  const action = commentAction(env.INPUT_COMMENT || 'false', a);
  if (action === 'skip') return;
  const number = env.SM_PR_NUMBER;
  const repo = env.GITHUB_REPOSITORY;
  if (!number || !repo) {
    if (env.INPUT_COMMENT === 'true') console.log('Sourcemark: not a pull request, so no comment.');
    return;
  }
  if (!env.SM_GITHUB_TOKEN) {
    console.log('::warning title=Sourcemark::comment is set, but there is no github-token.');
    return;
  }
  try {
    const existing = await findComment(repo, number, commentMarker(ctx.commentId));
    if (action === 'resolve') {
      if (existing) await github('PATCH', `/repos/${repo}/issues/comments/${existing.id}`, { body: renderResolvedComment(ctx) });
      return;
    }
    const body = renderComment(ctx, a);
    if (existing) await github('PATCH', `/repos/${repo}/issues/comments/${existing.id}`, { body });
    else await github('POST', `/repos/${repo}/issues/${number}/comments`, { body });
    console.log(`Sourcemark: pull request comment ${existing ? 'updated' : 'written'}.`);
  } catch (error) {
    const hint =
      error.status === 403 || error.status === 404
        ? ' The job needs `permissions: pull-requests: write` (pull requests from forks never get it).'
        : '';
    console.log(`::warning title=Sourcemark::Could not write the pull request comment: ${error.message}.${hint}`);
  }
}

async function main() {
  const out = env.SM_OUT;
  const log = existsSync(join(out, 'scanner.log')) ? readFileSync(join(out, 'scanner.log'), 'utf8') : '';
  const explain = readJson(join(out, 'explain.json'));
  const drift = readJson(join(out, 'drift.json'));
  const runUrl = env.GITHUB_RUN_ID ? `${env.GITHUB_SERVER_URL || 'https://github.com'}/${env.GITHUB_REPOSITORY}/actions/runs/${env.GITHUB_RUN_ID}` : '';
  const ctx = {
    mode: env.SM_MODE,
    modeReason: env.SM_MODE_REASON,
    version: env.SM_VERSION,
    latest: env.SM_LATEST,
    exitCode: env.SM_EXIT_CODE,
    path: env.SM_PATH || '.',
    gatesDeferred: env.SM_GATES_DEFERRED || '',
    commentId: env.SM_COMMENT_ID || 'default',
    appUrl: appUrl({ apiBase: env.SM_API_BASE, baseUrl: env.SM_BASE_URL }),
    runUrl,
    explain,
    drift,
    failure: failureLine(log),
  };
  const a = analyse({ exitCode: ctx.exitCode, explain, drift, failOn: env.SM_FAIL_ON });

  for (const [name, value] of Object.entries(outputs(a))) setOutput(name, value);
  for (const line of annotations(ctx, a, env.INPUT_ANNOTATIONS || 'drift')) console.log(line);
  if (env.INPUT_SUMMARY !== 'false' && env.GITHUB_STEP_SUMMARY) appendFileSync(env.GITHUB_STEP_SUMMARY, renderSummary(ctx, a));
  await comment(ctx, a);

  console.log(
    `Sourcemark: ${a.result}; findings ${a.findings ?? '?'} (${a.personalFindings ?? '?'} with a personal-data hint); ` +
      `code analysis scope ${a.codeScope ?? '?'}; drift ${a.driftEvaluated ? `${a.driftItems} changes` : 'not evaluated'}.`,
  );
}

main().catch((error) => {
  console.log(`::warning title=Sourcemark::The report step failed: ${error.message}`);
});
