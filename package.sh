#!/usr/bin/env bash
# Makes the packages for Proxmox VE: the files of an app's published image, one archive per processor type.
#   bash package.sh radish [amd64 arm64]     writes packages/radish_VERSION_linux_ARCH.tar.gz
#   VERSION_TO_PACKAGE=0.2.5 bash package.sh radish amd64     another version, to test an update
# It needs Docker and GNU tar.
set -euo pipefail
cd "$(dirname "$0")"
app=$1
shift
# shellcheck source=apps/radish.sh
. "apps/$app.sh"
version=${VERSION_TO_PACKAGE:-$VERSION}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p packages
[ $# -gt 0 ] || set -- amd64 arm64
for arch in "$@"; do
	docker pull -q --platform "linux/$arch" "$IMAGE:$version" >/dev/null
	container=$(docker create --platform "linux/$arch" "$IMAGE:$version")
	docker export "$container" >"$work/files.tar"
	docker rm "$container" >/dev/null
	printf '%s\n' "$version" >"$work/VERSION"
	tar -rf "$work/files.tar" -C "$work" --owner=0 --group=0 VERSION
	gzip -9n <"$work/files.tar" >"packages/${app}_${version}_linux_$arch.tar.gz"
done
ls -l packages
