#!/usr/bin/env bash
# Immuch360 for Samsung TVs: signs the package folder into a .wgt with the official Tizen tools, in CI.
#
#   tizen/tools/package-ci.sh <package folder> <output folder> [<tizen-studio folder>]
#
# Every install on a Samsung TV, and on Samsung's TV emulator, needs a Samsung certificate made with the tester's
# Samsung account for the DUID of his TV. A CI build cannot make that: the tester re-signs the .wgt (Apps2Samsung does
# it by itself; with Tizen Studio, tizen package -t wgt -s <his profile> -- <the .wgt>). What CI does is have the
# official packager accept and sign the folder. For this run only it makes a Tizen author certificate with a random
# password (made here, never kept, never printed) and a security profile with it and the SDK's public distributor
# certificate (tizen-distributor-signer-new.p12; its password tizenpkcs12passfordsigner is published with the SDK;
# without it the CLI takes one that expired in 2012).
#
# The author certificate comes from "tz cert" of the SDK, good for ten years from the day it is made, under the
# "Tizen Developers CA" of certificate-generator. Not from "tizen certificate": the certificates of that command ended on
# 1 January 2027 too, and since that day it fails ("Failed to create author certificate"), with the CA of 0.1.6 as well.
#
# tizen/tools/cert-dates.mjs reads the end of every certificate of the signature before and after the author
# certificate is made: it warns 90 days before an end, and the step fails, with the date and what to do, once one has
# passed. With certificate-generator 0.1.6 the first end is the distributor certificate, on 24 October 2032 (its CA the
# day after, the Tizen Developers CA on 7 December 2041). PACKAGE_CI_NOW gives another moment to check for, for
# tizen/test/package-ci.test.mjs.
#
# The CLI keeps passwords in a keyring, which a runner has not: the passwords go into profiles.xml before the run, and
# the author password prompt of tizen package is answered through a pseudo terminal. The certificate and the profile
# are removed at the end.
set -euo pipefail

TOOLS=$(dirname "$(readlink -f "$0")")
FOLDER=$(readlink -f "$1")
OUT=$(readlink -f "$2")
SDK=$(readlink -f "${3:-$HOME/tizen-studio}")
TIZEN="$SDK/tools/ide/bin/tizen"
TZ_TOOL="$SDK/tools/tizen-core/tz"
DATA=$(sed -n 's/^TIZEN_SDK_DATA_PATH=//p' "$SDK/sdk.info")
DATA=${DATA:-$SDK-data}
PROFILE=immuch360-ci
AUTHOR="$DATA/keystore/author/$PROFILE.p12"
DISTRIBUTOR="$SDK/tools/certificate-generator/certificates/distributor"

say() { echo "[package-ci] $*"; }

for tool in "$TIZEN" "$TZ_TOOL"; do
	[ -x "$tool" ] || { say "FAILED: no $tool (tizen/tools/install-cli.sh)"; exit 1; }
done
[ -f "$FOLDER/config.xml" ] || { say "FAILED: $FOLDER has no config.xml (tizen/tools/build-wgt.mjs)"; exit 1; }
mkdir -p "$OUT"

TIZEN_AUTHOR_PASSWORD=$(openssl rand -hex 24)
TIZEN_DIST_PASSWORD=tizenpkcs12passfordsigner
export TIZEN_AUTHOR_PASSWORD TIZEN_DIST_PASSWORD PROFILE
if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::add-mask::$TIZEN_AUTHOR_PASSWORD"; fi

SCRATCH=
forget() {
	"$TIZEN" security-profiles remove -n "$PROFILE" > /dev/null 2>&1 || true
	rm -f "$AUTHOR"
	if [ -n "$SCRATCH" ]; then rm -rf "$SCRATCH"; fi
}
trap forget EXIT
forget
SCRATCH=$(mktemp -d)

# The end dates of the certificates of PEM files, <what it is>=<file> each; stops the step when one has passed
check_ends() {
	local status=0
	node "$TOOLS/cert-dates.mjs" ${PACKAGE_CI_NOW:+--now "$PACKAGE_CI_NOW"} "$@" || status=$?
	[ "$status" = 0 ] && return 0
	[ "$status" = 1 ] || exit 1
	say 'The CI signature cannot be made with these certificates any more. Look for a newer certificate-generator in'
	say 'https://download.tizen.org/sdk/tizenstudio/official/pkg_list_ubuntu-64 and move the pins of'
	say 'tizen/tools/install-cli.sh to it, or have the job zip the package folder unsigned (check-wgt.mjs --unsigned): the'
	say 'tester re-signs the .wgt with his own Samsung certificate in either case.'
	exit 1
}

say 'the end dates of the certificates of the signature'
check_ends "the Tizen Developers CA of the SDK=$SDK/tools/certificate-generator/certificates/developer/tizen-developer-ca.cer" \
	"the distributor certificate of the SDK=$DISTRIBUTOR/tizen-distributor-signer-new.cer" \
	"the CA of the distributor certificate=$DISTRIBUTOR/tizen-distributor-ca-new.cer"

say 'a throwaway author certificate and its profile'
if ! "$TZ_TOOL" cert -p "$TIZEN_AUTHOR_PASSWORD" -C FR -n "Immuch360 CI" -f "$PROFILE" > "$SCRATCH/tz.log" 2>&1 || [ ! -f "$AUTHOR" ]; then
	sed "s/$TIZEN_AUTHOR_PASSWORD/<masked>/g" "$SCRATCH/tz.log"
	say "FAILED: tz cert made no author certificate in $AUTHOR"
	exit 1
fi
# OpenSSL 3 reads the older ciphers of a .p12 with its legacy provider only
openssl pkcs12 -in "$AUTHOR" -nokeys -passin env:TIZEN_AUTHOR_PASSWORD -out "$SCRATCH/author.pem" 2> /dev/null ||
	openssl pkcs12 -legacy -in "$AUTHOR" -nokeys -passin env:TIZEN_AUTHOR_PASSWORD -out "$SCRATCH/author.pem"
check_ends "the author certificate made here and its CA=$SCRATCH/author.pem"
"$TIZEN" security-profiles add -n "$PROFILE" -a "$AUTHOR" -p "$TIZEN_AUTHOR_PASSWORD" \
	-d "$DISTRIBUTOR/tizen-distributor-signer-new.p12" -dc "$DISTRIBUTOR/tizen-distributor-ca-new.cer" \
	-dp "$TIZEN_DIST_PASSWORD" -f > /dev/null

# The passwords of this profile into profiles.xml, read from the environment
PROFILES="$DATA/profile/profiles.xml" python3 - << 'PY'
import os, re
path = os.environ['PROFILES']
text = open(path, encoding='utf-8').read()
start = text.index('<profile name="%s">' % os.environ['PROFILE'])
end = text.index('</profile>', start)
block = text[start:end]
block = re.sub(r'(distributor="0" key="[^"]*" password=")[^"]*"', lambda m: m.group(1) + os.environ['TIZEN_AUTHOR_PASSWORD'] + '"', block)
block = re.sub(r'(distributor="1" key="[^"]*" password=")[^"]*"', lambda m: m.group(1) + os.environ['TIZEN_DIST_PASSWORD'] + '"', block)
open(path, 'w', encoding='utf-8').write(text[:start] + block + text[end:])
os.chmod(path, 0o600)
PY

rm -f "$FOLDER/author-signature.xml" "$FOLDER/signature1.xml" "$FOLDER"/*.wgt "$OUT"/*.wgt
say "tizen package -t wgt -s $PROFILE"
# tizen package asks the author password on its terminal (and may offer to keep it): answered here
python3 - "$TIZEN" package -t wgt -s "$PROFILE" -o "$OUT" -- "$FOLDER" << 'PY'
import os, pty, select, signal, sys, time
password = os.environ['TIZEN_AUTHOR_PASSWORD']
LIMIT = 900
pid, fd = pty.fork()
if pid == 0:
    os.execv(sys.argv[1], sys.argv[1:])
seen, pending, deadline, late = b'', b'', time.time() + LIMIT, False
while True:
    if time.time() >= deadline:
        late = True
        break
    ready, _, _ = select.select([fd], [], [], 1)
    if not ready:
        continue
    try:
        chunk = os.read(fd, 4096)
    except OSError:
        break
    if not chunk:
        break
    seen += chunk
    pending += chunk
    tail = pending.decode('utf-8', 'replace').lower().rstrip()
    if 'password' in tail and tail.endswith(':'):
        os.write(fd, (password + '\n').encode())
        pending = b''
    elif tail.endswith('?') or '(y/n)' in tail or '(y)' in tail:
        os.write(fd, b'N\n')
        pending = b''
if late:
    # A prompt nobody answers: the packager is stopped now rather than at the job's timeout
    os.kill(pid, signal.SIGKILL)
_, status = os.waitpid(pid, 0)
text = seen.decode('utf-8', 'replace').replace('\r', '').replace(password, '<masked>')
for line in text.splitlines():
    if line.strip() and 'password' not in line.lower():
        print('  ' + line)
if late:
    print('[package-ci] FAILED: tizen package did not finish in %d s (a question it asked is above)' % LIMIT)
    sys.exit(1)
sys.exit(os.waitstatus_to_exitcode(status) if hasattr(os, 'waitstatus_to_exitcode') else 1)
PY

shopt -s nullglob
made=("$OUT"/*.wgt)
if [ "${#made[@]}" -ne 1 ]; then
	say "FAILED: ${#made[@]} .wgt files in $OUT"
	exit 1
fi
say "signed: ${made[0]}"
