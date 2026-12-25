# labber-pve: network labs on Proxmox VE, drawn in the browser. https://github.com/roobir/labber-pve
APP=labber-pve
TITLE=labber-pve
VERSION=0.7.4
IMAGE=ghcr.io/roobir/labber-pve
DATA_PATH=/labs
WEB_PORT=8080
READY_PATH=/healthz
RUN_AS=1001
# When it stops, a running lab operation or upload may finish: labber waits 50 seconds at most, see app_env.
STOP_SECONDS=60
# Images up to 0.7.2 have a data folder that only root can write, so a new volume needs another owner.
DATA_OWNER=1001
ACCOUNTS_FILE=.config/users.json
# Images of appliances land here on their way to Proxmox VE, so the disk has to hold the largest one.
STORAGE=20Gi
MEMORY_USUAL=128Mi
MEMORY_MOST=768Mi
LXC_CORES=1
LXC_MEMORY=1024
LXC_DISK=24
APP_ANSWERS="var_port var_gui_port var_public_url"
SECRETS_GUIDE=https://github.com/roobir/labber-pve/blob/main/k8s/secret-example.yaml

# The second port shows the web pages of lab devices. It does nothing until that is set up in labber-pve.
app_questions() {
	local problem
	detail ask var_port "Port of the web interface" 8080 is_port
	var_gui_port=${var_gui_port:-8081}
	problem=$(is_port "$var_gui_port") || fail "var_gui_port: $problem"
	[ "$var_port" != "$var_gui_port" ] || fail "var_port and var_gui_port are both $var_port; choose two different ports"
	ask var_public_url "HTTPS address in front of it, such as https://labs.example.com (empty for a lab)" "" is_https_or_empty
}

app_summary() { printf '  Web        port %s, %s' "$var_port" "${var_public_url:-without HTTPS, for a lab}"; }

# On the host, in the container, protocol, who uses it (web pages or devices), and what for.
app_ports() {
	cat <<-PORTS
		$var_port 8080 tcp web web interface
		$var_gui_port 8081 tcp web web pages of lab devices
	PORTS
}
app_port_from() { sed -n 's|^8080/tcp -> .*:||p' <<<"$1" | head -1; }
app_paths() { echo "/ Prefix $var_port"; }

app_env() {
	printf 'DASHBOARD_USERNAME=admin\nSTOP_WAIT_SECONDS=50\n'
	[ -z "$var_public_url" ] || printf 'TRUST_PROXY=1\n'
}

# labber-pve reads this password until the first sign-in. From then on, it keeps its accounts with its data.
app_secrets() {
	local password hash
	printf 'SESSION_SECRET=%s\n' "$(random_text 48)"
	if [ -n "${accounts_from_before:-}" ]; then
		note "The accounts and passwords in it stay as they were" >&2
		return
	fi
	password=$(random_text 20)
	hash=$(printf %s "$password" | in_image /usr/local/bin/node -e '
		const password = require("node:fs").readFileSync(0, "utf8");
		console.log(require("/app/node_modules/bcryptjs").hashSync(password, 10));')
	[[ $hash =~ ^\$2[aby]\$10\$[A-Za-z0-9./]{53}$ ]] || fail "the password of the administrator could not be made"
	printf 'DASHBOARD_PASSWORD_HASH=%s\n' "$hash"
	show_password admin "$password"
}

# The service in a container of its own, with the settings that the image has.
app_service() {
	cat <<-UNIT
		WorkingDirectory=/app
		ExecStart=/usr/local/bin/node server.js
		Environment=PORT=$var_port GUI_PROXY_PORT=$var_gui_port LABS_DIR=/labs HOME=/tmp NODE_ENV=production
		Environment=NODE_OPTIONS=--disable-warning=DEP0060
	UNIT
}

# app_done ADDRESS LOG
app_done() {
	note "Open:    ${var_public_url:-http://$1:$var_port}"
	note "Sign in: as the user admin"
	note "Next:    Settings, Connection, setup wizard. It connects labber-pve to your Proxmox VE"
	[ -n "$var_public_url" ] || note "This is a lab setup: people sign in without HTTPS."
}
