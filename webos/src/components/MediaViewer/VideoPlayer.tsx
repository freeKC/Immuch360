import React, {useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState} from 'react';
import {VideoPlayer as SandstoneVideoPlayer} from '@enact/sandstone/VideoPlayer';
import {features} from '../../platform/features';
import {platform} from '../../platform/detect';
import {
	fitMatters,
	noteStream,
	noteVideoOpened,
	noteVideoTurn,
	resolveVideoTurn,
	videoTurnTransform,
	type TurnDegrees,
	type VideoFit,
	type VideoOrientationInfo,
	type VideoTurnChoice,
} from '../../immuch360/video/orientation';
import type {VideoEngine} from '../../immuch360/video/avplayEngine';
import type {AvplayFailure, AvplayTurnShown} from '../../immuch360/video/avplaySession';
import {openStreamPlayer} from '../../immuch360/video/hlsEngine';
import {RealtimeSession, type OpenStreamPlayer, type StreamFailure, type StreamPosition} from '../../immuch360/video/realtimeSession';
import {OriginalHold} from '../../immuch360/video/playerHold';
import type {RealtimeSource} from '../../immuch360/video/realtime';
import {holdScreenSaver} from '../../utils/screenSaver';
import {AvplayMedia} from './AvplayMedia';
import {HeldMedia, type HoldLink} from './HeldMedia';
import css from './MediaViewer.module.less';

// Subset of the imperative API exposed by Sandstone's ApiDecorator (available on a ref
// to the decorated component).
export interface VideoPlayerApi {
	areControlsVisible: () => boolean;
	showControls: () => void;
	hideControls: () => void;
	// Immuch360: the remote's 10 s steps and play and pause keys
	jump: (seconds: number) => void;
	play: () => void;
	pause: () => void;
	getMediaState: () => {paused?: boolean; currentTime?: number; duration?: number};
	// Immuch360: the media node, whose error tells a video the TV cannot play; readyState from Samsung's AVPlay player,
	// whose node is no video element (AvplayMedia.tsx); holding from a player that takes over and shows no picture yet: the
	// position and the pause of getMediaState are those it was given (HeldMedia.tsx)
	getVideoNode: () => {error?: unknown; readyState?: number; holding?: boolean} | null;
}

interface VideoPlayerProps {
	src: string;
	// Immuch360: the asset the video is, for the diagnostics line
	videoId?: string;
	// Fired by Sandstone when its media controls show/hide. Documented as ({available}),
	// but forwardCustom drops the payload — read `areControlsVisible()` instead.
	onControlsAvailable?: (ev: {available?: boolean}) => void;
	// Not Sandstone's `playerRef` prop (that one exposes the DOM node, not the API).
	apiRef?: React.Ref<VideoPlayerApi>;
	// Immuch360: the orientation and stored size of the video (asset details), null while unknown: a video filmed upright
	// whose frames the player shows on their side is turned (src/immuch360/video/orientation.ts, issue 17)
	orientation?: VideoOrientationInfo | null;
	// Immuch360: the turn chosen with the viewer's "Turn the picture" and "Fit the picture" buttons, which replaces the
	// player's own; null for none
	manualTurn?: VideoTurnChoice | null;
	// Immuch360: what the picture is turned by now, and whether the fit changes anything, for the viewer's buttons
	onTurnShown?: (shown: VideoTurnShown) => void;
	// Immuch360: the player of the video: the HTML element, or Samsung's AVPlay player for a video that needs a turn on a
	// Samsung TV (src/immuch360/video/avplayEngine.ts). The viewer gives each engine and video a player of its own.
	engine?: VideoEngine;
	// Immuch360: where the video starts, in seconds: the time it had reached in the other player when it was switched
	startAt?: number;
	// Immuch360: the video goes on from another player at startAt, read when the player mounts: the position, the jumps and
	// the pause count from the start, before the picture shows (playerHold.ts). null for a video that is opened
	takesOver?: TakeOver | null;
	// Immuch360: AVPlay failed: the viewer plays the video in the HTML element instead
	onAvplayFailed?: (failure: AvplayFailure) => void;
	// Immuch360: how long AVPlay waits before it opens, so that the video element closed before frees the decoder
	avplayOpenDelayMs?: number;
	// Immuch360: what plays with the engine 'stream': the stream the Immich server converts while it plays
	stream?: VideoStream | null;
	// Immuch360: the type of the source (an HLS playlist of a media server's conversion, a Matroska file), video/mp4 by
	// default
	type?: string;
}

/** A video that goes on from another player */
export interface TakeOver {
	/** It was paused, and stays so */
	paused: boolean;
	/** The length of the video in seconds, where the library knows it */
	duration?: number | null;
}

/** The stream of the engine 'stream' (src/immuch360/video/realtimeSession.ts) */
export interface VideoStream {
	assetId: string;
	source: RealtimeSource;
	/** Why it plays and the video it is, for the diagnostics line */
	about: string;
	/** The length of the video in seconds, where the library knows it */
	duration?: number | null;
	/** The video waits for a server that is slow to convert it (true, again at each answer), or no longer does */
	onSlow?: (slow: boolean) => void;
	/** It failed: the viewer plays the original instead */
	onFailed: (failure: StreamFailure) => void;
	/** It closes without having failed: where the video was */
	onClosed?: (position: StreamPosition) => void;
	/** hls.js, a stand in of it in the tests */
	open?: OpenStreamPlayer;
}

/** What the player turns the picture by, once it knows the frames (VideoPlayer's onTurnShown) */
export interface VideoTurnShown {
	degrees: TurnDegrees;
	fit: VideoFit;
	fitMatters: boolean;
}

// Sandstone exposes VideoPlayer with a Slottable-only typing — `autoCloseTimeout`,
// `jumpBy`, `noAutoPlay`, `spotlightDisabled` and friends live on VideoPlayerBaseProps
// and are forwarded at runtime through Sandstone's HOC chain. Spread with an `as any`
// cast is the established pattern in this project (see SearchPanel onComplete).
//
// HIDDEN_BACK_LABEL acts as a stable CSS hook: Sandstone renders its own back button
// at top-left when controls are visible (duplicate of our MediaControls close X).
// We set a sentinel aria-label and hide via [aria-label="..."] in the LESS module —
// targeting the CSS-Modules hash directly would break on every Sandstone rebuild.
const HIDDEN_BACK_LABEL = 'immich-tv-internal-back-hidden';

// Immuch360: the player's Spotlight container (Sandstone's default id, kept), where the focus goes back from the buttons
// of the video's top bar; it enters at the handle that takes the keys while the transport bar is closed
export const PLAYER_SPOTLIGHT_ID = 'videoPlayer';

const PLAYER_PROPS = {
	autoCloseTimeout: 5000,
	jumpBy: 10,
	// Keep the transport bar closed on arrival: while hidden, left/right page between media
	// (intercepted by MediaViewer); OK/down opens it and left/right become seek again.
	noAutoShowMediaControls: true,
	spotlightDisabled: false,
	backButtonAriaLabel: HIDDEN_BACK_LABEL,
};

// Immuch360: marks the video element of the viewer (Sandstone hands the props it does not use to the <video>), so that
// the media events of this player are told from those of other videos (the test clip of the About page)
export const VIDEO_MARK = 'data-immuch360-video';
// (the HTML element, or the element of Samsung's AVPlay player, AvplayMedia.tsx)
const fromThisPlayer = (target: EventTarget | null): boolean => target instanceof HTMLElement && target.hasAttribute(VIDEO_MARK);
/** The video element of the viewer's player, null when none is open: its readyState tells whether it reached canplay */
export const viewerVideoElement = (): HTMLVideoElement | null => document.querySelector<HTMLVideoElement>(`video[${VIDEO_MARK}]`);
// The events after which a video no longer plays; 'waiting' (buffering) keeps the screen saver off
const STOPPED_EVENTS = ['pause', 'ended', 'emptied', 'error'];
// Immuch360: AVPlay opens this long after the player mounts (the video element of a switched video frees the decoder)
export const AVPLAY_OPEN_DELAY_MS = 300;

/**
 * Immuch360: frees the decoder of a video element that goes (a Samsung TV, where AVPlay may open next): Samsung's
 * multimedia FAQ says a <video> and AVPlay must not play at the same time, the source is emptied and load() called
 */
function releaseVideoElement(node: HTMLVideoElement | null): void {
	if (!node) return;
	try {
		node.pause();
		Array.from(node.querySelectorAll('source')).forEach((source) => source.removeAttribute('src'));
		node.removeAttribute('src');
		node.load();
	} catch {
		// the element goes anyway
	}
}

// Hands the player's API to the ref of the viewer, a function or an object
function passApi(ref: React.Ref<VideoPlayerApi> | undefined, api: VideoPlayerApi | null): void {
	if (typeof ref === 'function') ref(api);
	else if (ref) (ref as React.MutableRefObject<VideoPlayerApi | null>).current = api;
}

export const VideoPlayer: React.FC<VideoPlayerProps> = ({
	src,
	videoId = '',
	onControlsAvailable,
	apiRef,
	orientation,
	manualTurn,
	onTurnShown,
	engine = 'html',
	startAt = 0,
	takesOver = null,
	onAvplayFailed,
	avplayOpenDelayMs = AVPLAY_OPEN_DELAY_MS,
	stream = null,
	type: sourceType = 'video/mp4',
}) => {
	const avplay = engine === 'avplay';
	const converted = engine === 'stream';
	// As it was when the player mounted
	const [takeOver] = useState(takesOver);
	// Immuch360: the player's API for this component too (the pause below), and for the viewer through apiRef
	const ownApi = useRef<VideoPlayerApi | null>(null);
	const setApi = useCallback(
		(api: VideoPlayerApi | null) => {
			ownApi.current = api;
			passApi(apiRef, api);
		},
		[apiRef]
	);

	// Before the effects below, which note what they do with the video
	useLayoutEffect(() => noteVideoOpened(videoId), [videoId]);

	// Immuch360: on a Samsung TV the video pauses when the app is hidden (Samsung: "your application must handle
	// multitasking"). webOS suspends a hidden app by itself and keeps its behaviour (features.ts).
	useEffect(() => {
		if (!features().pauseVideoWhenHidden) return undefined;
		const onVisibilityChange = () => {
			if (document.hidden) ownApi.current?.pause();
		};
		document.addEventListener('visibilitychange', onVisibilityChange);
		return () => document.removeEventListener('visibilitychange', onVisibilityChange);
	}, []);

	// Immuch360: on a Samsung TV the screen saver stays off while the video plays (Samsung's "Setting Screensaver"
	// guide); webOS keeps a playing video awake by itself. Media events do not bubble: they are caught on their way down.
	useEffect(() => {
		if (!features().holdScreenSaverForVideo) return undefined;
		let release: (() => void) | null = null;
		const onPlaying = (event: Event) => {
			if (fromThisPlayer(event.target) && !release) release = holdScreenSaver();
		};
		const onStopped = (event: Event) => {
			if (!fromThisPlayer(event.target) || !release) return;
			release();
			release = null;
		};
		document.addEventListener('playing', onPlaying, true);
		STOPPED_EVENTS.forEach((type) => document.addEventListener(type, onStopped, true));
		return () => {
			document.removeEventListener('playing', onPlaying, true);
			STOPPED_EVENTS.forEach((type) => document.removeEventListener(type, onStopped, true));
			if (release) release();
		};
	}, []);

	// Immuch360: the video element is turned once the player knows the size of the frames (loadedmetadata), and again
	// when the asset's details come or a turn is chosen by hand; the player's controls are outside the element and stay
	// as they are. By itself on a Samsung TV only; a turn chosen by hand on every TV.
	const turnOrientation = orientation?.orientation ?? null;
	const turnWidth = orientation?.width ?? null;
	const turnHeight = orientation?.height ?? null;
	const manualDegrees = manualTurn?.degrees ?? null;
	const manualFit = manualTurn?.fit ?? null;
	const shownRef = useRef(onTurnShown);
	useEffect(() => {
		shownRef.current = onTurnShown;
	});
	useEffect(() => {
		// Samsung's AVPlay player turns the picture itself (AvplayMedia.tsx), the server has turned that of its stream
		if (avplay || converted) return undefined;
		// webOS only notes its own turn, for the diagnostics page, and leaves it to its player
		const {turnSidewaysVideo, reportedVideoSizeTellsTurn} = features();
		const rule = {reportedSizeTellsTurn: reportedVideoSizeTellsTurn};
		const manual: VideoTurnChoice | null = manualDegrees === null ? null : manualFit ? {degrees: manualDegrees, fit: manualFit} : {degrees: manualDegrees};
		// The element turned last: on closing it is already out of the page
		let turned: HTMLVideoElement | null = null;
		const apply = () => {
			const node = viewerVideoElement();
			if (!node) return;
			const input = {
				orientation: turnOrientation,
				width: turnWidth,
				height: turnHeight,
				frameWidth: node.videoWidth,
				frameHeight: node.videoHeight,
				boxWidth: node.clientWidth,
				boxHeight: node.clientHeight,
			};
			const resolved = resolveVideoTurn(input, manual, rule);
			const applies = resolved.source === 'manual' || turnSidewaysVideo;
			if (applies) {
				turned = node;
				node.style.transform = videoTurnTransform(resolved.turn);
			}
			const rect = typeof node.getBoundingClientRect === 'function' ? node.getBoundingClientRect() : null;
			noteVideoTurn(input, {platform: platform(), resolved, applied: applies, onScreen: rect ? {width: rect.width, height: rect.height} : null});
			// A turn by hand stands before the player knows its frames; its own turn only once it is set
			const degrees = resolved.source === 'manual' || (applies && resolved.turn) ? resolved.degrees : 0;
			shownRef.current?.({degrees, fit: resolved.fit, fitMatters: fitMatters(input)});
		};
		const onMetadata = (event: Event) => {
			if (fromThisPlayer(event.target)) apply();
		};
		apply();
		document.addEventListener('loadedmetadata', onMetadata, true);
		window.addEventListener('resize', apply);
		return () => {
			document.removeEventListener('loadedmetadata', onMetadata, true);
			window.removeEventListener('resize', apply);
			if (turned) turned.style.transform = '';
		};
	}, [avplay, converted, src, turnOrientation, turnWidth, turnHeight, manualDegrees, manualFit]);

	// Immuch360: a video that starts at a given time (a film resumed, or gone from AVPlay to the HTML element) goes there
	// once the element knows it; one of the viewer that goes on from another player has its hold for that, below
	useEffect(() => {
		if (avplay || converted || takeOver || !(startAt > 0)) return undefined;
		let done = false;
		const seek = (node: HTMLVideoElement | null) => {
			if (done || !node || node.readyState < 1) return;
			done = true;
			try {
				node.currentTime = startAt;
			} catch {
				// it starts from the beginning
			}
		};
		const onMetadata = (event: Event) => {
			if (fromThisPlayer(event.target)) seek(event.target as HTMLVideoElement);
		};
		seek(viewerVideoElement());
		document.addEventListener('loadedmetadata', onMetadata, true);
		return () => document.removeEventListener('loadedmetadata', onMetadata, true);
	}, [avplay, converted, takeOver, src, startAt]);

	// Immuch360: the stream of the server plays on the video element, which has no source of its own then; it is closed,
	// and its session on the server ended, before the element goes
	const streamRef = useRef(stream);
	const startAtRef = useRef(startAt);
	useLayoutEffect(() => {
		streamRef.current = stream;
		startAtRef.current = startAt;
	});
	const holdLink = useRef<HoldLink>({hold: null, update: null});
	const streamAssetId = converted ? stream?.assetId : undefined;
	useLayoutEffect(() => {
		const playing = streamRef.current;
		const media = viewerVideoElement();
		const link = holdLink.current;
		if (!streamAssetId || !playing || !media) return undefined;
		const session = new RealtimeSession({
			assetId: streamAssetId,
			media,
			source: playing.source,
			open: playing.open ?? openStreamPlayer,
			startAt: startAtRef.current,
			paused: takeOver?.paused,
			duration: playing.duration,
			onShown: () => link.update?.(),
			onSlow: (slow) => streamRef.current?.onSlow?.(slow),
			onFailed: (failure) => streamRef.current?.onFailed(failure),
			onClosed: (position) => streamRef.current?.onClosed?.(position),
		});
		noteStream(() => `${playing.about}, ${session.describe()}`);
		session.start();
		link.hold = session;
		link.update?.(true);
		return () => {
			link.hold = null;
			session.close();
		};
	}, [streamAssetId, takeOver]);

	// Immuch360: an original that goes on from another player
	const originalTakesOver = engine === 'html' && takeOver !== null;
	useLayoutEffect(() => {
		const media = viewerVideoElement();
		const link = holdLink.current;
		if (!originalTakesOver || !takeOver || !media) return undefined;
		const hold = new OriginalHold({
			media,
			startAt: startAtRef.current,
			paused: takeOver.paused,
			duration: takeOver.duration ?? null,
			onShown: () => link.update?.(),
		});
		link.hold = hold;
		hold.start();
		link.update?.(true);
		return () => {
			link.hold = null;
			hold.close();
		};
	}, [originalTakesOver, takeOver]);

	// Immuch360: on a Samsung TV the video element frees its decoder when it goes, before AVPlay opens
	useLayoutEffect(() => {
		if (avplay || !features().avplayForTurn) return undefined;
		return () => releaseVideoElement(viewerVideoElement());
	}, [avplay]);

	// Immuch360: what Sandstone hands Samsung's AVPlay player besides its own props (AvplayMedia.tsx)
	const failedRef = useRef(onAvplayFailed);
	useEffect(() => {
		failedRef.current = onAvplayFailed;
	});
	const avplayTurn = useMemo(
		() => ({
			info: turnOrientation === null && turnWidth === null && turnHeight === null ? null : {orientation: turnOrientation, width: turnWidth, height: turnHeight},
			manual: manualDegrees === null ? null : manualFit ? {degrees: manualDegrees, fit: manualFit} : {degrees: manualDegrees},
		}),
		[turnOrientation, turnWidth, turnHeight, manualDegrees, manualFit]
	);
	const onAvplayTurnShown = useCallback((shown: AvplayTurnShown) => shownRef.current?.(shown), []);
	const handleAvplayFailed = useCallback((failure: AvplayFailure) => failedRef.current?.(failure), []);
	const avplayProps = avplay
		? {
				videoComponent: AvplayMedia,
				avplayTurn,
				avplayStartAt: startAt,
				avplayTakesOver: takeOver ? (takeOver.duration ?? NaN) : undefined,
				avplayOpenDelayMs,
				onAvplayFailed: handleAvplayFailed,
				onAvplayTurnShown,
			}
		: null;

	// Immuch360: and the component of the stream and of an original that takes over, which keeps the position, the jumps and
	// the pause while it loads (HeldMedia.tsx)
	const heldProps = converted || originalTakesOver ? {videoComponent: HeldMedia, holdLink} : null;

	const playerProps = {...PLAYER_PROPS, noAutoPlay: takeOver?.paused ?? false, ...avplayProps, ...heldProps, onControlsAvailable, ref: setApi, [VIDEO_MARK]: ''};
	return (
		<SandstoneVideoPlayer {...(playerProps as any)} className={css.viewerMedia}>
			{converted ? null : <source src={src} type={sourceType} />}
		</SandstoneVideoPlayer>
	);
};

VideoPlayer.displayName = 'VideoPlayer';
