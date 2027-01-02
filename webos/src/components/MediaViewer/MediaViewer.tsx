import React, {useCallback, useEffect, useMemo, useRef, useState} from 'react';
import Button from '@enact/sandstone/Button';
import Spotlight from '@enact/spotlight';
import {useWebOSKeys, type ArrowHandler} from '../../hooks/useWebOSKeys';
import {useOnline} from '../../hooks/useOnline';
import {features} from '../../platform/features';
import {platform} from '../../platform/detect';
import {useAutoHideControls} from '../../hooks/useAutoHideControls';
import {useAssetRotation} from '../../hooks/useAssetRotation';
import {useAssetDetailsQuery} from '../../hooks/useAssetDetails';
import {usePhotoZoom} from '../../hooks/usePhotoZoom';
import {usePhotoLoading} from '../../hooks/usePhotoLoading';
import {useRepository} from '../../domain/RepositoryContext';
import {createSpotlightContainer, forceFocus, SpottableDiv} from '../../utils/spotlight';
import type {TimelineAsset} from '../../domain/types';
import {i18nKey, t} from '../../immuch360/i18n';
import {
	CONTROLS_HIDE_AFTER_MS,
	SEEK_STEP_SECONDS,
	VIDEO_STALL_MS,
	photoArrows,
	photoRotationStep,
	playPauseWantsPlay,
	remoteAction,
	videoArrows,
	type PhotoArrow,
} from '../../immuch360/keys';
import {isForced360, setForced360, setSphereChoice, sphereChoice, type SphereChoice} from '../../immuch360/forced360';
import {isEquirectangularProjection, isShownAs360, nextStereoLayout, type SphereView as ResolvedSphereView, type StereoLayout} from '../../immuch360/sphere/rules';
import {SphereView, type SphereViewHandle} from '../../immuch360/sphere/SphereView';
import {AssetDetailsPanel} from '../../immuch360/details/AssetDetailsPanel';
import {RotationIndicator} from '../../immuch360/rotation/RotationIndicator';
import {FULLSIZE_FROM_SCALE, wantsFullsize} from '../../immuch360/photoSize';
import {decoderCeiling, exceedsCeiling} from '../../immuch360/video/decoders';
import {
	flatVideoNotice,
	nextStallState,
	stallNotice,
	startAdvice,
	videoBitrateMbps,
	videoStart,
	type StallState,
	type VideoAdvice,
	type VideoGateInput,
} from '../../immuch360/video/limits';
import {holdsFlatVideoNotice} from '../../immuch360/video/session';
import {nextTurn} from '../../immuch360/video/orientation';
import {avplayFailedFor, avplayUsable, chooseVideoEngine, noteAvplayFailure, type VideoEngine} from '../../immuch360/video/avplayEngine';
import type {AvplayFailure} from '../../immuch360/video/avplaySession';
import {VIEWER_MARK} from '../../immuch360/video/avplayPage';
import {
	chooseConversion,
	conversionSetting,
	nextWaitState,
	noteStreamFailure,
	originalBroken,
	setVideoChoice,
	streamFailedFor,
	videoChoice,
	type VideoChoice,
	type WaitState,
} from '../../immuch360/video/realtime';
import type {StreamFailure, StreamPosition} from '../../immuch360/video/realtimeSession';
import {streamsSupported} from '../../immuch360/video/hlsEngine';
import {useRealtimeOffer} from '../../immuch360/video/useConversion';
import {setVideoTurnChoice, videoTurnChoice} from '../../immuch360/video/turnChoice';
import {usePlaysOriginal, useVideoGate, useVideoSession} from '../../immuch360/video/useVideoGate';
import {MediaControls, type ViewerAction} from './MediaControls';
import {PLAYER_SPOTLIGHT_ID, VideoPlayer, VideoPlayerApi, viewerVideoElement, type TakeOver, type VideoStream, type VideoTurnShown} from './VideoPlayer';
import {PhotoLoading, ZoomLevel} from './PhotoStatus';
import css from './MediaViewer.module.less';

interface MediaViewerProps {
	getAssetAt: (index: number) => TimelineAsset | null;
	totalCount: number;
	currentIndex: number;
	position: string;
	onClose: () => void;
	onNavigate: (direction: 'prev' | 'next') => void;
	onStartSlideshow: () => void;
}

const VIEWER_SPOTLIGHT_ID = 'media-viewer';
const STAGE_SPOTLIGHT_ID = 'media-viewer-stage';
// Immuch360: OK on a photo focuses this button, as the Flutter viewer does on Android TV for a 360° photo
const ZOOM_IN_SPOTLIGHT_ID = 'media-viewer-zoom-in';
// Immuch360: the Back button under the message of a video that does not play
const VIDEO_BACK_SPOTLIGHT_ID = 'media-viewer-video-back';
// Immuch360: and the button beside it that plays the stream of the server instead
const VIDEO_MESSAGE_CONVERT_SPOTLIGHT_ID = 'media-viewer-video-message-convert';
// Immuch360: the "Turn the picture" button of a video's top bar, where Up takes the focus (issue 17)
const VIDEO_TURN_SPOTLIGHT_ID = 'media-viewer-video-turn';
// Immuch360: the button of a video's top bar that switches between the original and the stream the server converts
const VIDEO_CONVERT_SPOTLIGHT_ID = 'media-viewer-video-convert';
// How long the viewer offers the stream, its button focused, to a video that waits again and again
const CONVERT_OFFER_MS = 10000;
// readyState from which a video can play (HTMLMediaElement.HAVE_FUTURE_DATA, the canplay event)
const HAVE_FUTURE_DATA = 3;
// Immuch360: the duration the player found, once its metadata is in
const knownDuration = (duration: number | undefined): number | null => (duration !== undefined && Number.isFinite(duration) && duration > 0 ? duration : null);
// Immuch360: a position that moved by less than this (seconds) is a player that stands where it was sent
const STILL_S = 0.05;
// Immuch360: what lightens a heavy original, as a sentence
const adviceText = (advice: VideoAdvice): string => (advice === 'transcode' ? t('webos_video_advice_transcode') : t('webos_video_advice_wired'));
// Trap Spotlight inside the viewer so D-pad can't reach the underlying rail/grid (which would
// trigger NavigationRail's focus-based expand and other surprises).
const ViewerContainer = createSpotlightContainer({enterTo: 'last-focused'});

// Immuch360: the arrows turn a 360° photo and zoom or move a flat one, so only OK brings the controls back. A constant:
// a new list at each render would install the listener of useAutoHideControls again, after the arrows' one.
const PHOTO_REVEAL_KEYS: readonly string[] = ['Enter'];

// Immuch360: the name of each 3D layout on the 2D/3D button, held through i18nKey so that tools/build-i18n.mjs bundles
// the three texts (a key chosen by a ternary inside t() is not seen by it)
const STEREO_LAYOUT_NAMES: Record<StereoLayout, string> = {
	mono: i18nKey('panorama_stereo_mono'),
	topBottom: i18nKey('panorama_stereo_top_bottom'),
	leftRight: i18nKey('panorama_stereo_left_right'),
};

// Immuch360: a photo whose shape is 2:1 within 2% may be one a 360° camera stitched without GPano tags; its details
// (name, camera) tell, so they are fetched for it
const looksEquirect = (ratio: number) => Math.abs(ratio / 2 - 1) <= 0.02;

// useWebOSKeys preventDefaults + stops propagation before calling the handler, so a no-op
// is enough to fully swallow a key (Spotlight never sees it → focus can't leak).
const swallowKey = () => {};
const focusStage = () => forceFocus(STAGE_SPOTLIGHT_ID);
const focusMessageBack = () => forceFocus(VIDEO_BACK_SPOTLIGHT_ID);
const focusMessageConvert = () => forceFocus(VIDEO_MESSAGE_CONVERT_SPOTLIGHT_ID);

export const MediaViewer: React.FC<MediaViewerProps> = React.memo(({getAssetAt, totalCount, currentIndex, position, onClose, onNavigate, onStartSlideshow}) => {
	const repository = useRepository();
	// Immuch360: a video that fails while the TV is offline says so, not that the TV cannot play it
	const online = useOnline();
	const asset = getAssetAt(currentIndex);

	const handlePrev = useCallback(() => {
		if (currentIndex > 0) onNavigate('prev');
	}, [onNavigate, currentIndex]);

	const handleNext = useCallback(() => {
		if (currentIndex < totalCount - 1) onNavigate('next');
	}, [onNavigate, currentIndex, totalCount]);

	const isVideo = asset?.type === 'VIDEO';

	// Immuch360: is this photo shown on the 360° sphere? The server's flag, the user's "View as 360°", or a 360° camera
	// that stitched it (its details tell). Raw files of 360° cameras never are.
	const [forcedVersion, setForcedVersion] = useState(0);
	const forced = useMemo(() => (asset ? isForced360(asset.id) : false), [asset, forcedVersion]); // eslint-disable-line react-hooks/exhaustive-deps
	const flagged = isEquirectangularProjection(asset?.projectionType);
	// Immuch360: the details panel (Info, I, or its button) stays open from one item to the next until Info or Back
	const [detailsOpen, setDetailsOpen] = useState(false);
	const toggleDetails = useCallback(() => setDetailsOpen((open) => !open), []);
	// Immuch360: a flat photo zoomed in past 2x shows its full-size picture, once its size is known to fit a TV
	const [zoomedPast2x, setZoomedPast2x] = useState(false);
	// Immuch360: the video that did not play (a media error, or not started after 20 s): a message replaces the player.
	// mediaDuration: the duration the player had found, for the bitrate when the asset does not tell it.
	// why: the media error, for the diagnostics line.
	const [videoFailure, setVideoFailure] = useState<{assetId: string; kind: 'error' | 'notStarted'; mediaDuration: number | null; why: string} | null>(null);
	const videoFailed = isVideo && !!asset && videoFailure?.assetId === asset.id;
	// Immuch360: the video that stalled after it started (limits.ts, nextStallState): its notice stays with it, and the
	// controls show while it stalls (active)
	const [videoStall, setVideoStall] = useState<{assetId: string; active: boolean; mediaDuration: number | null} | null>(null);
	const stallSeen = isVideo && !!asset && videoStall?.assetId === asset.id;
	// Immuch360: what the session knows of the TV's video (src/immuch360/video/session.ts). Where its decoders refused a
	// size, a video's own size is read before it plays, and one past the ceiling does not start (limits.ts).
	const {decoders, frames} = useVideoSession();
	const ceiling = useMemo(() => decoderCeiling(decoders), [decoders]);
	const sizeBeforePlay = isVideo && !!ceiling;
	// Immuch360: the stream the server converts while the video plays (src/immuch360/video/realtime.ts): what the setting
	// and the server say. A share, a 360° video and a TV without Media Source ask nothing.
	const setting = useMemo(() => conversionSetting(), [asset?.id]); // eslint-disable-line react-hooks/exhaustive-deps
	const streamSource = isVideo && !flagged && streamsSupported() ? repository.realtime : undefined;
	const {offer, late: offerLate} = useRealtimeOffer(streamSource, isVideo ? asset?.id : undefined);
	const streamOffered = !!streamSource && offer === 'on';
	const {details, settled: detailsSettled} = useAssetDetailsQuery(
		asset?.id,
		!!asset &&
			(detailsOpen || zoomedPast2x || videoFailed || stallSeen || sizeBeforePlay || streamOffered || (isVideo && features().turnSidewaysVideo) || (!isVideo && (flagged || forced || looksEquirect(asset.ratio) || repository.detailsForEveryPhoto === true)))
	);
	let videoSize: VideoGateInput['size'] = null;
	if (sizeBeforePlay) videoSize = details ? {width: details.width, height: details.height} : detailsSettled ? null : undefined;
	// Immuch360: whether the server plays the original, asked for a video past the ceiling, one that did not start and one
	// that stalls (a HEAD request on Immich, src/api/ImmichRepository.ts)
	const pastCeiling = sizeBeforePlay && !!ceiling && !!details?.width && !!details.height && exceedsCeiling(details.width, details.height, ceiling);
	const playsOriginal = usePlaysOriginal(repository, isVideo ? asset?.id : undefined, details?.fileSize ?? null, pastCeiling || videoFailed || stallSeen);
	const gate = useVideoGate(isVideo ? asset?.id : undefined, ceiling, videoSize, playsOriginal);
	// Immuch360: what the player turns a video filmed upright by, on a Samsung TV (src/immuch360/video/orientation.ts)
	const detailsOfVideo = isVideo && !!details && details.id === asset?.id ? details : null;
	const videoOrientation = useMemo(
		() => (detailsOfVideo ? {orientation: detailsOfVideo.orientation, width: detailsOfVideo.width, height: detailsOfVideo.height} : null),
		[detailsOfVideo]
	);
	// Immuch360: whether the video plays from its original or from the server's stream: by itself for an upright one on a
	// Samsung TV, one past the decoders and one that failed; as the setting or the button of its top bar says.
	// [conversionVersion] reads the choice and the failures of the session again.
	const [conversionVersion, setConversionVersion] = useState(0);
	const conversion = useMemo(
		() =>
			chooseConversion({
				setting,
				supported: !!streamSource,
				offer,
				offerLate,
				details: detailsOfVideo ?? (detailsSettled ? null : undefined),
				video360: flagged,
				tvCannotTurn: features().serverTurnsVideo,
				tooLarge: gate.kind === 'tooLarge',
				failed: videoFailed && online,
				choice: asset ? videoChoice(asset.id) : null,
				streamFailed: !!asset && streamFailedFor(asset.id),
			}),
		[setting, streamSource, offer, offerLate, detailsOfVideo, detailsSettled, flagged, gate.kind, videoFailed, online, asset, conversionVersion] // eslint-disable-line react-hooks/exhaustive-deps
	);
	const converted = isVideo && conversion.plays === 'converted';
	// Immuch360: the video waits for a server that is slow to convert it (segmentPatience.ts)
	const [streamSlow, setStreamSlow] = useState<string | null>(null);
	const slowSeen = converted && !!asset && streamSlow === asset.id;
	// Immuch360: the turn of a video chosen by hand ("Turn the picture", "Fit the picture", the yellow and blue keys),
	// kept for the video (turnChoice.ts), and what the player turns it by now (its own turn until one is chosen). The
	// package of the Samsung store offers no turn by hand (features.ts, videoTurnByHand): there a video keeps the turn the
	// player gives it, even one chosen in another package.
	const turnByHand = features().videoTurnByHand;
	const [turnVersion, setTurnVersion] = useState(0);
	const manualTurn = useMemo(() => (isVideo && asset && turnByHand ? videoTurnChoice(asset.id) : null), [asset, isVideo, turnByHand, turnVersion]); // eslint-disable-line react-hooks/exhaustive-deps
	// Immuch360: on a Samsung TV a video that needs a turn plays through Samsung's AVPlay player, which turns it; every
	// other one, and one AVPlay failed, keeps the HTML element (src/immuch360/video/avplayEngine.ts). Where AVPlay may
	// play, the player waits for the details (the orientation) so that a video does not start in one player and go on
	// in the other.
	// Immuch360: where the video was when its last player gave way (a switch by hand, a failure, whatever the two players
	// are), and whether it was paused: the next player starts there. The one place for it, set wherever the player changes;
	// a player that showed nothing yet hands on what it was given (playerHold.ts). null for a video that is opened.
	const [handed, setHanded] = useState<{assetId: string; at: number; paused: boolean} | null>(null);
	const video360Flag = isVideo && flagged;
	// The player's API (Sandstone's), for the keys, the start check and the time of a switch
	const playerApiRef = useRef<VideoPlayerApi | null>(null);
	const mayUseAvplay = isVideo && !!asset && !video360Flag && avplayUsable() && !avplayFailedFor(asset.id);
	const originalEngine = mayUseAvplay ? chooseVideoEngine({usable: true, video360: false, failed: false, orientation: videoOrientation, manual: manualTurn}) : 'html';
	const engine: VideoEngine = converted ? 'stream' : originalEngine;
	const engineKnown = !mayUseAvplay || manualTurn !== null || detailsSettled || !!detailsOfVideo;
	const taken = isVideo && handed !== null && handed.assetId === asset?.id ? handed : null;
	const takesOver: TakeOver | null = taken ? {paused: taken.paused, duration: asset?.durationSeconds} : null;
	const playerShown = converted || (isVideo && conversion.plays === 'original' && gate.kind === 'play' && !videoFailed && engineKnown);
	const [turnShown, setTurnShown] = useState<(VideoTurnShown & {assetId: string}) | null>(null);
	const shownTurn = isVideo && asset && turnShown?.assetId === asset.id ? turnShown : null;
	const turnAssetId = isVideo ? asset?.id : undefined;
	const handleTurnShown = useCallback(
		(shown: VideoTurnShown) => {
			if (!turnAssetId) return;
			setTurnShown((was) =>
				was && was.assetId === turnAssetId && was.degrees === shown.degrees && was.fit === shown.fit && was.fitMatters === shown.fitMatters ? was : {...shown, assetId: turnAssetId}
			);
		},
		[turnAssetId]
	);
	// Each press turns the picture as it shows a quarter turn further (clockwise, or back with the blue key); the choice
	// replaces the player's own turn from then on
	const turnVideo = useCallback(
		(step: 1 | -1) => {
			if (!turnAssetId || !turnByHand || engine === 'stream') return;
			// The first turn by hand of a video in the HTML element moves it to AVPlay, at the time it had reached
			if (engine === 'html' && mayUseAvplay) setHanded({assetId: turnAssetId, at: playerApiRef.current?.getMediaState().currentTime ?? 0, paused: false});
			const current = shownTurn?.degrees ?? manualTurn?.degrees ?? 0;
			setVideoTurnChoice(turnAssetId, {degrees: nextTurn(current, step), fit: manualTurn?.fit});
			setTurnVersion((n) => n + 1);
		},
		[turnAssetId, turnByHand, shownTurn, manualTurn, engine, mayUseAvplay]
	);
	// The proportions of the file or those the player reports, where they differ (a Samsung TV stretches the frames)
	const fitVideo = useCallback(() => {
		if (!turnAssetId || !turnByHand) return;
		const degrees = shownTurn?.degrees ?? manualTurn?.degrees ?? 0;
		const fit = (shownTurn?.fit ?? manualTurn?.fit) === 'file' ? 'player' : 'file';
		setVideoTurnChoice(turnAssetId, {degrees, fit});
		setTurnVersion((n) => n + 1);
	}, [turnAssetId, turnByHand, shownTurn, manualTurn]);
	// Immuch360: the bitrate of the file, from its size and the asset's duration (else the one the player found)
	const mediaDuration = (videoFailed ? videoFailure?.mediaDuration : null) ?? (stallSeen ? videoStall?.mediaDuration : null) ?? null;
	const heavy = {
		playsOriginal,
		bitrate: isVideo ? videoBitrateMbps(details?.fileSize, asset?.durationSeconds || mediaDuration) : null,
		serverTranscodes: repository.serverTranscodes === true,
	};
	// Immuch360: why a video does not play, in the middle of the screen with Back, where the player would be
	let videoMessage: string | null = null;
	if (isVideo && conversion.plays !== 'original') {
		// The stream plays, or the server is asked about it
	} else if (isVideo && gate.kind === 'tooLarge') {
		videoMessage = t('webos_video_too_large', {size: gate.size, width: String(gate.width), height: String(gate.height)});
	} else if (videoFailed && !online) {
		videoMessage = t('webos_error_offline');
	} else if (videoFailed) {
		const size = details?.width && details.height ? `${details.width} × ${details.height}` : null;
		const format = [details?.originalMimeType, size].filter(Boolean).join(', ') || t('unknown');
		videoMessage = videoFailure?.kind === 'notStarted' ? t('webos_video_not_started', {format}) : t('webos_video_cannot_play', {format});
		// A heavy original can fail to start as it stalls: its bitrate and what lightens it
		const advice = videoFailure?.kind === 'notStarted' ? startAdvice(heavy) : null;
		if (advice && heavy.bitrate !== null) videoMessage += ` ${t('webos_video_file_bitrate', {bitrate: heavy.bitrate})} ${adviceText(advice)}`;
	}
	// Immuch360: the notice of a video that stalled, which goes on playing: the bitrate of the original and what lightens
	// it, or only that the link is too slow for a transcode
	let stallText: string | null = null;
	if (stallSeen && playerShown) {
		const stall = stallNotice(heavy);
		if (converted) stallText = t('webos_realtime_stalls');
		else if (stall.kind === 'heavy') stallText = t('webos_video_stalls_heavy', {bitrate: heavy.bitrate ?? 0});
		else if (stall.kind === 'heavyUnknown') stallText = t('webos_video_stalls_heavy_unknown');
		else stallText = t('webos_video_stalls_slow_link');
		if (!converted && stall.advice) stallText += ` ${adviceText(stall.advice)}`;
	}
	// The same wait, and its cause is known
	if (slowSeen) stallText = t('webos_realtime_slow');
	// Immuch360: a video that does not play, and that the viewer does not convert by itself: the button goes with the message
	const messageConverts = !!videoMessage && online && conversion.available && !!asset && !streamFailedFor(asset.id);
	const [sphereFailure, setSphereFailure] = useState<{assetId: string; reason: string} | null>(null);
	const sphereFailed = !!asset && sphereFailure?.assetId === asset.id;
	const wants360 =
		!!asset &&
		!isVideo &&
		isShownAs360({
			isVideo: false,
			projectionType: asset.projectionType ?? details?.projectionType,
			forced,
			name: details?.originalFileName,
			make: details?.make,
			model: details?.model,
			width: details?.width,
			height: details?.height,
		});
	const show360 = wants360 && !sphereFailed;
	const video360 = isVideo && flagged;
	const [choiceVersion, setChoiceVersion] = useState(0);
	const choice: SphereChoice = useMemo(() => (asset ? sphereChoice(asset.id) : {}), [asset, choiceVersion]); // eslint-disable-line react-hooks/exhaustive-deps
	const [resolved, setResolved] = useState<ResolvedSphereView | null>(null);
	const sphereRef = useRef<SphereViewHandle>(null);

	const [actionBarFocused, setActionBarFocused] = useState(false);
	// Immuch360: Up on a video shows its top bar with "Turn the picture" focused; the focus among its buttons keeps it
	// on screen, Down or Back hands the focus back to the player
	const [videoBarAsked, setVideoBarAsked] = useState<{assetId: string; press: number; focus: string} | null>(null);
	// Immuch360: the video the viewer offers the other version to: the stream, since it waits again and again, or the
	// original, since the server is slow to convert it
	const [convertOffered, setConvertOffered] = useState<{assetId: string; to: VideoChoice} | null>(null);
	const {rotation, rotate, notice: rotationNotice, phase: rotationPhase} = useAssetRotation(isVideo || show360 ? undefined : asset?.id);
	const {zoom, zoomed, pulse: zoomPulse, zoomIn: photoZoomIn, zoomOut: photoZoomOut, reset: resetZoom, pan, style: zoomStyle} = usePhotoZoom(isVideo || show360 ? undefined : asset?.id);
	if (zoomedPast2x !== zoom.scale > FULLSIZE_FROM_SCALE) setZoomedPast2x(zoom.scale > FULLSIZE_FROM_SCALE);
	// Immuch360: the photo whose full-size picture the TV could not load or decode (memory, a timeout): it stays on its
	// preview, without a message, until another photo is opened
	const [fullsizeFailed, setFullsizeFailed] = useState<string | null>(null);
	const sharp = !isVideo && !show360 && !!asset && fullsizeFailed !== asset.id && wantsFullsize(zoom.scale, details?.width, details?.height);
	// Immuch360: the picture of a flat photo, and whether it is on screen yet (the loading pill, an error)
	const photoSrc = !asset || isVideo || show360 ? null : sharp ? repository.fullsizeUrl(asset.id) : repository.previewUrl(asset.id);
	const photoLoad = usePhotoLoading(photoSrc);
	// Immuch360: a photo whose preview did not load has nothing to zoom: on its message the zoom keys and buttons do
	// nothing, and Left and Right go on to the neighbours
	const zoomIn = photoLoad.failed ? swallowKey : photoZoomIn;
	const zoomOut = photoLoad.failed ? swallowKey : photoZoomOut;
	const controlsRef = useRef<HTMLDivElement>(null);

	// Auto-hide is for still images only. Video keeps its always-visible MediaControls and
	// relies on Sandstone VideoPlayer's own auto-hide (OK/Select is play/pause there).
	const {visible: controlsVisible, show: showControls, hide: hideControls} = useAutoHideControls({
		enabled: !isVideo,
		controlsRef,
		revealKeys: PHOTO_REVEAL_KEYS,
	});
	const inActionBar = !isVideo && controlsVisible && actionBarFocused;

	// The bar faded out under an idle focus: hand it back to the stage rather than leave it on
	// a hidden button.
	useEffect(() => {
		if (!isVideo && !controlsVisible && actionBarFocused) focusStage();
	}, [isVideo, controlsVisible, actionBarFocused]);

	// Sandstone transport-bar visibility (video) drives arrow-key semantics: hidden →
	// left/right page between media; visible → Sandstone seeks.
	const [videoControlsVisible, setVideoControlsVisible] = useState(false);
	// Sandstone bug: forwardCustom drops the documented {available} payload, so read the
	// current state through the imperative API instead (fires post-update, value is fresh).
	const handleVideoControlsAvailable = useCallback(({available}: {available?: boolean}) => {
		setVideoControlsVisible(available ?? playerApiRef.current?.areControlsVisible() ?? false);
	}, []);

	// Reset on media change: Sandstone doesn't notify when the player unmounts (video →
	// photo), which would leave the state stuck on "visible". State adjustment during
	// render, not in an effect (`react-hooks/set-state-in-effect`, Enact CI strict).
	// Immuch360: the top bar of a video (close, date, position) hides with Sandstone's transport bar instead of staying
	// over the film; it shows for 5 s when a video opens, as the controls do after a key. The video it shows for is set
	// with the asset (below), the timer only clears it.
	const [videoIntro, setVideoIntro] = useState<string | null>(isVideo && asset ? asset.id : null);
	const [prevAssetId, setPrevAssetId] = useState(asset?.id);
	if (asset?.id !== prevAssetId) {
		setPrevAssetId(asset?.id);
		setVideoControlsVisible(false);
		// The bar may unmount (photo → video) without a blur reaching us.
		setActionBarFocused(false);
		setResolved(null);
		setVideoIntro(isVideo && asset ? asset.id : null);
		// A video that failed is tried again, and checked again, when it is opened again
		setVideoFailure(null);
		setVideoStall(null);
		// And the full-size picture of a photo
		setFullsizeFailed(null);
		setVideoBarAsked(null);
		// A video opened again starts from its beginning
		setHanded(null);
		setConvertOffered(null);
		setStreamSlow(null);
	}
	const videoControlsOpen = isVideo && videoControlsVisible;

	const assetId = asset?.id;
	useEffect(() => {
		if (!isVideo || !assetId) return undefined;
		const timer = window.setTimeout(() => setVideoIntro(null), CONTROLS_HIDE_AFTER_MS);
		return () => window.clearTimeout(timer);
	}, [isVideo, assetId]);

	// Immuch360: once a second until the video starts, whether the TV gave up on it (a media error), or whether it did not
	// start within 20 s of the player opening: no canplay, or canplay and still no frame while nobody paused it (limits.ts,
	// videoStart). Either way the player closes, which ends its loading and frees the TV's decoder, and a message with
	// Back takes its place; the video is tried again when it is opened again. Once it started, whether it stalls: no
	// progress for 8 s while nobody paused it (nextStallState) shows a notice, and the video goes on.
	// The stream of the server tells by itself that it does not start (realtimeSession.ts). Where that stream is offered, an
	// original that fails once started goes to it too, and one that waits three times within a minute gets its button
	// (realtime.ts, nextWaitState). An original that takes over from another player has not started while it only stands
	// where it was sent, and the time it has to start does not count while the person keeps it paused there.
	const streamReady = useRef({switches: false, offers: false});
	const takenRef = useRef(taken);
	useEffect(() => {
		streamReady.current = {switches: conversion.available && !converted, offers: conversion.offers};
		takenRef.current = taken;
	});
	useEffect(() => {
		if (!playerShown || !assetId) return undefined;
		let opened = Date.now();
		let started = false;
		const original = engine === 'html' ? takenRef.current : null;
		// Where the video was at the last look, and whether it was paused: a TV may empty an element that fails
		let at = original?.at ?? 0;
		let paused = original?.paused ?? false;
		// The position an original that takes over landed on, once its picture shows
		let landed: number | null = null;
		let stall: StallState | null = null;
		let waits: WaitState | null = null;
		let offers = false;
		let offered = false;
		const mediaError = () => {
			const error = viewerVideoElement()?.error;
			return error ? `media error ${error.code}` : 'error';
		};
		const timer = window.setInterval(() => {
			const api = playerApiRef.current;
			if (!api) return;
			const state = api.getMediaState();
			if (engine === 'stream' && !started) {
				// Its picture shows: while it loads, the position is the one asked for (HeldMedia.tsx)
				started = (state.currentTime ?? 0) > 0 && (viewerVideoElement()?.readyState ?? 0) >= HAVE_FUTURE_DATA;
				return;
			}
			if (started) {
				const broken = !!viewerVideoElement()?.error;
				if (!broken) {
					at = state.currentTime ?? 0;
					paused = !!state.paused;
				}
				if (streamReady.current.switches) {
					if (broken) {
						window.clearInterval(timer);
						setHanded({assetId, at: state.currentTime || at, paused});
						setVideoFailure({assetId, kind: 'error', mediaDuration: knownDuration(state.duration), why: mediaError()});
						return;
					}
					waits = nextWaitState(waits, {at: Date.now(), currentTime: state.currentTime ?? 0, paused: state.paused, seeking: viewerVideoElement()?.seeking});
					offers = offers || (waits.slow && streamReady.current.offers);
					// Once for a video, and not over the transport bar
					if (offers && !offered && !api.areControlsVisible()) {
						offered = true;
						setConvertOffered({assetId, to: 'converted'});
						setVideoBarAsked((was) => ({assetId, press: (was?.press ?? 0) + 1, focus: VIDEO_CONVERT_SPOTLIGHT_ID}));
					}
				}
				const wasStalled = stall?.stalled ?? false;
				stall = nextStallState(stall, {at: Date.now(), currentTime: state.currentTime ?? 0, paused: state.paused});
				if (stall.stalled !== wasStalled) setVideoStall({assetId, active: stall.stalled, mediaDuration: knownDuration(state.duration)});
				return;
			}
			const node = viewerVideoElement();
			// The HTML element's readyState, or the one Samsung's AVPlay player gives through Sandstone's node
			const player = api.getVideoNode();
			const readyState = node ? node.readyState : (player?.readyState ?? 0);
			const error = !!player?.error || (!!original && !!node?.error);
			let currentTime = state.currentTime ?? 0;
			if (original) {
				const holding = !!player?.holding;
				if (holding || !error) {
					at = currentTime;
					paused = !!state.paused;
				}
				if (paused) opened = Date.now();
				landed = holding ? null : (landed ?? currentTime);
				if (landed === null || Math.abs(currentTime - landed) < STILL_S) currentTime = 0;
			}
			const verdict = videoStart(
				{
					elapsedMs: Date.now() - opened,
					currentTime,
					canPlay: readyState >= HAVE_FUTURE_DATA,
					paused: state.paused,
					error,
				},
				VIDEO_STALL_MS
			);
			if (verdict === 'waiting') return;
			if (verdict === 'started') {
				started = true;
				return;
			}
			window.clearInterval(timer);
			try {
				api.pause();
			} catch {
				// The player closes anyway
			}
			setVideoControlsVisible(false);
			setHanded({assetId, at: state.currentTime || at, paused});
			setVideoFailure({assetId, kind: verdict, mediaDuration: knownDuration(state.duration), why: verdict === 'error' ? mediaError() : 'not started in 20 s'});
		}, 1000);
		return () => window.clearInterval(timer);
	}, [playerShown, assetId, engine]);

	// Immuch360: this video from its original or from the server's stream, at the time it reached; it plays there, as the
	// button says, also when it was paused
	const playVersion = useCallback(
		(to: VideoChoice, broken = false) => {
			if (!assetId) return;
			const api = playerApiRef.current;
			setVideoChoice(assetId, to, broken);
			// Under the message of a video that stopped on its way no player tells the position any more
			setHanded((was) => ({assetId, at: api ? (api.getMediaState().currentTime ?? 0) : was?.assetId === assetId ? was.at : 0, paused: false}));
			setStreamSlow(null);
			setVideoFailure(null);
			setVideoStall(null);
			setConvertOffered(null);
			setVideoBarAsked(null);
			setConversionVersion((n) => n + 1);
		},
		[assetId]
	);
	// The button of the message of an original that did not play
	const convertVideo = useCallback(() => playVersion('converted', true), [playVersion]);
	// The stream failed: the original plays from there, and a line says so for a few seconds. A refusal of the server (400,
	// the function was turned off) asks it again for the next video.
	const [streamNotice, setStreamNotice] = useState<string | null>(null);
	const handleStreamFailed = useCallback(
		(failure: StreamFailure) => {
			if (!assetId) return;
			noteStreamFailure(assetId);
			if (failure.status !== null && failure.status < 500) void repository.realtime?.offer(true);
			setHanded({assetId, at: failure.at, paused: failure.paused});
			setVideoStall(null);
			setStreamSlow(null);
			setConvertOffered(null);
			setConversionVersion((n) => n + 1);
			setStreamNotice(assetId);
		},
		[assetId, repository]
	);
	// The stream closes by itself (the original failed and the TV lost its network): it goes on from there once it is back.
	// Where the button changed the player, the position is handed on already
	const handleStreamClosed = useCallback(
		(where: StreamPosition) => {
			if (!assetId) return;
			setHanded((was) => (was === takenRef.current ? {assetId, ...where} : was));
			// What was said of its waits is over too
			setVideoStall(null);
			setStreamSlow(null);
			setConvertOffered(null);
			// Its controls and its button of the top bar go with it, without a word when they had the focus
			setVideoControlsVisible(false);
			setActionBarFocused(false);
		},
		[assetId]
	);
	// The server is slow to convert the video, which waits: one line for as long as it lasts, and once for a video the way
	// to the original, in words and with the focus. Not where the original did not play; over the transport bar, at the
	// next answer of the server
	const slowOffered = useRef<string | null>(null);
	const mayOfferOriginal = conversion.available && conversion.reason !== 'failed' && !(assetId && originalBroken(assetId));
	const handleStreamSlow = useCallback(
		(slow: boolean) => {
			if (!assetId) return;
			setStreamSlow(slow ? assetId : null);
			if (!slow || !mayOfferOriginal || slowOffered.current === assetId || playerApiRef.current?.areControlsVisible()) return;
			slowOffered.current = assetId;
			setConvertOffered({assetId, to: 'original'});
			setVideoBarAsked((was) => ({assetId, press: (was?.press ?? 0) + 1, focus: VIDEO_CONVERT_SPOTLIGHT_ID}));
		},
		[assetId, mayOfferOriginal]
	);
	useEffect(() => {
		if (streamNotice === null) return undefined;
		const timer = window.setTimeout(() => setStreamNotice(null), CONTROLS_HIDE_AFTER_MS);
		return () => window.clearTimeout(timer);
	}, [streamNotice]);
	const streamNoticeShown = isVideo && !!asset && streamNotice === asset.id;

	// Immuch360: AVPlay failed this video (avplaySession.ts): it goes on in the HTML element from where AVPlay was, with
	// the turn of 0.3.4, and a notice says so for a few seconds; the diagnostics line tells why
	const [avplayNotice, setAvplayNotice] = useState<string | null>(null);
	const handleAvplayFailed = useCallback(
		(failure: AvplayFailure) => {
			if (!assetId) return;
			noteAvplayFailure(assetId, failure);
			setHanded({assetId, at: failure.at, paused: failure.paused});
			setAvplayNotice(assetId);
		},
		[assetId]
	);
	useEffect(() => {
		if (avplayNotice === null) return undefined;
		const timer = window.setTimeout(() => setAvplayNotice(null), CONTROLS_HIDE_AFTER_MS);
		return () => window.clearTimeout(timer);
	}, [avplayNotice]);
	const avplayNoticeShown = isVideo && !!asset && avplayNotice === asset.id;

	// Immuch360: the message of a video that does not play takes the focus, on its Back button or on the one that has the
	// server convert the video; the next video that
	// plays gives it back to the viewer, as when a video opens
	const hasVideoMessage = !!videoMessage;
	const hadVideoMessage = useRef(false);
	useEffect(() => {
		if (hasVideoMessage) forceFocus(messageConverts ? VIDEO_MESSAGE_CONVERT_SPOTLIGHT_ID : VIDEO_BACK_SPOTLIGHT_ID);
		else if (hadVideoMessage.current && isVideo) forceFocus(VIEWER_SPOTLIGHT_ID);
		hadVideoMessage.current = hasVideoMessage;
	}, [hasVideoMessage, messageConverts, assetId, isVideo]);
	// Immuch360: the focus in a video's top bar (its buttons), or Up that asked for it
	const inVideoBar = isVideo && actionBarFocused;
	const videoBarShown = inVideoBar || (isVideo && !!asset && videoBarAsked?.assetId === asset.id);
	// Immuch360: a photo whose turn stays on the TV, or could not be saved, shows the controls with a message about it;
	// a video's top bar shows while the focus is in it
	const chromeVisible = isVideo
		? videoControlsOpen || videoIntro === asset?.id || hasVideoMessage || (stallSeen && !!videoStall?.active) || videoBarShown || avplayNoticeShown || streamNoticeShown || slowSeen
		: controlsVisible || !!rotationNotice;

	// Immuch360: once the bar Up asked for shows, the focus goes to "Turn the picture"; the bar stays while the focus is in
	// it, and the request lapses after the time the controls show
	const askedPress = videoBarAsked?.press;
	const askedFocus = videoBarAsked?.focus;
	useEffect(() => {
		if (askedPress === undefined || askedFocus === undefined) return undefined;
		forceFocus(askedFocus);
		const timer = window.setTimeout(() => setVideoBarAsked(null), CONTROLS_HIDE_AFTER_MS);
		return () => window.clearTimeout(timer);
	}, [askedPress, askedFocus]);
	// What the bar offers: the turn of an original, the switch to or from the server's stream
	const turnOffered = playerShown && turnByHand && !converted;
	const switchOffered = playerShown && conversion.available;
	const openVideoBar = useCallback(() => {
		if (assetId) setVideoBarAsked((was) => ({assetId, press: (was?.press ?? 0) + 1, focus: turnOffered ? VIDEO_TURN_SPOTLIGHT_ID : VIDEO_CONVERT_SPOTLIGHT_ID}));
	}, [assetId, turnOffered]);
	const leaveVideoBar = useCallback(() => {
		setVideoBarAsked(null);
		forceFocus(PLAYER_SPOTLIGHT_ID);
	}, []);

	// The focus goes to a player that comes after the viewer opened (the server or the details were awaited) or that
	// replaces another one of the stream: it would be left on the close button, which keeps the top bar over the video. A
	// turn by hand keeps it on its button, for the next press. An original that takes over is a player of its own too, and
	// the next video one again.
	const playerKey = playerShown ? (engine === 'html' && !taken ? 'html' : `${engine}-${assetId}`) : null;
	const lastPlayerKey = useRef(playerKey);
	useEffect(() => {
		const was = lastPlayerKey.current;
		lastPlayerKey.current = playerKey;
		if (playerKey === null || playerKey === was) return;
		const nextVideo = was !== null && was.indexOf('html-') === 0 && playerKey === 'html';
		if (was === null || nextVideo || was.indexOf('stream-') === 0 || playerKey.indexOf('stream-') === 0) forceFocus(PLAYER_SPOTLIGHT_ID);
	}, [playerKey]);
	// The stream offered to a video that waits: after a while without an answer the focus goes back to the player
	const inVideoBarRef = useRef(false);
	useEffect(() => {
		inVideoBarRef.current = inVideoBar;
	});
	useEffect(() => {
		if (convertOffered === null) return undefined;
		const timer = window.setTimeout(() => {
			setConvertOffered(null);
			if (inVideoBarRef.current) leaveVideoBar();
		}, CONVERT_OFFER_MS);
		return () => window.clearTimeout(timer);
	}, [convertOffered, leaveVideoBar]);

	// Immuch360: Left and Right go to the neighbours whatever the video does; a video alone in the viewer seeks 10 s
	const hasNeighbours = totalCount > 1;
	const seekVideo = useCallback((seconds: number) => playerApiRef.current?.jump(seconds), []);
	const videoLeft = useCallback(() => (videoArrows(hasNeighbours) === 'navigate' ? handlePrev() : seekVideo(-SEEK_STEP_SECONDS)), [hasNeighbours, handlePrev, seekVideo]);
	const videoRight = useCallback(() => (videoArrows(hasNeighbours) === 'navigate' ? handleNext() : seekVideo(SEEK_STEP_SECONDS)), [hasNeighbours, handleNext, seekVideo]);

	// Back closes the transport bar if open, the viewer otherwise. Our Back bridge
	// (capture + stopImmediatePropagation) preempts Sandstone's Cancelable, so the
	// two-step behavior has to be restored here. Immuch360: the details panel closes first, a zoomed photo zooms out
	// before the viewer closes.
	const handleBack = useCallback(() => {
		if (detailsOpen) {
			setDetailsOpen(false);
			return;
		}
		if (videoControlsOpen && playerApiRef.current) {
			playerApiRef.current.hideControls();
			return;
		}
		// Immuch360: the focus in a video's top bar goes back to the player before Back closes it
		if (inVideoBar) {
			leaveVideoBar();
			return;
		}
		if (zoomed) {
			resetZoom();
			return;
		}
		onClose();
	}, [detailsOpen, videoControlsOpen, inVideoBar, leaveVideoBar, onClose, zoomed, resetZoom]);

	// Immuch360: Up or Down held down zooms once. The repeats of the press that zoomed are swallowed: zoomed in, the
	// arrows move the photo, and they would slide it to its edge. A new press of the key acts again.
	const zoomPress = useRef<string | null>(null);
	const repeatsZoomPress = useCallback((event: KeyboardEvent) => {
		if (event.repeat && event.key === zoomPress.current) return true;
		zoomPress.current = null;
		return false;
	}, []);
	const arrowZoomIn = useCallback(
		(event: KeyboardEvent) => {
			if (repeatsZoomPress(event)) return;
			zoomPress.current = event.key;
			zoomIn();
		},
		[repeatsZoomPress, zoomIn]
	);
	const arrowZoomOut = useCallback(
		(event: KeyboardEvent) => {
			if (repeatsZoomPress(event)) return;
			zoomPress.current = event.key;
			zoomOut();
		},
		[repeatsZoomPress, zoomOut]
	);
	const panLeft = useCallback(() => pan(-1, 0), [pan]);
	const panRight = useCallback(() => pan(1, 0), [pan]);
	const panUp = useCallback(
		(event: KeyboardEvent) => {
			if (!repeatsZoomPress(event)) pan(0, -1);
		},
		[pan, repeatsZoomPress]
	);
	const panDown = useCallback(
		(event: KeyboardEvent) => {
			if (!repeatsZoomPress(event)) pan(0, 1);
		},
		[pan, repeatsZoomPress]
	);

	let arrowLeft: ArrowHandler | undefined;
	let arrowRight: ArrowHandler | undefined;
	let arrowUp: ArrowHandler | undefined;
	let arrowDown: ArrowHandler | undefined;
	if (isVideo) {
		// Left/right page between media, except while the video transport bar is open (Sandstone seeks there) or the focus
		// is in the top bar (Spotlight moves between its buttons)
		arrowLeft = videoControlsOpen || inVideoBar ? undefined : videoLeft;
		arrowRight = videoControlsOpen || inVideoBar ? undefined : videoRight;
		// Up/down must never reach Spotlight unhandled, or it leaks focus to the grid behind the overlay. Immuch360: Up
		// takes the focus to the top bar's "Turn the picture" while the video plays, Down from there back to the player; in
		// the package of the Samsung store a video has no top bar, and Up opens nothing
		arrowUp = videoControlsOpen ? undefined : inVideoBar || !(turnOffered || switchOffered) ? swallowKey : openVideoBar;
		arrowDown = inVideoBar && !videoControlsOpen ? leaveVideoBar : undefined;
		// The two buttons of the message, one above the other
		if (messageConverts) [arrowUp, arrowDown] = [focusMessageConvert, focusMessageBack];
	} else if (show360) {
		// The sphere turns with the arrows (SphereView) unless the focus is in the action bar
		arrowUp = inActionBar ? focusStage : undefined;
		arrowDown = inActionBar ? swallowKey : undefined;
	} else {
		// Left/right page between media and Up zooms in, except inside the action bar (Spotlight moves between its
		// buttons, Up goes back to the photo); zoomed in, the four arrows move the photo
		const arrows = photoArrows({zoomed, inActionBar});
		// What each arrow does (keys.ts, photoArrows); a pan moves the photo the arrow's way. Down at 1x has nothing to zoom
		// out: the level shows 100%, so the key answers. A table, not a function: the React lint rules forbid handing one
		// that reads a ref (the held zoom key) to a call during render.
		const photoArrow: Record<Exclude<PhotoArrow, 'pan' | null>, ArrowHandler> = {
			previous: handlePrev,
			next: handleNext,
			zoomIn: arrowZoomIn,
			zoomOut: arrowZoomOut,
			toStage: focusStage,
			swallow: swallowKey,
		};
		arrowLeft = arrows.left === 'pan' ? panLeft : arrows.left ? photoArrow[arrows.left] : undefined;
		arrowRight = arrows.right === 'pan' ? panRight : arrows.right ? photoArrow[arrows.right] : undefined;
		arrowUp = arrows.up === 'pan' ? panUp : arrows.up ? photoArrow[arrows.up] : undefined;
		arrowDown = arrows.down === 'pan' ? panDown : arrows.down ? photoArrow[arrows.down] : undefined;
	}

	useWebOSKeys({onBack: handleBack, onArrowLeft: arrowLeft, onArrowRight: arrowRight, onArrowUp: arrowUp, onArrowDown: arrowDown});

	// Immuch360: the other keys of the remote in the viewer: yellow turns a flat photo 90° clockwise and blue
	// counterclockwise (R and Shift R on a keyboard), as on Android TV; the track keys go to the neighbours, Stop closes
	// a video, rewind and fast forward step 10 s, the play and pause keys do as their name says, the channel keys zoom a
	// photo as Up and Down do
	useEffect(() => {
		const onKeyDown = (event: KeyboardEvent) => {
			const action = remoteAction(event);
			const turn = !isVideo && !show360 ? photoRotationStep(action) : null;
			// Immuch360: on a video that plays, the same keys turn its picture (issue 17); in the package of the Samsung store
			// they leave it alone
			const videoTurnStep = isVideo && playerShown ? photoRotationStep(action) : null;
			let handled = true;
			if (videoTurnStep !== null) {
				if (turnByHand && !event.repeat) turnVideo(videoTurnStep);
			} else if (turn !== null) {
				// A key held down repeats: one press is one turn
				if (!event.repeat) {
					// The zoom and its position were for the photo as it stood
					if (zoomed) resetZoom();
					rotate(turn);
				}
			} else if (action === 'info') toggleDetails();
			else if (action === 'previousTrack') handlePrev();
			else if (action === 'nextTrack') handleNext();
			else if (isVideo && action === 'stop') onClose();
			else if (isVideo && (action === 'rewind' || action === 'fastForward')) seekVideo(action === 'rewind' ? -SEEK_STEP_SECONDS : SEEK_STEP_SECONDS);
			else if (isVideo && playerApiRef.current && (action === 'play' || action === 'pause' || action === 'playPause')) {
				const api = playerApiRef.current;
				const play = playPauseWantsPlay(action, !api.getMediaState().paused);
				if (play) api.play();
				else api.pause();
			} else if (!isVideo && !show360 && !inActionBar && (action === 'channelUp' || action === 'channelDown')) {
				if (action === 'channelUp') zoomIn();
				else zoomOut();
			} else handled = false;
			if (!handled) return;
			event.preventDefault();
			event.stopImmediatePropagation();
		};
		window.addEventListener('keydown', onKeyDown, {capture: true});
		return () => window.removeEventListener('keydown', onKeyDown, {capture: true});
	}, [handlePrev, handleNext, isVideo, show360, inActionBar, zoomed, onClose, seekVideo, zoomIn, zoomOut, resetZoom, rotate, toggleDetails, playerShown, turnVideo, turnByHand]);

	// Photos rest focus on the stage; forcing it also pulls focus off the grid card behind the
	// overlay when the viewer was opened with the pointer.
	useEffect(() => {
		forceFocus(isVideo ? VIEWER_SPOTLIGHT_ID : STAGE_SPOTLIGHT_ID);
	}, [isVideo]);

	// Immuch360: OK on a photo shows the controls with the zoom button focused: the arrows turn a 360° photo and zoom or
	// move a flat one, so OK is the way into the controls. They hide 5 s after OK or the last key in the bar. A click of
	// the Magic Remote's pointer on a flat photo shows or hides them, as before, and leaves the pointer as it is.
	const handleStageClick = useCallback(() => {
		if (!show360 && Spotlight.getPointerMode()) {
			if (controlsVisible) hideControls();
			else showControls();
			return;
		}
		showControls();
		forceFocus(ZOOM_IN_SPOTLIGHT_ID);
	}, [show360, controlsVisible, hideControls, showControls]);

	// Immuch360: a full-size picture that fails gives way to the preview; a preview that fails says so, unzoomed (a zoom
	// key pressed while it came is dropped: Left and Right go to the neighbours, Back closes)
	const onPhotoError = photoLoad.onError;
	const assetIdForError = asset?.id;
	const handlePhotoError = useCallback(() => {
		if (sharp && assetIdForError) {
			setFullsizeFailed(assetIdForError);
			return;
		}
		resetZoom();
		onPhotoError();
	}, [sharp, assetIdForError, onPhotoError, resetZoom]);

	useEffect(() => {
		const prefetch = (index: number) => {
			const neighbor = getAssetAt(index);
			if (!neighbor || neighbor.type === 'VIDEO') return;
			const img = new Image();
			img.src = repository.previewUrl(neighbor.id);
		};
		prefetch(currentIndex - 1);
		prefetch(currentIndex + 1);
	}, [currentIndex, getAssetAt, repository]);

	const handleSphereFailed = useCallback((reason: string) => {
		if (asset) setSphereFailure({assetId: asset.id, reason});
	}, [asset]);

	const toggleForced = useCallback(() => {
		if (!asset) return;
		setForced360(asset.id, !forced);
		setForcedVersion((n) => n + 1);
		setSphereFailure(null);
	}, [asset, forced]);

	const saveChoice = useCallback(
		(next: SphereChoice) => {
			if (!asset) return;
			setSphereChoice(asset.id, next);
			setChoiceVersion((n) => n + 1);
		},
		[asset]
	);

	// The zoom buttons of the sphere call it through its handle, only when pressed
	const sphereZoomIn = useCallback(() => sphereRef.current?.zoomIn(), []);
	const sphereZoomOut = useCallback(() => sphereRef.current?.zoomOut(), []);

	const shownTurnFit = !!shownTurn?.fitMatters;
	// The buttons of the action bar, in their order. Built from literals only: the zoom buttons of the sphere read a
	// ref when pressed, and the React lint rules forbid handing such a function to a call during render.
	const actions: ViewerAction[] = useMemo(() => {
		if (!asset) return [];
		// Immuch360: a video that plays gets "Turn the picture", and "Fit the picture" where the proportions differ (not in
		// the package of the Samsung store)
		if (isVideo) {
			if (!playerShown) return [];
			// The switch to the stream of the server, written out while the viewer offers it, and back to the original
			const convertLabel = converted ? t('webos_realtime_original') : t('webos_realtime_convert');
			const switchAction: ViewerAction[] = switchOffered
				? [
						{
							key: 'convert',
							...(convertOffered?.assetId === asset.id && convertOffered.to !== (converted ? 'converted' : 'original') ? {text: convertLabel} : {icon: converted ? 'movies' : 'mediaserver'}),
							label: convertLabel,
							onClick: () => playVersion(converted ? 'original' : 'converted'),
							spotlightId: VIDEO_CONVERT_SPOTLIGHT_ID,
						},
					]
				: [];
			if (!turnOffered) return switchAction;
			const turnAction: ViewerAction = {key: 'turn', icon: 'rotate', label: t('webos_video_turn'), onClick: () => turnVideo(1), spotlightId: VIDEO_TURN_SPOTLIGHT_ID};
			const fitAction: ViewerAction[] = shownTurnFit ? [{key: 'fit', icon: 'aspectratio', label: t('webos_video_fit'), onClick: fitVideo}] : [];
			return [turnAction, ...fitAction, ...switchAction];
		}
		const sphereChoices: ViewerAction[] =
			show360 && resolved
				? [
						{
							key: 'coverage',
							text: resolved.coverage === 'full' ? '360°' : '180°',
							label: resolved.coverage === 'full' ? t('panorama_coverage_full') : t('panorama_coverage_half'),
							onClick: () => saveChoice({...choice, coverage: resolved.coverage === 'full' ? 'half' : 'full'}),
						},
						{
							key: 'layout',
							text: resolved.layout === 'mono' ? '2D' : '3D',
							label: `${t('panorama_stereo_layout')}: ${t(STEREO_LAYOUT_NAMES[resolved.layout])}`,
							onClick: () => saveChoice({...choice, layout: nextStereoLayout(resolved.layout)}),
						},
					]
				: [];
		const first: ViewerAction[] = show360
			? currentIndex > 0
				? [{key: 'prev', icon: 'arrowlargeleft', label: t('previous'), onClick: handlePrev}]
				: []
			: [{key: 'rotate', icon: 'rotate', label: t('editor_rotate_right'), onClick: rotate}];
		const view360: ViewerAction[] =
			!flagged && (forced || !show360)
				? [{key: 'view360', icon: 'view360', label: forced ? t('view_as_360_remove') : t('view_as_360'), onClick: toggleForced}]
				: [];
		const last: ViewerAction[] =
			show360 && currentIndex < totalCount - 1 ? [{key: 'next', icon: 'arrowlargeright', label: t('next'), onClick: handleNext}] : [];
		return [
			...first,
			{key: 'zoomOut', icon: 'zoomout', label: t('tv_zoom_out'), onClick: show360 ? sphereZoomOut : zoomOut},
			{key: 'zoomIn', icon: 'zoomin', label: t('tv_zoom_in'), onClick: show360 ? sphereZoomIn : zoomIn, spotlightId: ZOOM_IN_SPOTLIGHT_ID},
			...sphereChoices,
			...view360,
			{key: 'details', icon: 'info', label: t('details'), onClick: toggleDetails},
			{key: 'slideshow', icon: 'play', label: t('slideshow'), onClick: onStartSlideshow},
			{key: 'close', icon: 'closex', label: t('close'), onClick: onClose},
			...last,
		];
	}, [asset, isVideo, playerShown, turnOffered, switchOffered, converted, convertOffered, playVersion, shownTurnFit, turnVideo, fitVideo, show360, resolved, flagged, forced, choice, currentIndex, totalCount, zoomIn, zoomOut, sphereZoomIn, sphereZoomOut, rotate, toggleDetails, handlePrev, handleNext, onStartSlideshow, onClose, saveChoice, toggleForced]);

	// The Magic Remote drags the sphere through the stage, which lies over it
	const stageMouse = useMemo(
		() =>
			show360
				? {
						onMouseDown: (event: React.MouseEvent) => sphereRef.current?.dragStart(event.clientX, event.clientY),
						onMouseMove: (event: React.MouseEvent) => sphereRef.current?.dragMove(event.clientX, event.clientY),
						onMouseUp: () => sphereRef.current?.dragEnd(),
						onMouseLeave: () => sphereRef.current?.dragEnd(),
						onWheel: (event: React.WheelEvent) => sphereRef.current?.wheel(event.deltaY),
					}
				: {},
		[show360]
	);

	if (!asset) return null;

	const stream: VideoStream | null =
		converted && streamSource
			? {
					assetId: asset.id,
					source: streamSource,
					about: `${platform()} server stream (${conversion.reason}${conversion.reason === 'failed' ? ` after ${videoFailure?.why ?? 'an error'}` : ''}), orientation ${String(details?.orientation ?? '?')}, stored ${details?.width ?? '?'} x ${details?.height ?? '?'}`,
					duration: asset.durationSeconds,
					onSlow: handleStreamSlow,
					onFailed: handleStreamFailed,
					onClosed: handleStreamClosed,
				}
			: null;
	const mediaUrl = isVideo ? repository.videoPlaybackUrl(asset.id) : (photoSrc ?? repository.previewUrl(asset.id));
	let notice: string | undefined;
	if (show360) notice = t('tv_look_hint');
	else if (rotationNotice === 'failed') notice = t('rotate_failed');
	else if (rotationNotice === 'keptOnDevice') notice = t('rotate_kept_on_device');
	else if (wants360 && sphereFailure) notice = sphereFailure.reason;
	else if (stallText) notice = stallText;
	else if (avplayNoticeShown && playerShown) notice = t('webos_video_avplay_fallback');
	else if (streamNoticeShown && playerShown) notice = t('webos_realtime_failed');
	else if (converted) notice = t('webos_realtime_playing');
	else if (isVideo && playerShown && manualTurn) notice = t('webos_video_turned_by_hand', {degrees: manualTurn.degrees});
	else if (video360 && playerShown) {
		// Immuch360: a 360° video plays flat; where the TV keeps video frames out of WebGL, the first one of the session
		// says why and the next ones say nothing (limits.ts, flatVideoNotice)
		const flat = flatVideoNotice(frames, () => holdsFlatVideoNotice(asset.id));
		if (flat === 'noFrames') notice = t('webos_360_video_flat_no_frames');
		else if (flat === 'flat') notice = t('webos_360_video_flat');
	}

	return (
		<ViewerContainer spotlightId={VIEWER_SPOTLIGHT_ID} spotlightRestrict="self-only" className={css.viewerOverlay} {...{[VIEWER_MARK]: ''}}>
			<div className={css.viewerContent}>
				{isVideo ? (
					videoMessage ? (
						<div className={css.videoMessage} role="alert">
							<p className={css.videoMessageText}>{videoMessage}</p>
							{messageConverts ? (
								<Button size="small" onClick={convertVideo} spotlightId={VIDEO_MESSAGE_CONVERT_SPOTLIGHT_ID}>
									{t('webos_realtime_convert')}
								</Button>
							) : null}
							<Button size="small" onClick={onClose} spotlightId={VIDEO_BACK_SPOTLIGHT_ID}>
								{t('back')}
							</Button>
						</div>
					) : playerShown ? (
						<VideoPlayer
							key={playerKey}
							videoId={asset.id}
							engine={engine}
							startAt={taken?.at ?? 0}
							takesOver={takesOver}
							onAvplayFailed={handleAvplayFailed}
							stream={stream}
							src={mediaUrl}
							onControlsAvailable={handleVideoControlsAvailable}
							apiRef={playerApiRef}
							orientation={videoOrientation}
							manualTurn={manualTurn}
							onTurnShown={handleTurnShown}
						/>
					) : null
				) : show360 ? (
					<SphereView
						ref={sphereRef}
						assetId={asset.id}
						details={details}
						chosenLayout={choice.layout}
						chosenCoverage={choice.coverage}
						keysEnabled={!inActionBar}
						onFailed={handleSphereFailed}
						onResolved={setResolved}
					/>
				) : photoLoad.failed ? (
					// Immuch360: a preview that did not load: why, where the photo would be; Left, Right and Back go on
					<div className={css.videoMessage} role="alert">
						<p className={css.videoMessageText}>{online ? t('error_loading_image') : t('webos_error_offline')}</p>
					</div>
				) : (
					<div className={css.zoomBox} style={zoomStyle}>
						<img
							src={mediaUrl}
							alt=""
							className={rotation % 180 ? `${css.photo} ${css.quarterTurn}` : css.photo}
							style={rotation ? {transform: `rotate(${rotation}deg)`} : undefined}
							onLoad={photoLoad.onLoad}
							onError={handlePhotoError}
						/>
					</div>
				)}
			</div>
			{!isVideo && <SpottableDiv spotlightId={STAGE_SPOTLIGHT_ID} className={css.stage} onClick={handleStageClick} {...stageMouse} />}
			<MediaControls
				rootRef={controlsRef}
				asset={asset}
				position={position}
				isVideo={isVideo}
				controlsVisible={chromeVisible}
				canGoPrev={currentIndex > 0}
				canGoNext={currentIndex < totalCount - 1}
				onPrev={handlePrev}
				onNext={handleNext}
				onClose={onClose}
				actions={actions}
				notice={notice}
				onActionBarFocusChange={setActionBarFocused}
			/>
			{/* Immuch360: from a yellow or blue press until the turned picture is shown, over the photo, out of the way of the keys */}
			<RotationIndicator key={asset?.id} active={rotationPhase === 'turning'} />
			{/* Immuch360: while the picture of a flat photo is on its way past 300 ms, in the middle; the zoom level a moment
			    after each zoom key or button, at the top, where the pill of a turn would be */}
			<PhotoLoading active={photoLoad.loading} />
			<ZoomLevel key={`zoom-${asset.id}`} pulse={zoomPulse} scale={zoom.scale} hidden={rotationPhase === 'turning' || photoLoad.failed} />
			{detailsOpen && <AssetDetailsPanel asset={asset} details={details} />}
		</ViewerContainer>
	);
});

MediaViewer.displayName = 'MediaViewer';
