# Xfce Desktop in the Ubuntu Sandbox via Termux:X11

> How the Ubuntu sandbox gets a graphical desktop on a phone that has no display
> of its own, using Termux:X11 as the X server — **without** putting the sandbox
> in unrestricted (`-b`) mode.
> Every fact below was checked live on 2026-11-21/22.

---

## 1. Why this is not the documented method

The `ubuntu-sandbox` docs say to run `termux-x11 :0 -ac`, then inside a `-b`
(unrestricted) sandbox:

```bash
mount --bind /host_root/data/data/com.termux/files/usr/tmp/.X11-unix /tmp/.X11-unix
export DISPLAY=:0
```

That works, but it requires `-b`, which maps the real `/sdcard` and `/host_root`
into the sandbox. On this phone the sandbox stays in **safe mode**, so that bind
mount is not available.

Two alternatives were tried. Only the second one works:

| Approach | Result |
| :-- | :-- |
| Unix socket, short name `DISPLAY=:0` | `unable to open display ":0"` |
| Unix socket, full path `DISPLAY=/data/data/com.termux/files/usr/tmp/.X11-unix/X0` | `unable to open display` (clients reject non-`:N` names) |
| **TCP, `DISPLAY=192.168.0.102:0`** | **works** |

## 2. Why the Unix socket fails

`/proc/net/unix` on this device shows the X server's socket under Termux's own
prefix, not under `/tmp`:

```
@/data/data/com.termux/files/usr/tmp/.X11-unix/X0
 /data/data/com.termux/files/usr/tmp/.X11-unix/X0
```

Inside the sandbox `/tmp/.X11-unix/` is empty and
`/data/data/com.termux/files/usr/tmp` does not exist — the sandbox rootfs has
its own `/tmp`, and Termux's private directory is not part of it. X clients only
accept `/tmp/.X11-unix/X<n>`, so `:0` has nothing to connect to.

Sharing the socket directory therefore requires either `-b` or a manual
`mount --bind` of a path the safe sandbox cannot see. TCP needs neither.

## 3. Why TCP is reachable

The sandbox shares the phone's network namespace. `ip -4 addr` inside the
sandbox shows the phone's own Wi-Fi address (`192.168.0.102`), so an X server
listening on TCP is reachable at that address from inside the sandbox.

Note the loopback caveat:

- `127.0.0.1:6000` is **not** reachable from the sandbox (connection refused) —
  loopback is per-namespace here.
- The LAN address **is** reachable, because it is the same interface.

## 4. Procedure

**Termux host** — start the X server with TCP enabled:

```bash
termux-x11 :0 -ac -listen tcp &
```

`-ac` disables X authentication; required because the sandbox has no
`~/.Xauthority` matching the host's cookie.

**Sandbox** (normal `ubuntu-sandbox enter`, no `-b`):

```bash
export DISPLAY=192.168.0.102:0
xdpyinfo | head -3        # must print "name of display" and dimensions
dbus-run-session -- xfce4-session &
```

**Then** open the Termux:X11 app to see the desktop. On first run Xfce asks
"Use default config?" — accept it.

If `DISPLAY` points at the phone's own Wi-Fi address, get it from
`hostname -I` **inside the sandbox** (or `ip -4 addr`). It changes when the phone
joins a different network.

## 5. Facts checked

| Claim | Evidence |
| :-- | :-- |
| Xfce 4.18 installed in sandbox | `xfce4` meta-package, `/usr/share/xsessions/xfce.desktop` |
| Nothing running before this | no `xfce4-session`/`xfwm4` procs; `DISPLAY` unset |
| `dbus-x11` present | `dbus-run-session` exists; `xfce4-session` starts under it |
| Server listens on all of `192.168.0.102:0` | `xdpyinfo` → `720x1488 pixels` |
| termux-x11 needs `-listen tcp` | default start has no TCP listener (port 6000 closed) |

## 6. Known snags

- **`server already running` on restart.** Starting a second `termux-x11 :0`
  while the first still lives prints a wall of `_XSERVTransSocketINETCreateListener`
  / `Xserver ... still allocated` text. Harmless. Kill the old one first:
  `pkill -f termux-x11`, wait a second, then start.
- **`Fatal server error: Cannot establish any listening sockets`.** Same cause —
  an existing server owns `:0`. One server per display number.
- **`-h` is not a help flag.** `termux-x11 -h` prints the full Xorg option list
  and then exits with `Unrecognized option: -h`. Use `-help` instead. The output
  includes `-listen string` and `-nolisten string`, which is how the TCP option
  is discoverable.
- **Closing the Termux session stops the desktop.** The X server is a child of
  that shell; run it in the background and keep the session (or tmux) alive.
- **Rendering is CPU-only** (`llvmpipe`) — fine for editors and terminals, slow
  for anything GPU-heavy. The app also renders at the phone's native
  `720x1488`.
- **Everything runs as root.** The Xfce session is the sandbox's root user, so
  GUI apps inherit root. Acceptable in a throwaway sandbox, not for daily use.
- **Clipboard bridges are unrelated.** The existing 28282/28283/28284 socat
  bridges are plain TCP on loopback and keep working; X11 clipboard integration
  is separate and is not provided by this setup.

## 7. Quick reference

```bash
# Termux
termux-x11 :0 -ac -listen tcp &

# sandbox
export DISPLAY=192.168.0.102:0
dbus-run-session -- xfce4-session &
```

## 8. Optional: letting `startlinux` start the X server

The launcher is **not** changed by this document. It is idle by default — no
X server is started unless you ask for one. If you want Xfce often enough that
typing `termux-x11 :0 -ac -listen tcp &` every boot is annoying, add one block
to the **live** file on the phone.

Live file: `~/.local/bin/startlinux` (Termux host).
The copy in this repo, `termux/home/.local/bin/startlinux`, is a **mirror
backup** — edit it only as part of a deliberate refresh from the live file, never
as the place you make the change.

### The block

Insert it after the notification bridge and before the final
`ssh -p 2222 root@localhost` line. It follows the same idempotent pattern as the
other bridges:

```bash
# Start Termux:X11 with TCP enabled so the safe-mode sandbox can reach it.
# The sandbox cannot see Termux's private /tmp/.X11-unix, and its loopback is
# per-namespace, so the server must listen on the phone's LAN address.
# Inside Ubuntu: export DISPLAY=$(hostname -I | awk '{print $1}'):0
# See docs/X11 Desktop Setup.md
if ! pgrep -f "termux-x11 :0" >/dev/null; then
    if command -v termux-x11 >/dev/null 2>&1; then
        echo "Starting Termux:X11 on :0 (TCP only)..."
        termux-x11 :0 -ac -listen tcp >/dev/null 2>&1 &
    else
        echo "termux-x11 not installed; skipping X server (pkg install x11-repo termux-x11-nightly)"
    fi
fi
```

### Why each part is there

| Part | Reason |
| :-- | :-- |
| `pgrep -f "termux-x11 :0"` | Refuses to start a second server; a duplicate prints the `server already running` noise and dies. |
| `command -v termux-x11` | Termux:X11 lives in `x11-repo`. Without this, a fresh phone would get a silent failure. |
| `-ac` | No X cookie exists inside the sandbox, so access control must be off. |
| `-listen tcp` | The only transport that survives the safe-mode boundary. Without it port 6000 stays closed. |
| `>/dev/null 2>&1 &` | Xorg writes a lot on start; the launcher's output should stay readable. |
| LAN address, not `127.0.0.1` | Loopback is per-namespace; the sandbox cannot see Termux's `127.0.0.1`. |

### Then inside the sandbox

`startlinux` ends in an SSH session, so the sandbox shell does not inherit the
variable. Put this in the sandbox's `~/.bashrc` so it is always right:

```bash
# GUI: Termux:X11 over TCP (see ~/Projects/myChrootEnv/docs/X11 Desktop Setup.md)
if [ -z "$DISPLAY" ] && pgrep -f "sshd: root" >/dev/null; then
    export DISPLAY="$(hostname -I | awk '{print $1}'):0"
fi
```

Deriving the address instead of hardcoding `192.168.0.102` survives network
changes. Start the desktop with `dbus-run-session -- xfce4-session &`, then open
the Termux:X11 app.

### If you later refresh the backup

Per `termux/README.md`, a refresh replaces the file wholesale (`cp -p` live →
backup). The Xfce block will be carried over automatically, because it exists in
the live file. Do not hand-merge.
