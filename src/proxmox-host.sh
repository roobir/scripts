# What a Proxmox VE host has: free IDs, storages, bridges, and the containers that this installer made.

containers=${LXC_CONFIGS:-/etc/pve/lxc}

# installed lists the containers with this app: ID and host name.
installed() {
	local file
	for file in "$containers"/*.conf; do
		[ -f "$file" ] && grep -qE "^tags: (.*;)?$APP(;.*)?$" "$file" || continue
		printf '%s %s\n' "$(basename "$file" .conf)" "$(sed -n '/^\[/q; s/^hostname: //p' "$file")"
	done
}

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
	while read -r store free; do list+=("$store" "$(printf '%-20s %6s GB free' "$store" "$free")"); done \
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
		list+=("$one" "$(printf '%-16s %s' "$one" "$(ip -o -4 addr show dev "$one" 2>/dev/null | awk '{ printf "%s ", $4 }')")")
	done
	[ ${#list[@]} -gt 0 ] || fail "this host has no network bridge"
	[[ " ${list[*]} " == *" $usual "* ]] || usual=${list[0]}
	choose var_bridge "Network bridge" "$usual" "${list[@]}"
}
