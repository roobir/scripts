# Shared by every installer: messages, and checks of the answers. Works with bash 3.2, as on a Mac.
# A check prints what is wrong. A question is skipped when its variable is set: var_port=9000 bash radish-docker.sh
set -euo pipefail

say() { printf '\033[1m==>\033[0m %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
fail() {
	printf '\033[31merror:\033[0m %s\n' "$*" >&2
	exit 1
}
need() { command -v "$1" >/dev/null 2>&1 || fail "$2"; }
need_root() { [ "$(id -u)" = 0 ] || fail "run this as root, for example with sudo in front of bash"; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Files with secrets are for their owner only. An app with secrets has the function app_secrets.
has_secrets() { declare -F app_secrets >/dev/null; }
write_settings() {
	(
		umask 077
		app_env >"$1"
		if has_secrets; then app_secrets >>"$1"; fi
	)
}

# random_text LENGTH: letters and digits that people do not mix up.
random_text() {
	local text
	text=$(head -c $(($1 * 20)) /dev/urandom | LC_ALL=C tr -dc 'a-km-zA-HJ-NP-Z2-9')
	[ ${#text} -ge "$1" ] || fail "no random text could be made"
	printf %s "${text:0:$1}"
}

# show_password USER PASSWORD: goes to the terminal, while app_secrets writes to a file.
show_password() {
	{
		say "Write down the password of the administrator. It is not shown again"
		note "User:     $1"
		note "Password: $2"
	} >&2
}

asking() { [ "${var_yes:-0}" != 1 ]; }

is_port() { [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && [ "$1" -le 65535 ] || { echo "\"$1\" is not a port" && return 1; }; }
is_number() { [[ $1 =~ ^[1-9][0-9]{0,8}$ ]] || { echo "\"$1\" is not a number" && return 1; }; }
is_name() { [[ $1 =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || { echo "use small letters, digits and dashes" && return 1; }; }
is_version() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ ]] || { echo "\"$1\" is not a version" && return 1; }; }
is_https_or_empty() { [[ -z $1 || $1 =~ ^https://[A-Za-z0-9.-]+$ ]] || { echo "use an address such as https://app.example.com, or leave it empty" && return 1; }; }
is_address_or_empty() { [[ -z $1 || $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || { echo "\"$1\" is not an IPv4 address" && return 1; }; }
