# Installs the app as a Podman Quadlet: a service that systemd starts, for the whole machine.
#   var_version   another version than the one this script was made for

PLATFORM=Podman

units=${QUADLET_DIR:-/etc/containers/systemd}
settings=${SETTINGS_DIR:-/etc}/$APP

# signals_blocked: with NoNewPrivileges, AppArmor (Debian, Ubuntu) lets no program in a container signal another.
# An app that starts programs of its own could then not stop or restart them, so there it goes without. It still
# has no capabilities, no root and no files that it can change.
signals_blocked() {
	[ -n "${STARTS_PROGRAMS:-}" ] && [ "$(podman info --format '{{.Host.Security.AppArmorEnabled}}')" = true ]
}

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
		PodmanArgs=--stop-timeout=${STOP_SECONDS:-10}
	UNIT
	signals_blocked || printf 'NoNewPrivileges=true\n'
	# Podman has no option for the owner. Only the user of the app is in there, so everybody may write.
	[ -z "${RUN_PATH:-}" ] || printf 'Tmpfs=%s:mode=1777\n' "$RUN_PATH"
	while read -r host inside protocol _; do printf 'PublishPort=%s:%s/%s\n' "$host" "$inside" "$protocol"; done <<<"$(app_ports)"
	cat <<-UNIT

		[Service]
		Restart=always
		TimeoutStartSec=300

		[Install]
		WantedBy=multi-user.target
	UNIT
}

# in_app COMMAND...: runs a program in the container of the app.
in_app() { podman exec "$APP" "$@"; }
# in_image COMMAND...: runs a program of the app's image once.
in_image() { podman run --rm -i --network none --read-only --entrypoint "$1" "$IMAGE:$var_version" "${@:2}"; }

# has_accounts: does the data from before hold accounts, so that a new password would not work?
has_accounts() {
	[ -n "${ACCOUNTS_FILE:-}" ] || return 1
	podman run --rm --user 0 --network none -v "$APP-data:$DATA_PATH:ro" --entrypoint test "$IMAGE:$var_version" -s "$DATA_PATH/$ACCOUNTS_FILE"
}

# own_data gives a new volume to the user of the app, when the image does not do that itself.
own_data() {
	[ -n "${DATA_OWNER:-}" ] || return 0
	podman run --rm --user 0 --network none --cap-drop ALL --cap-add CHOWN -v "$APP-data:$DATA_PATH" \
		--entrypoint chown "$IMAGE:$var_version" "$DATA_OWNER" "$DATA_PATH" || fail "the data folder could not be prepared"
}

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
	confirm "$TITLE $before is installed. Update it to $var_version?" Update
	download
	# Quadlet reads every *.container file, so the copy needs another ending.
	cp -p "$file" "$file.before"
	sed "s|^Image=$IMAGE:.*|Image=$IMAGE:$var_version|" "$file.before" >"$file"
	# Installers up to 1.2.1 wrote this line for every app.
	if signals_blocked; then sed '/^NoNewPrivileges=true$/d' "$file" >"$file.new" && mv "$file.new" "$file"; fi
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
	use_windows
	ask var_version "Version" "$VERSION" is_version
	if [ -f "$units/$APP.container" ]; then
		update
		return
	fi
	if podman container exists "$APP" >/dev/null 2>&1; then
		fail "there is a container \"$APP\" already, which this installer did not make; rename or remove it first"
	fi
	app_questions
	check_ports
	confirm "Install $TITLE $var_version as a service?" Install "$(app_summary)"
	download
	if podman volume inspect "$APP-data" >/dev/null 2>&1; then
		say "Using the data of an earlier installation again"
		! has_accounts || accounts_from_before=1
	fi
	install -d -m 0755 "$units"
	install -d -m 0700 "$settings"
	address=$(own_address)
	write_settings "$settings/$APP.env"
	quadlet >"$units/$APP.container"
	own_data
	say "Starting $TITLE $var_version"
	start
	wait_until_ready
	say "Done. $TITLE runs as the service $APP"
	app_done "$address" "$(full_log)"
	note "Settings: $settings/$APP.env and $units/$APP.container"
	note "Log:      journalctl -u $APP -f"
	note "Update:   run this installer again"
}
