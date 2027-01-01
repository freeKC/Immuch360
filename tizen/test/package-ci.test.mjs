// The signature of the .wgt in CI: the end dates of its certificates (tizen/tools/cert-dates.mjs), and
// tizen/tools/package-ci.sh on a stand in of the Tizen SDK with certificates made here by openssl. The moment of each
// check is given (--now, PACKAGE_CI_NOW), counted from the dates of those certificates: no test reads the clock.
//
//   node --test tizen/test/*.test.mjs

import {after, before, describe, test} from 'node:test';
import assert from 'node:assert/strict';
import {execFileSync, spawnSync} from 'node:child_process';
import {chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {dirname, join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {WARN_DAYS, certificatesOf, datesReport, stateOf} from '../tools/cert-dates.mjs';
import {zipEntries} from '../tools/check-wgt.mjs';

const TIZEN = join(dirname(fileURLToPath(import.meta.url)), '..');
const TOOLS = join(TIZEN, 'tools');
const DAY = 86400000;
const scratch = mkdtempSync(join(tmpdir(), 'immuch360-tizen-sign-'));
after(() => rmSync(scratch, {recursive: true, force: true}));

const openssl = (...args) => execFileSync('openssl', args, {stdio: ['ignore', 'pipe', 'pipe']});

/** A CA of [name] good for [days], as name.cer and name.key in [dir] */
function authority(dir, file, name, days) {
	mkdirSync(dir, {recursive: true});
	openssl('req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', join(dir, `${file}.key`), '-out', join(dir, `${file}.cer`), '-days', String(days), '-subj', `/O=Stand in/CN=${name}`);
	return join(dir, `${file}.cer`);
}
const endOf = (file) => certificatesOf(readFileSync(file, 'utf8'))[0].end;

// tizen: the author certificate it makes ends on 1 January 2027 whatever the CA (the real one fails since), the profile
// goes into profiles.xml without passwords, and package asks the author password on its terminal
const FAKE_TIZEN = `#!/usr/bin/env bash
set -eu
DATA="$(dirname "$0")/../../../../data"
case "$1 \${2:-}" in
	'certificate -a') echo 'Failed to create author certificate'; exit 1 ;;
	'security-profiles remove') ;;
	'security-profiles add')
		mkdir -p "$DATA/profile"
		echo '<profiles><profile name="immuch360-ci"><profileitem distributor="0" key="a" password=""/><profileitem distributor="1" key="d" password=""/></profile></profiles>' > "$DATA/profile/profiles.xml" ;;
	'package -t')
		printf 'Author password: '
		read -r typed
		grep -q "distributor=\\"0\\" key=\\"a\\" password=\\"$typed\\"" "$DATA/profile/profiles.xml" || { echo 'Invalid password'; exit 1; }
		grep -q 'distributor="1" key="d" password="tizenpkcs12passfordsigner"' "$DATA/profile/profiles.xml"
		python3 - "$7" "\${@: -1}" << 'PY'
import os, sys, zipfile
with zipfile.ZipFile(os.path.join(sys.argv[1], 'Immuch360.wgt'), 'w') as wgt:
    for name in os.listdir(sys.argv[2]):
        wgt.write(os.path.join(sys.argv[2], name), name)
    for name in ('author-signature.xml', 'signature1.xml'):
        wgt.writestr(name, '<Signature/>')
PY
		;;
	*) echo "tizen $*: not expected"; exit 2 ;;
esac
`;

// tz cert: an author certificate under the CA of certificate-generator, good for AUTHOR_DAYS from today
const FAKE_TZ = `#!/usr/bin/env bash
set -eu
SDK="$(cd "$(dirname "$0")/../.." && pwd)"
CA="$SDK/tools/certificate-generator/certificates/developer/tizen-developer-ca"
AUTHOR="$SDK/../data/keystore/author"
[ "$1" = cert ] || exit 2
shift
while getopts p:C:n:f: option; do case $option in p) password=$OPTARG ;; n) name=$OPTARG ;; f) file=$OPTARG ;; C) ;; *) exit 2 ;; esac; done
mkdir -p "$AUTHOR"
T="$SDK/../scratch"
mkdir -p "$T"
openssl req -newkey rsa:2048 -nodes -keyout "$T/key" -out "$T/csr" -subj "/CN=$name" 2> /dev/null
openssl x509 -req -in "$T/csr" -CA "$CA.cer" -CAkey "$CA.key" -set_serial 7 -days AUTHOR_DAYS -out "$T/cer" 2> /dev/null
openssl pkcs12 -export -inkey "$T/key" -in "$T/cer" -certfile "$CA.cer" -passout "pass:$password" -out "$AUTHOR/$file.p12"
echo "certificate created with $password"
`;

/** A stand in of the installed SDK: the days each certificate lasts */
function fakeSdk(name, {developerCa = 5000, distributor = 2000, distributorCa = 2001, author = 3650} = {}) {
	const root = join(scratch, name);
	const sdk = join(root, 'sdk');
	const put = (path, content) => {
		mkdirSync(dirname(join(root, path)), {recursive: true});
		writeFileSync(join(root, path), content);
		if (content.startsWith('#!')) chmodSync(join(root, path), 0o755);
	};
	put('sdk/sdk.info', `TIZEN_SDK_DATA_PATH=${join(root, 'data')}\n`);
	put('sdk/tools/ide/bin/tizen', FAKE_TIZEN);
	put('sdk/tools/tizen-core/tz', FAKE_TZ.replace('AUTHOR_DAYS', String(author)));
	put('folder/config.xml', '<widget/>');
	const certificates = join(sdk, 'tools/certificate-generator/certificates');
	return {
		sdk,
		folder: join(root, 'folder'),
		out: join(root, 'out'),
		keystore: join(root, 'data/keystore/author'),
		developerCa: authority(join(certificates, 'developer'), 'tizen-developer-ca', 'Tizen Developers CA', developerCa),
		distributor: authority(join(certificates, 'distributor'), 'tizen-distributor-signer-new', 'Public Signer', distributor),
		distributorCa: authority(join(certificates, 'distributor'), 'tizen-distributor-ca-new', 'Public CA', distributorCa),
	};
}

function packageCi({folder, out, sdk}, now) {
	mkdirSync(out, {recursive: true});
	const env = {...process.env, PACKAGE_CI_NOW: new Date(now).toISOString(), GITHUB_ACTIONS: 'true'};
	const {status, stdout, stderr} = spawnSync('bash', [join(TOOLS, 'package-ci.sh'), folder, out, sdk], {env, encoding: 'utf8'});
	return {status, text: stdout + stderr, made: readdirSync(out)};
}

describe('cert-dates', () => {
	const certificate = (end) => ({name: 'A CA', end: new Date(end), endText: 'that day'});
	const end = Date.UTC(2041, 11, 7);

	test('ended at its end date, ending within the warning days before it, valid until then', () => {
		assert.equal(WARN_DAYS, 90);
		assert.equal(stateOf(certificate(end), new Date(end - 90 * DAY - 1000)), 'valid');
		assert.equal(stateOf(certificate(end), new Date(end - 90 * DAY)), 'ending');
		assert.equal(stateOf(certificate(end), new Date(end - 1000)), 'ending');
		assert.equal(stateOf(certificate(end), new Date(end)), 'ended');
		assert.equal(stateOf(certificate(end), new Date(end + DAY)), 'ended');
	});

	test('every certificate of a file, with its name and date; the first to end is named', () => {
		const dir = join(scratch, 'pem');
		const long = authority(dir, 'long', 'Long CA', 900);
		const short = authority(dir, 'short', 'Short signer', 300);
		const pem = readFileSync(long, 'utf8') + readFileSync(short, 'utf8');
		assert.deepEqual(certificatesOf(pem).map(({name}) => name), ['Long CA', 'Short signer']);
		assert.throws(() => certificatesOf('no certificate here'), /no certificate/);
		const at = (days) => datesReport([['both', pem]], new Date(endOf(short).getTime() - days * DAY));
		assert.equal(at(200).ended, false);
		assert.deepEqual(at(200).warnings, []);
		assert.match(at(200).lines.join('\n'), /both: "Long CA" ends on .*\n.*both: "Short signer" ends on .*\n.*the first to end is "Short signer"/);
		assert.equal(at(89).warnings.length, 1);
		assert.match(at(89).warnings[0], /"Short signer" ends on/);
		assert.equal(at(89).ended, false);
		assert.equal(at(0).ended, true);
		assert.match(at(0).lines.join('\n'), /FAILED: both: the certificate "Short signer" ended on/);
	});
});

describe('package-ci.sh', () => {
	let valid;
	before(() => {
		valid = fakeSdk('valid');
	});

	test('all valid: signed, every date said, no warning, no password printed, the author certificate not kept', () => {
		const {status, text, made} = packageCi(valid, endOf(valid.distributor).getTime() - 1000 * DAY);
		assert.equal(status, 0, text);
		assert.deepEqual(made, ['Immuch360.wgt']);
		const entries = zipEntries(readFileSync(join(valid.out, 'Immuch360.wgt')));
		assert.ok(entries['author-signature.xml'] && entries['signature1.xml']);
		for (const name of ['Tizen Developers CA', 'Public Signer', 'Public CA', 'Immuch360 CI']) assert.match(text, new RegExp(`"${name}" ends on `));
		assert.doesNotMatch(text, /WARNING|::warning|FAILED/);
		const password = /::add-mask::([0-9a-f]+)/.exec(text)[1];
		assert.equal(text.split(password).length, 2, 'the password is given to the mask only');
		assert.equal(existsSync(join(valid.keystore, 'immuch360-ci.p12')), false);
	});

	test('one ending within 90 days: signed, with a warning that names it and its date', () => {
		const {status, text, made} = packageCi(valid, endOf(valid.distributor).getTime() - 60 * DAY);
		assert.equal(status, 0, text);
		assert.deepEqual(made, ['Immuch360.wgt']);
		assert.match(text, /WARNING: the distributor certificate of the SDK: the certificate "Public Signer" ends on/);
		assert.match(text, /::warning title=Tizen signing certificate::.*"Public Signer" ends on/);
		assert.doesNotMatch(text, /WARNING: .*Tizen Developers CA/);
	});

	test('one ended: no package, the certificate and its date named, and what to do', () => {
		const ended = fakeSdk('ended', {developerCa: 100});
		const {status, text, made} = packageCi(ended, endOf(ended.developerCa).getTime());
		assert.equal(status, 1);
		assert.deepEqual(made, []);
		assert.match(text, /FAILED: the Tizen Developers CA of the SDK: the certificate "Tizen Developers CA" ended on/);
		assert.match(text, /certificate-generator/);
		assert.match(text, /check-wgt\.mjs --unsigned/);
	});

	test('the author certificate made by the SDK is held to the same dates', () => {
		const short = fakeSdk('short-author', {author: 1});
		const {status, text, made} = packageCi(short, endOf(short.distributor).getTime() - 1000 * DAY);
		assert.equal(status, 1);
		assert.deepEqual(made, []);
		assert.match(text, /FAILED: the author certificate made here and its CA: the certificate "Immuch360 CI" ended on/);
	});
});

describe('install-cli.sh', () => {
	const script = readFileSync(join(TOOLS, 'install-cli.sh'), 'utf8');
	const pin = (name) => new RegExp(`^${name}=(\\S+)$`, 'm').exec(script)?.[1];

	test('each download from the official host over https, pinned by size and SHA256', () => {
		for (const name of ['INSTALLER', 'GENERATOR']) {
			assert.match(pin(name) ?? '', /^[\w.-]+$/, name);
			assert.match(pin(`${name}_SIZE`) ?? '', /^\d+$/, name);
			assert.match(pin(`${name}_SHA256`) ?? '', /^[0-9a-f]{64}$/, name);
		}
		for (const name of ['INSTALLER', 'GENERATOR']) {
			assert.ok(pin(`${name}_URL`)?.startsWith('"$SOURCE/') && pin(`${name}_URL`).endsWith(`/$${name}"`), name);
		}
		assert.deepEqual(script.match(/https?:\/\/[^\s"]+/g), ['https://download.tizen.org/sdk']);
	});

	test('the workflow caches these very files, under a key with both SHA256', () => {
		const workflow = readFileSync(join(TIZEN, '..', '.github', 'workflows', 'immuch360-tizen.yml'), 'utf8');
		const keys = workflow.match(/^ +key: tizen-cli-\S+$/gm);
		assert.equal(keys.length, 2);
		for (const key of keys) assert.equal(key.trim(), `key: tizen-cli-${pin('INSTALLER_SHA256')}-${pin('GENERATOR_SHA256')}`);
		for (const name of ['INSTALLER', 'GENERATOR']) assert.equal(workflow.split(`~/.cache/tizen-cli/${pin(name)}\n`).length, 3, name);
	});
});
