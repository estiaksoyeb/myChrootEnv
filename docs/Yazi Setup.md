# Yazi Setup

[Yazi](https://github.com/sxyazi/yazi) is a fast, Rust-based terminal file manager. This guide installs it in the Ubuntu chroot on ARM64 and adapts it for a Termux terminal, which cannot render the image protocols Yazi assumes by default.

## 1. Installation (release binary)

Yazi is not packaged in Ubuntu 24.04's repos, and building it needs a full Rust toolchain. The upstream project ships aarch64 Linux builds, so use those:

```bash
# Check the latest tag first
curl -sfL https://api.github.com/repos/sxyazi/yazi/releases/latest | grep tag_name

cd /tmp
curl -sfL -o yazi.zip \
  https://github.com/sxyazi/yazi/releases/download/v26.9.1/yazi-aarch64-unknown-linux-gnu.zip
unzip -o yazi.zip

# Install both binaries (`ya` is the CLI the config calls out to)
cd yazi-aarch64-unknown-linux-gnu
install -m 755 ya yazi ~/.local/bin/

# Bash completions
install -D -m 644 completions/yazi.bash ~/.local/share/bash-completion/completions/yazi
install -D -m 644 completions/ya.bash   ~/.local/share/bash-completion/completions/ya

yazi --version
```

`~/.local/bin` is already on `PATH` in `.bashrc`.

> [!NOTE]
> Use the **gnu** build, not **musl**. The chroot has glibc 2.39. The release `.deb` would install into `/usr`, which is outside the `ubuntu/` backup, so the binaries live in `~/.local/bin` instead.

## 2. The `y` shell wrapper

Plain `yazi` blocks until you quit. The wrapper records the directory you were in when you quit and `cd`s the shell there, which is the usual reason to use a TUI file manager. It is defined in `.bashrc`:

```bash
y() {
    local tmp cwd
    tmp="$(mktemp -t yazi-cwd.XXXXXX)" || return
    yazi "$@" --cwd-file="$tmp"
    IFS= read -r -d '' cwd <"$tmp"
    [ -n "$cwd" ] && [ "$cwd" != "$PWD" ] && builtin cd -- "$cwd"
    rm -f -- "$tmp"
}
```

## 3. Termux-specific configuration

`~/.config/yazi/yazi.toml` exists because Yazi's defaults assume a graphics-capable terminal:

```toml
[preview]
image_protocol = "none"
```

- `image_protocol` defaults to `iTerm2`, which Termux does not support. Left alone, the preview pane fills with raw escape bytes. `none` keeps text and ANSI previews working (source, JSON via `jq`, PDF text via `pdftoppm`, etc.).
- If you run a terminal with graphics support, change it to `"sixel"` or `"kitty"` and optionally install `chafa` for image previews.
- Nerd-font icons are decorative only. Termux ships `ttf-dejavu`, which has no private-use glyphs, so file icons render as fallback characters.

## 4. Helper tools

Yazi detects and uses these if present. Already installed here:

| Tool | Purpose | Status |
| --- | --- | --- |
| `ffmpeg` / `ffprobe` | Video thumbnails, media info | present |
| `file` | File type detection | present |
| `rg` (ripgrep) | Content search (`S`) | present |
| `fdfind` (fd) | Fast filename search (`s`/`S`) | present |
| `jq` | JSON preview | present |
| `pdftoppm` (poppler-utils) | PDF preview | present |
| `zoxide`, `zsh`, `fzf` | Directory jumping, shell | present |

## 5. Common keys

| Key | Action |
| --- | --- |
| `hjkl` / arrows | Navigate |
| `Enter` | Open file (`nvim` for text, opens with `xdg-open` otherwise) |
| `q` | Quit — the shell `cd`s to the current directory |
| `Space` | Select file; `y` to copy, `x` to cut, `p` to paste |
| `d` | Trash selected / hovered file |
| `a` | Create file (end the name with `/` to create a directory) |
| `r` | Rename |
| `s` | Jump by filename (`fd`); `S` searches content (`rg`) |
| `.` | Toggle hidden files |
| `~` | Open the help menu |

## 6. Backup

Yazi's binaries are not backed up (see `ubuntu/README.md` rule #6). Reproduce them with section 1. What *is* backed up:

| Backup path | System path |
| --- | --- |
| `ubuntu/root/.config/yazi/yazi.toml` | `/root/.config/yazi/yazi.toml` |

The `y` wrapper lives in the backed-up `.bashrc`.
