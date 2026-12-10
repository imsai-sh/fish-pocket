import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { openEngineLog } from '../runtime/engine-log.mjs';
import privacy from '../runtime/log-privacy.cjs';

test('logs redact complete records even when writes split a credential or PEM boundary', () => {
  const input = ['start', 'Authorization: Bearer FIXTURE_AUTH', ' cookie-continuation-FIXTURE',
    'Cookie: session=FIXTURE_COOKIE', 'Set-Cookie: sid=FIXTURE_SET; Secure', 'https://user:FIXTURE_PASS@example.test/a',
    '?token=FIXTURE_TOKEN&ok=1', 'sk-FIXTURE_SK ghp_FIXTURE_GH github_pat_FIXTURE_PAT',
    '-----BEGIN PRIVATE KEY-----', 'FIXTURE_PEM', '-----END PRIVATE KEY-----', 'finished'].join('\n');
  const filter = privacy.createLogRedactor();
  const output = [...input].map(char => filter.write(char)).join('') + filter.finish();
  assert.doesNotMatch(output, /FIXTURE/);
  assert.match(output, /start\n/);
  assert.match(output, /&ok=1/);
  assert.match(output, /finished$/);
  const long = privacy.createLogRedactor();
  assert.equal(long.write('x'.repeat(100_000) + '\nnext\n'), '…\nnext\n');
});

test('a large legacy log, a long-running writer and a restart keep one bounded archive', t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'engine-log-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const file = path.join(dir, 'engine.log');
  fs.writeFileSync(file, 'older data---previous');
  const log = openEngineLog(file, 8);
  assert.equal(fs.readFileSync(file + '.1', 'utf8'), 'previous');
  log.write('123456789abcdefghi');
  log.close();
  assert.equal(fs.readFileSync(file + '.1', 'utf8'), '9abcdefg');
  assert.equal(fs.readFileSync(file, 'utf8'), 'hi');
  const next = openEngineLog(file, 8);
  next.write('jklmnop');
  next.close();
  assert.deepEqual(fs.readdirSync(dir).sort(), ['engine.log', 'engine.log.1']);
  assert.equal(fs.readFileSync(file + '.1', 'utf8'), 'hijklmno');
  assert.equal(fs.readFileSync(file, 'utf8'), 'p');
});
