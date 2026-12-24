#!/usr/bin/env bash
# Installs Radish for real on this machine, then updates it. For CI: it changes the machine.
#   sudo bash test/install.sh docker|podman|k3s
#   sudo bash test/install.sh service     the part of the Proxmox installer that runs inside the container;
#                                         it needs the packages of both versions, and also tries a broken one
set -euo pipefail
cd "$(dirname "$0")/.."
export var_yes=1 READY_SECONDS=30
old=0.2.5
. apps/radish.sh
package() { echo "packages/radish_$1_linux_$(dpkg --print-architecture).tar.gz"; }

installer=dist/radish-$1.sh
if [ "$1" = service ]; then
	installer=dist/radish-service.sh
	node build.mjs --service radish >"$installer"
fi
var_version=$old var_package=$(package $old) bash "$installer" | tee /tmp/first.log
grep -q 'Code: ' /tmp/first.log || { echo "the first install shows no setup code" >&2; exit 1; }
var_package=$(package "$VERSION") bash "$installer"

case $1 in
docker | podman) running=$("$1" inspect --format '{{.Config.Image}}' radish) ;;
k3s) running=$(k3s kubectl -n radish get deployment radish -o 'jsonpath={.spec.template.spec.containers[0].image}') ;;
service)
	running=$IMAGE:$(readlink /opt/radish/current)
	mkdir /tmp/broken && tar -xzf "$(package "$VERSION")" -C /tmp/broken
	echo 9.9.9 >/tmp/broken/VERSION && echo 'setInterval(() => {}, 1000);' >/tmp/broken/app/src/server.js
	tar -czf /tmp/broken.tar.gz -C /tmp/broken .
	if READY_SECONDS=5 var_package=/tmp/broken.tar.gz bash "$installer"; then echo "a broken update passed" >&2 && exit 1; fi
	[ "$(readlink /opt/radish/current)" = "$VERSION" ] && [ ! -e /opt/radish/9.9.9 ] && curl -fsS http://127.0.0.1:8080/healthz
	;;
esac
[ "$running" = "$IMAGE:$VERSION" ] || { echo "after the update, $running runs" >&2; exit 1; }
echo "ok: $running"
