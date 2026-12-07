#!/bin/sh
# setup-client-ssh-keys.sh v3
# Set up SSH key login from YOUR device (the client) to a server,
# with a backup key kept in your password manager.
#
# Usage:  sh setup-client-ssh-keys.sh USER@SERVER
#
# Works on: iSH (iPhone), Alpine, Debian/Ubuntu, Fedora/RHEL/AlmaLinux,
# macOS, Termux (Android). Needs: a POSIX shell; installs the OpenSSH
# client if it is missing.
#
# Steps:
#  1. Makes your device key (~/.ssh/id_ed25519), if missing.
#  2. Makes a BACKUP key. You save its private half in your password
#     manager; then it is deleted from this device.
#  3. Installs both PUBLIC keys on the server (asks the server password
#     once; password login must still be on).
#  4. Tests a key-only login, then prints a short result to send to
#     whoever manages the server (no secrets in it).
# Safe to re-run: keeps existing keys, never adds a key twice.
# All screen text fits a 38-character-wide phone screen.
set -eu

VER=v3
LINE="======================================"
box() { echo; echo "$LINE"; for t in "$@"; do echo " $t"; done; echo "$LINE"; }
say() { for t in "$@"; do echo "$t"; done; }
fail() { box "PROBLEM:" "$@" "" "Screenshot this screen and" "send it to your server admin."; exit 1; }

T="${1:-}"
if [ -z "$T" ] || [ "${T#*@}" = "$T" ]; then
  box "HOW TO RUN THIS SCRIPT" "" \
    "sh setup-client-ssh-keys.sh \\" "   USER@SERVER" "" \
    "Example:" "sh setup-client-ssh-keys.sh \\" "   me@203.0.113.5"
  exit 2
fi

# --- install the OpenSSH client if missing ---------------------
SUDO=""
if [ "$(id -u)" != 0 ] && command -v sudo >/dev/null 2>&1; then SUDO=sudo; fi
install_ssh() {
  if command -v apk >/dev/null 2>&1; then $SUDO apk add openssh-keygen openssh-client-default
  elif command -v apt-get >/dev/null 2>&1; then $SUDO apt-get install -y openssh-client
  elif command -v dnf >/dev/null 2>&1; then $SUDO dnf install -y openssh-clients
  elif command -v pkg >/dev/null 2>&1; then pkg install -y openssh
  elif command -v brew >/dev/null 2>&1; then brew install openssh
  else return 1
  fi
}
if ! command -v ssh-keygen >/dev/null 2>&1 || ! command -v ssh >/dev/null 2>&1; then
  say "Installing the SSH client..."
  install_ssh >/dev/null || fail "Could not install the" "OpenSSH client. Install it" "yourself, then run again."
fi

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
K="$HOME/.ssh/id_ed25519"
B="$HOME/.ssh/id_backup"
DAY=$(date +%Y%m%d)

# --- step 1: device key ----------------------------------------
if [ -f "$K" ] && [ ! -f "$K.pub" ]; then
  box "STEP 1 of 4: DEVICE KEY" "" \
    "Key found, but its public half" \
    "is missing. Rebuilding it." \
    "Type your DEVICE KEY" \
    "passphrase if asked."
  ssh-keygen -y -f "$K" > "$K.pub.tmp" || { rm -f "$K.pub.tmp"; fail "Could not read your key." "Wrong passphrase?"; }
  mv "$K.pub.tmp" "$K.pub"
elif [ -f "$K" ]; then
  box "STEP 1 of 4: DEVICE KEY" "" "Already exists. Skipping."
else
  box "STEP 1 of 4: DEVICE KEY" "" \
    "It will ask for a PASSPHRASE." \
    "Pick one you can remember." \
    "Type it twice. Nothing shows" \
    "on screen while you type;" \
    "that is normal."
  ssh-keygen -q -t ed25519 -a 100 -C "client-key-$DAY" -f "$K" || fail "Making the device key failed."
fi

# --- step 2: backup key ----------------------------------------
if [ ! -f "$B.pub" ]; then
  box "STEP 2 of 4: BACKUP KEY" "" \
    "Pick a DIFFERENT passphrase" \
    "for the backup key. Save it in" \
    "your password manager too." \
    "Type it twice."
  ssh-keygen -q -t ed25519 -a 100 -C "backup-key-$DAY" -f "$B" || fail "Making the backup key failed."
fi
if [ -f "$B" ]; then
  box "STEP 2 of 4: SAVE BACKUP KEY" "" \
    "In your password manager, make" \
    "a new secure note named:" \
    "  server ssh backup key" \
    "" \
    "Copy EVERYTHING between the" \
    "two ##### lines into it," \
    "including the BEGIN and END" \
    "lines. Also save the backup" \
    "passphrase in the same note." \
    "" \
    "NEVER send this to anyone."
  echo "######################################"
  cat "$B"
  echo "######################################"
  echo
  say "When it is saved, type: yes" "(anything else stops here and" "keeps the key for next time)"
  printf '> '
  read -r answer
  if [ "$answer" != yes ]; then
    box "STOPPED" "" "Nothing was deleted." "Run the same command again" "when the key is saved."
    exit 1
  fi
  rm -f "$B"
  clear 2>/dev/null || printf '\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n'
  box "Backup private key deleted" "from this device. Good." "" \
    "If you COPIED the key, your" \
    "clipboard still has it. Copy" \
    "any other text now to replace" \
    "it."
else
  box "STEP 2 of 4: BACKUP KEY" "" "Already saved. Skipping."
fi

# --- step 3: install public keys -------------------------------
box "STEP 3 of 4: SEND KEYS" "" \
  "Now type your SERVER password" \
  "(the one you log in with now," \
  "NOT a key passphrase)." \
  "" \
  "If it asks: Are you sure you" \
  "want to continue connecting?" \
  "type: yes"
cat "$K.pub" "$B.pub" | ssh "$T" 'umask 077; mkdir -p ~/.ssh; touch ~/.ssh/authorized_keys; while read -r k; do grep -qxF "$k" ~/.ssh/authorized_keys || echo "$k" >> ~/.ssh/authorized_keys; done' \
  || fail "Could not send keys." "Wrong server password?" "Wrong USER@SERVER?"

# --- step 4: test ----------------------------------------------
box "STEP 4 of 4: TEST KEY LOGIN" "" \
  "Now type your DEVICE KEY" \
  "passphrase (from step 1)," \
  "NOT the server password."
if ssh -o PasswordAuthentication=no \
       -o KbdInteractiveAuthentication=no \
       -o PreferredAuthentications=publickey \
       -i "$K" "$T" true; then
  RESULT="OK"
else
  RESULT="FAILED"
fi

# --- result ----------------------------------------------------
DK=$(ssh-keygen -lf "$K.pub" | awk '{print $2}')
BK=$(ssh-keygen -lf "$B.pub" | awk '{print $2}')
box "DONE. Copy the 5 lines between" "the scissors and send them to" "your server admin (or Claude):"
echo "---8<---"
echo "setup-client-ssh-keys $VER"
echo "device: $DK"
echo "backup: $BK"
echo "key login: $RESULT"
echo "---8<---"
if [ "$RESULT" != OK ]; then
  say "" "Key login FAILED. That is OK:" "your password still works." "Send the lines above anyway."
fi
