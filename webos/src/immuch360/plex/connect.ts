// Immuch360: how the TV reaches a Plex server. The addresses come from plex.tv (the account's resources) or are typed;
// only https ones are kept (the token never goes in clear, the Flutter app's rule), IPv6 left out; they are tried in
// order, at home first, then outside home, the relay last, each within its own time limit, and the first that answers
// /identity with the server's machine identifier wins and is remembered with the source. When the remembered one
// stops answering, the others are tried again once (reconnect).
//
// Ports: plex_pairing.dart (parsePlexAddress), plex_token.dart (parsePastedPlexToken), plex_direct.dart
// (plex.direct names), plex_tv_auth.dart (connectPlexTvServer), the LG bridge's plex.js (parseDirectHost).

import {PlexError, joinUrl, parseJson, plexHeaders, requestText, type PlexFetch, type PlexIdentity} from './client';
import type {PlexTvConnection} from './plextv';

/** A connection kept with the source */
export interface PlexConnection {
	uri: string;
	local: boolean;
	relay: boolean;
}

/** {address, hash} of a plex.direct host name "a-b-c-d.<hash>.plex.direct", null for any other name */
export function parseDirectHost(host: string | null | undefined): {address: string; hash: string} | null {
	const match = /^(\d{1,3})-(\d{1,3})-(\d{1,3})-(\d{1,3})\.([0-9a-f]{32})\.plex\.direct\.?$/.exec(String(host || '').toLowerCase());
	if (!match) return null;
	const octets = match.slice(1, 5);
	if (octets.some((o) => Number(o) > 255 || (o.length > 1 && o[0] === '0'))) return null;
	return {address: octets.join('.'), hash: match[5]!};
}

/** The plex.direct name of an IPv4 address for a hash */
export const directHost = (address: string, hash: string): string => `${address.replace(/\./g, '-')}.${hash}.plex.direct`;

/** scheme, host and port of an absolute http(s) URL, null for anything else (no URL parser needed on Chromium 69) */
export function splitUrl(text: string): {scheme: 'http' | 'https'; host: string; port: number | null; rest: string} | null {
	const match = /^(https?):\/\/(\[[^\]]*\]|[^/:?#]+)(?::(\d+))?([/?#].*)?$/i.exec(text.trim());
	if (!match) return null;
	const port = match[3] ? Number(match[3]) : null;
	if (port !== null && (port <= 0 || port > 65535)) return null;
	return {scheme: match[1]!.toLowerCase() as 'http' | 'https', host: match[2]!.toLowerCase(), port, rest: match[4] || ''};
}

const IPV4 = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/;
const isIpv4 = (host: string): boolean => IPV4.test(host) && host.split('.').every((o) => Number(o) <= 255);

/** The connections of a server the app may use, in the order it tries them: https only, no IPv6 */
export function usableConnections(connections: PlexTvConnection[]): PlexConnection[] {
	return connections
		.filter((c) => !c.ipv6)
		.filter((c) => {
			const url = splitUrl(c.uri);
			return !!url && url.scheme === 'https' && !url.host.startsWith('[');
		})
		.map((c) => ({uri: c.uri.replace(/\/+$/, ''), local: c.local, relay: c.relay}));
}

export type TokenKind = 'legacy' | 'jwt' | 'unknown';

export interface PastedToken {
	token: string;
	kind: TokenKind;
	/** The "exp" of a JSON Web Token, in ms, null when it has none */
	expires: number | null;
}

const LEGACY_TOKEN = /^[A-Za-z0-9_-]{16,64}$/;

function decodeBase64Url(part: string): unknown {
	try {
		const base64 = part.replace(/-/g, '+').replace(/_/g, '/');
		const padded = base64 + '==='.slice((base64.length + 3) % 4);
		return JSON.parse(decodeURIComponent(escape(atob(padded))));
	} catch {
		return null;
	}
}

/** What was typed in the token field: legacy, JWT (its exp read), or unknown; null for nothing */
export function parseToken(text: string): PastedToken | null {
	let token = text.replace(/\s+/g, '');
	const parameter = /[?&#]X-Plex-Token=([^&#]*)/i.exec(token);
	if (parameter) {
		try {
			token = decodeURIComponent(parameter[1]!);
		} catch {
			token = parameter[1]!;
		}
	} else if (token.indexOf('://') >= 0) return null;
	if (!token) return null;
	if (LEGACY_TOKEN.test(token)) return {token, kind: 'legacy', expires: null};
	const parts = token.split('.');
	if (parts.length === 3 && parts.every((p) => /^[A-Za-z0-9_-]+$/.test(p))) {
		const header = decodeBase64Url(parts[0]!) as {alg?: unknown} | null;
		if (header && typeof header.alg === 'string') {
			const payload = decodeBase64Url(parts[1]!) as {exp?: unknown} | null;
			const exp = payload && typeof payload.exp === 'number' ? payload.exp * 1000 : null;
			return {token, kind: 'jwt', expires: exp};
		}
	}
	return {token, kind: 'unknown', expires: null};
}

export type AddressProblem = 'empty' | 'invalid' | 'ipv6';

/** What was typed in the address field */
export interface TypedAddress {
	/** An IPv4 address or a name; the address written in a plex.direct name */
	host: string;
	port: number | null;
	hash: string | null;
	/** The token of a whole "View XML" address */
	token: PastedToken | null;
}

const HOST_NAME = /^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*\.?$/i;

/** Reads an address: a plex.direct URL, IP[:port], name[:port], or the whole "View XML" address and its token */
export function parseAddress(text: string): TypedAddress | AddressProblem {
	const trimmed = text.trim();
	if (!trimmed) return 'empty';
	let host: string;
	let port: number | null = null;
	let token: PastedToken | null = null;
	if (trimmed.indexOf('://') >= 0) {
		const url = splitUrl(trimmed);
		if (!url) return 'invalid';
		if (url.host.startsWith('[')) return 'ipv6';
		host = url.host;
		port = url.port;
		if (/x-plex-token=/i.test(trimmed)) token = parseToken(trimmed);
	} else {
		const withoutPath = trimmed.split('/')[0]!;
		if (withoutPath.startsWith('[') || withoutPath.split(':').length > 2) return 'ipv6';
		const colon = withoutPath.lastIndexOf(':');
		host = (colon < 0 ? withoutPath : withoutPath.slice(0, colon)).toLowerCase();
		if (colon >= 0) {
			const value = withoutPath.slice(colon + 1);
			if (!/^\d+$/.test(value)) return 'invalid';
			port = Number(value);
			if (port <= 0 || port > 65535) return 'invalid';
		}
	}
	const named = parseDirectHost(host);
	if (named) return {host: named.address, port, hash: named.hash, token};
	if (!isIpv4(host) && !HOST_NAME.test(host)) return 'invalid';
	return {host, port, hash: null, token};
}

/** The https address of a typed server: its plex.direct name when the hash is known, else the name typed */
export function typedUri(address: TypedAddress): string | null {
	const port = address.port ?? 32400;
	if (address.hash && isIpv4(address.host)) return `https://${directHost(address.host, address.hash)}:${port}`;
	// A bare IP has no certificate the TV accepts: its plex.direct name comes from plex.tv (findTypedServer)
	if (isIpv4(address.host)) return null;
	return `https://${address.host}:${port}`;
}

/** What /identity tells */
export interface PlexIdentityAnswer {
	machineId: string;
	version: string | null;
	claimed: boolean | null;
}

export function parseIdentity(json: unknown): PlexIdentityAnswer {
	const c = json && typeof json === 'object' ? (json as {MediaContainer?: Record<string, unknown>}).MediaContainer : null;
	const id = c && typeof c.machineIdentifier === 'string' ? c.machineIdentifier.toLowerCase() : '';
	if (!id) throw new PlexError('not_json');
	return {machineId: id, version: typeof c!.version === 'string' ? (c!.version as string) : null, claimed: c!.claimed === undefined ? null : !!c!.claimed};
}

/** The time a connection has to answer: short at home, longer outside (Flutter: 2.5 s and 15 s of connect alone) */
export const LOCAL_TIMEOUT_MS = 5000;
export const REMOTE_TIMEOUT_MS = 15000;

export interface ConnectOptions {
	fetch: PlexFetch;
	identity: PlexIdentity;
	/** The machine identifier the server must have; null to take whoever answers (a typed address before its look up) */
	machineId: string | null;
	token: string | null;
	signal?: AbortSignal;
	/** For the tests: the time limits */
	localTimeoutMs?: number;
	remoteTimeoutMs?: number;
}

export interface Connected {
	connection: PlexConnection;
	identity: PlexIdentityAnswer;
}

/** How long the addresses outside home wait for those at home before they are tried too (Flutter: 400 ms) */
export const OUTSIDE_HEAD_START_MS = 400;

/**
 * The first of connections that answers /identity with the expected machine identifier. Those at home are tried in
 * their order first; those outside home (the relay last) start OUTSIDE_HEAD_START_MS later, or at once when the ones
 * at home all failed, as the Flutter app races them (plex_direct.dart): a TV away from home does not wait for every
 * address at home to time out, and one at home still wins when it answers within that head start. A connection that
 * answered first stops the others. Throws the failure of the last one tried: 'other_server' when another server
 * answered, 'unreachable' when none did, 'no_connection' when there was none to try.
 */
export async function connectServer(connections: PlexConnection[], options: ConnectOptions): Promise<Connected> {
	const unique = connections.filter((c, i) => connections.findIndex((o) => o.uri === c.uri) === i);
	if (!unique.length) throw new PlexError('no_connection');
	if (options.signal?.aborted) throw new PlexError('cancelled');
	const home = unique.filter((c) => c.local && !c.relay);
	const outside = unique.filter((c) => !c.local && !c.relay).concat(unique.filter((c) => c.relay));
	const stop = typeof AbortController === 'undefined' ? null : new AbortController();
	const onOuterAbort = () => stop?.abort();
	options.signal?.addEventListener('abort', onOuterAbort);
	// In an object: the chains write them while the other awaits
	const race: {won: Connected | null; last: {error: PlexError; order: number} | null} = {won: null, last: null};
	const fail = (error: PlexError, order: number) => {
		// The failure of the connection latest in the order of the list is the one told, as a sequence would tell it
		if (!race.last || order >= race.last.order) race.last = {error, order};
	};
	const tryChain = async (chain: PlexConnection[]): Promise<void> => {
		for (const connection of chain) {
			if (race.won || options.signal?.aborted) return;
			const order = unique.indexOf(connection);
			try {
				const timeoutMs = connection.local ? (options.localTimeoutMs ?? LOCAL_TIMEOUT_MS) : (options.remoteTimeoutMs ?? REMOTE_TIMEOUT_MS);
				const {text} = await requestText(options.fetch, joinUrl(connection.uri, '/identity'), plexHeaders(options.identity, options.token), {timeoutMs, signal: stop?.signal ?? options.signal});
				if (race.won) return;
				const identity = parseIdentity(parseJson(text));
				if (options.machineId && identity.machineId !== options.machineId.toLowerCase()) {
					fail(new PlexError('other_server'), order);
					continue;
				}
				race.won = {connection, identity};
				stop?.abort();
				return;
			} catch (error) {
				if (race.won) return;
				const failure = error instanceof PlexError ? error : new PlexError('unreachable');
				if (failure.code === 'cancelled') {
					if (options.signal?.aborted) return;
					continue;
				}
				fail(failure, order);
			}
		}
	};
	try {
		let homeDone = !home.length;
		let wake: (() => void) | null = null;
		const homeRun = tryChain(home).then(() => {
			homeDone = true;
			wake?.();
		});
		const outsideRun = outside.length
			? new Promise<void>((resolve) => {
					if (homeDone) {
						resolve();
						return;
					}
					const timer = setTimeout(resolve, home.length ? OUTSIDE_HEAD_START_MS : 0);
					wake = () => {
						clearTimeout(timer);
						resolve();
					};
				}).then(() => (race.won ? undefined : tryChain(outside)))
			: Promise.resolve();
		await Promise.all([homeRun, outsideRun]);
	} finally {
		options.signal?.removeEventListener('abort', onOuterAbort);
	}
	if (race.won) return race.won;
	if (options.signal?.aborted) throw new PlexError('cancelled');
	throw race.last?.error ?? new PlexError('unreachable');
}

/** An IPv4 address reachable from the internet: not private, loopback, link local, carrier shared, multicast, 0/8 */
export function isPublicIpv4(text: string | null | undefined): boolean {
	const host = String(text || '');
	if (!isIpv4(host)) return false;
	const [a, b] = host.split('.').map(Number) as [number, number];
	return !(a === 0 || a === 10 || a === 127 || (a === 100 && b >= 64 && b < 128) || (a === 169 && b === 254) || (a === 172 && b >= 16 && b < 32) || (a === 192 && b === 168) || a >= 224);
}

/** A private IPv4 address of a home network (10/8, 172.16/12, 192.168/16) */
export function isPrivateIpv4(text: string | null | undefined): boolean {
	const host = String(text || '');
	if (!isIpv4(host)) return false;
	const [a, b] = host.split('.').map(Number) as [number, number];
	return a === 10 || (a === 172 && b >= 16 && b < 32) || (a === 192 && b === 168);
}

const isPort = (port: unknown): port is number => typeof port === 'number' && Number.isInteger(port) && port > 0 && port < 65536;
const portOf = (value: unknown): number | null => {
	const n = typeof value === 'number' ? value : typeof value === 'string' && /^\d+$/.test(value) ? Number(value) : NaN;
	return isPort(n) ? n : null;
};

/** What /myplex/account tells of the address outside home (under MyPlex; under MediaContainer in older versions) */
export interface PlexAccountAddress {
	publicAddress: string | null;
	publicPort: number | null;
	/** "mapped", "unknown", "failed"...: whether the server could open its port on the router */
	mappingState: string | null;
}

export function parseAccountAddress(json: unknown): PlexAccountAddress | null {
	const root = json && typeof json === 'object' ? (json as Record<string, unknown>) : null;
	const account = root ? (root.MyPlex ?? root.MediaContainer) : null;
	if (!account || typeof account !== 'object') return null;
	const a = account as Record<string, unknown>;
	return {
		publicAddress: typeof a.publicAddress === 'string' && a.publicAddress ? a.publicAddress : null,
		publicPort: portOf(a.publicPort),
		mappingState: typeof a.mappingState === 'string' && a.mappingState ? a.mappingState : null,
	};
}

/** What /:/prefs tells of it: the port forwarded by hand, and a plex.direct address of this hash among the custom ones */
export interface PlexPrefsAddress {
	manualPort: number | null;
	customHost: string | null;
	customPort: number | null;
}

export function parsePrefsAddress(json: unknown, hash: string | null): PlexPrefsAddress {
	const settings: Record<string, unknown> = {};
	const c = json && typeof json === 'object' ? (json as {MediaContainer?: {Setting?: unknown}}).MediaContainer : null;
	if (c && Array.isArray(c.Setting)) {
		for (const s of c.Setting) {
			if (s && typeof s === 'object' && typeof (s as {id?: unknown}).id === 'string') settings[(s as {id: string}).id] = (s as {value?: unknown}).value;
		}
	}
	const mode = settings.ManualPortMappingMode;
	const manual = mode === true || mode === 1 || mode === '1' || mode === 'true';
	const port = portOf(settings.ManualPortMappingPort);
	let customHost: string | null = null;
	let customPort: number | null = null;
	const custom = settings.customConnections;
	if (typeof custom === 'string' && hash) {
		for (const text of custom.split(',')) {
			const url = splitUrl(text.trim());
			const target = url && url.scheme === 'https' ? parseDirectHost(url.host) : null;
			if (target && target.hash === hash && url!.port) {
				customHost = target.address;
				customPort = url!.port;
				break;
			}
		}
	}
	return {manualPort: manual ? port : null, customHost, customPort};
}

/** The address outside home a server tells of itself, learned at home and kept with the source */
export interface LearnedAddress {
	host: string;
	port: number;
	mapping: string | null;
	/** When it was learned (Date.now()) */
	at: number;
}

/** The public IPv4 of /myplex/account with its port (or the one forwarded by hand), else a custom plex.direct one */
export function publicAddressOf(account: PlexAccountAddress | null, prefs: PlexPrefsAddress | null): {host: string; port: number; mapping: string | null} | null {
	const address = account?.publicAddress ?? null;
	const port = account?.publicPort ?? prefs?.manualPort ?? null;
	if (address && isPublicIpv4(address) && isPort(port)) return {host: address, port, mapping: account?.mappingState ?? null};
	if (prefs?.customHost && isPublicIpv4(prefs.customHost) && isPort(prefs.customPort)) return {host: prefs.customHost, port: prefs.customPort, mapping: account?.mappingState ?? null};
	return null;
}

/** The connection outside home of a public IPv4 and its port, through its plex.direct name; null without the hash */
export function outsideConnection(host: string, port: number, hash: string | null | undefined): PlexConnection | null {
	if (!hash || !isIpv4(host) || !isPort(port)) return null;
	return {uri: `https://${directHost(host, hash)}:${port}`, local: false, relay: false};
}

/** What is wrong with an address outside home typed: null when it can be used (an IPv4; a name cannot, row A21) */
export function outsideAddressProblem(host: string, port: string): 'name' | 'invalid' | 'port' | null {
	const h = host.trim();
	if (!h) return null;
	if (!isIpv4(h)) return HOST_NAME.test(h) ? 'name' : 'invalid';
	if (port.trim() && portOf(port.trim()) === null) return 'port';
	return null;
}

export {portOf as parsePort};

/** The remembered connection first, then the others in their order */
export function withRememberedFirst(connections: PlexConnection[], remembered: string | null | undefined): PlexConnection[] {
	if (!remembered) return connections;
	const first = connections.filter((c) => c.uri === remembered);
	return first.concat(connections.filter((c) => c.uri !== remembered));
}
