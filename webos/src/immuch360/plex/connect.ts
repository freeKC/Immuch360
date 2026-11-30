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

/**
 * The first of connections that answers /identity with the expected machine identifier, tried in their order. Throws
 * the failure of the last one tried: 'other_server' when another server answered, 'unreachable' when none did,
 * 'no_connection' when there was none to try.
 */
export async function connectServer(connections: PlexConnection[], options: ConnectOptions): Promise<Connected> {
	if (!connections.length) throw new PlexError('no_connection');
	let last: PlexError = new PlexError('unreachable');
	const tried = new Set<string>();
	for (const connection of connections) {
		if (tried.has(connection.uri)) continue;
		tried.add(connection.uri);
		if (options.signal?.aborted) throw new PlexError('cancelled');
		try {
			const timeoutMs = connection.local ? (options.localTimeoutMs ?? LOCAL_TIMEOUT_MS) : (options.remoteTimeoutMs ?? REMOTE_TIMEOUT_MS);
			const {text} = await requestText(options.fetch, joinUrl(connection.uri, '/identity'), plexHeaders(options.identity, options.token), {timeoutMs, signal: options.signal});
			const identity = parseIdentity(parseJson(text));
			if (options.machineId && identity.machineId !== options.machineId.toLowerCase()) {
				last = new PlexError('other_server');
				continue;
			}
			return {connection, identity};
		} catch (error) {
			const failure = error instanceof PlexError ? error : new PlexError('unreachable');
			if (failure.code === 'cancelled') throw failure;
			last = failure;
		}
	}
	throw last;
}

/** The remembered connection first, then the others in their order */
export function withRememberedFirst(connections: PlexConnection[], remembered: string | null | undefined): PlexConnection[] {
	if (!remembered) return connections;
	const first = connections.filter((c) => c.uri === remembered);
	return first.concat(connections.filter((c) => c.uri !== remembered));
}
