// Immuch360: the media component Sandstone's VideoPlayer plays a video through that starts where another player was (its
// videoComponent): @enact/ui Media and its <video>, as for any other, except while it shows no picture: a stream of the
// server that opens, or opens again after the server forgot the session (realtimeSession.ts), an original that takes over
// (playerHold.ts). The element is then empty, at 0, and Sandstone refuses every jump and pause: the keys pressed
// meanwhile would be lost, and so would the position if the player fails. In that time Sandstone and the viewer read the
// position, the length and the pause from the player's hold, and the jumps, the time slider and the pause go to it.

import React from 'react';
import Media from '@enact/ui/Media';
import type {PlayerHold} from '../../immuch360/video/playerHold';

/** What ties the component to the hold, which VideoPlayer.tsx makes once the element is on the page */
export interface HoldLink {
	hold: PlayerHold | null;
	/** Has Sandstone read the state again; ready: once, as loaded, from which it takes the jumps and the pause */
	update: ((ready?: boolean) => void) | null;
}

interface HeldMediaProps {
	holdLink: React.MutableRefObject<HoldLink>;
	onUpdate?: (event: unknown) => void;
	onLoadStart?: (event: unknown) => void;
}

/** What Sandstone reads and calls on its media component */
interface MediaApi {
	play(): Promise<void> | void;
	pause(): void;
	load(): void;
	currentTime: number;
	playbackRate: number;
	readonly duration: number;
	readonly error: boolean;
	readonly loading: boolean;
	readonly paused: boolean;
	readonly proportionLoaded: number;
	readonly proportionPlayed: number;
}

const PlainMedia = Media as unknown as React.ComponentType<Record<string, unknown> & {ref?: React.Ref<MediaApi>}>;
// Sandstone goes back to 0 and refuses the keys until the source loaded: at each session of a stream opened again too
const ignoreLoadStart = (): void => undefined;

export class HeldMedia extends React.Component<HeldMediaProps> {
	private media: MediaApi | null = null;
	private ready = false;

	componentDidMount(): void {
		this.props.holdLink.current.update = this.update;
	}

	componentWillUnmount(): void {
		this.props.holdLink.current.update = null;
	}

	private readonly setMedia = (media: MediaApi | null): void => {
		this.media = media;
	};

	private readonly update = (ready = false): void => {
		this.ready = ready;
		this.props.onUpdate?.({type: 'update'});
		this.ready = false;
	};

	/** The hold while the element shows no picture */
	private get held(): PlayerHold | null {
		const {hold} = this.props.holdLink.current;
		return hold && hold.loading ? hold : null;
	}

	/** For the viewer, which reads it on getVideoNode(): the position is the one asked for, nothing shows it yet */
	get holding(): boolean {
		return this.held !== null;
	}

	play(): Promise<void> | void {
		const {held} = this;
		if (!held) return this.media?.play();
		held.setPaused(false);
		return this.update();
	}

	pause(): void {
		const {held} = this;
		if (!held) {
			this.media?.pause();
			return;
		}
		held.setPaused(true);
		this.update();
	}

	load(): void {
		this.media?.load();
	}

	get currentTime(): number {
		return this.held?.position ?? this.media?.currentTime ?? 0;
	}

	set currentTime(seconds: number) {
		const {held} = this;
		if (held) {
			held.seek(seconds);
			this.update();
		} else if (this.media) this.media.currentTime = seconds;
	}

	get duration(): number {
		return this.held?.duration ?? this.media?.duration ?? NaN;
	}

	/**
	 * An element emptied between two sessions has no source, which Sandstone would take for a failure and refuse the keys;
	 * an element just put on the page reads the same until it looks at its source
	 */
	get error(): boolean {
		const {held} = this;
		if (this.ready || (held && !held.emptyIsFailure)) return false;
		return this.media?.error ?? false;
	}

	get loading(): boolean {
		if (this.ready) return false;
		return this.held !== null || (this.media?.loading ?? true);
	}

	get paused(): boolean {
		return this.held?.paused ?? this.media?.paused ?? true;
	}

	get playbackRate(): number {
		return this.media?.playbackRate ?? 1;
	}

	set playbackRate(rate: number) {
		if (this.media) this.media.playbackRate = rate;
	}

	get proportionLoaded(): number {
		return this.held ? 0 : (this.media?.proportionLoaded ?? 0);
	}

	get proportionPlayed(): number {
		const {currentTime, duration} = this;
		return duration > 0 ? Math.min(1, currentTime / duration) : 0;
	}

	render(): React.ReactNode {
		const {holdLink: _link, ...rest} = this.props;
		return <PlainMedia {...rest} onLoadStart={ignoreLoadStart} ref={this.setMedia} />;
	}
}
