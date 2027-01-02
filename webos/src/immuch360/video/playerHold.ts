// Immuch360: where the person is in a video whose player does not show it yet. The player of a video changes in the viewer
// (the stream the server converts, the original, the one when the other fails), and the new one starts where the video
// was. Until it shows its picture there its element is empty or at 0: that is no position, and no pause either. In that
// time the hold of the player has both, takes the jumps and the pauses asked for, and brings the element where they lead.
// HeldMedia.tsx gives them to the player's controls and keys and to the viewer in place of the element's own, so a player
// that fails before it shows anything still tells where the video was.
//
// The stream has its own (RealtimeSession, realtimeSession.ts), since its element is emptied again on the way;
// OriginalHold is that of an original in the HTML element. AVPlay's session keeps the position asked for by itself
// (avplaySession.ts).

/** What HeldMedia.tsx reads and calls while the element shows no picture */
export interface PlayerHold {
	/** No picture yet: position, paused, seek and setPaused stand for the element's own */
	readonly loading: boolean;
	/** In seconds */
	readonly position: number;
	readonly paused: boolean;
	/** In seconds, NaN when not known yet */
	readonly duration: number;
	/** An element without a source is a player that failed, not one emptied for a moment */
	readonly emptyIsFailure: boolean;
	seek(seconds: number): void;
	setPaused(paused: boolean): void;
}

/** A jump past the end while the video loads stops this long before it: the last picture shows, and the video ends */
export const END_MARGIN_S = 1;

/** A position asked for while the video loads, within its length where it is known */
export const withinVideo = (seconds: number, duration: number | null): number => Math.max(0, duration ? Math.min(seconds, duration - END_MARGIN_S) : seconds);

/** What the element says when it has a picture or reached a position */
export const SETTLING_EVENTS = ['loadedmetadata', 'loadeddata', 'canplay', 'seeked', 'playing', 'timeupdate'] as const;

export interface OriginalHoldOptions {
	media: HTMLVideoElement;
	/** Where the video is, in seconds */
	startAt: number;
	paused: boolean;
	/** The length of the video in seconds, where it is known before the element tells it */
	duration: number | null;
	/** The original shows its picture: the element's own position counts from now on */
	onShown(): void;
}

/** The original that takes over a video in the HTML element */
export class OriginalHold implements PlayerHold {
	readonly emptyIsFailure = true;
	/** null once the element shows the picture of that position */
	private wanted: {at: number; paused: boolean} | null;
	/** The position last given to the element */
	private given: number | null = null;
	private length: number | null;

	constructor(private readonly options: OriginalHoldOptions) {
		this.wanted = {at: options.startAt, paused: options.paused};
		this.length = options.duration || null;
	}

	get loading(): boolean {
		return this.wanted !== null;
	}

	get position(): number {
		return this.wanted ? this.wanted.at : this.options.media.currentTime;
	}

	get paused(): boolean {
		return this.wanted ? this.wanted.paused : this.options.media.paused;
	}

	get duration(): number {
		return this.length ?? NaN;
	}

	start(): void {
		for (const type of SETTLING_EVENTS) this.options.media.addEventListener(type, this.settle);
		if (this.wanted) this.playOrPause(this.wanted.paused);
		this.settle();
	}

	close(): void {
		for (const type of SETTLING_EVENTS) this.options.media.removeEventListener(type, this.settle);
	}

	seek(seconds: number): void {
		if (!this.wanted) return;
		this.wanted.at = withinVideo(seconds, this.length);
		this.settle();
	}

	setPaused(paused: boolean): void {
		if (this.wanted) this.wanted.paused = paused;
		this.playOrPause(paused);
	}

	private playOrPause(paused: boolean): void {
		const {media} = this.options;
		if (paused) {
			// Sandstone asks for no preload: an element that does not play would load nothing, and show no picture
			media.preload = 'auto';
			media.pause();
			return;
		}
		const played = media.play() as Promise<void> | undefined;
		if (played && typeof played.catch === 'function') played.catch(() => undefined);
	}

	// Once the element knows the video: brings it where the video is wanted by now, then leaves the position to it as soon
	// as it has the picture of that position
	private readonly settle = (): void => {
		const {media, onShown} = this.options;
		if (Number.isFinite(media.duration) && media.duration > 0) this.length = media.duration;
		if (!this.wanted || media.readyState < 1) return;
		if (this.wanted.at !== this.given) {
			this.given = this.wanted.at;
			if (this.given !== media.currentTime) {
				try {
					media.currentTime = this.given;
				} catch {
					// it starts from the beginning
				}
				return;
			}
		}
		if (media.readyState < 2 || media.seeking) return;
		this.wanted = null;
		this.close();
		onShown();
	};
}
