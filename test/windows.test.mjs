// Windows or plain lines for the questions on Docker: when each is used, and what an answer does.
// The terminal is a file here, and stand-ins for whiptail, stty and tput play the part of a real one.
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { run, save, standIn, work } from './helpers.mjs';

// The answer of whiptail goes to its stderr. The port is wrong the first time.
const answers = (home) => `echo "$*" >>"${home}/windows"
case "$*" in
*yesno*) exit ${'${CANCEL:-0}'} ;;
*"Not possible"*) echo 8090 >&2 ;;
*"Port of the web"*) echo 80a >&2 ;;
*) printf %s "\${@: -1}" >&2 ;;
esac`;

function install({ size = '40 120', known = true, typed = '', ...env } = {}) {
  const home = mkdtempSync(join(work, 'windows-'));
  const terminal = join(home, 'terminal');
  writeFileSync(terminal, typed);
  const bins = [
    standIn('id', 'echo 0'),
    standIn('docker', '[ "$1" != container ] && [ "$1" != volume ] && [ "$1" != run ]'),
    standIn('whiptail', answers(home)),
    standIn('stty', `echo ${size}`),
    standIn('tput', String(known)),
  ];
  const result = run(save('radish', 'docker'), {
    var_yes: '0', var_dir: join(home, 'radish'), INSTALLER_TERMINAL: terminal, READY_SECONDS: '1', ...env,
  }, `${bins.join(':')}:`);
  const file = join(home, 'windows');
  const compose = join(home, 'radish', 'compose.yaml');
  return {
    ...result,
    windows: existsSync(file) ? readFileSync(file, 'utf8') : '',
    terminal: readFileSync(terminal, 'utf8'),
    compose: existsSync(compose) ? readFileSync(compose, 'utf8') : '',
  };
}

test('windows ask again after a wrong answer, and show a summary at the end', () => {
  const { windows, compose } = install();
  assert.match(windows, /^--title Radish on Docker --inputbox Version/);
  assert.match(windows, /Not possible: .*Port of the web interface 14 74 80a/);
  assert.match(windows, /--yes-button Install .*Web +port 8090/s);
  assert.match(compose, /8090:8080/);
});

test('Cancel in a window changes nothing', () => {
  const { status, stderr, compose } = install({ CANCEL: '1' });
  assert.equal(status, 1);
  assert.match(stderr, /cancelled; nothing was changed/);
  assert.equal(compose, '');
});

for (const [why, options] of [
  ['the terminal is too small', { size: '24 70' }],
  ['the machine does not know the terminal', { known: false }],
  ['var_menus=no', { var_menus: 'no' }],
]) {
  test(`plain lines when ${why}`, () => {
    const { windows, terminal } = install({ ...options, typed: '0.2.6\n' });
    assert.equal(windows, '');
    assert.match(terminal, /Version \[0\.2\.6\]: /);
  });
}
