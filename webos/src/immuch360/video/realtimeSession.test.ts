// Immuch360: one video played from the stream the Immich server converts (realtimeSession.ts), against a stand in of
// hls.js: the key on each address, the session ended, opened again after a long pause, and what stops the stream.
import {STREAM_START_MS, RealtimeSession, streamErrorText, type OpenStreamPlayer, type StreamFailure, type StreamPlayerEvents} from './realtimeSession';
import type {RealtimeSource, Variant} from './realtime';

const id = (n: number) => `00000000-0000-4000-8000-00000000000${n}`;
const VARIANTS: Variant[] = [
	{width: 480, height: 852, bitrate: 3375000, videoCodec: 'avc1.64001f'},
	{width: 720, height: 1280, bitrate: 6750000, videoCodec: 'avc1.64001f'},
	{width: 1080, height: 1920, bitrate: 10800000, videoCodec: 'avc1.640028'},
];

let media: HTMLVideoElement;
let events: StreamPlayerEvents[];
let log: string[];
let failures: StreamFailure[];
let variants: Variant[];
let current: {currentTime: number; paused: boolean; error: {code: number; message?: string} | null};

const source: RealtimeSource = {
	known: () => 'on',
	offer: () => Promise.resolve('on'),
	playlistUrl: (assetId) => `http://nas/api/assets/${assetId}/video/stream/main.m3u8`,
	authorize: (url) => `${url}?apiKey=SECRET`,
	end: (assetId, sessionId) => log.push(`end ${assetId} ${sessionId}`),
};
const open: OpenStreamPlayer = (_media, url, authorize, given) => {
	events.push(given);
	const n = events.length;
	log.push(`open ${authorize(url)}`);
	return {
		variants: () => variants.map((variant, i) => ({...variant, url: `http://nas/api/assets/v/video/stream/${id(n)}/${i}/playlist.m3u8`})),
		start: (keep, position) => log.push(`start ${keep.join()} at ${position}`),
		destroy: () => log.push(`destroy ${n}`),
	};
};
const session = (startAt = 0) => {
	const made = new RealtimeSession({assetId: 'v', media, source, open, startAt, onFailed: (failure) => failures.push(failure)});
	made.start();
	return made;
};
const last = () => events[events.length - 1]!;
const play = (currentTime: number) => {
	current.currentTime = currentTime;
	media.dispatchEvent(new Event('timeupdate'));
};
const GONE = {type: 'networkError', details: 'fragLoadError', fatal: false, response: {code: 404}};

beforeEach(() => {
	jest.useFakeTimers();
	events = [];
	log = [];
	failures = [];
	variants = VARIANTS;
	current = {currentTime: 0, paused: false, error: null};
	media = document.createElement('video');
	for (const key of ['currentTime', 'paused', 'error'] as const) Object.defineProperty(media, key, {configurable: true, get: () => current[key]});
	Object.defineProperty(media, 'videoWidth', {get: () => 720});
	Object.defineProperty(media, 'videoHeight', {get: () => 1280});
	media.play = () => {
		log.push('play');
		return Promise.resolve();
	};
	media.pause = () => log.push('pause');
});
afterEach(() => jest.useRealTimers());

test('the stream opens with the key, keeps 720 x 1280 and below, starts where asked; closing ends the session of the server, once', () => {
	const made = session(12);
	expect(log).toEqual(['open http://nas/api/assets/v/video/stream/main.m3u8?apiKey=SECRET']);
	last().onPlaylist();
	expect(log.slice(1)).toEqual(['start 1,0 at 12', 'play']);
	made.close();
	made.close();
	expect(log.slice(3)).toEqual(['destroy 1', `end v ${id(1)}`]);
	expect(failures).toEqual([]);
});

test('closed before the playlist came: the player goes, no session to end, a late event does nothing', () => {
	const made = session();
	made.close();
	last().onPlaylist();
	last().onError({...GONE, fatal: true});
	jest.runAllTimers();
	expect(log.slice(1)).toEqual(['destroy 1']);
	expect(failures).toEqual([]);
});

test('the page closes: the session is ended', () => {
	session();
	last().onPlaylist();
	window.dispatchEvent(new Event('pagehide'));
	expect(log.slice(-2)).toEqual(['destroy 1', `end v ${id(1)}`]);
});

test('a segment answers 404 after a long pause: a new session at the same position, playing or paused as it was', () => {
	const made = session();
	last().onPlaylist();
	last().onSegment();
	play(61.5);
	last().onError(GONE);
	// hls.js tells the same error again, and its next ones, before the new session opens
	last().onError({...GONE, fatal: true});
	jest.advanceTimersByTime(0);
	last().onPlaylist();
	expect(log.slice(3)).toEqual(['destroy 1', 'open http://nas/api/assets/v/video/stream/main.m3u8?apiKey=SECRET', 'start 1,0 at 61.5', 'play']);
	expect(made.describe()).toContain('session reopened 1 times');

	// Later again, paused: it stays paused
	last().onSegment();
	current = {...current, currentTime: 90, paused: true};
	last().onError({...GONE, details: 'levelLoadError'});
	jest.advanceTimersByTime(0);
	last().onPlaylist();
	expect(log.slice(-2)).toEqual(['start 1,0 at 90', 'pause']);
	expect(failures).toEqual([]);
	made.close();
	expect(log.slice(-1)).toEqual([`end v ${id(3)}`]);
});

test('404 again on the new session, before a segment came: the stream failed, with the position', () => {
	session();
	last().onPlaylist();
	play(40);
	last().onError(GONE);
	jest.advanceTimersByTime(0);
	// The element was emptied with the first session
	current.currentTime = 0;
	last().onPlaylist();
	last().onError(GONE);
	jest.advanceTimersByTime(0);
	expect(failures).toEqual([{error: 'fragLoadError 404', status: 404, at: 40}]);
	expect(events).toHaveLength(2);
	expect(log.slice(-2)).toEqual(['destroy 2', `end v ${id(2)}`]);
});

test('the server refuses (the function is off): the stream failed, in the words of the server, without any address', () => {
	const made = session(7);
	last().onError({
		type: 'networkError',
		details: 'manifestLoadError',
		fatal: true,
		response: {code: 400},
		networkDetails: {responseText: '{"message":"Real-time transcoding is not enabled","statusCode":400}'},
		error: {message: 'A network error for http://nas/x?apiKey=SECRET'},
	});
	jest.advanceTimersByTime(0);
	expect(failures).toEqual([{error: 'manifestLoadError 400 "Real-time transcoding is not enabled"', status: 400, at: 7}]);
	expect(made.describe()).toContain('first error: manifestLoadError 400 "Real-time transcoding is not enabled"');
	expect(made.describe()).not.toContain('SECRET');
});

test('a video without stream data on the server (404 on the main playlist) fails, and does not open again', () => {
	session();
	last().onError({...GONE, details: 'manifestLoadError', fatal: true});
	jest.advanceTimersByTime(0);
	expect(events).toHaveLength(1);
	expect(failures).toHaveLength(1);
});

test('a segment that does not come: hls.js tries again by itself, then the stream failed; a passing error is only noted', () => {
	const made = session();
	last().onPlaylist();
	play(3);
	last().onError({type: 'networkError', details: 'fragLoadTimeOut', fatal: false});
	jest.advanceTimersByTime(0);
	expect(failures).toEqual([]);
	expect(made.describe()).toContain('first error: fragLoadTimeOut');
	last().onError({type: 'networkError', details: 'fragLoadTimeOut', fatal: true});
	jest.advanceTimersByTime(0);
	expect(failures).toEqual([{error: 'fragLoadTimeOut', status: null, at: 3}]);
});

test('the TV does not decode it: an error of the video element, or of Media Source, or no variant it takes', () => {
	session();
	last().onPlaylist();
	current.error = {code: 3, message: 'PIPELINE_ERROR_DECODE'};
	media.dispatchEvent(new Event('error'));
	jest.advanceTimersByTime(0);
	expect(failures[0]?.error).toBe('media error 3 PIPELINE_ERROR_DECODE');

	current.error = null;
	session();
	last().onPlaylist();
	last().onError({type: 'mediaError', details: 'bufferAppendError', fatal: true, error: {message: 'append failed blob:file:///x'}});
	jest.advanceTimersByTime(0);
	expect(failures[1]?.error).toBe('bufferAppendError append failed ');

	variants = [];
	session();
	last().onPlaylist();
	jest.advanceTimersByTime(0);
	expect(failures[2]?.error).toBe('no variant this TV decodes');
});

test('nothing on screen in 30 s: the stream failed; not once it played', () => {
	session();
	last().onPlaylist();
	jest.advanceTimersByTime(STREAM_START_MS);
	jest.advanceTimersByTime(1);
	expect(failures).toEqual([{error: 'not started in 30 s', status: null, at: 0}]);
	session();
	last().onPlaylist();
	play(1);
	jest.advanceTimersByTime(STREAM_START_MS * 2);
	expect(failures).toHaveLength(1);
});

test('a player that says it plays and never leaves its start: the stream failed; one paused by the user before it moved did not', () => {
	session(12);
	last().onPlaylist();
	play(12);
	media.dispatchEvent(new Event('playing'));
	jest.advanceTimersByTime(STREAM_START_MS + 1);
	expect(failures).toEqual([{error: 'not started in 30 s', status: null, at: 12}]);
	Object.defineProperty(media, 'readyState', {get: () => 4});
	session(12);
	last().onPlaylist();
	current.paused = true;
	jest.advanceTimersByTime(STREAM_START_MS + 1);
	expect(failures).toHaveLength(1);
});

test('the line for the About page: the variants, the one played now, the frames of the player, how far it went', () => {
	const made = session();
	last().onPlaylist();
	play(12.4);
	expect(made.describe()).toBe('3 variants, started with 720 x 1280 avc1.64001f, player 720 x 1280, played to 12 s, first error: none');
	last().onVariant(VARIANTS[0]!);
	expect(made.describe()).toContain('now 480 x 852 avc1.64001f');
});

test('the text of an error without a name', () => {
	expect(streamErrorText({type: 'otherError'})).toBe('otherError');
	expect(streamErrorText({})).toBe('error');
});
