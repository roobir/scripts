# Creates an LXC container on Proxmox VE and installs the app in it, as a normal service.
#   var_update=ID    updates the app in a container that this script made
#   var_package      a package that you made yourself; its checksum is not checked
#   var_ctid, var_hostname, var_cores, var_memory (MB), var_disk (GB), var_storage, var_templates,
#   var_bridge, var_vlan, var_ip (address/prefix or dhcp), var_gateway, var_dns, var_search_domain

PLATFORM="Proxmox VE"

created=''
finish() {
	local result=$?
	rm -rf "$work"
	if [ "$result" != 0 ] && [ -n "$created" ]; then
		printf 'Container %s is still there, so you can look at it: pct enter %s\n' "$created" "$created" >&2
		printf 'To remove it with everything in it: pct stop %s; pct destroy %s\n' "$created" "$created" >&2
	fi
}
trap finish EXIT

choose_action() {
	local id name
	local list=(new "Install $TITLE in a new container")
	[ -z "${var_update:-}" ] && asking || return 0
	while read -r id name; do list+=("$id" "Update $TITLE in container $id ($name)"); done < <(installed)
	choose var_action "What do you want to do?" new "${list[@]}"
	[ "$var_action" = new ] || var_update=$var_action
}

questions() {
	local fixed=dhcp
	choose style "Size, name and network of the container" quick \
		quick "Defaults: $LXC_CORES core, $LXC_MEMORY MB memory, $LXC_DISK GB disk, address from DHCP" \
		own "Choose everything myself"
	detail ask var_ctid "Container ID" "$(pvesh get /cluster/nextid)" free_id
	detail ask var_hostname "Host name" "$APP" is_name
	detail ask var_cores "Processor cores" "$LXC_CORES" is_number
	detail ask var_memory "Memory in MB" "$LXC_MEMORY" is_number
	detail ask var_disk "Disk in GB" "$LXC_DISK" is_number
	choose_storage var_storage "Storage for the disk of the container" rootdir
	choose_storage var_templates "Storage for the Debian template" vztmpl
	choose_bridge
	detail ask var_vlan "VLAN tag, or none" none is_vlan
	if [ -z "${var_ip+set}" ]; then
		detail choose fixed_or_dhcp "Address of the container" dhcp dhcp "From DHCP" fixed "A fixed address"
		[ "$fixed_or_dhcp" = fixed ] || var_ip=dhcp
	fi
	detail ask var_ip "Address with prefix, such as 192.0.2.10/24" "" is_ip
	[ "$var_ip" = dhcp ] || ask var_gateway "Gateway" "" is_gateway
	choose_dns
	app_questions
}

summary() {
	local gate='' names="from DHCP"
	[ "$var_ip" = dhcp ] || gate=" through $var_gateway" names="$var_dns (search domain: $var_search_domain)"
	printf 'Create this container?\n\n  Runs       %s %s\n  ID, name   %s, %s\n' "$TITLE" "$VERSION" "$var_ctid" "$var_hostname"
	printf '  Size       %s CPU, %s MB memory, %s GB disk\n' "$var_cores" "$var_memory" "$var_disk"
	printf '  Storage    %s (template on %s)\n' "$var_storage" "$var_templates"
	printf '  Network    %s, VLAN %s\n  Address    %s%s\n  DNS        %s\n' "$var_bridge" "$var_vlan" "$var_ip" "$gate" "$names"
	app_summary
}

# fetch sets var_package to a file that is safe to use. build.mjs writes package_url and package_sum.
fetch() {
	local arch file sum
	if [ -n "${var_package:-}" ]; then
		[ -f "$var_package" ] || fail "var_package: there is no file $var_package"
		say "Using $var_package without checking it"
		return
	fi
	arch=$(dpkg --print-architecture)
	sum=$(package_sum "$arch")
	[ -n "$sum" ] || fail "this script has no package for $arch; get it from https://github.com/roobir/scripts/releases"
	file=${APP}_${VERSION}_linux_$arch.tar.gz
	say "Downloading $TITLE $VERSION"
	curl -fsSL --proto '=https' --retry 3 -o "$work/$file" "$package_url/$file" || fail "cannot download $package_url/$file"
	[ "$sum" = "$(sha256sum "$work/$file" | cut -d ' ' -f 1)" ] || fail "the checksum of $file is wrong; nothing was installed"
	var_package=$work/$file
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
	dns_options
	say "Creating container $var_ctid ($var_hostname)"
	# Debian 13 needs nesting for the protection that systemd gives its services.
	pct create "$var_ctid" "$template" --hostname "$var_hostname" --unprivileged 1 --features nesting=1 \
		--ostype debian --cores "$var_cores" --memory "$var_memory" --swap 512 --rootfs "$var_storage:$var_disk" \
		--net0 "$network" ${dns_options[@]+"${dns_options[@]}"} --onboot 1 --tags "$APP" \
		--description "$TITLE, installed with https://github.com/roobir/scripts" >/dev/null
	created=$var_ctid
	pct start "$var_ctid"
	say "Waiting for the network"
	for _ in $(seq 60); do
		if pct exec "$var_ctid" -- getent hosts deb.debian.org >/dev/null 2>&1; then break; fi
		sleep 1
	done
	pct exec "$var_ctid" -- getent hosts deb.debian.org >/dev/null ||
		fail "container $var_ctid cannot look up names${var_dns:+ with DNS server $var_dns}; check it, and the bridge, VLAN, address and gateway"
	say "Updating Debian"
	pct exec "$var_ctid" -- env LC_ALL=C DEBIAN_FRONTEND=noninteractive sh -c 'apt-get update -qq && apt-get -y -qq full-upgrade' \
		>"$work/apt.log" 2>&1 || { tail -20 "$work/apt.log" >&2 && fail "Debian could not be updated in container $var_ctid"; }
}

# in_container runs src/service.sh, which is part of this file, with the answers given here.
in_container() {
	local name
	{
		printf 'export LC_ALL=C var_yes=1 var_package=%q\n' "/root/$APP.tar.gz"
		for name in $APP_ANSWERS; do [ -z "${!name+set}" ] || printf 'export %s=%q\n' "$name" "${!name}"; done
		service_installer
	} >"$work/run.sh"
	pct push "$var_ctid" "$var_package" "/root/$APP.tar.gz"
	pct push "$var_ctid" "$work/run.sh" "/root/$APP-install.sh"
	pct exec "$var_ctid" -- sh -c 'trap "rm -f /root/$1.tar.gz /root/$1-install.sh" EXIT; bash "/root/$1-install.sh"' install "$APP"
}

main() {
	need_root
	need pct "this is not a Proxmox VE host"
	need_windows
	choose_action
	if [ -n "${var_update:-}" ]; then
		var_ctid=$var_update
		pct exec "$var_ctid" -- test -L "/opt/$APP/current" || fail "container $var_ctid has no $TITLE from this installer, or is stopped"
		fetch
		in_container
		return
	fi
	questions
	confirm "$(summary)" Create
	fetch
	create
	in_container
	created=''
	say "It runs in container $var_ctid. To update it later, run this installer again"
}
