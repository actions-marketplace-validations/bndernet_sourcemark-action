// Pure rendering of the scanner's output (explain.json, drift.json) into the job summary, the pull request comment,
// annotations and step outputs. No I/O here, so the tests can feed fixtures. Node 18+, no dependencies.
//
// Honesty rules of the scanner apply to every sentence: a finding is a place where data may leave the code, a category
// is a hint and no proof, "nothing found" is not "nothing there", and a gate that was not evaluated checked nothing.

export const MANIFEST_GATES = ['new-personal-field', 'new-entity-with-personal-field', 'suggestion-changed'];

const KIND_LABELS = {
  new_personal_field: 'New personal field',
  new_entity_with_personal_field: 'New entity with personal data',
  new_field_no_suggestion: 'New field, no category hint',
  suggestion_changed: 'Category hint changed',
  reconfirm: 'Decided "not personal", now looks sensitive',
  needs_recategorisation: 'Decided category no longer exists',
  removed_in_code: 'No longer in the code',
  not_verifiable: 'Not verifiable in this scan',
  ambiguous_identity: 'Ambiguous entity identity',
};
const ANNOTATION_TEXT = {
  new_personal_field: 'is new and not in the data manifest yet. Decide it in Sourcemark → Data model.',
  new_entity_with_personal_field: 'is a new entity with personal-data hints, not in the data manifest yet. Decide it in Sourcemark → Data model.',
  new_field_no_suggestion: 'is new; no category hint. It is listed in Sourcemark for a decision.',
  suggestion_changed: 'has a category hint that differs from the accepted decision. Review it in Sourcemark → Data model.',
  reconfirm: 'was decided "not personal" but now looks sensitive. Reconfirm it in Sourcemark → Data model.',
  needs_recategorisation: 'has a decided category that no longer exists. Pick a current one in Sourcemark → Data model.',
  removed_in_code: 'is in the data manifest but no longer declared in the code.',
  not_verifiable: 'could not be checked by this scan (the model analysis scope is partial for its store).',
  ambiguous_identity: 'matches more than one entity of the data manifest; check the mapping in Sourcemark.',
};
// Kinds a person has to decide in Sourcemark (the rest are informational).
const ACTION_KINDS = new Set(['new_personal_field', 'new_entity_with_personal_field', 'suggestion_changed', 'reconfirm', 'needs_recategorisation', 'ambiguous_identity']);

const CATEGORY_LABELS = {
  contact: 'contact details',
  name: 'name',
  address: 'address',
  online_identifier: 'online identifier',
  location: 'location',
  financial_contract: 'financial / contract',
  free_text_potential: 'free text',
  special_candidate: 'special category (Art. 9) candidate',
  credentials: 'credentials',
  image: 'image',
  demographic: 'demographic',
};

const WRITE_STATE_LABELS = {
  written: 'written',
  written_fields_unknown: 'entity written, fields unknown',
  write_not_attributed: 'not determined',
  declared_no_write_observed: 'no write found',
};

const SINK_LABELS = {
  database_write: 'database write',
  database_delete: 'database delete',
  http_request: 'HTTP request',
  log: 'log line',
  device_storage: 'device storage',
};

const MANIFEST_STATES = {
  fresh: (m) => `revision ${m.revision ?? '?'} (current)`,
  stale_cache: (m) => `revision ${m.revision ?? '?'} from the cache, ${m.ageDays ?? '?'} days old: Sourcemark was not reachable`,
  unavailable: () => 'not reachable, so nothing was compared',
  unauthorised: () => 'the scanner key may not read it, so nothing was compared',
  not_established: () => 'no baseline yet: open the data model in Sourcemark and accept it once, then every scan is compared with it',
  unsupported_format: () => 'in a format this scanner version does not read; update the scanner',
  off: () => 'not compared (manifest: off, or mode scan without a manifest file)',
};

const RESULTS = {
  passed: { icon: '✅', text: 'Passed' },
  'gate-failed': { icon: '❌', text: 'Gate not met' },
  incomplete: { icon: '⚠️', text: 'Scan incomplete' },
  error: { icon: '❌', text: 'Scanner error' },
};

/** The scanner's own one-line reason ("run failed: …"), which names the fix. */
export function failureLine(log) {
  const lines = String(log ?? '').split(/\r?\n/).filter((l) => /^(run|scan|export|upload) failed: /.test(l));
  return lines.at(-1)?.slice(0, 600) ?? '';
}

export function resultOf(exitCode) {
  const code = Number(exitCode);
  if (code === 0) return 'passed';
  if (code === 4) return 'gate-failed';
  if (code === 3) return 'incomplete';
  return 'error';
}

export function label(map, value) {
  return map[value] ?? String(value ?? '').replaceAll('_', ' ');
}

export function cell(value) {
  return String(value ?? '').replace(/\r?\n/g, ' ').replaceAll('|', '\\|');
}

function truncate(text, max) {
  return text.length <= max ? text : `${text.slice(0, max).replace(/\s+\S*$/, '')} …`;
}

function plural(n, one, many) {
  return `${n} ${n === 1 ? one : many}`;
}

function categories(list) {
  if (!list || list.length === 0) return '—';
  return list.map((c) => label(CATEGORY_LABELS, c)).join(', ');
}

/** App URL of Sourcemark for the API or download host this job used. */
export function appUrl({ apiBase, baseUrl } = {}) {
  for (const candidate of [apiBase, baseUrl]) {
    if (!candidate) continue;
    try {
      const host = new URL(candidate).hostname;
      if (host.startsWith('api.')) return `https://${host.slice(4)}`;
      if (host.endsWith('bnder.dev')) return 'https://sourcemark.bnder.dev';
    } catch {
      /* not a URL: fall through */
    }
  }
  return 'https://sourcemark.bnder.net';
}

export function joinPath(root, file) {
  if (!file) return file;
  if (!root || root === '.') return file;
  return `${root.replace(/\/+$/, '')}/${file}`;
}

function entityName(item) {
  const key = item.key ?? {};
  return key.name ?? '?';
}

function driftSubject(item) {
  if (item.field) return `${entityName(item)}.${item.field}`;
  if (item.fields?.length) return `${entityName(item)} (${item.fields.slice(0, 6).join(', ')}${item.fields.length > 6 ? ', …' : ''})`;
  return entityName(item);
}

function driftCategory(item) {
  if (item.kind === 'suggestion_changed' && item.manifestCategory) {
    return `${label(CATEGORY_LABELS, item.manifestCategory)} → ${label(CATEGORY_LABELS, item.suggestion)}`;
  }
  if (item.suggestion) return label(CATEGORY_LABELS, item.suggestion);
  if (item.manifestCategory) return label(CATEGORY_LABELS, item.manifestCategory);
  return '—';
}

/** Findings with a personal-data hint, those that store or send data first. */
export function topFindings(explain, limit = 15) {
  const rank = { database_write: 0, database_delete: 1, http_request: 2, device_storage: 3, log: 4 };
  const all = [];
  for (const file of explain?.files ?? []) {
    for (const finding of file.findings ?? []) {
      const cats = [...new Set([...(finding.categories ?? []), ...(finding.wholeObjectCategories ?? [])])];
      if (cats.length === 0) continue;
      all.push({ file: file.file, line: finding.line, sink: finding.sink?.kind, description: finding.sink?.description, categories: cats });
    }
  }
  all.sort((a, b) => (rank[a.sink] ?? 9) - (rank[b.sink] ?? 9) || a.file.localeCompare(b.file) || a.line - b.line);
  return { total: all.length, items: all.slice(0, limit) };
}

/** Everything the summary, the comment, the annotations and the outputs need, from the raw inputs. */
export function analyse({ exitCode, explain, drift, failOn }) {
  const result = resultOf(exitCode);
  const summary = explain?.summary ?? {};
  const model = explain?.declaredModel;
  const entities = model?.entities ?? [];
  const fieldCount = entities.reduce((n, e) => n + (e.fields?.length ?? 0), 0);
  const items = drift?.items ?? [];
  const gates = String(failOn ?? '')
    .split(/[,\n]/)
    .map((s) => s.trim())
    .filter(Boolean);
  const manifestGates = gates.filter((g) => MANIFEST_GATES.includes(g));
  const driftEvaluated = drift?.evaluated === true;
  return {
    result,
    findings: summary.findings ?? null,
    personalFindings: summary.withPersonalDataHint ?? null,
    bySinkKind: summary.bySinkKind ?? {},
    codeScope: explain?.coverageGrade ?? explain?.codeScope ?? null,
    modelScope: model?.schemaScope ?? drift?.inventory?.schemaScope ?? null,
    entityCount: entities.length,
    fieldCount,
    driftEvaluated,
    driftItems: items.length,
    actionItems: items.filter((i) => ACTION_KINDS.has(i.kind)).length,
    awaitingDecision: drift?.counts?.awaitingDecision ?? 0,
    gateFailed: drift?.gate?.failed === true || result === 'gate-failed',
    gates,
    unevaluatedGates: driftEvaluated ? [] : manifestGates,
    items,
  };
}

export function outputs(a) {
  return {
    result: a.result,
    findings: a.findings ?? '',
    'personal-findings': a.personalFindings ?? '',
    'code-scope': a.codeScope ?? '',
    'model-scope': a.modelScope ?? '',
    'drift-evaluated': String(a.driftEvaluated),
    'drift-items': String(a.driftItems),
    'awaiting-decision': String(a.awaitingDecision),
    'gate-failed': String(a.gateFailed),
  };
}

function overviewRows(ctx, a) {
  const rows = [];
  rows.push(['Scanner', `${ctx.version}${ctx.latest && ctx.latest !== ctx.version ? ` (newer: ${ctx.latest})` : ''}`]);
  rows.push(['Mode', ctx.mode === 'run' ? 'run: scanned and uploaded to Sourcemark' : 'scan: analysed locally, nothing uploaded']);
  if (ctx.path && ctx.path !== '.') rows.push(['Path', `\`${ctx.path}\``]);
  if (a.findings !== null) {
    const kinds = Object.entries(a.bySinkKind)
      .filter(([, n]) => n > 0)
      .map(([k, n]) => `${n} ${label(SINK_LABELS, k)}`)
      .join(', ');
    rows.push(['Findings', `${a.findings}, ${a.personalFindings} with a personal-data hint${kinds ? ` (${kinds})` : ''}`]);
  }
  if (a.codeScope) rows.push(['Code analysis scope', a.codeScope]);
  if (a.modelScope) rows.push(['Declared data model', `${plural(a.entityCount, 'entity', 'entities')}, ${plural(a.fieldCount, 'field', 'fields')}; model analysis scope ${a.modelScope}`]);
  if (ctx.drift) {
    const m = ctx.drift.manifest ?? {};
    rows.push(['Data manifest', (MANIFEST_STATES[m.state] ?? (() => m.state))(m)]);
  }
  if (a.gates.length) {
    const status = a.gateFailed ? `**not met** (${ctx.drift?.gate?.failingItems ?? '?'} items)` : a.unevaluatedGates.length === a.gates.length ? '**not evaluated**' : 'met';
    rows.push(['Gate', `\`${a.gates.join(',')}\`: ${status}`]);
  }
  if (ctx.gatesDeferred) {
    rows.push(['Pull request gates', `\`${ctx.gatesDeferred}\` apply to pull requests only (gate-on: pull-request). Here a "Default branch" access lets Sourcemark register new fields as "open" for a decision instead of failing the job.`]);
  }
  return rows;
}

function driftTable(items, root, limit) {
  const lines = ['| Change | Field | Category hint | Write evidence | Declared at |', '|---|---|---|---|---|'];
  for (const item of items.slice(0, limit)) {
    const where = item.source ? `\`${cell(joinPath(root, item.source.file))}:${item.source.line}\`` : '—';
    lines.push(`| ${cell(label(KIND_LABELS, item.kind))} | \`${cell(driftSubject(item))}\` | ${cell(driftCategory(item))} | ${cell(label(WRITE_STATE_LABELS, item.writeState) || '—')} | ${where} |`);
  }
  if (items.length > limit) lines.push(`| … | ${items.length - limit} more in the drift report (artifact) | | | |`);
  return lines.join('\n');
}

const HONESTY =
  '<sub>Static analysis of the code as written. A finding is a place where data may leave your code; a category is a hint from names and data flow, not proof. A field without a finding is not proven harmless. Sourcemark helps you find what to document; it does not establish GDPR compliance.</sub>';

export function headline(a) {
  const r = RESULTS[a.result];
  return `${r.icon} ${r.text}`;
}

export function renderSummary(ctx, a) {
  const out = [];
  out.push(`## Sourcemark privacy scan · ${headline(a)}`);
  out.push('');
  if (a.result === 'error') {
    out.push(`The scanner stopped with exit status ${ctx.exitCode}.${ctx.failure ? '' : ' The log of the **Scan** step names the cause.'}${ctx.mode === 'run' ? ' If the upload failed, the batches kept for a retry are in the artifact (`sourcemark upload --bundle FILE`).' : ''}`);
    out.push('');
    if (ctx.failure) {
      out.push('```text', ctx.failure, '```', '');
    }
  }
  if (ctx.modeReason && ctx.mode === 'scan' && ctx.modeReason.includes('fork')) {
    out.push(`> ${ctx.modeReason}.`);
    out.push('');
  }
  out.push('| | |', '|---|---|');
  for (const [k, v] of overviewRows(ctx, a)) out.push(`| ${k} | ${cell(v)} |`);
  out.push('');

  if (a.unevaluatedGates.length) {
    out.push(`> [!WARNING]`);
    out.push(`> The gate${a.unevaluatedGates.length > 1 ? 's' : ''} \`${a.unevaluatedGates.join(', ')}\` compare with the data manifest, which this run could not use, so ${a.unevaluatedGates.length > 1 ? 'they' : 'it'} checked nothing. A pass here is no pass for ${a.unevaluatedGates.length > 1 ? 'them' : 'it'}. ${ctx.mode === 'scan' ? 'Without a scanner key, pass a manifest exported from Sourcemark as `manifest: path/to/manifest.json` to compare.' : 'Set `require-manifest: true` to fail instead.'}`);
    out.push('');
  }

  if (a.driftEvaluated) {
    if (a.items.length === 0) {
      out.push('### Changes against the data manifest');
      out.push('');
      out.push('None: every declared field this scan read is already decided in Sourcemark.');
    } else {
      out.push(`### Changes against the data manifest (${a.items.length})`);
      out.push('');
      out.push(driftTable(a.items, ctx.path, 50));
      out.push('');
      if (a.actionItems > 0) {
        out.push(`**What to do:** decide ${a.actionItems === 1 ? 'this field' : 'these fields'} in [Sourcemark](${ctx.appUrl}) (Data model): personal or not, category, purpose and retention. The next run compares with your decisions${a.gateFailed ? ' and the gate passes once nothing is left undecided' : ''}.`);
      }
      if (a.awaitingDecision > 0) out.push(`${plural(a.awaitingDecision, 'field is', 'fields are')} already waiting for a decision in Sourcemark.`);
    }
    out.push('');
  }

  if (ctx.explain) {
    const top = topFindings(ctx.explain, 15);
    if (top.total > 0) {
      out.push(`<details><summary>Findings with a personal-data hint (${top.total}${top.total > top.items.length ? `, first ${top.items.length}` : ''})</summary>`);
      out.push('');
      out.push('| Where | What | Category hint |', '|---|---|---|');
      for (const f of top.items) out.push(`| \`${cell(joinPath(ctx.path, f.file))}:${f.line}\` | ${cell(label(SINK_LABELS, f.sink))} | ${cell(categories(f.categories))} |`);
      out.push('');
      out.push('The full list: `sourcemark explain --report report.json --all` on the report in the artifact.');
      out.push('</details>');
      out.push('');
    }
    const limits = ctx.explain.notAnalysed ?? [];
    if (limits.length) {
      out.push(`<details><summary>What this scan could not analyse (${limits.length})</summary>`);
      out.push('');
      for (const l of limits.slice(0, 8)) out.push(`- ${truncate(cell(l), 400)}`);
      if (limits.length > 8) out.push(`- … ${limits.length - 8} more in explain.json (artifact)`);
      out.push('</details>');
      out.push('');
    }
  }
  if (ctx.runUrl) out.push(`Report, explanation and drift file: artifact of [this run](${ctx.runUrl}).`);
  out.push('');
  out.push(HONESTY);
  return out.join('\n') + '\n';
}

export function commentMarker(id) {
  return `<!-- sourcemark-action:${id} -->`;
}

export function renderComment(ctx, a) {
  const out = [commentMarker(ctx.commentId)];
  out.push(`### Sourcemark · ${headline(a)}${ctx.path && ctx.path !== '.' ? ` · \`${ctx.path}\`` : ''}`);
  out.push('');
  const facts = [];
  if (a.findings !== null) facts.push(`${a.personalFindings} of ${a.findings} findings with a personal-data hint`);
  if (a.codeScope) facts.push(`code analysis scope ${a.codeScope}`);
  if (a.modelScope) facts.push(`model analysis scope ${a.modelScope}`);
  if (facts.length) out.push(facts.join(' · '));
  out.push('');
  if (a.result === 'error') out.push(`The scanner stopped with exit status ${ctx.exitCode}${ctx.failure ? `: \`${cell(ctx.failure).slice(0, 300)}\`` : '; see the run log.'}`);
  if (a.unevaluatedGates.length) out.push(`> ⚠️ \`${a.unevaluatedGates.join(', ')}\` not evaluated: no data manifest was available, so nothing was compared.`);
  if (a.driftEvaluated && a.items.length) {
    out.push(`**${plural(a.items.length, 'change', 'changes')} against the data manifest:**`);
    out.push('');
    out.push(driftTable(a.items, ctx.path, 20));
    out.push('');
    if (a.actionItems > 0) out.push(`Decide ${a.actionItems === 1 ? 'it' : 'them'} in [Sourcemark](${ctx.appUrl}) → Data model, then re-run this check.`);
  } else if (a.driftEvaluated) {
    out.push('No changes against the data manifest. ✔');
  }
  out.push('');
  out.push(`${ctx.runUrl ? `[Full summary](${ctx.runUrl}) · ` : ''}scanner ${ctx.version} · <sub>Hints from static analysis, not proof.</sub>`);
  return out.join('\n') + '\n';
}

export function renderResolvedComment(ctx) {
  return `${commentMarker(ctx.commentId)}\n### Sourcemark · ✅ No open changes${ctx.path && ctx.path !== '.' ? ` · \`${ctx.path}\`` : ''}\n\nThe changes against the data manifest reported earlier are decided or gone.${ctx.runUrl ? ` [Latest run](${ctx.runUrl}).` : ''}\n`;
}

/** Whether the pull request comment should be written: 'post', 'resolve' (update an earlier one) or 'skip'. */
export function commentAction(setting, a) {
  if (setting === 'true') return 'post';
  if (setting !== 'on-drift') return 'skip';
  const needsAttention = (a.driftEvaluated && a.items.length > 0) || a.gateFailed || a.result === 'error' || a.unevaluatedGates.length > 0;
  return needsAttention ? 'post' : 'resolve';
}

function escapeData(s) {
  return String(s).replaceAll('%', '%25').replaceAll('\r', '%0D').replaceAll('\n', '%0A');
}
function escapeProperty(s) {
  return escapeData(s).replaceAll(':', '%3A').replaceAll(',', '%2C');
}

export function annotations(ctx, a, mode = 'drift') {
  if (mode === 'none') return [];
  const lines = [];
  for (const item of a.items) {
    if (!item.source?.file) continue;
    const level = ACTION_KINDS.has(item.kind) ? 'warning' : 'notice';
    const title = `Sourcemark: ${label(KIND_LABELS, item.kind)}`;
    const hint = item.suggestion || item.manifestCategory ? ` (${driftCategory(item)})` : '';
    const message = `${driftSubject(item)}${hint} ${ANNOTATION_TEXT[item.kind] ?? 'differs from the data manifest.'}`;
    lines.push(`::${level} file=${escapeProperty(joinPath(ctx.path, item.source.file))},line=${item.source.line},title=${escapeProperty(title)}::${escapeData(message)}`);
  }
  if (mode === 'findings' && ctx.explain) {
    for (const f of topFindings(ctx.explain, 40).items) {
      const message = `${label(SINK_LABELS, f.sink)} with a personal-data hint: ${categories(f.categories)}. A hint from names and data flow, not proof.`;
      lines.push(`::notice file=${escapeProperty(joinPath(ctx.path, f.file))},line=${f.line},title=${escapeProperty('Sourcemark finding')}::${escapeData(message)}`);
    }
  }
  return lines;
}
