# Creates an LXC container on Proxmox VE and installs the app in it with Podman.
#   var_update=ID   updates the app in a container that this script made
#   var_ctid, var_hostname, var_cores, var_memory (MB), var_disk (GB), var_storage, var_templates,
#   var_bridge, var_vlan, var_ip (address/prefix or dhcp), var_gateway

free_id() {
	is_number "$1" || return 1
	if pct status "$1" >/dev/null 2>&1 || qm status "$1" >/dev/null 2>&1; then echo "ID $1 is taken" && return 1; fi
}
is_vlan() { [ "$1" = none ] || { is_number "$1" >/dev/null && [ "$1" -le 4094 ]; } || { echo "use 1 to 4094, or none" && return 1; }; }
is_ip() { [[ $1 == dhcp || $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/[0-9]{1,2}$ ]] || { echo "use dhcp or an address such as 192.0.2.10/24" && return 1; }; }
is_gateway() { [ -n "$1" ] && is_address_or_empty "$1" || { echo "a fixed address needs a gateway" && return 1; }; }

# choose_storage VARIABLE TEXT CONTENT: only storages that can hold this kind of content.
choose_storage() {
	local store free
	local list=()
	while read -r store free; do list+=("$store" "$free GB free"); done \
		< <(pvesm status --content "$3" --enabled 1 | awk 'NR > 1 && $3 == "active" { printf "%s %d\n", $1, $6 / 1048576 }')
	[ ${#list[@]} -gt 0 ] || fail "no active storage can hold this: $2"
	choose "$1" "$2" "${list[0]}" "${list[@]}"
}

choose_bridge() {
	local usual one
	local list=()
	usual=$(ip -o route show default | awk '{ for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit } }')
	usual=${usual%%.*}
	for one in $({
		ip -o link show type bridge | awk -F ': ' '{ sub(/@.*/, "", $2); print $2 }'
		if command -v ovs-vsctl >/dev/null; then ovs-vsctl list-br; fi
	} | { grep -vE '^(fwbr|docker|br-|virbr)' || true; } | sort -u); do
		list+=("$one" "$(ip -o -4 addr show dev "$one" 2>/dev/null | awk '{ printf "%s ", $4 }')")
	done
	[ ${#list[@]} -gt 0 ] || fail "this host has no network bridge"
	[[ " ${list[*]} " == *" $usual "* ]] || usual=${list[0]}
	choose var_bridge "Network bridge" "$usual" "${list[@]}"
}

questions() {
	ask var_ctid "Container ID" "$(pvesh get /cluster/nextid)" free_id
	ask var_hostname "Host name" "$APP" is_name
	ask var_cores "Processor cores" 1 is_number
	ask var_memory "Memory in MB" "$LXC_MEMORY" is_number
	ask var_disk "Disk in GB" "$LXC_DISK" is_number
	choose_storage var_storage "Storage for the disk" rootdir
	choose_storage var_templates "Storage for the Debian template" vztmpl
	choose_bridge
	ask var_vlan "VLAN tag, or none" none is_vlan
	ask var_ip "Address with prefix, or dhcp" dhcp is_ip
	[ "$var_ip" = dhcp ] || ask var_gateway "Gateway" "" is_gateway
	app_questions
}

create() {
	local template network
	template=$(pveam list "$var_templates" | awk '/debian-13-standard/ { print $1 }' | sort -V | tail -1)
	if [ -z "$template" ]; then
		say "Downloading the Debian 13 template"
		pveam update >/dev/null
		template=$(pveam available --section system | awk '/debian-13-standard/ { print $2 }' | sort -V | tail -1)
		[ -n "$template" ] || fail "Proxmox offers no Debian 13 template"
		pveam download "$var_templates" "$template" >/dev/null
		template=$var_templates:vztmpl/$template
	fi
	network=name=eth0,bridge=$var_bridge,ip=$var_ip
	[ "$var_ip" = dhcp ] || network+=,gw=$var_gateway
	[ "$var_vlan" = none ] || network+=,tag=$var_vlan
	say "Creating container $var_ctid ($var_hostname)"
	# Containers inside an unprivileged container need nesting and keyctl.
	pct create "$var_ctid" "$template" --hostname "$var_hostname" --unprivileged 1 --features nesting=1,keyctl=1 \
		--ostype debian --cores "$var_cores" --memory "$var_memory" --swap 512 --rootfs "$var_storage:$var_disk" \
		--net0 "$network" --onboot 1 --description "$TITLE, installed with Podman" >/dev/null
	pct start "$var_ctid"
	say "Waiting for the network"
	for _ in $(seq 60); do
		if pct exec "$var_ctid" -- getent hosts deb.debian.org >/dev/null 2>&1; then break; fi
		sleep 1
	done
	pct exec "$var_ctid" -- getent hosts deb.debian.org >/dev/null || fail "container $var_ctid cannot look up names; check bridge, VLAN and address"
	say "Updating Debian and installing Podman"
	pct exec "$var_ctid" -- env LC_ALL=C DEBIAN_FRONTEND=noninteractive sh -c \
		'apt-get update -qq && apt-get -y -qq full-upgrade && apt-get -y -qq install podman curl ca-certificates' >"$work/apt.log" 2>&1 ||
		{ tail -20 "$work/apt.log" >&2 && fail "Podman could not be installed in container $var_ctid"; }
}

# in_container runs the Podman installer, which is part of this file, with the answers given here.
in_container() {
	local name
	podman_installer >"$work/install.sh"
	{
		printf 'export LC_ALL=C var_yes=1 var_version=%q\n' "$var_version"
		for name in $APP_ANSWERS; do [ -z "${!name+set}" ] || printf 'export %s=%q\n' "$name" "${!name}"; done
		cat "$work/install.sh"
	} >"$work/run.sh"
	pct push "$var_ctid" "$work/run.sh" "/root/$APP-install.sh" --perms 0700
	pct exec "$var_ctid" -- bash "/root/$APP-install.sh"
	pct exec "$var_ctid" -- rm "/root/$APP-install.sh"
}

main() {
	need_root
	need pct "this is not a Proxmox VE host"
	ask var_version "Version" "$VERSION" is_version
	if [ -n "${var_update:-}" ]; then
		var_ctid=$var_update
		pct exec "$var_ctid" -- test -f "/etc/containers/systemd/$APP.container" || fail "container $var_ctid has no $TITLE from this installer, or is stopped"
		in_container
		return
	fi
	questions
	confirm "Create container $var_ctid ($var_hostname) with $TITLE $var_version: $var_cores cores, $var_memory MB, $var_disk GB on $var_storage, $var_bridge, $var_ip?"
	create
	in_container
	say "It runs in container $var_ctid. Update it later with: var_update=$var_ctid and this installer"
}
