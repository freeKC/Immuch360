// Immuch360: when the viewer plays the stream an Immich server converts while the video plays (Immich's real-time
// transcoding, servers from 3.0.0, off by default), and which size of it. The rules only: realtimeSession.ts plays the
// stream, MediaViewer.tsx asks here.
//
// By itself (setting 'auto', the default), where the server offers it:
// - a video filmed upright (EXIF orientation 6 or 8) on a Samsung TV, where neither the video element nor AVPlay turns
//   the picture (issue 17): the server turns the frames, so the TV has nothing to turn. An LG TV turns them itself;
// - a video past the TV's decoders, or one whose normal playback failed: the stream is tried once before the message;
// - a video that waits again and again (nextWaitState): nothing switches by itself, the viewer offers the button.
// By the user's choice: the setting of the About page ('always'; 'ask': nothing by itself, the button stays) and the
// button of a video's top bar, or under the message of one that does not play, which switches this video for the session.
//
// Never for a video known to be a panorama (videoKind): it needs the pixels of the original. One that only looks like a
// 360° or 3D one, by its frame or its name, is not converted by itself: the button and 'always' are there for it.

import {isPanoramaCandidate, isRawVideoName, isStereoName} from '../sphere/rules';
import {quarterTurnOf} from './orientation';

// ---------------------------------------------------------------------------------------------------------------
// The server

/**
 * What the server says of its real-time transcoding (GET /api/server/features): on, off, a server that does not know it
 * (before 3.0.0), or no answer
 */
export type RealtimeOffer = 'on' | 'off' | 'absent' | 'unknown';

/** The real-time conversion of a server: what it offers, the address of a stream, the key on each request, the end */
export interface RealtimeSource {
	/** The last answer, null before one came */
	known(): RealtimeOffer | null;
	/** Asks the server; an answer of the last minute is given again unless fresh. Never fails. */
	offer(fresh?: boolean): Promise<RealtimeOffer>;
	/** The address of the main playlist, without the key */
	playlistUrl(assetId: string): string;
	/** An address of the stream with the key in its query; any other address as it is */
	authorize(url: string): string;
	/** Ends a session: the server stops converting and deletes its files. Never fails. */
	end(assetId: string, sessionId: string): void;
}

/** How long a video that the stream may concern waits for the server's word on it before it plays as it is */
export const REALTIME_OFFER_MAX_MS = 3000;

/** The id of the session in an address of the stream, null when there is none */
export function sessionIdOf(url: string): string | null {
	const match = /\/video\/stream\/([0-9a-f-]{36})\//i.exec(url);
	return match ? match[1]! : null;
}

// ---------------------------------------------------------------------------------------------------------------
// The setting

/** 'ask' ("Only when I ask"): only the button converts a video */
export type ConversionSetting = 'auto' | 'ask' | 'always';
export const CONVERSION_SETTINGS: readonly ConversionSetting[] = ['auto', 'ask', 'always'];
const SETTING_KEY = 'immuch360_video_conversion';

export function conversionSetting(): ConversionSetting {
	try {
		const saved = window.localStorage.getItem(SETTING_KEY);
		// 'never', as the first builds wrote it
		if (saved === 'never') return 'ask';
		return CONVERSION_SETTINGS.indexOf(saved as ConversionSetting) >= 0 ? (saved as ConversionSetting) : 'auto';
	} catch {
		return 'auto';
	}
}

export function setConversionSetting(value: ConversionSetting): void {
	try {
		window.localStorage.setItem(SETTING_KEY, value);
	} catch {
		// a full or missing storage only loses the choice
	}
}

// ---------------------------------------------------------------------------------------------------------------
// The choice for a video

/** What the rules read of a video (asset details) */
export interface ConversionDetails {
	orientation?: string | number | null;
	projectionType?: string | null;
	originalFileName: string;
	width: number | null;
	height: number | null;
}

/**
 * What a video is for these rules:
 * - 'panorama': known, by the projection the server read in the file (what the 360° badge and viewer go by) or by the raw
 *   format of a 360° camera. Immich keeps nothing that tells a 3D video;
 * - 'guessed': it may be a 360° or a 3D one: a 2:1 frame, which phones that film in 18:9 have too, or a name that says so;
 * - 'ordinary': any other.
 */
export type VideoKind = 'panorama' | 'guessed' | 'ordinary';

// The frames of cameras and phones that no 360° video has, lying or upright
const FLAT_FRAMES = [16 / 9, 4 / 3, 3 / 2];
const isFlatFrame = (width: number | null, height: number | null): boolean => {
	if (!width || !height) return false;
	const ratio = Math.max(width, height) / Math.min(width, height);
	return FLAT_FRAMES.some((flat) => Math.abs(ratio / flat - 1) <= 0.01);
};

export function videoKind(details: ConversionDetails): VideoKind {
	const {orientation, projectionType, originalFileName, width, height} = details;
	if ((projectionType && !/^rectilinear$/i.test(projectionType)) || isRawVideoName(originalFileName)) return 'panorama';
	// A panorama has its horizon along the frame: no camera stores one with a quarter turn to give, phones do so for a video
	// filmed upright
	if (quarterTurnOf(orientation) !== null) return 'ordinary';
	if (isStereoName(originalFileName)) return 'guessed';
	return isPanoramaCandidate(originalFileName, width, height) && !isFlatFrame(width, height) ? 'guessed' : 'ordinary';
}

export type VideoChoice = 'original' | 'converted';
/** Why the stream plays: the turn the TV cannot give, a size past its decoders, a playback that failed, the user */
export type ConversionReason = 'turn' | 'tooLarge' | 'failed' | 'always' | 'chosen';

export interface ConversionInput {
	setting: ConversionSetting;
	/** The engine plays Media Source streams */
	supported: boolean;
	/** undefined: the server did not answer yet */
	offer: RealtimeOffer | undefined;
	/** The video went on without the server's word (REALTIME_OFFER_MAX_MS): a late one only brings the button */
	offerLate: boolean;
	/** undefined: on their way; null: they could not be read */
	details: ConversionDetails | null | undefined;
	/** The timeline already says it is a 360° video */
	video360: boolean;
	/** The TV cannot turn a picture (features.ts, serverTurnsVideo) */
	tvCannotTurn: boolean;
	/** The TV's decoders refuse its size (limits.ts) */
	tooLarge: boolean;
	/** Its normal playback failed */
	failed: boolean;
	/** The choice made with the button, for this session */
	choice: VideoChoice | null;
	/** The stream of this video failed in this session */
	streamFailed: boolean;
}

export interface Conversion {
	plays: VideoChoice | 'wait';
	reason: ConversionReason | null;
	/** A button switches between the original and the stream: in the top bar, or under the message of a video that does not play */
	available: boolean;
	/** The viewer may offer that button by itself to a video that waits again and again */
	offers: boolean;
}

const ORIGINAL: Conversion = {plays: 'original', reason: null, available: false, offers: false};

/** Whether a video plays from its original or from the server's stream, or waits a moment for what decides */
export function chooseConversion(input: ConversionInput): Conversion {
	const {setting, supported, offer, offerLate, details, video360, tvCannotTurn, tooLarge, failed, choice, streamFailed} = input;
	if (!supported || video360) return ORIGINAL;
	if (offer !== undefined && offer !== 'on') return ORIGINAL;
	const mayAct = setting !== 'ask';
	const automatic = mayAct && !offerLate && choice === null && !streamFailed;
	if (offer === undefined || details === undefined) {
		const matters = choice === 'converted' || (automatic && (setting === 'always' || tvCannotTurn)) || (mayAct && (failed || tooLarge) && !streamFailed);
		return matters && !offerLate ? {...ORIGINAL, plays: 'wait'} : ORIGINAL;
	}
	if (details === null) return ORIGINAL;
	const kind = videoKind(details);
	if (kind === 'panorama') return ORIGINAL;
	const converted = (reason: ConversionReason): Conversion => ({plays: 'converted', reason, available: !tooLarge, offers: false});
	// A guess must not take the pixels of a panorama whose file does not say what it is
	const byItself = setting === 'always' || (mayAct && kind === 'ordinary');
	// Nothing to switch back to: the original does not even start
	if (tooLarge && !streamFailed && byItself) return converted('tooLarge');
	if (choice === 'converted') return converted('chosen');
	// Once, also after the button asked for the original
	if (failed && !streamFailed && byItself) return converted('failed');
	if (automatic && byItself) {
		if (tvCannotTurn && quarterTurnOf(details.orientation) !== null) return converted('turn');
		if (setting === 'always') return converted('always');
	}
	return {...ORIGINAL, available: true, offers: byItself};
}

// What this session knows of each video: the choice made with the button, and the streams that failed
const MAX_ENTRIES = 200;
const choices = new Map<string, VideoChoice>();
const failures = new Set<string>();
// The videos converted from the message of an original that did not play
const brokenOriginals = new Set<string>();

export const videoChoice = (assetId: string): VideoChoice | null => choices.get(assetId) ?? null;
export const streamFailedFor = (assetId: string): boolean => failures.has(assetId);
/** The stream was chosen because the original did not play: no way back is offered by itself */
export const originalBroken = (assetId: string): boolean => brokenOriginals.has(assetId);

/**
 * Keeps the choice of the button for this video; choosing the stream again forgets that it failed. broken: the choice was
 * made under the message of an original that did not play; any later choice forgets it.
 */
export function setVideoChoice(assetId: string, choice: VideoChoice, broken = false): void {
	choices.delete(assetId);
	choices.set(assetId, choice);
	if (choice === 'converted') failures.delete(assetId);
	brokenOriginals.delete(assetId);
	if (broken) brokenOriginals.add(assetId);
	if (choices.size > MAX_ENTRIES) {
		const oldest = choices.keys().next().value as string;
		choices.delete(oldest);
		brokenOriginals.delete(oldest);
	}
}

/** Notes that the stream of this video failed: it plays from its original for the rest of the session */
export function noteStreamFailure(assetId: string): void {
	choices.delete(assetId);
	brokenOriginals.delete(assetId);
	failures.add(assetId);
	if (failures.size > MAX_ENTRIES) failures.delete(failures.values().next().value as string);
}

/** Forgets the choices and failures of the session (tests) */
export function resetConversions(): void {
	choices.clear();
	failures.clear();
	brokenOriginals.clear();
}

// ---------------------------------------------------------------------------------------------------------------
// The size of the stream

/**
 * The largest variant asked for, by its short side. Samsung documents Media Source "up to FHD" (1920 x 1080) and says
 * nothing of an upright frame, so a landscape video takes 1080 (1920 x 1080) and an upright one 720 (720 x 1280), the
 * largest whose long side stays well inside. Raise upright to 1080 once a real TV has played 1080 x 1920.
 */
export const VARIANT_CAP = {landscape: 1080, upright: 720};

export interface Variant {
	width: number;
	height: number;
	bitrate: number;
	/** The codec of the picture, as the playlist writes it ("avc1.640028"), when it does */
	videoCodec?: string;
}

const isH264 = (variant: Variant): boolean => /^avc[13]/i.test(variant.videoCodec ?? '');
const isHevc = (variant: Variant): boolean => /^(hvc1|hev1)/i.test(variant.videoCodec ?? '');
const shortSide = (variant: Variant): number => Math.min(variant.width, variant.height);

/**
 * The variants the player keeps, by index, the one it starts with first and the lower ones after it, to step down to on
 * a slow link. One codec only, H.264 (the lightest for the server to make, and the one every TV decodes), else HEVC,
 * else the first one offered; under the cap, or the smallest one where all are above it.
 */
export function chooseVariants(variants: readonly Variant[], cap = VARIANT_CAP): number[] {
	const all = variants.map((variant, index) => ({variant, index}));
	if (!all.length) return [];
	const family = [isH264, isHevc, (v: Variant) => (v.videoCodec ?? '').slice(0, 4) === (variants[0]!.videoCodec ?? '').slice(0, 4)]
		.map((of) => all.filter(({variant}) => of(variant)))
		.filter((list) => list.length > 0)[0]!;
	const sorted = family.slice().sort((a, b) => shortSide(b.variant) - shortSide(a.variant) || b.variant.bitrate - a.variant.bitrate);
	const within = sorted.filter(({variant}) => shortSide(variant) <= (variant.height > variant.width ? cap.upright : cap.landscape));
	return (within.length ? within : sorted.slice(-1)).map(({index}) => index);
}

/** The times of a segment, in milliseconds: asked for, its first byte, its last one */
export interface SegmentTimes {
	start: number;
	first: number;
	end: number;
}

/**
 * Whether a segment of duration seconds came slower than it plays: only then does the stream step down to a lower
 * variant. Where the conversion starts (the first segment of a variant, one after a jump), the wait for the first byte is
 * the server's, not the link's. (The estimate of hls.js alone takes the small segments of a still picture for a slow link, and each step makes the
 * server start again.)
 */
export const cameSlowly = (times: SegmentTimes, duration: number, conversionStarts: boolean): boolean =>
	times.end - (conversionStarts ? times.first : times.start) > duration * 1000;

// ---------------------------------------------------------------------------------------------------------------
// A video that waits again and again

/** A wait counts from this long without progress */
export const WAIT_MS = 2000;
/** This many waits within WAITS_WINDOW_MS of play: the link is too slow for the original */
export const WAITS_MAX = 3;
export const WAITS_WINDOW_MS = 60000;
// The viewer looks once a second, give or take a few milliseconds; a position that moved by more than the time gone by
// and this, or backwards, is a seek
const LOOK_SLACK_MS = 50;
const SEEK_SLACK_S = 1.5;

export interface WaitSample {
	at: number;
	currentTime: number;
	/** The paused flag of the player, undefined when not known */
	paused: boolean | undefined;
	/** The player says it is seeking, where it does */
	seeking?: boolean;
}

export interface WaitState {
	at: number;
	currentTime: number;
	/** When the position last moved, or the video was last paused */
	progressAt: number;
	/** The time played or waited, without the pauses */
	played: number;
	/** A seek is on: the wait for its first picture does not count */
	seeking: boolean;
	/** The wait going on is already counted */
	counted: boolean;
	/** When the waits of the last minute began to count, in time played */
	waits: number[];
	/** WAITS_MAX waits within the window */
	slow: boolean;
}

/** The next state after a look at a playing video: waits of more than two seconds, not the pauses nor the seeks */
export function nextWaitState(state: WaitState | null, sample: WaitSample): WaitState {
	const {at, currentTime, paused} = sample;
	if (!state) return {at, currentTime, progressAt: at, played: 0, seeking: !!sample.seeking, counted: false, waits: [], slow: false};
	const gone = at - state.at;
	const moved = currentTime - state.currentTime;
	const next: WaitState = {...state, at, currentTime, progressAt: at, counted: false, slow: false};
	if (sample.seeking || moved < 0 || moved > gone / 1000 + SEEK_SLACK_S) next.seeking = true;
	else if (paused === false) {
		next.played = state.played + gone;
		if (moved > 0) next.seeking = false;
		else {
			next.progressAt = state.progressAt;
			next.counted = state.counted;
			if (!state.seeking && !state.counted && at - state.progressAt >= WAIT_MS - LOOK_SLACK_MS) {
				next.counted = true;
				next.waits = state.waits.concat(next.played);
			}
		}
	}
	next.waits = next.waits.filter((when) => next.played - when <= WAITS_WINDOW_MS);
	next.slow = next.waits.length >= WAITS_MAX;
	return next;
}
