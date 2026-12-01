// Immuch360: the Plex servers kept on the TV for its own Plex (a Samsung TV), and the client of each. They live in the
// sources store of the TV app (localStorage, as the Immich sign ins: no keystore for a TV web app), kind 'plex', with
// the fields the LG bridge reads (address, port, hash, token, machineId) and those of the page: the server's https
// connections from plex.tv and the one that answered last. A token is never logged, never in an error text.

import {platform} from '../../platform/detect';
import {tizenAppInfo} from '../../platform/tizen';
import {newSourceId, sourceStore, type SourceStore} from '../sources/store';
import type {SourceConfig} from '../sources/types';
import {breakerOf, forgetBreaker} from './breaker';
import {PLEX_PLATFORM, PlexError, PlexServerClient, pageFetch, type PlexFetch, type PlexIdentity} from './client';
import {
	connectServer,
	outsideConnection,
	parseAccountAddress,
	parseDirectHost,
	parsePrefsAddress,
	publicAddressOf,
	splitUrl,
	withRememberedFirst,
	type Connected,
	type LearnedAddress,
	type PlexConnection,
} from './connect';
import type {PlexTvServer} from './plextv';

/** A Plex server of the page's own Plex */
export interface PlexServerSource extends SourceConfig {
	kind: 'plex';
	connections?: PlexConnection[];
	/** The connection that answered last */
	uri?: string;
	owned?: boolean;
	/** The address outside home the owner typed (a public IPv4 and its port), reached at its plex.direct name */
	outside?: {host: string; port: number} | null;
	/** What the server told of its address outside home at its last connection at home (/myplex/account, /:/prefs) */
	learned?: LearnedAddress | null;
	/** The library the server opens on (its key), null for the whole server: the Flutter app's start folder */
	startSection?: string | null;
}

/** The hash of a server's plex.direct names: its own, else that of one of its connections */
export function hashOf(source: PlexServerSource): string | null {
	if (source.hash) return source.hash;
	for (const c of (source.connections ?? []).concat(source.uri ? [{uri: source.uri, local: false, relay: false}] : [])) {
		const direct = parseDirectHost(splitUrl(c.uri)?.host);
		if (direct) return direct.hash;
	}
	return null;
}

/**
 * Every connection of a server, in the order they are tried: those plex.tv gave or the one typed, then the address
 * outside home the owner typed, then the one the server told (both through the plex.direct name of their IP)
 */
export function allConnections(source: PlexServerSource): PlexConnection[] {
	const hash = hashOf(source);
	const out = (source.connections ?? []).slice();
	const add = (c: PlexConnection | null) => {
		if (c && !out.some((o) => o.uri === c.uri)) out.push(c);
	};
	if (source.outside) add(outsideConnection(source.outside.host, source.outside.port, hash));
	if (source.learned) add(outsideConnection(source.learned.host, source.learned.port, hash));
	return out;
}

/** How often the address outside home is learned again at home (Flutter: when it changes, or daily) */
export const LEARN_EVERY_MS = 24 * 60 * 60 * 1000;

/** What a server tells of its address outside home, asked on the server itself with its token; null for nothing usable */
export async function learnOutsideAddress(client: PlexServerClient, hash: string | null, now: number = Date.now()): Promise<LearnedAddress | null> {
	const account = await client.json('/myplex/account', undefined, {timeoutMs: 8000}).then(parseAccountAddress, () => null);
	const prefs = await client.json('/:/prefs', undefined, {timeoutMs: 8000}).then(
		(json) => parsePrefsAddress(json, hash),
		() => null
	);
	const found = publicAddressOf(account, prefs);
	return found ? {...found, at: now} : null;
}

export const isPlexServer = (source: SourceConfig): source is PlexServerSource => source.kind === 'plex' && Array.isArray((source as PlexServerSource).connections);

/** Who the app says it is to Plex: its client id kept on the TV, its version, the TV */
export function plexIdentity(store: SourceStore = sourceStore()): PlexIdentity {
	let version: string | null = null;
	try {
		const info = tizenAppInfo();
		version = info && info.version !== '?' ? info.version : null;
	} catch {
		version = null;
	}
	const on = platform();
	return {clientId: store.plexClientId(), version, device: on === 'tizen' ? 'Samsung TV' : on === 'webos' ? 'LG TV' : 'TV', platform: PLEX_PLATFORM};
}

let fetchImpl: PlexFetch = pageFetch;

/** The fetch of the Plex requests (a fake server in the tests) */
export const plexFetch = (): PlexFetch => fetchImpl;
export function setPlexFetch(fetchFn: PlexFetch | null): void {
	fetchImpl = fetchFn ?? pageFetch;
}

/** The Plex servers kept on the TV */
export const plexServers = (store: SourceStore = sourceStore()): PlexServerSource[] => store.list().filter(isPlexServer);

/** A source of a server of plex.tv reached at one of its connections, with its own token */
export function sourceOf(server: PlexTvServer, connected: Connected, connections: PlexConnection[], accountToken: string, id: string = newSourceId()): PlexServerSource {
	const url = splitUrl(connected.connection.uri);
	const direct = parseDirectHost(url?.host);
	return {
		id,
		kind: 'plex',
		name: server.name,
		address: direct?.address ?? url?.host ?? '',
		port: url?.port ?? 32400,
		hash: direct?.hash ?? null,
		token: server.accessToken ?? accountToken,
		machineId: server.machineId,
		connections,
		uri: connected.connection.uri,
		owned: server.owned,
	};
}

/** The client of a source at its remembered connection */
export function clientOf(source: PlexServerSource, fetchFn: PlexFetch = plexFetch(), identity: PlexIdentity = plexIdentity()): PlexServerClient {
	const base = source.uri ?? source.connections?.[0]?.uri ?? '';
	return new PlexServerClient({base, token: source.token ?? null}, fetchFn, identity, breakerOf(source.id));
}

/**
 * The client of a source after checking which of its connections answers, the remembered one first: a TV that moved
 * from home (its local address) reaches the server outside home, and the one that answered is kept. The breaker's
 * own probe (an open breaker trying by itself) asks /identity at that connection.
 */
export async function openServer(source: PlexServerSource, {fetchFn = plexFetch(), identity = plexIdentity(), store = sourceStore(), signal}: {fetchFn?: PlexFetch; identity?: PlexIdentity; store?: SourceStore; signal?: AbortSignal} = {}): Promise<{client: PlexServerClient; source: PlexServerSource}> {
	const breaker = breakerOf(source.id);
	const ordered = withRememberedFirst(allConnections(source), source.uri);
	if (!ordered.length) throw new PlexError('no_connection');
	let connected: Connected;
	try {
		connected = await connectServer(ordered, {fetch: fetchFn, identity, machineId: source.machineId ?? null, token: source.token ?? null, signal});
	} catch (error) {
		throw error instanceof PlexError && error.code === 'unreachable' && breaker.everReached ? new PlexError('stopped') : error;
	}
	let current = source;
	if (connected.connection.uri !== source.uri) {
		current = {...source, uri: connected.connection.uri};
		store.save(current);
	}
	const client = new PlexServerClient({base: connected.connection.uri, token: current.token ?? null}, fetchFn, identity, breaker);
	breaker.onProbe = () => client.json('/identity', undefined, {timeoutMs: 8000});
	// At home: what the server tells of its address outside home, learned again once a day, for a TV taken away
	if (connected.connection.local && (!current.learned || Date.now() - current.learned.at >= LEARN_EVERY_MS)) {
		const id = current.id;
		void learnOutsideAddress(client, hashOf(current)).then((learned) => {
			const kept = store.list().find((s) => s.id === id) as PlexServerSource | undefined;
			if (!kept || !isPlexServer(kept)) return;
			// Nothing told keeps what was learned before; the time of the check is kept either way
			store.save({...kept, learned: learned ?? (kept.learned ? {...kept.learned, at: Date.now()} : null)} as PlexServerSource);
		});
	}
	return {client, source: current};
}

/** Forgets a server: its token goes with it */
export function removeServer(id: string, store: SourceStore = sourceStore()): void {
	store.remove(id);
	forgetBreaker(id);
}

/** Sign out: every Plex server of the TV and its token forgotten */
export function signOutOfPlex(store: SourceStore = sourceStore()): number {
	const servers = plexServers(store);
	servers.forEach((s) => removeServer(s.id, store));
	return servers.length;
}

const VERSION_KEY = 'immuch360_plex_versions';
const VERSIONS_KEPT = 500;

/** The version of a film the user picked, by source and ratingKey (500 at most) */
export function rememberedVersion(sourceId: string, ratingKey: string): number | null {
	try {
		const map = JSON.parse(localStorage.getItem(VERSION_KEY) || '{}') as Record<string, number>;
		const value = map[`${sourceId}:${ratingKey}`];
		return typeof value === 'number' ? value : null;
	} catch {
		return null;
	}
}

export function rememberVersion(sourceId: string, ratingKey: string, mediaId: number): void {
	try {
		const map = JSON.parse(localStorage.getItem(VERSION_KEY) || '{}') as Record<string, number>;
		delete map[`${sourceId}:${ratingKey}`];
		map[`${sourceId}:${ratingKey}`] = mediaId;
		const keys = Object.keys(map);
		for (const key of keys.slice(0, Math.max(0, keys.length - VERSIONS_KEPT))) delete map[key];
		localStorage.setItem(VERSION_KEY, JSON.stringify(map));
	} catch {
		// kept for nothing: the best version is picked again
	}
}
