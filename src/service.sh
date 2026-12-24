# Installs the app as a systemd service, without a container engine. It runs inside the LXC container that
# the installer for Proxmox VE makes. The package holds the files of the app's image, with every library.
#   var_package   the package

home=/opt/$APP settings=/etc/$APP data=/var/lib/$APP unit=/etc/systemd/system/$APP.service

service_unit() {
	cat <<-UNIT
		# Written by the $TITLE installer.
		[Unit]
		Description=$TITLE
		Wants=network-online.target
		After=network-online.target

		[Service]
		User=$APP
		EnvironmentFile=$settings/$APP.env
		$(app_service)
		Restart=always
		RestartSec=2
		# The app sees only its own files, its data and an empty /tmp.
		RootDirectory=$home/$version
		MountAPIVFS=yes
		BindPaths=$data:$DATA_PATH
		BindReadOnlyPaths=/etc/resolv.conf /etc/hosts
		ProtectSystem=strict
		ReadWritePaths=$DATA_PATH
		PrivateTmp=yes
		PrivateDevices=yes
		NoNewPrivileges=yes
		CapabilityBoundingSet=CAP_NET_BIND_SERVICE
		AmbientCapabilities=CAP_NET_BIND_SERVICE

		[Install]
		WantedBy=multi-user.target
	UNIT
}

# in_image COMMAND...: runs a program of the app's image once.
in_image() { chroot "$home/$version" "$@"; }

# Only the run of now: each start may print another code.
full_log() { journalctl "_SYSTEMD_INVOCATION_ID=$(systemctl show -p InvocationID --value "$APP")" --no-pager -o cat; }
show_log() { full_log | tail -40; }

# unpack sets version, and leaves the files in a folder of their own.
unpack() {
	local new=$home/new
	rm -rf "$new"
	install -d -m 0755 "$home" "$new"
	tar -xzf "$var_package" -C "$new" --no-same-owner --exclude=.dockerenv
	version=$(cat "$new/VERSION") || fail "$var_package is not a package of $TITLE"
	[[ $version == [0-9]* ]] && is_version "$version" >/dev/null || fail "$var_package has no usable version"
	[ "$version" != "${before:-}" ] || { rm -rf "$new" && return; }
	rm -rf "${home:?}/$version"
	mv "$new" "$home/$version"
}
# use VERSION: the link says which one runs. The service gets the real folder, as systemd before 256 refuses a link.
use() {
	ln -sfn "$1" "$home/current"
	sed -i "s|^RootDirectory=.*|RootDirectory=$home/$1|" "$unit"
	systemctl daemon-reload
}

# If the new version does not answer, the old one comes back with the data as it was.
update() {
	local before version old
	before=$(readlink "$home/current")
	unpack
	if [ "$version" = "$before" ]; then
		say "$TITLE $version is installed already"
		return
	fi
	var_port=$(app_port_of_service)
	say "Updating $TITLE from $before to $version"
	systemctl stop "$APP"
	rm -rf "$data.before"
	if ! cp -a "$data" "$data.before"; then
		rm -rf "$data.before"
		systemctl start "$APP" || true
		fail "no copy of the data could be made, so nothing was updated; is the disk full?"
	fi
	use "$version"
	if ! { systemctl start "$APP" && wait_until_ready; }; then
		systemctl stop "$APP"
		rm -rf "$data.failed"
		mv "$data" "$data.failed"
		mv "$data.before" "$data"
		rm -rf "$data.failed"
		use "$before"
		rm -rf "${home:?}/$version"
		systemctl start "$APP" && wait_until_ready || fail "neither $TITLE $version nor $before works; see: journalctl -u $APP"
		fail "$TITLE $version does not work here; $before runs again, with the data from before"
	fi
	for old in "$home"/*/; do
		old=$(basename "$old")
		case $old in "$version" | "$before" | current) ;; *) rm -rf "${home:?}/$old" ;; esac
	done
	say "Done. $TITLE went from $before to $version; its data stayed"
	note "Data from before the update: $data.before"
}
app_port_of_service() { sed -nE 's/^Environment=(.*_HTTP_)?PORT=([0-9]+).*/\2/p' "$unit"; }

main() {
	local version
	need_root
	need systemctl "this needs a machine with systemd"
	[ -f "${var_package:-}" ] || fail "var_package: there is no such file"
	if [ -L "$home/current" ]; then
		update
		return
	fi
	app_questions
	check_ports
	unpack
	id "$APP" >/dev/null 2>&1 || useradd --system --no-create-home --home-dir "$data" --shell /usr/sbin/nologin "$APP"
	install -d -m 0700 -o "$APP" -g "$APP" "$data"
	install -d -m 0700 "$settings"
	address=$(own_address)
	write_settings "$settings/$APP.env"
	service_unit >"$unit"
	use "$version"
	say "Starting $TITLE $version"
	systemctl enable -q "$APP"
	systemctl restart "$APP" || true
	if ! wait_until_ready; then
		systemctl disable -q --now "$APP"
		rm "$home/current"
		fail "$TITLE was not installed; run the installer again after solving this"
	fi
	say "Done. $TITLE $version runs as the service $APP"
	app_done "$address" "$(full_log)"
}
