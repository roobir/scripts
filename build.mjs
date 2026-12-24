// Puts each installer together into one file in dist/, so that people can read all of what they run.
//   node build.mjs   writes dist/APP-PLATFORM.sh for every app and platform, and dist/SHA256SUMS
import { createHash } from 'node:crypto';
import { mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const root = import.meta.dirname;
const read = (path) => readFileSync(join(root, path), 'utf8').trimEnd();
export const platforms = {
  docker: ['src/ui.sh', 'src/host.sh', 'src/docker.sh'],
  podman: ['src/ui.sh', 'src/host.sh', 'src/podman.sh'],
  k3s: ['src/ui.sh', 'src/k3s.sh'],
  proxmox: ['src/ui.sh', 'src/proxmox.sh'],
};
export const apps = readdirSync(join(root, 'apps')).map((name) => name.replace(/\.sh$/, ''));
const release = 'https://github.com/roobir/scripts/releases/latest/download';
const end = 'END_OF_PODMAN_INSTALLER';

/** The text of one installer. The one for Proxmox carries the one for Podman, which runs inside the container. */
export function installer(app, platform) {
  const file = `${app}-${platform}.sh`;
  const parts = platforms[platform].map(read);
  const [shared, ...own] = parts;
  const inner = platform === 'proxmox' ? [`podman_installer() {\n\tcat <<'${end}'\n${installer(app, 'podman')}${end}\n}`] : [];
  const head = [
    '#!/usr/bin/env bash',
    `# ${file}: made from https://github.com/roobir/scripts; change it there.`,
    `#   bash -c "$(curl -fsSL ${release}/${file})"`,
    '# Without questions: put var_yes=1 and other variables, as described below, in front of bash.',
    '# shellcheck disable=SC2034,SC2154 # the parts share variables: questions set them, and not every platform needs all',
  ];
  return `${[head.join('\n'), shared, read(`apps/${app}.sh`), ...own, ...inner, 'main "$@"'].join('\n\n')}\n`;
}

if (import.meta.main) {
  const dist = join(root, 'dist');
  rmSync(dist, { recursive: true, force: true });
  mkdirSync(dist);
  const sums = [];
  for (const app of apps) {
    for (const platform of Object.keys(platforms)) {
      const name = `${app}-${platform}.sh`;
      const text = installer(app, platform);
      writeFileSync(join(dist, name), text, { mode: 0o755 });
      sums.push(`${createHash('sha256').update(text).digest('hex')}  ${name}\n`);
    }
  }
  writeFileSync(join(dist, 'SHA256SUMS'), sums.join(''));
  console.log(`${sums.length} installers in ${dist}`);
}
