// Immuch360: a file of the server's stream that answers 404 (hlsEngine.ts). On Immich a 404 does not say that the session
// is gone: the server waits 15 s for a segment to be converted, and every error of a file, that wait included, becomes a
// 404 (hls.service.ts and utils/file.ts, the same in 3.0.0, 3.4.3 and 4.0.1). Opening a new session there starts the
// conversion again, on the very server that is too slow for it, and the video never plays.
//
// So the playlist of the variant is asked first, which only a living session has, and which starts nothing:
// - it comes: the session lives, and its conversion goes on. The same file is asked for again, for PATIENCE_MS in all;
// - 404 there too: the session is gone, once for every request that waited (onGone);
// - no answer of use: the file is asked for again within the same time.
// The init file has a second trap: the server waits for it only until it exists, and ffmpeg makes it empty and fills it with
// the first segment. Asked for again in between, it comes at once, cut short, with leave to keep it for a day. So it is read
// before hls.js gets it, and every new request has an address of its own, which no cache knows.
//
// An answer that does not begin to come (a server too busy to say 404) is settled the same way.
//
// This is a loader of hls.js around its own one, for the segments and the init file. hls.js sees one request that takes
// long: its own retries (fragLoadPolicy) keep the cut connections and the errors of the server (5xx), and are not added
// to these.

/** The third answer of a server that waits 15 s for each ends the patience: about 45 s in all */
export const PATIENCE_MS = 44000;
/** A 404 that comes at once is asked again no sooner than this after the request before */
export const RETRY_GAP_MS = 2000;

export type SessionAnswer = 'alive' | 'gone' | 'unknown';

/** What the loaders of one player share */
export interface Patience {
	/** Whether the session of this file lives: what its playlist answers. Never fails. */
	ask(url: string): Promise<SessionAnswer>;
	/** The server forgot the session */
	onGone(): void;
	/** true: a file is late and its session lives, said at each answer; false: a file came at the first request */
	onLate(late: boolean): void;
	/** The init file came whole, at whatever request */
	onInit(): void;
	/** A file did not come in PATIENCE_MS */
	onGaveUp(): void;
}

// What is used of the loader of hls.js
interface Stats {
	aborted: boolean;
	loaded: number;
	total: number;
	loading: {start: number; first: number; end: number};
}
interface Context {
	url: string;
}
interface Callbacks {
	onSuccess(response: {data?: unknown}, stats: Stats, context: Context, details: unknown): void;
	onError(response: {code: number; text: string}, context: Context, details: unknown, stats: Stats): void;
	onTimeout(stats: Stats, context: Context, details: unknown): void;
	onAbort?(stats: Stats, context: Context, details: unknown): void;
}
export interface FileLoader {
	stats: Stats;
	load(context: Context, config: object, callbacks: Callbacks): void;
	abort(): void;
	destroy(): void;
}
export type FileLoaderClass = new (config: unknown) => FileLoader;

/** The playlist of the variant a file of the stream belongs to */
export const playlistOf = (url: string): string => url.replace(/[^/?#]*(?:[?#].*)?$/, 'playlist.m3u8');

const INIT_FILE = /\/init\.mp4(?:[?#]|$)/;

/** Whether an init file is there to its end: a whole moov box */
export function isWholeInit(data: ArrayBuffer): boolean {
	const view = new DataView(data);
	for (let at = 0; at + 8 <= view.byteLength; ) {
		const size = view.getUint32(at);
		// "moov"
		if (view.getUint32(at + 4) === 0x6d6f6f76) return size >= 8 && at + size <= view.byteLength;
		if (size < 8) return false;
		at += size;
	}
	return false;
}

/** The address of the nth request of a file */
const nthAddress = (url: string, n: number): string => (n === 1 ? url : `${url}${url.indexOf('?') >= 0 ? '&' : '?'}again=${n}`);

/** The loader of the files of a stream, over the one of hls.js */
export function patientLoader(Base: FileLoaderClass, patience: Patience): FileLoaderClass {
	return class implements FileLoader {
		/** hls.js keeps this object for the file, whatever the number of requests */
		readonly stats: Stats;
		private context: Context | null = null;
		private loader: FileLoader;
		private settings: object = {};
		private callbacks: Callbacks | null = null;
		private timer: ReturnType<typeof setTimeout> | null = null;
		private startedAt = 0;
		private askedAt = 0;
		private requests = 0;
		/** When hls.js asked for the file, on the clock of its stats */
		private start = 0;

		constructor(private readonly config: unknown) {
			this.loader = new Base(config);
			this.stats = this.loader.stats;
		}

		load(context: Context, settings: object, callbacks: Callbacks): void {
			this.context = context;
			this.settings = settings;
			this.callbacks = callbacks;
			this.startedAt = Date.now();
			this.request();
		}

		abort(): void {
			const {callbacks, context, stats} = this;
			this.destroy();
			stats.aborted = true;
			if (context) callbacks?.onAbort?.(stats, context, null);
		}

		destroy(): void {
			this.callbacks = null;
			if (this.timer !== null) clearTimeout(this.timer);
			this.timer = null;
			this.loader.destroy();
		}

		private request(): void {
			const {context, callbacks, loader, stats} = this;
			if (!context || !callbacks) return;
			this.askedAt = Date.now();
			this.requests += 1;
			loader.load({...context, url: nthAddress(context.url, this.requests)}, {...this.settings}, {
				...callbacks,
				onSuccess: (response, _stats, _context, details) => {
					const init = INIT_FILE.test(context.url);
					if (init && response.data instanceof ArrayBuffer && !isWholeInit(response.data)) {
						// Written by the conversion of a session that lives
						this.settled('alive', null);
						return;
					}
					// The whole wait, from the first request
					if (this.start) stats.loading.start = this.start;
					if (this.requests === 1) patience.onLate(false);
					if (init) patience.onInit();
					callbacks.onSuccess(response, stats, context, details);
				},
				onError: (response, _context, details) => {
					if (response.code === 404) this.settle(null);
					else callbacks.onError(response, context, details, stats);
				},
				onTimeout: (_stats, _context, details) => {
					const tell = () => callbacks.onTimeout(stats, context, details);
					// It began to come: a slow link, for hls.js
					if (stats.loading.first) tell();
					else this.settle(tell);
				},
			});
		}

		// otherwise: what to do when the playlist does not tell either
		private settle(otherwise: (() => void) | null): void {
			if (this.context) void patience.ask(this.context.url).then((answer) => this.settled(answer, otherwise));
		}

		private settled(answer: SessionAnswer, otherwise: (() => void) | null): void {
			if (!this.callbacks) return;
			if (answer === 'gone') patience.onGone();
			else if (answer === 'unknown' && otherwise) otherwise();
			else if (Date.now() - this.startedAt >= PATIENCE_MS) patience.onGaveUp();
			else {
				if (answer === 'alive') patience.onLate(true);
				this.timer = setTimeout(this.again, Math.max(0, this.askedAt + RETRY_GAP_MS - Date.now()));
			}
		}

		// A loader of hls.js serves once
		private readonly again = (): void => {
			this.timer = null;
			if (!this.callbacks) return;
			const {stats} = this;
			this.start = this.start || stats.loading.start;
			this.loader.destroy();
			this.loader = new Base(this.config);
			Object.assign(stats, {aborted: false, loaded: 0, total: 0});
			Object.assign(stats.loading, {start: 0, first: 0, end: 0});
			this.loader.stats = stats;
			this.request();
		};
	};
}
