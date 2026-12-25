# Questions, as windows (whiptail) where the terminal can show them, and as plain lines everywhere else.
# var_menus=no always gives plain lines.

terminal=${INSTALLER_TERMINAL:-/dev/tty}
style='' reply='' windows=''

need_terminal() { (: <"$terminal") 2>/dev/null || fail "no terminal for questions; set var_yes=1 to use the defaults"; }

# use_windows chooses windows, if whiptail is there and knows this terminal, and the windows fit in it.
use_windows() {
	local size
	if ! asking || [ "${var_menus:-yes}" = no ]; then return 0; fi
	need_terminal
	command -v whiptail >/dev/null 2>&1 && tput cup 0 0 >/dev/null 2>&1 || return 0
	size=$(stty size <"$terminal" 2>/dev/null) || return 0
	if [ "${size% *}" -ge 22 ] && [ "${size#* }" -ge 80 ]; then windows=1; fi
}

# Proxmox VE has lists to choose from, so there it is windows or no questions at all.
need_windows() {
	asking || return 0
	need whiptail "the menus need whiptail; use var_yes=1 and variables instead"
	need_terminal
	windows=1
}

# dialog shows one window and puts the answer in reply.
dialog() {
	reply=$(whiptail --title "$TITLE on $PLATFORM" "$@" 3>&1 1>&2 2>&3 <"$terminal") || fail "cancelled; nothing was changed"
}

# detail runs a question that people who chose the quick way on Proxmox VE don't see.
detail() {
	local before=${var_yes:-0}
	[ "$style" != quick ] || var_yes=1
	"$@"
	var_yes=$before
}

# ask_once TEXT DEFAULT PROBLEM [password]: puts what somebody typed in reply.
ask_once() {
	if [ -n "$windows" ]; then
		dialog "--${4:-input}box" "${3:+Not possible: $3\n\n}$1" 14 74 "$2"
		return
	fi
	[ -z "$3" ] || printf '    Not possible: %s\n' "$3" >"$terminal"
	printf '%s%s: ' "$1" "${2:+ [$2]}" >"$terminal"
	read -r ${4:+-s} reply <"$terminal" || fail "cancelled; nothing was changed"
	[ -z "${4:-}" ] || printf '\n' >"$terminal"
	reply=${reply:-$2}
}

# ask VARIABLE TEXT DEFAULT CHECK [password]: repeats until CHECK accepts the answer; a password stays hidden.
ask() {
	local value=${!1-} usual=$3 problem=''
	if [ -n "${!1+set}" ] || ! asking; then
		[ -n "${!1+set}" ] || value=$3
		problem=$("$4" "$value") || fail "$1: $problem"
	else
		need_terminal
		while :; do
			ask_once "$2" "$usual" "$problem" "${5:-}"
			value=$reply
			if problem=$("$4" "$value"); then break; fi
			# A window shows the wrong answer again, to correct it. A password starts from nothing.
			if [ -n "$windows" ] && [ -z "${5:-}" ]; then usual=$value; fi
		done
	fi
	printf -v "$1" %s "$value"
}

# choose VARIABLE TEXT DEFAULT NAME ABOUT [NAME ABOUT...]: a menu, unless there is only one choice.
choose() {
	local variable=$1 text=$2 usual=$3 names=' ' i value
	shift 3
	for ((i = 1; i <= $#; i += 2)); do names="$names${!i} "; done
	value=${!variable-}
	if [ -z "$value" ] && asking && [ $# -gt 2 ]; then
		dialog --notags --default-item "$usual" --menu "$text" $(($# / 2 + 8)) 78 $(($# / 2)) "$@"
		value=$reply
	fi
	value=${value:-$usual}
	[[ $names == *" $value "* ]] || fail "$variable: there is no \"$value\"; choose one of:$names"
	printf -v "$variable" %s "$value"
}

# confirm TEXT BUTTON [DETAILS]: only a window has room for the details.
confirm() {
	asking || return 0
	need_terminal
	if [ -n "$windows" ]; then
		dialog --yes-button "$2" --no-button Cancel --yesno "$1${3:+\n\n$3}" 20 76
		return
	fi
	printf '%s [Y/n]: ' "$1" >"$terminal"
	read -r reply <"$terminal" || reply=n
	case $reply in '' | [Yy]*) ;; *) fail "cancelled; nothing was changed" ;; esac
}
