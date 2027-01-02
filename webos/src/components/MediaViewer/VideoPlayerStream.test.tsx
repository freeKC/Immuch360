// Immuch360: the viewer's player on the stream the Immich server converts (engine 'stream'): Sandstone's player and its
// own video element, without a source nor a turn, the session of the server ended with it, the line of the About page
import React from 'react';
import {act, render} from '@testing-library/react';
import {VIDEO_MARK, VideoPlayer, type VideoPlayerApi, type VideoStream} from './VideoPlayer';
import {lastVideoTurnLine, resetVideoTurnNotes} from '../../immuch360/video/orientation';
import type {StreamPlayerEvents} from '../../immuch360/video/realtimeSession';

const SESSION = '1d3fda13-b37a-4500-8f64-72a01279046f';
let log: string[];
let events: StreamPlayerEvents;
const failed = jest.fn();
const stream: VideoStream = {
	assetId: 'v',
	about: 'tizen server stream (turn), orientation 6, stored 3840 x 2160',
	onFailed: failed,
	source: {
		known: () => 'on',
		offer: () => Promise.resolve('on'),
		playlistUrl: (id) => `http://nas/api/assets/${id}/video/stream/main.m3u8`,
		authorize: (url) => `${url}?apiKey=SECRET`,
		end: (id, session) => log.push(`end ${id} ${session}`),
	},
	open: (media, _url, _authorize, given) => {
		events = given;
		log.push(`open on ${media.tagName}${media.hasAttribute(VIDEO_MARK) ? ', the viewer\'s' : ''}`);
		return {
			variants: () => [{width: 720, height: 1280, bitrate: 1, videoCodec: 'avc1.64001f', url: `http://nas/api/assets/v/video/stream/${SESSION}/5/playlist.m3u8`}],
			start: (_keep, position) => log.push(`start at ${position}`),
			destroy: () => log.push('destroy'),
		};
	},
};

beforeEach(() => {
	log = [];
	failed.mockClear();
	resetVideoTurnNotes();
	(window as {tizen?: unknown}).tizen = {application: {}};
	(window as {webapis?: unknown}).webapis = {};
	jest.spyOn(HTMLMediaElement.prototype, 'play').mockImplementation(() => Promise.resolve());
	jest.spyOn(HTMLMediaElement.prototype, 'pause').mockImplementation(() => {});
	jest.spyOn(HTMLMediaElement.prototype, 'load').mockImplementation(() => {});
});
afterEach(() => {
	delete (window as {tizen?: unknown}).tizen;
	delete (window as {webapis?: unknown}).webapis;
	jest.restoreAllMocks();
});

const props = {src: 'http://nas/original', videoId: 'v', orientation: {orientation: '6', width: 3840, height: 2160}, manualTurn: {degrees: 90 as const}, startAt: 7};

test('the stream plays on the video element of the viewer, which has no source and no turn, and closes before the decoder is freed', () => {
	const {container, unmount} = render(<VideoPlayer {...props} engine="stream" stream={stream} />);
	const video = container.querySelector(`video[${VIDEO_MARK}]`) as HTMLVideoElement;
	expect(video.querySelector('source')).toBeNull();
	expect(log).toEqual(["open on VIDEO, the viewer's"]);
	act(() => events.onPlaylist());
	expect(log[1]).toBe('start at 7');
	// The frames come upright: an upright size that a turn would read as left undone
	Object.defineProperty(video, 'videoWidth', {value: 2160});
	Object.defineProperty(video, 'videoHeight', {value: 3840});
	act(() => {
		video.dispatchEvent(new Event('loadedmetadata'));
	});
	expect(video.style.transform).toBe('');
	expect(lastVideoTurnLine()).toBe('tizen server stream (turn), orientation 6, stored 3840 x 2160, 1 variants, started with 720 x 1280 avc1.64001f, played to 0 s, first error: none');
	(HTMLMediaElement.prototype.load as jest.Mock).mockImplementation(() => log.push('decoder freed'));
	unmount();
	expect(log.slice(2)).toEqual(['destroy', `end v ${SESSION}`, 'decoder freed']);
});

test('a new render of the viewer does not open the stream again; its failure reaches the viewer', () => {
	jest.useFakeTimers();
	try {
		const {rerender} = render(<VideoPlayer {...props} engine="stream" stream={stream} />);
		const again = jest.fn();
		rerender(<VideoPlayer {...props} startAt={9} engine="stream" stream={{...stream, onFailed: again}} />);
		expect(log).toHaveLength(1);
		act(() => {
			events.onError({type: 'networkError', details: 'manifestLoadError', fatal: true, response: {code: 400}});
			jest.advanceTimersByTime(0);
		});
		expect(failed).not.toHaveBeenCalled();
		expect(again).toHaveBeenCalledWith({error: 'manifestLoadError 400', status: 400, at: 7, paused: false});
	} finally {
		jest.useRealTimers();
	}
});

// Sandstone refuses the jumps and the pause of a source that loads: here they count
test('jumps and a pause asked for while the stream loads: it starts at their sum, paused; then again after the session was forgotten', () => {
	jest.useFakeTimers();
	try {
		const apiRef = React.createRef<VideoPlayerApi>();
		const {container} = render(<VideoPlayer {...props} apiRef={apiRef} engine="stream" stream={{...stream, duration: 90}} />);
		const video = container.querySelector(`video[${VIDEO_MARK}]`) as HTMLVideoElement;
		const element = {currentTime: 0, readyState: 0, duration: NaN, paused: true, seeking: false, networkState: 0};
		for (const key of Object.keys(element) as (keyof typeof element)[]) {
			Object.defineProperty(video, key, {
				configurable: true,
				get: () => element[key],
				set: (value) => {
					Object.assign(element, {[key]: value});
				},
			});
		}
		const raise = (...types: string[]) => types.forEach((type) => act(() => void video.dispatchEvent(new Event(type))));
		const jump = (seconds: number) => act(() => void apiRef.current!.jump(seconds));
		raise('emptied', 'loadstart');
		jump(10);
		jump(10);
		expect(apiRef.current!.getMediaState()).toMatchObject({currentTime: 27, paused: false});
		act(() => apiRef.current!.pause());
		expect(apiRef.current!.getMediaState().paused).toBe(true);
		act(() => events.onPlaylist());
		expect(log[1]).toBe('start at 27');
		act(() => apiRef.current!.play());
		expect(apiRef.current!.getMediaState().paused).toBe(false);
		Object.assign(element, {currentTime: 27, readyState: 4, duration: 90, paused: false});
		raise('loadedmetadata', 'loadeddata', 'canplay', 'playing');
		act(() => events.onSegment());
		jump(10);
		raise('seeking');
		expect(element.currentTime).toBe(37);

		// The server forgot the session: the element is emptied under the next presses
		act(() => {
			events.onError({type: 'networkError', details: 'fragLoadError', fatal: false, response: {code: 404}});
		});
		jump(10);
		act(() => void jest.advanceTimersByTime(0));
		// As Chrome: no source for a moment (NETWORK_NO_SOURCE)
		Object.assign(element, {currentTime: 0, readyState: 0, duration: NaN, paused: true, networkState: 3});
		raise('emptied', 'loadstart');
		jump(10);
		jump(10);
		act(() => events.onPlaylist());
		expect(log.slice(-1)).toEqual(['start at 67']);
	} finally {
		jest.useRealTimers();
	}
});

test('the original after a stream that failed: both on the line; the original of another video: its own line only', () => {
	const first = render(<VideoPlayer {...props} engine="stream" stream={stream} />);
	first.unmount();
	const original = (videoId: string) => {
		const view = render(<VideoPlayer {...props} manualTurn={null} videoId={videoId} />);
		const video = view.container.querySelector('video') as HTMLVideoElement;
		for (const [key, value] of [['videoWidth', 2160], ['videoHeight', 3840], ['clientWidth', 1920], ['clientHeight', 1080]] as const) Object.defineProperty(video, key, {value});
		act(() => {
			video.dispatchEvent(new Event('loadedmetadata'));
		});
		view.unmount();
		return lastVideoTurnLine();
	};
	expect(original('v')).toMatch(/^tizen server stream \(turn\).*first error: none; then tizen, orientation 6/);
	expect(original('w')).toMatch(/^tizen, orientation 6/);
});
