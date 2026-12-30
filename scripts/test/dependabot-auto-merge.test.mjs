import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import {
  chmodSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

import { stepScript, workflowText } from '../workflow-step.mjs';

const ROOT_WORKFLOW = 'dependabot-auto-merge.yml';
const REPO = 'chriskelly/wish-together';
const PR_URL = 'https://github.com/chriskelly/wish-together/pull/300';
const HEAD_SHA = '71e0f5acd574e23b7604c615c5f2549f37485092';
const CHECKS = [
  'Test & build (iOS)',
  'Analyze, test, build & deploy',
  'Emulator suite',
  'Workflows, Fastlane, scripts & dev runner',
];

const DISARM_STEP = 'Disarm auto-merge before re-evaluating';
const PREREQUISITES_STEP = 'Check auto-merge prerequisites';
const ENABLE_STEP = 'Enable auto-merge for non-major updates';

const dependabotCommit = (sha, overrides = {}) => ({
  sha,
  author: { login: 'dependabot[bot]' },
  committer: { login: 'web-flow' },
  commit: { verification: { verified: true } },
  ...overrides,
});

const requiredChecks = (contexts) => [
  {
    type: 'required_status_checks',
    parameters: {
      required_status_checks: contexts.map((context) => ({ context, integration_id: 15368 })),
    },
  },
];

const DEFAULT_FIXTURES = {
  repo: { allow_auto_merge: true },
  rules: requiredChecks(CHECKS),
  commits: [dependabotCommit(HEAD_SHA)],
  pr: { autoMergeRequest: null },
};

function runStep({ stepName, env = {}, fixtures = {}, t }) {
  const dir = mkdtempSync(join(tmpdir(), 'dependabot-auto-merge-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));

  const bin = join(dir, 'bin');
  const files = join(dir, 'fixtures');
  mkdirSync(bin);
  mkdirSync(files);

  const calls = join(dir, 'calls');
  const merged = { ...DEFAULT_FIXTURES, ...fixtures };
  const writeFixture = (name, value) => {
    const file = join(files, name);
    writeFileSync(file, typeof value === 'string' ? value : JSON.stringify(value));
    return file;
  };

  const stubEnv = {
    STUB_REPO: writeFixture('repo.json', merged.repo),
    STUB_RULES: writeFixture('rules.json', merged.rules),
    STUB_COMMITS: writeFixture('commits.json', merged.commits),
    STUB_PR: writeFixture('pr.json', merged.pr),
  };

  writeFileSync(
    join(bin, 'gh'),
    `#!/usr/bin/env bash
set -euo pipefail
printf '%s\\n' "$*" >> "$STUB_CALLS"
if [ "$1" = "pr" ] && [ "$2" = "view" ]; then
  if [ "${'$'}{STUB_VIEW_FAIL:-0}" = "1" ]; then
    echo "gh: view failed" >&2
    exit 1
  fi
  shift 2
  jq_expr=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) shift 2 ;;
      --jq) jq_expr="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
  if [ -n "$jq_expr" ]; then jq -r "$jq_expr" "$STUB_PR"; else cat "$STUB_PR"; fi
  exit 0
fi
if [ "$1" = "pr" ] && [ "$2" = "merge" ]; then
  case " $* " in
    *" --disable-auto "*)
      if [ "${'$'}{STUB_DISABLE_FAIL:-0}" = "1" ]; then
        echo "gh: disable-auto failed" >&2
        exit 1
      fi
      if [ "${'$'}{STUB_IGNORE_DISABLE:-0}" != "1" ]; then
        printf '%s\\n' '{"autoMergeRequest":null}' > "$STUB_PR"
      fi
      ;;
  esac
  exit 0
fi
if [ "$1" = "api" ]; then
  shift
  jq_expr=""
  endpoint=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --paginate) shift ;;
      --jq) jq_expr="$2"; shift 2 ;;
      -H|--header) shift 2 ;;
      -*) shift ;;
      *) [ -z "$endpoint" ] && endpoint="$1"; shift ;;
    esac
  done
  case "$endpoint" in
    *"/pulls/"*"/commits"*) source="$STUB_COMMITS" ;;
    *"/rules/branches/"*) source="$STUB_RULES" ;;
    *) source="$STUB_REPO" ;;
  esac
  if [ -n "$jq_expr" ]; then jq -r "$jq_expr" "$source"; else cat "$source"; fi
  exit 0
fi
echo "stub gh: unhandled arguments: $*" >&2
exit 99
`,
  );
  chmodSync(join(bin, 'gh'), 0o755);

  const result = spawnSync(
    'bash',
    ['--noprofile', '--norc', '-eo', 'pipefail', '-c', stepScript(ROOT_WORKFLOW, stepName)],
    {
      cwd: dir,
      encoding: 'utf8',
      timeout: 30_000,
      env: {
        PATH: `${bin}:${process.env.PATH}`,
        HOME: process.env.HOME,
        GITHUB_REPOSITORY: REPO,
        STUB_CALLS: calls,
        ...stubEnv,
        ...env,
      },
    },
  );
  assert.equal(result.signal, null, 'the step hung');
  assert.equal(result.error, undefined, `could not spawn the step: ${result.error?.message}`);

  let recorded = '';
  try {
    recorded = readFileSync(calls, 'utf8');
  } catch {
    recorded = '';
  }

  return {
    status: result.status,
    output: `${result.stdout ?? ''}${result.stderr ?? ''}`,
    calls: recorded.split('\n').filter(Boolean),
  };
}

test('workflow disarms auto-merge before metadata and re-enables it last', () => {
  const text = workflowText(ROOT_WORKFLOW);
  const disarm = text.indexOf(`- name: ${DISARM_STEP}`);
  const metadata = text.indexOf('- name: Dependabot metadata');
  const prerequisites = text.indexOf(`- name: ${PREREQUISITES_STEP}`);
  const enable = text.indexOf(`- name: ${ENABLE_STEP}`);

  assert.ok(disarm >= 0 && metadata > disarm, 'auto-merge is not disarmed first');
  assert.ok(prerequisites > metadata && enable > prerequisites, 'steps out of order');
});

test('disarm step is unconditional', () => {
  const text = workflowText(ROOT_WORKFLOW);
  const disarm = text.indexOf(`- name: ${DISARM_STEP}`);
  const metadata = text.indexOf('- name: Dependabot metadata');
  const disarmLines = text.slice(disarm, metadata).split('\n');

  assert.ok(!disarmLines.some((line) => /^\s+if:/.test(line)));
});

test('workflow re-evaluates on synchronize for same-repo Dependabot PRs', () => {
  const text = workflowText(ROOT_WORKFLOW);

  assert.match(
    text,
    /pull_request_target:\s*\n\s+branches: \[master\]\s*\n\s+types: \[opened, synchronize, reopened\]/,
  );
  assert.match(text, /github\.event\.pull_request\.user\.login == 'dependabot\[bot\]'/);
  assert.match(text, /github\.event\.pull_request\.head\.repo\.full_name == github\.repository/);
});

test('disarm step disables an existing auto-merge request', (t) => {
  const r = runStep({
    stepName: DISARM_STEP,
    env: { GH_TOKEN: 'pat', PR_URL },
    fixtures: { pr: { autoMergeRequest: { enabledBy: { login: 'x' } } } },
    t,
  });

  assert.equal(r.status, 0, r.output);
  assert.equal(r.calls.length, 3);
  assert.match(r.calls[0], /pr view/);
  assert.match(r.calls[1], /pr merge --disable-auto/);
  assert.match(r.calls[2], /pr view/);
});

test('disarm step leaves an unarmed PR alone', (t) => {
  const r = runStep({
    stepName: DISARM_STEP,
    env: { GH_TOKEN: 'pat', PR_URL },
    t,
  });

  assert.equal(r.status, 0, r.output);
  assert.equal(r.calls.length, 1);
  assert.match(r.calls[0], /pr view/);
});

test('disarm step fails when the token secret is missing', (t) => {
  const r = runStep({ stepName: DISARM_STEP, env: { GH_TOKEN: '', PR_URL }, t });

  assert.equal(r.status, 1);
  assert.match(r.output, /AUTO_MERGE_TOKEN/);
  assert.equal(r.calls.length, 0);
});

test('disarm step fails when reading auto-merge state fails', (t) => {
  const r = runStep({
    stepName: DISARM_STEP,
    env: { GH_TOKEN: 'pat', PR_URL, STUB_VIEW_FAIL: '1' },
    t,
  });

  assert.equal(r.status, 1);
  assert.match(r.output, /view failed/);
  assert.equal(r.calls.length, 1);
});

test('disarm step fails when disabling auto-merge fails', (t) => {
  const r = runStep({
    stepName: DISARM_STEP,
    env: { GH_TOKEN: 'pat', PR_URL, STUB_DISABLE_FAIL: '1' },
    fixtures: { pr: { autoMergeRequest: { enabledBy: { login: 'x' } } } },
    t,
  });

  assert.equal(r.status, 1);
  assert.match(r.output, /Could not disable auto-merge/);
  assert.equal(r.calls.length, 2);
});

test('disarm step verifies auto-merge is gone after disabling', (t) => {
  const r = runStep({
    stepName: DISARM_STEP,
    env: { GH_TOKEN: 'pat', PR_URL, STUB_IGNORE_DISABLE: '1' },
    fixtures: { pr: { autoMergeRequest: { enabledBy: { login: 'x' } } } },
    t,
  });

  assert.equal(r.status, 1);
  assert.match(r.output, /still enabled/);
  assert.equal(r.calls.length, 3);
});

const prerequisitesEnv = {
  GH_TOKEN: 'read-token',
  BASE_REF: 'master',
  PR_NUMBER: '300',
};

test('prerequisites pass when auto-merge, all checks and commits are valid', (t) => {
  const r = runStep({ stepName: PREREQUISITES_STEP, env: prerequisitesEnv, t });

  assert.equal(r.status, 0, r.output);
  assert.ok(r.calls.some((call) => call.includes('/pulls/300/commits')));
});

test('prerequisites accept commits committed by dependabot[bot] or web-flow', (t) => {
  const r = runStep({
    stepName: PREREQUISITES_STEP,
    env: prerequisitesEnv,
    fixtures: {
      commits: [
        dependabotCommit(HEAD_SHA),
        dependabotCommit('second-sha', { committer: { login: 'dependabot[bot]' } }),
      ],
    },
    t,
  });

  assert.equal(r.status, 0, r.output);
});

test('prerequisites fail when Allow auto-merge is off', (t) => {
  const r = runStep({
    stepName: PREREQUISITES_STEP,
    env: prerequisitesEnv,
    fixtures: { repo: { allow_auto_merge: false } },
    t,
  });

  assert.equal(r.status, 1);
  assert.match(r.output, /Allow auto-merge/);
});

test('prerequisites fail naming each missing required check', (t) => {
  const missing = CHECKS[3];
  const r = runStep({
    stepName: PREREQUISITES_STEP,
    env: prerequisitesEnv,
    fixtures: { rules: requiredChecks(CHECKS.filter((check) => check !== missing)) },
    t,
  });

  assert.equal(r.status, 1);
  assert.match(r.output, new RegExp(missing.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')));
});

test('prerequisites fail closed on a malformed rules payload', (t) => {
  const r = runStep({
    stepName: PREREQUISITES_STEP,
    env: prerequisitesEnv,
    fixtures: { rules: '{not json' },
    t,
  });

  assert.equal(r.status, 1);
});

test('prerequisites reject a later non-Dependabot commit', (t) => {
  const human = dependabotCommit('human-sha', { author: { login: 'chriskelly' } });
  const r = runStep({
    stepName: PREREQUISITES_STEP,
    env: prerequisitesEnv,
    fixtures: { commits: [dependabotCommit(HEAD_SHA), human] },
    t,
  });

  assert.equal(r.status, 1);
  assert.match(r.output, /human-sha/);
  assert.match(r.output, /dependabot\[bot\]/);
});

test('prerequisites reject an unverified Dependabot commit', (t) => {
  const unverified = dependabotCommit(HEAD_SHA, {
    commit: { verification: { verified: false } },
  });
  const r = runStep({
    stepName: PREREQUISITES_STEP,
    env: prerequisitesEnv,
    fixtures: { commits: [unverified] },
    t,
  });

  assert.equal(r.status, 1);
  assert.match(r.output, new RegExp(HEAD_SHA));
});

test('prerequisites reject an author-spoofed commit with a human committer', (t) => {
  const spoofed = dependabotCommit(HEAD_SHA, { committer: { login: 'chriskelly' } });
  const r = runStep({
    stepName: PREREQUISITES_STEP,
    env: prerequisitesEnv,
    fixtures: { commits: [spoofed] },
    t,
  });

  assert.equal(r.status, 1);
  assert.match(r.output, new RegExp(HEAD_SHA));
});

test('enable step arms auto-merge against the evaluated head', (t) => {
  const r = runStep({
    stepName: ENABLE_STEP,
    env: { GH_TOKEN: 'pat', PR_URL, HEAD_SHA },
    t,
  });

  assert.equal(r.status, 0, r.output);
  assert.deepEqual(r.calls, [
    `pr merge --auto --merge --match-head-commit ${HEAD_SHA} ${PR_URL}`,
  ]);
});
