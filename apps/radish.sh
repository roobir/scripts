# Radish: RADIUS, TACACS+ and OpenID Connect sign-in. https://github.com/roobir/radish
APP=radish
TITLE=Radish
VERSION=0.2.6
IMAGE=ghcr.io/roobir/radish
DATA_PATH=/data
WEB_PORT=8080
READY_PATH=/healthz
RUN_AS=65532
# FreeRADIUS.
STARTS_PROGRAMS=1
STORAGE=2Gi
MEMORY_USUAL=96Mi
MEMORY_MOST=384Mi
LXC_CORES=1
LXC_MEMORY=1024
LXC_DISK=4
APP_ANSWERS="var_port var_public_url"

app_questions() {
	detail ask var_port "Port of the web interface" 8080 is_port
	case $var_port in 49 | 1812 | 1813 | 8081) fail "var_port: Radish needs port $var_port for something else" ;; esac
	ask var_public_url "HTTPS address in front of it, such as https://radish.example.com (empty for a lab)" "" is_https_or_empty
}

app_summary() { printf '  Web        port %s, %s' "$var_port" "${var_public_url:-without HTTPS, for a lab}"; }

# On the host, in the container, protocol, who uses it (web pages or devices), and what for.
app_ports() {
	cat <<-PORTS
		$var_port 8080 tcp web web interface
		8081 8081 tcp web single sign-on
		1812 1812 udp device RADIUS sign-in
		1813 1813 udp device RADIUS accounting
		49 4949 tcp device TACACS+
	PORTS
}
app_port_from() { sed -n 's|^8080/tcp -> .*:||p' <<<"$1" | head -1; }

# The administration pages stay on their own port; these paths belong to the sign-on port.
app_paths() {
	cat <<-PATHS
		/oidc Prefix 8081
		/.well-known Prefix 8081
		/mcp Exact 8081
		/api/agent Prefix 8081
		/ Prefix $var_port
	PATHS
}

app_env() {
	if [ -n "$var_public_url" ]; then
		printf 'RADISH_PUBLIC_URL=%s\nRADISH_OIDC_ISSUER=%s\n' "$var_public_url" "$var_public_url"
	else
		printf 'RADISH_SECURE_COOKIES=false\n' # sign-in over plain http, only for a lab
	fi
}

# The service in a container of its own: the settings that the image has, and the usual port for TACACS+.
app_service() {
	cat <<-UNIT
		WorkingDirectory=/app
		ExecStart=/usr/local/bin/node src/server.js
		Environment=NODE_ENV=production HOME=/tmp TMPDIR=/tmp RADISH_DATA_DIR=/data RADISH_RUN_DIR=/tmp/radish
		Environment=RADISH_FREERADIUS_PREFIX=/opt/freeradius LD_LIBRARY_PATH=/opt/freeradius/lib
		Environment=RADISH_HTTP_PORT=$var_port RADISH_TACACS_PORT=49
	UNIT
}

# app_done ADDRESS LOG
app_done() {
	local code
	code=$(sed -n 's/.*setup token: *\([A-Za-z0-9_-]*\).*/\1/p' <<<"$2" | tail -1)
	note "Open:    ${var_public_url:-http://$1:$var_port}"
	[ -z "$code" ] || note "Code:    $code   (for the first administrator)"
	note "Devices: $1, RADIUS on 1812 and 1813 (UDP), TACACS+ on 49 (TCP)"
	[ -n "$var_public_url" ] || note "This is a lab setup: people sign in without HTTPS."
}
