#!/bin/sh
# enable-ssh-key-only-login.sh v5
# Run ON THE SERVER, after setup-client-ssh-keys.sh worked on your device.
# Turns off SSH password login and root login, with a lockout safety net.
#
# Usage:  sh enable-ssh-key-only-login.sh [COMMAND]
#   COMMAND: apply [MINUTES] (default; trial 1-60 min, default 3),
#            confirm, undo, status,
#            harden [MINUTES], harden-confirm, harden-undo,
#            harden-status.
# Run as your normal user; it asks for your sudo password itself.
#
# apply:   checks you have a key installed and sudo works; writes ONE file,
#          /etc/ssh/sshd_config.d/01-key-only-login.conf (read before other
#          files there, e.g. cloud-init's, so they cannot override it);
#          checks the settings sshd really uses (sshd -T); reloads sshd.
#          Then a TRIAL: log in again with your key before it ends. At the
#          end it reads the login log: a key login by you since the start
#          keeps the change; otherwise the change undoes itself.
#          (No readable login log? Then run "confirm" before the end.)
# confirm: ends the trial now; the change stays.
# undo:    removes the change (password login and root login come back
#          to what your system had before).
# status:  shows the current settings.
# harden:  same trial, separate file 02-hardening.conf: drops dead
#          connections (ClientAlive 60s x3), MaxAuthTries 3,
#          LoginGraceTime 30, no GSSAPI, X11 or agent forwarding.
#          harden-confirm/-undo/-status work like the above.
#          A keyword this sshd does not know (e.g. GSSAPI on
#          Alpine) is not checked.
#
# Locked out? Wait for the trial to end, or use your provider's web
# console and run: sudo sh enable-ssh-key-only-login.sh undo
#
# Login log: systemd journal (only entries written by the sshd processes,
# which other programs cannot fake), else /var/log/auth.log, secure, or
# messages (lines written after the trial started).
#
# Works with systemd (Fedora/RHEL/AlmaLinux/Debian/Ubuntu) and without
# (Alpine/OpenRC, containers). Needs OpenSSH 8.2+ (sshd_config.d).
# All screen text fits a 38-character-wide phone screen.
set -eu

VER=v5
NAME=enable-ssh-key-only-login.sh
LINE="======================================"
box() { echo; echo "$LINE"; for t in "$@"; do echo " $t"; done; echo "$LINE"; }
say() { for t in "$@"; do echo "$t"; done; }
fail() { box "PROBLEM:" "$@" "" "Screenshot this screen and" "send it to your server admin."; exit 1; }

usage() {
  box "HOW TO RUN THIS SCRIPT" "" "sh $NAME" "  (or add: confirm, undo," "  status, harden)" "" \
    "Other trial length (1-60 min):" "F=$NAME" "sh \$F apply 10"; exit 2; }
CMD=${1:-apply}
MINS=${2:-}
case "$CMD" in apply|confirm|undo|status) KIND=keyonly ;;
  harden) KIND=harden; CMD=apply ;;
  harden-confirm|harden-undo|harden-status) KIND=harden; CMD=${CMD#harden-} ;;
  *) usage ;; esac
case "$MINS" in "") ;; [1-9]|[1-5][0-9]|60) [ "$CMD" = apply ] || usage ;; *) usage ;; esac

# --- become root (asks the sudo password once) -----------------
if [ "$(id -u)" != 0 ]; then
  command -v sudo >/dev/null 2>&1 || fail "This needs root, and sudo" "is not installed."
  say "Type your sudo password (your" "normal password) if asked:"
  exec sudo sh "$0" "$@"
fi

if [ -n "$MINS" ]; then SECS=$((MINS * 60)); else SECS=${ROLLBACK_SECONDS:-180}; fi
DIR=/etc/ssh/sshd_config.d
MAIN=/etc/ssh/sshd_config
# Each mode has its own file, trial and timer, so they never collide.
if [ "$KIND" = harden ]; then
  CONF=$DIR/02-hardening.conf
  ROLLBACK=/etc/ssh/sshd-hardening-rollback.sh
  JOB=/etc/ssh/sshd-hardening-rollback.job
  UNIT=sshd-hardening-rollback
  TAG=sshd-hardening; P=harden-; APPLY=harden
  SETTINGS="ClientAliveInterval 60
ClientAliveCountMax 3
MaxAuthTries 3
LoginGraceTime 30
GSSAPIAuthentication no
X11Forwarding no
AllowAgentForwarding no"
else
  CONF=$DIR/01-key-only-login.conf
  ROLLBACK=/etc/ssh/key-only-login-rollback.sh
  JOB=/etc/ssh/key-only-login-rollback.job
  UNIT=ssh-key-only-login-rollback
  TAG=key-only-login; P=; APPLY=apply
  SETTINGS="PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
PubkeyAuthentication yes"
fi
SSHD=$(command -v sshd 2>/dev/null || echo /usr/sbin/sshd)
[ -x "$SSHD" ] || fail "OpenSSH server (sshd) not" "found."

has_systemd() { [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; }

# Same code is written into the rollback file, so keep it standalone.
# Single quotes on purpose: expanded later, inside the rollback file.
# shellcheck disable=SC2016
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
  if [ "$KIND" = harden ]; then
    echo "harden: alive $(effective clientaliveinterval)s x$(effective clientalivecountmax)"
    echo "tries $(effective maxauthtries), grace $(effective logingracetime)s"
    echo "x11 $(effective x11forwarding), agent $(effective allowagentforwarding)"
  else
    echo "password login: $(effective passwordauthentication)"
    echo "root login: $(effective permitrootlogin)"
  fi
  if [ -f "$ROLLBACK" ]; then
    if sh "$ROLLBACK" check; then echo "trial: running, key login seen"
    else echo "trial: running, no key login yet"; fi
  elif [ -f "$CONF" ]; then echo "trial: done, change kept"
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
  box "UNDONE" "" "These SSH settings are back" "to what this system had" "before."
  result; exit 0 ;;
confirm)
  if [ ! -f "$ROLLBACK" ]; then
    if [ -f "$CONF" ]; then box "Already done: change kept."; result; exit 0; fi
    fail "Nothing to confirm: it was" "never applied, or the trial" "ended without a key login" "(undone). Run:" "sh $NAME $APPLY"
  fi
  say "" "Did you log out, then log in" "AGAIN with your key just now?" "Type: yes"
  printf '> '; read -r a || a=""
  [ "$a" = yes ] || { box "NOT CONFIRMED" "" "The trial ends by itself."; exit 1; }
  cancel_job
  rm -f "$ROLLBACK"
  if [ "$KIND" = harden ]; then D1="DONE. Hardening is on."; else D1="DONE. Key-only login is on."; fi
  box "$D1" "" "Copy the lines between the" "scissors and send them to" "your server admin (or Claude):"
  result; exit 0 ;;
esac

# --- apply -----------------------------------------------------
if [ -f "$CONF" ] && [ ! -f "$ROLLBACK" ]; then
  box "Already on (change kept)." "Nothing to do."; result; exit 0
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

# Where can the trial see your next login? (empty = nowhere: needs confirm)
LOGF=""
if has_systemd && command -v journalctl >/dev/null 2>&1 && journalctl -n 1 --no-pager >/dev/null 2>&1; then
  LOGF=journal
else
  for f in /var/log/auth.log /var/log/secure /var/log/messages; do
    if [ -f "$f" ]; then LOGF=$f; break; fi
  done
fi

if [ "$KIND" = harden ]; then
  set -- "HARDEN SSH SETTINGS" "" \
    "User: $U ($N keys found)" "" \
    "For everyone on this server:" \
    " - drop dead links after 3 min" \
    " - 3 login tries per connection" \
    " - 30 s to finish logging in" \
    " - no X11 or agent forwarding" \
    " - no Kerberos (GSSAPI) login" ""
else
  set -- "TURN OFF PASSWORD LOGIN" "" \
    "User: $U ($N keys found)" "" \
    "SSH will stop accepting:" " - passwords" " - root login" \
    "for everyone on this server." "" \
    "sudo still uses your password." ""
fi
box "$@" \
  "Safe trial ($MIN minutes): log in" "again with your key to keep" "it. If not, it undoes itself." "" \
  "Other trial length (1-60 min)?" "Type no, then:" \
  "  F=$NAME" "  sh \$F $APPLY 10"
say "" "To continue, type: yes"
printf '> '; read -r a || a=""
[ "$a" = yes ] || { box "STOPPED" "" "Nothing was changed."; exit 1; }

mkdir -p "$DIR"
{ echo "# Written by $NAME $VER."
  echo "# Undo: sh $NAME ${P}undo"
  echo "$SETTINGS"; } > "$CONF"
chmod 644 "$CONF"

if ! "$SSHD" -t 2>/dev/null; then
  rm -f "$CONF"
  fail "sshd rejected the settings" "(sshd -t failed)." "" "Nothing was changed."
fi
# Check what sshd really uses. Empty = this sshd does not know the
# keyword (only allowed in harden mode, e.g. GSSAPI on Alpine).
bad=""; keys="Include"
while read -r k v; do
  keys="$keys|$k"
  e=$(effective "$k")
  [ -z "$e" ] && [ "$KIND" = harden ] && continue
  [ "$e" = "$v" ] || bad="$bad $k"
done <<EOF
$SETTINGS
EOF
if [ -n "$bad" ]; then
  rm -f "$CONF"
  # shellcheck disable=SC2086
  box "PROBLEM:" "Another setting overrides" "this one:" $bad "" "Files that set it:"
  grep -liE "^[[:space:]]*($keys)" "$MAIN" "$DIR"/*.conf 2>/dev/null || true
  say "" "Nothing was changed." "Screenshot this and send it to" "your server admin."
  exit 1
fi

# Trial-end file. "sh FILE": keep the change if a key login by $U was
# logged since the start, else undo it. "sh FILE check": only report.
# "sh FILE force": undo without checking.
cancel_job
START=$(date +%s)
OFF=0
case "$LOGF" in /*) OFF=$(wc -c < "$LOGF" | tr -d ' ') ;; esac
cat > "$ROLLBACK" <<EOF
#!/bin/sh
# Trial end for $NAME $VER. Removed by "confirm" and "undo".
U='$U'; START='$START'; LOGF='$LOGF'; OFF='$OFF'
seen() {
  if [ "\$LOGF" = journal ]; then
    journalctl --since "@\$START" --no-pager -o cat _COMM=sshd _COMM=sshd-session _COMM=sshd-auth 2>/dev/null | grep -q "^Accepted publickey for \$U from"
  elif [ -n "\$LOGF" ] && [ -f "\$LOGF" ]; then
    tail -c +\$((OFF + 1)) "\$LOGF" 2>/dev/null | grep -q "sshd.*Accepted publickey for \$U from"
  else
    return 1
  fi
}
case "\${1:-}" in
  check) seen; exit ;;
  force) ;;
  *) if seen; then
       rm -f '$JOB' '$ROLLBACK'
       logger -t $TAG "trial ended: key login seen, change kept" 2>/dev/null || true
       exit 0
     fi ;;
esac
rm -f '$CONF' '$JOB'
$RELOAD
rm -f '$ROLLBACK'
logger -t $TAG "trial ended: no key login seen, change undone" 2>/dev/null || true
EOF
chmod 700 "$ROLLBACK"
if has_systemd && command -v systemd-run >/dev/null 2>&1; then
  systemctl reset-failed "$UNIT.service" "$UNIT.timer" >/dev/null 2>&1 || true
  # AccuracySec=1s: by default systemd may fire a timer up to 1 minute late
  systemd-run --quiet --unit="$UNIT" --on-active="${SECS}s" --timer-property=AccuracySec=1s \
    /bin/sh -c "[ -f '$ROLLBACK' ] && sh '$ROLLBACK' || true"
  echo systemd > "$JOB"
else
  S=""; command -v setsid >/dev/null 2>&1 && S=setsid
  nohup $S sh -c "sleep $SECS; [ -f '$ROLLBACK' ] && sh '$ROLLBACK'" >/dev/null 2>&1 &
  echo $! > "$JOB"
fi

reload_sshd || { sh "$ROLLBACK" force; fail "Could not reload sshd." "Nothing was changed."; }

D=$(cd "$(dirname "$0")" && pwd)
END=$(date -d "@$(( START + SECS ))" +%H:%M 2>/dev/null || true)
BY="within $MIN minutes"; [ -n "$END" ] && BY="before $END"
if [ -n "$LOGF" ]; then
  box "TRIAL STARTED: $MIN minutes" "" \
    "1. Log out." \
    "2. Log in again $BY" "   (key passphrase, NOT your" "   password)." "" \
    "That's all: your key login" "keeps the change. To check," "later, copy-paste:"
  [ "$D" = "$H" ] || echo "cd $D"
  echo "F=$NAME"
  echo "sh \$F ${P}status"
else
  box "TRIAL STARTED: $MIN minutes" "" \
    "No login log found here, so" "you must confirm by hand:" "" \
    "1. Log out." \
    "2. Log in again $BY" "   (key passphrase, NOT your" "   password)." \
    "3. Copy-paste these lines:"
  [ "$D" = "$H" ] || echo "cd $D"
  echo "F=$NAME"
  echo "sh \$F ${P}confirm"
fi
if [ "$KIND" = harden ]; then
  say "" "Can't log in? Wait until the" "trial ends ($BY)," "then the old settings return."
else
  say "" "Can't log in? Wait until the" "trial ends ($BY)," "then your password works again."
fi
