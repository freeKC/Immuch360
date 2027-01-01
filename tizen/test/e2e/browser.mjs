// The headless Chromium of the end to end tests of the Samsung TV app (run.mjs, labels.mjs): the package folder loaded
// from file:// as the TV does, the engine started and driven through the DevTools protocol with Node's own WebSocket
// (current Playwright does not drive Chromium 69), and the helpers both tests drive the page with.

import {execFileSync, spawn} from 'node:child_process';
import {cpSync, mkdtempSync, readFileSync, writeFileSync} from 'node:fs';
import {createServer} from 'node:net';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {setTimeout as sleep} from 'node:timers/promises';

// The mark of the store package in index.html (tizen/tools/build-wgt.mjs, STORE_META)
export const STORE_META = '<meta name="immuch360-build" content="samsung-store">';

export const KEY = {enter: 13, left: 37, up: 38, right: 39, down: 40, back: 10009, channelUp: 427, channelDown: 428, playPause: 10252, rewind: 412, fastForward: 417, yellow: 405, imeDone: 65376};
const KEY_NAME = {13: 'Enter', 37: 'ArrowLeft', 38: 'ArrowUp', 39: 'ArrowRight', 40: 'ArrowDown'};

export function freePort() {
	return new Promise((done, fail) => {
		const server = createServer();
		server.on('error', fail);
		server.listen(0, '127.0.0.1', () => {
			const {port} = server.address();
			server.close(() => done(port));
		});
	});
}

/**
 * The page as the TV gets it: a copy of the folder, the policy of config.xml as a meta tag. store says whether the
 * folder must be the Samsung store package (it fails at once when it is not the package it was told).
 */
export function preparePage(wgt, store) {
	const page = mkdtempSync(join(tmpdir(), 'immuch360-e2e-page-'));
	cpSync(wgt, page, {recursive: true});
	const config = readFileSync(join(page, 'config.xml'), 'utf8');
	const policy = /<tizen:content-security-policy>([^<]+)<\/tizen:content-security-policy>/.exec(config);
	if (!policy) throw new Error('config.xml has no content security policy');
	const version = /<widget\b[^>]*\sversion="([^"]+)"/.exec(config)?.[1] ?? '?';
	const html = readFileSync(join(page, 'index.html'), 'utf8');
	if (!html.includes('<head>')) throw new Error('index.html has no <head>');
	const isStore = html.includes(STORE_META);
	if (isStore !== store) throw new Error(isStore ? 'the folder is the Samsung store package: give --store' : 'the folder is not the Samsung store package, and --store was given');
	writeFileSync(join(page, 'index.html'), html.replace('<head>', `<head><meta http-equiv="Content-Security-Policy" content="${policy[1]}">`));
	return {page, policy: policy[1], version};
}

export class DevTools {
	constructor(url) {
		this.socket = new WebSocket(url);
		this.next = 0;
		this.pending = new Map();
		this.listeners = [];
	}

	open() {
		return new Promise((done, fail) => {
			this.socket.onopen = () => done();
			this.socket.onerror = (event) => fail(new Error(`DevTools socket: ${event.message ?? 'error'}`));
			this.socket.onmessage = (event) => {
				const message = JSON.parse(event.data);
				if (message.id && this.pending.has(message.id)) {
					const {resolveCall, rejectCall, method} = this.pending.get(message.id);
					this.pending.delete(message.id);
					if (message.error) rejectCall(new Error(`${method}: ${message.error.message}`));
					else resolveCall(message.result);
				} else for (const listener of this.listeners) listener(message);
			};
		});
	}

	send(method, params = {}) {
		const id = ++this.next;
		this.socket.send(JSON.stringify({id, method, params}));
		return new Promise((resolveCall, rejectCall) => this.pending.set(id, {resolveCall, rejectCall, method}));
	}

	on(listener) {
		this.listeners.push(listener);
	}

	close() {
		this.socket.close();
	}
}

/** Starts the engine at the size of a TV screen (1920 x 1080 unless told), its DevTools port on a free port */
export async function launch(chrome, profile, {width = 1920, height = 1080} = {}) {
	const version = execFileSync(chrome, ['--version'], {encoding: 'utf8'}).trim();
	const major = Number(/(\d+)\.\d+\.\d+/.exec(version)?.[1] ?? 0);
	const port = await freePort();
	const flags = [
		'--headless',
		`--remote-debugging-port=${port}`,
		`--user-data-dir=${profile}`,
		'--no-sandbox',
		'--no-first-run',
		'--no-default-browser-check',
		`--window-size=${width},${height}`,
		'--hide-scrollbars',
		'--mute-audio',
		'--lang=en-US',
		'--autoplay-policy=no-user-gesture-required',
		'--allow-file-access-from-files',
		'--disable-web-security',
		// The fake Plex Media Server and plex.tv of the Plex steps answer over HTTPS with a throwaway certificate
		'--ignore-certificate-errors',
		'--disable-dev-shm-usage',
		'--disable-background-timer-throttling',
		'--disable-renderer-backgrounding',
		// WebGL without a GPU: SwiftShader, named differently before and after ANGLE took over
		...(major >= 100 ? ['--use-angle=swiftshader', '--enable-unsafe-swiftshader'] : ['--use-gl=swiftshader']),
		'about:blank',
	];
	// Headless Chromium takes its language from the environment, not from --lang: English, whatever the host's
	const child = spawn(chrome, flags, {stdio: ['ignore', 'ignore', 'pipe'], env: {...process.env, LANG: 'en_US.UTF-8', LANGUAGE: 'en_US:en'}});
	let stderr = '';
	child.stderr.on('data', (part) => (stderr = (stderr + part).slice(-4000)));
	const deadline = Date.now() + 30000;
	while (Date.now() < deadline) {
		if (child.exitCode !== null) throw new Error(`${version} exited (${child.exitCode}): ${stderr.trim().split('\n').slice(-3).join(' | ')}`);
		try {
			const targets = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
			const page = targets.find((target) => target.type === 'page');
			if (page) return {child, version, major, socketUrl: page.webSocketDebuggerUrl};
		} catch {
			// not listening yet
		}
		await sleep(250);
	}
	child.kill('SIGKILL');
	throw new Error(`${version} did not open its DevTools port in 30 s: ${stderr.trim().split('\n').slice(-3).join(' | ')}`);
}

/** The helpers that drive the page: expressions run in it, the remote's keys, the pointer, screenshots into out */
export function pageTools(devtools, out) {
	const evaluate = async (expression) => {
		const reply = await devtools.send('Runtime.evaluate', {expression, returnByValue: true, awaitPromise: true});
		if (reply.exceptionDetails) throw new Error(`in the page: ${(reply.exceptionDetails.exception && reply.exceptionDetails.exception.description) || reply.exceptionDetails.text}`);
		return reply.result.value;
	};
	const waitFor = async (expression, what, timeoutMs = 30000) => {
		const deadline = Date.now() + timeoutMs;
		let last = null;
		while (Date.now() < deadline) {
			try {
				last = await evaluate(expression);
				if (last) return last;
			} catch (error) {
				last = error.message;
			}
			await sleep(250);
		}
		throw new Error(`waited ${timeoutMs / 1000} s for ${what}${last ? ` (last: ${String(last).slice(0, 200)})` : ''}`);
	};
	const key = async (keyCode, {repeat = 1, gapMs = 60} = {}) => {
		const name = KEY_NAME[keyCode] ?? '';
		for (let i = 0; i < repeat; i++) {
			await devtools.send('Input.dispatchKeyEvent', {type: 'rawKeyDown', windowsVirtualKeyCode: keyCode, nativeVirtualKeyCode: keyCode, key: name, code: name, autoRepeat: i > 0});
			if (i + 1 < repeat) await sleep(gapMs);
		}
		await devtools.send('Input.dispatchKeyEvent', {type: 'keyUp', windowsVirtualKeyCode: keyCode, nativeVirtualKeyCode: keyCode, key: name, code: name});
		await sleep(150);
	};
	const click = async ({x, y}) => {
		for (const type of ['mouseMoved', 'mousePressed', 'mouseReleased']) {
			await devtools.send('Input.dispatchMouseEvent', {type, x, y, button: type === 'mouseMoved' ? 'none' : 'left', clickCount: type === 'mouseMoved' ? 0 : 1});
		}
		await sleep(200);
	};
	// The centre of the first visible element whose own text is text (plain ES2017: the page may be Chromium 69)
	const leafByText = (text) => `(function () {
		var all = document.querySelectorAll('body *');
		for (var i = 0; i < all.length; i++) {
			var e = all[i];
			if (e.children.length === 0 && e.textContent.trim() === ${JSON.stringify(text)}) {
				var r = e.getBoundingClientRect();
				if (r.width > 0 && r.height > 0 && r.left >= 0 && r.left < window.innerWidth) return {x: r.left + r.width / 2, y: r.top + r.height / 2};
			}
		}
		return null;
	})()`;
	const centreOf = (selector) => `(function () {
		var e = document.querySelector(${JSON.stringify(selector)});
		if (!e) return null;
		e.scrollIntoView({block: 'center'});
		var r = e.getBoundingClientRect();
		return r.width > 0 ? {x: r.left + r.width / 2, y: r.top + r.height / 2} : null;
	})()`;
	const hasText = (text) => `document.body.innerText.indexOf(${JSON.stringify(text)}) >= 0`;
	// A PNG of the screen (or of clip), written to out as name.png when a name is given; format jpeg writes name.jpg
	const shot = async (name, clip, {format = 'png', quality} = {}) => {
		const params = {format, ...(quality ? {quality} : {}), ...(clip ? {clip: {...clip, scale: 1}} : {})};
		const {data} = await devtools.send('Page.captureScreenshot', params);
		const image = Buffer.from(data, 'base64');
		if (name) writeFileSync(join(out, `${name}.${format === 'jpeg' ? 'jpg' : 'png'}`), image);
		return image;
	};
	// Text into the focused field: insertText, or a key event a character where the protocol lacks it (Chromium 69)
	const typeText = async (value) => {
		try {
			await devtools.send('Input.insertText', {text: value});
			return;
		} catch (error) {
			if (!/wasn't found|not found/i.test(error.message)) throw error;
		}
		for (const character of value) {
			await devtools.send('Input.dispatchKeyEvent', {type: 'keyDown', text: character, unmodifiedText: character, key: character});
			await devtools.send('Input.dispatchKeyEvent', {type: 'keyUp', key: character});
		}
	};
	// The text fields of Sandstone are buttons that open a keyboard popup; those of the open tab, in order
	const fieldAt = (index) => `(function () {
		var all = document.querySelectorAll('[role="button"][aria-label$="Input field"]');
		var shown = [];
		for (var i = 0; i < all.length; i++) {
			var r = all[i].getBoundingClientRect();
			if (r.width > 0 && r.height > 0 && r.left >= 0 && r.left < window.innerWidth) shown.push({x: r.left + r.width / 2, y: r.top + r.height / 2});
		}
		return shown[${index}] || null;
	})()`;
	const typeInto = async (index, value, what) => {
		const at = await waitFor(fieldAt(index), `the ${what} field`);
		await click(at);
		await waitFor(`document.activeElement && document.activeElement.tagName === 'INPUT'`, `the keyboard of the ${what} field`, 10000);
		await typeText(value);
		// The Done key of the Samsung keyboard (65376) takes the text and closes the popup
		await key(KEY.imeDone);
		await waitFor(`!document.activeElement || document.activeElement.tagName !== 'INPUT'`, `the ${what} popup to close on Done`, 10000);
	};
	return {evaluate, waitFor, key, click, leafByText, centreOf, hasText, shot, typeText, fieldAt, typeInto};
}
