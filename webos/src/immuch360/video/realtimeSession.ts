// Immuch360: one video played from the stream an Immich server converts while it plays (realtime.ts tells when). The
// stream is HLS with fragmented MP4 segments, played by hls.js through Media Source on the viewer's own video element,
// so that the controls, the time bar and the remote keys are those of the HTML player.
//
// The playlists hold relative addresses without the key of the app, which the server asks for on each request: hls.js
// calls authorize() on every address it opens (hlsEngine.ts). The TV's own HLS player cannot do that.
//
// A session on the server is opened by the main playlist and named in the addresses of its variants. It is ended
// (DELETE) when the player closes; the server ends it by itself after 5 minutes without a request, a long pause for
// instance. The next request then answers 404: a new session opens at the same position, once in a row.
//
// Anything else that stops the stream (the server refuses, a segment that does not come, a picture the TV does not
// decode) closes it and is handed to the viewer with the position, which plays the original there.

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
	/** A segment came */
	onSegment(): void;
	/** The variant now played */
	onVariant(variant: Variant): void;
	onError(error: StreamError): void;
}

export type OpenStreamPlayer = (media: HTMLVideoElement, url: string, authorize: (url: string) => string, events: StreamPlayerEvents) => StreamPlayer;

/** How long a stream may take to show its first picture: the session, the conversion and the first segment */
export const STREAM_START_MS = 30000;

export interface StreamFailure {
	/** What failed first, in the words of the player and of the server */
	error: string;
	/** The HTTP status of the server's answer, where there was one */
	status: number | null;
	/** Where the video was, in seconds */
	at: number;
}

export interface RealtimeSessionOptions {
	assetId: string;
	media: HTMLVideoElement;
	source: RealtimeSource;
	open: OpenStreamPlayer;
	/** In seconds */
	startAt: number;
	onFailed(failure: StreamFailure): void;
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

const text = (variant: Variant | null): string => (variant ? `${variant.width} x ${variant.height}${variant.videoCodec ? ` ${variant.videoCodec}` : ''}` : 'none');

export class RealtimeSession {
	private player: StreamPlayer | null = null;
	private sessionId: string | null = null;
	private closed = false;
	/** Counts the openings, so that an event of a player already closed is ignored */
	private generation = 0;
	/** New sessions opened since the last segment that came */
	private reopenedInARow = 0;
	private reopened = 0;
	private wanted: {at: number; paused: boolean} | null = null;
	private offered = 0;
	private first: Variant | null = null;
	private now: Variant | null = null;
	private frames = '';
	private firstError: string | null = null;
	private reached = 0;
	private playing = false;
	private startTimer: ReturnType<typeof setTimeout> | null = null;

	constructor(private readonly options: RealtimeSessionOptions) {}

	start(): void {
		const {media, startAt} = this.options;
		media.addEventListener('error', this.onMediaError);
		media.addEventListener('timeupdate', this.onTime);
		media.addEventListener('playing', this.onPlaying);
		window.addEventListener('pagehide', this.onPageHide);
		this.startTimer = setTimeout(this.onStartTime, STREAM_START_MS);
		this.openAt(startAt, false);
	}

	/** Closes the player and ends the session on the server */
	close(): void {
		if (this.closed) return;
		this.closed = true;
		const {media} = this.options;
		media.removeEventListener('error', this.onMediaError);
		media.removeEventListener('timeupdate', this.onTime);
		media.removeEventListener('playing', this.onPlaying);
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
		parts.push(`first error: ${this.firstError ?? 'none'}`);
		return parts.join(', ');
	}

	// A new session of the server and a player of its own, at this position
	private openAt(at: number, paused: boolean): void {
		const generation = ++this.generation;
		const current = (): boolean => !this.closed && generation === this.generation;
		this.wanted = {at, paused};
		const {media, source, assetId, open} = this.options;
		this.player = open(media, source.playlistUrl(assetId), (url) => source.authorize(url), {
			onPlaylist: () => {
				if (current()) this.onPlaylist(at, paused);
			},
			onSegment: () => {
				if (!current()) return;
				this.reopenedInARow = 0;
			},
			onVariant: (variant) => {
				if (current()) this.now = variant;
			},
			onError: (error) => {
				if (current()) this.onError(error);
			},
		});
	}

	private onPlaylist(at: number, paused: boolean): void {
		const variants = this.player?.variants() ?? [];
		this.sessionId = variants.length ? sessionIdOf(variants[0]!.url) : null;
		this.offered = variants.length;
		const keep = chooseVariants(variants);
		if (!keep.length) {
			this.fail('no variant this TV decodes', null);
			return;
		}
		this.first = this.now = variants[keep[0]!]!;
		this.player?.start(keep, at);
		// A session opened again keeps a paused video paused: the element starts by itself on a new source otherwise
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
		// The server forgot the session: a new one at the same position
		if (status === 404 && this.sessionId !== null) {
			if (this.reopenedInARow < 1) {
				this.reopenedInARow += 1;
				this.reopened += 1;
				// The server has no session of that id to end
				this.sessionId = null;
				this.reopen();
				return;
			}
			this.fail(said, status);
			return;
		}
		if (error.fatal) this.fail(said, status);
		else if (/load|timeout|append|codec/i.test(error.details ?? '')) this.firstError = this.firstError ?? said;
	}

	// After the event: hls.js goes on with its own listeners once this one returns
	private reopen(): void {
		const {media} = this.options;
		const at = this.position();
		const paused = media.paused;
		this.generation += 1;
		const generation = this.generation;
		setTimeout(() => {
			if (this.closed || generation !== this.generation) return;
			this.shut();
			this.openAt(at, paused);
		}, 0);
	}

	// Where the video is, or where it was asked to start while it is not there yet
	private position(): number {
		const {currentTime} = this.options.media;
		return currentTime > 0 ? currentTime : (this.wanted?.at ?? 0);
	}

	private fail(error: string, status: number | null): void {
		if (this.closed) return;
		this.firstError = this.firstError ?? error;
		const at = this.position();
		const {onFailed} = this.options;
		this.generation += 1;
		setTimeout(() => {
			if (this.closed) return;
			this.close();
			onFailed({error, status, at});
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
		if (media.currentTime > 0) this.reached = media.currentTime;
		if (media.videoWidth) this.frames = `${media.videoWidth} x ${media.videoHeight}`;
	};

	private readonly onPlaying = (): void => {
		this.playing = true;
	};

	private readonly onStartTime = (): void => {
		this.startTimer = null;
		if (this.playing) return;
		// Paused before its first picture: it starts when the user plays it
		if (this.options.media.paused && this.options.media.readyState > 2) return;
		this.fail(`not started in ${STREAM_START_MS / 1000} s`, null);
	};

	private readonly onPageHide = (): void => {
		this.close();
	};
}
