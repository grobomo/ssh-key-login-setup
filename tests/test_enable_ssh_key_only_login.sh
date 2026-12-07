#!/usr/bin/env bash
# Real test for enable-ssh-key-only-login.sh: real sshd, real user, real logins.
# CHANGES THE MACHINE'S SSH SERVER. Run only as root in a throwaway container or CI VM.
# Usage: tests/test_enable_ssh_key_only_login.sh [script]
# Checks are strings run later by eval, so shellcheck cannot see that
# $vars in single quotes expand (SC2016) or that vars are used (SC2034).
# shellcheck disable=SC2016,SC2034
set -u
[ "$(id -u)" = 0 ] || { echo "FATAL: run as root, in a throwaway container/VM only"; exit 1; }
[ "${CI:-}" = true ] || [ -f /.dockerenv ] || [ -f /run/.containerenv ] || {
  echo "FATAL: refusing to run outside CI or a container (it changes sshd)"; exit 1; }
ROOT=$(cd "$(dirname "$0")/.." && pwd)
S=${1:-}
if [ -z "$S" ]; then
  for c in "$ROOT/enable-ssh-key-only-login.sh" "$ROOT/tools/enable-ssh-key-only-login.sh"; do [ -f "$c" ] && S=$c && break; done
fi
[ -n "$S" ] && [ -f "$S" ] || { echo "FATAL: script under test not found"; exit 1; }
echo "testing: $S"
T=$(mktemp -d)
CONF=/etc/ssh/sshd_config.d/01-key-only-login.conf
U=sshkotest
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); return 1; fi; }

# --- setup: user with a key, sshd running ---
if command -v useradd >/dev/null; then useradd -m "$U"; else adduser -D "$U"; fi
echo "$U:Test-pass-123456" | chpasswd
ssh-keygen -q -t ed25519 -N "" -f "$T/key"
H=$(awk -F: -v u="$U" '$1==u {print $6}' /etc/passwd)
mkdir -p "$H/.ssh"; cp "$T/key.pub" "$H/.ssh/authorized_keys"
chmod 700 "$H/.ssh"; chmod 600 "$H/.ssh/authorized_keys"; chown -R "$U" "$H/.ssh"
ssh-keygen -A >/dev/null; mkdir -p /run/sshd /etc/ssh/sshd_config.d
grep -q '^Include /etc/ssh/sshd_config.d' /etc/ssh/sshd_config || sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' /etc/ssh/sshd_config
[ -f /etc/pam.d/sshd ] && sed -i 's/^session\s*required\s*pam_loginuid.so/session optional pam_loginuid.so/' /etc/pam.d/sshd
# Alpine has busybox syslogd: start it so the log-file trial mode gets tested too
if [ ! -d /run/systemd/system ] && [ -f /etc/alpine-release ] && command -v syslogd >/dev/null; then syslogd; sleep 1; fi
if [ -d /run/systemd/system ]; then
  systemctl start sshd 2>/dev/null || systemctl start ssh; MODE=systemd
else
  "$(command -v sshd || echo /usr/sbin/sshd)"; MODE="nohup"
fi
sleep 1
echo "mode: $MODE"
O=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes -o ConnectTimeout=5)
methods() { ssh "${O[@]}" -o PubkeyAuthentication=no -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no "$U@127.0.0.1" true 2>&1 | grep -o 'Permission denied ([^)]*)' | head -1; }
keyonly() { m=$(methods); [[ "$m" == *publickey* && "$m" != *password* && "$m" != *keyboard* ]]; }  # gssapi (Kerberos) is not a password
keylogin() { ssh "${O[@]}" -i "$T/key" "$U@127.0.0.1" true 2>/dev/null; }
eff() { "$(command -v sshd || echo /usr/sbin/sshd)" -T 2>/dev/null | awk -v k="$1" 'tolower($1)==k {print $2}'; }  # OpenSSH 10.6+ prints mixed case
# $1 may be "apply 1" (command + minutes): split on purpose.
# shellcheck disable=SC2086
run() { printf '%s\n' "$2" | SUDO_USER=$3 ROLLBACK_SECONDS=${4:-8} sh "$S" $1 2>&1; }

BEFORE=$(methods); echo "before: $BEFORE"
check "0 setup: key login works" 'keylogin'

out=$(run apply no "$U"); rc=$?
check "1 answer not yes: nothing changed" '[ $rc -eq 1 ] && [ ! -e $CONF ]'
out=$(run "apply 3" no "$U"); rc=$?
check "1b apply 3: shows a 3-minute trial" '[ $rc -eq 1 ] && [[ "$out" == *"trial (3 minutes)"* ]]'
for bad in "apply 0" "apply 61" "apply x" "undo 3"; do
  out=$(run "$bad" no "$U"); rc=$?
  check "1c rejects '$bad' (usage, rc 2)" '[ $rc -eq 2 ] && [ ! -e $CONF ]'
done
out=$(run apply yes ""); rc=$?
check "2 no normal user (root): refused" '[ $rc -eq 1 ] && [ ! -e $CONF ] && [[ "$out" == *"NORMAL user"* ]]'
mv "$H/.ssh/authorized_keys" "$T/ak"
out=$(run apply yes "$U"); rc=$?
check "3 no key installed: refused" '[ $rc -eq 1 ] && [ ! -e $CONF ] && [[ "$out" == *"No SSH key"* ]]'
mv "$T/ak" "$H/.ssh/authorized_keys"
printf 'PasswordAuthentication yes\n' > /etc/ssh/sshd_config.d/00-test-override.conf
out=$(run apply yes "$U"); rc=$?
check "4 overriding file: detected, refused" '[ $rc -eq 1 ] && [ ! -e $CONF ] && [[ "$out" == *"overrides"* ]]'
rm -f /etc/ssh/sshd_config.d/00-test-override.conf
check "5 after refusals: login unchanged" '[ "$(methods)" = "$BEFORE" ]'

RB=/etc/ssh/key-only-login-rollback.sh
timer_len() {  # configured trial length, read from the real timer
  j=$(cat /etc/ssh/key-only-login-rollback.job 2>/dev/null)
  if [ "$j" = systemd ]; then  # relative timers have no wall-clock field
    systemctl show ssh-key-only-login-rollback.timer -p TimersMonotonic --value | grep -o 'OnActiveUSec=[0-9a-z]*' | cut -d= -f2
  else
    tr '\0' ' ' < "/proc/$j/cmdline" | grep -o 'sleep [0-9]*' | awk '{print $2"s"}'
  fi
}
out=$(run "apply 1" yes "$U"); rc=$?; TL=$(timer_len); echo "apply 1 timer: $TL"
check "1d apply 1: real timer is 1 minute" '[ $rc -eq 0 ] && [[ "$TL" == 1min || "$TL" == 60s ]]'
if [ "$(cat /etc/ssh/key-only-login-rollback.job 2>/dev/null)" = systemd ]; then
  ACC=$(systemctl show ssh-key-only-login-rollback.timer -p AccuracyUSec --value)
  check "1g systemd timer accurate to 1s (not 1min)" '[ "$ACC" = 1s ]'
fi
check "1e shows the end clock time" '[[ "$out" == *"Log in again before "* ]]'
run undo "" "$U" >/dev/null; sleep 1
out=$(printf 'yes\n' | SUDO_USER=$U sh "$S" apply 2>&1); rc=$?; TL=$(timer_len); echo "default timer: $TL"
check "1f default trial is 3 minutes" '[ $rc -eq 0 ] && [[ "$TL" == 3min || "$TL" == 180s ]]'
run undo "" "$U" >/dev/null; sleep 1

# --- trial A: nobody logs in with a key -> undone ---
TRIAL=30; START=$SECONDS
out=$(run apply yes "$U" $TRIAL); rc=$?; sleep 2
LOGMODE=$(sed -n "s/.*LOGF='\([^']*\)'.*/\1/p" $RB); echo "login log: ${LOGMODE:-none}"
check "6 apply: ok" '[ $rc -eq 0 ] && [ -e $CONF ]'
check "7 apply: server offers no password methods" 'keyonly'
check "9 apply: root login off" '[ "$(eff permitrootlogin)" = no ]'
wide=$(printf '%s\n' "$out" | grep -v / | awk 'length($0)>38')
check "10 apply output <= 38 chars" '[ -z "$wide" ]'; [ -n "$wide" ] && printf 'too wide:\n%s\n' "$wide"
if [ -n "$LOGMODE" ]; then
  check "11 apply says a key login keeps it" '[[ "$out" == *"keeps the change"* ]]'
else
  check "11 no login log: apply prints confirm command" '[[ "$out" == *"sh \$F confirm"* ]]'
fi
if [ "$LOGMODE" = journal ]; then  # a fake line from another program must not count
  logger -t sshd-session "Accepted publickey for $U from 203.0.113.5 port 1 ssh2: FORGED"; echo "forged log line written"
fi
out2=$(run status "" "$U")
check "11b status: no key login yet" '[[ "$out2" == *"no key login yet"* ]]'
sleep $(( TRIAL + 5 - (SECONDS - START) ))
diag() {  # printed only on failure, to debug the trial end
  echo "DIAG ls: $(echo /etc/ssh/*key-only*)"
  [ -d /run/systemd/system ] || return 0
  journalctl -u ssh-key-only-login-rollback.service -u ssh-key-only-login-rollback.timer --no-pager -n 8 -o short-iso | sed 's/^/DIAG unit: /'
  journalctl -t key-only-login --no-pager -n 4 -o cat | sed 's/^/DIAG tag: /'
  journalctl --since "-3min" --no-pager -o verbose -g 'Accepted publickey' 2>&1 | grep -E '_COMM=|MESSAGE=|SYSLOG_ID' | head -9 | sed 's/^/DIAG acc: /'
  journalctl --since "@$(( $(date +%s) - 60 ))" -n 1 --no-pager >/dev/null 2>&1; echo "DIAG since-@ rc=$?"
  systemctl --version | head -1 | sed 's/^/DIAG /'
}
check "12 no key login: change undone" '[ ! -e $CONF ] && [ ! -e $RB ] && [ "$(methods)" = "$BEFORE" ]' || diag

# --- trial B: key login during the trial -> kept (if a login log exists) ---
START=$SECONDS
out=$(run apply yes "$U" $TRIAL); sleep 2
check "8 key login works during trial" 'keylogin'
sleep 2
out2=$(run status "" "$U")
[ -n "$LOGMODE" ] && check "13 status: key login seen" '[[ "$out2" == *"key login seen"* ]]'
sleep $(( TRIAL + 5 - (SECONDS - START) ))
if [ -n "$LOGMODE" ]; then
  check "14 key login during trial: change kept" '[ -e $CONF ] && [ ! -e $RB ] && keyonly' || diag
  out=$(run status "" "$U")
  check "14b status: done, change kept" '[[ "$out" == *"trial: done, change kept"* ]]'
else
  check "14 no login log: undone (needs confirm)" '[ ! -e $CONF ] && [ "$(methods)" = "$BEFORE" ]'
fi
run undo "" "$U" >/dev/null; sleep 2

# --- trial C: manual confirm ---
out=$(run apply yes "$U" 8); sleep 1
out=$(run confirm yes "$U"); rc=$?
check "15 confirm: ok, result block" '[ $rc -eq 0 ] && [[ "$out" == *"trial: done, change kept"* && "$out" == *"password login: no"* ]]'
sleep 10
check "16 after confirm: change stays" '[ -e $CONF ] && keyonly'
out=$(run apply yes "$U"); rc=$?
check "17 apply again: already on" '[ $rc -eq 0 ] && [[ "$out" == *"Already on"* ]]'
out=$(run undo "" "$U"); rc=$?; sleep 2
check "18 undo: back to before" '[ $rc -eq 0 ] && [ ! -e $CONF ] && [ "$(methods)" = "$BEFORE" ]'

# --- harden: second drop-in, own trial ---
HC=/etc/ssh/sshd_config.d/02-hardening.conf
HRB=/etc/ssh/sshd-hardening-rollback.sh
WANT="clientaliveinterval=60 clientalivecountmax=3 maxauthtries=3 logingracetime=30 gssapiauthentication=no x11forwarding=no allowagentforwarding=no"
hardened() {  # every value as wanted; a keyword this sshd does not print is skipped
  local kv k v e; for kv in $WANT; do k=${kv%%=*}; v=${kv#*=}; e=$(eff "$k")
    [ -z "$e" ] || [ "$e" = "$v" ] || { echo "  $k=$e (want $v)"; return 1; }; done; }
echo "distro defaults before harden:"; for kv in $WANT; do echo "  ${kv%%=*}=$(eff "${kv%%=*}")"; done
out=$(run harden no "$U"); rc=$?
check "H1 harden, answer not yes: nothing changed" '[ $rc -eq 1 ] && [ ! -e $HC ]'
printf 'X11Forwarding yes\n' > /etc/ssh/sshd_config.d/00-test-override.conf
out=$(run harden yes "$U"); rc=$?
check "H2 overriding file: detected, refused" '[ $rc -eq 1 ] && [ ! -e $HC ] && [[ "$out" == *"overrides"* ]]'
rm -f /etc/ssh/sshd_config.d/00-test-override.conf
printf 'MaxAuthTries notanumber\n' > /etc/ssh/sshd_config.d/00-test-bad.conf
out=$(run harden yes "$U"); rc=$?
rm -f /etc/ssh/sshd_config.d/00-test-bad.conf
check "H12 sshd -t fails: refused, file removed" '[ $rc -eq 1 ] && [ ! -e $HC ] && [[ "$out" == *"sshd -t failed"* ]]'
START=$SECONDS
out=$(run harden yes "$U" $TRIAL); rc=$?; sleep 2
check "H3 harden: ok, all values set" '[ $rc -eq 0 ] && [ -e $HC ] && hardened'
wide=$(printf '%s\n' "$out" | grep -v / | awk 'length($0)>38')
check "H3b harden end text: no password claim" '[[ "$out" != *"password works again"* && "$out" == *"old settings return"* ]]'
check "H4 harden output <= 38 chars" '[ -z "$wide" ]'; [ -n "$wide" ] && printf 'too wide:\n%s\n' "$wide"
check "H5 key login works while hardened" 'keylogin'
check "H6 key-only file untouched" '[ ! -e $CONF ]'
sleep 2; out2=$(run harden-status "" "$U")
[ -n "$LOGMODE" ] && check "H7 harden-status: key login seen" '[[ "$out2" == *"key login seen"* ]]'
sleep $(( TRIAL + 5 - (SECONDS - START) ))
if [ -n "$LOGMODE" ]; then
  check "H8 key login during trial: kept" '[ -e $HC ] && [ ! -e $HRB ] && hardened'
else
  check "H8 no login log: undone (needs confirm)" '[ ! -e $HC ]'
fi
out=$(run harden-undo "" "$U"); rc=$?; sleep 2
check "H9 harden-undo: file gone, values back" '[ $rc -eq 0 ] && [ ! -e $HC ] && [ "$(eff allowagentforwarding)" = yes ]'
out=$(run harden yes "$U" 8); sleep 1
out=$(run harden-confirm yes "$U"); rc=$?
check "H10 harden-confirm: kept" '[ $rc -eq 0 ] && [[ "$out" == *"trial: done, change kept"* ]]'
sleep 10
check "H11 after confirm: stays" '[ -e $HC ] && hardened'
run harden-undo "" "$U" >/dev/null; sleep 1

echo "---"; echo "passed $pass, failed $fail"
rm -rf "$T"
[ $fail -eq 0 ]
