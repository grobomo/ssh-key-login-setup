# client-ssh-key-setup

Set up SSH **key** login from your device to a server, plus a **backup key** kept in your
password manager, with plain step-by-step instructions on screen. Built for phones (all
text fits 38 characters), works on any device with a shell.

Tested on every change (see Actions): Alpine (as in iSH on iPhone), Debian/Ubuntu,
Fedora, AlmaLinux, macOS. Also meant for Termux (Android); not yet tested there.

## Before you start

- You can already log in to the server with a **password** (the script uses it once).
- You have a password manager.

## Steps

1. Get the script (iSH and Alpine: run `apk add curl` first):

   ```
   curl -fsSLO https://raw.githubusercontent.com/grobomo/client-ssh-key-setup/v2/setup-client-ssh-keys.sh
   ```

2. Check it was not tampered with. Compare with the checksum published in the release
   notes or given to you (`shasum -a 256` on macOS):

   ```
   sha256sum setup-client-ssh-keys.sh
   ```

3. Read it before running it (`q` quits):

   ```
   less setup-client-ssh-keys.sh
   ```

4. Run it, with your own user and server:

   ```
   sh setup-client-ssh-keys.sh USER@SERVER
   ```

   It tells you what to type at every prompt, and ends with 5 lines to send to whoever
   manages the server.

5. After key login works, turn off password login on the server.

## What it does

1. Makes your device key (`~/.ssh/id_ed25519`) with a passphrase, if you have none.
2. Makes a backup key, shows its private half for your password manager, then deletes it
   from the device. If you lose the device, the backup key still gets you in.
3. Installs both public keys on the server (asks the server password once).
4. Tests a key-only login and prints fingerprints (no secrets).

Safe to run again: existing keys are kept, and keys are never added twice.

## Tests

`tests/test_setup_client_ssh_keys.sh` runs the script against a fake `ssh` (needs bash and
ssh-keygen). Every check is also proven by breaking the script on purpose.

## License

MIT
