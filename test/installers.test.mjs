// The installers without a machine to install on: they are complete, lint clean, and refuse wrong answers.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { chmodSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { apps, installer, platforms } from '../build.mjs';

const work = mkdtempSync(join(tmpdir(), 'scripts-'));
const each = apps.flatMap((app) => Object.keys(platforms).map((platform) => [app, platform]));
const save = (app, platform) => {
  const path = join(work, `${app}-${platform}.sh`);
  writeFileSync(path, installer(app, platform));
  return path;
};
const run = (path, env = {}, bin = '') =>
  spawnSync('bash', [path], { encoding: 'utf8', env: { PATH: `${bin}${process.env.PATH}`, TMPDIR: work, var_yes: '1', ...env } });

for (const [app, platform] of each) {
  test(`${app} on ${platform} is one complete file without shellcheck warnings`, () => {
    const path = save(app, platform);
    execFileSync('shellcheck', ['-s', 'bash', '-S', 'warning', path]);
    const code = readFileSync(path, 'utf8').split('\n').filter((line) => !line.trimStart().startsWith('#')).join('\n');
    assert.doesNotMatch(code, /curl[^\n]*\|\s*(ba)?sh|bash -c "\$\(curl/, 'it loads more code while it runs');
  });
}

const manifest = (env) => {
  const out = join(work, 'manifest.yaml');
  const { status, stderr } = run(save('radish', 'k3s'), { ...env, var_output: out });
  assert.equal(status, 0, stderr);
  return readFileSync(out, 'utf8');
};

test('k3s: a lab gets one load balancer with TCP and UDP', () => {
  const yaml = manifest({});
  assert.equal(yaml.match(/type: LoadBalancer/g).length, 1);
  assert.match(yaml, /port: 1812, targetPort: 1812, protocol: UDP/);
  assert.match(yaml, /port: 49, targetPort: 4949, protocol: TCP/);
  assert.doesNotMatch(yaml, /kind: Ingress/);
});

test('k3s: with an HTTPS address, only devices use the load balancer', () => {
  const yaml = manifest({ var_public_url: 'https://radish.example.com', var_address: '192.0.2.10' });
  const balancer = yaml.split('---\n').find((part) => part.includes('LoadBalancer'));
  assert.doesNotMatch(balancer, /8080/);
  assert.match(balancer, /loadBalancerIP: 192\.0\.2\.10/);
  assert.match(yaml, /host: radish\.example\.com/);
  assert.doesNotMatch(yaml, /SECURE_COOKIES/);
});

for (const [name, value, reason] of [
  ['var_port', '99999', /is not a port/],
  ['var_port', '8081', /needs port 8081/],
  ['var_seed', 'other', /there is no "other"/],
  ['var_public_url', 'https://a.example.com"; reboot', /use an address such as/],
  ['var_version', '1.0\nx: y', /is not a version/],
  ['var_namespace', 'My_Space', /small letters/],
]) {
  test(`refuses ${name}=${JSON.stringify(value)}`, () => {
    const { status, stderr } = run(save('radish', 'k3s'), { [name]: value, var_output: join(work, 'refused.yaml') });
    assert.equal(status, 1);
    assert.match(stderr, reason);
  });
}

for (const [url, service] of [['', 'radish'], ['https://radish.example.com', 'radish-devices']]) {
  test(`k3s: finds the cluster with a separate kubectl, and the address of ${service}`, () => {
    const bin = mkdtempSync(join(work, 'bin-'));
    const config = join(bin, 'k3s.yaml');
    writeFileSync(config, '');
    writeFileSync(join(bin, 'kubectl'), `#!/bin/bash
[ "$KUBECONFIG" = "${config}" ] || { echo "connection refused" >&2; exit 1; }
case "$*" in *"get service ${service} "*) printf 192.0.2.30 ;; *logs*) echo "use setup token: abc123" ;; esac\n`);
    chmodSync(join(bin, 'kubectl'), 0o755);
    const { status, stdout, stderr } = run(save('radish', 'k3s'), { K3S_CONFIG: config, HOME: bin, var_public_url: url }, `${bin}:`);
    assert.equal(status, 0, stderr);
    assert.match(stdout, /Devices: 192\.0\.2\.30/);
    assert.match(stdout, /Code: +abc123/);
  });
}

test('Proxmox: creates an unprivileged container and hands the answers to the Podman installer', () => {
  const bin = mkdtempSync(join(work, 'bin-'));
  const calls = join(work, 'calls');
  const stub = (name, body) => {
    writeFileSync(join(bin, name), `#!/bin/bash\necho "${name} $*" >>"${calls}"\n${body}\n`);
    chmodSync(join(bin, name), 0o755);
  };
  stub('id', 'echo 0');
  stub('qm', 'exit 1');
  stub('pvesh', 'echo 120');
  stub('pvesm', String.raw`printf 'Name Type Status Total Used Available %%\nfast zfspool active 9 1 99999999 1%%\n'`);
  stub('pveam', 'echo "fast:vztmpl/debian-13-standard_13.1-2_amd64.tar.zst 100MB"');
  stub('ip', 'case "$*" in *default) echo "default via 192.0.2.1 dev vmbr0" ;; *bridge) echo "3: vmbr0: <UP>" ;; esac');
  stub('pct', `case $1 in status) exit 1 ;; push) cp "$3" "${join(work, 'pushed.sh')}" ;; esac`);
  const { status, stderr } = run(save('radish', 'proxmox'), { var_seed: 'none', var_ip: '192.0.2.20/24', var_gateway: '192.0.2.1' }, `${bin}:`);
  assert.equal(status, 0, stderr);
  assert.match(readFileSync(calls, 'utf8'), /pct create 120 fast:vztmpl\/debian-13\S+ .*--unprivileged 1 .*nesting=1,keyctl=1 .*ip=192\.0\.2\.20\/24,gw=192\.0\.2\.1/);
  const pushed = readFileSync(join(work, 'pushed.sh'), 'utf8');
  assert.match(pushed, /export var_seed=none/);
  assert.match(pushed, /^quadlet\(\)/m);
  execFileSync('bash', ['-n', join(work, 'pushed.sh')]);
});
