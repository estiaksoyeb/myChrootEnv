---
name: termux-device
description: "Phone bridge (Ubuntu chroot under Termux on the user's Android phone). Use when the user mentions a phone file (screenshot, photo, /storage/emulated/0/..., /sdcard/...), says 'latest screenshot'/'look at my screenshot', wants text copied to the clipboard ('clip it'), wants the clipboard read, or wants a phone notification ('ping me', 'notify me when done'). Covers adb pull, clip, clipg, notifications."
---

# termux-device

- You run in an Ubuntu chroot inside Termux, on the phone. Android storage is not readable here; use adb.
- `adb` is always connected. Fallback path: `/opt/android-sdk-custom/android-sdk/platform-tools/adb`.
- `/sdcard/` and `/data/media/0/` = `/storage/emulated/0/`.

## Pull a file

```bash
mkdir -p /tmp/opencode
adb pull "/storage/emulated/0/Pictures/Screenshots/Screenshot_20261202-140052.png" /tmp/opencode/
```

Then read `/tmp/opencode/<file>` (images work). Don't `cat` binaries.

Latest screenshot:

```bash
mkdir -p /tmp/opencode
latest=""; dir=""
for d in /storage/emulated/0/Pictures/Screenshots /storage/emulated/0/DCIM/Screenshots; do
  latest=$(adb shell ls -1t "$d" 2>/dev/null | tr -d '\r' | grep -m1 -Ei '\.(png|jpe?g|webp)$')
  [ -n "$latest" ] && { dir="$d"; break; }
done
if [ -n "$latest" ] && [ -n "$dir" ]; then
  adb pull "$dir/$latest" /tmp/opencode/ >/dev/null && echo "/tmp/opencode/$latest"
else echo "no screenshot found"; fi
```

Other dirs under `/storage/emulated/0/`: `DCIM/Camera/`, `Download/`, `Documents/`.

`adb shell` output has CR; strip with `| tr -d '\r'`. Paths with spaces: `adb pull ".../My Files/a.png" /tmp/opencode/`.

## Clipboard

`clip` writes stdin to the phone clipboard. (`clipg` reads the clipboard back, if ever needed.)

```bash
cat ./path/to/file.md | clip          # file (missing/empty file wipes the clipboard)
clip < ./FILE                         # file, direct (shorter, same thing)
printf '%s' 'text' | clip             # string, no trailing newline
clip <<'EOF'                          # multi-line / anything with quotes or $
line 1
line 2
EOF
```

`clip file.md` copies the *filename*, not the file. Use stdin.

## Notify

Two lines: title, then content.

```bash
printf '%s\n%s\n' 'Build done' 'All tests passed.' > /dev/tcp/127.0.0.1/28283
```

Single-quoted args, ASCII, one line each, no single quotes. Exit 0 = written to the bridge.
