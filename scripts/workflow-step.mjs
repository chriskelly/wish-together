import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = fileURLToPath(new URL('..', import.meta.url));

export function workflowText(workflow) {
  return readFileSync(join(ROOT, '.github', 'workflows', workflow), 'utf8');
}

/**
 * Pull a `run: |` block out of a named step so tests exercise the real
 * workflow text instead of a copy that can drift from it.
 */
export function stepScript(workflow, stepName) {
  const lines = workflowText(workflow).split('\n');
  const step = lines.findIndex((line) => line.trim() === `- name: ${stepName}`);
  assert.notEqual(step, -1, `step not found in ${workflow}: ${stepName}`);
  const nextStep = lines.findIndex((line, n) => n > step && /^\s*- name:/.test(line));
  const end = nextStep === -1 ? lines.length : nextStep;
  const run = lines.findIndex(
    (line, n) => n > step && n < end && line.trim() === 'run: |',
  );
  assert.notEqual(run, -1, `run block not found for ${stepName}`);
  const indent = lines[run].length - lines[run].trimStart().length;
  const body = [];
  for (const line of lines.slice(run + 1)) {
    if (line.trim() && line.length - line.trimStart().length <= indent) break;
    body.push(line.trim() ? line.slice(indent + 2) : '');
  }
  const script = body.join('\n');
  assert.match(script, /\S/, `empty run block for ${stepName}`);
  return script;
}
