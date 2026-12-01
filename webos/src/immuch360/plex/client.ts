// Immuch360: the HTTP client of the TV app's own Plex, for a TV whose page talks to Plex itself (a Samsung TV: no
// service runs beside the page there, features.ts plexDirect). Every request carries the app's X-Plex-* headers and the
// token in the X-Plex-Token header; no redirect is followed; an answer has a size cap and a time limit; the body of an
// error is never read. Errors are a PlexError with a code the screens turn into words (messages.ts): never the
// address, the token or the path, which this file keeps out of every message and log line.
//
// What a page cannot do and the Flutter app does (plex_client.dart): connect to the IP written in a plex.direct name
// without DNS, and read the server's certificate. The page asks the name itself, and the TV's engine checks the
// certificate against that name: only the server holding the wildcard of its hash answers (study of 29 November 2026,
// section 4.3). A token never goes over plain http: connect.ts keeps only https addresses.

import type {PlexServerBreaker} from './breaker';

/** What went wrong, in the words of the screens (messages.ts) */
export type PlexFailure =
	| 'unreachable'
	| 'stopped'
	| 'refused'
	| 'forbidden'
	| 'not_found'
	| 'status'
	| 'not_json'
	| 'too_large'
	| 'redirect'
	| 'other_server'
	| 'no_connection'
	| 'expired'
	| 'cancelled';

export class PlexError extends Error {
	readonly code: PlexFailure;
	readonly status: number | null;

	constructor(code: PlexFailure, status: number | null = null) {
		super(`Plex: ${code}${status ? ` (HTTP ${status})` : ''}`);
		this.code = code;
		this.status = status;
	}
}

export const isPlexError = (error: unknown): error is PlexError => error instanceof PlexError;

/** The part of a fetch Response the client reads */
export interface PlexResponse {
	status: number;
	headers: {get(name: string): string | null};
	text(): Promise<string>;
}

export interface PlexRequestInit {
	method: string;
	headers: Record<string, string>;
	signal?: AbortSignal;
	redirect?: 'manual';
	body?: string;
}

export type PlexFetch = (url: string, init: PlexRequestInit) => Promise<PlexResponse>;

/** The page's fetch, typed as the client reads it */
export const pageFetch: PlexFetch = (url, init) => fetch(url, init as RequestInit) as unknown as Promise<PlexResponse>;

/** Who the app says it is to Plex */
export interface PlexIdentity {
	clientId: string;
	version: string | null;
	/** "Samsung TV", "LG TV" */
	device: string;
	/**
	 * The platform name the server picks the transcoder's profile by. "Chrome" gets the Web profile (H.264 and AAC in
	 * HLS), which the LG app uses; the best name for a Samsung TV was never measured on a real server (study, 4.7)
	 */
	platform: string;
}

export const PLEX_PRODUCT = 'Immuch360';
export const PLEX_PLATFORM = 'Chrome';

/** The X-Plex-* headers of every request, the token only when given */
export function plexHeaders(identity: PlexIdentity, token?: string | null): Record<string, string> {
	const headers: Record<string, string> = {
		Accept: 'application/json',
		'X-Plex-Product': PLEX_PRODUCT,
		'X-Plex-Client-Identifier': identity.clientId,
		'X-Plex-Platform': identity.platform,
		'X-Plex-Device': identity.device,
		'X-Plex-Device-Name': `${PLEX_PRODUCT} on ${identity.device}`,
	};
	if (identity.version) headers['X-Plex-Version'] = identity.version;
	if (token) headers['X-Plex-Token'] = token;
	return headers;
}

export type QueryParams = Record<string, string | number | boolean | null | undefined>;

/** "a=1&b=two" of params, the empty ones left out, in the order given */
export function queryString(params: QueryParams | undefined): string {
	if (!params) return '';
	return Object.keys(params)
		.filter((key) => params[key] !== null && params[key] !== undefined && params[key] !== '')
		.map((key) => `${encodeURIComponent(key)}=${encodeURIComponent(String(params[key]))}`)
		.join('&');
}

/** base + path + query; path starts with "/" */
export function joinUrl(base: string, path: string, params?: QueryParams): string {
	const query = queryString(params);
	const trimmed = base.replace(/\/+$/, '');
	if (!query) return trimmed + path;
	return trimmed + path + (path.indexOf('?') >= 0 ? '&' : '?') + query;
}

export const DEFAULT_TIMEOUT_MS = 30000;
export const MAX_JSON_BYTES = 16 * 1024 * 1024;

export interface RequestOptions {
	timeoutMs?: number;
	signal?: AbortSignal;
	headers?: Record<string, string>;
	method?: string;
	/** Statuses that count as an answer to give back rather than an error (the PIN's 201) */
	expect?: number[];
	maxBytes?: number;
}

/** Whether a failure of fetch was the caller's own cancel */
const aborted = (signal?: AbortSignal): boolean => !!signal && signal.aborted;

/**
 * One request with a time limit, the caller's signal and the size cap; gives the body text. A network failure or no
 * answer in time is 'unreachable'; any answer out of expect is turned into its PlexError.
 */
export async function requestText(fetchFn: PlexFetch, url: string, headers: Record<string, string>, options: RequestOptions = {}): Promise<{status: number; text: string; bytes: number}> {
	const controller = typeof AbortController === 'undefined' ? null : new AbortController();
	const outer = options.signal;
	const onOuterAbort = () => controller?.abort();
	if (outer) {
		if (outer.aborted) throw new PlexError('cancelled');
		outer.addEventListener('abort', onOuterAbort);
	}
	let timedOut = false;
	const timer = setTimeout(() => {
		timedOut = true;
		controller?.abort();
	}, options.timeoutMs ?? DEFAULT_TIMEOUT_MS);
	try {
		let response: PlexResponse;
		try {
			response = await fetchFn(url, {method: options.method ?? 'GET', headers: {...headers, ...(options.headers || {})}, signal: controller?.signal, redirect: 'manual'});
		} catch {
			if (!timedOut && aborted(outer)) throw new PlexError('cancelled');
			throw new PlexError('unreachable');
		}
		const status = response.status;
		const expect = options.expect ?? [200];
		if (expect.indexOf(status) < 0) {
			if (status === 0 || (status >= 300 && status < 400)) throw new PlexError('redirect', status || null);
			if (status === 401) throw new PlexError('refused', status);
			if (status === 403) throw new PlexError('forbidden', status);
			if (status === 404 || status === 410) throw new PlexError('not_found', status);
			throw new PlexError('status', status);
		}
		const cap = options.maxBytes ?? MAX_JSON_BYTES;
		const length = Number(response.headers.get('content-length'));
		if (length > cap) throw new PlexError('too_large', status);
		let text: string;
		try {
			text = await response.text();
		} catch {
			if (!timedOut && aborted(outer)) throw new PlexError('cancelled');
			throw new PlexError('unreachable');
		}
		if (text.length > cap) throw new PlexError('too_large', status);
		// The bytes received: the length the server gave when the page may read it, else the length of the text (a
		// binary body decoded as UTF-8 comes out a little shorter)
		return {status, text, bytes: Number.isFinite(length) && length > 0 ? length : text.length};
	} finally {
		clearTimeout(timer);
		if (outer) outer.removeEventListener('abort', onOuterAbort);
	}
}

export function parseJson(text: string): unknown {
	if (!text) return null;
	try {
		return JSON.parse(text);
	} catch {
		throw new PlexError('not_json');
	}
}

/** A server of a source as the client reaches it: its chosen address and its own token */
export interface PlexTarget {
	base: string;
	token: string | null;
}

/** The requests to one Plex Media Server, through its breaker */
export class PlexServerClient {
	constructor(
		readonly target: PlexTarget,
		private readonly fetchFn: PlexFetch,
		readonly identity: PlexIdentity,
		readonly breaker: PlexServerBreaker | null = null
	) {}

	url(path: string, params?: QueryParams): string {
		return joinUrl(this.target.base, path, params);
	}

	/** One request through the breaker: an open breaker refuses at once, without the network */
	async text(path: string, params?: QueryParams, options: RequestOptions = {}): Promise<{status: number; text: string}> {
		const permit = this.breaker ? this.breaker.admit() : {isProbe: false};
		if (!permit) throw new PlexError(this.breaker?.everReached ? 'stopped' : 'unreachable');
		try {
			const answer = await requestText(this.fetchFn, this.url(path, params), plexHeaders(this.identity, this.target.token), options);
			this.breaker?.answered(permit);
			return answer;
		} catch (error) {
			const code = isPlexError(error) ? error.code : 'unreachable';
			if (code === 'cancelled') this.breaker?.released(permit);
			else if (code === 'unreachable') {
				const reachedBefore = !!this.breaker?.everReached;
				this.breaker?.failed(permit);
				throw new PlexError(reachedBefore ? 'stopped' : 'unreachable');
			} else this.breaker?.answered(permit);
			throw error;
		}
	}

	/** A timed read outside the breaker (the slow link measure): a slow answer or its time limit is not a server down */
	async measure(path: string, params?: QueryParams, options: RequestOptions = {}): Promise<{status: number; text: string; bytes: number}> {
		return requestText(this.fetchFn, this.url(path, params), plexHeaders(this.identity, this.target.token), options);
	}

	async json(path: string, params?: QueryParams, options: RequestOptions = {}): Promise<unknown> {
		const {text} = await this.text(path, params, options);
		return parseJson(text);
	}

	/** A request whose answer only matters for its status (PUT of the tracks, the timeline, the transcoder's stop) */
	async send(method: string, path: string, params?: QueryParams, options: RequestOptions = {}): Promise<number> {
		const {status} = await this.text(path, params, {...options, method, expect: options.expect ?? [200, 201, 204]});
		return status;
	}
}
