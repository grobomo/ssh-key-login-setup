# ish-ssh-keys

Set up SSH key login from an iPhone using [iSH](https://ish.app) (Alpine Linux), with a
backup key kept in your password manager. One script, step-by-step instructions on screen,
sized for a phone (38 characters wide).

## Use

In iSH (replace `V1HASH` with the checksum given to you, and USER@SERVER with yours):

```
apk add curl
curl -fsSLO https://raw.githubusercontent.com/grobomo/ish-ssh-keys/v1/ish-keys.sh
sha256sum ish-keys.sh
less ish-keys.sh
sh ish-keys.sh USER@SERVER
```

Check that the `sha256sum` output matches the published checksum before running.
Read the script with `less` (press `q` to quit): never run a script you have not read.

## What it does

1. Makes your phone key (`~/.ssh/id_ed25519`), with a passphrase.
2. Makes a backup key, shows its private half for you to save in your password manager,
   then deletes it from the phone.
3. Installs both public keys on the server (asks the server password once).
4. Tests a key-only login and prints a short result (fingerprints only, no secrets).

Safe to re-run. After key login works, turn off password login on the server.

## Tests

`tests/test_ish_keys.sh` runs the script against a fake `ssh` (needs bash and ssh-keygen).

## License

MIT
