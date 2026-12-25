// What F12 needs on top of the other apps: ports for visitors, a health command, and room for its sockets in memory.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { platformsOf } from '../build.mjs';
import { run, save, standIn, work } from './helpers.mjs';

const out = join(work, 'f12.yaml');

test('F12 has no installer here for Proxmox VE, because it brings its own', () => {
  assert.deepEqual(platformsOf('f12'), ['docker', 'podman', 'k3s']);
});

test('k3s: a file for GitOps has the usual ports, the health command and no secret', () => {
  const { status, stderr } = run(save('f12', 'k3s'), { var_output: out });
  assert.equal(status, 0, stderr);
  const yaml = readFileSync(out, 'utf8');
  assert.match(yaml, /readinessProbe: \{exec: \{command: \[\/usr\/local\/bin\/f12-launcher, health\]\}/);
  assert.match(yaml, /port: 443, targetPort: 8443, protocol: UDP/);
  assert.match(yaml, /\{name: run, mountPath: \/run\/f12\}\]\n/);
  assert.match(yaml, /\{name: run, emptyDir: \{medium: Memory\}\}\]\n/);
  assert.match(yaml, /terminationGracePeriodSeconds: 40/);
  assert.doesNotMatch(yaml, /livenessProbe|envFrom|Ingress|\\/);
});

test('Docker: only F12 can read its sockets in memory, and it gets time to stop', () => {
  const root = standIn('id', 'echo 0');
  const bin = standIn('docker', 'case "$*" in "container inspect"* | "volume inspect"*) exit 1 ;; "logs "*) echo "WARN enter this code code=ABCD-1234" ;; esac');
  const dir = join(work, 'f12');
  const { status, stdout, stderr } = run(save('f12', 'docker'), { var_dir: dir }, `${root}:${bin}:`);
  assert.equal(status, 0, stderr);
  const yaml = readFileSync(join(dir, 'compose.yaml'), 'utf8');
  assert.match(yaml, /^ {4}tmpfs: \[\/tmp, "\/run\/f12:mode=0700,uid=65532,gid=65532"\]\n {4}stop_grace_period: 40s$/m);
  assert.match(yaml, /- "443:8443\/udp"/);
  assert.match(readFileSync(join(bin, 'calls'), 'utf8'), /^exec f12 \/usr\/local\/bin\/f12-launcher health$/m);
  assert.match(stdout, /Code: +ABCD-1234/);
});

for (const [env, reason] of [
  [{ var_public_url: 'https://f12.example.com' }, /takes no such address/],
  [{ var_port: '443' }, /var_https_port and var_port are both 443/],
]) {
  test(`refuses ${JSON.stringify(env)}`, () => {
    const { status, stderr } = run(save('f12', 'k3s'), { ...env, var_output: out });
    assert.equal(status, 1);
    assert.match(stderr, reason);
  });
}

// A cluster in which Traefik has, or does not have, the ports of every node.
const cluster = (traefik) => standIn('kubectl', `case "$*" in
*"get daemonsets"*) printf '%s' "${traefik}" ;;
*"get service f12 "*) printf 192.0.2.30 ;;
*"apply --server-side --force-conflicts -f"*) cp "\${!#}" "$(dirname "$0")/manifest" ;;
*logs*) echo 'WARN F12 is not set up yet: open the administration page and enter this code code=ABCD-1234' ;;
esac`);

for (const [traefik, address, port] of [['daemonset.apps/svclb-traefik', '', 8443], ['', '', 443], ['daemonset.apps/svclb-traefik', '192.0.2.30', 443]]) {
  test(`k3s: visitors use port ${port} ${traefik ? 'next to Traefik' : 'without Traefik'}${address && ', with an address of its own'}`, () => {
    const bin = cluster(traefik);
    const { status, stdout, stderr } = run(save('f12', 'k3s'), { HOME: bin, ...(address && { var_address: address }) }, `${bin}:`);
    assert.equal(status, 0, stderr);
    assert.match(readFileSync(join(bin, 'manifest'), 'utf8'), new RegExp(`port: ${port}, targetPort: 8443, protocol: TCP`));
    assert.match(stdout, /Open: +https:\/\/192\.0\.2\.30:8181/);
    assert.match(stdout, /Code: +ABCD-1234\n/);
    assert.equal(/Public HTTPS port/.test(stdout), port !== 443);
  });
}
