// Puts each installer together into one file in dist/, so that people can read all of what they run.
//   node build.mjs v1.0.0        writes dist/APP-PLATFORM.sh for every app and platform, and dist/SHA256SUMS
//   node build.mjs --service APP prints the part that runs inside the container on Proxmox VE, for tests
// The release goes into the Proxmox installers, with the checksums of what package.sh left in packages/.
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const root = import.meta.dirname;
const read = (path) => readFileSync(join(root, path), 'utf8').trimEnd();
const sha256 = (content) => createHash('sha256').update(content).digest('hex');
const parts = {
  docker: ['ask', 'host', 'docker'],
  podman: ['ask', 'host', 'podman'],
  k3s: ['ask', 'k3s-manifests', 'k3s'],
  proxmox: ['ask', 'proxmox-host', 'proxmox'],
  service: ['ask', 'host', 'service'],
};
const platforms = ['docker', 'podman', 'k3s', 'proxmox'];
export const apps = readdirSync(join(root, 'apps')).map((name) => name.replace(/\.sh$/, ''));
/** An app that says nothing about its platforms has all of them. */
export const platformsOf = (app) => read(`apps/${app}.sh`).match(/^PLATFORMS="(.+)"$/m)?.[1].split(' ') ?? platforms;
const releases = 'https://github.com/roobir/scripts/releases';
const end = 'END_OF_SERVICE_INSTALLER';

/** Checksums of the packages in packages/, by file name. */
export function packageSums(folder = join(root, 'packages')) {
  if (!existsSync(folder)) return {};
  return Object.fromEntries(readdirSync(folder).map((name) => [name, sha256(readFileSync(join(folder, name)))]));
}

// The installer for Proxmox VE carries the part that runs inside the container, and knows its packages.
function proxmoxParts(app, release, sums) {
  const version = read(`apps/${app}.sh`).match(/^VERSION=(.+)$/m)[1];
  const cases = ['amd64', 'arm64'].map((arch) => [arch, sums[`${app}_${version}_linux_${arch}.tar.gz`]])
    .filter(([, sum]) => sum).map(([arch, sum]) => `\t${arch}) echo ${sum} ;;\n`);
  return [
    `package_url=${releases}/download/${release}\npackage_sum() {\n\tcase $1 in\n${cases.join('')}\t*) ;;\n\tesac\n}`,
    `service_installer() {\n\tcat <<'${end}'\n${installer(app, 'service')}${end}\n}`,
  ];
}

/** The text of one installer. */
export function installer(app, platform, { release = 'none', sums = {} } = {}) {
  const file = `${app}-${platform}.sh`;
  const [questions, ...own] = parts[platform].map((name) => read(`src/${name}.sh`));
  const head = [
    '#!/usr/bin/env bash',
    `# ${file}: made from https://github.com/roobir/scripts; change it there.`,
    ...(platform === 'service' ? [] : [
      `#   bash -c "$(curl -fsSL ${releases}/latest/download/${file})"`,
      '# Without questions: put var_yes=1 and other variables, as described below, in front of bash.',
    ]),
    '# shellcheck disable=SC2034,SC2154 # the parts share variables: questions set them, and not every platform needs all',
  ].join('\n');
  const extra = platform === 'proxmox' ? proxmoxParts(app, release, sums) : [];
  return `${[head, read('src/base.sh'), questions, read(`apps/${app}.sh`), ...own, ...extra, 'main "$@"'].join('\n\n')}\n`;
}

function buildAll(release) {
  const dist = join(root, 'dist');
  const sums = packageSums();
  rmSync(dist, { recursive: true, force: true });
  mkdirSync(dist);
  const list = Object.entries(sums);
  for (const app of apps) {
    for (const platform of platformsOf(app)) {
      const name = `${app}-${platform}.sh`;
      const text = installer(app, platform, { release, sums });
      writeFileSync(join(dist, name), text, { mode: 0o755 });
      list.push([name, sha256(text)]);
    }
  }
  writeFileSync(join(dist, 'SHA256SUMS'), list.map(([name, sum]) => `${sum}  ${name}\n`).join(''));
  console.log(`${list.length - Object.keys(sums).length} installers and ${Object.keys(sums).length} packages`);
}

if (import.meta.main) {
  const [first, app] = process.argv.slice(2);
  if (first === '--service') process.stdout.write(installer(app, 'service'));
  else buildAll(first ?? 'none');
}
