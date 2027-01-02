// Immuch360: hls.js under the real-time stream of an Immich server (realtimeSession.ts). Its light build: the stream has
// one picture and one sound in the same segments, and neither subtitles nor encryption. The version is the one Immich's
// own web app plays the same stream with.
//
// No web worker: the policy of the Samsung package has none for a blob address (tizen/config.xml), and the segments need
// no work, they go to Media Source as they are. The times follow the server's: it waits up to 15 s for a segment of a
// slow conversion, so a segment has 20 s to begin to come, and 60 s to come on a slow link. A segment
// that answers 404 or nothing is settled by segmentPatience.ts, before hls.js hears of it: the retries below are for the
// other errors.

import Hls, {type Events, type FragLoadedData, type FragLoadingData, type HlsConfig} from 'hls.js/light';
import {cameSlowly, type Variant} from './realtime';
import type {OpenStreamPlayer, StreamError} from './realtimeSession';
import {patientLoader, playlistOf, type FileLoaderClass, type SessionAnswer} from './segmentPatience';

/** Whether this TV plays Media Source streams */
export function streamsSupported(): boolean {
	try {
		return Hls.isSupported();
	} catch {
		return false;
	}
}

// The players whose server was late with a file (segmentPatience.ts)
const lateServers = new WeakSet<Hls>();

// Another variant makes the server start its conversion again, so the stream keeps the one it plays as long as its segments
// come in time (realtime.ts, cameSlowly); then the estimate of hls.js chooses, and a variant chosen is given the time of
// its first segment before the next choice, as in Immich's web app (VideoNativeViewer.svelte).
// On a server that was late with a file, only the time a segment takes to come once it is made counts: a smaller variant
// is made hardly sooner (measured on a 4K video: 4.3 s instead of 4.7 s a segment), and the conversion under way is lost.
// The parent is the controller hls.js would use, read from its defaults: its CommonJS build exports no class of its own.
class SteadyAbrController extends Hls.DefaultConfig.abrController {
	/** The variant asked for, until its first segment comes */
	private target = -1;
	/** The variant and the number of the last segment that came */
	private kept = -1;
	private last = -1;
	private slow = false;

	protected override onFragLoading(_event: Events.FRAG_LOADING, data: FragLoadingData): void {
		// Not the parent's check of a segment on its way, which gives it up for another variant
		if (data.frag.sn === 'initSegment') this.target = data.frag.level;
	}

	protected override onFragLoaded(event: Events.FRAG_LOADED, data: FragLoadedData): void {
		const {frag} = data;
		if (frag.sn !== 'initSegment') {
			this.slow = cameSlowly(frag.stats.loading, frag.duration, frag.level !== this.kept || frag.sn !== this.last + 1 || lateServers.has(this.hls));
			this.last = frag.sn;
			this.kept = frag.level;
			this.target = -1;
		}
		super.onFragLoaded(event, data);
	}

	override get nextAutoLevel(): number {
		const level = super.nextAutoLevel;
		const held = this.target >= 0 ? this.target : this.slow ? -1 : this.kept;
		const variant = this.hls.levels[held];
		return variant && level < held && variant.loadError === 0 && variant.fragmentError === 0 ? held : level;
	}

	override set nextAutoLevel(level: number) {
		super.nextAutoLevel = level;
	}
}

/** How long the playlist of a session may take to say that it lives */
const SESSION_ANSWER_MS = 10000;

// Whether the session of this file lives: its playlist comes, or answers 404
const askSession = (file: string, authorize: (url: string) => string): Promise<SessionAnswer> =>
	new Promise((resolve) => {
		const xhr = new XMLHttpRequest();
		xhr.onload = () => resolve(xhr.status >= 200 && xhr.status < 300 ? 'alive' : xhr.status === 404 ? 'gone' : 'unknown');
		xhr.onerror = xhr.onabort = xhr.ontimeout = () => resolve('unknown');
		try {
			xhr.open('GET', authorize(playlistOf(file)), true);
			xhr.timeout = SESSION_ANSWER_MS;
			xhr.send();
		} catch {
			resolve('unknown');
		}
	});

const CONFIG: Partial<HlsConfig> = {
	abrController: SteadyAbrController,
	autoStartLoad: false,
	enableWorker: false,
	// Until the first segments tell the speed of the link, the variant started with is kept
	abrEwmaDefaultEstimate: 20000000,
	// 30 s ahead and no more, whatever the weight of the stream, and 15 s behind: about 45 MB at 8 Mb/s, for a TV's memory
	maxBufferLength: 30,
	maxMaxBufferLength: 30,
	backBufferLength: 15,
	maxBufferHole: 0.5,
	useMediaCapabilities: false,
	manifestLoadPolicy: {
		default: {maxTimeToFirstByteMs: 15000, maxLoadTimeMs: 20000, timeoutRetry: null, errorRetry: null},
	},
	playlistLoadPolicy: {
		default: {maxTimeToFirstByteMs: 15000, maxLoadTimeMs: 20000, timeoutRetry: null, errorRetry: {maxNumRetry: 1, retryDelayMs: 1000, maxRetryDelayMs: 1000}},
	},
	fragLoadPolicy: {
		default: {
			maxTimeToFirstByteMs: 20000,
			maxLoadTimeMs: 60000,
			timeoutRetry: {maxNumRetry: 1, retryDelayMs: 0, maxRetryDelayMs: 0},
			errorRetry: {maxNumRetry: 2, retryDelayMs: 1000, maxRetryDelayMs: 4000},
		},
	},
};

/** The player of a stream on this video element, closed with destroy() */
export const openStreamPlayer: OpenStreamPlayer = (media, url, authorize, events) => {
	const files = patientLoader(Hls.DefaultConfig.loader as unknown as FileLoaderClass, {
		ask: (file) => askSession(file, authorize),
		onGone: events.onGone,
		onLate: (late) => {
			if (late) lateServers.add(hls);
			events.onLate(late);
		},
		onInit: events.onInit,
		onGaveUp: events.onGaveUp,
	});
	const hls: Hls = new Hls({
		...CONFIG,
		fLoader: files as unknown as HlsConfig['fLoader'],
		xhrSetup: (xhr: XMLHttpRequest, address: string) => {
			xhr.open('GET', authorize(address), true);
		},
	});
	const variantOf = (level: {width: number; height: number; bitrate: number; videoCodec?: string} | undefined): Variant | null =>
		level ? {width: level.width, height: level.height, bitrate: level.bitrate, videoCodec: level.videoCodec} : null;
	hls.on(Hls.Events.MANIFEST_PARSED, () => events.onPlaylist());
	hls.on(Hls.Events.FRAG_LOADED, (_event, data) => {
		if (data.frag.sn !== 'initSegment') events.onSegment();
	});
	hls.on(Hls.Events.LEVEL_SWITCHED, (_event, data) => {
		const variant = variantOf(hls.levels[data.level]);
		if (variant) events.onVariant(variant);
	});
	hls.on(Hls.Events.ERROR, (_event, data) => events.onError(data as StreamError));
	hls.loadSource(url);
	hls.attachMedia(media);
	return {
		variants: () => hls.levels.map((level) => ({...variantOf(level)!, url: level.url[0] ?? ''})),
		start: (keep, position) => {
			// From the end: each removal moves those after it
			for (let i = hls.levels.length - 1; i >= 0; i--) if (keep.indexOf(i) < 0) hls.removeLevel(i);
			hls.startLevel = hls.levels.length - 1;
			hls.startLoad(position > 0 ? position : 0);
		},
		destroy: () => hls.destroy(),
	};
};
