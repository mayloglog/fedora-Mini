#!/bin/bash

#==========================
# Color
#==========================
export Green="\033[32m"
export Red="\033[31m"
export Yellow="\033[33m"
export Blue="\033[36m"
export Font="\033[0m"
export GreenBG="\033[42;37m"
export RedBG="\033[41;37m"
export INFO="${Blue}[ INFO ]${Font}"
export OK="${Green}[  OK  ]${Font}"
export ERROR="${Red}[FAILED]${Font}"
export WARNING="${Yellow}[ WARN ]${Font}"

#==========================
# whiptail / newt dialog palette
#==========================
# High-contrast palette: dark background with bright text, and inverted
# (light background / dark text) for the focused item. Newt/whiptail uses
# act* color sets for the focused item; using a wrong key leaves every row
# looking identical. Buttons are hidden on purpose: newt renders whiptail's
# OK/Cancel as compact buttons and has no focused-colorset for them.
export NEWT_COLORS='
root=,black
window=white,black
border=white,black
shadow=black,black
title=yellow,black
label=white,black
textbox=white,black
acttextbox=black,yellow
entry=black,white
button=black,black
actbutton=black,black
compactbutton=black,black
checkbox=white,black
actcheckbox=black,yellow
listbox=white,black
actlistbox=black,yellow
sellistbox=white,black
actsellistbox=black,yellow
helpline=yellow,black
'

DIALOG_KEYS_HINT='Enter = confirm, Esc = exit'

#==========================
# Print Colorful Text
#==========================
function print_ok() {
  echo -e "${OK} ${Blue} $1 ${Font}"
}

function print_info() {
  echo -e "${INFO} ${Font} $1"
}

function print_error() {
  echo -e "${ERROR} ${Red} $1 ${Font}"
}

function print_warn() {
  echo -e "${WARNING} ${Yellow} $1 ${Font}"
}

function judge() {
  if [[ 0 -eq $? ]]; then
    print_ok "$1 succeeded"
    sleep 0.2
  else
    print_error "$1 failed"
    exit 1
  fi
}

function restore_permissions() {
    local root="$1" f
    [[ -d "$root" ]] || return 0
    for f in "$root"/*.sh "$root"/mods/*.sh "$root"/mods/*/install.sh; do
        [[ -e "$f" ]] || continue
        sed -i 's/\r$//' "$f" 2>/dev/null || true
        chmod +x "$f" 2>/dev/null || true
    done
}

function wait_network() {
    local wget_opts=(--spider -q --timeout=5 --tries=1)
    until wget "${wget_opts[@]}" https://github.com; do
        echo "Waiting for network (https://github.com) ... ETA: 25s"
        sleep 1
    done
    print_ok "Network is online. Continue..."
}

export -f print_ok print_error print_warn judge wait_network print_info restore_permissions
