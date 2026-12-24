# Questions as plain lines in the terminal, for Docker, Podman and k3s. src/menu.sh has the same functions as menus.

need_terminal() { (: </dev/tty) 2>/dev/null || fail "no terminal for questions; set var_yes=1 to use the defaults"; }

# detail runs a question that the menus on Proxmox VE leave out for people who take the defaults.
detail() { "$@"; }

# ask VARIABLE TEXT DEFAULT CHECK: repeats until CHECK accepts the answer.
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

confirm() {
	asking || return 0
	local answer
	need_terminal
	printf '%s [Y/n]: ' "$1" >/dev/tty
	read -r answer </dev/tty || answer=n
	case $answer in '' | [Yy]*) ;; *) fail "cancelled; nothing was changed" ;; esac
}
