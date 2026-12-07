#!/usr/bin/env bash
# Tests for tools/setup-client-ssh-keys.sh with a fake ssh (runs the remote command locally)
# and real ssh-keygen without passphrases.  Usage: tests/test_ish_keys.sh [script]
# Checks are strings run later by eval, so shellcheck cannot see that
# $vars in single quotes expand (SC2016) or that vars are used (SC2034).
# shellcheck disable=SC2016,SC2034
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
S=${1:-}
if [ -z "$S" ]; then
  for c in "$ROOT/setup-client-ssh-keys.sh" "$ROOT/tools/setup-client-ssh-keys.sh"; do [ -f "$c" ] && S=$c && break; done
fi
if [ -z "$S" ] || [ ! -f "$S" ]; then echo "FATAL: script under test not found (looked in $ROOT and $ROOT/tools)"; exit 1; fi
echo "testing: $S"
T=$(mktemp -d); mkdir -p "$T/bin" "$T/phone" "$T/server"
KG=$(command -v ssh-keygen)
cat > "$T/bin/ssh" <<'EOF'
#!/bin/sh
for a; do last=$a; done
[ "$last" = true ] && exit ${FAKE_KEY_RC:-0}
HOME=$FAKE_SERVER sh -c "$last"
EOF
cat > "$T/bin/ssh-keygen" <<EOF
#!/bin/sh
case " \$* " in *" -t "*) exec $KG "\$@" -N "" ;; *) exec $KG "\$@" ;; esac
EOF
chmod +x "$T/bin/"*
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }
run() { printf '%s\n' "${2:-yes}" | env -i PATH="$T/bin:/usr/bin:/bin" HOME="$T/phone" FAKE_SERVER="$T/server" FAKE_KEY_RC="${1:-0}" sh "$S" user@test 2>&1; }

out=$(run 0); rc=$?
check "1 first run succeeds" '[ $rc -eq 0 ]'
check "2 two keys on server" '[ "$(wc -l < "$T/server/.ssh/authorized_keys")" -eq 2 ]'
check "3 server perms 700/600" '[ -n "$(find "$T/server/.ssh" -maxdepth 0 -perm 700)" ] && [ -n "$(find "$T/server/.ssh/authorized_keys" -perm 600)" ]'
check "4 backup private key deleted" '[ ! -e "$T/phone/.ssh/id_backup" ] && [ -e "$T/phone/.ssh/id_backup.pub" ]'
check "5 result block present" '[[ "$out" == *"key login: OK"* && "$out" == *"device: SHA256:"* && "$out" == *"backup: SHA256:"* ]]'
ESC=$'\e'  # strip terminal control codes (e.g. from clear) and the '> ' prompt before measuring
wide=$(printf '%s\n' "$out" | sed -e "s/${ESC}\[[0-9;]*[A-Za-z]//g" -e 's/^> //' | grep -vE 'SHA256|PRIVATE KEY|^[A-Za-z0-9+/=]{30,}$' | awk 'length($0)>38')
check "6 all instruction lines <= 38 chars" '[ -z "$wide" ]'
[ -n "$wide" ] && printf 'too wide:\n%s\n' "$wide"
check "7 result block exists and has no private key" 'printf "%s" "$out" | grep -q -- "---8<---" && ! printf "%s" "$out" | sed -n "/---8<---/,/---8<---/p" | grep -q PRIVATE'

out=$(run 0); rc=$?
check "8 re-run: no duplicate keys" '[ $rc -eq 0 ] && [ "$(wc -l < "$T/server/.ssh/authorized_keys")" -eq 2 ]'

FP1=$(ssh-keygen -lf "$T/phone/.ssh/id_ed25519.pub" | awk '{print $2}')
rm "$T/phone/.ssh/id_ed25519.pub"
out=$(run 0); rc=$?
check "13 missing .pub rebuilt, same key" '[ $rc -eq 0 ] && [ "$(ssh-keygen -lf "$T/phone/.ssh/id_ed25519.pub" | awk "{print \$2}")" = "$FP1" ]'

out=$(run 1)
check "9 failed key login reported" '[[ "$out" == *"key login: FAILED"* ]]'

rm -rf "$T/phone/.ssh"
out=$(run 0 no); rc=$?
check "10 answer not yes: stops, keeps backup" '[ $rc -eq 1 ] && [ -e "$T/phone/.ssh/id_backup" ]'

out=$(env -i PATH=/usr/bin:/bin sh "$S" 2>&1); rc=$?
check "11 no args: usage, rc 2" '[ $rc -eq 2 ] && [[ "$out" == *"HOW TO RUN"* ]]'
out=$(env -i PATH=/usr/bin:/bin sh "$S" justahost 2>&1); rc=$?
check "12 missing user@: usage, rc 2" '[ $rc -eq 2 ] && [[ "$out" == *"HOW TO RUN"* ]]'

echo "---"; echo "passed $pass, failed $fail"
rm -rf "$T"
[ $fail -eq 0 ]
