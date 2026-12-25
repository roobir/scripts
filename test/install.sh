#!/usr/bin/env bash
# Installs an app for real on this machine, then updates it. For CI: it changes the machine.
#   sudo bash test/install.sh APP docker|podman|k3s
#   sudo bash test/install.sh APP service     the part of the Proxmox installer that runs inside the container;
#                                             it needs the packages of both versions, and also tries a broken one
set -euo pipefail
cd "$(dirname "$0")/.."
app=$1 platform=$2
export var_yes=1 READY_SECONDS=30
# shellcheck source=apps/radish.sh
. "apps/$app.sh"
old=$(cat "test/$app.old")
log=$(mktemp)
# Some machines of GitHub have a proxy of their own ("outbound-proxy") on port 443.
if [ "$app" = f12 ] && [ "$platform" != k3s ]; then export var_http_port=8880 var_https_port=8443; fi
package() { echo "packages/${app}_$1_linux_$(dpkg --print-architecture).tar.gz"; }
wrong() { echo "$*" >&2 && exit 1; }

# sign_in PATH: with the user and password that the first install showed.
sign_in() {
	local address password
	address=$(sed -n 's/^ *Open: *//p' "$log")
	password=$(sed -n 's/^ *Password: *//p' "$log")
	# After a restart, k3s needs a moment before it sends traffic to the new pod.
	curl -fsS --retry 15 --retry-delay 2 --retry-connrefused -H "Origin: $address" --json @- "$address$1" \
		<<<"{\"username\":\"admin\",\"password\":\"$password\"}" || wrong "the administrator cannot sign in at $address"
}

# After the first install and after the update: can the first administrator get in?
check() {
	case $app in
	f12)
		grep -q 'Code: ' "$log" || wrong "the first install shows no setup code"
		curl -fsSk --retry 15 --retry-delay 2 --retry-connrefused -o /dev/null "$(sed -n 's/^ *Open: *\(https[^ ]*\).*/\1/p' "$log")" || wrong "no administration page"
		;;
	labber-pve) sign_in /login ;;
	radish) grep -q 'Code: ' "$log" || wrong "the first install shows no setup code" ;;
	swimlane) sign_in /auth/admin ;;
	esac
}

installer=dist/$app-$platform.sh
if [ "$platform" = service ]; then node build.mjs --service "$app" >"$installer"; fi
var_version=$old var_package=$(package "$old") bash "$installer" 2>&1 | tee "$log"
check
var_package=$(package "$VERSION") bash "$installer"
check

case $platform in
docker | podman) running=$("$platform" inspect --format '{{.Config.Image}}' "$app") ;;
k3s) running=$(k3s kubectl -n "$app" get deployment "$app" -o 'jsonpath={.spec.template.spec.containers[0].image}') ;;
service)
	running=$IMAGE:$(readlink "/opt/$app/current")
	broken=$(mktemp -d)
	tar -xzf "$(package "$VERSION")" -C "$broken"
	server=$(find "$broken/app/server.js" "$broken/app/src/server.js" 2>/dev/null | head -1) || true
	echo 9.9.9 >"$broken/VERSION" && echo 'setInterval(() => {}, 1000);' >"$server"
	tar -czf "$broken.tar.gz" -C "$broken" .
	if READY_SECONDS=5 var_package=$broken.tar.gz bash "$installer"; then wrong "a broken update passed"; fi
	[ "$(readlink "/opt/$app/current")" = "$VERSION" ] && [ ! -e "/opt/$app/9.9.9" ] || wrong "the broken update is still there"
	check
	;;
esac
[ "$running" = "$IMAGE:$VERSION" ] || wrong "after the update, $running runs"
# An app that ignores the signal to stop is killed, after ten seconds or more.
if [ "$app $VERSION" = "labber-pve 0.7.3" ]; then
	echo "not checked: this version of labber-pve does not react to the signal to stop"
elif [ "$platform" = docker ] || [ "$platform" = podman ]; then
	SECONDS=0
	if [ "$platform" = docker ]; then docker stop "$app" >/dev/null; else systemctl stop "$app"; fi
	[ "$SECONDS" -lt 8 ] || wrong "stopping took $SECONDS seconds"
fi
echo "ok: $running"
