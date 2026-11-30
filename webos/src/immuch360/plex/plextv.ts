// Immuch360: "Sign in with Plex" on the TV, in the page: plex.tv gives a PIN, the user types its 4 characters on
// plex.tv/link with a phone or a computer (or scans the QR code of that page), the page asks plex.tv every 2 s until
// the PIN is linked and reads the account token, then the account's servers with their own tokens and addresses. The
// account token is dropped once the list is read: only the chosen server's own token is kept. A port of
// mobile/lib/infrastructure/network/plex/plex_tv_auth.dart (short PIN, as the Android TV app) and of the LG bridge's
// plextv.js, over the page's fetch.

import {PlexError, parseJson, plexHeaders, requestText, type PlexFetch, type PlexIdentity} from './client';

/** Where plex.tv answers; the end to end test points them at its fake (plexEndpoints) */
export interface PlexTvEndpoints {
	plexTv: string;
	clients: string;
}

export const PLEX_TV_ENDPOINTS: PlexTvEndpoints = {plexTv: 'https://plex.tv', clients: 'https://clients.plex.tv'};

/** The page where the code is typed, and the content of the QR code (it does not hold the code) */
export const PLEX_LINK_URL = 'https://plex.tv/link';

/**
 * The bases the app calls: plex.tv, or the fake plex.tv of the end to end test (tizen/test/e2e), which a script of the
 * test sets on the page before the app loads. Nothing of the app sets it.
 */
export function plexEndpoints(): PlexTvEndpoints {
	const injected = typeof window === 'undefined' ? null : (window as unknown as {__immuch360PlexTv?: Partial<PlexTvEndpoints>}).__immuch360PlexTv;
	if (injected && typeof injected.plexTv === 'string' && typeof injected.clients === 'string') return {plexTv: injected.plexTv, clients: injected.clients};
	return PLEX_TV_ENDPOINTS;
}

export interface PlexTvPin {
	id: number;
	code: string;
	/** On the clock of this TV, from expiresIn (a TV with a wrong clock still waits the right time) */
	expiresAt: number;
}

/** The PIN of an answer to POST /pins received at now; null when it is not one */
export function parsePin(json: unknown, now: number): PlexTvPin | null {
	if (!json || typeof json !== 'object') return null;
	const {id, code, expiresIn} = json as {id?: unknown; code?: unknown; expiresIn?: unknown};
	if (typeof id !== 'number' || !Number.isFinite(id) || typeof code !== 'string' || !code) return null;
	const seconds = typeof expiresIn === 'number' && expiresIn > 0 ? expiresIn : 900;
	return {id, code, expiresAt: now + seconds * 1000};
}

/** The account token of an answer to GET /pins/{id}, null while the code was not typed */
export function pinToken(json: unknown): string | null {
	if (!json || typeof json !== 'object') return null;
	const token = (json as {authToken?: unknown}).authToken;
	return typeof token === 'string' && token.trim() ? token.trim() : null;
}

export interface PlexTvConnection {
	uri: string;
	local: boolean;
	relay: boolean;
	ipv6: boolean;
}

export interface PlexTvServer {
	name: string;
	/** The server's machine identifier, as its /identity tells */
	machineId: string;
	owned: boolean;
	accessToken: string | null;
	/** In the order they are tried: local, then remote, the relay last */
	connections: PlexTvConnection[];
}

const flag = (value: unknown): boolean => value === true || value === 1 || value === '1' || value === 'true';

/** Local first, then the other direct ones, the relay last, each kind in plex.tv's order; IPv6 left out */
export function orderConnections(connections: PlexTvConnection[]): PlexTvConnection[] {
	const rank = (c: PlexTvConnection) => (c.local ? 0 : c.relay ? 2 : 1);
	return connections
		.filter((c) => !c.ipv6)
		.map((c, i) => ({c, i}))
		.sort((a, b) => rank(a.c) - rank(b.c) || a.i - b.i)
		.map(({c}) => c);
}

/** The Plex Media Servers of an answer to GET /resources, owned ones first, then by name */
export function parseResources(json: unknown): PlexTvServer[] {
	if (!Array.isArray(json)) throw new PlexError('not_json');
	const servers: PlexTvServer[] = [];
	for (const item of json) {
		if (!item || typeof item !== 'object') continue;
		const r = item as Record<string, unknown>;
		const provides = typeof r.provides === 'string' ? r.provides.split(',').map((p) => p.trim()) : [];
		const id = typeof r.clientIdentifier === 'string' ? r.clientIdentifier : '';
		if (provides.indexOf('server') < 0 || !id) continue;
		const connections: PlexTvConnection[] = [];
		if (Array.isArray(r.connections)) {
			for (const c of r.connections) {
				if (!c || typeof c !== 'object' || typeof (c as {uri?: unknown}).uri !== 'string') continue;
				const conn = c as Record<string, unknown>;
				connections.push({uri: conn.uri as string, local: flag(conn.local), relay: flag(conn.relay), ipv6: flag(conn.IPv6)});
			}
		}
		const name = typeof r.name === 'string' && r.name.trim() ? r.name.trim() : id;
		const token = typeof r.accessToken === 'string' && r.accessToken ? r.accessToken : null;
		servers.push({name, machineId: id.toLowerCase(), owned: flag(r.owned), accessToken: token, connections: orderConnections(connections)});
	}
	return servers.sort((a, b) => (a.owned !== b.owned ? (a.owned ? -1 : 1) : a.name.toLowerCase() < b.name.toLowerCase() ? -1 : a.name.toLowerCase() > b.name.toLowerCase() ? 1 : 0));
}

const PLEX_TV_TIMEOUT_MS = 15000;
const PLEX_TV_MAX_BYTES = 4 * 1024 * 1024;

export class PlexTv {
	constructor(
		private readonly fetchFn: PlexFetch,
		private readonly identity: PlexIdentity,
		private readonly endpoints: PlexTvEndpoints = plexEndpoints(),
		private readonly now: () => number = () => Date.now()
	) {}

	private async call(url: string, method: string, token: string | null, expect: number[] = [200]): Promise<unknown> {
		const headers = plexHeaders(this.identity, token);
		if (method === 'POST') headers['Content-Type'] = 'application/x-www-form-urlencoded';
		const {text} = await requestText(this.fetchFn, url, headers, {method, expect, timeoutMs: PLEX_TV_TIMEOUT_MS, maxBytes: PLEX_TV_MAX_BYTES});
		return parseJson(text);
	}

	/** A new short PIN, for plex.tv/link */
	async requestPin(): Promise<PlexTvPin> {
		const pin = parsePin(await this.call(`${this.endpoints.plexTv}/api/v2/pins`, 'POST', null, [200, 201]), this.now());
		if (!pin) throw new PlexError('not_json');
		return pin;
	}

	/** The account token once the code was typed, null until then; PlexError 'expired' once plex.tv forgot the PIN */
	async checkPin(pin: PlexTvPin): Promise<string | null> {
		try {
			return pinToken(await this.call(`${this.endpoints.plexTv}/api/v2/pins/${pin.id}`, 'GET', null));
		} catch (error) {
			if (error instanceof PlexError && error.code === 'not_found') throw new PlexError('expired', 404);
			throw error;
		}
	}

	/** The servers the account token reaches, with their https connections and the relay */
	async servers(accountToken: string): Promise<PlexTvServer[]> {
		return parseResources(await this.call(`${this.endpoints.clients}/api/v2/resources?includeHttps=1&includeRelay=1&includeIPv6=0`, 'GET', accountToken));
	}
}

/** Where the sign in stands */
export type SignInState =
	| {kind: 'requesting'}
	| {kind: 'waiting'; pin: PlexTvPin}
	| {kind: 'authorised'; token: string}
	| {kind: 'expired'}
	| {kind: 'failed'; error: PlexError};

/** A failure that may pass by itself: the network, plex.tv too busy or down for a moment */
export const isTransient = (error: PlexError): boolean => error.code === 'unreachable' || error.status === 429 || (error.status ?? 0) >= 500;

export interface SignInTimers {
	setTimeout: (run: () => void, ms: number) => unknown;
	clearTimeout: (handle: unknown) => void;
}

export const PIN_POLL_MS = 2000;
export const PIN_MAX_TRANSIENT_ERRORS = 3;

/**
 * Asks for a PIN, then asks plex.tv every PIN_POLL_MS whether it was linked, until it was ('authorised'), the PIN
 * ended ('expired') or plex.tv cannot be used ('failed', a passing failure only after PIN_MAX_TRANSIENT_ERRORS in a
 * row). onState gets each state; the returned function stops the questions.
 */
export function signIn(
	plexTv: PlexTv,
	onState: (state: SignInState) => void,
	{now = () => Date.now(), timers = {setTimeout: (run, ms) => setTimeout(run, ms), clearTimeout: (h) => clearTimeout(h as ReturnType<typeof setTimeout>)} as SignInTimers} = {}
): () => void {
	let stopped = false;
	let timer: unknown = null;
	const emit = (state: SignInState) => {
		if (!stopped) onState(state);
	};
	const run = async () => {
		emit({kind: 'requesting'});
		let pin: PlexTvPin;
		try {
			pin = await plexTv.requestPin();
		} catch (error) {
			emit({kind: 'failed', error: error instanceof PlexError ? error : new PlexError('unreachable')});
			return;
		}
		emit({kind: 'waiting', pin});
		let errors = 0;
		const ask = async () => {
			timer = null;
			if (stopped) return;
			if (now() >= pin.expiresAt) {
				emit({kind: 'expired'});
				return;
			}
			try {
				const token = await plexTv.checkPin(pin);
				errors = 0;
				if (token) {
					emit({kind: 'authorised', token});
					return;
				}
			} catch (error) {
				const failure = error instanceof PlexError ? error : new PlexError('unreachable');
				if (failure.code === 'expired') {
					emit({kind: 'expired'});
					return;
				}
				errors += 1;
				if (!isTransient(failure) || errors >= PIN_MAX_TRANSIENT_ERRORS) {
					emit({kind: 'failed', error: failure});
					return;
				}
			}
			if (!stopped) timer = timers.setTimeout(() => void ask(), PIN_POLL_MS);
		};
		if (!stopped) timer = timers.setTimeout(() => void ask(), PIN_POLL_MS);
	};
	void run();
	return () => {
		stopped = true;
		if (timer !== null) timers.clearTimeout(timer);
		timer = null;
	};
}
