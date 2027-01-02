#!/usr/bin/env node
// The end to end test of Immuch360 for Samsung TVs, in a headless Chromium standing in for the TV's web engine.
//
//   node tizen/test/e2e/run.mjs --chrome <binary> [--label 69] [--wgt tizen/build/wgt] [--out tizen/build/e2e/69]
//                               [--server http://127.0.0.1:2283] [--store]
//
// It loads a copy of the package folder (tizen/tools/build-wgt.mjs) from file:// as the TV does, with the content
// security policy of config.xml as a meta tag, the stand ins of tizen and webapis (fake-tizen.js) injected before the
// page, at 1920 x 1080. Chromium runs with --allow-file-access-from-files (the app reads its locale files from the
// package) and --disable-web-security, which stands in for the access policy of config.xml that lifts CORS on a TV
// (to be confirmed on a real TV). It drives the app with the key codes of a Samsung remote through the DevTools
// protocol, with Node's own WebSocket: current Playwright does not drive Chromium 69.
//
// Without --server it starts the fake Immich server (server.mjs) and signs in with its account. With --server it
// signs in to that server with E2E_EMAIL and E2E_PASSWORD from the environment (never printed).
//
// Steps, each with a screenshot in --out: the sign in page (no Phone tab; server, email and password typed, the
// keyboard's Done key), Back with the keyboard popup open (it closes the popup, not the form), the timeline
// (ChannelDown pages down), a 360° photo (the sphere is drawn with the AI label of a panorama made on a computer,
// the arrows turn it, ChannelUp zooms), a video (it plays
// and holds the screen saver where the engine has H.264, else the "could not play" message shows), a flat photo (Up
// zooms it in, Back out) and a slideshow started from its controls (the Play/Pause key of a Samsung remote pauses and
// resumes it, the screen saver held), an upright video from the stream the server converts while it plays
// (webos/src/immuch360/video/realtime.ts; the fake server only): the setting of the About page with the function off and
// on, the picture upright on screen, jumps after the server forgot the session and while the stream loads, the button to
// the original and back, the session ended by Back, a server too slow to convert the video (a segment answers 404 and the
// session lives), and a server that refuses; the rail (Network shares, for Plex), the
// About page (Tizen lines, no policy block, no DUID), a locale file read under the policy, the remote keys asked for,
// and Back on the first screen closing the app. Before the About page, Plex in Network shares against the fake plex.tv
// and Plex Media Server of webos/test/fakes/fake-plex.cjs (HTTPS, a throwaway certificate): the sign in with the code,
// the films, a film page (its backdrop, cast, size, Show the folders and Wikipedia lead from a fake Wikimedia) and its
// player, the server stopping, a show down to an episode, Films across the servers, OK held on a poster (its menu),
// the address form and its scan, sign out. Each page it takes a picture of is checked for a text of the app cut or off
// the screen (fit.mjs, in English; labels.mjs checks the other languages and 1280 x 720), reported as a step of its
// own at the end. An uncaught exception in the page fails the run too, unless KNOWN_EXCEPTIONS names it. results.json
// lists the steps; the exit code is 1 when one failed.
//
// --store says the folder is the package for the Samsung store (tizen/tools/build-wgt.mjs --store): the run fails at
// once when the folder is not the package it was told. Where the engine plays the video (H.264), Up on the playing
// video shows "Turn the picture" in the package published on GitHub; in the store package Up opens nothing and the
// yellow key turns nothing (webos/src/platform/features.ts, videoTurnByHand).

import {mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {dirname, join, resolve} from 'node:path';
import {fileURLToPath, pathToFileURL} from 'node:url';
import {setTimeout as sleep} from 'node:timers/promises';
import {DevTools, KEY, launch, pageTools, preparePage} from './browser.mjs';
import {fitCheck, messagesFor} from './fit.mjs';
import {decodePng} from './png.mjs';
import {E2E_EMAIL, E2E_PASSWORD, UPRIGHT_VIDEO, startFakeImmich} from './server.mjs';
import fakePlex from '../../../webos/test/fakes/fake-plex.cjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const TIZEN = resolve(HERE, '..', '..');

const args = process.argv.slice(2);
const option = (name, fallback = null) => (args.indexOf(name) >= 0 ? args[args.indexOf(name) + 1] : fallback);
const CHROME = option('--chrome');
const LABEL = option('--label', 'chromium');
const WGT = resolve(option('--wgt', join(TIZEN, 'build', 'wgt')));
const OUT = resolve(option('--out', join(TIZEN, 'build', 'e2e', LABEL)));
const SERVER = option('--server');
const STORE = args.indexOf('--store') >= 0;
// The "Turn the picture" button of a playing video's top bar (webos/src/components/MediaViewer/MediaViewer.tsx)
const VIDEO_TURN = '[data-spotlight-id="media-viewer-video-turn"]';
if (!CHROME) {
	console.error('[e2e] usage: run.mjs --chrome <binary> [--label 69] [--wgt <folder>] [--out <folder>] [--server <url>]');
	process.exit(2);
}

// Uncaught exceptions of the page that do not fail the run, each with the reason (none known today)
const KNOWN_EXCEPTIONS = [];
// A viewer, a video or a slideshow is open over the timeline
// (the QR code of the Plex sign in is a canvas too, on a page Back would leave: not an overlay)
const OVERLAY_OPEN = `(function () {
	var canvas = document.querySelector('canvas');
	var sphere = !!canvas && !(canvas.closest && canvas.closest('[data-plex-screen]'));
	return sphere || !!document.querySelector('video[data-immuch360-video], [data-spotlight-id="media-viewer"], [data-spotlight-id="slideshow"]');
})()`;

mkdirSync(OUT, {recursive: true});
const results = [];
const log = (line) => console.log(`[e2e ${LABEL}] ${line}`);

async function main() {
	const {page, policy, version: appVersion} = preparePage(WGT, STORE);
	const profile = mkdtempSync(join(tmpdir(), 'immuch360-e2e-profile-'));
	const fake = SERVER ? null : await startFakeImmich();
	// The fake plex.tv and Plex Media Server (webos/test/fakes/fake-plex.cjs): made up answers, never a real server
	const plex = await fakePlex.startFakePlex({films: 60, linkAfter: 2});
	// As some people type it: the browser writes the host in lower case, and the addresses hls.js makes with it
	const server = SERVER ?? fake.url.replace('127.0.0.1', 'LocalHost');
	const email = SERVER ? process.env.E2E_EMAIL : E2E_EMAIL;
	const password = SERVER ? process.env.E2E_PASSWORD : E2E_PASSWORD;
	if (!email || !password) throw new Error('--server needs E2E_EMAIL and E2E_PASSWORD in the environment');
	const secrets = [password];

	const browser = await launch(CHROME, profile);
	log(`${browser.version}, app ${appVersion}${STORE ? ' (the Samsung store package)' : ''}, server ${SERVER ? server : 'fake Immich'}`);
	const devtools = new DevTools(browser.socketUrl);
	await devtools.open();
	const exceptions = [];
	const blocked = [];
	devtools.on((message) => {
		if (message.method === 'Runtime.exceptionThrown') {
			const details = message.params.exceptionDetails;
			exceptions.push((details.exception && details.exception.description) || details.text);
		}
		const text = message.method === 'Log.entryAdded' ? message.params.entry.text : message.method === 'Runtime.consoleAPICalled' ? message.params.args.map((arg) => arg.value ?? arg.description ?? '').join(' ') : '';
		if (/Content Security Policy|Refused to (load|connect|execute|apply)/.test(text)) blocked.push(text.slice(0, 300));
	});
	await devtools.send('Page.enable');
	// The fake Plex's throwaway certificate: headless Chromium 69 ignores --ignore-certificate-errors, the protocol's
	// switch works there (newer engines take both)
	await devtools.send('Security.setIgnoreCertificateErrors', {ignore: true}).catch(() => {});
	await devtools.send('Runtime.enable');
	await devtools.send('Log.enable');
	await devtools.send('Page.addScriptToEvaluateOnNewDocument', {source: `window.__e2eVersion = ${JSON.stringify(appVersion)};\nwindow.__immuch360PlexTv = ${JSON.stringify({plexTv: plex.url, clients: plex.url})};\nwindow.__immuch360Wikimedia = ${JSON.stringify(plex.url)};\n${readFileSync(join(HERE, 'fake-tizen.js'), 'utf8')}`});
	await devtools.send('Emulation.setDeviceMetricsOverride', {width: 1920, height: 1080, deviceScaleFactor: 1, mobile: false});

	const {evaluate, waitFor, key, click, leafByText, centreOf, hasText, shot: screenshot, typeText, fieldAt, typeInto} = pageTools(devtools, OUT);
	// Each page the run takes a picture of is checked for a text of the app cut or off the screen (fit.mjs), in English;
	// labels.mjs does the same in the other languages and at 1280 x 720
	const english = JSON.parse(readFileSync(join(TIZEN, '..', 'i18n', 'en.json'), 'utf8'));
	const messages = messagesFor(WGT, english, 'en');
	const cut = [];
	const fits = async (name) => {
		try {
			await evaluate(`document.fonts && document.fonts.ready ? document.fonts.ready.then(function () { return true; }) : true`);
			for (const problem of await evaluate(fitCheck(messages))) cut.push(`${name}: "${problem.text}" ${problem.why}`);
		} catch (error) {
			cut.push(`${name}: not checked, ${error.message}`);
		}
	};
	const shot = async (name, clip) => {
		const png = await screenshot(name, clip);
		if (name && !clip && !name.startsWith('fail-')) await fits(name);
		return png;
	};
	const pixel = async (x, y) => decodePng(await shot(null, {x, y, width: 1, height: 1})).rgba(0, 0);
	// A square of the screen as 8 x 8 cells of mean colour, and how far two such squares are (0 to 255)
	const region = async (x, y, size) => {
		const image = decodePng(await shot(null, {x: x - size / 2, y: y - size / 2, width: size, height: size}));
		const cell = size / 8;
		const cells = [];
		for (let row = 0; row < 8; row++) {
			for (let column = 0; column < 8; column++) {
				const mean = [0, 0, 0];
				for (let j = 0; j < cell; j += 2) for (let i = 0; i < cell; i += 2) image.rgba(column * cell + i, row * cell + j).slice(0, 3).forEach((value, c) => (mean[c] += value));
				cells.push(...mean.map((value) => value / ((cell / 2) * (cell / 2))));
			}
		}
		return cells;
	};
	const distance = (a, b) => a.reduce((sum, value, index) => sum + Math.abs(value - b[index]), 0) / a.length;
	const calls = () => evaluate('window.__tizenCalls');

	let signedIn = false;
	const step = async (name, run, {needsSignIn = true} = {}) => {
		const started = Date.now();
		if (needsSignIn && !signedIn) {
			results.push({step: name, ok: false, detail: 'not run: the sign in failed'});
			log(`FAIL ${name}: not run, the sign in failed`);
			return;
		}
		try {
			const detail = await run();
			results.push({step: name, ok: true, detail, ms: Date.now() - started});
			log(`ok   ${name}${detail ? `: ${JSON.stringify(detail)}` : ''}`);
		} catch (error) {
			let message = String(error.message ?? error);
			for (const secret of secrets) if (secret) message = message.split(secret).join('<hidden>');
			results.push({step: name, ok: false, detail: message, ms: Date.now() - started});
			log(`FAIL ${name}: ${message}`);
			await shot(`fail-${name.replace(/\W+/g, '-')}`).catch(() => {});
			// A viewer left open would fail the next steps too: Back closes it (never Back on the first screen)
			for (let i = 0; i < 4; i++) {
				const open = await evaluate(OVERLAY_OPEN).catch(() => false);
				if (!open) break;
				await key(KEY.back).catch(() => {});
				await sleep(600);
			}
		}
	};

	// The text of Sandstone's floating layer: the tooltip of the focused or hovered button
	const floatingText = `(function () { var l = document.getElementById('floatLayer'); return l ? l.textContent.trim() : ''; })()`;
	// The text a field of the open tab shows, or null
	const fieldText = (index) => `(function () {
		var all = document.querySelectorAll('[role="button"][aria-label$="Input field"]');
		var shown = [];
		for (var i = 0; i < all.length; i++) {
			var r = all[i].getBoundingClientRect();
			if (r.width > 0 && r.height > 0 && r.left >= 0 && r.left < window.innerWidth) shown.push(all[i].textContent.trim());
		}
		return shown.length > ${index} ? shown[${index}] : null;
	})()`;
	// Back with the keyboard popup of a field open: on a Samsung TV it closes the popup and leaves the form, with what
	// was typed; the field is then cleared with its clear button for the sign in
	const backInPopup = async () => {
		await click(await waitFor(fieldAt(0), 'the server field'));
		await waitFor(`document.activeElement && document.activeElement.tagName === 'INPUT'`, 'the keyboard of the server field', 10000);
		await typeText('x');
		await key(KEY.back);
		await waitFor(`!document.activeElement || document.activeElement.tagName !== 'INPUT'`, 'Back to close the keyboard popup', 10000);
		await sleep(400);
		const form = await evaluate(`[${hasText('API Key')}, ${fieldAt(0)} !== null]`);
		const result = {formKept: form[0] && form[1], typedKept: (await evaluate(fieldText(0))) === 'x', exits: (await calls()).exits};
		if (result.formKept && (await evaluate(fieldText(0)))) {
			await click(await waitFor(centreOf('[aria-label="Clear value"]'), 'the clear button of the server field'));
			await waitFor(`${fieldText(0)} !== 'x'`, 'the server field to be cleared', 5000);
		}
		return result;
	};
	let popupBack = null;

	await devtools.send('Page.navigate', {url: pathToFileURL(join(page, 'index.html')).href});

	await step(
		'sign in page: no Phone tab, typed sign in with the Samsung keyboard',
		async () => {
			await waitFor(hasText('Add account'), 'the welcome page', 60000);
			await shot('00-welcome');
			// OK on the focused "Add account" button
			await key(KEY.enter);
			await waitFor(hasText('API Key'), 'the sign in tabs');
			const tabs = await evaluate(`[${leafByText('Phone')} !== null, ${leafByText('Email')} !== null, ${leafByText('API Key')} !== null]`);
			if (tabs[0]) throw new Error('a Phone tab is offered');
			if (!tabs[1] || !tabs[2]) throw new Error(`the Email and API Key tabs are not both there (${tabs})`);
			// Reported as a step of its own below; the form is opened again when Back closed it
			try {
				popupBack = await backInPopup();
			} catch (error) {
				popupBack = {error: error.message};
			}
			if (!popupBack.formKept && popupBack.exits === 0 && !(await evaluate(hasText('API Key')))) {
				await click(await waitFor(leafByText('Add account'), 'the Add account button, to open the form again'));
				await waitFor(hasText('API Key'), 'the sign in tabs, again');
			}
			await typeInto(0, server, 'server');
			await typeInto(1, email, 'email');
			await typeInto(2, password, 'password');
			const shown = await evaluate(`[${hasText(server)}, ${hasText(email)}]`);
			if (!shown[0] || !shown[1]) throw new Error(`the typed values do not show (server ${shown[0]}, email ${shown[1]})`);
			await shot('01-sign-in');
			await click(await waitFor(leafByText('Connect'), 'the Connect button'));
			await waitFor(`document.querySelectorAll('[data-asset-id]').length > 0`, 'the timeline after Connect', 60000);
			signedIn = true;
			return {tabs: 'Email, API Key'};
		},
		{needsSignIn: false}
	);

	await step(
		'sign in page: Back with the keyboard popup open closes the popup, not the form, nor the app',
		async () => {
			if (!popupBack) throw new Error('not run: the sign in page did not open');
			if (popupBack.error) throw new Error(popupBack.error);
			if (popupBack.exits !== 0) throw new Error('Back in the popup closed the app');
			if (!popupBack.formKept) throw new Error('Back in the popup closed the sign in form too');
			return popupBack;
		},
		{needsSignIn: false}
	);

	await step('timeline: tiles shown, ChannelDown pages down', async () => {
		await waitFor(`(function () {
			var images = document.querySelectorAll('[data-asset-id] img');
			var loaded = 0;
			for (var i = 0; i < images.length; i++) if (images[i].complete && images[i].naturalWidth > 0) loaded++;
			return loaded >= Math.min(4, images.length) && images.length > 0;
		})()`, 'the first thumbnails', 60000);
		await sleep(800);
		await shot('02-timeline');
		const tiles = await evaluate(`document.querySelectorAll('[data-asset-id]').length`);
		// The focus goes into the grid (Right from the rail), then a channel key pages
		const inGrid = `(function () { var a = document.activeElement; return !!(a && a.closest && a.closest('[data-asset-id]')); })()`;
		if (!(await evaluate(inGrid))) await key(KEY.right);
		const topBefore = await evaluate(`document.querySelector('[data-asset-id]').getBoundingClientRect().top`);
		await key(KEY.channelDown);
		await sleep(700);
		const topAfter = await evaluate(`document.querySelector('[data-asset-id]') ? document.querySelector('[data-asset-id]').getBoundingClientRect().top : null`);
		const moved = topAfter === null ? 'first tile unmounted' : Math.round(topBefore - topAfter);
		if (moved !== 'first tile unmounted' && moved < 100) throw new Error(`ChannelDown did not page (${moved} px)`);
		await shot('02b-timeline-after-channel-down');
		await key(KEY.channelUp);
		await sleep(500);
		return {tiles, channelDownMovedPx: moved};
	});

	await step('360° photo: drawn on the sphere, its AI label, turned with the arrows, zoomed with ChannelUp', async () => {
		const tile = await waitFor(`(function () {
			var tiles = document.querySelectorAll('[data-asset-id]');
			for (var i = 0; i < tiles.length; i++) if (tiles[i].textContent.indexOf('360°') >= 0) return tiles[i].getAttribute('data-asset-id');
			return null;
		})()`, 'a tile with the 360° badge');
		await click(await waitFor(centreOf(`[data-asset-id="${tile}"]`), 'the 360° tile'));
		await waitFor(`!!document.querySelector('canvas')`, 'the sphere canvas', 30000);
		await waitFor(`!(${hasText('Loading the 360° view')})`, 'the 360° picture to load', 60000);
		await sleep(2000);
		const failure = await evaluate(`${hasText('could not be shown')} || ${hasText('cannot draw the 360')}`);
		if (failure) throw new Error(`the app says: ${await evaluate(`document.body.innerText.slice(0, 300)`)}`);
		const centre = await pixel(960, 540);
		if (centre[0] + centre[1] + centre[2] < 30) throw new Error(`the centre of the sphere is black (${centre.slice(0, 3)})`);
		// Its original carries the packet of a panorama made on a computer (server.mjs): the AI label of Android TV
		const label = await evaluate(`(function () {
			var badge = document.querySelector('[data-immuch360-ai-badge]');
			var notice = document.querySelector('[data-immuch360-ai-notice]');
			var path = document.querySelector('[data-immuch360-photo-outline] path:last-child');
			return {badge: badge ? badge.textContent : null, notice: notice ? notice.textContent : null, outline: path ? (path.getAttribute('d') || '').split('L').length : 0};
		})()`);
		if (label.badge !== '360° AI') throw new Error(`no "360° AI" badge on the panorama made on a computer (${JSON.stringify(label)})`);
		if (label.notice !== "Generated by AI beyond the photo's edges") throw new Error(`no AI sentence (${JSON.stringify(label)})`);
		if (label.outline < 10) throw new Error(`the photo is not outlined (${JSON.stringify(label)})`);
		if (!(await evaluate(hasText('The original photo')))) throw new Error('no "The original photo" caption');
		await shot('03-360-photo');
		const before = await region(960, 540, 256);
		await key(KEY.right, {repeat: 12, gapMs: 80});
		await sleep(600);
		const turned = await region(960, 540, 256);
		const turn = distance(before, turned);
		if (turn < 3) throw new Error(`Right did not turn the view (the centre changed by ${turn.toFixed(1)} of 255)`);
		await shot('03b-360-photo-turned');
		// The zoom is read on a wider square, where the lines of the picture move most
		const wide = await region(960, 540, 512);
		await key(KEY.channelUp, {repeat: 4, gapMs: 120});
		await sleep(600);
		const zoom = distance(wide, await region(960, 540, 512));
		if (zoom < 3) throw new Error(`ChannelUp did not zoom the view (the centre changed by ${zoom.toFixed(1)} of 255)`);
		await shot('03c-360-photo-zoomed');
		await key(KEY.back);
		await waitFor(`!document.querySelector('canvas')`, 'Back to close the viewer', 10000);
		return {asset: tile, centre: centre.slice(0, 3), turnChange: Number(turn.toFixed(1)), zoomChange: Number(zoom.toFixed(1)), aiLabel: label};
	});

	await step('video: plays and holds the screen saver, or says it cannot play', async () => {
		const h264 = await evaluate(`document.createElement('video').canPlayType('video/mp4; codecs="avc1.42E01E"')`);
		// A video tile shows its duration (0:12)
		const tile = await waitFor(`(function () {
			var tiles = document.querySelectorAll('[data-asset-id]');
			for (var i = 0; i < tiles.length; i++) if (/\\d+:\\d\\d/.test(tiles[i].textContent)) return tiles[i].getAttribute('data-asset-id');
			return null;
		})()`, 'a video tile');
		const callsBefore = (await calls()).screenSaver.length;
		await click(await waitFor(centreOf(`[data-asset-id="${tile}"]`), 'the video tile'));
		await waitFor(`!!document.querySelector('video[data-immuch360-video]')`, 'the video element of the viewer', 20000);
		let outcome;
		if (h264) {
			await waitFor(`(function () { var v = document.querySelector('video[data-immuch360-video]'); return v && v.currentTime > 0; })()`, 'the video to play', 30000);
			const held = (await calls()).screenSaver.slice(callsBefore);
			if (held[0] !== 0) throw new Error(`the screen saver was not turned off while the video played (${JSON.stringify(held)})`);
			outcome = 'played, screen saver off';
			// Up on the playing video: "Turn the picture" in the package published on GitHub, nothing in the store one,
			// whose yellow key leaves the video alone too
			await sleep(500);
			await key(KEY.up);
			await sleep(800);
			const turnButton = await evaluate(`!!document.querySelector(${JSON.stringify(VIDEO_TURN)})`);
			if (STORE) {
				if (turnButton) throw new Error('the store package shows "Turn the picture" on a playing video');
				await key(KEY.yellow);
				await sleep(800);
				if (await evaluate(hasText('Turned by hand'))) throw new Error('the yellow key turned the video by hand in the store package');
				if (await evaluate(`!!document.querySelector(${JSON.stringify(VIDEO_TURN)})`)) throw new Error('the store package shows "Turn the picture" after the yellow key');
				outcome += '; Up opens no bar, the yellow key turns nothing';
			} else {
				if (!turnButton) throw new Error('Up on the playing video did not show "Turn the picture"');
				const focused = await evaluate(`!!(document.activeElement && document.activeElement.closest && document.activeElement.closest(${JSON.stringify(VIDEO_TURN)}))`);
				outcome += `; Up shows "Turn the picture"${focused ? ', focused' : ''}`;
			}
		} else {
			await waitFor(hasText('could not play this video'), 'the "could not play" message', 30000);
			outcome = 'no H.264 in this engine: the "could not play" message shows';
		}
		await sleep(500);
		await shot('04-video');
		// A video that cannot play closes its player and leaves its message in the viewer: Back closes the viewer (one Back
		// more where the focus is in the top bar of a playing video)
		for (let i = 0; i < 4 && (await evaluate(OVERLAY_OPEN)); i++) {
			await key(KEY.back);
			await sleep(600);
		}
		if (await evaluate(OVERLAY_OPEN)) throw new Error('Back did not close the video');
		const after = (await calls()).screenSaver.slice(callsBefore);
		if (h264 && after[after.length - 1] !== 1) throw new Error(`the screen saver did not come back after the video (${JSON.stringify(after)})`);
		return {asset: tile, h264: h264 || 'no', outcome, screenSaver: after};
	});

	// The stream the server converts while the video plays, for an upright video (issue 17)
	if (fake) {
		const {state} = fake;
		const view = async (name) => click(await waitFor(centreOf(`#navigation-rail [data-view="${name}"]`), `${name} on the rail`));
		const video = `document.querySelector('video[data-immuch360-video]')`;
		const now = () => evaluate(`(function () { var v = ${video}; return v ? {time: v.currentTime, paused: v.paused, width: v.videoWidth, height: v.videoHeight, transform: v.style.transform, source: !!v.querySelector('source'), error: v.error ? v.error.code : 0} : null; })()`);
		const SWITCH = '[data-spotlight-id="media-viewer-video-convert"]';
		const label = (text) => `!!document.querySelector(${JSON.stringify(SWITCH)}) && (${floatingText} === ${JSON.stringify(text)} || document.querySelector(${JSON.stringify(SWITCH)}).textContent === ${JSON.stringify(text)})`;
		const playsAt = (least, most = 1e9) => `(function () { var v = ${video}; return v && !v.querySelector('source') && v.currentTime > ${least} && v.currentTime < ${most} && !v.paused && !v.seeking && v.readyState > 2; })()`;
		// The player that took over (the stream or the original), at its first picture: where it starts, which must be where
		// the video was, not a position it reached later
		const takesOverAt = async (original, expected, what) => {
			await waitFor(`(function () { var v = ${video}; return v && !!v.querySelector('source') === ${original} && v.readyState > 2 && !v.seeking && v.currentTime > 0; })()`, what, 40000);
			const {time} = await now();
			if (time < expected - 1 || time > expected + 5) throw new Error(`${what} at ${time.toFixed(1)} s instead of ${expected.toFixed(1)} s`);
			return Number(time.toFixed(1));
		};
		// Up, then the switch of the top bar, which comes after "Turn the picture" on an original, and OK
		const pressSwitch = async () => {
			await key(KEY.up);
			const on = `!!(document.activeElement && document.activeElement.closest && document.activeElement.closest(${JSON.stringify(SWITCH)}))`;
			await waitFor(`!!document.querySelector(${JSON.stringify(SWITCH)})`, 'the switch of the top bar', 5000);
			for (let i = 0; i < 3 && !(await evaluate(on)); i++) await key(KEY.right);
			await waitFor(on, 'the focus on the switch of the top bar', 3000);
			await key(KEY.enter);
		};
		const openUpright = async () => {
			await click(await waitFor(centreOf(`[data-asset-id="${UPRIGHT_VIDEO}"]`), 'the tile of the upright video'));
			await waitFor(`!!${video}`, 'the video element of the viewer', 20000);
		};
		const closeViewer = async () => {
			for (let i = 0; i < 4 && (await evaluate(OVERLAY_OPEN)); i++) {
				await key(KEY.back);
				await sleep(600);
			}
			if (await evaluate(OVERLAY_OPEN)) throw new Error('Back did not close the video');
		};
		const h264 = await evaluate(`!!document.createElement('video').canPlayType('video/mp4; codecs="avc1.42E01E"')`);

		await step('About page: the videos converted by the server, what the server needs with the function off, on once it is', async () => {
			await view('about');
			await waitFor(`!!document.querySelector('[data-conversion-offer="off"]')`, 'the answer of the server', 20000);
			if (!(await evaluate(hasText('Your Immich server does not offer this for now')))) throw new Error('no line about what the server needs');
			await shot('04c-converted-videos-off');
			await view('photos');
			state.realtime = true;
			await view('about');
			await waitFor(`!!document.querySelector('[data-conversion-offer="on"]')`, 'the new answer of the server', 20000);
			if (await evaluate(hasText('Your Immich server does not offer this for now'))) throw new Error('the line about what the server needs stays');
			await shot('04d-converted-videos-on');
			await view('photos');
			return {setting: await evaluate(`localStorage.getItem('immuch360_video_conversion')`)};
		});

		await step('upright video: the stream the server converts plays, upright and not turned by the app, the key on every request', async () => {
			state.streamRequests.length = 0;
			await openUpright();
			await waitFor(`(function () { var v = ${video}; return v && v.currentTime > 1; })()`, 'the stream to play', 30000);
			if (!(await evaluate(hasText('Your server converts this video while it plays.')))) throw new Error('no line about the conversion');
			const playing = await now();
			if (playing.width !== 180 || playing.height !== 320 || playing.transform || playing.source) throw new Error(`not the stream: ${JSON.stringify(playing)}`);
			await shot('04e-converted-video');
			// Once the top bar is gone: TOP on its red band at the top, the blue band at the bottom, the sides black
			await sleep(5500);
			const [top, bottom, side] = [await pixel(700, 60), await pixel(960, 1020), await pixel(200, 540)];
			if (!(top[0] > 150 && top[2] < 100)) throw new Error(`no red band at the top (${top.slice(0, 3)})`);
			if (!(bottom[2] > 150 && bottom[0] < 100)) throw new Error(`no blue band at the bottom (${bottom.slice(0, 3)})`);
			if (side[0] + side[1] + side[2] > 60) throw new Error(`the picture is not upright (${side.slice(0, 3)} at its side)`);
			await shot('04f-converted-video-upright');
			const bare = state.streamRequests.filter((r) => !r.signedIn);
			if (bare.length || state.streamRequests.length < 4) throw new Error(`${bare.length} of ${state.streamRequests.length} requests of the stream without the key`);
			if (state.sessions.size !== 1) throw new Error(`${state.sessions.size} sessions open`);
			const variants = [...new Set(state.streamRequests.map((r) => /\/(\d+)\/(?:init|seg)/.exec(r.path)?.[1]).filter(Boolean))];
			if (variants.join() !== (h264 ? '5' : '91')) throw new Error(`variants asked: ${variants}`);
			return {requests: state.streamRequests.length, variants, top: top.slice(0, 3), bottom: bottom.slice(0, 3)};
		});

		await step('upright video: a jump after the server forgot the session (404) opens a new one at the same position', async () => {
			state.sessions.clear();
			const from = (await now()).time;
			for (let i = 0; i < 4; i++) await key(KEY.fastForward);
			// Played again at the sum of the jumps: the presses while the session reopens count
			await waitFor(playsAt(from + 40.5), 'the video to go on after the jumps', 30000);
			const to = (await now()).time;
			if (to > from + 47) throw new Error(`from ${from} s to ${to} s with four jumps of 10 s`);
			if (state.sessions.size !== 1) throw new Error(`${state.sessions.size} sessions open`);
			if (await evaluate(hasText('The converted video did not play'))) throw new Error('the app gave the stream up');
			const opened = state.streamRequests.filter((r) => r.path.endsWith('main.m3u8')).length;
			if (opened !== 2) throw new Error(`${opened} sessions asked for`);
			await shot('04g-converted-video-jump');
			return {from: Math.round(from), to: Math.round(to), opened};
		});

		// As with a remote without rewind and fast forward keys: OK shows the player's controls, Left goes to their jump back
		await step('upright video: the jump back of the controls after the server forgot the session again, with a pause between the presses', async () => {
			await key(KEY.enter);
			await sleep(800);
			await key(KEY.left);
			const button = await evaluate(`document.activeElement.getAttribute('aria-label') || document.activeElement.textContent`);
			state.sessions.clear();
			const from = (await now()).time;
			for (let i = 0; i < 4; i++) {
				await key(KEY.enter);
				await sleep(400);
			}
			const wanted = Math.max(0, from - 40);
			await waitFor(playsAt(wanted + 0.5, wanted + 9), 'the video to go back by the four jumps', 30000);
			if (state.sessions.size !== 1) throw new Error(`${state.sessions.size} sessions open`);
			const to = Math.round((await now()).time);
			// The controls close: the next step opens the top bar with Up
			await key(KEY.back);
			await sleep(600);
			return {button, from: Math.round(from), to};
		});

		// The next four come before the original played once: Chromium then keeps it and asks the server no more
		await step('upright video: the original the server refuses: the stream comes back where it was', async () => {
			state.originalRefused = true;
			const from = (await now()).time;
			await pressSwitch();
			const to = await takesOverAt(false, from, 'the stream after the original was refused');
			state.originalRefused = false;
			return {from: Number(from.toFixed(1)), to};
		});

		await step('upright video: the TV loses its network for a moment while that stream plays: it goes on from where it was', async () => {
			const link = (offline) => devtools.send('Network.emulateNetworkConditions', {offline, latency: 0, downloadThroughput: -1, uploadThroughput: -1});
			await devtools.send('Network.enable');
			const start = (await now()).time;
			await key(KEY.fastForward);
			await waitFor(playsAt(start + 10.5), 'the stream after the jump', 20000);
			const from = (await now()).time;
			const before = [...state.sessions.keys()];
			await link(true);
			await waitFor(`!${video}`, 'the stream closed without network', 5000);
			await sleep(1000);
			await link(false);
			const to = await takesOverAt(false, from, 'the stream once the network is back');
			// Without network the app could not end that session
			before.forEach((id) => state.sessions.delete(id));
			await key(KEY.rewind);
			await waitFor(playsAt(start, from), 'the stream after the jump back', 20000);
			return {from: Number(from.toFixed(1)), to};
		});

		await step('upright video: the switch again before the original shows: the stream where it was', async () => {
			state.originalDelay = 4000;
			const from = (await now()).time;
			await pressSwitch();
			await waitFor(`!!${video} && !!${video}.querySelector('source')`, 'the player of the original', 5000);
			await pressSwitch();
			const to = await takesOverAt(false, from, 'the stream after two presses');
			state.originalDelay = 0;
			return {from: Number(from.toFixed(1)), to};
		});

		await step('upright video: the jumps pressed while the original loads count, for it or for the stream after it', async () => {
			state.originalDelay = 2500;
			const from = (await now()).time;
			await pressSwitch();
			await waitFor(`!!${video} && !!${video}.querySelector('source')`, 'the player of the original', 5000);
			for (const code of [KEY.fastForward, KEY.fastForward, KEY.rewind]) await key(code);
			const to = await takesOverAt(!!h264, from + 10, h264 ? 'the original after the jumps' : 'the stream after the jumps');
			state.originalDelay = 0;
			if (h264) {
				const left = (await now()).time;
				await pressSwitch();
				await takesOverAt(false, left, 'the stream after the original');
			}
			return {from: Number(from.toFixed(1)), to, player: h264 ? 'original' : 'no H.264: stream'};
		});

		await step('upright video: Up, then OK plays the original at the same position, and the stream again', async () => {
			await key(KEY.up);
			await waitFor(`!!(document.activeElement && document.activeElement.closest && document.activeElement.closest(${JSON.stringify(SWITCH)}))`, 'the focus on the switch of the top bar', 5000);
			await waitFor(label('Play the original'), 'the name of the switch', 5000);
			if (await evaluate(`!!document.querySelector(${JSON.stringify(VIDEO_TURN)})`)) throw new Error('"Turn the picture" on the stream');
			await shot('04h-converted-video-bar');
			const before = (await now()).time;
			await key(KEY.enter);
			if (!h264) {
				// The original does not play in this engine: the stream comes back by itself
				const again = await takesOverAt(false, before, 'the stream again after the original failed');
				return {original: 'no H.264: the stream came back', streamAt: Math.round(before), streamAgainAt: again};
			}
			await waitFor(`(function () { var v = ${video}; return v && v.querySelector('source') && v.currentTime >= ${before} && v.readyState > 2; })()`, 'the original at the same position', 20000);
			const playing = await now();
			if (playing.time > before + 8) throw new Error(`the original at ${playing.time} s, the stream was at ${before} s`);
			const deadline = Date.now() + 5000;
			while (Date.now() < deadline && state.sessions.size) await sleep(200);
			if (state.sessions.size) throw new Error('the session was not ended');
			await key(KEY.up);
			await waitFor(`!!document.querySelector(${JSON.stringify(SWITCH)})`, 'the switch on the original', 5000);
			if (!STORE) {
				if (!(await evaluate(`!!document.querySelector(${JSON.stringify(VIDEO_TURN)})`))) throw new Error('no "Turn the picture" on the original');
				for (let i = 0; i < 3 && !(await evaluate(`!!document.activeElement.closest(${JSON.stringify(SWITCH)})`)); i++) await key(KEY.right);
			}
			await waitFor(label('Let the server convert this video'), 'the name of the switch on the original', 5000);
			const left = (await now()).time;
			await key(KEY.enter);
			// Two jumps while the stream loads count too
			await waitFor(`!!${video} && !${video}.querySelector('source')`, 'the player of the stream', 5000);
			for (let i = 0; i < 2; i++) await key(KEY.fastForward);
			await waitFor(playsAt(left + 20), 'the stream at the position of the original and two jumps', 20000);
			const again = (await now()).time;
			if (again > left + 27) throw new Error(`the stream at ${again} s, the original was at ${left} s, two jumps of 10 s`);
			return {streamAt: Math.round(before), originalAt: Math.round(left), streamAgainAt: Math.round(again), transform: playing.transform};
		});

		// The stream started further on: the first segment is not for its player (realtimeSession.ts)
		await step('upright video: back to the beginning of a stream that started further on: it plays from there', async () => {
			const from = (await now()).time;
			const asked = state.streamRequests.filter((r) => r.path.endsWith('main.m3u8')).length;
			for (let i = 0; i < Math.ceil(from / 10); i++) await key(KEY.rewind);
			await waitFor(playsAt(0.5, 9), 'the stream to play from its beginning', 20000);
			const to = (await now()).time;
			const opened = state.streamRequests.filter((r) => r.path.endsWith('main.m3u8')).length - asked;
			if (opened !== 1 || state.sessions.size !== 1) throw new Error(`${opened} sessions asked for, ${state.sessions.size} open`);
			return {from: Number(from.toFixed(1)), to: Number(to.toFixed(1))};
		});

		await step('upright video: Back ends the session on the server', async () => {
			await closeViewer();
			const deadline = Date.now() + 5000;
			while (Date.now() < deadline && state.sessions.size) await sleep(200);
			if (state.sessions.size) throw new Error(`${state.sessions.size} sessions still open`);
			return {ended: state.streamRequests.filter((r) => r.method === 'DELETE').length};
		});

		const SLOW = 'Your server is slow to convert this video.';
		const opened = () => state.streamRequests.filter((r) => r.path.endsWith('main.m3u8')).length;
		const offersOriginal = `(function () { var b = document.querySelector(${JSON.stringify(SWITCH)}); return !!b && b.textContent === 'Play the original' && b.contains(document.activeElement); })()`;
		await step('upright video: a slow server answers 404 on a segment and its session lives: the same session, one line, and the video plays late', async () => {
			const asked = opened();
			state.slow = {late: 2, wait: 3000};
			await openUpright();
			const started = Date.now();
			await waitFor(hasText(SLOW), 'the line about the slow server', 15000);
			// The original did not play in an engine without H.264: no way is offered to it
			if (h264) await waitFor(offersOriginal, 'the way to the original, in words and with the focus', 3000);
			await sleep(800);
			if (!h264 && (await evaluate(offersOriginal))) throw new Error('the original that did not play is offered');
			if (await evaluate(floatingText)) throw new Error('a tooltip lies over the line');
			await shot('04j-slow-server');
			await waitFor(playsAt(0.5), 'the video to play late', 30000);
			const first = ((Date.now() - started) / 1000).toFixed(1);
			state.slow = null;
			await waitFor(`!(${hasText(SLOW)})`, 'the line to go once the server is in time', 20000);
			await sleep(1000);
			// A jump to a segment that is late once
			state.slow = {late: 1, wait: 3000};
			const from = (await now()).time;
			for (let i = 0; i < 3; i++) await key(KEY.fastForward);
			await waitFor(playsAt(from + 30.3, from + 40), 'the video after the jump', 30000);
			state.slow = null;
			if (opened() !== asked + 1 || state.sessions.size !== 1) throw new Error(`${opened() - asked} sessions asked for, ${state.sessions.size} open`);
			if (await evaluate(hasText('The converted video did not play'))) throw new Error('the app gave the stream up');
			await closeViewer();
			return {firstPictureAfter: `${first} s`, sessions: opened() - asked};
		});

		// The times of Immich: 15 s for each file. Together they pass the 30 s of a first picture, and no answer came late before
		await step('upright video: the init file just in time, then the segment late: the session is kept', async () => {
			const asked = opened();
			state.slow = {late: 1, wait: 15300, init: 14900};
			await openUpright();
			const started = Date.now();
			await waitFor(hasText(SLOW), 'the line about the slow server', 40000);
			await waitFor(playsAt(0.2), 'the video to play late', 20000);
			const first = ((Date.now() - started) / 1000).toFixed(1);
			state.slow = null;
			if (opened() !== asked + 1 || state.sessions.size !== 1) throw new Error(`${opened() - asked} sessions asked for, ${state.sessions.size} open`);
			await closeViewer();
			return {firstPictureAfter: `${first} s`, sessions: opened() - asked};
		});

		await step('upright video: the segments do not come: OK on the line\'s button plays the original, the session ended', async () => {
			const asked = opened();
			state.slow = {late: Infinity, wait: 3000};
			await openUpright();
			if (!h264) {
				// No original to go to: the same session goes on waiting, and plays once the server is in time
				await waitFor(hasText(SLOW), 'the line about the slow server', 15000);
				await sleep(8000);
				state.slow = null;
				await waitFor(playsAt(0.2), 'the stream', 20000);
				if (opened() !== asked + 1) throw new Error(`${opened() - asked} sessions asked for`);
				await closeViewer();
				return {player: 'no H.264: stream, late'};
			}
			await waitFor(offersOriginal, 'the way to the original, in words and with the focus', 15000);
			if (opened() !== asked + 1) throw new Error(`${opened() - asked} sessions asked for`);
			await key(KEY.enter);
			await waitFor(`(function () { var v = ${video}; return v && v.querySelector('source') && v.currentTime > 0; })()`, 'the original', 30000);
			if (state.sessions.size) throw new Error('the session was not ended');
			state.slow = null;
			// The choice is kept for the video: back to the stream for the next steps
			await pressSwitch();
			await waitFor(`!!${video} && !${video}.querySelector('source')`, 'the player of the stream', 5000);
			await closeViewer();
			return {player: 'original'};
		});

		await step('upright video: the stream fails while it is paused: the original stays paused there', async () => {
			await openUpright();
			await waitFor(playsAt(2), 'the stream to play', 30000);
			await key(KEY.playPause);
			await sleep(500);
			const paused = await now();
			if (!paused.paused) throw new Error('the stream is not paused');
			state.refuses = true;
			state.sessions.clear();
			// Past what is loaded: the stream asks the server, which has lost the session and refuses another
			for (let i = 0; i < 4; i++) await key(KEY.fastForward);
			if (!h264) await waitFor(hasText('could not play this video'), 'the "could not play" message', 30000);
			let result = {original: 'no H.264: the message'};
			if (h264) {
				const to = await takesOverAt(true, paused.time + 40, 'the original after the stream failed');
				await sleep(2500);
				const still = await now();
				if (!still.paused || Math.abs(still.time - to) > 0.1) throw new Error(`the original did not stay paused: ${JSON.stringify(still)}`);
				await key(KEY.playPause);
				await waitFor(`(function () { var v = ${video}; return v && !v.paused && v.currentTime > ${to + 0.5}; })()`, 'the original to play again', 5000);
				result = {from: Number(paused.time.toFixed(1)), to, paused: still.paused};
			}
			state.refuses = false;
			await closeViewer();
			return result;
		});

		await step('upright video: the server refuses the stream, the original plays with one line', async () => {
			state.refuses = true;
			await devtools.send('Page.reload', {});
			await waitFor(`!!document.querySelector('[data-asset-id="${UPRIGHT_VIDEO}"]')`, 'the timeline again', 60000);
			await sleep(1000);
			await openUpright();
			if (h264) {
				await waitFor(hasText('The converted video did not play: the original plays instead.'), 'the line', 20000);
				await waitFor(`(function () { var v = ${video}; return v && v.querySelector('source') && v.currentTime > 0; })()`, 'the original to play', 20000);
				await shot('04i-converted-video-refused');
			} else await waitFor(hasText('could not play this video'), 'the "could not play" message', 30000);
			const played = h264 ? await now() : null;
			await closeViewer();
			await view('about');
			const line = await waitFor(`(function () { var spans = document.querySelectorAll('span + span'); for (var i = 0; i < spans.length; i++) if (spans[i].previousElementSibling.textContent === 'Video turn') return spans[i].textContent; return null; })()`, 'the Video turn line', 20000);
			if (!/^tizen server stream \(turn\), orientation 6, stored 320 x 180, .*first error: manifestLoadError 400 "Real-time transcoding is not enabled"/.test(line) || line.includes('e2e-session')) throw new Error(`the Video turn line: ${line}`);
			await view('photos');
			state.refuses = false;
			state.realtime = false;
			return {original: played, line};
		});
	}

	await step('flat photo and slideshow: Up zooms in, Back out; the Play/Pause key of a Samsung remote (10252) pauses and resumes the slideshow, the screen saver held', async () => {
		// A flat photo: no 360° badge, no duration
		const tile = await waitFor(`(function () {
			var tiles = document.querySelectorAll('[data-asset-id]');
			for (var i = 0; i < tiles.length; i++) {
				var text = tiles[i].textContent;
				if (text.indexOf('360°') < 0 && !/\\d+:\\d\\d/.test(text)) return tiles[i].getAttribute('data-asset-id');
			}
			return null;
		})()`, 'a flat photo tile');
		const callsBefore = (await calls()).screenSaver.length;
		await click(await waitFor(centreOf(`[data-asset-id="${tile}"]`), 'the photo tile'));
		await waitFor(`!!document.querySelector('[data-spotlight-id="media-viewer"]')`, 'the viewer', 20000);
		await sleep(500);
		// Up zooms the photo in at once (discussion 8), Back zooms it out and leaves the viewer open
		const zoomOf = `(function () {
			var img = document.querySelector('[data-spotlight-id="media-viewer"] img');
			return img && img.parentNode ? img.parentNode.style.transform : null;
		})()`;
		await key(KEY.up);
		await waitFor(`(${zoomOf} || '').indexOf('scale(1.25)') === 0`, 'Up to zoom the photo in (scale 1.25)', 5000);
		await key(KEY.back);
		await waitFor(`${zoomOf} === ''`, 'Back to zoom the photo out', 5000);
		if (!(await evaluate(OVERLAY_OPEN))) throw new Error('Back closed the viewer instead of zooming the photo out');
		// OK shows the controls of a photo with Zoom in focused (a first OK only brings them back once they hid), Right moves
		// along the bar until the tooltip of the focused button says Slideshow, OK starts it: as with a remote
		const barShown = `(function () {
			var bar = document.querySelector('[data-spotlight-id="media-viewer-actions"]');
			return !!bar && getComputedStyle(bar).visibility === 'visible' && getComputedStyle(bar.parentNode.parentNode).opacity === '1';
		})()`;
		const inBar = `(function () {
			var bar = document.querySelector('[data-spotlight-id="media-viewer-actions"]');
			return !!bar && bar.contains(document.activeElement);
		})()`;
		await key(KEY.enter);
		await waitFor(barShown, 'the controls of the photo', 10000);
		if (!(await evaluate(inBar))) await key(KEY.enter);
		await waitFor(inBar, 'the focus in the bar of the controls', 5000);
		const seen = [];
		let found = false;
		for (let i = 0; i < 12 && !found; i++) {
			const label = await waitFor(floatingText, 'the tooltip of the focused button', 3000).catch(() => '');
			seen.push(label);
			if (label === 'Slideshow') found = true;
			else await key(i < 10 ? KEY.right : KEY.left);
		}
		if (!found) throw new Error(`no Slideshow button in the photo controls (tooltips: ${seen.join(', ')})`);
		await key(KEY.enter);
		await waitFor(`!!document.querySelector('[data-spotlight-id="slideshow"]')`, 'the slideshow', 10000);
		const held = (await calls()).screenSaver.slice(callsBefore);
		if (held[held.length - 1] !== 0) throw new Error(`the screen saver was not turned off for the slideshow (${JSON.stringify(held)})`);
		// The play and pause button shows the pause icon while the slideshow plays, the play icon while it is paused
		const icon = `(function () { var b = document.querySelector('[data-spotlight-id="slideshow-play"]'); return b ? b.textContent : null; })()`;
		const playing = await waitFor(icon, 'the play and pause button of the slideshow');
		await sleep(300);
		await key(KEY.playPause);
		await waitFor(`(function () { var t = ${icon}; return t !== null && t !== ${JSON.stringify(playing)}; })()`, 'the slideshow to pause on 10252', 5000);
		await shot('04b-slideshow-paused');
		await key(KEY.playPause);
		await waitFor(`${icon} === ${JSON.stringify(playing)}`, 'the slideshow to play again on 10252', 5000);
		// Back closes the slideshow (the screen saver comes back), then the photo it returns to
		for (let i = 0; i < 4 && (await evaluate(OVERLAY_OPEN)); i++) {
			await key(KEY.back);
			await sleep(700);
		}
		if (await evaluate(OVERLAY_OPEN)) throw new Error('Back did not close the slideshow and the photo');
		const after = (await calls()).screenSaver.slice(callsBefore);
		if (after[after.length - 1] !== 1) throw new Error(`the screen saver did not come back after the slideshow (${JSON.stringify(after)})`);
		return {asset: tile, screenSaver: after};
	});

	// Plex, through the page's own requests (webos/src/immuch360/plex/), against the fake Plex
	const plexRequests = (path) => plex.fake.requests().filter((r) => (typeof path === 'string' ? r.path === path : path.test(r.path)));
	const inScreen = (id) => `(function () { var a = document.activeElement; return !!(a && a.closest && a.closest('[data-plex-screen="${id}"]')); })()`;
	const inside = (selector) => `(function () { var a = document.activeElement; return !!(a && a.closest && a.closest(${JSON.stringify(selector)})); })()`;
	const inPlayer = inside('[data-plex-player]');
	// The films page with posters (the rows far from the view hold none: a poster deep in the library is not in the page)
	const filmsShown = `!!document.querySelector('[data-plex-screen="plex-grid"] [data-plex-key^="item:"]')`;
	const inPlayerTop = inside('[data-spotlight-id="plex-player-top"]');
	// The data-plex-key of the focused poster, and the index of its row among the rows of the page
	const focusedPoster = `(function () {
		var a = document.activeElement;
		var poster = a && a.closest ? a.closest('[data-plex-key^="item:"]') : null;
		if (!poster) return null;
		var rows = Array.prototype.slice.call(document.querySelectorAll('[data-plex-row]'));
		return {key: poster.getAttribute('data-plex-key'), row: rows.indexOf(poster.closest('[data-plex-row]'))};
	})()`;

	await step('Plex: Network shares on the rail, sign in with the code of plex.tv/link (shown with its QR code, linked), the server reached at its remote address after a dead local one', async () => {
		await click(await waitFor(leafByText('Network shares'), 'the Network shares item of the rail'));
		await waitFor(hasText('Sign in with Plex'), 'the Plex page', 20000);
		await shot('06-plex-home');
		await click(await waitFor(leafByText('Sign in with Plex'), 'the Sign in with Plex tile'));
		await waitFor(`!!document.querySelector('[data-plex-pin="${fakePlex.PIN_CODE}"]')`, 'the code of plex.tv/link', 20000);
		const qr = await evaluate(`!!document.querySelector('canvas')`);
		if (!qr) throw new Error('no QR code of plex.tv/link');
		await shot('06b-plex-code');
		await waitFor(hasText('Libraries'), 'the libraries once the code is linked', 30000);
		const polls = plexRequests(/^\/api\/v2\/pins\/\d+$/).length;
		if (polls < 2) throw new Error(`plex.tv asked ${polls} times`);
		const kept = await evaluate(`JSON.parse(localStorage.getItem('immuch360_sources') || '[]').filter(function (s) { return s.kind === 'plex'; }).map(function (s) { return s.uri; })`);
		if (kept.length !== 1 || kept[0] !== plex.url) throw new Error(`the connection kept is not the remote one (${kept.length} servers)`);
		if (plex.fake.requests().some((r) => r.scheme === 'http')) throw new Error('a request went over plain http');
		for (const name of ['Movies', 'Series', 'Photos', 'On Deck']) if (!(await evaluate(hasText(name)))) throw new Error(`no ${name}`);
		if (await evaluate(hasText('Music'))) throw new Error('the music library shows');
		await shot('06c-plex-server');
		return {pinPolls: polls, connections: 'dead local, then remote kept'};
	});

	let played = null;
	await step('Plex: a film library, a film page, the player as it is or converted by the server, the timeline reports, Back to the poster', async () => {
		await click(await waitFor(leafByText('Movies'), 'the Movies library'));
		await waitFor(filmsShown, 'the films page', 20000);
		// The focus on the first poster, not on the header's Back
		await waitFor(`(function () { var f = ${focusedPoster}; var first = document.querySelector('[data-plex-key^="item:"]'); return !!f && !!first && f.key === first.getAttribute('data-plex-key'); })()`, 'the focus on the first poster', 10000);
		// The pictures of the posters near the screen only, from the server's photo transcoder
		await waitFor(`(function () { var i = document.querySelector('[data-plex-key^="item:"] img'); return !!i && i.complete && i.naturalWidth > 0; })()`, 'the posters of the photo transcoder', 20000);
		if (!plexRequests('/photo/:/transcode').every((r) => r.query['X-Plex-Token'] === 'transient')) throw new Error('a poster without the transient token');
		await shot('07-plex-films');
		// A film of the newest year (in the first rows), with no position to resume from
		await click(await waitFor(centreOf('[data-plex-key="item:10023"]'), 'a poster'));
		await waitFor(`!!document.querySelector('[data-plex-key="play"]')`, 'the film page', 20000);
		await waitFor(inScreen('plex-item'), 'the focus on the film page (Play)', 10000);
		// The rows of 0.5.0: its backdrop, the cast with initials, the size of the file, Show the folders, and the lead of
		// its Wikipedia article (the fake Wikimedia: only the film's IMDb number asked)
		await waitFor(`!!document.querySelector('[data-plex-wikipedia]')`, 'the Wikipedia lead', 20000);
		for (const [selector, what] of [['[data-plex-backdrop]', 'backdrop'], ['[data-plex-cast]', 'cast'], ['[data-plex-key="show-folders"]', 'Show the folders']]) {
			if (!(await evaluate(`!!document.querySelector('${selector}')`))) throw new Error(`no ${what} on the film page`);
		}
		const technical = await evaluate(`document.querySelector('[data-plex-technical]').textContent`);
		if (!/, \d/.test(technical)) throw new Error(`no size in the technical line: ${technical}`);
		const wikidata = plexRequests('/www.wikidata.org/w/api.php');
		if (!wikidata.length || wikidata.some((r) => r.token !== null)) throw new Error('Wikidata not asked, or asked with a token');
		await waitFor(inScreen('plex-item'), 'the focus still on the film page', 5000);
		await shot('07b-plex-film');
		// OK on the focused Play, with the remote
		await key(KEY.enter);
		await waitFor(`!!document.querySelector('[data-plex-player]')`, 'the player', 20000);
		const h264 = await evaluate(`document.createElement('video').canPlayType('video/mp4; codecs="avc1.42E01E"')`);
		if (h264) {
			await waitFor(`(function () { var v = document.querySelector('video[data-immuch360-video]'); return v && v.currentTime > 0; })()`, 'the film to play', 30000);
			const deadline = Date.now() + 15000;
			while (Date.now() < deadline && !plexRequests('/:/timeline').some((r) => r.query.state === 'playing')) await sleep(500);
			if (!plexRequests('/:/timeline').some((r) => r.query.state === 'playing')) throw new Error('no timeline report while it played');
			played = 'as it is';
		} else {
			// No H.264 in this engine: the player hands the film to the server's conversion
			await waitFor(`document.querySelector('[data-plex-player]').getAttribute('data-plex-player') === 'convert'`, 'the conversion after the player failed', 30000);
			if (!plexRequests('/video/:/transcode/universal/decision').length) throw new Error('no decision asked of the transcoder');
			// The playlist of the conversion went to the player; an engine without HLS then says it cannot play it
			await waitFor(`document.querySelector('[data-plex-player]').getAttribute('data-plex-source') === 'conversion'`, 'the conversion in the player', 10000);
			await waitFor(`!!document.querySelector('[data-plex-player] [data-plex-error]') || !!document.querySelector('video[data-immuch360-video]')`, 'the player or its message', 30000);
			played = 'converted';
		}
		// A file played as it is: its first bytes awaited before the player opens it (the NAS waking up)
		if (played === 'as it is' && !plexRequests(/^\/library\/parts\/\d+\//).some((r) => r.range === 'bytes=0-65535')) throw new Error('the first bytes were not awaited');
		// The remote with the film open: the focus stays inside the player, never on the rail behind it
		await waitFor(inPlayer, 'the focus inside the player', 10000);
		const keys = [];
		if (played === 'as it is') {
			await key(KEY.up);
			await waitFor(inPlayerTop, 'Up to the top bar of the player', 5000);
			await key(KEY.down);
			await waitFor(`${inPlayer} && !${inPlayerTop}`, 'Down back to the video', 5000);
			keys.push('up: top bar', 'down: video');
		}
		for (const [code, name] of [[KEY.left, 'left'], [KEY.up, 'up'], [KEY.left, 'left']]) {
			await key(code);
			await sleep(200);
			if (!(await evaluate(inPlayer)) || !(await evaluate(`!!document.querySelector('[data-plex-player]')`))) throw new Error(`${name} took the focus out of the player`);
			keys.push(`${name}: in the player`);
		}
		await shot('07c-plex-player');
		await key(KEY.back);
		await waitFor(`!document.querySelector('[data-plex-player]')`, 'Back to close the player', 10000);
		if (played === 'as it is') {
			const deadline = Date.now() + 5000;
			while (Date.now() < deadline && !plexRequests('/:/timeline').some((r) => r.query.state === 'stopped')) await sleep(250);
			if (!plexRequests('/:/timeline').some((r) => r.query.state === 'stopped')) throw new Error('no stopped report');
		} else {
			const deadline = Date.now() + 5000;
			while (Date.now() < deadline && !plexRequests('/video/:/transcode/universal/stop').length) await sleep(250);
			if (!plexRequests('/video/:/transcode/universal/stop').length) throw new Error('the conversion was not stopped');
		}
		await waitFor(`!!document.querySelector('[data-plex-key="play"]')`, 'the film page again', 10000);
		await key(KEY.back);
		await waitFor(filmsShown, 'Back to the films page', 10000);
		await waitFor(inScreen('plex-grid'), 'the focus back in the films page', 10000);
		return {played, h264: h264 || 'no', timeline: plexRequests('/:/timeline').map((r) => r.query.state), keys};
	});

	await step('Plex: the server stops answering, the page says so with Retry, and comes back by itself once it answers', async () => {
		plex.fake.state.down = true;
		// Scrolled into view first: the page scrolls smoothly on some engines, and a click on the way lands on a poster
		await waitFor(centreOf('[aria-label="Refresh"]'), 'the Refresh button');
		await sleep(1000);
		await click(await waitFor(centreOf('[aria-label="Refresh"]'), 'the Refresh button'));
		await waitFor(`!!document.querySelector('[data-plex-screen="plex-grid"]')`, 'the films page still there', 2000);
		await waitFor(`!!document.querySelector('[data-plex-error]')`, 'the error line', 60000).catch((error) => {
			throw new Error(`${error.message}; last requests: ${plex.fake.requests().slice(-6).map((r) => `${r.method} ${r.path}${r.failed ? ' failed' : ''}`).join(', ')}`);
		});
		const said = await evaluate(`document.querySelector('[data-plex-error]').textContent`);
		await shot('07d-plex-down');
		if (!(await evaluate(leafByText('Retry')))) throw new Error('no Retry with the error');
		// The breaker of the server probes it by itself: the page comes back without a key once it answers
		plex.fake.state.down = false;
		await waitFor(`!document.querySelector('[data-plex-error]') && ${filmsShown}`, 'the films again once the server answers', 60000);
		return {said};
	});

	await step('Plex: a library of 1500 films, only the rows near the view hold posters, Down goes from row to row', async () => {
		plex.fake.state.films = fakePlex.madeUpFilms(1500);
		try {
			await click(await waitFor(centreOf('[aria-label="Refresh"]'), 'the Refresh button'));
			await waitFor(`document.querySelectorAll('[data-plex-row]').length > 200`, 'the rows of 1500 films', 30000);
			const rows = await evaluate(`document.querySelectorAll('[data-plex-row]').length`);
			const mounted = await evaluate(`document.querySelectorAll('[data-plex-key^="item:"]').length`);
			if (mounted >= 400) throw new Error(`${mounted} posters mounted for ${rows} rows`);
			const seen = [];
			for (let i = 0; i < 16; i++) {
				await key(KEY.down);
				await sleep(250);
				const at = await evaluate(focusedPoster);
				if (at) seen.push(at.row);
			}
			const last = seen[seen.length - 1] ?? -1;
			if (last < 10) throw new Error(`Down stopped at row ${last} (${seen.join(', ')})`);
			const after = await evaluate(`document.querySelectorAll('[data-plex-key^="item:"]').length`);
			if (after >= 400) throw new Error(`${after} posters mounted after Down`);
			return {rows, mounted, afterDown: after, lastRow: last};
		} finally {
			// The 60 films again, for the steps after this one
			plex.fake.state.films = fakePlex.madeUpFilms(60);
			await click(await waitFor(centreOf('[aria-label="Refresh"]'), 'the Refresh button')).catch(() => {});
			await waitFor(`document.querySelectorAll('[data-plex-row]').length < 30 && ${filmsShown}`, 'the 60 films again', 20000).catch(() => {});
		}
	});

	await step('Plex: a show down to an episode, Back on each screen', async () => {
		await key(KEY.back);
		await waitFor(hasText('Libraries'), 'the server page', 10000);
		await click(await waitFor(leafByText('Series'), 'the Series library'));
		await click(await waitFor(leafByText('A Made Up Show'), 'the show', 20000));
		await click(await waitFor(leafByText('Season 1'), 'its first season', 20000));
		await click(await waitFor(leafByText('Made Up Episode 1'), 'its first episode', 20000));
		await waitFor(hasText('S1 E1'), 'the episode page', 20000);
		await shot('08-plex-episode');
		for (const [text, what] of [['Made Up Episode 2', 'the episodes'], ['Season 2', 'the seasons'], ['A Made Up Show', 'the shows'], ['Libraries', 'the server page']]) {
			await key(KEY.back);
			await waitFor(hasText(text), `Back to ${what}`, 10000);
		}
		return {screens: 'show, seasons, episodes, episode'};
	});

	await step('Plex: Films across the servers, OK held on a poster opens its menu, the address form looks for servers on the network', async () => {
		await key(KEY.back);
		await waitFor(hasText('Sign out'), 'the Plex page with its servers', 10000);
		await click(await waitFor(leafByText('Films'), 'the Films tile'));
		// One film library on the servers: its films page at once
		await waitFor(filmsShown, 'the films page of the only film library', 20000);
		await waitFor(`(function () { var f = ${focusedPoster}; return !!f; })()`, 'the focus on a poster', 10000);
		// OK held about 0.85 s, as a remote repeats a held key
		await key(KEY.enter, {repeat: 14, gapMs: 60});
		await waitFor(`!!document.querySelector('[data-plex-held]')`, 'the menu of the poster', 5000);
		await sleep(300);
		if (await evaluate(`!!document.querySelector('[data-plex-screen="plex-item"]')`)) throw new Error('the release of the held OK opened the film page');
		const menu = await evaluate(`document.querySelector('[data-plex-held]').textContent`);
		await shot('08b-plex-held');
		await key(KEY.back);
		await waitFor(`!document.querySelector('[data-plex-held]') && ${filmsShown}`, 'Back to close the menu only', 5000);
		await key(KEY.back);
		await waitFor(hasText('Add a Plex server'), 'Back to the Plex page', 10000);
		await click(await waitFor(leafByText('Add a Plex server'), 'Add a Plex server'));
		// No Samsung Network API in this engine and an Immich server on 127.0.0.1: no home network to ask, so no scan field
		// (rather than "No Plex server found"), the address and Look up only
		await waitFor(hasText('Look up'), 'the add form', 20000);
		await sleep(500);
		if (await evaluate(`(${hasText('Found on the network')}) || (${hasText('No Plex server found on this network.')})`)) throw new Error('a scan field with no home network to ask');
		await shot('08c-plex-add');
		await key(KEY.back);
		await waitFor(hasText('Sign out'), 'Back to the Plex page', 10000);
		await click(await waitFor(leafByText('Test Plex'), 'the server'));
		await waitFor(hasText('Libraries'), 'the server page', 20000);
		return {menu};
	});

	await step('Plex: sign out forgets the server and its token on the TV', async () => {
		await key(KEY.back);
		await waitFor(hasText('Sign out'), 'the Plex page with its servers', 10000);
		await click(await waitFor(leafByText('Sign out'), 'Sign out'));
		await waitFor(`!!document.querySelector('[data-plex-key="sign-out-confirm"]')`, 'the question', 5000);
		await click(await waitFor(centreOf('[data-plex-key="sign-out-confirm"]'), 'Sign out, confirmed'));
		await waitFor(hasText('Signed out of Plex on this TV.'), 'the signed out line', 5000);
		const left = await evaluate(`(localStorage.getItem('immuch360_sources') || '').indexOf(${JSON.stringify(fakePlex.SERVER_TOKEN)}) >= 0`);
		if (left) throw new Error('the token is still kept');
		await shot('09-plex-signed-out');
		return {token: 'forgotten'};
	});

	await step('rail: Network shares (Plex); About page: Tizen lines, what Samsung TVs lack, no policy block, no DUID', async () => {
		if (!(await evaluate(leafByText('Network shares')))) throw new Error('the rail has no Network shares');
		await click(await waitFor(leafByText('About'), 'the About item of the rail'));
		await waitFor(hasText('Not yet on Samsung TVs'), 'the About page', 30000);
		await sleep(1500);
		// Each line of the page is a label and a value, two spans side by side
		const lines = await evaluate(`(function () {
			var out = {};
			var spans = document.querySelectorAll('span + span');
			for (var i = 0; i < spans.length; i++) {
				var label = spans[i].previousElementSibling;
				if (spans[i].parentNode.children.length === 2) out[label.textContent.trim()] = spans[i].textContent.trim();
			}
			return out;
		})()`);
		const want = {Immuch360: /^\d+\.\d+\.\d+ \(Immuch360T\.Immuch360\)$/, TV: /E2E-HEADLESS/, Tizen: /^6\.0$/, Panel: /^UHD, HDR no$/, AVPlay: /^no$/};
		for (const [label, pattern] of Object.entries(want)) {
			if (!pattern.test(lines[label] ?? '')) throw new Error(`About line ${label}: "${lines[label]}"`);
		}
		if (/policy:/.test(lines['Last errors'] ?? '')) throw new Error(`a policy block: ${lines['Last errors']}`);
		if (await evaluate(hasText('E2EDUIDNEVERSHOWN'))) throw new Error('the DUID shows');
		await shot('05-about');
		return {Tizen: lines.Tizen, Chromium: lines.Chromium, WebGL: lines.WebGL, 'Smart View': lines['Smart View'], 'JS memory': lines['JS memory'], 'Last errors': lines['Last errors']};
	});

	await step('policy: a locale file read from the package, no block during the run', async () => {
		const french = await evaluate(`new Promise(function (done) {
			var x = new XMLHttpRequest();
			x.open('GET', 'i18n/fr.json');
			x.onload = function () { try { done(Object.keys(JSON.parse(x.responseText)).length); } catch (e) { done('parse: ' + e.message); } };
			x.onerror = function () { done('error'); };
			x.send();
		})`);
		if (typeof french !== 'number' || french < 10) throw new Error(`i18n/fr.json: ${french}`);
		if (blocked.length) throw new Error(`blocked by the policy: ${blocked.join(' | ')}`);
		return {frenchKeys: french, policy};
	});

	await step('remote keys asked for, Back on the first screen closes the app', async () => {
		const {registered, exits} = await calls();
		for (const name of ['ChannelUp', 'ChannelDown', 'MediaPlayPause', 'ColorF2Yellow', 'ColorF3Blue', 'Info']) {
			if (registered.indexOf(name) < 0) throw new Error(`${name} was not asked for (${registered.join(', ')})`);
		}
		for (const name of ['VolumeUp', '0', 'Exit']) if (registered.indexOf(name) >= 0) throw new Error(`${name} was asked for`);
		if (exits !== 0) throw new Error('the app closed before Back');
		await key(KEY.back);
		await waitFor(`window.__tizenCalls.exits === 1`, 'Back to close the app', 5000);
		return {registered: registered.length};
	});

	results.push({step: 'labels: no text of the app cut or off the screen on the pages above (fit.mjs)', ok: cut.length === 0, detail: cut.length ? cut.slice(0, 40) : undefined});
	log(`${cut.length ? 'FAIL' : 'ok  '} labels: no text of the app cut or off the screen on the pages above${cut.length ? `: ${JSON.stringify(cut.slice(0, 40))}` : ''}`);
	const known = (text) => KNOWN_EXCEPTIONS.some(({pattern}) => pattern.test(text));
	const unexpected = exceptions.filter((text) => !known(text));
	results.push({
		step: 'no uncaught exception in the page',
		ok: unexpected.length === 0,
		detail: unexpected.length ? unexpected.slice(0, 5) : exceptions.length ? `${exceptions.length} known` : undefined,
	});
	log(`${unexpected.length ? 'FAIL' : 'ok  '} no uncaught exception in the page${unexpected.length ? `: ${JSON.stringify(unexpected.slice(0, 5))}` : ''}`);
	devtools.close();
	browser.child.kill('SIGKILL');
	if (fake) await fake.close();
	await plex.close();
	rmSync(page, {recursive: true, force: true});
	rmSync(profile, {recursive: true, force: true});
	return browser.version;
}

let engine = '?';
try {
	engine = await main();
} catch (error) {
	results.push({step: 'start', ok: false, detail: String(error.message ?? error)});
	log(`FAIL start: ${error.message ?? error}`);
}
const failed = results.filter((result) => !result.ok);
writeFileSync(join(OUT, 'results.json'), JSON.stringify({label: LABEL, engine, server: SERVER ? 'given' : 'fake', results}, null, 1) + '\n');
log(`${results.length - failed.length} of ${results.length} steps passed; screenshots and results.json in ${OUT}`);
process.exit(failed.length ? 1 : 0);
