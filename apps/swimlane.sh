# Swimlane: a workboard that coding agents keep up to date. https://github.com/roobir/swimlane
APP=swimlane
TITLE=Swimlane
VERSION=0.2.0
IMAGE=ghcr.io/roobir/swimlane
DATA_PATH=/data
WEB_PORT=8080
READY_PATH=/readyz
RUN_AS=65532
STORAGE=1Gi
MEMORY_USUAL=48Mi
MEMORY_MOST=192Mi
LXC_CORES=1
LXC_MEMORY=512
LXC_DISK=4
APP_ANSWERS="var_port var_public_url var_oidc_issuer var_oidc_client_id var_oidc_client_secret"
# Without HTTPS, it refuses a sign-in at any other address than the one in its settings.
NEEDS_ADDRESS=1
SECRETS_GUIDE=https://github.com/roobir/swimlane/blob/main/docs/INSTALL.md#c-kubernetes

is_issuer_or_empty() { [[ -z $1 || $1 =~ ^https://[A-Za-z0-9._~:/-]+$ ]] || { echo "use an address such as https://sso.example.com, or leave it empty" && return 1; }; }
is_client_id() { [[ $1 =~ ^[A-Za-z0-9._~:/-]+$ ]] || { echo "use letters, digits and . _ ~ : / -" && return 1; }; }
# It says nothing about the value, because that is secret.
is_secret_or_empty() { [[ $1 =~ ^[A-Za-z0-9._~+/=-]*$ ]] || { echo "use letters, digits and . _ ~ + / = -" && return 1; }; }

app_questions() {
	detail ask var_port "Port of the web interface" 8080 is_port
	ask var_public_url "HTTPS address in front of it, such as https://swimlane.example.com (empty for a lab)" "" is_https_or_empty
	ask var_oidc_issuer "Your sign-in provider (OpenID Connect), such as https://sso.example.com (empty: only the administrator can sign in)" "" is_issuer_or_empty
	[ -n "$var_oidc_issuer" ] || return 0
	ask var_oidc_client_id "Client ID of Swimlane at that provider" swimlane is_client_id
	[ -n "${secrets_elsewhere:-}" ] || ask var_oidc_client_secret "Client secret (empty when the provider needs none)" "" is_secret_or_empty password
}

app_summary() {
	printf '  Web        port %s, %s\n' "$var_port" "${var_public_url:-without HTTPS, for a lab}"
	printf '  Sign-in    %s' "${var_oidc_issuer:-only the administrator}"
}

# On the host, in the container, protocol, who uses it (web pages or devices), and what for.
app_ports() { echo "$var_port 8080 tcp web web interface"; }
app_port_from() { sed -n 's|^8080/tcp -> .*:||p' <<<"$1" | head -1; }
app_paths() { echo "/ Prefix $var_port"; }

app_url() { printf '%s' "${var_public_url:-http://${address:-localhost}:$var_port}"; }

app_env() {
	printf 'PUBLIC_URL=%s\n' "$(app_url)"
	[ -n "$var_public_url" ] || printf 'TRUST_PROXY_HOPS=0\n'
	[ -z "$var_oidc_issuer" ] || printf 'OIDC_ISSUER=%s\nOIDC_CLIENT_ID=%s\n' "$var_oidc_issuer" "$var_oidc_client_id"
}

# The administrator gets a password made here. Swimlane keeps only its hash, which its own Node.js makes.
app_secrets() {
	local password hash
	password=$(random_text 20)
	hash=$(printf %s "$password" | in_image /usr/local/bin/node -e '
		const { randomBytes, scryptSync } = require("node:crypto");
		const salt = randomBytes(16);
		const hash = scryptSync(require("node:fs").readFileSync(0), salt, 32, { N: 32768, r: 8, p: 1, maxmem: 2 ** 28 });
		console.log(["scrypt", 32768, 8, 1, salt.toString("base64"), hash.toString("base64")].join("$"));')
	[[ $hash =~ ^scrypt(\$[A-Za-z0-9+/=]+){5}$ ]] || fail "the password of the administrator could not be made"
	printf 'SESSION_SECRET=%s\nADMIN_PASSWORD_HASH=%s\n' "$(random_text 48)" "$hash"
	[ -z "${var_oidc_client_secret:-}" ] || printf 'OIDC_CLIENT_SECRET=%s\n' "$var_oidc_client_secret"
	{
		say "Write down the password of the administrator. It is not shown again"
		note "User:     admin"
		note "Password: $password"
	} >&2
}

# The service in a container of its own, with the settings that the image has.
app_service() {
	cat <<-UNIT
		WorkingDirectory=/app
		ExecStart=/usr/local/bin/node src/server.js
		Environment=PORT=$var_port NODE_ENV=production HOME=/tmp DATA_DIR=/data WEB_DIR=/app/web/dist
	UNIT
}

# app_done ADDRESS LOG
app_done() {
	note "Open:    $(app_url)"
	note "Sign in: choose \"Administrator sign-in\", as the user admin"
	[ -z "$var_oidc_issuer" ] || note "Provider: allow the redirect address $(app_url)/auth/callback"
	[ -n "$var_public_url" ] || note "This is a lab setup: it works only at this address, and people sign in without HTTPS."
}
