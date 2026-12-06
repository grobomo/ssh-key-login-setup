#!/usr/bin/env bash
# Real test for enable-ssh-key-only-login.sh: real sshd, real user, real logins.
# CHANGES THE MACHINE'S SSH SERVER. Run only as root in a throwaway container or CI VM.
# Usage: tests/test_enable_ssh_key_only_login.sh [script]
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
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }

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
if [ -d /run/systemd/system ]; then
  systemctl start sshd 2>/dev/null || systemctl start ssh; MODE=systemd
else
  "$(command -v sshd || echo /usr/sbin/sshd)"; MODE=nohup
fi
sleep 1
echo "mode: $MODE"
O="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes -o ConnectTimeout=5"
methods() { ssh $O -o PubkeyAuthentication=no -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no "$U@127.0.0.1" true 2>&1 | grep -o 'Permission denied ([^)]*)' | head -1; }
keyonly() { m=$(methods); [[ "$m" == *publickey* && "$m" != *password* && "$m" != *keyboard* ]]; }  # gssapi (Kerberos) is not a password
keylogin() { ssh $O -i "$T/key" "$U@127.0.0.1" true 2>/dev/null; }
eff() { "$(command -v sshd || echo /usr/sbin/sshd)" -T 2>/dev/null | awk -v k="$1" 'tolower($1)==k {print $2}'; }  # OpenSSH 10.6+ prints mixed case
run() { printf '%s\n' "$2" | SUDO_USER=$3 ROLLBACK_SECONDS=${4:-8} sh "$S" $1 2>&1; }

BEFORE=$(methods); echo "before: $BEFORE"
check "0 setup: key login works" 'keylogin'

out=$(run apply no "$U"); rc=$?
check "1 answer not yes: nothing changed" '[ $rc -eq 1 ] && [ ! -e $CONF ]'
out=$(run "apply 3" no "$U"); rc=$?
check "1b apply 3: shows a 3-minute trial" '[ $rc -eq 1 ] && [[ "$out" == *"in 3 minutes"* ]]'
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

out=$(run "apply 1" yes "$U"); rc=$?
JOBV=$(cat /etc/ssh/key-only-login-rollback.job 2>/dev/null)
if [ "$JOBV" = systemd ]; then
  # relative timers have no wall-clock field; OnActiveUSec is the configured length
  systemctl show ssh-key-only-login-rollback.timer -p TimersMonotonic --value | grep -q 'OnActiveUSec=1min ' && LEFT=60
else
  LEFT=$(tr '\0' ' ' < /proc/$JOBV/cmdline | grep -o 'sleep [0-9]*' | awk '{print $2}')
fi
echo "apply 1: timer=$JOBV, seconds left=$LEFT"
check "1d apply 1: timer really set to ~60s" '[ $rc -eq 0 ] && [ "${LEFT:-0}" -ge 45 ] && [ "${LEFT:-0}" -le 61 ]'
check "1e apply 1: shows end time" '[[ "$out" == *"Undoes itself (at "* ]]'
run undo "" "$U" >/dev/null; sleep 2
TRIAL=30; START=$SECONDS
out=$(run apply yes "$U" $TRIAL); rc=$?; sleep 2
check "6 apply: ok" '[ $rc -eq 0 ] && [ -e $CONF ]'
check "7 apply: server offers no password methods" 'keyonly'
check "8 apply: key login still works" 'keylogin'
check "9 apply: root login off" '[ "$(eff permitrootlogin)" = no ]'
wide=$(printf '%s\n' "$out" | grep -v / | awk 'length($0)>38')
check "10 apply output <= 38 chars" '[ -z "$wide" ]'; [ -n "$wide" ] && printf 'too wide:\n%s\n' "$wide"
check "11 apply prints confirm command" '[[ "$out" == *"sh \$F confirm"* ]]'
sleep $(( TRIAL + 5 - (SECONDS - START) ))
check "12 trial ran out: change undone" '[ ! -e $CONF ] && [ "$(methods)" = "$BEFORE" ]'

out=$(run apply yes "$U" 8); sleep 1
out=$(run confirm yes "$U"); rc=$?
check "13 confirm: ok, result block" '[ $rc -eq 0 ] && [[ "$out" == *"trial: confirmed"* && "$out" == *"password login: no"* ]]'
sleep 10
check "14 after confirm: change stays" '[ -e $CONF ] && keyonly'
out=$(run apply yes "$U"); rc=$?
check "15 apply again: already on" '[ $rc -eq 0 ] && [[ "$out" == *"Already on"* ]]'
out=$(run undo "" "$U"); rc=$?; sleep 2
check "16 undo: back to before" '[ $rc -eq 0 ] && [ ! -e $CONF ] && [ "$(methods)" = "$BEFORE" ]'

echo "---"; echo "passed $pass, failed $fail"
rm -rf "$T"
[ $fail -eq 0 ]
