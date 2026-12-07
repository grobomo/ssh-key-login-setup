# SSH connection drops: keepalive and tmux

Idle SSH connections are often cut by home routers or phone networks, not by the server.

## Fix: client keepalive

On your own computer, in `~/.ssh/config`:

```
Host *
    ServerAliveInterval 60
```

The client sends a small message every 60 seconds, so routers do not drop the idle connection.

Server side instead (no change on each device): `sh enable-ssh-key-only-login.sh harden`
sets `ClientAliveInterval 60` (2026-12-06). The server then sends the small message, which
keeps router state alive too, and drops a dead connection after about 3 minutes.
Reference: https://man.openbsd.org/sshd_config#ClientAliveInterval

## You cannot rejoin a dropped SSH session

Its programs keep running with nowhere to send output. Two remedies:

- **Resume the Claude conversation** (from disk, as a new process):
  `claude -c` (most recent in this folder) or `claude -r` (pick one).
  Source: `claude --help`. Stop the old process first (`ps -u $USER -o pid,tty,cmd | grep claude`).
- **Use tmux from now on.** It keeps the terminal alive on the server:

```
tmux new -s main       # start, then run claude inside
tmux attach -t main    # after reconnecting
# Ctrl+b then d        # detach on purpose
```
