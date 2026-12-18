#!/usr/bin/env bash
# The interoperability test of two pins of VORQALUX, run at every move of the pin (lot VQ-BUMP): each pin's
# send_states example writes the states of the same files, and each pin's receive_states example rebuilds the states
# of both pins; every one of the four crossings must give the file back, SHA-256 equal. A new pin whose receiver drops
# what the old pin sends (an Immuch360 of last month showing a file to this one), or whose states the old receiver
# cannot read (this Immuch360 showing a file to one of last month), fails here before it reaches a build.
#
#   vorqalux_interop.sh <old ref> <new ref> <work folder>
#
# A ref is a tag, a branch or a commit of https://github.com/freeKC/VORQALUX.git, fetched without credentials and
# shallow into <work folder>/src (never the submodule, which stays as it is). The examples are built in release with
# Immuch360's Rust pin (native/crates/native_core_ffi/rust-toolchain.toml), each pin in its own target folder under
# <work folder>. The work folder must be empty or absent; nothing is deleted at the end: it holds the clone, the two
# target folders (some GB each), the files, the states and the stores, for a look after a failure.
set -euo pipefail

if [ $# -ne 3 ]; then
  echo "usage: $0 <old ref> <new ref> <empty work folder>" >&2
  exit 2
fi
old_ref=$1
new_ref=$2
work=$3
here=$(cd "$(dirname "$0")" && pwd)
toolchain_file="$here/../../../../native/crates/native_core_ffi/rust-toolchain.toml"
channel=$(sed -n 's/^channel = "\([^"]*\)".*/\1/p' "$toolchain_file")
[ -n "$channel" ] || { echo "no channel in $toolchain_file" >&2; exit 2; }
if [ -e "$work" ] && [ -n "$(ls -A "$work")" ]; then
  echo "$work is not empty" >&2
  exit 2
fi
mkdir -p "$work"
work=$(cd "$work" && pwd)

echo "== sources: $old_ref and $new_ref (toolchain $channel)"
git -c init.defaultBranch=main init -q "$work/src"
git -C "$work/src" remote add origin https://github.com/freeKC/VORQALUX.git
for side in old new; do
  ref=$old_ref
  [ "$side" = new ] && ref=$new_ref
  git -C "$work/src" -c core.autocrlf=false fetch -q --depth 1 origin "$ref"
  git -C "$work/src" -c core.autocrlf=false worktree add -q --detach "$work/$side" FETCH_HEAD
  echo "$side: $ref = $(git -C "$work/$side" rev-parse HEAD) $(git -C "$work/$side" log -1 --format=%s)"
done

for side in old new; do
  echo "== examples of $side"
  (cd "$work/$side" && CARGO_TARGET_DIR="$work/target-$side" CARGO_PROFILE_RELEASE_DEBUG=false \
    rustup run "$channel" cargo build --locked --release -q \
    -p vorqalux-tx --example send_states -p vorqalux-rx --example receive_states)
done

mkdir -p "$work/files"
head -c 20480 /dev/urandom > "$work/files/f20k.bin"
head -c 1048576 /dev/urandom > "$work/files/f1m.bin"

failed=0
for file in f20k.bin f1m.bin; do
  expected=$(sha256sum "$work/files/$file" | cut -d' ' -f1)
  for sender in old new; do
    "$work/target-$sender/release/examples/send_states" "$work/files/$file" "$work/states-$sender-$file" >/dev/null
  done
  for sender in old new; do
    for receiver in old new; do
      store="$work/rx-$sender-to-$receiver-$file"
      if "$work/target-$receiver/release/examples/receive_states" "$work/states-$sender-$file" "$store" >/dev/null 2>&1; then
        got=$(find "$store" -path '*/final/*' -type f -exec sha256sum {} + | cut -d' ' -f1)
      else
        got=none
      fi
      if [ "$got" = "$expected" ]; then
        echo "$file: states of $sender rebuilt by the receiver of $receiver, SHA-256 equal"
      else
        echo "$file: states of $sender NOT rebuilt by the receiver of $receiver ($got)"
        failed=1
      fi
    done
  done
done
echo "left in $work: the clone, target-old, target-new, files, states-*, rx-*"
exit $failed
