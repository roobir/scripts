// Stands in for a Proxmox VE host and for whiptail: writes down every call and window, and answers the
// windows in order. When no answer is left, the window is cancelled.
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const commands = {
  id: 'echo 0',
  qm: 'exit 1',
  dpkg: 'echo amd64',
  pvesh: 'echo 120',
  pvesm: String.raw`printf 'Name Type Status Total Used Available %%\nslow dir active 9 1 99999999 1%%\nfast zfspool active 9 1 99999999 1%%\n' | grep -v "$([ "$3" = vztmpl ] && echo slow || echo none)"`,
  pveam: 'echo "fast:vztmpl/debian-13-standard_13.1-2_amd64.tar.zst 100MB"',
  ip: 'case "$*" in *default) echo "default via 192.0.2.1 dev vmbr0" ;; *bridge) printf "3: vmbr0: <UP>\\n4: vmbr1: <UP>\\n" ;; esac',
  curl: 'while [ $# -gt 1 ]; do [ "$1" != -o ] || echo wrong >"$2"; shift; done',
  pct: 'case $1 in status) exit 1 ;; push) case $4 in *.sh) cp "$3" "$FAKE/pushed.sh" ;; esac ;; esac',
  whiptail: `printf '%s\\n' "$*" >>"$FAKE/screens"
[ -s "$FAKE/answers" ] || exit 1
head -1 "$FAKE/answers" | tr -d '\\n' >&2
sed 1d "$FAKE/answers" >"$FAKE/rest"; mv "$FAKE/rest" "$FAKE/answers"`,
};

/** A new stand-in under the folder work. */
export function fakeProxmox(work, answers = []) {
  const home = mkdtempSync(join(work, 'proxmox-'));
  const bin = join(home, 'bin');
  const lxc = join(home, 'lxc');
  mkdirSync(bin);
  mkdirSync(lxc);
  for (const [name, body] of Object.entries(commands)) {
    writeFileSync(join(bin, name), `#!/bin/bash\necho "${name} $*" >>"$FAKE/calls"\n${body}\n`);
    chmodSync(join(bin, name), 0o755);
  }
  writeFileSync(join(home, 'answers'), answers.map((answer) => `${answer}\n`).join(''));
  writeFileSync(join(home, 'package'), 'package');
  writeFileSync(join(home, 'resolv.conf'), 'search lab.example\nnameserver 127.0.0.1\nnameserver 192.0.2.53\n');
  const text = (name) => (existsSync(join(home, name)) ? readFileSync(join(home, name), 'utf8') : '');
  return {
    bin,
    env: { FAKE: home, LXC_CONFIGS: lxc, RESOLV_CONF: join(home, 'resolv.conf'), INSTALLER_TERMINAL: '/dev/null', var_package: join(home, 'package') },
    container: (id, config) => writeFileSync(join(lxc, `${id}.conf`), `${config}\n`),
    calls: () => text('calls'),
    screens: () => text('screens'),
    script: () => text('pushed.sh'),
  };
}
