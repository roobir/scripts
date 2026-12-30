# Installs the app with Docker Compose, or updates it when it is there already.
#   var_dir       folder for compose.yaml and the settings (default: /opt/APP)
#   var_version   another version than the one this script was made for

PLATFORM=Docker

compose_file() {
	local host inside protocol run=''
	[ -z "${RUN_PATH:-}" ] || run=", \"$RUN_PATH:mode=0700,uid=$RUN_AS,gid=$RUN_AS\""
	cat <<-YAML
		# Written by the $TITLE installer. Update: run the installer again, or change the version and
		# run "docker compose up -d" here.
		services:
		  $APP:
		    image: $IMAGE:$var_version
		    container_name: $APP
		    restart: unless-stopped
		    read_only: true
		    cap_drop: [ALL]
		    security_opt: ["no-new-privileges:true"]
		    tmpfs: [/tmp$run]
		    stop_grace_period: ${STOP_SECONDS:-10}s
		    env_file: [$APP.env]
		    ports:
	YAML
	while read -r host inside protocol _; do printf '      - "%s:%s/%s"\n' "$host" "$inside" "$protocol"; done <<<"$(app_ports)"
	cat <<-YAML
		    volumes: ["$APP-data:$DATA_PATH"]
		volumes:
		  $APP-data:
		    name: $APP-data
	YAML
}

# in_app COMMAND...: runs a program in the container of the app.
in_app() { docker exec "$APP" "$@"; }
# in_image COMMAND...: runs a program of the app's image once.
in_image() { docker run --rm -i --network none --read-only --entrypoint "$1" "$IMAGE:$var_version" "${@:2}"; }

# has_accounts: does the data from before hold accounts, so that a new password would not work?
has_accounts() {
	[ -n "${ACCOUNTS_FILE:-}" ] || return 1
	docker run --rm --user 0 --network none -v "$APP-data:$DATA_PATH:ro" --entrypoint test "$IMAGE:$var_version" -s "$DATA_PATH/$ACCOUNTS_FILE"
}

# own_data gives a new volume to the user of the app, when the image does not do that itself.
own_data() {
	[ -n "${DATA_OWNER:-}" ] || return 0
	docker run --rm --user 0 --network none --cap-drop ALL --cap-add CHOWN -v "$APP-data:$DATA_PATH" \
		--entrypoint chown "$IMAGE:$var_version" "$DATA_OWNER" "$DATA_PATH" || fail "the data folder could not be prepared"
}

show_log() { docker logs --tail 40 "$APP" 2>&1; }
full_log() { docker logs "$APP" 2>&1; }

# Before anything is written: a failed download must not leave half an installation behind.
download() {
	say "Downloading $TITLE $var_version"
	docker pull -q "$IMAGE:$var_version" >/dev/null || fail "cannot download $IMAGE:$var_version; nothing was changed"
}

update() {
	local before
	before=$(sed -n "s|^ *image: $IMAGE:||p" "$var_dir/compose.yaml")
	[ -n "$before" ] || fail "$var_dir/compose.yaml was not written by this installer; change it yourself"
	confirm "$TITLE $before is installed in $var_dir. Update it to $var_version?" Update
	download
	cp -p "$var_dir/compose.yaml" "$var_dir/compose.yaml.before"
	sed "s|^\( *image: $IMAGE:\).*|\1$var_version|" "$var_dir/compose.yaml.before" >"$var_dir/compose.yaml"
	(cd "$var_dir" && docker compose up -d)
	var_port=$(app_port_from "$(docker port "$APP")")
	wait_until_ready
	say "Done. $TITLE went from $before to $var_version; its data stayed"
}

main() {
	need_root
	need docker "Docker is not installed; see https://docs.docker.com/engine/install/"
	docker info >/dev/null 2>&1 || fail "Docker does not answer; is it running? See: systemctl status docker"
	docker compose version >/dev/null 2>&1 || fail "this needs the Compose plugin of Docker (docker compose). On Debian, install the package docker-compose; with Docker's own packages, docker-compose-plugin"
	use_windows
	ask var_version "Version" "$VERSION" is_version
	var_dir=${var_dir:-/opt/$APP}
	[[ $var_dir == /* && $var_dir != *[[:space:]]* ]] || fail "var_dir: use a full path without spaces"
	if [ -f "$var_dir/compose.yaml" ]; then
		update
		return
	fi
	if docker container inspect "$APP" >/dev/null 2>&1; then
		fail "there is a container \"$APP\" already, which this installer did not make; rename or remove it first"
	fi
	app_questions
	check_ports
	confirm "Install $TITLE $var_version in $var_dir?" Install "$(app_summary)"
	download
	if docker volume inspect "$APP-data" >/dev/null 2>&1; then
		say "Using the data of an earlier installation again"
		! has_accounts || accounts_from_before=1
	fi
	install -d -m 0755 "$var_dir"
	address=$(own_address)
	write_settings "$work/$APP.env"
	# Compose fills in what follows a $ sign, unless the value is in single quotes.
	(umask 077 && sed "s/=\(.*\)/='\1'/" "$work/$APP.env" >"$var_dir/$APP.env")
	compose_file >"$var_dir/compose.yaml"
	(cd "$var_dir" && docker compose create)
	own_data
	say "Starting $TITLE $var_version"
	(cd "$var_dir" && docker compose up -d)
	wait_until_ready
	say "Done. $TITLE runs from $var_dir"
	app_done "$address" "$(full_log)"
	note "Log:     docker logs -f $APP"
	note "Update:  run this installer again"
	note "Remove:  cd $var_dir && docker compose down   (add -v to delete the data too)"
}
