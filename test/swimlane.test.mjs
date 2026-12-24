// What Swimlane needs on top of the other apps: secrets that stay out of the manifests, and its own address.
import assert from 'node:assert/strict';
import { existsSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { fakeProxmox } from './fake-proxmox.mjs';
import { run, save, standIn, work } from './helpers.mjs';

const provider = { var_oidc_issuer: 'https://sso.example.com/realms/aaa', var_oidc_client_secret: 'aaa~very.secret' };
const out = join(work, 'swimlane.yaml');

test('k3s: a file for GitOps has no secret in it, and names the Secret it needs', () => {
  const { status, stdout, stderr } = run(save('swimlane', 'k3s'), { ...provider, var_public_url: 'https://board.example.com', var_output: out });
  assert.equal(status, 0, stderr);
  const yaml = readFileSync(out, 'utf8');
  assert.match(yaml, /envFrom: \[\{secretRef: \{name: swimlane-secrets\}\}\]/);
  assert.match(yaml, /name: PUBLIC_URL, value: "https:\/\/board\.example\.com"/);
  assert.match(yaml, /name: OIDC_CLIENT_ID, value: "swimlane"/);
  assert.doesNotMatch(yaml, /very\.secret|PASSWORD|SESSION_SECRET|LoadBalancer/);
  assert.match(stdout, /make the Secret swimlane-secrets/);
});

test('k3s: a file for GitOps needs an address', () => {
  rmSync(out, { force: true });
  const { status, stderr } = run(save('swimlane', 'k3s'), { var_output: out });
  assert.equal(status, 1);
  assert.match(stderr, /needs to know its address/);
  assert.equal(existsSync(out), false);
});

for (const [name, value, reason] of [
  ['var_oidc_issuer', 'http://sso.example.com', /use an address such as/],
  ['var_oidc_client_id', 'a b', /use letters, digits/],
]) {
  test(`refuses ${name}=${value}`, () => {
    const { status, stderr } = run(save('swimlane', 'k3s'), { ...provider, [name]: value, var_output: out });
    assert.equal(status, 1);
    assert.match(stderr, reason);
  });
}

// A cluster as k3s: a new namespace takes no pod at first, and the load balancer gets its address once the app runs.
const cluster = (secret) => standIn('kubectl', `here=$(dirname "$0")
case "$*" in
*"get secret"*) printf '%s' "${secret}" ;;
*"get serviceaccount default"*) [ -e "$here/account" ] || { touch "$here/account"; exit 1; } ;;
*"run swimlane-setup"*) [ -e "$here/account" ] || { echo "serviceaccount default not found" >&2; exit 1; }
	cat >"$here/password"; echo 'scrypt$32768$8$1$c2FsdA==$aGFzaA==' ;;
*"create secret"*) cp "\${!#}" "$here/secrets" ;;
*"get service swimlane "*) [ ! -e "$here/runs" ] || printf 192.0.2.30 ;;
*"apply -f"*swimlane.yaml) cp "\${!#}" "$here/manifest" ;;
*"rollout status"*) touch "$here/runs" ;;
esac`);

test('k3s: makes the secrets, shows the password once, and gives the app its address', () => {
  const bin = cluster('');
  const { status, stdout, stderr } = run(save('swimlane', 'k3s'), { HOME: bin, ...provider }, `${bin}:`);
  assert.equal(status, 0, stderr);
  const [password, secrets, manifest, calls] = ['password', 'secrets', 'manifest', 'calls'].map((name) => readFileSync(join(bin, name), 'utf8'));
  assert.match(password, /^[A-Za-z2-9]{20}$/);
  assert.equal((stdout + stderr).split(password).length, 2);
  assert.match(secrets, /^SESSION_SECRET=\w{48}\nADMIN_PASSWORD_HASH=scrypt\$32768\$8\$1\$c2FsdA==\$aGFzaA==\nOIDC_CLIENT_SECRET=aaa~very\.secret\n$/);
  assert.match(manifest, /PUBLIC_URL, value: "http:\/\/192\.0\.2\.30:8080"/);
  assert.ok(![password, 'very.secret', 'scrypt$'].some((secret) => (calls + manifest).includes(secret)));
});

test('k3s: an update leaves the secrets alone and starts the app only once', () => {
  const bin = cluster('secret/swimlane-secrets');
  writeFileSync(join(bin, 'runs'), '');
  const { status, stdout, stderr } = run(save('swimlane', 'k3s'), { HOME: bin }, `${bin}:`);
  assert.equal(status, 0, stderr);
  const calls = readFileSync(join(bin, 'calls'), 'utf8');
  assert.doesNotMatch(calls, /create secret|swimlane-setup/);
  assert.equal(calls.match(/apply -f/g).length, 1);
  assert.match(stdout, /stayed as they were/);
});

test('k3s: a load balancer address that was given is enough, also when the cluster does not report it', () => {
  const bin = standIn('kubectl', 'case "$*" in *"get secret"*) echo secret/swimlane-secrets ;; esac');
  const { status, stdout, stderr } = run(save('swimlane', 'k3s'), { HOME: bin, var_address: '192.0.2.40' }, `${bin}:`);
  assert.equal(status, 0, stderr);
  assert.match(stdout, /Open: +http:\/\/192\.0\.2\.40:8080/);
});

test('Proxmox menus: a wrong client secret is asked again without showing it', () => {
  const host = fakeProxmox(work, ['quick', 'fast', 'vmbr1', '', 'https://sso.example.com', 'swimlane', 'aaa"bbb', 'aaa~ccc']);
  const { status } = run(save('swimlane', 'proxmox'), { ...host.env, var_yes: '0' }, `${host.bin}:`);
  assert.equal(status, 1);
  assert.match(host.screens(), /--passwordbox Not possible: use letters/);
  assert.match(host.screens(), /Sign-in {4}https:\/\/sso\.example\.com/);
  assert.doesNotMatch(host.screens(), /aaa"bbb|aaa~ccc/);
});
