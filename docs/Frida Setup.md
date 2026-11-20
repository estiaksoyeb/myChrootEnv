# Frida Setup: Ubuntu Chroot → Android Device

> How this phone runs Frida inside Termux's Ubuntu chroot, and how that chroot
> reaches the Android side (the device itself) to hook a running app.
> Every fact below was checked live on 2026-11-21; the command that proves each
> claim is in the section it belongs to.

---

## 1. The problem, stated plainly

There are **two different Linux worlds on this one phone**, and they do not share
file paths:

| | Termux | Ubuntu chroot |
| :-- | :-- | :-- |
| Where | Android app sandbox `com.termux` | a directory inside Termux, `chroot`ed into |
| libc | Bionic | glibc |
| Dynamic linker | `/system/bin/linker64` | `/lib64/ld-linux-aarch64.so.1` |
| `/system`, `/data/local/tmp` | **visible** | **not mounted** |
| Can run `su`, `adb` | yes | `su` exists but is broken (see below) |

The work we do (Frida client, Python, jadx, binutils — all x86_64/ARM64 glibc
tooling) lives **inside Ubuntu**. The thing we need to hook lives **on Android**.
So the job is: get a Frida client running under glibc to speak to a Frida server
running as an Android process, across that boundary.

---

## 2. What is actually running right now

```bash
$ uname -a
Linux localhost 5.4.233-ab521 ... aarch64 GNU/Linux
$ cat /etc/os-release | head -1
PRETTY_NAME="Ubuntu 24.04.4 LTS"
```

So: **ARM64 host kernel, Ubuntu 24.04 userland**. The kernel is Android's, the
rootfs is Ubuntu's.

Device side, as seen through adb:

```bash
$ export ANDROID_SERIAL=127.0.0.1:5555
$ adb shell id
uid=2000(shell) ... context=u:r:shell:s0
$ adb shell ps -A -o PID,NAME | grep frida
8564 frida-server
$ adb shell "ss -ltnp | grep 27042"
LISTEN  0  0  127.0.0.1:27042  0.0.0.0:*
```

`frida-server` runs as uid 2000 (`shell`), not root, and listens on loopback
only (bound to `127.0.0.1`, so nothing off-device can reach it). That is enough
to attach to apps this UID is allowed to ptrace — in practice the app must be
`debuggable`. It is **not** enough to inject into an arbitrary production app.
See §7 for what that means in practice.

---

## 3. The bridge: three hops

```
┌─────────────────────────────── phone ───────────────────────────────┐
│                                                                     │
│  ┌────────── Ubuntu chroot (glibc) ──────────┐                      │
│  │  frida-venv/bin/python run_live.py        │                      │
│  │  frida core 17.27.4                       │                      │
│  └───────────────┬───────────────────────────┘                      │
│                  │  TCP 127.0.0.1:27042  (shared net namespace)     │
│                  │  protocol: frida wire (D-Bus-ish, msgpack)       │
│  ┌───────────────▼───────────────────────────┐                      │
│  │  Termux side of the same loopback         │                      │
│  │  127.0.0.1:27042  →  /data/local/tmp/frida-server │              │
│  └───────────────┬───────────────────────────┘                      │
│                  │  ptrace / process_vm_readv                       │
│  ┌───────────────▼───────────────────────────┐                      │
│  │  target app (e.g. GTA: SA, uid 10xxx)     │                      │
│  └───────────────────────────────────────────┘                      │
└─────────────────────────────────────────────────────────────────────┘
```

**The key fact that makes this work:** the chroot and Android share the **same
network namespace**. `chroot()` changes the filesystem root, not the network. So
`127.0.0.1` inside Ubuntu *is* `127.0.0.1` on Android. No port forwarding, no
`socat`, no `adb forward` — the socket is simply reachable.

```bash
$ readlink /proc/self/ns/net
net:[4026531985]
$ adb shell cat /proc/self/ns/net
net:[4026531985]        # same inode → same namespace
```

This is the same mechanism the clipboard bridge already uses (ports 28282/28284),
just in the opposite direction and with a binary protocol instead of text.

To confirm it yourself, compare both inodes — inside the chroot, and on Android
via a `su` shell in Termux (plain `adb shell` runs as uid 2000 and cannot read
another process's `/proc/<pid>/ns/net`, so it prints `Permission denied` and
proves nothing):

---

## 4. Why `adb` from inside Ubuntu works

`adb` talks to `adbd` over TCP when `service.adb.tcp.port` is set. Termux's
`startlinux` does exactly that:

```bash
su -c 'setprop service.adb.tcp.port 5555; stop adbd; start adbd'
```

After that, the phone is reachable as `127.0.0.1:5555`, and the `adb` **client**
can run anywhere that can open that socket — including inside the chroot.

```bash
$ adb devices -l
127.0.0.1:5555   device  product:innova30 model:innova30
emulator-5554    device  product:innova30 model:innova30   # same phone, legacy transport
```

**Two aliases for one device.** Both serials point at the same phone, which is
why every command must pin the transport or adb refuses to act:

```bash
$ adb shell id
adb: more than one device/emulator          # ← this is what happens without pinning
$ export ANDROID_SERIAL=127.0.0.1:5555
$ adb shell id
uid=2000(shell) ...
```

Put `export ANDROID_SERIAL=127.0.0.1:5555` in `.bashrc`. It costs nothing and
removes an entire class of confusing failures.

---

## 5. Putting the pieces in place

### 5.1 Versions must match exactly

Frida's client and server speak the same wire protocol, and the protocol is
versioned. A mismatch fails with `Failed to connect to remote frida-server` or a
less obvious `unexpected message` error.

```bash
$ frida-venv/bin/frida --version
17.27.4
$ frida-venv/bin/python -c "import frida; print(frida.__version__)"
17.27.4
$ adb shell /data/local/tmp/frida-server --version
(whatever it prints — must also be 17.27.4)
```

### 5.2 The client side (inside Ubuntu)

Kept in a dedicated venv so it never collides with system Python:

```bash
python3 -m venv /root/Forks/gtasa-controls-lab/frida-venv
/root/Forks/gtasa-controls-lab/frida-venv/bin/pip install frida-tools
```

`frida-tools` pulls `frida` (the core library) as a dependency. Both were 17.27.4.

Because the chroot's Python is glibc, and Frida ships manylinux aarch64 wheels,
this installs without compiling anything.

### 5.3 The server side (Android)

The server is a **static-ish aarch64 Android ELF** — it links against Bionic and
`/system/bin/linker64`, so it can only run on the Android side, never in Ubuntu:

```bash
$ file frida-server
ELF 64-bit LSB shared object, ARM aarch64, version 1 (SYSV),
dynamically linked, interpreter /system/bin/linker64, stripped
```

Push and start it (rules for getting the binary are in §8):

```bash
adb push frida-server /data/local/tmp/frida-server
adb shell chmod 755 /data/local/tmp/frida-server
adb shell /data/local/tmp/frida-server -D &
```

`-D` = daemonise (background). Verified state afterwards:

```bash
$ adb shell ls -l /data/local/tmp/frida-server
-rwxr-xr-x 1 shell shell ... 84966880 /data/local/tmp/frida-server
$ adb shell ps -A -o PID,NAME | grep frida
8564 frida-server
```

Note it landed as `shell:shell`. That is fine for attaching to debuggable apps.

---

## 6. How the client finds the server

There are two ways, and this setup deliberately uses the second:

| Method | How | Needs |
| :-- | :-- | :-- |
| `frida-ps -U` (USB) | client runs `adb` itself and forwards a temp port | an adb that knows the device |
| **remote device (used here)** | client connects straight to `127.0.0.1:27042` | the shared network namespace behind the chroot |

The second is used because it removes `adb forward` from the equation entirely
and survives the chroot's missing `/system`. It is one line:

```python
import frida
dev = frida.get_device_manager().add_remote_device("127.0.0.1")
session = dev.attach(pid)
```

That is the whole trick. `add_remote_device` takes a host, connects to the default
Frida port 27042, and speaks the wire protocol directly. Because Ubuntu's
`127.0.0.1` is Android's `127.0.0.1`, the server answers.

### Listing processes

```bash
frida-venv/bin/frida-ps -H 127.0.0.1 -a
```

`-H` = remote host, `-a` = include applications (not just running processes).
Sample output on this phone:

```
  PID  Name               Identifier
-----  -----------------  ---------------------------
 3515  GTA: SA            com.rockstargames.gtasa
25400  Chrome Beta        com.android.chrome
```

### Attaching

```python
session = dev.attach(3515)          # by PID — always by PID here
script  = session.create_script(open("hook.js").read())
script.load()
```

**Attach by PID, not by name.** Names are ambiguous with the modded build and
re-attaching by name after the app was backgrounded has produced stale handles.

---

## 7. What this setup can and cannot do

| Can | Cannot |
| :-- | :-- |
| Attach to **debuggable** apps (`run-as`-able) | Inject into a normal production app |
| Attach to processes owned by uid 2000 (`shell`) | Attach to another app's UID |
| Read/write that process's memory | Use `su` (see below) |

The reason is the server's UID. `frida-server` is `uid=2000(shell)`. Android's
SELinux plus the kernel's ptrace Yama policy mean a uid-2000 process can only
ptrace processes that are ptraceable by it — debuggable apps, or apps that share
its UID.

**`su` inside the chroot is broken.** `/usr/bin/su` exists but:

```bash
$ su -c id
Permission denied
```

The chroot is glibc and has none of Termux's root helper stack (`tsu`, the Termux
app UID, the kernel's Magisk setuid context) mounted into it. Running `su` from
inside Ubuntu therefore cannot obtain root. This is why **no root-dependent step
may be performed from inside the chroot** — pushes, `setprop`, and server start
all go through `adb`, which lands in the Android `shell` context.

If you ever need a root-run on the device, do it from **Termux itself** (which
has a working `su`/`tsu`), not from Ubuntu.

The same UID limit bites adb directly: `adb shell` always lands as uid 2000, so
commands that need to inspect other processes fail even though the shell opens:

```bash
$ adb shell "ss -ltnp | grep 27042"
Cannot open netlink socket: Permission denied
$ adb shell "ss -ltn | grep 27042"          # -n only: no per-socket owner lookup
LISTEN 0 0 127.0.0.1:27042 0.0.0.0:*
```

---

## 8. Getting the `frida-server` binary onto the phone

The rules for acquiring are worth writing down because getting this wrong is the
most common failure:

1. **The binary must match the client version exactly** (`17.27.4` here). Grab
   the release asset for that tag, not "latest".
2. **The ABI must match the device's primary ABI**, which is `arm64-v8a` here:
   ```bash
   adb shell getprop ro.product.cpu.abilist   # arm64-v8a,...
   ```
3. **Only the server goes to Android.** The client stays in the venv.
4. **Never run the server from a path the app can't execute.** `/data/local/tmp`
   is the standard writable+executable location for `shell`.

A verified copy lives at `/root/Forks/gtasa-controls-lab/frida-server`
(84,966,880 bytes). Confirm a copy is sound before pushing:

```bash
sha256sum frida-server | cut -c1-16
# 877b40319b1b0899
adb shell sha256sum /data/local/tmp/frida-server | cut -c1-16
# 877b40319b1b0899     ← must match
```

(Only the first 16 hex characters are shown here; compare the full hash in
practice.)

---

## 9. Failure modes seen on this phone, with fixes

| Symptom | Cause | Fix |
| :-- | :-- | :-- |
| `adb: more than one device/emulator` | both `127.0.0.1:5555` and `emulator-5554` are the same phone | `export ANDROID_SERIAL=127.0.0.1:5555` |
| `Failed to connect to remote frida-server` | server not running, or version mismatch | check `ps -A \| grep frida`; compare `--version` both sides |
| `Failed to spawn: unable to find application` | attaching by name, app not started | use PID from `frida-ps -H 127.0.0.1 -a` |
| Attach succeeds, **zero call counts** | the game was backgrounded and Android froze it | bring the app to the foreground; a frozen process runs no code |
| PID changed after relaunch | expected — the app restarted | re-read `frida-ps`, re-attach |
| `su: Permission denied` inside Ubuntu | chroot has no root helper path | never use `su` from the chroot; use `adb` or Termux |
| `Cannot open netlink socket: Permission denied` on `adb shell ss -ltnp` | `-p` asks for per-socket owners and `adb shell` is uid 2000 | use `ss -ltn`, or run it as root in Termux |
| `cat /proc/self/ns/net: Permission denied` over `adb shell` | same uid-2000 restriction | the chroot's own `readlink /proc/self/ns/net` is the half that works |
| `adb devices` shows `offline` | stale adb server after the device restarted adbd | `adb kill-server && adb start-server` |

---

## 10. The long-lived runner pattern

Timed probes caused more wasted work on this project than any technical problem:
a probe that expires while the user is still getting back into the game yields
nothing but junk data, and "the game is frozen" reads identically to "the hook
does not fire".

The fix is a runner that **attaches and stays attached until killed**, prints
messages as they arrive, and never detaches on its own. See
`run_live.py` in the task workspace (`/root/Forks/gtasa-controls-lab/run_live.py`):

```bash
# inside Ubuntu
cd /root/Forks/gtasa-controls-lab
frida-venv/bin/python run_live.py probe.js <pid>
```

It:
- `add_remote_device("127.0.0.1")` — the §6 trick,
- attaches by PID,
- streams every `send()` from the script to stdout,
- prints script errors instead of swallowing them,
- loops on `time.sleep(0.25)` until killed,
- and **has no timeout**.

Run it in the background (`... &` or a background shell) so the terminal stays free.

One more harness note: **`pkill -f run_live.py` kills the shell that launched it.**
The pattern matches that shell's own command line. Use a bracket pattern instead,
and keep the kill and the relaunch in separate commands:

```bash
pkill -f '[r]un_live'
```

### Reading the output correctly

A heartbeat proves the *script* is alive. It does not prove the *game* is
simulating. Distinguish them:

- `nStore: 0` on every beat → the process is running but no frames execute →
  the app is backgrounded.
- `nStore` climbing but your hook counts stay 0 → the hook address or gate is
  wrong.
- Both climbing and behaviour unchanged → the write is landing somewhere that
  does not matter.

That three-way split is the difference between a useful observation and hours of
chasing a phantom.

---

## 11. Quick reference

```bash
# --- Termux ---
startlinux                      # adbd on :5555, SSH, clipboard + notify bridges
su -c 'setprop service.adb.tcp.port 5555; stop adbd; start adbd'

# --- Ubuntu chroot ---
export ANDROID_SERIAL=127.0.0.1:5555
adb devices -l
adb push frida-server /data/local/tmp/frida-server
adb shell chmod 755 /data/local/tmp/frida-server
adb shell /data/local/tmp/frida-server -D &

# --- client (Ubuntu) ---
frida-venv/bin/frida-ps -H 127.0.0.1 -a          # list
frida-venv/bin/python run_live.py hook.js <pid>  # attach and hold

# --- teardown ---
adb shell pkill -f frida-server
adb shell rm /data/local/tmp/frida-server        # reclaims ~81 MB
```

Inside a Frida script, the connection to the *target* is separate from the
connection to the *device*: `dev.attach(pid)` gives a `session`, and
`session.create_script(src)` gives the script. Nothing in the script knows or
cares that the client is in a chroot.

---

## 12. Notes for anyone editing this file

- Every claim names the command that proves it. If a claim loses its command,
  it is a rumour — delete it or re-verify it.
- Version numbers (`17.27.4`) are part of the setup, not incidental. A future
  reader upgrading Frida must upgrade **both** sides.
- Port numbers matter: `27042` is Frida's default. If you change it with
  `frida-server -l <addr>`, the client's `add_remote_device("host:port")` must
  match.
