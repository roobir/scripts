# Shared by every installer: messages, questions and checks. Works with bash 3.2, as on a Mac.
# A question is skipped when its variable is already set: var_port=9000 bash radish-docker.sh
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

asking() { [ "${var_yes:-0}" != 1 ]; }
need_terminal() { (: </dev/tty) 2>/dev/null || fail "no terminal for questions; set var_yes=1 to use the defaults"; }

# ask VARIABLE TEXT DEFAULT CHECK: repeats until CHECK accepts the answer. A check prints what is wrong.
ask() {
	local value=${!1-} problem
	if [ -n "${!1+set}" ] || ! asking; then
		[ -n "${!1+set}" ] || value=$3
		problem=$("$4" "$value") || fail "$1: $problem"
		printf -v "$1" %s "$value"
		return
	fi
	need_terminal
	while :; do
		printf '%s%s: ' "$2" "${3:+ [$3]}" >/dev/tty
		read -r value </dev/tty || fail "cancelled; nothing was changed"
		value=${value:-$3}
		if problem=$("$4" "$value"); then break; fi
		printf '    Not possible: %s\n' "$problem" >/dev/tty
	done
	printf -v "$1" %s "$value"
}

# choose VARIABLE TEXT DEFAULT NAME ABOUT [NAME ABOUT...]: a numbered list, unless there is one choice.
choose() {
	local variable=$1 text=$2 usual=$3 names=' ' i number=0 value
	shift 3
	[ $# -gt 0 ] || fail "nothing found for \"$text\""
	for ((i = 1; i <= $#; i += 2)); do names="$names${!i} "; done
	value=${!variable-}
	if [ -z "$value" ] && asking && [ $# -gt 2 ]; then
		need_terminal
		printf '%s\n' "$text" >/dev/tty
		for ((i = 1; i <= $#; i += 2)); do
			local about=$((i + 1))
			number=$((number + 1))
			printf '  %s) %-14s %s\n' "$number" "${!i}" "${!about}" >/dev/tty
		done
		printf 'Number or name [%s]: ' "$usual" >/dev/tty
		read -r value </dev/tty || fail "cancelled; nothing was changed"
		if [[ $value =~ ^[1-9][0-9]?$ ]] && [ "$value" -le "$number" ]; then
			i=$((value * 2 - 1))
			value=${!i}
		fi
	fi
	value=${value:-$usual}
	[[ $names == *" $value "* ]] || fail "$variable: there is no \"$value\"; choose one of:$names"
	printf -v "$variable" %s "$value"
}

confirm() {
	asking || return 0
	local answer
	need_terminal
	printf '%s [Y/n]: ' "$1" >/dev/tty
	read -r answer </dev/tty || answer=n
	case $answer in '' | [Yy]*) ;; *) fail "cancelled; nothing was changed" ;; esac
}

is_port() { [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && [ "$1" -le 65535 ] || { echo "\"$1\" is not a port" && return 1; }; }
is_number() { [[ $1 =~ ^[1-9][0-9]{0,8}$ ]] || { echo "\"$1\" is not a number" && return 1; }; }
is_name() { [[ $1 =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || { echo "use small letters, digits and dashes" && return 1; }; }
is_version() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ ]] || { echo "\"$1\" is not a version" && return 1; }; }
is_https_or_empty() { [[ -z $1 || $1 =~ ^https://[A-Za-z0-9.-]+$ ]] || { echo "use an address such as https://app.example.com, or leave it empty" && return 1; }; }
is_address_or_empty() { [[ -z $1 || $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || { echo "\"$1\" is not an IPv4 address" && return 1; }; }
