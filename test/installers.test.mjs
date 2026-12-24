// The installers without a machine to install on: they are complete, lint clean, and refuse wrong answers.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { chmodSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { apps, installer, platforms } from '../build.mjs';
import { fakeProxmox } from './fake-proxmox.mjs';

const work = mkdtempSync(join(tmpdir(), 'scripts-'));
const each = apps.flatMap((app) => [...platforms, 'service'].map((platform) => [app, platform]));
const save = (app, platform) => {
  const path = join(work, `${app}-${platform}.sh`);
  writeFileSync(path, installer(app, platform, { release: 'v0.0.0' }));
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

const answered = { var_port: '9000', var_ip: '192.0.2.20/24', var_gateway: '192.0.2.1' };

test('Proxmox: creates an unprivileged container and hands the answers to the part inside', () => {
  const host = fakeProxmox(work);
  const { status, stderr } = run(save('radish', 'proxmox'), { ...host.env, ...answered }, `${host.bin}:`);
  assert.equal(status, 0, stderr);
  assert.match(host.calls(), /pct create 120 fast:vztmpl\/debian-13\S+ .*--unprivileged 1 --features nesting=1 .*ip=192\.0\.2\.20\/24,gw=192\.0\.2\.1/);
  assert.match(host.script(), /export var_port=9000/);
  assert.match(host.script(), /^service_unit\(\)/m);
});

test('Proxmox: refuses a download with a wrong checksum before it creates anything', () => {
  const host = fakeProxmox(work);
  const path = join(work, 'sums.sh');
  writeFileSync(path, installer('radish', 'proxmox', { release: 'v1.0.0', sums: { 'radish_0.2.6_linux_amd64.tar.gz': 'f'.repeat(64) } }));
  const { status, stderr } = run(path, { ...host.env, var_package: '' }, `${host.bin}:`);
  assert.equal(status, 1);
  assert.match(stderr, /checksum of radish_0\.2\.6_linux_amd64\.tar\.gz is wrong/);
  assert.match(host.calls(), /releases\/download\/v1\.0\.0\/radish_0\.2\.6/);
  assert.doesNotMatch(host.calls(), /pct create/);
});

test('Proxmox menus: a wrong address is asked again, and Cancel creates nothing', () => {
  const host = fakeProxmox(work, ['own', '121', 'aaa', '1', '1024', '4', 'fast', 'vmbr1', 'none', 'fixed', '192.0.2.40', '192.0.2.40/24', '192.0.2.1', '8080', '']);
  const { status, stderr } = run(save('radish', 'proxmox'), { ...host.env, var_yes: '0' }, `${host.bin}:`);
  assert.equal(status, 1);
  assert.match(stderr, /cancelled; nothing was changed/);
  assert.match(host.screens(), /Not possible: use dhcp or an address/);
  assert.match(host.screens(), /ID, name {3}121, aaa[^]*192\.0\.2\.40\/24 through 192\.0\.2\.1/);
  assert.doesNotMatch(host.calls(), /pct create/);
});

test('Proxmox menus: with the defaults, only what matters is asked', () => {
  const host = fakeProxmox(work, ['quick', 'fast', 'vmbr1', 'https://aaa.example.com']);
  run(save('radish', 'proxmox'), { ...host.env, var_yes: '0' }, `${host.bin}:`);
  assert.match(host.screens(), /ID, name {3}120, radish[^]*https:\/\/aaa\.example\.com/);
  assert.doesNotMatch(host.screens(), /VLAN tag|Port of/);
});

test('Proxmox menus: offers to update a container from this installer', () => {
  const host = fakeProxmox(work, ['130']);
  host.container(130, 'hostname: aaa\ntags: home;radish');
  host.container(131, 'hostname: other\ntags: radishes');
  const { status, stderr } = run(save('radish', 'proxmox'), { ...host.env, var_yes: '0' }, `${host.bin}:`);
  assert.equal(status, 0, stderr);
  assert.match(host.screens(), /Update Radish in container 130 \(aaa\)/);
  assert.doesNotMatch(host.screens(), /131/);
  assert.match(host.calls(), /pct push 130/);
});
