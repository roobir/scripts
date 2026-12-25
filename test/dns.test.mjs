// The DNS servers of a container on Proxmox VE: asked with a fixed address, and starting with those of the host.
import assert from 'node:assert/strict';
import { writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { fakeProxmox } from './fake-proxmox.mjs';
import { run, save, work } from './helpers.mjs';

const fixed = { var_ip: '192.0.2.20/24', var_gateway: '192.0.2.1' };
const own = ['own', '120', 'radish', '1', '1024', '4', 'fast', 'vmbr1', 'none'];

function install(env, answers) {
  const host = fakeProxmox(work, answers);
  const result = run(save('radish', 'proxmox'), { ...host.env, ...(answers ? { var_yes: '0' } : {}), ...env }, `${host.bin}:`);
  return { ...result, created: host.calls().match(/pct create.*/)?.[0] ?? '', screens: host.screens() };
}

for (const [why, env, expected] of [
  ['the host, without its own loopback address', fixed, /--nameserver 192\.0\.2\.53 --searchdomain lab\.example --onboot/],
  ['the variables', { ...fixed, var_dns: ' 192.0.2.54, 2001:db8::53 ', var_search_domain: 'example.com' }, /--nameserver 192\.0\.2\.54 2001:db8::53 --searchdomain example\.com --onboot/],
  ['no search domain, although the host has one', { ...fixed, var_search_domain: 'none' }, /--searchdomain invalid --onboot/],
]) {
  test(`DNS from ${why}`, () => {
    const { status, stderr, created } = install(env);
    assert.equal(status, 0, stderr);
    assert.match(created, expected);
  });
}

test('DNS from a host with an unusual file', () => {
  const file = join(work, 'unusual.conf');
  writeFileSync(file, 'search example.com. . lan # home\nnameserver\nnameserver fe80::1%vmbr0\nnameserver 192.0.2.55\n');
  const { status, stderr, created } = install({ ...fixed, RESOLV_CONF: file });
  assert.equal(status, 0, stderr);
  assert.match(created, /--nameserver 192\.0\.2\.55 --searchdomain example\.com lan --onboot/);
});

test('with DHCP, nothing is set', () => {
  const { status, created } = install({});
  assert.equal(status, 0);
  assert.doesNotMatch(created, /nameserver|searchdomain/);
});

for (const [env, reason] of [
  [{ var_dns: '192.0.2.53' }, /need a fixed address/],
  [{ ...fixed, var_dns: '' }, /one to three DNS servers/],
  [{ ...fixed, var_dns: '192.0.2.1 192.0.2.2 192.0.2.3 192.0.2.4' }, /one to three DNS servers/],
  [{ ...fixed, var_dns: '127.0.0.53' }, /would be the container itself/],
  [{ ...fixed, var_dns: 'dns.example.com' }, /is not the address of a DNS server/],
  [{ ...fixed, var_search_domain: 'a;b' }, /is not a domain/],
]) {
  test(`refuses ${JSON.stringify(env)}`, () => {
    const { status, stderr, created } = install(env);
    assert.equal(status, 1);
    assert.match(stderr, reason);
    assert.equal(created, '');
  });
}

test('menus: a wrong server is asked again, and the summary shows the answer', () => {
  const { screens } = install({}, [...own, 'fixed', '192.0.2.40/24', '192.0.2.1', '127.0.0.1', '192.0.2.54', 'none', '8080', '']);
  assert.match(screens, /DNS servers.* 192\.0\.2\.53\n/);
  assert.match(screens, /Not possible: 127\.0\.0\.1 would be/);
  assert.match(screens, /DNS {8}192\.0\.2\.54 \(search domain: none\)/);
});

test('menus: with DHCP there is no question', () => {
  const { screens } = install({}, [...own, 'dhcp', '8080', '']);
  assert.doesNotMatch(screens, /DNS servers/);
  assert.match(screens, /DNS {8}from DHCP/);
});
