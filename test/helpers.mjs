// Shared by the tests: writes an installer to a file and runs it, away from the settings of this machine.
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { installer } from '../build.mjs';

export const work = mkdtempSync(join(tmpdir(), 'scripts-'));

export const save = (app, platform) => {
  const path = join(work, `${app}-${platform}.sh`);
  writeFileSync(path, installer(app, platform, { release: 'v0.0.0' }));
  return path;
};

// Which ports are taken on this machine must not matter: some machines of GitHub have a proxy on 443.
export const run = (path, env = {}, bin = '') =>
  spawnSync('bash', [path], { encoding: 'utf8', env: { PATH: `${bin}${freePorts}:${process.env.PATH}`, TMPDIR: work, var_yes: '1', ...env } });

/** A folder with one stand-in command, which writes down its calls in the file calls. */
export function standIn(name, body) {
  const bin = mkdtempSync(join(work, 'bin-'));
  writeFileSync(join(bin, name), `#!/bin/bash\necho "$*" >>"${bin}/calls"\n${body}\n`);
  chmodSync(join(bin, name), 0o755);
  return bin;
}
const freePorts = standIn('ss', '');
