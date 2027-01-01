import {AuthMethod, type AuthConfig} from './types';
import {BODY_TIMEOUT_MS, PROBE_TIMEOUT_MS, classifyFailure, withTimeout, type FailureKind} from './network';

export class APIError extends Error {
	public status?: number;
	// Immuch360: why a request without an answer failed (no status then): offline, timeout, cors or unreachable
	public kind?: FailureKind;

	constructor(message: string, status?: number, kind?: FailureKind) {
		super(message);
		this.name = 'APIError';
		this.status = status;
		this.kind = kind;
	}
}

// Immuch360: an address as the browser writes it (the host in lower case, no default port), null when it is none
const parsed = (url: string): URL | null => {
	try {
		return new URL(url);
	} catch {
		return null;
	}
};

const isAbort = (error: unknown) => error instanceof Error && error.name === 'AbortError';

export class APIClient {
	private baseUrl: string;
	private authConfig: AuthConfig;

	constructor(config: AuthConfig) {
		let normalized = config.baseUrl.trim();
		normalized = normalized.replace(/\/+$/, '');
		if (!normalized.endsWith('/api')) {
			normalized = `${normalized}/api`;
		}

		this.baseUrl = normalized;
		this.authConfig = config;
	}

	private getHeaders(): HeadersInit {
		const headers: Record<string, string> = {
			'Content-Type': 'application/json',
			Accept: 'application/json',
		};
		switch (this.authConfig.method) {
			case AuthMethod.USER_CREDENTIALS:
				if (this.authConfig.accessToken) headers.Authorization = `Bearer ${this.authConfig.accessToken}`;
				break;
			case AuthMethod.API_KEY:
				headers['x-api-key'] = this.authConfig.apiKey;
				break;
		}
		return headers;
	}

	private getMediaAuthParam(): {name: string; value: string} {
		return this.authConfig.method === AuthMethod.USER_CREDENTIALS ? {name: 'sessionKey', value: this.authConfig.accessToken || ''} : {name: 'apiKey', value: this.authConfig.apiKey};
	}

	// Media URLs carry auth as a query param so <img>/<video> tags load them directly.
	private buildMediaUrl(path: string): string {
		const {name, value} = this.getMediaAuthParam();
		const sep = path.includes('?') ? '&' : '?';
		return `${this.baseUrl}${path}${sep}${name}=${value}`;
	}

	// Immuch360: the server's ping, which needs no sign in: what the no-cors probe of a failed request asks for
	private probeUrl(): string {
		return `${this.baseUrl}/server/ping`;
	}

	// Immuch360: the error of a request that got no answer, told apart (src/api/network.ts)
	private async failure(error: unknown, method: string, url: string): Promise<APIError> {
		const kind = await classifyFailure(error, this.probeUrl());
		console.error(`[API] ${method} ${url} failed without an answer (${kind}):`, error);
		return new APIError(`Network error (${kind}): ${error instanceof Error ? error.message : 'Unknown error'}`, undefined, kind);
	}

	// Immuch360: every request has 15 s (REQUEST_TIMEOUT_MS) for the server's answer, then BODY_TIMEOUT_MS for its body
	// (a slow remote link). The 15 s start at fetch(): a request the browser holds behind the six connections of a host
	// (thumbnails over HTTP/1.1) spends part of them waiting there
	public async fetch<T>(endpoint: string, options: RequestInit = {}): Promise<T> {
		const url = `${this.baseUrl}${endpoint}`;
		const method = options.method || 'GET';

		let text: string;
		try {
			text = await withTimeout(
				async (signal, answered) => {
					const response = await fetch(url, {
						...options,
						signal,
						headers: {...this.getHeaders(), ...options.headers},
					});
					answered();
					if (!response.ok) {
						console.error(`[API] ${method} ${url} failed with ${response.status}: ${response.statusText}`);
						throw new APIError(`API request failed: ${response.statusText}`, response.status);
					}
					return response.text();
				},
				{signal: options.signal, bodyTimeoutMs: BODY_TIMEOUT_MS},
			);
		} catch (error) {
			if (error instanceof APIError || (isAbort(error) && options.signal?.aborted)) throw error;
			throw await this.failure(error, method, url);
		}
		try {
			return text ? JSON.parse(text) : ({} as T);
		} catch (error) {
			// An answer that is not Immich's JSON (a web page at that address): the address is not an Immich server
			console.error(`[API] ${method} ${url} answered something other than JSON:`, error);
			throw new APIError(`Not an Immich answer: ${error instanceof Error ? error.message : 'Unknown error'}`, undefined, 'unreachable');
		}
	}

	// Immich v3 serves the unedited original (ignoring crops/rotations) unless edited=true.
	// Immuch360: 'fullsize' is the full-size picture the server generates (Image settings), the preview otherwise. The
	// cache key (the asset's thumbhash, as Immich's web app sends it in c) changes when the picture does, after an edit:
	// the TV then fetches the new one rather than the copy it kept (the server lets it keep them a day).
	public getThumbnailUrl(assetId: string, size: 'preview' | 'thumbnail' | 'fullsize' = 'thumbnail', cacheKey?: string | null): string {
		const key = cacheKey ? `&c=${encodeURIComponent(cacheKey)}` : '';
		return this.buildMediaUrl(`/assets/${assetId}/thumbnail?size=${size}&edited=true${key}`);
	}

	public getFaceThumbnailUrl(personId: string): string {
		return this.buildMediaUrl(`/people/${personId}/thumbnail`);
	}

	public getVideoPlaybackUrl(assetId: string): string {
		return this.buildMediaUrl(`/assets/${assetId}/video/playback`);
	}

	// Immuch360: the main playlist of the stream the server converts while it plays (Immich 3.0.0 and later), without the
	// key: the player asks for it, as for every address the playlists hold, through authorizeMediaUrl
	public getRealtimePlaylistUrl(assetId: string): string {
		return `${this.baseUrl}/assets/${assetId}/video/stream/main.m3u8`;
	}

	// Immuch360: an address of this server with the key in its query, which the relative addresses of a playlist lose. The
	// address of another server never gets the key.
	// The player resolves those addresses against the browser's own form of the server's, which is not always the one that
	// was typed ("http://NAS:2283", "https://photos.example.com:443"): both are compared in that form. A server typed with
	// http that answers from https (a proxy that redirects, on the usual ports) is the same one; any other redirection
	// leaves the key out, and the original plays.
	private isOwnUrl(url: string): boolean {
		const own = parsed(`${this.baseUrl}/`);
		const asked = parsed(url);
		if (!own || !asked || asked.pathname.indexOf(own.pathname) !== 0) return false;
		if (asked.protocol === own.protocol && asked.host === own.host) return true;
		return own.protocol === 'http:' && asked.protocol === 'https:' && own.port === '' && asked.port === '' && asked.hostname === own.hostname;
	}

	public authorizeMediaUrl(url: string): string {
		if (!this.isOwnUrl(url)) return url;
		const {name, value} = this.getMediaAuthParam();
		if (new RegExp(`[?&]${name}=`).test(url)) return url;
		return `${url}${url.includes('?') ? '&' : '?'}${name}=${encodeURIComponent(value)}`;
	}

	// Immuch360: ends a session of that stream: the server stops converting and deletes its files. It does so by itself
	// after 5 minutes without a request, so a failure here is let go. Sent also while the page closes (keepalive), which
	// the engines before Chromium 81 (Tizen 5.5 and 6.0) refuse at once for a DELETE: then as a plain request.
	public async endRealtimeSession(assetId: string, sessionId: string): Promise<void> {
		const url = this.authorizeMediaUrl(`${this.baseUrl}/assets/${assetId}/video/stream/${sessionId}`);
		try {
			await fetch(url, {method: 'DELETE', keepalive: true}).catch(() => fetch(url, {method: 'DELETE'}));
		} catch {
			// the server ends it
		}
	}

	// Immuch360: the original file, whose head holds the XMP packet of a panorama made on a computer
	public getOriginalUrl(assetId: string): string {
		return this.buildMediaUrl(`/assets/${assetId}/original`);
	}

	// Immuch360: the length of a media file as the server announces it to a HEAD request (credentials in the query, as for
	// <video>, so no CORS preflight), null when it does not say, answers an error, or does not answer within timeoutMs.
	// Never throws.
	public async mediaLength(url: string, timeoutMs = PROBE_TIMEOUT_MS): Promise<number | null> {
		try {
			const response = await withTimeout(
				async (signal, answered) => {
					const answer = await fetch(url, {method: 'HEAD', signal});
					answered();
					return answer;
				},
				{timeoutMs},
			);
			if (!response.ok) return null;
			const length = Number(response.headers.get('content-length'));
			return Number.isFinite(length) && length > 0 ? length : null;
		} catch {
			return null;
		}
	}

	// Immuch360: the server address the account was added with, /api included
	public getBaseUrl(): string {
		return this.baseUrl;
	}

	// Immuch360: the first [length] bytes of a media URL (credentials in the query), read from the answer as it comes and
	// the rest left unread: a Range header would need a CORS preflight. Null when the answer is an error, has no body to
	// read as it comes (an engine without fetch streams), does not come within timeoutMs or is no longer wanted (signal).
	// Never throws. The time limit and the signal end the promise themselves: the fetch of Chromium 53 (webOS 4) does
	// not listen to the AbortController of src/polyfills.ts, so aborting alone would leave it waiting.
	public fetchMediaHead(url: string, length: number, signal?: AbortSignal, timeoutMs = PROBE_TIMEOUT_MS): Promise<Uint8Array | null> {
		const controller = typeof AbortController === 'undefined' ? null : new AbortController();
		let reader: ReadableStreamDefaultReader<Uint8Array> | null = null;
		let finished = false;
		const letGo = (body: {cancel: () => Promise<void>} | null) => {
			try {
				body?.cancel().catch(() => {});
			} catch {
				// Nothing more to let go
			}
		};
		return new Promise<Uint8Array | null>((resolve) => {
			let timer: ReturnType<typeof setTimeout> | null = null;
			const finish = (head: Uint8Array | null) => {
				if (finished) return;
				finished = true;
				if (timer !== null) clearTimeout(timer);
				signal?.removeEventListener('abort', giveUp);
				controller?.abort();
				letGo(reader);
				resolve(head);
			};
			const giveUp = () => finish(null);
			if (signal?.aborted) {
				giveUp();
				return;
			}
			signal?.addEventListener('abort', giveUp);
			timer = setTimeout(giveUp, timeoutMs);
			(async () => {
				const response = await fetch(url, controller ? {signal: controller.signal} : undefined);
				const body = response.ok && response.body && typeof response.body.getReader === 'function' ? response.body : null;
				if (finished || !body) {
					// An answer that came too late, or one that cannot be read as it comes: its body is not downloaded
					if (response.body && typeof response.body.cancel === 'function') letGo(response.body);
					return null;
				}
				reader = body.getReader();
				const head = new Uint8Array(length);
				let filled = 0;
				while (filled < length && !finished) {
					const {done, value} = await reader.read();
					if (done || !value) break;
					const take = Math.min(value.length, length - filled);
					head.set(value.subarray(0, take), filled);
					filled += take;
				}
				return head.subarray(0, filled);
			})().then(finish, giveUp);
		});
	}

	// Immuch360: the bytes of a media URL (credentials in the query, as for <img>), for the WebGL sphere, which needs
	// pixels of the app's own origin. No header is added, so the request needs no CORS preflight.
	public async fetchMediaBytes(url: string, signal?: AbortSignal): Promise<ArrayBuffer> {
		// The 15 s run until the answer comes; a large photo then takes the time its download needs
		let response: Response;
		try {
			response = await withTimeout(
				async (timedSignal, answered) => {
					const answer = await fetch(url, {signal: timedSignal});
					answered();
					return answer;
				},
				{signal},
			);
		} catch (error) {
			if (isAbort(error) && signal?.aborted) throw error;
			throw await this.failure(error, 'GET', url.replace(/(sessionKey|apiKey)=[^&]*/, '$1=…'));
		}
		if (!response.ok) throw new APIError(`API request failed: ${response.statusText}`, response.status);
		return response.arrayBuffer();
	}
}
