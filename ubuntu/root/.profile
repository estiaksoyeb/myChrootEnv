# ~/.profile: executed by Bourne-compatible login shells.

if [ "$BASH" ]; then
  if [ -f ~/.bashrc ]; then
    . ~/.bashrc
  fi
fi

mesg n 2> /dev/null || true



# Added by Antigravity CLI installer
export PATH="/root/.local/bin:$PATH"
. "$HOME/.cargo/env"
