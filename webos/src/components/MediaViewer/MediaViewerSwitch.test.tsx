// Immuch360: the position and the pause of a video that changes player in the viewer, with Sandstone's real player on both
// sides: the stream the Immich server converts (a stand in of hls.js) and the original, in the HTML element or in Samsung's
// AVPlay (fakeAvplay.ts). Whatever player the video goes to, and whether that one starts or not, it goes on from where
// the person was. Until the new player shows its picture its element is at 0, which is no position.
import React from 'react';
import {act, fireEvent, render, screen} from '@testing-library/react';
import {RepositoryProvider} from '../../domain/RepositoryContext';
import type {PhotoRepository} from '../../domain/PhotoRepository';
import type {TimelineAsset} from '../../domain/types';
import {MediaViewer} from './MediaViewer';
import {AVPLAY_OPEN_DELAY_MS, VIDEO_MARK} from './VideoPlayer';
import {resetVideoSession} from '../../immuch360/video/session';
import {resetAvplayEngine} from '../../immuch360/video/avplayEngine';
import {resetConversions, setConversionSetting} from '../../immuch360/video/realtime';
import type {StreamError, StreamPlayerEvents} from '../../immuch360/video/realtimeSession';
import {fakeAvplay, type FakeAvplay} from '../../immuch360/video/fakeAvplay';

let mockEvents: StreamPlayerEvents;
let mockStarts: number[];
jest.mock('../../immuch360/video/hlsEngine', () => ({
	streamsSupported: () => true,
	openStreamPlayer: (_media: unknown, _url: unknown, _authorize: unknown, events: StreamPlayerEvents) => {
		mockEvents = events;
		return {
			variants: () => [{width: 1920, height: 1080, bitrate: 1, videoCodec: 'avc1.640028', url: 'http://nas/api/assets/v/video/stream/1d3fda13-b37a-4500-8f64-72a01279046f/5/playlist.m3u8'}],
			start: (_keep: unknown, position: number) => mockStarts.push(position),
			destroy: () => {},
		};
	},
}));
jest.mock('../../hooks/useAssetRotation', () => ({useAssetRotation: () => ({rotation: 0, rotate: () => {}, notice: null, phase: 'idle'})}));
jest.mock('../../hooks/useWebOSKeys', () => ({useWebOSKeys: jest.fn()}));
jest.mock('../../hooks/useAutoHideControls', () => ({useAutoHideControls: () => ({visible: false, show: () => {}, hide: () => {}})}));
let mockDetails: {details: Record<string, unknown> | null; settled: boolean};
jest.mock('../../hooks/useAssetDetails', () => ({useAssetDetails: () => mockDetails.details, useAssetDetailsQuery: () => mockDetails}));
const mockFocus = jest.fn();
jest.mock('../../utils/spotlight', () => ({...jest.requireActual('../../utils/spotlight'), forceFocus: (id: string) => mockFocus(id)}));
jest.mock('./MediaControls', () => ({
	ACTION_BAR_SPOTLIGHT_ID: 'media-viewer-actions',
	MediaControls: ({actions, controlsVisible}: {actions: {key: string; label: string; onClick: () => void}[]; controlsVisible: boolean}) => (
		<div data-testid="bar" data-visible={String(controlsVisible)}>
			{actions.map((action) => (
				<button key={action.key} type="button" onClick={action.onClick}>
					{action.label}
				</button>
			))}
		</div>
	),
}));
jest.mock('../../immuch360/sphere/SphereView', () => ({SphereView: () => null}));
jest.mock('../../immuch360/details/AssetDetailsPanel', () => ({AssetDetailsPanel: () => null}));

const CONVERT = 'Let the server convert this video';
const ORIGINAL = 'Play the original';
const KEY = {rewind: 412, fastForward: 417, play: 415, pause: 19};
const DURATION = 120;

const videoOf = (id: string): TimelineAsset => ({id, type: 'VIDEO', ratio: 16 / 9, localDateTime: '2027-01-01', durationSeconds: DURATION});
const repository = {
	previewUrl: (id: string) => `/preview/${id}`,
	fullsizeUrl: (id: string) => `/fullsize/${id}`,
	videoPlaybackUrl: (id: string) => `http://nas/video/${id}`,
	playsOriginal: () => Promise.resolve(true),
	serverTranscodes: true,
	realtime: {known: () => 'on', offer: () => Promise.resolve('on'), playlistUrl: () => 'http://nas/main.m3u8', authorize: (url: string) => url, end: () => {}},
} as unknown as PhotoRepository;

// What a video element of Chromium holds; jsdom's has none of it. One with the autoplay attribute reads paused until it
// plays by itself.
interface ElementState {
	currentTime: number;
	readyState: number;
	networkState: number;
	duration: number;
	paused: boolean;
	seeking: boolean;
	error: {code: number} | null;
	/** pause() was called: the autoplay attribute has no effect any more */
	stopped: boolean;
}
const fresh = (): ElementState => ({currentTime: 0, readyState: 0, networkState: 2, duration: NaN, paused: true, seeking: false, error: null, stopped: false});
const states = new WeakMap<Element, ElementState>();
const stateOf = (element: Element): ElementState => {
	if (!states.has(element)) states.set(element, fresh());
	return states.get(element)!;
};
const PROPERTIES = ['currentTime', 'readyState', 'networkState', 'duration', 'paused', 'seeking', 'error'] as const;
const kept: Partial<Record<string, PropertyDescriptor>> = {};

const element = () => document.querySelector(`video[${VIDEO_MARK}]`) as HTMLVideoElement | null;
const engine = () => {
	if (document.querySelector('[data-immuch360-avplay]')) return 'avplay';
	const video = element();
	return video ? (video.querySelector('source') ? 'original' : 'stream') : null;
};
const raise = (...types: string[]) => types.forEach((type) => act(() => void element()!.dispatchEvent(new Event(type))));
const set = (more: Partial<ElementState>) => void Object.assign(stateOf(element()!), more);
const seconds = (count: number) => {
	for (let i = 0; i < count; i++) act(() => void jest.advanceTimersByTime(1000));
};
const key = (code: number) => void fireEvent.keyDown(window, {keyCode: code});
const press = (label: string) => void fireEvent.click(screen.getByText(label));
const flush = () =>
	act(async () => {
		for (let i = 0; i < 5; i++) await Promise.resolve();
	});

/** The element has the video, and its picture once a position it was sent to is reached */
const metadata = () => {
	set({readyState: 1, duration: DURATION});
	raise('loadstart', 'durationchange', 'loadedmetadata');
};
const picture = () => {
	set({readyState: 4, seeking: false});
	raise('seeked', 'loadeddata', 'canplay');
	if (element()!.autoplay && !stateOf(element()!).stopped) set({paused: false});
	raise('canplaythrough');
};
const reaches = (currentTime: number) => {
	set({currentTime});
	raise('timeupdate');
	seconds(1);
};
/** The stream shows its picture where it was started, and plays on to this position */
const streamPlays = (currentTime: number) => {
	act(() => mockEvents.onPlaylist());
	set({currentTime: mockStarts[mockStarts.length - 1]!, readyState: 4, duration: DURATION, seeking: false});
	raise('loadedmetadata', 'loadeddata', 'canplay', 'playing');
	act(() => mockEvents.onSegment());
	reaches(currentTime - 0.5);
	reaches(currentTime);
};
const streamFails = (error: StreamError = {type: 'networkError', details: 'fragLoadTimeOut', fatal: true}) =>
	act(() => {
		mockEvents.onError(error);
		jest.advanceTimersByTime(0);
	});
/** The element refuses the source of the original: the error goes to the <source>, as in Chromium */
const originalRefused = () => {
	set({networkState: 3});
	seconds(1);
};
/** The TV loses its network, or has it again */
const network = async (on: boolean) => {
	Object.defineProperty(window.navigator, 'onLine', {configurable: true, get: () => on});
	act(() => void window.dispatchEvent(new Event(on ? 'online' : 'offline')));
	await flush();
};
/** Where the stream that opens now starts */
const streamStartsAt = () => {
	expect(engine()).toBe('stream');
	act(() => mockEvents.onPlaylist());
	return mockStarts[mockStarts.length - 1];
};

let asset: TimelineAsset;
const viewer = () => (
	<RepositoryProvider repository={repository}>
		<MediaViewer getAssetAt={() => asset} totalCount={2} currentIndex={0} position="1 / 2" onClose={() => {}} onNavigate={() => {}} onStartSlideshow={() => {}} />
	</RepositoryProvider>
);
const mount = async (orientation = '1') => {
	mockDetails = {details: {id: 'v', originalFileName: '20270101_101500.mp4', originalMimeType: 'video/mp4', orientation, projectionType: null, width: 3840, height: 2160, fileSize: null}, settled: true};
	const view = render(viewer());
	await flush();
	return view;
};
/** The stream plays at 50 s */
const mountStreamAt50 = async () => {
	setConversionSetting('always');
	const view = await mount();
	streamPlays(50);
	return view;
};

beforeEach(() => {
	jest.useFakeTimers();
	localStorage.clear();
	asset = videoOf('v');
	mockStarts = [];
	resetAvplayEngine();
	resetVideoSession();
	resetConversions();
	for (const name of PROPERTIES) {
		kept[name] = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, name);
		Object.defineProperty(HTMLMediaElement.prototype, name, {
			configurable: true,
			get(this: Element) {
				return stateOf(this)[name];
			},
			set(this: Element, value: number) {
				if (name === 'currentTime') Object.assign(stateOf(this), {currentTime: value, seeking: true});
			},
		});
	}
	jest.spyOn(HTMLMediaElement.prototype, 'play').mockImplementation(function (this: Element) {
		stateOf(this).paused = false;
		return Promise.resolve();
	});
	jest.spyOn(HTMLMediaElement.prototype, 'pause').mockImplementation(function (this: Element) {
		Object.assign(stateOf(this), {paused: true, stopped: true});
	});
	jest.spyOn(HTMLMediaElement.prototype, 'load').mockImplementation(() => {});
});
afterEach(() => {
	jest.useRealTimers();
	jest.restoreAllMocks();
	for (const name of PROPERTIES) {
		// jsdom has no seeking
		if (kept[name]) Object.defineProperty(HTMLMediaElement.prototype, name, kept[name]!);
		else Reflect.deleteProperty(HTMLMediaElement.prototype, name);
	}
	delete (window as {tizen?: unknown}).tizen;
	delete (window as {webapis?: unknown}).webapis;
	Reflect.deleteProperty(window.navigator, 'onLine');
});

describe('from the stream at 50 s, "Play the original"', () => {
	test('the original goes on from there', async () => {
		await mountStreamAt50();
		press(ORIGINAL);
		expect(engine()).toBe('original');
		metadata();
		expect(stateOf(element()!).currentTime).toBe(50);
		picture();
		expect(stateOf(element()!).paused).toBe(false);
	});

	test('the stream was paused: the original plays from there, as the button says', async () => {
		await mountStreamAt50();
		key(KEY.pause);
		press(ORIGINAL);
		metadata();
		picture();
		expect(stateOf(element()!)).toMatchObject({currentTime: 50, paused: false});
	});

	test('the TV refuses it: the stream comes back at 50 s', async () => {
		await mountStreamAt50();
		press(ORIGINAL);
		originalRefused();
		expect(streamStartsAt()).toBe(50);
	});

	test('the TV never tells that it has it: the stream comes back at 50 s', async () => {
		await mountStreamAt50();
		press(ORIGINAL);
		seconds(20);
		expect(streamStartsAt()).toBe(50);
	});

	test('the TV has it, goes to 50 s and shows nothing: that is no start, the stream comes back at 50 s', async () => {
		await mountStreamAt50();
		press(ORIGINAL);
		metadata();
		seconds(20);
		expect(streamStartsAt()).toBe(50);
	});

	test('the TV says it can play it there and stays still: the same', async () => {
		await mountStreamAt50();
		press(ORIGINAL);
		metadata();
		picture();
		seconds(20);
		expect(streamStartsAt()).toBe(50);
	});

	test('the TV cannot decode its first picture: the stream at once', async () => {
		await mountStreamAt50();
		press(ORIGINAL);
		metadata();
		set({error: {code: 3}});
		seconds(1);
		expect(streamStartsAt()).toBe(50);
	});

	test('the button again before the original shows: the stream at 50 s; and once more: the original at 50 s', async () => {
		await mountStreamAt50();
		press(ORIGINAL);
		press(CONVERT);
		expect(streamStartsAt()).toBe(50);
		press(ORIGINAL);
		metadata();
		expect(stateOf(element()!).currentTime).toBe(50);
	});

	test('the jumps pressed while it loads count, for it and for the stream after it', async () => {
		await mountStreamAt50();
		press(ORIGINAL);
		raise('loadstart');
		key(KEY.fastForward);
		key(KEY.fastForward);
		metadata();
		expect(stateOf(element()!).currentTime).toBe(70);
		// One more while the element goes there
		key(KEY.rewind);
		picture();
		expect(stateOf(element()!).currentTime).toBe(60);
		press(CONVERT);
		expect(streamStartsAt()).toBe(60);
	});

	test('a pause pressed while it loads holds, and is no failure to start; played again, it plays from there', async () => {
		await mountStreamAt50();
		press(ORIGINAL);
		raise('loadstart');
		key(KEY.pause);
		metadata();
		picture();
		expect(stateOf(element()!)).toMatchObject({currentTime: 50, paused: true});
		seconds(30);
		expect(engine()).toBe('original');
		key(KEY.play);
		expect(stateOf(element()!).paused).toBe(false);
		seconds(1);
		reaches(51);
		expect(engine()).toBe('original');
	});

	test('once it plays, a decode error takes the stream where the original was', async () => {
		await mountStreamAt50();
		press(ORIGINAL);
		metadata();
		picture();
		reaches(51);
		reaches(53);
		// A TV may empty the element with its error
		set({error: {code: 3}, currentTime: 0});
		seconds(1);
		expect(streamStartsAt()).toBe(53);
	});

	test('the next video starts at its beginning', async () => {
		const view = await mountStreamAt50();
		press(ORIGINAL);
		mockFocus.mockClear();
		asset = videoOf('w');
		setConversionSetting('never');
		mockDetails = {details: {...mockDetails.details, id: 'w'}, settled: true};
		view.rerender(viewer());
		await flush();
		expect(engine()).toBe('original');
		// A player of its own: the focus was on the one that goes
		expect(mockFocus).toHaveBeenLastCalledWith('videoPlayer');
		metadata();
		picture();
		expect(stateOf(element()!).currentTime).toBe(0);
	});

	test('the same video opened again after its neighbour starts at its beginning', async () => {
		const view = await mountStreamAt50();
		const show = async (id: string) => {
			asset = videoOf(id);
			mockDetails = {details: {...mockDetails.details, id}, settled: true};
			view.rerender(viewer());
			await flush();
		};
		press(ORIGINAL);
		await show('w');
		await show('v');
		expect(engine()).toBe('original');
		metadata();
		picture();
		expect(stateOf(element()!).currentTime).toBe(0);
	});
});

describe('the stream of an original that failed, and the TV loses its network for a moment', () => {
	test('a video opened from its original, which fails at once: the stream goes on from where it was', async () => {
		await mount();
		originalRefused();
		streamPlays(80);
		await network(false);
		expect(engine()).toBe(null);
		await network(true);
		expect(streamStartsAt()).toBe(80);
		expect(stateOf(element()!).paused).toBe(false);
	});

	test('it had stalled before the loss was told: the top bar and its line do not stay once it plays again', async () => {
		await mount();
		originalRefused();
		streamPlays(80);
		const bar = () => screen.getByTestId('bar').dataset.visible;
		seconds(12);
		expect(bar()).toBe('true');
		await network(false);
		await network(true);
		expect(streamStartsAt()).toBe(80);
		streamPlays(82);
		for (let at = 83; at < 90; at++) reaches(at);
		expect(bar()).toBe('false');
	});

	test('the original failed at 50 s: the same, from the last look on, and again at the next loss', async () => {
		await mountStreamAt50();
		press(ORIGINAL);
		originalRefused();
		streamPlays(80);
		set({currentTime: 80.9});
		raise('timeupdate');
		await network(false);
		await network(true);
		expect(streamStartsAt()).toBe(80.9);
		streamPlays(100);
		await network(false);
		await network(true);
		expect(streamStartsAt()).toBe(100);
	});

	test('the stream was paused: it stays paused there', async () => {
		await mount();
		originalRefused();
		streamPlays(80);
		key(KEY.pause);
		await network(false);
		await network(true);
		expect(streamStartsAt()).toBe(80);
		expect(stateOf(element()!).paused).toBe(true);
	});

	test('the stream showed nothing yet: the position it was given, with the jumps', async () => {
		await mountStreamAt50();
		press(ORIGINAL);
		originalRefused();
		key(KEY.fastForward);
		await network(false);
		await network(true);
		expect(streamStartsAt()).toBe(60);
	});

	test('the original failed further on than an earlier stream: the later position counts', async () => {
		await mountStreamAt50();
		press(ORIGINAL);
		metadata();
		picture();
		reaches(51);
		reaches(70);
		await network(false);
		set({error: {code: 2}});
		seconds(1);
		expect(engine()).toBe(null);
		await network(true);
		expect(streamStartsAt()).toBe(70);
	});
});

describe('the stream fails at 50 s', () => {
	test('while it plays: the original plays from there', async () => {
		await mountStreamAt50();
		streamFails();
		expect(engine()).toBe('original');
		metadata();
		picture();
		expect(stateOf(element()!)).toMatchObject({currentTime: 50, paused: false});
	});

	test.each([false, true])('the TV empties its element with the error (paused before: %s): the original where the stream was, as it was', async (pausedBefore) => {
		await mountStreamAt50();
		if (pausedBefore) {
			key(KEY.pause);
			raise('timeupdate');
		}
		set({error: {code: 3}, currentTime: 0, paused: true});
		raise('timeupdate', 'error');
		act(() => void jest.advanceTimersByTime(0));
		expect(engine()).toBe('original');
		metadata();
		picture();
		expect(stateOf(element()!)).toMatchObject({currentTime: 50, paused: pausedBefore});
	});

	test('while it is paused: the original stays paused there, for as long as the person wants, and then plays', async () => {
		await mountStreamAt50();
		key(KEY.pause);
		streamFails();
		expect(engine()).toBe('original');
		expect(element()!.autoplay).toBe(false);
		// Without a preload of its own a paused element would load nothing
		expect(element()!.preload).toBe('auto');
		seconds(30);
		metadata();
		picture();
		expect(stateOf(element()!)).toMatchObject({currentTime: 50, paused: true});
		seconds(30);
		expect(engine()).toBe('original');
		key(KEY.play);
		expect(stateOf(element()!)).toMatchObject({currentTime: 50, paused: false});
	});
});

test('an original that fails while it is paused: the stream stays paused there', async () => {
	await mount();
	metadata();
	picture();
	set({paused: false});
	reaches(1);
	reaches(30);
	key(KEY.pause);
	seconds(1);
	set({error: {code: 2}});
	seconds(1);
	expect(streamStartsAt()).toBe(30);
	expect(stateOf(element()!).paused).toBe(true);
});

test('an original that never played reads paused to the page: its stream plays', async () => {
	await mount();
	originalRefused();
	expect(streamStartsAt()).toBe(0);
	expect(stateOf(element()!).paused).toBe(false);
});

describe('a video filmed upright on a Samsung TV: the original in AVPlay', () => {
	let tv: FakeAvplay;
	beforeEach(() => {
		tv = fakeAvplay({durationMs: DURATION * 1000});
		(window as {tizen?: unknown}).tizen = {application: {}};
		(window as {webapis?: unknown}).webapis = {avplay: tv.api};
	});
	const run = (step: () => void) => act(() => step());
	const opens = () => act(() => void jest.advanceTimersByTime(AVPLAY_OPEN_DELAY_MS));
	const upright = async () => {
		await mount('6');
		streamPlays(50);
	};

	test('the button twice before AVPlay opens: the stream at 50 s', async () => {
		await upright();
		press(ORIGINAL);
		expect(engine()).toBe('avplay');
		press(CONVERT);
		expect(streamStartsAt()).toBe(50);
	});

	test('the jumps and the pause asked for while it opens count', async () => {
		await upright();
		press(ORIGINAL);
		opens();
		key(KEY.fastForward);
		key(KEY.fastForward);
		key(KEY.rewind);
		key(KEY.pause);
		run(() => tv.prepareOk());
		expect(tv.calls.filter((call) => call[0] === 'seekTo')).toEqual([['seekTo', 60000]]);
		run(() => tv.seekOk());
		expect(tv.names()).not.toContain('play');
		key(KEY.play);
		expect(tv.state).toBe('PLAYING');
	});

	test('the jumps and the pause asked for before AVPlay opens count too', async () => {
		await upright();
		press(ORIGINAL);
		act(() => void jest.advanceTimersByTime(0));
		key(KEY.fastForward);
		key(KEY.pause);
		expect(tv.names()).not.toContain('open');
		opens();
		run(() => tv.prepareOk());
		expect(tv.calls.filter((call) => call[0] === 'seekTo')).toEqual([['seekTo', 60000]]);
		run(() => tv.seekOk());
		expect(tv.names()).not.toContain('play');
	});

	test('a jump before AVPlay opens, then the button: the stream where the jump leads', async () => {
		await upright();
		press(ORIGINAL);
		act(() => void jest.advanceTimersByTime(0));
		key(KEY.rewind);
		press(CONVERT);
		expect(streamStartsAt()).toBe(40);
	});

	test('the jumps pressed while it opens stop a second before the end', async () => {
		await mount('6');
		streamPlays(110);
		press(ORIGINAL);
		opens();
		key(KEY.fastForward);
		key(KEY.fastForward);
		run(() => tv.prepareOk());
		expect(tv.calls.filter((call) => call[0] === 'seekTo')).toEqual([['seekTo', (DURATION - 1) * 1000]]);
	});

	test('the stream fails while it is paused: AVPlay opens paused there; it fails too: the HTML element, paused there', async () => {
		await upright();
		key(KEY.pause);
		streamFails();
		expect(engine()).toBe('avplay');
		opens();
		run(() => tv.prepareOk());
		run(() => tv.seekOk());
		expect(tv.names()).not.toContain('play');
		seconds(30);
		expect(engine()).toBe('avplay');
		run(() => tv.error('PLAYER_ERROR_CONNECTION_FAILED'));
		expect(engine()).toBe('original');
		metadata();
		picture();
		expect(stateOf(element()!)).toMatchObject({currentTime: 50, paused: true});
	});

	test('the stream fails while it plays: AVPlay plays from there', async () => {
		await upright();
		streamFails();
		opens();
		run(() => tv.prepareOk());
		run(() => tv.seekOk());
		expect(tv.calls.filter((call) => call[0] === 'seekTo')).toEqual([['seekTo', 50000]]);
		expect(tv.state).toBe('PLAYING');
	});
});
