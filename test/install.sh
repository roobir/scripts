#!/usr/bin/env bash
# Installs Radish for real on this machine, then runs the installer again as an update. For CI: it changes the machine.
#   sudo test/install.sh docker|podman|k3s
set -euo pipefail
cd "$(dirname "$0")/.."
installer=dist/radish-$1.sh
export var_yes=1

var_version=0.2.5 bash "$installer" | tee /tmp/first.log
grep -q 'Code: ' /tmp/first.log || { echo "the first install shows no setup code" >&2; exit 1; }
bash "$installer"

case $1 in
docker | podman) running=$("$1" inspect --format '{{.Config.Image}}' radish) ;;
k3s) running=$(k3s kubectl -n radish get deployment radish -o 'jsonpath={.spec.template.spec.containers[0].image}') ;;
esac
. apps/radish.sh
[ "$running" = "$IMAGE:$VERSION" ] || { echo "after the update, $running runs" >&2; exit 1; }
echo "ok: $running"
