// When a video plays from the stream the Immich server converts while it plays, in which size, and what the TV asks of
// the server (src/immuch360/video/realtime.ts, src/api/realtime.ts). The answers of the server are those measured on
// Immich 3.4.3 and 4.0.1 on 1 January 2027 (issue 17).

import {test, describe, beforeEach, afterEach} from 'node:test';
import assert from 'node:assert/strict';
import {APIClient} from '../../src/api/client.ts';
import {ImmichRepository} from '../../src/api/ImmichRepository.ts';
import {AuthMethod} from '../../src/api/types.ts';
import {
	VARIANT_CAP,
	cameSlowly,
	chooseConversion,
	chooseVariants,
	conversionSetting,
	nextWaitState,
	noteStreamFailure,
	resetConversions,
	sessionIdOf,
	setConversionSetting,
	setVideoChoice,
	streamFailedFor,
	videoChoice,
	videoKind,
} from '../../src/immuch360/video/realtime.ts';

const upright = {orientation: '6', projectionType: null, originalFileName: '20261112_161500.mp4', width: 3840, height: 2160};
const flat = {...upright, orientation: '1'};
// A Samsung TV, the default setting, a server with the function on
const samsung = {
	setting: 'auto',
	supported: true,
	offer: 'on',
	offerLate: false,
	details: upright,
	video360: false,
	tvCannotTurn: true,
	tooLarge: false,
	failed: false,
	choice: null,
	streamFailed: false,
};
const lg = {...samsung, tvCannotTurn: false};
const plays = (input) => {
	const {plays: version, reason, available} = chooseConversion(input);
	return [version, reason, available];
};

describe('by itself, the setting on "Automatic"', () => {
	test('an upright video (orientation 6 or 8) on a Samsung TV: the stream; any other orientation: the original, with the button', () => {
		assert.deepEqual(plays(samsung), ['converted', 'turn', true]);
		assert.deepEqual(plays({...samsung, details: {...upright, orientation: 8}}), ['converted', 'turn', true]);
		for (const orientation of ['1', '3', null]) assert.deepEqual(plays({...samsung, details: {...upright, orientation}}), ['original', null, true]);
	});

	test('an upright video on an LG TV keeps its player, as today', () => {
		assert.deepEqual(plays(lg), ['original', null, true]);
	});

	test('a video past the decoders, or one that failed: the stream, on both TVs; once only', () => {
		for (const tv of [samsung, lg]) {
			// Past the decoders the original does not start: no button back to it
			assert.deepEqual(plays({...tv, details: flat, tooLarge: true}), ['converted', 'tooLarge', false]);
			assert.deepEqual(plays({...tv, details: flat, tooLarge: true, offerLate: true}), ['converted', 'tooLarge', false]);
			assert.deepEqual(plays({...tv, details: flat, failed: true}), ['converted', 'failed', true]);
			assert.deepEqual(plays({...tv, details: flat, failed: true, streamFailed: true}), ['original', null, true]);
			assert.deepEqual(plays({...tv, details: flat, tooLarge: true, streamFailed: true}), ['original', null, true]);
		}
		assert.deepEqual(plays({...samsung, streamFailed: true}), ['original', null, true]);
	});

	test('a server with the function off, without it, or silent: the original, no button, nothing waits', () => {
		for (const offer of ['off', 'absent', 'unknown']) {
			for (const more of [{}, {failed: true}, {tooLarge: true}, {setting: 'always'}, {details: undefined}]) assert.deepEqual(plays({...samsung, offer, ...more}), ['original', null, false], `${offer} ${JSON.stringify(more)}`);
		}
	});

	test('a TV without Media Source: the original, no button', () => {
		assert.deepEqual(plays({...samsung, supported: false}), ['original', null, false]);
	});

	test('a video waits for the server and its details only where they decide, and not past the time given', () => {
		assert.equal(chooseConversion({...samsung, offer: undefined}).plays, 'wait');
		assert.equal(chooseConversion({...samsung, details: undefined}).plays, 'wait');
		assert.equal(chooseConversion({...lg, offer: undefined, details: undefined}).plays, 'original');
		assert.equal(chooseConversion({...lg, setting: 'always', offer: undefined}).plays, 'wait');
		assert.equal(chooseConversion({...lg, failed: true, details: undefined}).plays, 'wait');
		assert.equal(chooseConversion({...samsung, offer: undefined, offerLate: true}).plays, 'original');
		// The late word of the server brings the button, and does not move a video that plays
		assert.deepEqual(plays({...samsung, offerLate: true}), ['original', null, true]);
	});

	test('details that could not be read: the original', () => {
		assert.deepEqual(plays({...samsung, details: null}), ['original', null, false]);
	});
});

describe('the choice of the user', () => {
	test('"Always": every flat video, on both TVs; "Only when I ask": none by itself, and the button stays', () => {
		for (const tv of [samsung, lg]) {
			assert.deepEqual(plays({...tv, setting: 'always', details: flat}), ['converted', 'always', true]);
			for (const more of [{}, {failed: true}, {tooLarge: true}, {streamFailed: true}]) assert.deepEqual(plays({...tv, setting: 'ask', ...more}), ['original', null, true], JSON.stringify(more));
			assert.deepEqual(plays({...tv, setting: 'ask', choice: 'converted'}), ['converted', 'chosen', true]);
			// Past the decoders there is nothing to go back to
			assert.deepEqual(plays({...tv, setting: 'ask', choice: 'converted', tooLarge: true}), ['converted', 'chosen', false]);
			// Nothing waits for the server either
			assert.equal(chooseConversion({...tv, setting: 'ask', failed: true, offer: undefined, details: undefined}).plays, 'original');
		}
	});

	test('the viewer offers the button to a video that waits, except with "Only when I ask" and for a guess', () => {
		const offers = (more) => chooseConversion({...lg, details: flat, ...more}).offers;
		assert.equal(offers({}), true);
		assert.equal(offers({setting: 'ask'}), false);
		assert.equal(offers({details: {...flat, height: 1920}}), false);
	});

	test('the button goes before the rules, both ways; an original that then fails still gets the stream', () => {
		assert.deepEqual(plays({...samsung, choice: 'original'}), ['original', null, true]);
		assert.deepEqual(plays({...samsung, setting: 'always', choice: 'original'}), ['original', null, true]);
		assert.deepEqual(plays({...lg, details: flat, choice: 'converted'}), ['converted', 'chosen', true]);
		assert.deepEqual(plays({...samsung, choice: 'original', failed: true}), ['converted', 'failed', true]);
	});

	test('the button is kept for the video in this session; choosing the stream again forgets that it failed', () => {
		resetConversions();
		assert.equal(videoChoice('v'), null);
		setVideoChoice('v', 'converted');
		assert.equal(videoChoice('v'), 'converted');
		noteStreamFailure('v');
		assert.equal(videoChoice('v'), null);
		assert.equal(streamFailedFor('v'), true);
		setVideoChoice('v', 'converted');
		assert.equal(streamFailedFor('v'), false);
		resetConversions();
		assert.equal(videoChoice('v'), null);
	});

	test('the setting is kept on the TV, "auto" without one or with one of another version', () => {
		const kept = new Map();
		globalThis.window = {localStorage: {getItem: (k) => kept.get(k) ?? null, setItem: (k, v) => kept.set(k, v)}};
		try {
			assert.equal(conversionSetting(), 'auto');
			setConversionSetting('ask');
			assert.equal(conversionSetting(), 'ask');
			setConversionSetting('auto');
			assert.equal(conversionSetting(), 'auto');
			// "Never" of the first builds
			kept.set('immuch360_video_conversion', 'never');
			assert.equal(conversionSetting(), 'ask');
			kept.set('immuch360_video_conversion', 'sometimes');
			assert.equal(conversionSetting(), 'auto');
		} finally {
			delete globalThis.window;
		}
	});
});

describe('a video known to be a panorama keeps its original, whatever the setting', () => {
	const cases = {
		'the projection the server read': {projectionType: 'EQUIRECTANGULAR', width: 5760, height: 2880},
		'the same under any name, and with a flag to turn it': {projectionType: 'equirectangular', orientation: '6'},
		'another projection': {projectionType: 'CUBEMAP'},
		'a raw file of a 360° camera': {originalFileName: 'VID_20261112_161500_00_001.insv'},
	};
	for (const [name, more] of Object.entries(cases)) {
		test(name, () => {
			const details = {...flat, ...more};
			assert.equal(videoKind(details), 'panorama');
			for (const change of [{}, {setting: 'always'}, {failed: true}, {tooLarge: true}, {choice: 'converted'}]) assert.deepEqual(plays({...samsung, details, ...change}), ['original', null, false]);
		});
	}

	test('the timeline says 360°: nothing waits for the details', () => {
		assert.deepEqual(plays({...samsung, setting: 'always', video360: true, details: undefined}), ['original', null, false]);
	});
});

describe('a video that only looks like a 360° or 3D one: nothing by itself, the button and "Always" convert it', () => {
	const cases = {
		'a 2:1 frame, as a phone that films in 18:9': {width: 2160, height: 1080},
		'a 360 name on a frame no phone has': {originalFileName: 'glaciers_360.mp4', width: 3600, height: 1920},
		'a 360 name without a size': {originalFileName: 'glaciers_360.mp4', width: null, height: null},
		'a VR180 name': {originalFileName: 'garden_vr180.mp4'},
		'a 3D name, in any frame': {originalFileName: 'garden 3D.mp4'},
	};
	for (const [name, more] of Object.entries(cases)) {
		test(name, () => {
			const details = {...flat, ...more};
			assert.equal(videoKind(details), 'guessed');
			for (const tv of [samsung, lg]) {
				for (const change of [{}, {failed: true}, {tooLarge: true}]) assert.deepEqual(plays({...tv, details, ...change}), ['original', null, true]);
				assert.deepEqual(plays({...tv, details, setting: 'always'}), ['converted', 'always', true]);
				assert.deepEqual(plays({...tv, details, choice: 'converted'}), ['converted', 'chosen', true]);
			}
		});
	}

	test('filmed upright by a phone in 18:9 (2160 x 1080, orientation 6): no panorama has that flag, the stream by itself on a Samsung TV', () => {
		for (const orientation of ['6', 8]) {
			const details = {...upright, orientation, width: 2160, height: 1080};
			assert.equal(videoKind(details), 'ordinary');
			assert.deepEqual(plays({...samsung, details}), ['converted', 'turn', true]);
			assert.deepEqual(plays({...lg, details}), ['original', null, true]);
			assert.deepEqual(plays({...samsung, details, setting: 'ask'}), ['original', null, true]);
		}
		// Upside down is no quarter turn
		assert.equal(videoKind({...flat, orientation: '3', width: 2160, height: 1080}), 'guessed');
	});
});

describe('an ordinary video', () => {
	test('a 360 or pano name on the frame of a phone', () => {
		for (const [width, height] of [[1920, 1080], [3840, 2160], [1080, 1920], [1440, 1080]]) {
			const details = {...flat, originalFileName: 'pano_360.mp4', width, height};
			assert.equal(videoKind(details), 'ordinary');
			assert.deepEqual(plays({...samsung, details, failed: true}), ['converted', 'failed', true]);
		}
	});

	test('a flat projection said by the file', () => {
		assert.equal(videoKind({...flat, projectionType: 'RECTILINEAR'}), 'ordinary');
	});

	test('the names of phones', () => {
		for (const originalFileName of ['20261112_161500.mp4', 'IMG_3D41.MOV', 'PXL_20261112_151500360.mp4', 'IMG_1360.MOV']) assert.equal(videoKind({...flat, originalFileName}), 'ordinary', originalFileName);
	});
});

describe('the size of the stream', () => {
	// The variants Immich announces for an upright 4K video, lowest bitrate first as hls.js gives them
	const v = (width, height, bitrate, videoCodec) => ({width, height, bitrate, videoCodec});
	const uprightVariants = [
		v(480, 852, 1620000, 'hvc1.1.6.L90.B0'),
		v(480, 852, 3375000, 'avc1.64001f'),
		v(720, 1280, 3375000, 'hvc1.1.6.L93.B0'),
		v(1080, 1920, 6075000, 'hvc1.1.6.L120.B0'),
		v(720, 1280, 6750000, 'avc1.64001f'),
		v(1080, 1920, 10800000, 'avc1.640028'),
	];
	const turned = uprightVariants.map(({width, height, bitrate, videoCodec}) => v(height, width, bitrate, videoCodec));

	test('H.264 only: an upright video starts with 720 x 1280, a landscape one with 1920 x 1080, the lower ones kept for a slow link', () => {
		assert.deepEqual(chooseVariants(uprightVariants), [4, 1]);
		assert.deepEqual(chooseVariants(turned), [5, 4, 1]);
	});

	test('the cap is a value', () => {
		assert.deepEqual(VARIANT_CAP, {landscape: 1080, upright: 720});
		assert.deepEqual(chooseVariants(uprightVariants, {landscape: 1080, upright: 1080}), [5, 4, 1]);
		assert.deepEqual(chooseVariants(uprightVariants, {landscape: 1080, upright: 480}), [1]);
	});

	test('a lower one only when a segment came slower than it plays, the start of the conversion aside', () => {
		// The first segment of Immich came after 1.1 s, the next ones in a few milliseconds
		assert.equal(cameSlowly({start: 0, first: 1100, end: 1200}, 2, true), false);
		assert.equal(cameSlowly({start: 0, first: 2500, end: 2600}, 2, true), false);
		assert.equal(cameSlowly({start: 0, first: 5, end: 60}, 2, false), false);
		// 1.7 MB of 720 x 1280 on a link of 3 Mb/s
		assert.equal(cameSlowly({start: 0, first: 40, end: 4500}, 2, false), true);
		assert.equal(cameSlowly({start: 0, first: 2500, end: 2600}, 2, false), true);
	});

	test('no H.264: HEVC, else the first codec offered; everything above the cap: the smallest; nothing: nothing', () => {
		assert.deepEqual(chooseVariants(uprightVariants.filter(({videoCodec}) => videoCodec.startsWith('hvc1'))), [1, 0]);
		assert.deepEqual(chooseVariants([v(480, 852, 1350000, 'av01.0.04M.08'), v(720, 1280, 2700000, 'av01.0.05M.08')]), [1, 0]);
		assert.deepEqual(chooseVariants([v(1440, 2560, 18900000, 'avc1.640032'), v(2160, 3840, 33750000, 'avc1.640033')]), [0]);
		assert.deepEqual(chooseVariants([]), []);
	});
});

describe('a video that waits again and again', () => {
	// The viewer looks once a second; one look a character: a second of play (.), a second without progress (w), a
	// second paused (p), a seek (s)
	const watch = (looks) => {
		let at = 0;
		let currentTime = 10;
		let state = nextWaitState(null, {at, currentTime, paused: false});
		for (const look of looks) {
			at += 1000;
			if (look === '.') currentTime += 1;
			if (look === 's') currentTime += 30;
			state = nextWaitState(state, {at, currentTime, paused: look === 'p'});
			if (state.slow) return at / 1000;
		}
		return null;
	};

	test('three waits of more than two seconds within a minute of play', () => {
		assert.equal(watch('....www....www....www'), 20);
		assert.equal(watch('....www....www.........'), null);
	});

	test('a shorter wait does not count, a long one counts once', () => {
		assert.equal(watch('..w..w..w..w..w..'), null);
		assert.equal(watch('..wwwwwwwwwwwwwwwwwwwwwwwwwwwww'), null);
	});

	test('the wait after a seek does not count, forwards or backwards, nor while the player says it seeks', () => {
		assert.equal(watch('..swww..swww..swww..swww..'), null);
		let state = nextWaitState(null, {at: 0, currentTime: 50, paused: false});
		for (let i = 1; i < 20; i++) state = nextWaitState(state, {at: i * 1000, currentTime: i % 5 === 1 ? 50 - i : state.currentTime, paused: false});
		assert.equal(state.waits.length, 0);
		state = nextWaitState(null, {at: 0, currentTime: 50, paused: false});
		for (let i = 1; i < 10; i++) state = nextWaitState(state, {at: i * 1000, currentTime: 50, paused: false, seeking: true});
		assert.equal(state.waits.length, 0);
	});

	test('a pause is no wait, and does not use up the minute', () => {
		assert.equal(watch('..ppppp..ppppp..ppppp..'), null);
		assert.equal(watch(`..www..${'p'.repeat(90)}..www..www`), 2 + 3 + 2 + 90 + 2 + 3 + 2 + 2);
	});

	test('waits more than a minute of play apart do not add up', () => {
		const minute = '.'.repeat(40);
		assert.equal(watch(`www${minute}www${minute}www${minute}www`), null);
	});
});

describe('what the TV asks of the server', () => {
	const SESSION = '1d3fda13-b37a-4500-8f64-72a01279046f';
	let calls;
	let answers;
	let realFetch;
	beforeEach(() => {
		calls = [];
		answers = {};
		realFetch = globalThis.fetch;
		globalThis.fetch = async (url, options = {}) => {
			calls.push({url, method: options.method ?? 'GET', headers: options.headers ?? {}, keepalive: options.keepalive});
			const answer = answers[new URL(url).pathname];
			if (answer instanceof Error) throw answer;
			return answer ? new Response(answer.body ?? null, {status: answer.status ?? 200}) : new Response('', {status: 404});
		};
	});
	afterEach(() => {
		globalThis.fetch = realFetch;
	});
	const realtime = (auth = {method: AuthMethod.API_KEY, apiKey: 'k3y'}) => new ImmichRepository(new APIClient({baseUrl: 'http://nas:2283', ...auth})).realtime;
	const features = (body, status) => (answers['/api/server/features'] = {body: JSON.stringify(body), status});

	test('GET /server/features: on, off, a server before 3.0.0 that does not know it', async () => {
		features({realtimeTranscoding: true});
		assert.equal(await realtime().offer(), 'on');
		features({realtimeTranscoding: false});
		assert.equal(await realtime().offer(), 'off');
		features({smartSearch: true});
		assert.equal(await realtime().offer(), 'absent');
		features({}, 404);
		assert.equal(await realtime().offer(), 'absent');
		features({}, 500);
		assert.equal(await realtime().offer(), 'unknown');
	});

	test('the answer serves for a minute, then it is asked again; at once when asked afresh or after no answer', async (t) => {
		t.mock.timers.enable({apis: ['Date'], now: 1000});
		features({realtimeTranscoding: false});
		const source = realtime();
		assert.equal(source.known(), null);
		await source.offer();
		await source.offer();
		assert.equal(calls.length, 1);
		assert.equal(source.known(), 'off');
		features({realtimeTranscoding: true});
		assert.equal(await source.offer(true), 'on');
		t.mock.timers.tick(60000);
		await source.offer();
		assert.equal(calls.length, 3);
		features({}, 500);
		assert.equal(await source.offer(true), 'unknown');
		await source.offer();
		assert.equal(calls.length, 5);
	});

	test('the key goes on every address of the stream, once, and never to another server', () => {
		const source = realtime();
		const main = source.playlistUrl('a1');
		assert.equal(main, 'http://nas:2283/api/assets/a1/video/stream/main.m3u8');
		assert.equal(source.authorize(main), `${main}?apiKey=k3y`);
		// The addresses of the playlists are relative, and lose the query of the playlist
		const segment = new URL(`${SESSION}/5/seg_3.m4s`, source.authorize(main)).href;
		assert.equal(segment.includes('k3y'), false);
		assert.equal(source.authorize(segment), `http://nas:2283/api/assets/a1/video/stream/${SESSION}/5/seg_3.m4s?apiKey=k3y`);
		assert.equal(source.authorize(source.authorize(segment)), source.authorize(segment));
		assert.equal(source.authorize('http://elsewhere/api/x.m4s'), 'http://elsewhere/api/x.m4s');
		assert.equal(source.authorize('http://nas:2283.elsewhere/api/x.m4s'), 'http://nas:2283.elsewhere/api/x.m4s');
		assert.equal(realtime({method: AuthMethod.USER_CREDENTIALS, accessToken: 'a+b'}).authorize(main), `${main}?sessionKey=a%2Bb`);
	});

	test('the key goes on the addresses of the playlists however the server was typed: capitals, the usual port', () => {
		for (const typed of [
			'http://NAS:2283',
			'HTTP://nas:2283',
			'http://nas:80',
			'https://Photos.example.com',
			'https://photos.example.com:443/',
			'https://photos.example.com/Immich',
			'https://Photos.example.com:443/Immich/api',
			'http://192.168.1.5:2283',
			'http://[FE80::1]:2283',
		]) {
			const source = realtime({baseUrl: typed, method: AuthMethod.API_KEY, apiKey: 'k3y'});
			const main = source.playlistUrl('a1');
			assert.equal(source.authorize(main), `${main}?apiKey=k3y`, typed);
			// hls.js resolves the variants against the address the browser says it read
			const variant = new URL(`${SESSION}/5/playlist.m3u8`, new URL(main).href).href;
			assert.equal(source.authorize(variant), `${variant}?apiKey=k3y`, typed);
		}
	});

	test('never to another server, port, scheme or path, whatever the form', () => {
		const given = (typed, url) => realtime({baseUrl: typed, method: AuthMethod.API_KEY, apiKey: 'k3y'}).authorize(url) !== url;
		assert.equal(given('http://NAS:2283', 'http://nas:2283/api/x.m4s'), true);
		for (const url of [
			'http://nas/api/x.m4s',
			'http://nas:2284/api/x.m4s',
			'https://nas:2283/api/x.m4s',
			'http://nas.elsewhere:2283/api/x.m4s',
			'http://nas:2283@elsewhere/api/x.m4s',
			'http://nas:2283/apix/x.m4s',
			'http://nas:2283/api/../x.m4s',
			'not an address',
		]) assert.equal(given('http://NAS:2283', url), false, url);
	});

	test('a server typed with http that answers from https on the usual ports gets the key; not the other way, nor on other ports', () => {
		const given = (typed, url) => realtime({baseUrl: typed, method: AuthMethod.API_KEY, apiKey: 'k3y'}).authorize(url) !== url;
		assert.equal(given('http://Photos.example.com', 'https://photos.example.com/api/x.m4s'), true);
		assert.equal(given('https://photos.example.com', 'http://photos.example.com/api/x.m4s'), false);
		assert.equal(given('http://photos.example.com', 'https://login.example.com/api/x.m4s'), false);
		assert.equal(given('http://photos.example.com:2283', 'https://photos.example.com/api/x.m4s'), false);
		assert.equal(given('http://photos.example.com', 'https://photos.example.com:8443/api/x.m4s'), false);
	});

	test('the session is named in the addresses of its variants, and ended with DELETE, also while the page closes', async () => {
		assert.equal(sessionIdOf(`http://nas:2283/api/assets/a1/video/stream/${SESSION}/5/playlist.m3u8`), SESSION);
		assert.equal(sessionIdOf('http://nas:2283/api/assets/a1/video/stream/main.m3u8'), null);
		const path = `/api/assets/a1/video/stream/${SESSION}`;
		answers[path] = {status: 204};
		realtime().end('a1', SESSION);
		// An engine that refuses keepalive for a DELETE (Chromium 69 and 76), or no network: once more as a plain request
		answers[path] = new Error('Preflight request for request with keepalive specified is currently not supported');
		realtime().end('a1', SESSION);
		await new Promise((done) => setTimeout(done, 5));
		const url = `http://nas:2283${path}?apiKey=k3y`;
		assert.deepEqual(calls, [
			{url, method: 'DELETE', headers: {}, keepalive: true},
			{url, method: 'DELETE', headers: {}, keepalive: true},
			{url, method: 'DELETE', headers: {}, keepalive: undefined},
		]);
	});
});
