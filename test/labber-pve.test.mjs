// What labber-pve needs on top of the other apps, and how Docker handles what was there before.
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { run, save, standIn, work } from './helpers.mjs';

const out = join(work, 'labber-pve.yaml');

test('k3s: both ports are in the Service, and the ingress only has the web interface', () => {
  const { status, stderr } = run(save('labber-pve', 'k3s'), { var_public_url: 'https://labs.example.com', var_output: out });
  assert.equal(status, 0, stderr);
  const yaml = readFileSync(out, 'utf8');
  assert.match(yaml, /port: 8081, targetPort: 8081/);
  assert.match(yaml, /path: \/, pathType: Prefix, backend: \{service: \{name: labber-pve, port: \{number: 8080\}/);
  assert.match(yaml, /name: TRUST_PROXY, value: "1"/);
  assert.match(yaml, /requests: \{storage: 20Gi\}/);
  assert.doesNotMatch(yaml, /PASSWORD|SESSION_SECRET|LoadBalancer/);
});

for (const [name, value, reason] of [
  ['var_gui_port', '8080', /choose two different ports/],
  ['var_gui_port', '80a', /is not a port/],
]) {
  test(`refuses ${name}=${value}`, () => {
    const { status, stderr } = run(save('labber-pve', 'k3s'), { [name]: value, var_output: out });
    assert.equal(status, 1);
    assert.match(stderr, reason);
  });
}

// Docker with a container or data from before, or neither. The app never answers, so an install ends in an error.
function install(before) {
  const docker = standIn('docker', `case "$*" in
"container inspect"*) ${before === 'container'} ;;
"volume inspect"*) ${before === 'data' || before === 'empty data'} ;;
*"--entrypoint test"*) ${before === 'data'} ;;
*"--entrypoint chown"*) ;;
"run "*) cat >/dev/null; printf '$2b$10$%053d\\n' 0 ;;
esac`);
  const folder = join(mkdtempSync(join(work, 'opt-')), 'labber-pve');
  const bin = `${standIn('id', 'echo 0')}:${docker}:`;
  const result = run(save('labber-pve', 'docker'), { var_dir: folder, READY_SECONDS: '1' }, bin);
  const file = join(folder, 'labber-pve.env');
  return { ...result, settings: existsSync(file) ? readFileSync(file, 'utf8') : '' };
}

test('Docker: a new install shows a password and stores only its hash, safe from Compose', () => {
  const { stderr, settings } = install('nothing');
  assert.match(stderr, /Password: [A-Za-z2-9]{20}\n/);
  assert.match(settings, /^DASHBOARD_PASSWORD_HASH='\$2b\$10\$0{53}'$/m);
  assert.ok(!settings.includes(stderr.match(/Password: (\w+)/)[1]));
});

test('Docker: with data from before, no password is shown that would not work', () => {
  const { stdout, stderr, settings } = install('data');
  assert.match(stdout, /Using the data of an earlier installation again/);
  assert.match(stderr, /accounts and passwords in it stay as they were/);
  assert.doesNotMatch(stderr + settings, /Password:|PASSWORD_HASH/);
});

test('Docker: with a volume from before that has no accounts, a password is made', () => {
  const { stderr, settings } = install('empty data');
  assert.match(stderr, /Password: /);
  assert.match(settings, /PASSWORD_HASH/);
});

test('Docker: leaves a container alone that it did not make', () => {
  const { status, stderr, settings } = install('container');
  assert.equal(status, 1);
  assert.match(stderr, /there is a container "labber-pve" already/);
  assert.equal(settings, '');
});
