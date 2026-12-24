# Questions as whiptail menus, for Proxmox VE. The same functions as src/ask.sh, and choose for lists.

terminal=${INSTALLER_TERMINAL:-/dev/tty}
style='' reply=''

need_menus() {
	asking || return 0
	need whiptail "the menus need whiptail; use var_yes=1 and variables instead"
	(: <"$terminal") 2>/dev/null || fail "no terminal for the menus; use var_yes=1 and variables instead"
}

# dialog shows one window and puts the answer in reply.
dialog() {
	reply=$(whiptail --title "$TITLE on Proxmox VE" "$@" 3>&1 1>&2 2>&3 <"$terminal") || fail "cancelled; nothing was changed"
}

# detail runs a question that only people who want to choose everything themselves see.
detail() {
	local before=${var_yes:-0}
	[ "$style" = own ] || var_yes=1
	"$@"
	var_yes=$before
}

# ask VARIABLE TEXT DEFAULT CHECK [password]: repeats until CHECK accepts the answer; a password stays hidden.
ask() {
	local value=${!1-} problem=''
	if [ -n "${!1+set}" ] || ! asking; then
		[ -n "${!1+set}" ] || value=$3
		problem=$("$4" "$value") || fail "$1: $problem"
	else
		value=$3
		while :; do
			dialog "--${5:-input}box" "${problem:+Not possible: $problem\n\n}$2" 14 74 "$value"
			value=$reply
			if problem=$("$4" "$value"); then break; fi
			[ -z "${5:-}" ] || value=''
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

# confirm TEXT BUTTON
confirm() {
	asking || return 0
	dialog --yes-button "$2" --no-button Cancel --yesno "$1" 18 74
}
