#!/usr/bin/env bash
# ==============================================================================
# sync.sh - Refresh the ubuntu/ backup from the live chroot
# ==============================================================================
# Run from ubuntu/. The path under this directory IS the system path:
#     ./root/.bashrc  <->  /root/.bashrc
# No path is hardcoded. Every file found here is compared with "/" + its own
# relative path, and replaced by the live copy when the two differ (README
# rule #3: refresh means replace, not merge).
#
# Usage:
#   ./sync.sh            dry run: list what differs, change nothing
#   ./sync.sh --diff     dry run plus a unified diff (backup -> live)
#   ./sync.sh --apply    copy drifted live files over their backups
#
# Exit: 0 in sync (or applied), 1 drift found in dry run, 2 usage error.
#
# Not a file mapping, skipped with a message:
#   - anything inside a .git directory (the bashmarks submodule)
#   - files with no live counterpart (README.md and friends)
# ==============================================================================
set -euo pipefail

usage() { sed -n '11,17p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

apply=0
show_diff=0
case ${1:-} in
    "")       ;;
    --apply)  apply=1 ;;
    --diff)   show_diff=1 ;;
    -h|--help) usage ;;
    *)        echo "unknown option: $1" >&2; usage ;;
esac

# The only precondition: we are in the backup root. Running from the repo root
# would derive /ubuntu/root/... for every file.
if [[ ! -f README.md || ! -d root ]]; then
    echo "error: run this from the ubuntu/ backup root" >&2
    exit 2
fi

drift=0
applied=0
skipped=0

while IFS= read -r -d '' backup; do
    rel=${backup#./}          # root/.bashrc
    live=/${rel}              # /root/.bashrc  <- the only derivation

    case $rel in
        .git|.git/*|*/.git|*/.git/*)
            echo "skipped  $rel (git metadata)" >&2
            skipped=$((skipped + 1))
            continue
            ;;
    esac

    if [[ ! -e $live ]]; then
        echo "skipped  $rel (no such file on this system: $live)" >&2
        skipped=$((skipped + 1))
        continue
    fi

    # A path that is a directory on the system cannot be backed up as a file.
    if [[ -d $live ]]; then
        echo "skipped  $rel (is a directory on this system)" >&2
        skipped=$((skipped + 1))
        continue
    fi

    cmp -s -- "$live" "$backup" && continue

    drift=$((drift + 1))
    if (( apply )); then
        mode=$(stat -c %a -- "$live")
        # git only knows 644/755; keep the executable bit, take the rest from
        # the system file so a 600 backup stays 600.
        install -m "$mode" -- "$live" "$backup"
        echo "updated  $rel (mode $mode)"
        applied=$((applied + 1))
    else
        echo "differs  $rel (live: $live)"
        if (( show_diff )); then
            # The backup is the old side, the live file is the new side.
            diff -u --label "backup/$rel" --label "$live" -- "$backup" "$live" || true
        fi
    fi
done < <(find . -type f -print0 | sort -z)

echo
if (( apply )); then
    echo "$applied file(s) refreshed, $skipped skipped."
    exit 0
else
    if (( drift )); then
        echo "$drift file(s) differ from the system, $skipped skipped. Re-run with --apply to refresh."
    else
        echo "backup is in sync, $skipped skipped."
    fi
    (( drift == 0 ))
fi
