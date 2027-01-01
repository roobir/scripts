# F12: a reverse proxy, load balancer and web application firewall. https://github.com/roobir/f12
# On Proxmox VE, F12 has an installer of its own, which also makes pairs and proxies: see its README.
PLATFORMS="docker podman k3s"
APP=f12
TITLE=F12
VERSION=0.1.10
IMAGE=ghcr.io/roobir/f12-aio
DATA_PATH=/data
# Its pages have HTTPS from the start, so it is asked with its own command.
READY_COMMAND="/usr/local/bin/f12-launcher health"
RUN_PATH=/run/f12
RUN_AS=65532
# When it stops, open requests may finish.
STOP_SECONDS=40
# Envoy, and F12 itself.
STARTS_PROGRAMS=1
STORAGE=2Gi
# Otherwise kubectl takes 443/TCP and 443/UDP for the same port when something changes.
APPLY_OPTIONS="--server-side --force-conflicts"
MEMORY_USUAL=256Mi
MEMORY_MOST=2Gi
APP_ANSWERS="var_port var_http_port var_https_port"

app_questions() {
	local http=80 https=443 name other
	[ -z "${var_public_url:-}" ] || fail "var_public_url: F12 is itself what serves HTTPS, so it takes no such address"
	var_public_url=''
	# On a fresh k3s, Traefik has these two ports already.
	if declare -F ports_of_traefik >/dev/null && ports_of_traefik; then http=8880 https=8443; fi
	ask var_http_port "Port for visitors, HTTP" "$http" is_port
	ask var_https_port "Port for visitors, HTTPS" "$https" is_port
	ask var_port "Port of the administration pages" 8181 is_port
	for name in var_http_port:var_https_port var_http_port:var_port var_https_port:var_port; do
		other=${name#*:} name=${name%:*}
		[ "${!name}" != "${!other}" ] || fail "$name and $other are both ${!name}; choose different ports"
	done
}

app_summary() {
	printf '  Visitors   ports %s (HTTP) and %s (HTTPS)\n' "$var_http_port" "$var_https_port"
	printf '  Admin      port %s, with HTTPS' "$var_port"
}

# On the host, in the container, protocol, who uses it (web pages or devices), and what for.
app_ports() {
	cat <<-PORTS
		$var_http_port 8080 tcp web visitors, HTTP
		$var_https_port 8443 tcp web visitors, HTTPS
		$var_https_port 8443 udp web visitors, HTTP/3
		$var_port 8181 tcp web administration pages
	PORTS
}
app_port_from() { sed -n 's|^8181/tcp -> .*:||p' <<<"$1" | head -1; }

# F12 needs no settings here. Everything is in its own pages.
app_env() { :; }

# app_done ADDRESS LOG
app_done() {
	local code
	code=$(sed -n 's/.*[ "]code=\([^[:space:]"]*\).*/\1/p' <<<"$2" | tail -1)
	note "Open:    https://$1:$var_port (the browser warns once, because F12 made this certificate itself)"
	if [ -n "$code" ]; then
		note "Code:    $code"
		note "Next:    enter the code, then add your first site. Visitors get nothing until you do"
	else
		note "Sign in: with an account from before"
	fi
	note "Keep port $var_port away from the internet: it is only for administrators."
	[ "$var_https_port" = 443 ] || note "Then open System and set \"Public HTTPS port\" to $var_https_port, so that redirects go there."
}
