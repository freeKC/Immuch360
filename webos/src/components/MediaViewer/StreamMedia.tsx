// Immuch360: the media component Sandstone's VideoPlayer plays the server's stream through (its videoComponent): @enact/ui
// Media and its <video>, as for the original, except while the stream shows no picture (a stream that opens, or opens
// again after the server forgot the session, realtimeSession.ts). The element is then empty, at 0, and Sandstone refuses
// every jump and pause: the keys pressed meanwhile would be lost. In that time Sandstone reads the position, the length
// and the pause from the session, and its jumps, its time slider and its pause go to the session, which starts there.

import React from 'react';
import Media from '@enact/ui/Media';
import type {RealtimeSession} from '../../immuch360/video/realtimeSession';

/** What ties the component to the session, which VideoPlayer.tsx opens once the element is on the page */
export interface StreamLink {
	session: RealtimeSession | null;
	/** Has Sandstone read the state again; ready: once, as loaded, from which it takes the jumps and the pause */
	update: ((ready?: boolean) => void) | null;
}

interface StreamMediaProps {
	streamLink: React.MutableRefObject<StreamLink>;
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
// Sandstone goes back to 0 and refuses the keys until the source loaded: at each session opened again too
const ignoreLoadStart = (): void => undefined;

export class StreamMedia extends React.Component<StreamMediaProps> {
	private media: MediaApi | null = null;
	private ready = false;

	componentDidMount(): void {
		this.props.streamLink.current.update = this.update;
	}

	componentWillUnmount(): void {
		this.props.streamLink.current.update = null;
	}

	private readonly setMedia = (media: MediaApi | null): void => {
		this.media = media;
	};

	private readonly update = (ready = false): void => {
		this.ready = ready;
		this.props.onUpdate?.({type: 'update'});
		this.ready = false;
	};

	/** The session while it shows no picture */
	private get held(): RealtimeSession | null {
		const {session} = this.props.streamLink.current;
		return session && session.loading ? session : null;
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

	/** An element emptied between two sessions has no source, which Sandstone would take for a failure and refuse the keys */
	get error(): boolean {
		return this.held ? false : (this.media?.error ?? false);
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
		const {streamLink: _link, ...rest} = this.props;
		return <PlainMedia {...rest} onLoadStart={ignoreLoadStart} ref={this.setMedia} />;
	}
}
