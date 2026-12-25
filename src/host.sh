# Shared by the installers for one machine: free ports, and waiting until the app answers.

# port_free PORT PROTOCOL
port_free() {
	command -v ss >/dev/null 2>&1 || return 0
	[ -z "$(ss -Hln --"$2" "sport = :$1" 2>/dev/null)" ]
}

# port_user PORT PROTOCOL: the name of the program that has it, when the system tells.
port_user() { ss -Hlnp --"$2" "sport = :$1" 2>/dev/null | sed -n 's/.*users:(("\([^"]*\)".*/ by \1/p' | head -1; }

check_ports() {
	local host inside protocol what
	while read -r host inside protocol _ what; do
		port_free "$host" "$protocol" || fail "port $host/$protocol ($what) is in use already$(port_user "$host" "$protocol"); stop what uses it$(port_hint "$host")"
	done <<<"$(app_ports)"
}
port_hint() {
	local name
	for name in $APP_ANSWERS; do
		[[ $name != *port || ${!name-} != "$1" ]] || printf ', or choose another one with %s' "$name"
	done
}

# answers asks the app without curl, which a fresh Debian does not have.
answers() {
	if [ -n "${READY_COMMAND:-}" ]; then
		# shellcheck disable=SC2086 # these are words of a command
		in_app $READY_COMMAND >/dev/null 2>&1
		return
	fi
	timeout 2 bash -c 'exec 3<>"/dev/tcp/127.0.0.1/$0" && printf "GET %s HTTP/1.0\r\nHost: localhost\r\n\r\n" "$1" >&3 &&
		read -r _ status _ <&3 && [ "$status" = 200 ]' "$var_port" "$READY_PATH" 2>/dev/null
}

wait_until_ready() {
	say "Waiting until $TITLE answers"
	for _ in $(seq "${READY_SECONDS:-60}"); do
		if answers; then return; fi
		sleep 1
	done
	show_log >&2 || true
	printf '\033[31merror:\033[0m %s\n' "$TITLE does not answer; its last lines are above" >&2
	return 1
}

# The address that other machines use for this one.
own_address() {
	local address=''
	address=$(ip -4 route get 192.0.2.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p') || true
	printf '%s' "${address:-localhost}"
}
