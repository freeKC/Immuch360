// Immuch360: the Plex servers of the home network, found by the TV without signing in (row A1 of the parity table).
// The Android TV app sends Plex's GDM datagrams; a TV page has no UDP. It asks instead every address of the TV's own
// network (the /24 around its IP, Samsung's Network API with the public privilege network.public of
// tizen/config.xml) for /identity on port 32400, the one request of a Plex Media Server that needs no token, in plain
// http on the home network only, as GDM does. No token ever goes with it. A server found fills the address field;
// its token, or the sign in with Plex, does the rest (the page then reaches it at its plex.direct name over https).
// Without the Network API (an older TV, the privilege refused) the network of the Immich server is asked when it is a
// private address. A server on another port is not found (GDM tells the port): its address is typed.

import {PlexError, joinUrl, parseJson, requestText, type PlexFetch, type PlexIdentity} from './client';
import {isPrivateIpv4, parseIdentity} from './connect';
import type {TizenGlobals} from '../../platform/tizen-api';
import {readAccountsStore} from '../../utils/accountsStore';

export const PLEX_PORT = 32400;
/** How long an address may take to answer, and how many are asked at once */
export const SCAN_TIMEOUT_MS = 1500;
export const SCAN_PARALLEL = 32;

/** A server that answered /identity */
export interface FoundServer {
	address: string;
	port: number;
	machineId: string;
	version: string | null;
}

/** The 254 addresses of the /24 around an IPv4 address, itself left out; none for an address that is not private */
export function addressesAround(ip: string | null | undefined): string[] {
	if (!ip || !isPrivateIpv4(ip)) return [];
	const [a, b, c, own] = ip.split('.').map(Number) as [number, number, number, number];
	const out: string[] = [];
	for (let d = 1; d < 255; d++) if (d !== own) out.push(`${a}.${b}.${c}.${d}`);
	return out;
}

/** The TV's own IPv4 address from Samsung's Network API, null when it has none or refuses it */
export function tvAddress(): string | null {
	try {
		const webapis = (typeof window === 'undefined' ? undefined : (window as unknown as TizenGlobals).webapis) ?? undefined;
		const ip = webapis?.network?.getIp?.();
		return typeof ip === 'string' && isPrivateIpv4(ip.trim()) ? ip.trim() : null;
	} catch {
		return null;
	}
}

/** The host of an http(s) URL when it is a private IPv4 address (the Immich server at home), else null */
export function privateHostOf(url: string | null | undefined): string | null {
	const match = /^https?:\/\/(\d{1,3}(?:\.\d{1,3}){3})(?::\d+)?(?:[/?#]|$)/i.exec(String(url || '').trim());
	return match && isPrivateIpv4(match[1]) ? match[1]! : null;
}

/** For the end to end test: the port the scan asks (its fake server); nothing of the app sets it */
function scanPort(): number {
	const injected = typeof window === 'undefined' ? undefined : (window as unknown as {__immuch360PlexScanPort?: unknown}).__immuch360PlexScanPort;
	return typeof injected === 'number' && injected > 0 && injected < 65536 ? injected : PLEX_PORT;
}

/** The headers of the scan and of Look up: Accept only (a header the browser lets through without a preflight) */
export const IDENTITY_HEADERS: Record<string, string> = {Accept: 'application/json'};

export interface ScanOptions {
	fetch: PlexFetch;
	identity: PlexIdentity;
	signal?: AbortSignal;
	/** For the tests: the port and the time limit */
	port?: number;
	timeoutMs?: number;
	parallel?: number;
	/** Each server as it answers */
	onFound?: (server: FoundServer) => void;
}

/** Asks every address for /identity over plain http, without a token; the servers that answered, in address order */
export async function scanAddresses(addresses: string[], options: ScanOptions): Promise<FoundServer[]> {
	const port = options.port ?? scanPort();
	const found: FoundServer[] = [];
	const seen = new Set<string>();
	let next = 0;
	const worker = async () => {
		while (next < addresses.length) {
			if (options.signal?.aborted) return;
			const address = addresses[next++]!;
			try {
				// No token, and no header but Accept: /identity answers without them, and a plain request needs no CORS
				// preflight from the page (which each address of the network would have to answer first)
				const {text} = await requestText(options.fetch, joinUrl(`http://${address}:${port}`, '/identity'), IDENTITY_HEADERS, {timeoutMs: options.timeoutMs ?? SCAN_TIMEOUT_MS, signal: options.signal, maxBytes: 64 * 1024});
				const identity = parseIdentity(parseJson(text));
				if (seen.has(identity.machineId)) continue;
				seen.add(identity.machineId);
				const server = {address, port, machineId: identity.machineId, version: identity.version};
				found.push(server);
				options.onFound?.(server);
			} catch (error) {
				if (error instanceof PlexError && error.code === 'cancelled') return;
				// nothing there, or not a Plex server
			}
		}
	};
	const workers: Promise<void>[] = [];
	for (let i = 0; i < Math.min(options.parallel ?? SCAN_PARALLEL, addresses.length); i++) workers.push(worker());
	await Promise.all(workers);
	const order = (a: string) => a.split('.').reduce((n, part) => n * 256 + Number(part), 0);
	return found.sort((a, b) => order(a.address) - order(b.address));
}

/** The Immich servers' address at home, when one of the TV's accounts is on a private address */
function immichHost(): string | null {
	try {
		for (const account of readAccountsStore().accounts) {
			const host = privateHostOf(account.baseUrl);
			if (host) return host;
		}
	} catch {
		// no account store
	}
	return null;
}

/** The addresses to ask: around the TV's address, else around the Immich server's when it is at home */
export function scanTargets(): string[] {
	return addressesAround(tvAddress() ?? immichHost());
}
