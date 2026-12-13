// node --test test/
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import {
  analyse,
  annotations,
  appUrl,
  cell,
  commentAction,
  commentMarker,
  failureLine,
  outputs,
  renderComment,
  renderResolvedComment,
  renderSummary,
  resultOf,
  topFindings,
} from '../scripts/render.mjs';

const fixture = (name) => JSON.parse(readFileSync(new URL(`./fixtures/${name}`, import.meta.url), 'utf8'));
const explain = fixture('explain.json');
const driftFailed = fixture('drift-gate-failed.json');
const driftUnevaluated = fixture('drift-unevaluated.json');
const driftClean = { ...driftFailed, items: [], counts: { ...driftFailed.counts, byKind: {} }, gate: { failOn: ['new-personal-field'], failed: false, failingItems: 0 } };

const ctx = (over = {}) => ({
  mode: 'run',
  version: '0.1.20261212074842',
  latest: '0.1.20261212074842',
  exitCode: 0,
  path: '.',
  commentId: 'scan',
  appUrl: 'https://sourcemark.bnder.net',
  runUrl: 'https://github.com/o/r/actions/runs/1',
  explain,
  drift: driftClean,
  ...over,
});

test('exit codes map to results', () => {
  assert.equal(resultOf(0), 'passed');
  assert.equal(resultOf('4'), 'gate-failed');
  assert.equal(resultOf(3), 'incomplete');
  assert.equal(resultOf(1), 'error');
  assert.equal(resultOf(2), 'error');
  assert.equal(resultOf(130), 'error');
});

test('app URL follows the API or download host', () => {
  assert.equal(appUrl({}), 'https://sourcemark.bnder.net');
  assert.equal(appUrl({ apiBase: 'https://api.sourcemark.bnder.dev' }), 'https://sourcemark.bnder.dev');
  assert.equal(appUrl({ baseUrl: 'https://cdn.bnder.dev/scanner' }), 'https://sourcemark.bnder.dev');
  assert.equal(appUrl({ apiBase: 'not a url', baseUrl: 'https://cdn.bnder.net/scanner' }), 'https://sourcemark.bnder.net');
});

test('table cells cannot break the table', () => {
  assert.equal(cell('a|b\nc'), 'a\\|b c');
});

test('analyse: gate failed with three new personal fields', () => {
  const a = analyse({ exitCode: 4, explain, drift: driftFailed, failOn: 'new-personal-field' });
  assert.equal(a.result, 'gate-failed');
  assert.equal(a.findings, 3);
  assert.equal(a.personalFindings, 3);
  assert.equal(a.codeScope, 'complete');
  assert.equal(a.modelScope, 'complete');
  assert.equal(a.entityCount, 1);
  assert.equal(a.fieldCount, 5);
  assert.equal(a.driftEvaluated, true);
  assert.equal(a.driftItems, 3);
  assert.equal(a.actionItems, 3);
  assert.equal(a.gateFailed, true);
  assert.deepEqual(a.unevaluatedGates, []);
  assert.deepEqual(outputs(a), {
    result: 'gate-failed',
    findings: 3,
    'personal-findings': 3,
    'code-scope': 'complete',
    'model-scope': 'complete',
    'drift-evaluated': 'true',
    'drift-items': '3',
    'awaiting-decision': '0',
    'gate-failed': 'true',
  });
});

test('analyse: manifest gates without a manifest are reported as not evaluated', () => {
  const a = analyse({ exitCode: 0, explain, drift: driftUnevaluated, failOn: 'new-personal-field, write-coverage-under=high' });
  assert.equal(a.result, 'passed');
  assert.equal(a.driftEvaluated, false);
  assert.deepEqual(a.unevaluatedGates, ['new-personal-field']);
  const md = renderSummary(ctx({ drift: driftUnevaluated }), a);
  assert.match(md, /\[!WARNING\]/);
  assert.match(md, /checked nothing/);
  assert.match(md, /not reachable/);
});

test('analyse works without explain and drift (scanner error)', () => {
  const a = analyse({ exitCode: 1, explain: null, drift: null, failOn: '' });
  assert.equal(a.result, 'error');
  assert.equal(a.findings, null);
  const md = renderSummary(ctx({ explain: null, drift: null, exitCode: 1 }), a);
  assert.match(md, /Scanner error/);
  assert.match(md, /exit status 1/);
  assert.doesNotMatch(md, /undefined|null/);
});

test('an error shows the scanner\'s own reason', () => {
  const log = 'Sourcemark scanner 0.1\nrun failed: Sourcemark refused the upload (HTTP 401); create a new key in Sourcemark\n';
  const failure = failureLine(log);
  assert.equal(failure, 'run failed: Sourcemark refused the upload (HTTP 401); create a new key in Sourcemark');
  assert.equal(failureLine('all good'), '');
  const a = analyse({ exitCode: 1, explain: null, drift: null, failOn: '' });
  assert.match(renderSummary(ctx({ explain: null, drift: null, exitCode: 1, failure }), a), /```text\nrun failed: Sourcemark refused/);
  assert.match(renderComment(ctx({ explain: null, drift: null, exitCode: 1, failure }), a), /HTTP 401/);
});

test('summary of a failed gate lists the fields and what to do', () => {
  const a = analyse({ exitCode: 4, explain, drift: driftFailed, failOn: 'new-personal-field' });
  const md = renderSummary(ctx({ exitCode: 4, drift: driftFailed, path: 'apps/web' }), a);
  assert.match(md, /❌ Gate not met/);
  assert.match(md, /\| New personal field \| `User\.phone` \| contact details \| written \| `apps\/web\/prisma\/schema\.prisma:4` \|/);
  assert.match(md, /\| New personal field \| `User\.birthDate` \| demographic \| no write found \|/);
  assert.match(md, /decide these fields in \[Sourcemark\]\(https:\/\/sourcemark\.bnder\.net\)/);
  assert.match(md, /revision 7 \(current\)/);
  assert.match(md, /not proof/);
  assert.doesNotMatch(md, /undefined/);
});

test('summary of a clean run says so', () => {
  const a = analyse({ exitCode: 0, explain, drift: driftClean, failOn: 'new-personal-field' });
  const md = renderSummary(ctx(), a);
  assert.match(md, /✅ Passed/);
  assert.match(md, /None: every declared field this scan read is already decided/);
  assert.match(md, /`new-personal-field`: met/);
});

test('a fork fallback explains why nothing was uploaded', () => {
  const a = analyse({ exitCode: 0, explain, drift: null, failOn: '' });
  const reason = 'pull request from a fork: GitHub gives it no secrets, so the scan ran locally and nothing was uploaded';
  assert.match(renderSummary(ctx({ mode: 'scan', modeReason: reason, drift: null }), a), /from a fork/);
  assert.doesNotMatch(renderSummary(ctx({ mode: 'scan', modeReason: 'mode: scan', drift: null }), a), /^> mode/m);
});

test('top findings put stores and transfers before logs', () => {
  const top = topFindings(explain, 2);
  assert.equal(top.total, 3);
  assert.deepEqual(
    top.items.map((f) => f.sink),
    ['database_write', 'http_request'],
  );
});

test('annotations point at the declaration, relative to the workspace', () => {
  const a = analyse({ exitCode: 4, explain, drift: driftFailed, failOn: 'new-personal-field' });
  const lines = annotations(ctx({ path: 'apps/web', drift: driftFailed }), a, 'drift');
  assert.equal(lines.length, 3);
  assert.match(lines[0], /^::warning file=apps\/web\/prisma\/schema\.prisma,line=6,title=Sourcemark%3A New personal field::User\.birthDate \(demographic\) is new/);
  assert.equal(annotations(ctx(), a, 'none').length, 0);
  const withFindings = annotations(ctx({ drift: driftFailed }), a, 'findings');
  assert.equal(withFindings.length, 6);
  assert.match(withFindings[3], /^::notice file=src\/db\.ts,line=6,title=Sourcemark finding::database write/);
});

test('annotation data is escaped', () => {
  const drift = { ...driftFailed, items: [{ kind: 'removed_in_code', key: { name: 'A,B' }, field: 'x%y', source: { file: 'a:b,c.sql', line: 1 } }] };
  const a = analyse({ exitCode: 0, explain: null, drift, failOn: '' });
  const [line] = annotations(ctx(), a, 'drift');
  assert.equal(line.startsWith('::notice file=a%3Ab%2Cc.sql,line=1,'), true);
  assert.match(line, /A,B\.x%25y is in the data manifest but no longer declared/);
});

test('comment: marker, content and when to write it', () => {
  const failed = analyse({ exitCode: 4, explain, drift: driftFailed, failOn: 'new-personal-field' });
  const clean = analyse({ exitCode: 0, explain, drift: driftClean, failOn: 'new-personal-field' });
  const body = renderComment(ctx({ exitCode: 4, drift: driftFailed }), failed);
  assert.equal(body.startsWith(commentMarker('scan')), true);
  assert.match(body, /3 changes against the data manifest/);
  assert.match(body, /Decide them in \[Sourcemark\]/);
  assert.match(renderComment(ctx(), clean), /No changes against the data manifest/);
  assert.match(renderResolvedComment(ctx()), /No open changes/);

  assert.equal(commentAction('false', failed), 'skip');
  assert.equal(commentAction('true', clean), 'post');
  assert.equal(commentAction('on-drift', failed), 'post');
  assert.equal(commentAction('on-drift', clean), 'resolve');
  const unevaluated = analyse({ exitCode: 0, explain, drift: driftUnevaluated, failOn: 'new-personal-field' });
  assert.equal(commentAction('on-drift', unevaluated), 'post');
});
