#!/bin/sh
# ish-keys.sh v1 -- SSH key setup for iSH (Alpine Linux on iPhone).
# Usage:  sh ish-keys.sh user@server
#
# What it does:
#  1. Makes your PHONE key (~/.ssh/id_ed25519), if missing.
#  2. Makes a BACKUP key. You save its private half in your
#     password manager; then it is deleted from the phone.
#  3. Installs both PUBLIC keys on the server (asks the server
#     password once).
#  4. Tests a key-only login, then prints a short result to
#     copy and send to Claude (no secrets in it).
# Safe to re-run: keeps existing keys, never adds a key twice.
# All screen text fits a 38-character-wide phone screen.
set -eu

LINE="======================================"
box() { echo; echo "$LINE"; for t in "$@"; do echo " $t"; done; echo "$LINE"; }
say() { for t in "$@"; do echo "$t"; done; }
fail() { box "PROBLEM:" "$@" "" "Screenshot this screen and" "send it to Claude."; exit 1; }

T="${1:-}"
if [ -z "$T" ] || [ "${T#*@}" = "$T" ]; then
  box "HOW TO RUN THIS SCRIPT" "" "sh ish-keys.sh USER@SERVER" "" "Example:" "sh ish-keys.sh me@203.0.113.5"
  exit 2
fi

# --- tools -----------------------------------------------------
if ! command -v ssh-keygen >/dev/null 2>&1; then
  say "Installing ssh-keygen..."
  apk add openssh-keygen >/dev/null || fail "Could not install" "openssh-keygen with apk."
fi
if ! command -v ssh >/dev/null 2>&1; then
  say "Installing ssh..."
  apk add openssh-client-default >/dev/null || fail "Could not install" "openssh-client-default."
fi

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
K="$HOME/.ssh/id_ed25519"
B="$HOME/.ssh/id_backup"

# --- step 1: phone key -----------------------------------------
if [ -f "$K" ]; then
  box "STEP 1 of 4: PHONE KEY" "" "Already exists. Skipping."
else
  box "STEP 1 of 4: PHONE KEY" "" \
    "It will ask for a PASSPHRASE." \
    "Pick one you can remember." \
    "Type it twice. Nothing shows" \
    "on screen while you type;" \
    "that is normal." \
    "" "If asked for a file name:" "just press Enter."
  ssh-keygen -q -t ed25519 -a 100 -C iphone-ish -f "$K" || fail "Making the phone key failed."
fi

# --- step 2: backup key ----------------------------------------
if [ ! -f "$B.pub" ]; then
  box "STEP 2 of 4: BACKUP KEY" "" \
    "Pick a DIFFERENT passphrase" \
    "for the backup key. Save it in" \
    "your password manager too." \
    "Type it twice."
  ssh-keygen -q -t ed25519 -a 100 -C backup -f "$B" || fail "Making the backup key failed."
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
    "NEVER send this to anyone," \
    "not even Claude."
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
  say "Backup private key deleted from" "this phone. Good."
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
  "Now type your PHONE KEY" \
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
PH=$(ssh-keygen -lf "$K.pub" | awk '{print $2}')
BK=$(ssh-keygen -lf "$B.pub" | awk '{print $2}')
box "DONE. Copy the 5 lines between" "the scissors and send them to" "Claude:"
echo "---8<---"
echo "ish-keys v1"
echo "phone: $PH"
echo "backup: $BK"
echo "key login: $RESULT"
echo "---8<---"
if [ "$RESULT" != OK ]; then
  say "" "Key login FAILED. That is OK:" "your password still works." "Send the lines above anyway."
fi
