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
is_dns() {
	local one
	local all=()
	read -ra all <<<"${1//,/ }"
	if [ ${#all[@]} = 0 ] || [ ${#all[@]} -gt 3 ]; then echo "enter one to three DNS servers" && return 1; fi
	for one in "${all[@]}"; do
		[[ $one =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ || $one =~ ^[0-9a-fA-F]*:[0-9a-fA-F.:]+$ ]] || { echo "\"$one\" is not the address of a DNS server" && return 1; }
		[[ $one != 127.* && $one != ::1 ]] || { echo "$one would be the container itself; enter an address in the network" && return 1; }
	done
}
is_search_domain() { [[ $1 =~ ^[A-Za-z0-9]([A-Za-z0-9.\ -]*[A-Za-z0-9])?$ ]] || { echo "\"$1\" is not a domain; use a name such as example.com, or none" && return 1; }; }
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

# host_dns and host_search print what the Proxmox VE host uses. An address of the host itself, such as
# 127.0.0.1, is of no use in a container.
resolv_conf=${RESOLV_CONF:-/etc/resolv.conf}
host_dns() { awk '$1 == "nameserver" && $2 ~ /^[0-9a-fA-F.:]+$/ && $2 !~ /^(127\.|::1$)/ && n < 3 { printf "%s%s", (n++ ? " " : ""), $2 }' "$resolv_conf" 2>/dev/null || true; }
host_search() {
	awk '$1 == "search" || $1 == "domain" {
			found = ""
			for (i = 2; i <= NF && $i !~ /^[#;]/; i++) { sub(/\.$/, "", $i); if ($i != "") found = found (found == "" ? "" : " ") $i }
		}
		END { print (found == "" ? "none" : found) }' "$resolv_conf" 2>/dev/null || echo none
}

choose_dns() {
	local all
	if [ "$var_ip" = dhcp ]; then
		[ -z "${var_dns:-}${var_search_domain:-}" ] || fail "var_dns and var_search_domain need a fixed address in var_ip; otherwise DHCP gives them out"
		return 0
	fi
	ask var_dns "DNS servers: up to three, with a space between them. All of them must know your internal names" "$(host_dns)" is_dns
	read -ra all <<<"${var_dns//,/ }"
	var_dns=${all[*]}
	detail ask var_search_domain "Search domain, or none" "$(host_search)" is_search_domain
}

# dns_options sets the options for pct create. Without a search domain of its own, the container gets the one of
# the host. "invalid" never exists (RFC 2606).
dns_options=()
dns_options() {
	[ "$var_ip" != dhcp ] || return 0
	dns_options=(--nameserver "$var_dns")
	if [ "$var_search_domain" != none ]; then
		dns_options+=(--searchdomain "$var_search_domain")
	elif [ "$(host_search)" != none ]; then
		dns_options+=(--searchdomain invalid)
	fi
}
