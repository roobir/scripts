# Shared by the installers for one machine: free ports, and waiting until the app answers.

# port_free PORT PROTOCOL
port_free() {
	command -v ss >/dev/null 2>&1 || return 0
	[ -z "$(ss -Hln --"$2" "sport = :$1" 2>/dev/null)" ]
}

check_ports() {
	local host inside protocol what
	while read -r host inside protocol _ what; do
		port_free "$host" "$protocol" || fail "port $host/$protocol ($what) is in use already; stop what uses it$(port_hint "$host")"
	done <<<"$(app_ports)"
}
port_hint() { [ "$1" != "${var_port:-}" ] || printf ', or choose another one with var_port'; }

wait_until_ready() {
	say "Waiting until $TITLE answers"
	for _ in $(seq 60); do
		if curl -fs -o /dev/null --max-time 2 "http://127.0.0.1:$var_port$READY_PATH"; then return; fi
		sleep 1
	done
	show_log >&2 || true
	fail "$TITLE does not answer; its last lines are above"
}

# The address that other machines use for this one.
own_address() {
	local address=''
	address=$(ip -4 route get 192.0.2.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p') || true
	printf '%s' "${address:-localhost}"
}
