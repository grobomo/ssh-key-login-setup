# ssh-key-login-setup

Switch a Linux server from SSH **password** login to **key-only** login, safely, from any
device, including a phone. Two scripts, plain step-by-step instructions on screen, all text
fits a 38-character phone screen.

| Step | Script | Runs on |
|---|---|---|
| 1 | `setup-client-ssh-keys.sh` | your device (iPhone/iSH, Android/Termux, Linux, macOS) |
| 2 | `enable-ssh-key-only-login.sh` | the server |

Tested on every change (see Actions): client on Alpine, Debian, Fedora, AlmaLinux, macOS;
server on Alpine, Debian, Fedora, AlmaLinux (containers) and Ubuntu (systemd VM), with a
real SSH server and real logins.

## Before you start

- You can log in to the server with a **password**, as a normal user with **sudo**.
- You have a password manager.

## Step 1: on your device

USER below: the account name in this repo's web address.

Copy-paste each line (short lines on purpose: long ones break when copied on a phone).
iSH/Alpine: run `apk add curl` first.

```
R=raw.githubusercontent.com
P=USER/ssh-key-login-setup/v7
F=setup-client-ssh-keys.sh
curl -fsSLO https://$R/$P/$F
sha256sum $F
```

Compare the checksum with the release notes (macOS: `shasum -a 256 $F`). Read the script
(`less $F`, `q` quits), then run it with your server:

```
sh $F USER@SERVER
```

It makes your device key and a backup key (saved to your password manager, then deleted
from the device), installs both on the server, and tests key login.

## Step 2: on the server

Log in to the server, then:

```
R=raw.githubusercontent.com
P=USER/ssh-key-login-setup/v7
F=enable-ssh-key-only-login.sh
curl -fsSLO https://$R/$P/$F
sha256sum $F
sh $F
```

It asks your sudo password, checks you have a key installed, then turns off password login
and root login for a **3-minute trial**. Log out and log back in with your key before the
trial ends: that login keeps the change. If you cannot log in, wait until the trial ends:
the change undoes itself and your password works again.

The trial reads the login log (systemd journal, or `/var/log/auth.log`, `secure`, `messages`).
With no readable log it asks you to run `sh $F confirm` instead.

Other trial length (1-60 minutes): `sh $F apply 10`. Other commands: `sh $F status`,
`sh $F confirm` (end the trial early), `sh $F undo`.

## Step 3 (optional): harden other SSH settings

After step 2 works:

```
sh $F harden
```

Same 3-minute trial (log in again with your key to keep it), separate file
`/etc/ssh/sshd_config.d/02-hardening.conf`, separate timer, so it never touches step 2's file.

| Setting | Value | Why |
|---|---|---|
| ClientAliveInterval / CountMax | 60 / 3 | drop dead links after ~3 min |
| MaxAuthTries | 3 | fewer guesses per connection |
| LoginGraceTime | 30 | 30 s to log in |
| GSSAPIAuthentication | no | Kerberos login unused |
| X11Forwarding | no | no remote GUI windows |
| AllowAgentForwarding | no | a hacked server cannot use your keys |

Connection drops when idle? See [docs/keep-ssh-connections-alive.md](docs/keep-ssh-connections-alive.md).
Using `ssh -A` (agent forwarding)? Then do not run this, or undo it.
A setting your sshd does not know (e.g. GSSAPI on Alpine) is skipped, not checked.
Other commands: `sh $F harden-status`, `harden-confirm`, `harden-undo`, `harden 10`.

## How it stays safe

- Refuses (and changes nothing) if you are root, or if your user has no key installed.
- Writes one file, `/etc/ssh/sshd_config.d/01-key-only-login.conf`. It is read first, so files
  like cloud-init's `50-cloud-init.conf` cannot override it. Then checks the settings sshd
  actually uses (`sshd -T`) and stops if anything still overrides them.
- Automatic rollback unless a new key login by you is logged during the trial. In the
  journal, only entries written by sshd itself count (other programs cannot fake them).
- `sshd -t` must accept the new file, else it is removed before any reload.
- Locked out anyway? Use your provider's web console and run `sh enable-ssh-key-only-login.sh undo`.

## Design notes

- Each script is self-contained (no shared library), so it works when downloaded alone.
  The small display helpers (`box`, `say`, `fail`) are repeated on purpose.
- All screen text fits 38 characters; commands to copy are short complete lines.

## Tests

- `tests/test_setup_client_ssh_keys.sh`: client script against a fake `ssh`.
- `tests/test_enable_ssh_key_only_login.sh`: server script with a real sshd. **It changes the
  machine's SSH server**: it refuses to run outside a container or CI. CI runs it on
  AlmaLinux (no login log: confirm path) and Alpine (syslog: key-login path, no GSSAPI).

Every check is also proven by breaking the script on purpose.

## License

MIT
