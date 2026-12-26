// The Podman service: which protection each app gets, and what an update does to a service from before.
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { run, save, standIn, work } from './helpers.mjs';

const current = readFileSync(new URL('../apps/f12.sh', import.meta.url), 'utf8').match(/^VERSION=(.+)$/m)[1];

const podman = (apparmor) => standIn('podman', `case "$*" in
"version "*) echo 4.9.3 ;;
"info "*) echo ${apparmor} ;;
"container exists"* | "volume inspect"*) exit 1 ;;
"port "*) echo '8181/tcp -> 0.0.0.0:8181' ;;
esac`);

function install(apparmor, before) {
  const units = mkdtempSync(join(work, 'units-'));
  const settings = mkdtempSync(join(work, 'etc-'));
  const file = join(units, 'f12.container');
  if (before) writeFileSync(file, before);
  const bin = [standIn('id', 'echo 0'), standIn('systemctl', ''), podman(apparmor)].map((dir) => `${dir}:`).join('');
  const { status, stderr } = run(save('f12', 'podman'), { QUADLET_DIR: units, SETTINGS_DIR: settings }, bin);
  assert.equal(status, 0, stderr);
  return readFileSync(file, 'utf8');
}

test('with AppArmor, F12 can signal its own programs', () => {
  const unit = install(true);
  assert.doesNotMatch(unit, /NoNewPrivileges/);
  assert.match(unit, /^DropCapability=ALL\nPodmanArgs=--stop-timeout=40\nTmpfs=\/run\/f12:mode=1777$/m);
});

test('without AppArmor, it keeps every protection', () => {
  assert.match(install(false), /^NoNewPrivileges=true$/m);
});

test('an update repairs a service from before, and leaves the rest alone', () => {
  const before = (version, extra) => `[Container]\nImage=ghcr.io/roobir/f12-aio:${version}\n${extra}PublishPort=8181:8181/tcp\n`;
  const old = before('0.0.9', 'NoNewPrivileges=true\n');
  assert.equal(install(true, old), before(current, ''));
  assert.equal(install(false, old), before(current, 'NoNewPrivileges=true\n'));
});
