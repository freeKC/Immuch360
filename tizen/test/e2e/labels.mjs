#!/usr/bin/env node
// The end to end check that no text of the app's own interface is cut or off the screen, in each language asked for
// and at each screen size, on the pages a TV user goes through (fit.mjs says what is checked).
//
//   node tizen/test/e2e/labels.mjs --chrome <binary> [--label cft] [--wgt tizen/build/wgt] [--out tizen/build/labels/cft]
//                                  [--store] [--locales en,fr,de,ja,ca,el] [--sizes 1920x1080,1280x720]
//                                  [--shots welcome,photos,network-shares | all]
//
// The package folder is loaded as run.mjs loads it (browser.mjs), against the fake Immich server (server.mjs) and the
// fake plex.tv and Plex Media Server (webos/test/fakes/fake-plex.cjs). It signs in once in English (to Immich, then to
// Plex with the code of plex.tv/link) and keeps what the app stored; then, for each size and language, it starts the
// app again with the language chosen as on the About page (localStorage immuch360_language) and goes through:
// * from a TV with nothing stored: the Welcome page, its privacy policy layer, the sign in form, and the app used
//   without a server (Network shares, About);
// * signed in to Immich: Photos with the side menu, Albums, Places, Search, Network shares (the Plex page with its
//   settings), the form of a Plex server by its address, About, the accounts;
// * signed in to Plex too: the Plex page with its server, the server's libraries (one with a long name with no space,
//   which must stay within its tile), a film library, a film page.
// 1280 x 720 is the size of LG's package for Full HD TVs (webos/tools/package-ipk.mjs): the same code, Enact's hd
// screen type. The Welcome page, its privacy layer, the sign in form and the accounts do not scroll: there a text past
// the top or the bottom of the screen fails too. Each page gets a JPEG in --out when it fails, and those --shots names
// ("all" for every page); results.json lists every page and its problems; the exit code is 1 when a page has one or
// could not be reached.

import {mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {dirname, join, resolve} from 'node:path';
import {fileURLToPath, pathToFileURL} from 'node:url';
import {setTimeout as sleep} from 'node:timers/promises';
import {DevTools, KEY, launch, pageTools, preparePage} from './browser.mjs';
import {fitCheck, messagesFor, tileCheck} from './fit.mjs';
import {E2E_EMAIL, E2E_PASSWORD, startFakeImmich} from './server.mjs';
import fakePlex from '../../../webos/test/fakes/fake-plex.cjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const TIZEN = resolve(HERE, '..', '..');
const ROOT = resolve(TIZEN, '..');

const args = process.argv.slice(2);
const option = (name, fallback = null) => (args.indexOf(name) >= 0 ? args[args.indexOf(name) + 1] : fallback);
const CHROME = option('--chrome');
const LABEL = option('--label', 'chromium');
const WGT = resolve(option('--wgt', join(TIZEN, 'build', 'wgt')));
const OUT = resolve(option('--out', join(TIZEN, 'build', 'labels', LABEL)));
const STORE = args.indexOf('--store') >= 0;
const LOCALES = option('--locales', 'en,fr,de,ja,ca,el').split(',').filter(Boolean);
const SIZES = option('--sizes', '1920x1080,1280x720')
	.split(',')
	.filter(Boolean)
	.map((size) => {
		const [width, height] = size.split('x').map(Number);
		return {width, height, name: size};
	});
const SHOTS = option('--shots', '').split(',').filter(Boolean);
if (!CHROME) {
	console.error('[labels] usage: labels.mjs --chrome <binary> [--label cft] [--wgt <folder>] [--out <folder>] [--store] [--locales en,fr] [--sizes 1920x1080] [--shots all]');
	process.exit(2);
}

mkdirSync(OUT, {recursive: true});
const log = (line) => console.log(`[labels ${LABEL}] ${line}`);
const results = [];
const english = JSON.parse(readFileSync(join(ROOT, 'i18n', 'en.json'), 'utf8'));
const LANGUAGE_KEY = 'immuch360_language';
// A library of the fake Plex named as users name folders, one long word with no space: on the server's page its tile
// must keep it inside, not draw it over the next tile (tileCheck)
const LONG_NAME = 'Photos_2019_Vacances_Bretagne_Famille_Juillet';

async function main() {
	const {page} = preparePage(WGT, STORE);
	for (const locale of LOCALES) if (locale !== 'en') messagesFor(WGT, english, locale);
	const profile = mkdtempSync(join(tmpdir(), 'immuch360-labels-profile-'));
	const fake = await startFakeImmich();
	const plex = await fakePlex.startFakePlex({films: 60, linkAfter: 2, sectionTitles: {2: LONG_NAME}});
	const browser = await launch(CHROME, profile);
	log(`${browser.version}, ${STORE ? 'the Samsung store package' : 'the package'}, locales ${LOCALES.join(' ')}, sizes ${SIZES.map((s) => s.name).join(' ')}`);
	const devtools = new DevTools(browser.socketUrl);
	try {
		await devtools.open();
		const exceptions = [];
		devtools.on((message) => {
			if (message.method === 'Runtime.exceptionThrown') {
				const details = message.params.exceptionDetails;
				exceptions.push((details.exception && details.exception.description) || details.text);
			}
		});
		await devtools.send('Page.enable');
		await devtools.send('Security.setIgnoreCertificateErrors', {ignore: true}).catch(() => {});
		await devtools.send('Runtime.enable');
		await devtools.send('Page.addScriptToEvaluateOnNewDocument', {source: `window.__e2eVersion = '0.0.0';\nwindow.__immuch360PlexTv = ${JSON.stringify({plexTv: plex.url, clients: plex.url})};\nwindow.__immuch360Wikimedia = ${JSON.stringify(plex.url)};\n${readFileSync(join(HERE, 'fake-tizen.js'), 'utf8')}`});
		const {evaluate, waitFor, key, click, leafByText, centreOf, shot, typeInto} = pageTools(devtools, OUT);
		const url = pathToFileURL(join(page, 'index.html')).href;

		// The app started again with this storage (all of it replaced) and this language
		const start = async (storage, locale, size) => {
			await devtools.send('Emulation.setDeviceMetricsOverride', {width: size.width, height: size.height, deviceScaleFactor: 1, mobile: false});
			await devtools.send('Page.navigate', {url: 'about:blank'});
			await sleep(200);
			await devtools.send('Page.navigate', {url});
			await waitFor(`document.readyState !== 'loading' && location.protocol === 'file:'`, 'the page', 20000);
			const set = await evaluate(`(function (storage, locale) {
				localStorage.clear();
				for (var k in storage) localStorage.setItem(k, storage[k]);
				if (locale !== 'en') localStorage.setItem(${JSON.stringify(LANGUAGE_KEY)}, locale);
				return true;
			})(${JSON.stringify(storage)}, ${JSON.stringify(locale)})`);
			if (!set) throw new Error('the storage was not set');
			await devtools.send('Page.reload', {ignoreCache: false});
			await sleep(300);
			await waitFor(`!!document.querySelector('#root > *')`, 'the app', 30000);
		};
		const storageNow = () => evaluate(`(function () { var out = {}; for (var i = 0; i < localStorage.length; i++) { var k = localStorage.key(i); out[k] = localStorage.getItem(k); } return out; })()`);
		const settle = async (ms = 900) => {
			// Webfonts and the layout of the page: the check reads the boxes once they stand still
			await evaluate(`document.fonts && document.fonts.ready ? document.fonts.ready.then(function () { return true; }) : true`).catch(() => true);
			await sleep(ms);
		};
		const rail = (view) => centreOf(`#navigation-rail [data-view="${view}"]`);

		let messages = null;
		let where = null;
		const check = async (name, options = {}) => {
			await settle();
			const problems = await evaluate(fitCheck(messages, options));
			if (options.tiles) problems.push(...(await evaluate(tileCheck(options.tiles, options.expected))));
			const shotName = `${where.size.name}-${where.locale}-${name}`;
			if (problems.length || SHOTS.indexOf('all') >= 0 || SHOTS.indexOf(name) >= 0) await shot(problems.length ? `fail-${shotName}` : shotName, null, {format: 'jpeg', quality: 85});
			results.push({page: name, locale: where.locale, size: where.size.name, ok: problems.length === 0, problems});
			log(`${problems.length ? 'FAIL' : 'ok  '} ${where.size.name} ${where.locale} ${name}${problems.length ? `: ${problems.map((p) => `"${p.text}" ${p.why}`).join('; ')}` : ''}`);
		};
		const visit = async (name, run) => {
			try {
				await run();
			} catch (error) {
				results.push({page: name, locale: where.locale, size: where.size.name, ok: false, problems: [], error: String(error.message ?? error)});
				log(`FAIL ${where.size.name} ${where.locale} ${name}: not reached, ${error.message ?? error}`);
				await shot(`fail-${where.size.name}-${where.locale}-${name}-not-reached`, null, {format: 'jpeg', quality: 85}).catch(() => {});
			}
		};

		// Signed in once, in English: what the app keeps, signed in to Immich, then to Plex too
		await start({}, 'en', SIZES[0]);
		await waitFor(`!!document.querySelector('[data-without-server]')`, 'the welcome page', 60000);
		await key(KEY.enter);
		await typeInto(0, fake.url, 'server');
		await typeInto(1, E2E_EMAIL, 'email');
		await typeInto(2, E2E_PASSWORD, 'password');
		await click(await waitFor(leafByText('Connect'), 'the Connect button'));
		await waitFor(`document.querySelectorAll('[data-asset-id]').length > 0`, 'the timeline after Connect', 60000);
		const immich = await storageNow();
		await click(await waitFor(rail('sources'), 'Network shares on the side menu'));
		await click(await waitFor(centreOf('[data-plex-key="signin"]'), 'Sign in with Plex', 20000));
		await waitFor(`!!document.querySelector('[data-plex-key^="section:"]')`, 'the libraries once the code is linked', 30000);
		const withPlex = await storageNow();
		if (!/"kind":"plex"/.test(withPlex.immuch360_sources ?? '')) throw new Error('the Plex server was not kept');

		for (const size of SIZES) {
			for (const locale of LOCALES) {
				where = {size, locale};
				messages = messagesFor(WGT, english, locale);
				const welcome = () => waitFor(`!!document.querySelector('[data-without-server]')`, 'the welcome page', 30000);

				await visit('welcome', async () => {
					await start({}, locale, size);
					await welcome();
					await check('welcome', {vertical: true});
					await click(await waitFor(centreOf('[data-privacy-button]'), 'the privacy policy button'));
					await waitFor(`!!document.querySelector('[data-privacy-url]')`, 'the privacy policy layer', 10000);
					await check('privacy-policy', {vertical: true});
				});
				await visit('sign-in', async () => {
					await start({}, locale, size);
					await welcome();
					// OK on the focused Add account
					await key(KEY.enter);
					await waitFor(`document.querySelectorAll('[role="button"][aria-label$="Input field"]').length >= 3`, 'the sign in form', 10000);
					await check('sign-in', {vertical: true});
				});
				await visit('without-a-server', async () => {
					await start({}, locale, size);
					await welcome();
					await click(await waitFor(centreOf('[data-without-server]'), 'Use without a server'));
					await waitFor(`!!document.querySelector('[data-plex-key="signin"]')`, 'Network shares without a server', 20000);
					await check('without-a-server');
					await click(await waitFor(rail('about'), 'About on the side menu'));
					await waitFor(`!document.querySelector('[data-plex-key="signin"]')`, 'the About page', 10000);
					await check('without-a-server-about');
				});
				await visit('photos', async () => {
					await start(immich, locale, size);
					await waitFor(`(function () {
						var images = document.querySelectorAll('[data-asset-id] img');
						var loaded = 0;
						for (var i = 0; i < images.length; i++) if (images[i].complete && images[i].naturalWidth > 0) loaded++;
						return images.length > 0 && loaded >= Math.min(4, images.length);
					})()`, 'the timeline', 60000);
					await check('photos');
					for (const view of ['albums', 'places', 'search']) {
						await click(await waitFor(rail(view), `${view} on the side menu`));
						await sleep(1200);
						await check(view);
					}
					await click(await waitFor(rail('sources'), 'Network shares on the side menu'));
					await waitFor(`!!document.querySelector('[data-plex-key="signin"]')`, 'the Plex page', 20000);
					await check('network-shares');
					await click(await waitFor(centreOf('[data-plex-key="address"]'), 'Add a Plex server'));
					await waitFor(`!!document.querySelector('[data-plex-screen="plex-add-server"]')`, 'the form of a Plex server', 20000);
					await check('plex-add-server');
					await key(KEY.back);
					await waitFor(`!!document.querySelector('[data-plex-key="signin"]')`, 'Back to the Plex page', 10000);
					await click(await waitFor(rail('about'), 'About on the side menu'));
					await sleep(1500);
					await check('about');
					// The account entry: the last item of the side menu
					await click(await waitFor(`(function () {
						var items = document.querySelectorAll('#navigation-rail .spottable');
						var e = items[items.length - 1];
						var r = e && e.getBoundingClientRect();
						return r && r.width ? {x: r.left + r.width / 2, y: r.top + r.height / 2} : null;
					})()`, 'the account entry'));
					await waitFor(`!!document.querySelector('[data-spotlight-id="account-overlay"]')`, 'the accounts', 10000);
					await check('accounts', {vertical: true});
				});
				await visit('plex', async () => {
					await start(withPlex, locale, size);
					await waitFor(`!!document.querySelector('[data-asset-id]')`, 'the timeline', 60000);
					await click(await waitFor(rail('sources'), 'Network shares on the side menu'));
					await waitFor(`!!document.querySelector('[data-plex-key="films"]')`, 'the Plex page with its server', 20000);
					await check('plex-servers');
					await click(await waitFor(centreOf('[data-plex-key^="server:"]'), 'the server'));
					await waitFor(`!!document.querySelector('[data-plex-key^="section:"]')`, 'the libraries of the server', 20000);
					await check('plex-server', {tiles: '[data-plex-key^="section:"]', expected: LONG_NAME});
					const movies = await waitFor(`(function () {
						var all = document.querySelectorAll('[data-plex-key^="section:"]');
						for (var i = 0; i < all.length; i++) if (all[i].textContent.indexOf('Movies') >= 0) return all[i].getAttribute('data-plex-key');
						return null;
					})()`, 'the Movies library');
					await click(await waitFor(centreOf(`[data-plex-key="${movies}"]`), 'the Movies library'));
					await waitFor(`!!document.querySelector('[data-plex-screen="plex-grid"] [data-plex-key^="item:"] img')`, 'the films', 20000);
					await check('plex-films');
					await click(await waitFor(centreOf('[data-plex-key="item:10023"]'), 'a poster'));
					await waitFor(`!!document.querySelector('[data-plex-key="play"]') && !!document.querySelector('[data-plex-wikipedia]')`, 'the film page', 20000);
					await check('plex-film');
				});
			}
		}
		if (exceptions.length) results.push({page: 'no uncaught exception in the page', ok: false, problems: [], error: exceptions.slice(0, 5).join(' | ')});
		return browser.version;
	} finally {
		// Also when a page could not be set up: no engine nor stand in left running
		devtools.close();
		browser.child.kill('SIGKILL');
		await fake.close();
		await plex.close();
		rmSync(page, {recursive: true, force: true});
		rmSync(profile, {recursive: true, force: true});
	}
}

let engine = '?';
try {
	engine = await main();
} catch (error) {
	results.push({page: 'start', ok: false, problems: [], error: String(error.message ?? error)});
	log(`FAIL start: ${error.message ?? error}`);
}
const failed = results.filter((result) => !result.ok);
writeFileSync(join(OUT, 'results.json'), JSON.stringify({label: LABEL, engine, locales: LOCALES, sizes: SIZES.map((s) => s.name), results}, null, 1) + '\n');
log(`${results.length - failed.length} of ${results.length} pages fit; ${failed.length ? `${failed.length} do not (results.json in ${OUT})` : `results.json in ${OUT}`}`);
process.exit(failed.length ? 1 : 0);
