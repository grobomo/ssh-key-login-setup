#!/bin/sh
# enable-ssh-key-only-login.sh v3
# Run ON THE SERVER, after setup-client-ssh-keys.sh worked on your device.
# Turns off SSH password login and root login, with a lockout safety net.
#
# Usage:  sh enable-ssh-key-only-login.sh [apply [MINUTES]|confirm|undo|status]
#         (default: apply, 10-minute trial; MINUTES: 1-60). Run as your normal user; it asks for your
#         sudo password itself.
#
# apply:   checks you have a key installed and sudo works; writes ONE file,
#          /etc/ssh/sshd_config.d/01-key-only-login.conf (read before other
#          files there, e.g. cloud-init's, so they cannot override it);
#          checks the settings sshd really uses (sshd -T); reloads sshd.
#          Starts a TRIAL (default 10 minutes): unless you log in again with your key
#          and run "confirm", the change undoes itself.
# confirm: ends the trial; the change stays.
# undo:    removes the change (password login and root login come back
#          to what your system had before).
# status:  shows the current settings.
#
# Locked out? Wait for the trial to end, or use your provider's web
# console and run: sudo sh enable-ssh-key-only-login.sh undo
#
# Works with systemd (Fedora/RHEL/AlmaLinux/Debian/Ubuntu) and without
# (Alpine/OpenRC, containers). Needs OpenSSH 8.2+ (sshd_config.d).
# All screen text fits a 38-character-wide phone screen.
set -eu

VER=v3
NAME=enable-ssh-key-only-login.sh
LINE="======================================"
box() { echo; echo "$LINE"; for t in "$@"; do echo " $t"; done; echo "$LINE"; }
say() { for t in "$@"; do echo "$t"; done; }
fail() { box "PROBLEM:" "$@" "" "Screenshot this screen and" "send it to your server admin."; exit 1; }

usage() {
  box "HOW TO RUN THIS SCRIPT" "" "sh $NAME" "  (or add: confirm, undo," "  status)" "" \
    "Shorter trial, e.g. 3 minutes:" "sh $NAME \\" "  apply 3"; exit 2; }
CMD=${1:-apply}
MINS=${2:-}
case "$CMD" in apply|confirm|undo|status) ;; *) usage ;; esac
case "$MINS" in "") ;; [1-9]|[1-5][0-9]|60) [ "$CMD" = apply ] || usage ;; *) usage ;; esac

# --- become root (asks the sudo password once) -----------------
if [ "$(id -u)" != 0 ]; then
  command -v sudo >/dev/null 2>&1 || fail "This needs root, and sudo" "is not installed."
  say "Type your sudo password (your" "normal password) if asked:"
  exec sudo sh "$0" "$@"
fi

if [ -n "$MINS" ]; then SECS=$((MINS * 60)); else SECS=${ROLLBACK_SECONDS:-600}; fi
DIR=/etc/ssh/sshd_config.d
MAIN=/etc/ssh/sshd_config
CONF=$DIR/01-key-only-login.conf
ROLLBACK=/etc/ssh/key-only-login-rollback.sh
JOB=/etc/ssh/key-only-login-rollback.job
UNIT=ssh-key-only-login-rollback
SSHD=$(command -v sshd 2>/dev/null || echo /usr/sbin/sshd)
[ -x "$SSHD" ] || fail "OpenSSH server (sshd) not" "found."

has_systemd() { [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; }

# Same code is written into the rollback file, so keep it standalone.
RELOAD='if [ -d /run/systemd/system ]; then for u in sshd ssh; do if systemctl is-active --quiet "$u"; then systemctl reload "$u"; break; fi; done; else for f in /run/sshd.pid /var/run/sshd.pid; do if [ -f "$f" ]; then kill -HUP "$(cat "$f")"; break; fi; done; fi'
reload_sshd() { eval "$RELOAD"; }

cancel_job() {
  if [ -f "$JOB" ]; then
    j=$(cat "$JOB")
    if [ "$j" = systemd ]; then
      systemctl stop "$UNIT.timer" >/dev/null 2>&1 || true
      systemctl reset-failed "$UNIT.service" "$UNIT.timer" >/dev/null 2>&1 || true
    else
      kill "$j" 2>/dev/null || true
    fi
    rm -f "$JOB"
  fi
}

effective() { "$SSHD" -T 2>/dev/null | grep -iE "^($1) " | awk '{print $2}' | head -1; }

result() {
  echo "---8<---"
  echo "enable-ssh-key-only-login $VER"
  echo "password login: $(effective passwordauthentication)"
  echo "root login: $(effective permitrootlogin)"
  if [ -f "$ROLLBACK" ]; then echo "trial: running"
  elif [ -f "$CONF" ]; then echo "trial: confirmed"
  else echo "trial: off (not applied)"; fi
  echo "---8<---"
}

case "$CMD" in
status)
  box "STATUS"; result; exit 0 ;;
undo)
  cancel_job
  rm -f "$CONF" "$ROLLBACK"
  reload_sshd || true
  box "UNDONE" "" "SSH login settings are back" "to what this system had" "before."
  result; exit 0 ;;
confirm)
  if [ ! -f "$ROLLBACK" ]; then
    if [ -f "$CONF" ]; then box "Already confirmed."; result; exit 0; fi
    fail "Nothing to confirm: it was" "never applied, or the trial" "already ran out (undone)." "Run: sh $NAME"
  fi
  say "" "Did you log out, then log in" "AGAIN with your key just now?" "Type: yes"
  printf '> '; read -r a || a=""
  [ "$a" = yes ] || { box "NOT CONFIRMED" "" "The trial will undo the" "change by itself."; exit 1; }
  cancel_job
  rm -f "$ROLLBACK"
  box "DONE. Key-only login is on." "" "Copy the 6 lines between the" "scissors and send them to" "your server admin (or Claude):"
  result; exit 0 ;;
esac

# --- apply -----------------------------------------------------
if [ -f "$CONF" ] && [ ! -f "$ROLLBACK" ]; then
  box "Already on (confirmed)." "Nothing to do."; result; exit 0
fi

U=${SUDO_USER:-}
if [ -z "$U" ] || [ "$U" = root ]; then
  fail "Run this as your NORMAL user" "(it asks for sudo itself)," "not as root." "" "Root login will be turned" "off, so you need a normal" "user with sudo first."
fi
H=$(getent passwd "$U" 2>/dev/null | cut -d: -f6 || true)
[ -n "$H" ] || H=$(awk -F: -v u="$U" '$1==u {print $6}' /etc/passwd)
N=$(ssh-keygen -lf "$H/.ssh/authorized_keys" 2>/dev/null | grep -c . || true)
if [ "${N:-0}" -lt 1 ]; then
  fail "No SSH key installed for" "user: $U" "" "On your device, first run:" "setup-client-ssh-keys.sh" "" "Nothing was changed."
fi
MIN=$(( (SECS + 59) / 60 ))

box "TURN OFF PASSWORD LOGIN" "" \
  "User: $U ($N keys found)" "" \
  "SSH will stop accepting:" " - passwords" " - root login" \
  "for everyone on this server." "" \
  "sudo still uses your password." "" \
  "Safe trial: this undoes itself" "in $MIN minutes unless you" "confirm." "" \
  "Want a different trial length" "(1-60 min)? Type no, then:" \
  "  F=$NAME" "  sh \$F apply 3"
say "" "To continue, type: yes"
printf '> '; read -r a || a=""
[ "$a" = yes ] || { box "STOPPED" "" "Nothing was changed."; exit 1; }

mkdir -p "$DIR"
cat > "$CONF" <<EOF
# Written by $NAME $VER.
# Undo: sh $NAME undo
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
PubkeyAuthentication yes
EOF
chmod 644 "$CONF"

if ! "$SSHD" -t 2>/dev/null; then
  rm -f "$CONF"
  fail "sshd rejected the settings" "(sshd -t failed)." "" "Nothing was changed."
fi
bad=""
[ "$(effective passwordauthentication)" = no ] || bad="$bad password"
[ "$(effective kbdinteractiveauthentication)" = no ] || bad="$bad keyboard"
[ "$(effective permitrootlogin)" = no ] || bad="$bad root"
[ "$(effective pubkeyauthentication)" = yes ] || bad="$bad pubkey"
if [ -n "$bad" ]; then
  rm -f "$CONF"
  box "PROBLEM:" "Another setting overrides" "this one:$bad" "" "Files that set it:"
  grep -liE '^[[:space:]]*(PasswordAuthentication|KbdInteractiveAuthentication|PermitRootLogin|PubkeyAuthentication|Include)' "$MAIN" "$DIR"/*.conf 2>/dev/null || true
  say "" "Nothing was changed." "Screenshot this and send it to" "your server admin."
  exit 1
fi

# rollback file: does the undo when the trial runs out
cancel_job
cat > "$ROLLBACK" <<EOF
#!/bin/sh
# Trial rollback for $NAME. Removed by "confirm".
rm -f '$CONF' '$JOB'
$RELOAD
rm -f '$ROLLBACK'
EOF
chmod 700 "$ROLLBACK"
if has_systemd && command -v systemd-run >/dev/null 2>&1; then
  systemctl reset-failed "$UNIT.service" "$UNIT.timer" >/dev/null 2>&1 || true
  systemd-run --quiet --unit="$UNIT" --on-active="${SECS}s" \
    /bin/sh -c "[ -f '$ROLLBACK' ] && sh '$ROLLBACK' || true"
  echo systemd > "$JOB"
else
  S=""; command -v setsid >/dev/null 2>&1 && S=setsid
  nohup $S sh -c "sleep $SECS; [ -f '$ROLLBACK' ] && sh '$ROLLBACK'" >/dev/null 2>&1 &
  echo $! > "$JOB"
fi

reload_sshd || { sh "$ROLLBACK"; fail "Could not reload sshd." "Nothing was changed."; }

D=$(cd "$(dirname "$0")" && pwd)
END=$(date -d "@$(( $(date +%s) + SECS ))" +%H:%M 2>/dev/null || true)
AT=""; [ -n "$END" ] && AT=" (at $END)"
box "TRIAL STARTED: $MIN minutes" "Undoes itself$AT" "unless you confirm." "" \
  "1. Log out." \
  "2. Log in again (your key" "   passphrase, NOT password)." \
  "3. Copy-paste these lines:"
[ "$D" = "$H" ] || echo "cd $D"
echo "F=$NAME"
echo "sh \$F confirm"
say "" "Can't log in? Wait $MIN minutes" "${AT:+(until $END server time),}" "then your password works again."
