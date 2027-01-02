// Immuch360: one video played from the stream an Immich server converts while it plays (realtime.ts tells when). The
// stream is HLS with fragmented MP4 segments, played by hls.js through Media Source on the viewer's own video element,
// so that the controls, the time bar and the remote keys are those of the HTML player.
//
// The playlists hold relative addresses without the key of the app, which the server asks for on each request: hls.js
// calls authorize() on every address it opens (hlsEngine.ts). The TV's own HLS player cannot do that.
//
// A session on the server is opened by the main playlist and named in the addresses of its variants. It is ended
// (DELETE) when the player closes; the server ends it by itself after 5 minutes without a request, a long pause for
// instance. Its playlist then answers 404: a new session opens at the same position, once in a row. A segment that answers
// 404 does not say that: the session may live on a server that is slow to convert (segmentPatience.ts asks its playlist).
// Such a file is waited for, and onSlow tells the viewer once the video waits for it too.
//
// Until a session shows its first picture, the video element is empty or at 0: the jumps and the pause asked for
// meanwhile count against the position wanted (loading, position, seek, setPaused: a PlayerHold, playerHold.ts), and the
// stream starts there. HeldMedia.tsx gives the player's controls and keys that position in place of the element's.
//
// The first segment of a video does not enter the buffer of a player that started further on: a jump back into it opens a
// new session there (onSeeking).
//
// Anything else that stops the stream (the server refuses, a segment that does not come, a picture the TV does not
// decode) closes it and is handed to the viewer with the position and the pause, for the original.

import {SETTLING_EVENTS, withinVideo, type PlayerHold} from './playerHold';
import {chooseVariants, sessionIdOf, type RealtimeSource, type Variant} from './realtime';

/** What the session reads of an hls.js error event */
export interface StreamError {
	type?: string;
	details?: string;
	fatal?: boolean;
	response?: {code?: number} | null;
	networkDetails?: unknown;
	error?: {message?: string} | null;
}

/** What the session uses of an hls.js player (hlsEngine.ts makes it, the tests give a stand in) */
export interface StreamPlayer {
	/** The variants of the main playlist, lowest bitrate first as hls.js sorts them */
	variants(): (Variant & {url: string})[];
	/** Keeps these variants only and starts with the largest, at the position given in seconds */
	start(keep: readonly number[], position: number): void;
	destroy(): void;
}

export interface StreamPlayerEvents {
	onPlaylist(): void;
	/** The init file came: the first segment is asked for next */
	onInit(): void;
	/** A segment came */
	onSegment(): void;
	/** The variant now played */
	onVariant(variant: Variant): void;
	/** The server forgot the session: neither a file nor its playlist */
	onGone(): void;
	/** true: a file is late and the session lives, said again at each answer; false: a file came at the first request */
	onLate(late: boolean): void;
	/** A file did not come in the time given to a slow server (segmentPatience.ts) */
	onGaveUp(): void;
	onError(error: StreamError): void;
}

export type OpenStreamPlayer = (media: HTMLVideoElement, url: string, authorize: (url: string) => string, events: StreamPlayerEvents) => StreamPlayer;

/**
 * How long a stream may take to show its first picture. Each file that comes before, up to the first segment, and each
 * answer of a server that works on one start it again: a slow server has its own time for each file (segmentPatience.ts),
 * and where the video opens further on it converts twice, for the init file and then for the segment.
 */
export const STREAM_START_MS = 30000;

/** The length of a segment of Immich's stream, in seconds (2, or a fraction of a frame more): before it, the first one plays */
export const FIRST_SEGMENT_S = 2;

/** A server that was slow is in time again once this much is loaded ahead, in seconds, or all that is left */
export const IN_TIME_S = 6;

/** Where the video was, in seconds, and whether it was paused there */
export interface StreamPosition {
	at: number;
	paused: boolean;
}

export interface StreamFailure extends StreamPosition {
	/** What failed first, in the words of the player and of the server */
	error: string;
	/** The HTTP status of the server's answer, where there was one */
	status: number | null;
}

export interface RealtimeSessionOptions {
	assetId: string;
	media: HTMLVideoElement;
	source: RealtimeSource;
	open: OpenStreamPlayer;
	/** In seconds */
	startAt: number;
	/** It waits there, paused */
	paused?: boolean;
	/** The length of the video in seconds, where it is known before the stream tells it */
	duration?: number | null;
	/** The stream shows its picture: the element's own position counts from now on */
	onShown?(): void;
	/** The video waits for a server that is slow to convert it: true, again at each answer of it, then false once it is over */
	onSlow?(slow: boolean): void;
	onFailed(failure: StreamFailure): void;
	/** It closes without having failed: where the video was */
	onClosed?(position: StreamPosition): void;
}

// The server's own words of a refusal: {"message":"Real-time transcoding is not enabled",...}
function serverMessage(details: unknown): string | null {
	try {
		const xhr = details as {responseText?: string} | null;
		const message = (JSON.parse(xhr?.responseText ?? '') as {message?: unknown}).message;
		return typeof message === 'string' ? message.slice(0, 120) : null;
	} catch {
		return null;
	}
}

/** An error in one line, without any address (the key is in them) */
export function streamErrorText(error: StreamError): string {
	const status = error.response?.code;
	const said = serverMessage(error.networkDetails);
	const parts = [error.details ?? error.type ?? 'error'];
	if (status) parts.push(String(status));
	if (said) parts.push(`"${said}"`);
	else if (error.type === 'mediaError' && error.error?.message) parts.push(error.error.message.replace(/\S*:\/\/\S*/g, '').slice(0, 120));
	return parts.join(' ');
}

// What the element says when it has a picture or reached a position ('timeupdate' besides, onTime)
const SETTLING = SETTLING_EVENTS.filter((type) => type !== 'timeupdate');

const text = (variant: Variant | null): string => (variant ? `${variant.width} x ${variant.height}${variant.videoCodec ? ` ${variant.videoCodec}` : ''}` : 'none');

export class RealtimeSession implements PlayerHold {
	/** The element is emptied between two sessions */
	readonly emptyIsFailure = false;
	private player: StreamPlayer | null = null;
	private sessionId: string | null = null;
	private closed = false;
	/** Counts the openings, so that an event of a player already closed is ignored */
	private generation = 0;
	/** New sessions opened since the last segment that came */
	private reopenedInARow = 0;
	private reopened = 0;
	/** Where the video is wanted and whether it is paused, while the stream shows no picture; null once it does */
	private wanted: StreamPosition | null = null;
	/** The position last given to the player or to the element, null before the playlist came */
	private given: number | null = null;
	/** Where the player of this session started */
	private from = 0;
	private length: number | null;
	private offered = 0;
	private first: Variant | null = null;
	private now: Variant | null = null;
	private frames = '';
	private firstError: string | null = null;
	/** A file is late, and the video has waited for it (onSlow) */
	private late = false;
	private slow = false;
	private lateAnswers = 0;
	/** A segment came since the position was last asked for: the rest is for the TV */
	private came = false;
	private reached = 0;
	/** The position moved on since the picture showed: a player may say it plays and show nothing */
	private moved = false;
	/** What the element said last, while it shows the stream */
	private last: StreamPosition = {at: 0, paused: false};
	private startTimer: ReturnType<typeof setTimeout> | null = null;

	constructor(private readonly options: RealtimeSessionOptions) {
		this.length = options.duration || null;
	}

	/** The stream shows no picture yet: position, paused, seek and setPaused stand for the element's own */
	get loading(): boolean {
		return this.wanted !== null;
	}

	/** Where the video is, or where it is wanted while the stream loads */
	get position(): number {
		return this.wanted ? this.wanted.at : this.options.media.currentTime;
	}

	get paused(): boolean {
		return this.wanted ? this.wanted.paused : this.options.media.paused;
	}

	/** In seconds, NaN when not known yet */
	get duration(): number {
		return this.length ?? NaN;
	}

	/** Goes to this position, once the stream can where it still loads */
	seek(seconds: number): void {
		if (!this.wanted) {
			this.options.media.currentTime = seconds;
			return;
		}
		this.wanted.at = this.within(seconds);
		// The server starts its conversion again there: the time it has for the first picture too
		this.came = false;
		this.moreTime();
		this.settle();
	}

	setPaused(paused: boolean): void {
		if (this.wanted) this.wanted.paused = paused;
		// Before the playlist came, the stream starts as wanted (onPlaylist)
		if (!this.wanted || this.given !== null) this.playOrPause(paused);
	}

	start(): void {
		const {media, startAt, paused = false} = this.options;
		media.addEventListener('error', this.onMediaError);
		media.addEventListener('timeupdate', this.onTime);
		media.addEventListener('seeking', this.onSeeking);
		media.addEventListener('waiting', this.tellSlow);
		for (const type of SETTLING) media.addEventListener(type, this.settle);
		window.addEventListener('pagehide', this.onPageHide);
		this.armStart();
		this.openAt(startAt, paused);
	}

	/** Closes the player and ends the session on the server */
	close(): void {
		if (this.closed) return;
		const {position: at, paused} = this;
		this.end();
		this.options.onClosed?.({at, paused});
	}

	private end(): void {
		this.closed = true;
		const {media} = this.options;
		media.removeEventListener('error', this.onMediaError);
		media.removeEventListener('timeupdate', this.onTime);
		media.removeEventListener('seeking', this.onSeeking);
		media.removeEventListener('waiting', this.tellSlow);
		for (const type of SETTLING) media.removeEventListener(type, this.settle);
		window.removeEventListener('pagehide', this.onPageHide);
		if (this.startTimer !== null) clearTimeout(this.startTimer);
		this.shut();
	}

	/** What played and what the server answered, for the About page; no address nor key */
	describe(): string {
		const parts = [`${this.offered} variants, started with ${text(this.first)}`];
		if (this.now && this.first && (this.now.width !== this.first.width || this.now.height !== this.first.height)) parts.push(`now ${text(this.now)}`);
		if (this.frames) parts.push(`player ${this.frames}`);
		parts.push(`played to ${Math.round(this.reached)} s`);
		if (this.reopened) parts.push(`session reopened ${this.reopened} times`);
		if (this.lateAnswers) parts.push(`server slow ${this.lateAnswers} times`);
		parts.push(`first error: ${this.firstError ?? 'none'}`);
		return parts.join(', ');
	}

	private armStart(): void {
		if (this.startTimer !== null) clearTimeout(this.startTimer);
		this.startTimer = setTimeout(this.onStartTime, STREAM_START_MS);
	}

	/** The time of a first picture counts from now, while it counts at all */
	private moreTime(): void {
		if (this.startTimer !== null) this.armStart();
	}

	private within(seconds: number): number {
		return withinVideo(seconds, this.length);
	}

	// A new session of the server and a player of its own, at this position
	private openAt(at: number, paused: boolean): void {
		const generation = ++this.generation;
		const current = (): boolean => !this.closed && generation === this.generation;
		this.wanted = {at, paused};
		this.given = null;
		this.came = false;
		this.setLate(false);
		const {media, source, assetId, open} = this.options;
		this.player = open(media, source.playlistUrl(assetId), (url) => source.authorize(url), {
			onPlaylist: () => {
				if (!current()) return;
				this.moreTime();
				this.onPlaylist();
			},
			onInit: () => {
				if (current()) this.moreTime();
			},
			onSegment: () => {
				if (!current()) return;
				this.reopenedInARow = 0;
				// The first only: a TV that decodes nothing does not wait for all that is loaded ahead
				if (!this.came) this.moreTime();
				this.came = true;
			},
			onVariant: (variant) => {
				if (current()) this.now = variant;
			},
			onGone: () => {
				if (current()) this.forgotten('session gone 404');
			},
			onLate: (late) => {
				if (!current()) return;
				if (late) {
					this.lateAnswers += 1;
					this.moreTime();
					this.setLate(true);
				} else this.checkInTime();
			},
			onGaveUp: () => {
				if (current()) this.fail('server too slow', null);
			},
			onError: (error) => {
				if (current()) this.onError(error);
			},
		});
	}

	private onPlaylist(): void {
		const variants = this.player?.variants() ?? [];
		this.sessionId = variants.length ? sessionIdOf(variants[0]!.url) : null;
		this.offered = variants.length;
		const keep = chooseVariants(variants);
		if (!keep.length) {
			this.fail('no variant this TV decodes', null);
			return;
		}
		this.first = this.now = variants[keep[0]!]!;
		const {at, paused} = this.wanted ?? {at: this.position, paused: this.paused};
		this.given = at;
		this.from = at;
		this.player?.start(keep, at);
		// A session opened again keeps a paused video paused: the element starts by itself on a new source otherwise
		this.playOrPause(paused);
	}

	private playOrPause(paused: boolean): void {
		const {media} = this.options;
		if (paused) media.pause();
		else {
			const played = media.play() as Promise<void> | undefined;
			if (played && typeof played.catch === 'function') played.catch(() => undefined);
		}
	}

	private onError(error: StreamError): void {
		const status = error.response?.code || null;
		const said = streamErrorText(error);
		// The playlist of a variant, which a session that lives always has
		if (status === 404 && this.sessionId !== null && error.details === 'levelLoadError') this.forgotten(said);
		else if (error.fatal) this.fail(said, status);
		else if (/load|timeout|append|codec/i.test(error.details ?? '')) this.firstError = this.firstError ?? said;
	}

	// The server forgot the session: a new one at the same position, once until a segment comes
	private forgotten(said: string): void {
		if (this.reopenedInARow >= 1) {
			this.fail(said, 404);
			return;
		}
		this.reopenedInARow += 1;
		this.reopened += 1;
		// The server has no session of that id to end
		this.sessionId = null;
		this.reopen();
	}

	// One file in time says little: the line of a slow server would come and go with each
	private checkInTime(): void {
		if (!this.late || this.wanted) return;
		const {buffered, currentTime} = this.options.media;
		for (let i = 0; buffered && i < buffered.length; i++) {
			const end = buffered.end(i);
			if (buffered.start(i) <= currentTime + 0.5 && end >= Math.min(currentTime + IN_TIME_S, (this.length ?? Infinity) - 0.5)) this.setLate(false);
		}
	}

	private setLate(late: boolean): void {
		this.late = late;
		this.tellSlow();
	}

	// A late file matters once the video waits for it, and then until the server is in time again
	private readonly tellSlow = (): void => {
		const was = this.slow;
		this.slow = this.late && (was || this.wanted !== null || this.options.media.readyState < 3);
		if (this.slow || was) this.options.onSlow?.(this.slow);
	};

	// After the event: hls.js goes on with its own listeners once this one returns
	private reopen(): void {
		// The element is emptied with the session that goes: what is asked from now on counts from here
		this.wanted = {at: this.position, paused: this.paused};
		this.given = null;
		this.generation += 1;
		const generation = this.generation;
		setTimeout(() => {
			if (this.closed || generation !== this.generation) return;
			this.shut();
			const {at, paused} = this.wanted ?? {at: this.position, paused: this.paused};
			this.openAt(at, paused);
		}, 0);
	}

	private fail(error: string, status: number | null): void {
		if (this.closed) return;
		this.firstError = this.firstError ?? error;
		const {media, onFailed} = this.options;
		// A TV may empty the element with its error: at 0, paused
		const {at, paused} = !this.wanted && media.error && media.currentTime === 0 ? this.last : {at: this.position, paused: this.paused};
		this.generation += 1;
		setTimeout(() => {
			if (this.closed) return;
			this.end();
			onFailed({error, status, at, paused});
		}, 0);
	}

	private shut(): void {
		const sessionId = this.sessionId;
		this.sessionId = null;
		const player = this.player;
		this.player = null;
		player?.destroy();
		if (sessionId !== null) this.options.source.end(this.options.assetId, sessionId);
	}

	private readonly onMediaError = (): void => {
		const error = this.options.media.error;
		// Emptying the element between two sessions is no failure
		if (error && this.player) this.fail(`media error ${error.code}${error.message ? ` ${error.message.slice(0, 120)}` : ''}`, null);
	};

	private readonly onTime = (): void => {
		const {media} = this.options;
		this.settle();
		this.checkInTime();
		if (media.currentTime > 0) this.reached = media.currentTime;
		if (!this.wanted && !media.error) {
			if (media.currentTime > this.last.at) this.moved = true;
			this.last = {at: media.currentTime, paused: media.paused};
		}
		if (media.videoWidth) this.frames = `${media.videoWidth} x ${media.videoHeight}`;
	};

	// Back into the first segment, which this player cannot show: a new session, started there
	private readonly onSeeking = (): void => {
		if (this.given === null || this.from < FIRST_SEGMENT_S || this.position >= FIRST_SEGMENT_S) return;
		// It has the time of a first picture again
		this.moved = false;
		this.armStart();
		this.reopen();
	};

	// Once the element has the stream: brings it where the video is wanted by now, then leaves the position to it as soon
	// as it has the picture of that position
	private readonly settle = (): void => {
		const {media, onShown} = this.options;
		if (Number.isFinite(media.duration) && media.duration > 0) this.length = media.duration;
		if (!this.wanted || this.given === null || media.readyState < 1) return;
		this.wanted.at = this.within(this.wanted.at);
		if (this.wanted.at !== this.given) {
			this.given = this.wanted.at;
			media.currentTime = this.given;
			return;
		}
		// hls.js moves the element from 0 to the start itself
		if (media.readyState < 2 || media.seeking || (media.currentTime === 0 && this.given >= 1)) return;
		this.last = {at: this.given, paused: media.paused};
		this.wanted = null;
		onShown?.();
	};

	private readonly onStartTime = (): void => {
		this.startTimer = null;
		if (this.moved) return;
		// Paused before its first picture: it starts when the user plays it
		if (this.options.media.paused && this.options.media.readyState > 2) return;
		this.fail(`not started in ${STREAM_START_MS / 1000} s`, null);
	};

	private readonly onPageHide = (): void => {
		this.close();
	};
}
