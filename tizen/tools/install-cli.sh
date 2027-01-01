#!/usr/bin/env bash
# Immuch360 for Samsung TVs: installs the Tizen SDK command line tools, to sign the package folder into a .wgt in CI.
#
#   tizen/tools/install-cli.sh [<install folder>]      $HOME/tizen-studio by default; its data goes to <folder>-data
#
# Two public downloads of Samsung's, from download.tizen.org:
#   - the installer web-cli_Tizen_SDK_10.0_ubuntu-64.bin of 3 November 2025, the latest one. It carries everything the
#     CLI needs and installs without the network (about 3 minutes);
#   - the package certificate-generator 0.1.6 of 14 December 2026, copied over the 0.1.4 of that installer (the same
#     files, two of them changed): the "Tizen Developers CA" of 0.1.4 ended on 1 January 2027, the one of 0.1.6 ends on
#     7 December 2041 (the one of 0.1.5 was not allowed to sign certificates). Its size and SHA256 are those of
#     Samsung's package list, sdk/tizenstudio/official/pkg_list_ubuntu-64.
#
# download.tizen.org gives about 20 KB/s per connection, so aria2c fetches them in up to 16 ranges. They are kept in
# $TIZEN_CLI_CACHE ($HOME/.cache/tizen-cli; the workflow caches them under both SHA256) and checked after every download
# and every restore: a file that does not match is fetched again, never used. Nothing of the SDK goes into an artifact:
# Samsung's TV SDK licence forbids passing it on, and the CLI needs neither the TV extension nor an account.
set -euo pipefail

SOURCE=https://download.tizen.org/sdk
INSTALLER=web-cli_Tizen_SDK_10.0_ubuntu-64.bin
INSTALLER_URL="$SOURCE/Installer/tizen-sdk_10.0/$INSTALLER"
INSTALLER_SIZE=401290863
INSTALLER_SHA256=65d2a569cbf0351dca4b94254f2c642d49195ac4964e08a76b4eaabc9ce4bed0
GENERATOR=certificate-generator_0.1.6_ubuntu-64.zip
GENERATOR_URL="$SOURCE/tizenstudio/official/binary/$GENERATOR"
GENERATOR_SIZE=4318525
GENERATOR_SHA256=f7daac0c05abe9551b184ad9089f4de6eb92abd246a2d40dafa3e836d7f1fa44

DEST=${1:-$HOME/tizen-studio}
CACHE=${TIZEN_CLI_CACHE:-$HOME/.cache/tizen-cli}

say() { echo "[install-cli] $*"; }

# One pinned file into the cache: <name> <url> <size> <sha256>
checked() {
	[ -f "$CACHE/$1" ] && [ "$(stat -c %s "$CACHE/$1")" = "$3" ] && echo "$4  $CACHE/$1" | sha256sum --check --status
}
fetch() {
	if checked "$@"; then
		say "$1 from the cache, size and SHA256 checked"
		return 0
	fi
	mkdir -p "$CACHE"
	if ! command -v aria2c > /dev/null; then
		say 'aria2c is missing: installing the aria2 package'
		sudo apt-get install -y --no-install-recommends aria2 > /dev/null
	fi
	say "downloading $2 in up to 16 ranges"
	aria2c --max-connection-per-server=16 --split=16 --min-split-size=1M --max-tries=10 --retry-wait=5 \
		--connect-timeout=30 --timeout=60 --summary-interval=60 --console-log-level=warn --file-allocation=none \
		--allow-overwrite=true --checksum="sha-256=$4" --dir "$CACHE" --out "$1" "$2"
	if ! checked "$@"; then
		say "FAILED: $1 does not have the expected size and SHA256"
		exit 1
	fi
	say "$1 downloaded, size and SHA256 checked"
}

if [ -x "$DEST/tools/ide/bin/tizen" ]; then
	say "already installed in $DEST"
else
	fetch "$INSTALLER" "$INSTALLER_URL" "$INSTALLER_SIZE" "$INSTALLER_SHA256"
	chmod +x "$CACHE/$INSTALLER"
	LOG="$CACHE/install.log"
	say "installing into $DEST"
	if ! "$CACHE/$INSTALLER" --accept-license "$DEST" > "$LOG" 2>&1 || [ ! -x "$DEST/tools/ide/bin/tizen" ]; then
		tail -n 30 "$LOG"
		say 'FAILED: the installer did not install the tizen command'
		exit 1
	fi
	say "installed: $("$DEST/tools/ide/bin/tizen" version 2> /dev/null | tr '\n' ' ')"
fi

# The package holds data/tools/certificate-generator; the mark says it is in place
MARK="$DEST/tools/certificate-generator/.immuch360-sha256"
if [ "$(cat "$MARK" 2> /dev/null)" != "$GENERATOR_SHA256" ]; then
	fetch "$GENERATOR" "$GENERATOR_URL" "$GENERATOR_SIZE" "$GENERATOR_SHA256"
	UNPACKED="$DEST/.immuch360-certificate-generator"
	unzip -q -o "$CACHE/$GENERATOR" 'data/tools/certificate-generator/*' -d "$UNPACKED"
	cp -a "$UNPACKED/data/tools/certificate-generator/." "$DEST/tools/certificate-generator/"
	echo "$GENERATOR_SHA256" > "$MARK"
	say "$GENERATOR over the one of the installer"
fi
