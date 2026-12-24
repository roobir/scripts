# Installs the app as a Podman Quadlet: a service that systemd starts, for the whole machine.
#   var_version   another version than the one this script was made for

units=${QUADLET_DIR:-/etc/containers/systemd}
settings=${SETTINGS_DIR:-/etc}/$APP

quadlet() {
	local host inside protocol
	cat <<-UNIT
		# Written by the $TITLE installer. Update: run the installer again, or change the version, then
		# systemctl daemon-reload && systemctl restart $APP
		[Unit]
		Description=$TITLE
		Wants=network-online.target
		After=network-online.target

		[Container]
		Image=$IMAGE:$var_version
		ContainerName=$APP
		EnvironmentFile=$settings/$APP.env
		Volume=$APP-data:$DATA_PATH
		ReadOnly=true
		Tmpfs=/tmp
		DropCapability=ALL
		NoNewPrivileges=true
	UNIT
	while read -r host inside protocol _; do printf 'PublishPort=%s:%s/%s\n' "$host" "$inside" "$protocol"; done <<<"$(app_ports)"
	cat <<-UNIT

		[Service]
		Restart=always
		TimeoutStartSec=300

		[Install]
		WantedBy=multi-user.target
	UNIT
}

# in_image COMMAND...: runs a program of the app's image once.
in_image() { podman run --rm -i --network none --read-only --entrypoint "$1" "$IMAGE:$var_version" "${@:2}"; }

show_log() { journalctl -u "$APP" -n 40 --no-pager -o cat; }
full_log() { podman logs "$APP" 2>&1; }

# Before anything is written: a failed download must not leave half an installation behind.
download() {
	say "Downloading $TITLE $var_version"
	podman pull -q "$IMAGE:$var_version" >/dev/null || fail "cannot download $IMAGE:$var_version; nothing was changed"
}

start() {
	systemctl daemon-reload
	systemctl restart "$APP" || { show_log >&2 && fail "$TITLE does not start; its last lines are above"; }
}

update() {
	local file=$units/$APP.container before
	before=$(sed -n "s|^Image=$IMAGE:||p" "$file")
	[ -n "$before" ] || fail "$file was not written by this installer; change it yourself"
	confirm "$TITLE $before is installed. Update it to $var_version?"
	download
	# Quadlet reads every *.container file, so the copy needs another ending.
	cp -p "$file" "$file.before"
	sed "s|^Image=$IMAGE:.*|Image=$IMAGE:$var_version|" "$file.before" >"$file"
	start
	var_port=$(app_port_from "$(podman port "$APP")")
	wait_until_ready
	say "Done. $TITLE went from $before to $var_version; its data stayed"
}

podman_is_new_enough() {
	local version major minor
	version=$(podman version --format '{{.Client.Version}}')
	major=${version%%.*} minor=${version#*.}
	minor=${minor%%.*}
	[ "$major" -gt 4 ] || { [ "$major" = 4 ] && [ "$minor" -ge 5 ]; } ||
		fail "Podman $version is too old; this needs 4.5 or later (Debian 13, Ubuntu 24.04, RHEL 9)"
}

main() {
	need_root
	need systemctl "this needs a machine with systemd"
	need podman "Podman is not installed; use: apt install podman, or: dnf install podman"
	podman_is_new_enough
	ask var_version "Version" "$VERSION" is_version
	if [ -f "$units/$APP.container" ]; then
		update
		return
	fi
	app_questions
	check_ports
	confirm "Install $TITLE $var_version as a service?"
	download
	install -d -m 0755 "$units"
	install -d -m 0700 "$settings"
	address=$(own_address)
	write_settings "$settings/$APP.env"
	quadlet >"$units/$APP.container"
	say "Starting $TITLE $var_version"
	start
	wait_until_ready
	say "Done. $TITLE runs as the service $APP"
	app_done "$address" "$(full_log)"
	note "Settings: $settings/$APP.env and $units/$APP.container"
	note "Log:      journalctl -u $APP -f"
	note "Update:   run this installer again"
}
