// Immuch360: one video played from the stream the Immich server converts (realtimeSession.ts), against a stand in of
// hls.js: the key on each address, the session ended, opened again after a long pause, and what stops the stream.
import {FIRST_SEGMENT_S, IN_TIME_S, STREAM_START_MS, RealtimeSession, streamErrorText, type OpenStreamPlayer, type StreamFailure, type StreamPlayerEvents} from './realtimeSession';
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
let slows: boolean[];
let variants: Variant[];
let current: {currentTime: number; paused: boolean; readyState: number; seeking: boolean; duration: number; error: {code: number; message?: string} | null};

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
const session = (startAt = 0, duration: number | null = null) => {
	const made = new RealtimeSession({assetId: 'v', media, source, open, startAt, duration, onShown: () => log.push('shown'), onSlow: (slow) => slows.push(slow), onFailed: (failure) => failures.push(failure)});
	made.start();
	return made;
};
const last = () => events[events.length - 1]!;
const play = (currentTime: number) => {
	current.currentTime = currentTime;
	media.dispatchEvent(new Event('timeupdate'));
};
// The element as hls.js leaves it with no session: empty; then the first segment of a new one, at this position
const emptied = () => {
	current = {...current, currentTime: 0, readyState: 0, seeking: false, duration: NaN};
	media.dispatchEvent(new Event('emptied'));
};
const metadata = (duration = 90) => {
	current = {...current, readyState: 1, duration};
	media.dispatchEvent(new Event('loadedmetadata'));
};
const picture = (currentTime = current.currentTime) => {
	current = {...current, currentTime, readyState: 4, seeking: false};
	media.dispatchEvent(new Event('seeked'));
};
const logged = (from: number) => log.slice(from).filter((line) => !/^(destroy|open|end) /.test(line));
const NOT_FOUND = {type: 'networkError', details: 'fragLoadError', fatal: false, response: {code: 404}};

beforeEach(() => {
	jest.useFakeTimers();
	events = [];
	log = [];
	failures = [];
	slows = [];
	variants = VARIANTS;
	current = {currentTime: 0, paused: false, readyState: 4, seeking: false, duration: NaN, error: null};
	media = document.createElement('video');
	for (const key of ['paused', 'error', 'readyState', 'seeking', 'duration'] as const) Object.defineProperty(media, key, {configurable: true, get: () => current[key]});
	Object.defineProperty(media, 'currentTime', {
		get: () => current.currentTime,
		set: (seconds: number) => {
			log.push(`seek to ${seconds}`);
			current.currentTime = seconds;
			current.seeking = true;
		},
	});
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
	last().onError({...NOT_FOUND, fatal: true});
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

test('the server forgot the session after a long pause: a new one at the same position, playing or paused as it was', () => {
	const made = session();
	last().onPlaylist();
	last().onSegment();
	play(61.5);
	last().onGone();
	// Two files waited for it, and hls.js tells an error, before the new session opens
	last().onGone();
	last().onError({...NOT_FOUND, fatal: true});
	jest.advanceTimersByTime(0);
	last().onPlaylist();
	expect(log.slice(4)).toEqual(['destroy 1', 'open http://nas/api/assets/v/video/stream/main.m3u8?apiKey=SECRET', 'start 1,0 at 61.5', 'play']);
	expect(made.describe()).toContain('session reopened 1 times');

	// Later again, paused: it stays paused
	last().onSegment();
	play(61.5);
	current = {...current, currentTime: 90, paused: true};
	last().onError({...NOT_FOUND, details: 'levelLoadError'});
	jest.advanceTimersByTime(0);
	last().onPlaylist();
	expect(log.slice(-2)).toEqual(['start 1,0 at 90', 'pause']);
	expect(failures).toEqual([]);
	made.close();
	expect(log.slice(-1)).toEqual([`end v ${id(3)}`]);
});

describe('the jumps and the pause asked for while a session has no picture yet', () => {
	const forgotten = (at: number) => {
		const made = session();
		last().onPlaylist();
		metadata();
		picture(0);
		last().onSegment();
		play(at);
		last().onGone();
		return made;
	};

	test('two jumps while the session reopens: it starts at their sum', () => {
		const made = forgotten(21.6);
		expect(made.loading).toBe(true);
		// One before the session that went is closed, one once the element is empty
		made.seek(made.position + 10);
		jest.advanceTimersByTime(0);
		emptied();
		expect(made.position).toBeCloseTo(31.6);
		made.seek(made.position + 10);
		const from = log.length;
		last().onPlaylist();
		expect(logged(from)).toEqual(['start 1,0 at 41.6', 'play']);
		metadata();
		picture(41.6);
		expect(made.loading).toBe(false);
		// From now on the element's own position counts
		current.currentTime = 44;
		expect(made.position).toBe(44);
		made.seek(54);
		expect(log.slice(-1)).toEqual(['seek to 54']);
	});

	test('jumps back stop at the beginning, jumps forward a second before the end', () => {
		const made = forgotten(32);
		jest.advanceTimersByTime(0);
		emptied();
		for (let i = 0; i < 4; i++) made.seek(made.position - 10);
		expect(made.position).toBe(0);
		for (let i = 0; i < 12; i++) made.seek(made.position + 10);
		expect(made.position).toBe(89);
		expect(made.duration).toBe(90);
	});

	test('a jump once the playlist came, before the picture: the element goes there as soon as it can', () => {
		const made = forgotten(20);
		jest.advanceTimersByTime(0);
		emptied();
		last().onPlaylist();
		made.seek(30);
		made.seek(40);
		const from = log.length;
		metadata();
		expect(logged(from)).toEqual(['seek to 40']);
		// The first segment of the first position does not count as the picture
		media.dispatchEvent(new Event('loadeddata'));
		expect(made.loading).toBe(true);
		made.seek(50);
		expect(made.position).toBe(50);
		picture();
		expect(logged(from)).toEqual(['seek to 40', 'seek to 50', 'shown']);
		expect(made.loading).toBe(false);
	});

	test('hls.js has not moved the element to the start yet: still loading', () => {
		const made = session(12);
		last().onPlaylist();
		metadata();
		picture(0);
		expect(made.loading).toBe(true);
		expect(made.position).toBe(12);
		picture(12);
		expect(made.loading).toBe(false);
	});

	test('a pause while it loads holds, and play takes it back', () => {
		const made = forgotten(20);
		jest.advanceTimersByTime(0);
		emptied();
		made.setPaused(true);
		expect(made.paused).toBe(true);
		const from = log.length;
		last().onPlaylist();
		expect(logged(from)).toEqual(['start 1,0 at 20', 'pause']);
		made.setPaused(false);
		expect(log.slice(-1)).toEqual(['play']);
	});

	test('the stream fails: the original gets the position with the jumps', () => {
		const made = forgotten(20);
		jest.advanceTimersByTime(0);
		emptied();
		made.seek(50);
		last().onError({type: 'networkError', details: 'manifestLoadTimeOut', fatal: true});
		jest.advanceTimersByTime(0);
		expect(failures).toEqual([{error: 'manifestLoadTimeOut', status: null, at: 50, paused: false}]);
	});

	test('switched at 100 s and taken back to 60 s while it loads: a stream that plays from there is kept', () => {
		const made = session(100, 300);
		expect(made.duration).toBe(300);
		for (let i = 0; i < 4; i++) made.seek(made.position - 10);
		last().onPlaylist();
		expect(log.slice(-2)).toEqual(['start 1,0 at 60', 'play']);
		metadata(300);
		picture(60);
		play(61);
		jest.advanceTimersByTime(STREAM_START_MS * 2);
		expect(failures).toEqual([]);
	});

	test('the 30 s of the first picture count from the last jump, and a stream that stays at its start still fails', () => {
		const made = session(100, 300);
		jest.advanceTimersByTime(STREAM_START_MS - 1000);
		made.seek(60);
		last().onPlaylist();
		metadata(300);
		picture(60);
		play(60);
		jest.advanceTimersByTime(STREAM_START_MS - 1000);
		expect(failures).toEqual([]);
		jest.advanceTimersByTime(2000);
		expect(failures).toEqual([{error: 'not started in 30 s', status: null, at: 60, paused: false}]);
	});
});

describe('back to the beginning, which a player that started further on cannot show', () => {
	const seeks = (currentTime: number) => {
		current = {...current, currentTime, readyState: 1, seeking: true};
		media.dispatchEvent(new Event('seeking'));
	};
	const playing = (startAt: number) => {
		const made = session(startAt);
		last().onPlaylist();
		metadata();
		picture(startAt);
		last().onSegment();
		play(startAt + 1);
		return made;
	};

	test('a new session at the position asked for, the one that goes ended on the server; then the beginning is reached without another', () => {
		const made = playing(30);
		const from = log.length;
		seeks(0.7);
		// The next press, before the new session
		made.seek(made.position - 10);
		seeks(0);
		jest.advanceTimersByTime(0);
		emptied();
		last().onPlaylist();
		expect(log.slice(from)).toEqual(['destroy 1', `end v ${id(1)}`, 'open http://nas/api/assets/v/video/stream/main.m3u8?apiKey=SECRET', 'start 1,0 at 0', 'play']);
		metadata();
		picture(0);
		play(20);
		seeks(0);
		jest.advanceTimersByTime(0);
		expect(events).toHaveLength(2);
		expect(failures).toEqual([]);
	});

	test('paused: it stays paused there', () => {
		playing(30);
		current.paused = true;
		seeks(0);
		jest.advanceTimersByTime(0);
		emptied();
		last().onPlaylist();
		expect(log.slice(-2)).toEqual(['start 1,0 at 0', 'pause']);
	});

	test('a jump to the next segment, or from a player that started in the first one, keeps the session', () => {
		const made = playing(30);
		seeks(FIRST_SEGMENT_S);
		jest.advanceTimersByTime(0);
		expect(events).toHaveLength(1);
		made.close();
		playing(FIRST_SEGMENT_S - 0.1);
		seeks(0);
		jest.advanceTimersByTime(0);
		expect(events).toHaveLength(2);
	});

	test('asked for before the first picture, once the player was started further on: the same', () => {
		const made = session(8);
		last().onPlaylist();
		metadata();
		made.seek(made.position - 10);
		media.dispatchEvent(new Event('seeking'));
		jest.advanceTimersByTime(0);
		emptied();
		last().onPlaylist();
		expect(log.slice(-2)).toEqual(['start 1,0 at 0', 'play']);
	});

	test('the new session shows nothing in 30 s: the original, at the beginning', () => {
		playing(30);
		seeks(0);
		jest.advanceTimersByTime(0);
		emptied();
		last().onPlaylist();
		jest.advanceTimersByTime(STREAM_START_MS + 1);
		expect(failures).toEqual([{error: 'not started in 30 s', status: null, at: 0, paused: false}]);
	});
});

test('closed: the viewer is told where the video was; not after a failure, which tells it itself', () => {
	const onClosed = jest.fn();
	const made = () => {
		const one = new RealtimeSession({assetId: 'v', media, source, open, startAt: 40, paused: true, onClosed, onFailed: (failure) => failures.push(failure)});
		one.start();
		return one;
	};
	const closes = made();
	closes.seek(50);
	closes.close();
	closes.close();
	expect(onClosed.mock.calls).toEqual([[{at: 50, paused: true}]]);
	const fails = made();
	last().onError({...NOT_FOUND, details: 'manifestLoadError', fatal: true});
	jest.advanceTimersByTime(0);
	fails.close();
	expect(failures).toHaveLength(1);
	expect(onClosed).toHaveBeenCalledTimes(1);
});

test('gone again, the new session too, before a segment came: the stream failed, with the position', () => {
	session();
	last().onPlaylist();
	play(40);
	last().onGone();
	jest.advanceTimersByTime(0);
	// The element was emptied with the first session
	current.currentTime = 0;
	last().onPlaylist();
	last().onGone();
	jest.advanceTimersByTime(0);
	expect(failures).toEqual([{error: 'session gone 404', status: 404, at: 40, paused: false}]);
	expect(events).toHaveLength(2);
	expect(log.slice(-2)).toEqual(['destroy 2', `end v ${id(2)}`]);
});

describe('a server that is slow to convert: a segment answers 404 and the session lives', () => {
	const answers = (count: number) => {
		for (let i = 0; i < count; i++) {
			jest.advanceTimersByTime(15000);
			last().onLate(true);
		}
	};

	test('a 404 on a segment alone opens no new session', () => {
		session();
		last().onPlaylist();
		last().onError(NOT_FOUND);
		jest.advanceTimersByTime(0);
		expect(events).toHaveLength(1);
		expect(failures).toEqual([]);
	});

	test('the first picture comes after 50 s: one session, the viewer told from the first answer until the server is in time', () => {
		const made = session();
		last().onPlaylist();
		// The init file, which waits for the first segment, then that segment
		answers(3);
		expect(slows).toEqual([true, true, true]);
		jest.advanceTimersByTime(5000);
		metadata();
		picture(0);
		last().onSegment();
		play(1);
		jest.advanceTimersByTime(STREAM_START_MS);
		expect(slows).toEqual([true, true, true]);
		// One segment in time, then the next: the line stays until there is enough ahead
		const loaded = (end: number) => Object.defineProperty(media, 'buffered', {configurable: true, value: {length: 1, start: () => 0, end: () => end}});
		loaded(4);
		last().onLate(false);
		expect(slows).toEqual([true, true, true]);
		loaded(1 + IN_TIME_S);
		last().onLate(false);
		last().onLate(false);
		expect(slows).toEqual([true, true, true, false]);
		// Late again, and all that is left is loaded
		current.readyState = 2;
		last().onLate(true);
		loaded(89.8);
		play(88);
		expect(slows.slice(4)).toEqual([true, false]);
		expect(log.filter((line) => /^(open|destroy|end)/.test(line))).toHaveLength(1);
		expect(failures).toEqual([]);
		expect(made.describe()).toContain('server slow 4 times');
	});

	test('a late segment far ahead of the picture is not told, until the video waits for it', () => {
		session();
		last().onPlaylist();
		metadata();
		picture(0);
		play(10);
		last().onLate(true);
		expect(slows).toEqual([]);
		current.readyState = 2;
		media.dispatchEvent(new Event('waiting'));
		expect(slows).toEqual([true]);
	});

	test('the time given is over: the stream failed, at the position, without a new session; its session is ended', () => {
		session(20);
		last().onPlaylist();
		answers(2);
		last().onGaveUp();
		jest.advanceTimersByTime(0);
		expect(failures).toEqual([{error: 'server too slow', status: null, at: 20, paused: false}]);
		expect(events).toHaveLength(1);
		expect(log.slice(-2)).toEqual(['destroy 1', `end v ${id(1)}`]);
	});

	test('a server that says nothing at all still has 30 s from its last answer', () => {
		session();
		last().onPlaylist();
		answers(2);
		jest.advanceTimersByTime(STREAM_START_MS - 1);
		expect(failures).toEqual([]);
		jest.advanceTimersByTime(2);
		expect(failures).toHaveLength(1);
	});

	test('opened further on: the init file in time after 14.9 s, then the segment late: the session is kept and the viewer told', () => {
		session(46);
		jest.advanceTimersByTime(500);
		last().onPlaylist();
		jest.advanceTimersByTime(14900);
		last().onLate(false);
		last().onInit();
		// The 404 of the segment, and its playlist 200
		jest.advanceTimersByTime(15400);
		expect(failures).toEqual([]);
		last().onLate(true);
		expect(slows).toEqual([true]);
		expect(events).toHaveLength(1);
	});

	test('the init file at the second request, just before the 30 s: the segment after it has its own time', () => {
		session(46);
		last().onPlaylist();
		answers(1);
		jest.advanceTimersByTime(14900);
		last().onInit();
		jest.advanceTimersByTime(15400);
		last().onLate(true);
		expect(failures).toEqual([]);
	});

	test('the first segment just before the 30 s: the TV has its time to show it, and no more with the next ones', () => {
		session();
		last().onPlaylist();
		answers(1);
		jest.advanceTimersByTime(29500);
		last().onSegment();
		jest.advanceTimersByTime(20000);
		expect(failures).toEqual([]);
		last().onSegment();
		jest.advanceTimersByTime(10001);
		expect(failures).toEqual([{error: 'not started in 30 s', status: null, at: 0, paused: false}]);
	});

	test('a jump before the picture: the first segment there gives the TV its time again', () => {
		const made = session();
		last().onPlaylist();
		last().onSegment();
		made.seek(40);
		answers(1);
		jest.advanceTimersByTime(29500);
		last().onSegment();
		jest.advanceTimersByTime(20000);
		expect(failures).toEqual([]);
	});

	test('a main playlist that takes 16 s does not count for the init file', () => {
		session();
		jest.advanceTimersByTime(16000);
		last().onPlaylist();
		jest.advanceTimersByTime(15400);
		expect(failures).toEqual([]);
	});

	test('late, then the session is gone: the line goes with it', () => {
		session();
		last().onPlaylist();
		answers(1);
		last().onGone();
		jest.advanceTimersByTime(0);
		expect(events).toHaveLength(2);
		expect(slows).toEqual([true, false]);
	});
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
	expect(failures).toEqual([{error: 'manifestLoadError 400 "Real-time transcoding is not enabled"', status: 400, at: 7, paused: false}]);
	expect(made.describe()).toContain('first error: manifestLoadError 400 "Real-time transcoding is not enabled"');
	expect(made.describe()).not.toContain('SECRET');
});

test('a video without stream data on the server (404 on the main playlist) fails, and does not open again', () => {
	session();
	last().onError({...NOT_FOUND, details: 'manifestLoadError', fatal: true});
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
	expect(failures).toEqual([{error: 'fragLoadTimeOut', status: null, at: 3, paused: false}]);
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
	expect(failures).toEqual([{error: 'not started in 30 s', status: null, at: 0, paused: false}]);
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
	expect(failures).toEqual([{error: 'not started in 30 s', status: null, at: 12, paused: false}]);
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
