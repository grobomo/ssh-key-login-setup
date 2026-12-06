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

Copy-paste each line (short lines on purpose: long ones break when copied on a phone).
iSH/Alpine: run `apk add curl` first.

```
R=raw.githubusercontent.com
P=grobomo/ssh-key-login-setup/v4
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
P=grobomo/ssh-key-login-setup/v4
F=enable-ssh-key-only-login.sh
curl -fsSLO https://$R/$P/$F
sha256sum $F
sh $F
```

It asks your sudo password, checks you have a key installed, then turns off password login
and root login for a **10-minute trial**. Log out, log back in with your key, and run
`sh $F confirm`. If you cannot log in, wait 10 minutes: the change undoes itself.

Shorter trial (1-60 minutes): `sh $F apply 3`. Other commands: `sh $F status`, `sh $F undo`.

## How it stays safe

- Refuses (and changes nothing) if you are root, or if your user has no key installed.
- Writes one file, `/etc/ssh/sshd_config.d/01-key-only-login.conf`. It is read first, so files
  like cloud-init's `50-cloud-init.conf` cannot override it. Then checks the settings sshd
  actually uses (`sshd -T`) and stops if anything still overrides them.
- Automatic rollback unless you confirm from a new login.
- Locked out anyway? Use your provider's web console and run `sh enable-ssh-key-only-login.sh undo`.

## Tests

- `tests/test_setup_client_ssh_keys.sh`: client script against a fake `ssh`.
- `tests/test_enable_ssh_key_only_login.sh`: server script with a real sshd. **It changes the
  machine's SSH server**: it refuses to run outside a container or CI.

Every check is also proven by breaking the script on purpose.

## License

MIT
