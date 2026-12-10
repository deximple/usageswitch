#!/usr/bin/env node
// Standalone zero-dependency PR Risk Scorer & Synthetic Probe runner installed by `prodsrc kit`.
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';

const SENSITIVE_RE =
  /(?:^|[/._-])(?:payments?|billing|checkout|refunds?|settlement|revenuecat|paddle|auth|consent|permissions?|rls|migrations?|schema\.sql|deploy|wrangler|secrets?|workflows|keychain|privacy|account-deletion)(?:$|[/._-])/i;

function scoreChangedFiles(files) {
  const isDocsOrTest = (p) =>
    /\.(?:md|css|scss|svg|txt)$/i.test(p) ||
    p.toLowerCase().split(/[/._-]+/).some((seg) => ['docs', 'doc', 'tests', 'test', 'spec', 'locales', 'i18n'].includes(seg));

  const behavior = files.filter((f) => !isDocsOrTest(f.filename));
  const reasons = [];
  if (behavior.some((f) => SENSITIVE_RE.test(f.filename))) reasons.push([72, '민감 경로 변경 (결제·인증·마이그레이션·시크릿)']);
  else if (behavior.length > 0) reasons.push([32, '일반 동작 코드·설정 변경']);
  else if (files.length > 0) reasons.push([8, '문서·스타일·테스트 변경']);

  const churn = files.reduce((s, f) => s + (f.additions || 0) + (f.deletions || 0), 0);
  if (churn > 200) reasons.push([12, `변경 200줄 초과 (${churn}줄)`]);
  if (files.length > 10) reasons.push([10, `파일 10개 초과 (${files.length}개)`]);

  const score = Math.min(100, reasons.reduce((s, [pts]) => s + pts, 0));
  const grade = score >= 70 ? 'high' : score >= 25 ? 'medium' : 'low';
  return { score, grade, reasons };
}

async function runProbes() {
  if (!existsSync('.github/prodsrc/probes.json')) {
    process.stdout.write('No probes.json configured; skipping.\n');
    return;
  }
  const probes = JSON.parse(readFileSync('.github/prodsrc/probes.json', 'utf8'));
  let failed = 0;
  for (const p of probes) {
    if (p.kind !== 'http_get' && p.kind !== 'http_head') continue;
    const res = await fetch(p.target, { method: p.kind === 'http_head' ? 'HEAD' : 'GET', redirect: 'manual' });
    if (res.status !== p.expect_status) {
      failed += 1;
      process.stderr.write(`[FAIL] ${p.id}: expected ${p.expect_status}, got ${res.status}\n`);
    } else {
      process.stdout.write(`[PASS] ${p.id}: HTTP ${res.status}\n`);
    }
  }
  if (failed > 0) process.exitCode = 2;
}

if (process.argv.includes('--probe')) {
  await runProbes();
} else if (process.env.REPO_SLUG && process.env.PR_NUMBER) {
  const raw = execFileSync('gh', [
    'api',
    `repos/${process.env.REPO_SLUG}/pulls/${process.env.PR_NUMBER}/files?per_page=100`,
  ]).toString('utf8');
  const files = JSON.parse(raw);
  const risk = scoreChangedFiles(files);
  const hasReviewMd = existsSync('REVIEW.md');
  process.stdout.write(
    `prodsrc PR #${process.env.PR_NUMBER}: score=${risk.score}/100 grade=${risk.grade} REVIEW.md=${hasReviewMd}\n`,
  );
}
