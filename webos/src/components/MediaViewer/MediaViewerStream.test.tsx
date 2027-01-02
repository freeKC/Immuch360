// Immuch360: when the viewer plays the stream the Immich server converts (issue 17, FreeKC's words of 1 January 2027: a
// format the TV cannot decode, a lack of power or of bandwidth): by itself, by the button of a video's top bar, and the
// way back to the original when the stream fails. The rules alone are in test/unit/realtime.test.mjs.
import React from 'react';
import {act, fireEvent, render, screen} from '@testing-library/react';
import {RepositoryProvider} from '../../domain/RepositoryContext';
import type {PhotoRepository} from '../../domain/PhotoRepository';
import type {TimelineAsset} from '../../domain/types';
import {useAssetRotation} from '../../hooks/useAssetRotation';
import {useWebOSKeys} from '../../hooks/useWebOSKeys';
import {MediaViewer} from './MediaViewer';
import {resetVideoSession, setKnownDecoders} from '../../immuch360/video/session';
import {askDecoders} from '../../immuch360/video/decoders';
import {resetAvplayEngine} from '../../immuch360/video/avplayEngine';
import {resetConversions, setConversionSetting, type RealtimeOffer} from '../../immuch360/video/realtime';
import type {StreamFailure} from '../../immuch360/video/realtimeSession';
import {fakeAvplay} from '../../immuch360/video/fakeAvplay';

jest.mock('../../immuch360/video/hlsEngine', () => ({streamsSupported: () => true, openStreamPlayer: jest.fn()}));
jest.mock('../../hooks/useAssetRotation', () => ({useAssetRotation: jest.fn()}));
jest.mock('../../hooks/useWebOSKeys', () => ({useWebOSKeys: jest.fn()}));
jest.mock('../../hooks/useAutoHideControls', () => ({useAutoHideControls: () => ({visible: false, show: () => {}, hide: () => {}})}));
let mockDetails: {details: Record<string, unknown> | null; settled: boolean};
jest.mock('../../hooks/useAssetDetails', () => ({
	useAssetDetails: () => mockDetails.details,
	// As the real one: nothing comes unless the viewer asks
	useAssetDetailsQuery: (_id: string, enabled: boolean) => (enabled ? mockDetails : {details: null, settled: false}),
}));
const mockFocus = jest.fn();
jest.mock('../../utils/spotlight', () => ({
	forceFocus: (id: string) => mockFocus(id),
	SpottableDiv: ({className}: {className?: string}) => <div className={className} />,
	createSpotlightContainer: () => ({className, children}: {className?: string; children?: React.ReactNode}) => <div className={className}>{children}</div>,
}));
const mockBar: {focusChange: ((focused: boolean) => void) | null} = {focusChange: null};
jest.mock('./MediaControls', () => ({
	ACTION_BAR_SPOTLIGHT_ID: 'media-viewer-actions',
	MediaControls: ({notice, actions, controlsVisible, onActionBarFocusChange}: {notice?: string; controlsVisible: boolean; actions: {key: string; label: string; text?: string; onClick: () => void}[]; onActionBarFocusChange: (focused: boolean) => void}) => {
		mockBar.focusChange = onActionBarFocusChange;
		return (
			<div data-testid="bar" data-visible={String(controlsVisible)}>
				{notice ? <p data-testid="notice">{notice}</p> : null}
				{actions.map((action) => (
					<button key={action.key} type="button" onClick={action.onClick} data-text={action.text ?? ''}>
						{action.label}
					</button>
				))}
			</div>
		);
	},
}));
type PlayerProps = {engine: string; startAt: number; stream: {about: string; onFailed: (failure: StreamFailure) => void; onSlow: (slow: boolean) => void} | null; apiRef: {current: unknown}};
const mockPlayer: {props: PlayerProps | null; mounts: string[]} = {props: null, mounts: []};
let mockMedia: {currentTime: number; paused: boolean; duration?: number};
let mockError: {code: number} | null;
let mockControls: boolean;
jest.mock('./VideoPlayer', () => {
	const {useEffect} = jest.requireActual('react');
	return {
		PLAYER_SPOTLIGHT_ID: 'videoPlayer',
		viewerVideoElement: () => ({error: mockError, readyState: 4, seeking: false}),
		VideoPlayer: (props: PlayerProps) => {
			mockPlayer.props = props;
			useEffect(() => {
				mockPlayer.mounts.push(props.engine);
				props.apiRef.current = {getMediaState: () => mockMedia, getVideoNode: () => ({error: !!mockError}), pause: () => {}, areControlsVisible: () => mockControls};
				return () => {
					props.apiRef.current = null;
				};
			}, []); // eslint-disable-line react-hooks/exhaustive-deps
			return <div data-testid="player" data-engine={props.engine} />;
		},
	};
});
jest.mock('../../immuch360/sphere/SphereView', () => ({SphereView: () => null}));
jest.mock('../../immuch360/details/AssetDetailsPanel', () => ({AssetDetailsPanel: () => null}));

const video: TimelineAsset = {id: 'v', type: 'VIDEO', ratio: 16 / 9, localDateTime: '2027-01-01', durationSeconds: 120};
const detailsOf = (more: Record<string, unknown> = {}) => ({
	details: {id: 'v', originalFileName: '20270101_101500.mp4', originalMimeType: 'video/mp4', orientation: '1', projectionType: null, width: 3840, height: 2160, fileSize: null, ...more},
	settled: true,
});
const upright = (more: Record<string, unknown> = {}) => detailsOf({orientation: '6', ...more});
let offer: jest.Mock;
let repository: PhotoRepository;

const serverSays = (answer: RealtimeOffer | Promise<RealtimeOffer>) => {
	offer = jest.fn(() => Promise.resolve(answer));
	repository = {
		previewUrl: (id: string) => `/preview/${id}`,
		fullsizeUrl: (id: string) => `/fullsize/${id}`,
		videoPlaybackUrl: (id: string) => `/video/${id}`,
		playsOriginal: () => Promise.resolve(true),
		serverTranscodes: true,
		realtime: {known: () => null, offer, playlistUrl: () => '', authorize: (url: string) => url, end: () => {}},
	} as unknown as PhotoRepository;
};
const samsung = (withAvplay = true) => {
	(window as {tizen?: unknown}).tizen = {application: {}};
	(window as {webapis?: unknown}).webapis = withAvplay ? {avplay: fakeAvplay().api} : {};
};
const flush = () =>
	act(async () => {
		for (let i = 0; i < 5; i++) await Promise.resolve();
	});
const mount = async (asset: TimelineAsset = video) => {
	(useAssetRotation as jest.Mock).mockReturnValue({rotation: 0, rotate: jest.fn(), notice: null, phase: 'idle'});
	const view = render(
		<RepositoryProvider repository={repository}>
			<MediaViewer getAssetAt={() => asset} totalCount={1} currentIndex={0} position="1 / 1" onClose={() => {}} onNavigate={() => {}} onStartSlideshow={() => {}} />
		</RepositoryProvider>
	);
	await flush();
	return view;
};
const engine = () => screen.queryByTestId('player')?.dataset.engine ?? null;
const notice = () => screen.queryByTestId('notice')?.textContent ?? null;
const labels = () => screen.queryAllByRole('button').map((button) => button.textContent);
const second = (media: Partial<typeof mockMedia> = {}) => {
	mockMedia = {...mockMedia, ...media};
	act(() => {
		jest.advanceTimersByTime(1000);
	});
};
const keys = () => (useWebOSKeys as jest.Mock).mock.calls[(useWebOSKeys as jest.Mock).mock.calls.length - 1][0];
const fail = (failure: Partial<StreamFailure> = {}) => act(() => mockPlayer.props?.stream?.onFailed({error: 'fragLoadTimeOut', status: null, at: 12, paused: false, ...failure}));

const CONVERT = 'Let the server convert this video';
const ORIGINAL = 'Play the original';
const PLAYING = 'Your server converts this video while it plays.';
const FAILED = 'The converted video did not play: the original plays instead.';

beforeEach(() => {
	jest.useFakeTimers();
	localStorage.clear();
	mockDetails = detailsOf();
	mockPlayer.props = null;
	mockPlayer.mounts = [];
	mockMedia = {currentTime: 0, paused: false};
	mockError = null;
	mockControls = false;
	mockFocus.mockClear();
	(useWebOSKeys as jest.Mock).mockReset();
	resetAvplayEngine();
	resetVideoSession();
	resetConversions();
	serverSays('on');
});
afterEach(() => {
	jest.useRealTimers();
	delete (window as {tizen?: unknown}).tizen;
	delete (window as {webapis?: unknown}).webapis;
});

describe('an upright video on a Samsung TV', () => {
	test.each([true, false])('the stream first (AVPlay there: %s), once, without the turn buttons, with a line that says so', async (withAvplay) => {
		samsung(withAvplay);
		mockDetails = upright();
		// A turn chosen by hand with an earlier version is for the original
		localStorage.setItem('immuch360_video_turns', JSON.stringify({v: {degrees: 90}}));
		await mount();
		expect(mockPlayer.mounts).toEqual(['stream']);
		expect(mockPlayer.props?.stream?.about).toBe('tizen server stream (turn), orientation 6, stored 3840 x 2160');
		expect(notice()).toBe(PLAYING);
		expect(labels()).toEqual([ORIGINAL]);
		// The player came after the viewer: the focus goes to it, not to the close button
		expect(mockFocus).toHaveBeenLastCalledWith('videoPlayer');
	});

	test('the yellow key does not turn the stream', async () => {
		samsung();
		mockDetails = upright();
		await mount();
		fireEvent.keyDown(window, {keyCode: 405});
		expect(localStorage.getItem('immuch360_video_turns')).toBeNull();
		expect(engine()).toBe('stream');
	});

	test('the stream fails: the original goes on from there as today, with one line for a few seconds and the turn buttons', async () => {
		samsung();
		mockDetails = upright();
		await mount();
		fail();
		expect(engine()).toBe('avplay');
		expect(mockPlayer.props?.startAt).toBe(12);
		expect(notice()).toBe(FAILED);
		expect(labels()).toEqual(['Turn the picture', CONVERT]);
		act(() => {
			jest.advanceTimersByTime(5000);
		});
		expect(notice()).toBeNull();
		expect(mockPlayer.mounts).toEqual(['stream', 'avplay']);
		expect(offer).toHaveBeenCalledTimes(1);
	});

	test('the server refuses: it is asked again for the next video', async () => {
		samsung();
		mockDetails = upright();
		await mount();
		fail({status: 400, at: 0});
		expect(offer).toHaveBeenLastCalledWith(true);
	});

	test.each(['off', 'absent', 'unknown'] as RealtimeOffer[])('the server does not offer it (%s): AVPlay as today, no button', async (answer) => {
		serverSays(answer);
		samsung();
		mockDetails = upright();
		await mount();
		expect(mockPlayer.mounts).toEqual(['avplay']);
		expect(labels()).toEqual(['Turn the picture']);
	});

	test('a silent server holds the video for 3 s at most; its late word brings the button only', async () => {
		let answer: (offer: RealtimeOffer) => void = () => {};
		serverSays(new Promise<RealtimeOffer>((done) => (answer = done)));
		samsung();
		mockDetails = upright();
		await mount();
		expect(engine()).toBeNull();
		act(() => {
			jest.advanceTimersByTime(3000);
		});
		expect(engine()).toBe('avplay');
		answer('on');
		await flush();
		expect(engine()).toBe('avplay');
		expect(labels()).toEqual(['Turn the picture', CONVERT]);
	});

	test('"Only when I ask": today\'s player, and the button converts it', async () => {
		setConversionSetting('ask');
		samsung();
		mockDetails = upright();
		await mount();
		expect(mockPlayer.mounts).toEqual(['avplay']);
		expect(labels()).toEqual(['Turn the picture', CONVERT]);
		fireEvent.click(screen.getByText(CONVERT));
		expect(engine()).toBe('stream');
	});

	test('filmed in 18:9, a 2:1 frame: the stream too', async () => {
		samsung();
		mockDetails = upright({width: 2160, height: 1080});
		await mount();
		expect(mockPlayer.mounts).toEqual(['stream']);
	});

	test('a 2:1 frame that lies, with nothing else said of it: the original, with the button', async () => {
		samsung();
		mockDetails = detailsOf({width: 2160, height: 1080});
		await mount();
		expect(engine()).toBe('html');
		expect(labels()).toEqual(['Turn the picture', CONVERT]);
	});
});

describe('an LG TV', () => {
	test('an upright video keeps its player, at once; the button switches it both ways at the time it reached', async () => {
		mockDetails = upright();
		await mount();
		expect(mockPlayer.mounts).toEqual(['html']);
		mockMedia.currentTime = 21;
		fireEvent.click(screen.getByText(CONVERT));
		expect(engine()).toBe('stream');
		expect(mockPlayer.props?.startAt).toBe(21);
		// The focus is back on the player
		expect(mockFocus).toHaveBeenLastCalledWith('videoPlayer');
		mockMedia.currentTime = 35;
		fireEvent.click(screen.getByText(ORIGINAL));
		expect(engine()).toBe('html');
		expect(mockPlayer.props?.startAt).toBe(35);
		expect(notice()).toBeNull();
	});

	test('"Always": every flat video plays from the stream', async () => {
		setConversionSetting('always');
		await mount();
		expect(mockPlayer.mounts).toEqual(['stream']);
	});

	test('a 360° video keeps its original, whatever the setting, without a button: the timeline says it, or its details', async () => {
		setConversionSetting('always');
		const view = await mount({...video, projectionType: 'EQUIRECTANGULAR'});
		expect(engine()).toBe('html');
		expect(offer).not.toHaveBeenCalled();
		view.unmount();
		mockDetails = detailsOf({projectionType: 'EQUIRECTANGULAR'});
		await mount();
		expect(engine()).toBe('html');
		expect(labels()).toEqual(['Turn the picture']);
	});
});

describe('a video the TV does not play', () => {
	test('an error before it starts: the stream once, without the message; the stream fails too: the message', async () => {
		await mount();
		expect(engine()).toBe('html');
		mockError = {code: 4};
		second();
		expect(engine()).toBe('stream');
		expect(screen.queryByRole('alert')).toBeNull();
		expect(mockPlayer.props?.stream?.about).toBe('browser server stream (failed after media error 4), orientation 1, stored 3840 x 2160');
		fail({at: 0});
		expect(engine()).toBeNull();
		expect(screen.getByRole('alert').textContent).toContain('This TV could not play this video (video/mp4, 3840 × 2160).');
		expect(mockPlayer.mounts).toEqual(['html', 'stream']);
	});

	test('a decode error on the way: the stream goes on from there', async () => {
		await mount();
		second({currentTime: 1});
		second({currentTime: 2});
		mockError = {code: 3};
		second({currentTime: 2.4});
		expect(engine()).toBe('stream');
		expect(mockPlayer.props?.startAt).toBe(2.4);
	});

	test('nothing in 20 s: the stream', async () => {
		await mount();
		for (let i = 0; i < 20; i++) second();
		expect(engine()).toBe('stream');
		expect(mockPlayer.props?.stream?.about).toContain('failed after not started in 20 s');
	});

	test('a size past the decoders: the stream instead of the message', async () => {
		setKnownDecoders(
			await askDecoders({
				canPlayType: () => 'probably',
				isTypeSupported: () => true,
				decodingInfo: async (config) => {
					const ok = (config as {video: {width: number}}).video.width <= 3840;
					return {supported: ok, smooth: ok, powerEfficient: ok};
				},
			})
		);
		mockDetails = detailsOf({width: 7680, height: 4320, fileSize: 1000});
		await mount();
		expect(engine()).toBe('stream');
		expect(labels()).toEqual([]);
		fail({at: 0});
		expect(screen.getByRole('alert').textContent).toContain('This TV cannot decode videos above 4K');
	});

	test('"Only when I ask": the message, with the button that has the server convert it from there', async () => {
		setConversionSetting('ask');
		await mount();
		second({currentTime: 1});
		second({currentTime: 30});
		mockError = {code: 3};
		second();
		expect(engine()).toBeNull();
		expect(screen.getByRole('alert').textContent).toContain('This TV could not play this video');
		expect(mockFocus).toHaveBeenLastCalledWith('media-viewer-video-message-convert');
		act(() => keys().onArrowDown());
		expect(mockFocus).toHaveBeenLastCalledWith('media-viewer-video-back');
		act(() => keys().onArrowUp());
		expect(mockFocus).toHaveBeenLastCalledWith('media-viewer-video-message-convert');
		fireEvent.click(screen.getByText(CONVERT));
		expect(engine()).toBe('stream');
		expect(mockPlayer.props?.startAt).toBe(30);
		// The stream does not play either, nor the original again: the message alone
		fail({at: 30});
		second();
		expect(screen.getByRole('alert').textContent).not.toContain(CONVERT);
	});

	test('a video that may be a panorama is not converted by itself: the same message and button', async () => {
		mockDetails = detailsOf({width: 5760, height: 2880});
		await mount();
		mockError = {code: 4};
		second();
		expect(mockPlayer.mounts).toEqual(['html']);
		expect(screen.getByRole('alert').textContent).toContain(CONVERT);
	});

	test('a server that does not offer it: the message, as today', async () => {
		serverSays('off');
		await mount();
		mockError = {code: 4};
		second();
		expect(screen.getByRole('alert').textContent).toContain('This TV could not play this video');
	});
});

describe('a video that waits for the network', () => {
	const waits = (times: number, from = 1) => {
		let at = from;
		for (let n = 0; n < times; n++) {
			for (let i = 0; i < 4; i++) second({currentTime: ++at});
			for (let i = 0; i < 3; i++) second();
		}
	};

	test('three waits: nothing switches by itself, the button is offered in words with the focus; OK switches', async () => {
		await mount();
		second({currentTime: 1});
		waits(2);
		expect(screen.getByText(CONVERT).dataset.text).toBe('');
		waits(1, 20);
		expect(engine()).toBe('html');
		expect(screen.getByText(CONVERT).dataset.text).toBe(CONVERT);
		expect(mockFocus).toHaveBeenLastCalledWith('media-viewer-video-convert');
		fireEvent.click(screen.getByText(CONVERT));
		expect(engine()).toBe('stream');
	});

	test('no answer: the focus goes back to the player after 10 s, and the offer does not come twice for this video', async () => {
		await mount();
		second({currentTime: 1});
		waits(3);
		act(() => mockBar.focusChange?.(true));
		mockFocus.mockClear();
		act(() => {
			jest.advanceTimersByTime(10000);
		});
		expect(mockFocus).toHaveBeenLastCalledWith('videoPlayer');
		expect(screen.getByText(CONVERT).dataset.text).toBe('');
		waits(4, 100);
		expect(screen.getByText(CONVERT).dataset.text).toBe('');
		expect(engine()).toBe('html');
	});

	test('"Only when I ask": no offer, the button stays as it is', async () => {
		setConversionSetting('ask');
		await mount();
		second({currentTime: 1});
		waits(4);
		expect(screen.getByText(CONVERT).dataset.text).toBe('');
		expect(mockFocus).not.toHaveBeenCalledWith('media-viewer-video-convert');
	});

	test('no server to convert it: no offer', async () => {
		serverSays('off');
		await mount();
		second({currentTime: 1});
		waits(4);
		expect(labels()).toEqual(['Turn the picture']);
	});

	test('the stream that stalls: its own line', async () => {
		setConversionSetting('always');
		await mount();
		second({currentTime: 1});
		second({currentTime: 2});
		for (let i = 0; i < 9; i++) second();
		expect(notice()).toBe('The video stalls: the server or the network is too slow for it.');
	});
});

describe('a server that is slow to convert the video', () => {
	const SLOW = 'Your server is slow to convert this video.';
	const slow = (value: boolean) => act(() => mockPlayer.props?.stream?.onSlow(value));

	test('one line while it lasts, and once the way to the original, in words and with the focus', async () => {
		samsung();
		mockDetails = upright();
		await mount();
		slow(true);
		expect(notice()).toBe(SLOW);
		expect(engine()).toBe('stream');
		expect(screen.getByText(ORIGINAL).dataset.text).toBe(ORIGINAL);
		expect(mockFocus).toHaveBeenLastCalledWith('media-viewer-video-convert');
		act(() => {
			jest.advanceTimersByTime(10000);
		});
		expect(screen.getByText(ORIGINAL).dataset.text).toBe('');
		// The top bar stays with the line
		expect(screen.getByTestId('bar').dataset.visible).toBe('true');
		mockFocus.mockClear();
		slow(true);
		expect(notice()).toBe(SLOW);
		expect(mockFocus).not.toHaveBeenCalled();
		slow(false);
		expect(notice()).toBe(PLAYING);
		expect(screen.getByTestId('bar').dataset.visible).toBe('false');
		expect(mockPlayer.mounts).toEqual(['stream']);
	});

	test('OK on it: the original, without the line', async () => {
		samsung();
		mockDetails = upright();
		await mount();
		slow(true);
		fireEvent.click(screen.getByText(ORIGINAL));
		expect(engine()).toBe('avplay');
		expect(notice()).toBeNull();
		expect(screen.getByText(CONVERT).dataset.text).toBe('');
	});

	test('not over the transport bar: at the next answer of the server', async () => {
		setConversionSetting('always');
		await mount();
		mockControls = true;
		slow(true);
		expect(screen.getByText(ORIGINAL).dataset.text).toBe('');
		mockControls = false;
		slow(true);
		expect(screen.getByText(ORIGINAL).dataset.text).toBe(ORIGINAL);
	});

	test('the line in place of the one of a stall, and no way to an original that did not play', async () => {
		await mount();
		mockError = {code: 4};
		second();
		mockError = null;
		second({currentTime: 1});
		second({currentTime: 2});
		for (let i = 0; i < 9; i++) second();
		slow(true);
		expect(notice()).toBe(SLOW);
		expect(screen.getByText(ORIGINAL).dataset.text).toBe('');
	});

	test.each([
		['"Only when I ask"', () => setConversionSetting('ask')],
		['a guessed panorama', () => void (mockDetails = detailsOf({width: 5760, height: 2880}))],
	])('%s, the original did not play and the button of its message converts it: no way to it, also once the video is opened again', async (_name, given) => {
		given();
		const view = await mount();
		mockError = {code: 4};
		second();
		mockError = null;
		fireEvent.click(screen.getByText(CONVERT));
		expect(engine()).toBe('stream');
		mockFocus.mockClear();
		slow(true);
		expect(notice()).toBe(SLOW);
		expect(mockFocus).not.toHaveBeenCalled();
		expect(screen.getByText(ORIGINAL).dataset.text).toBe('');
		view.unmount();
		await mount();
		expect(engine()).toBe('stream');
		slow(true);
		expect(notice()).toBe(SLOW);
		expect(screen.getByText(ORIGINAL).dataset.text).toBe('');
	});

	test('"Only when I ask", the stream chosen while the original plays: the way back is offered', async () => {
		setConversionSetting('ask');
		await mount();
		fireEvent.click(screen.getByText(CONVERT));
		slow(true);
		expect(screen.getByText(ORIGINAL).dataset.text).toBe(ORIGINAL);
	});

	test('the original did not play once, then it does: chosen from there, the stream offers the way back again', async () => {
		setConversionSetting('ask');
		await mount();
		mockError = {code: 4};
		second();
		mockError = null;
		fireEvent.click(screen.getByText(CONVERT));
		fireEvent.click(screen.getByText(ORIGINAL));
		fireEvent.click(screen.getByText(CONVERT));
		slow(true);
		expect(screen.getByText(ORIGINAL).dataset.text).toBe(ORIGINAL);
	});

	test('it fails in the end: the original, and the line that says so', async () => {
		samsung();
		mockDetails = upright();
		await mount();
		slow(true);
		fail({error: 'server too slow'});
		expect(engine()).toBe('avplay');
		expect(notice()).toBe(FAILED);
		expect(screen.getByText(CONVERT).dataset.text).toBe('');
	});
});

test('Up opens the top bar on the button where there is no turn: on the stream, and in the package of the Samsung store', async () => {
	samsung();
	mockDetails = upright();
	await mount();
	act(() => keys().onArrowUp());
	expect(mockFocus).toHaveBeenLastCalledWith('media-viewer-video-convert');
});
