// Immuch360: "From Wikipedia" on the page of a Plex film on the TV: the opening of the film's Wikipedia article in the
// language of the app, else down its chain (the library's language, then English), found through Wikidata by the
// film's IMDb or TMDB number. A port of the Flutter app's wikipedia_film_client.dart and wikipedia_languages.dart: only
// that number goes to Wikimedia, never a title or anything of the library; the answers are kept 30 days (500 films at
// most, in localStorage) and deleted when the switch is turned off; Wikimedia asking to slow down (429, or 503 with
// Retry-After) stops every request for that time (1 minute to 1 hour, 10 minutes when it does not say).
//
// A page cannot set a User-Agent: the app names itself in Api-User-Agent, the header Wikimedia reads for browsers, and
// asks the API with origin=* (anonymous CORS).

export interface FilmIds {
	imdb: string | null;
	tmdb: string | null;
}

const IMDB = /^tt\d{5,10}$/;
const TMDB = /^\d{1,10}$/;
const WIKIDATA_ITEM = /^Q\d+$/;

const validImdb = (ids: FilmIds) => (ids.imdb && IMDB.test(ids.imdb.trim()) ? ids.imdb.trim() : null);
const validTmdb = (ids: FilmIds) => (ids.tmdb && TMDB.test(ids.tmdb.trim()) ? ids.tmdb.trim() : null);

/** One Wikipedia: its subdomain ("fr", "zh-yue") and the script its server converts to ("zh-hans"), null for one */
export interface WikipediaLanguage {
	wiki: string;
	variant: string | null;
}

export const siteIdOf = (language: WikipediaLanguage): string => `${language.wiki.replace(/-/g, '_')}wiki`;

const NO_LANGUAGE = ['und', 'zxx', 'mul', 'mis', 'xn', 'xx'];
const FORMER_CODES: Record<string, string> = {iw: 'he', in: 'id', ji: 'yi', jw: 'jv', mo: 'ro'};
const BORROWED: Record<string, string[]> = {
	fil: ['tl'],
	gsw: ['als', 'de'],
	swg: ['als', 'de'],
	kmr: ['ku'],
	kxm: ['km', 'th'],
	mfa: ['ms', 'th'],
	nb: ['no'],
	nn: ['nn', 'no'],
	br: ['br', 'fr'],
	kab: ['kab', 'fr'],
	lb: ['lb', 'de'],
	lmo: ['lmo', 'it'],
	ca: ['ca', 'es'],
	eu: ['eu', 'es'],
	gl: ['gl', 'es'],
	be: ['be', 'ru'],
	cv: ['cv', 'ru'],
	kk: ['kk', 'ru'],
	uz: ['uz', 'ru'],
};
const SIMPLIFIED_REGIONS = ['CN', 'SG', 'MY'];
const TRADITIONAL_REGIONS = ['TW', 'HK', 'MO'];

function wikipediasOf(tag: string): WikipediaLanguage[] {
	const parts = tag
		.trim()
		.split(/[-_]/)
		.filter((p) => p);
	if (!parts.length) return [];
	let language = parts[0]!.toLowerCase();
	language = FORMER_CODES[language] ?? language;
	if (!/^[a-z]{2,3}$/.test(language) || NO_LANGUAGE.indexOf(language) >= 0) return [];
	let script: string | null = null;
	let region: string | null = null;
	for (const part of parts.slice(1)) {
		if (part.length === 4) script = script ?? part.toLowerCase();
		else if (part.length === 2 || (part.length === 3 && /^\d+$/.test(part))) region = region ?? part.toUpperCase();
	}
	if (language === 'zh') {
		const variant = script === 'hans' || (!script && region && SIMPLIFIED_REGIONS.indexOf(region) >= 0) ? 'zh-hans' : script === 'hant' || (!script && region && TRADITIONAL_REGIONS.indexOf(region) >= 0) ? 'zh-hant' : null;
		return [{wiki: 'zh', variant}];
	}
	if (language === 'yue') return [{wiki: 'zh-yue', variant: null}, {wiki: 'zh', variant: script === 'hans' ? 'zh-hans' : 'zh-hant'}];
	if (language === 'sr') return [{wiki: 'sr', variant: script === 'latn' ? 'sr-el' : script === 'cyrl' ? 'sr-ec' : null}];
	return (BORROWED[language] ?? [language]).map((wiki) => ({wiki, variant: null}));
}

/** The Wikipedias to try, in order: the app's language and those it borrows, the library's language, then English */
export function wikipediaChain(appLocale: string, libraryLanguage?: string | null): WikipediaLanguage[] {
	const chain: WikipediaLanguage[] = [];
	const seen = new Set<string>();
	for (const language of wikipediasOf(appLocale).concat(libraryLanguage ? wikipediasOf(libraryLanguage) : [], [{wiki: 'en', variant: null}])) {
		if (seen.has(language.wiki)) continue;
		seen.add(language.wiki);
		chain.push(language);
	}
	return chain;
}

const WIKI_LANGUAGES: Record<string, string> = {'zh-yue': 'yue', no: 'nb', als: 'gsw', simple: 'en', 'zh-min-nan': 'nan', 'zh-classical': 'lzh', 'be-tarask': 'be', 'be-x-old': 'be', 'bat-smg': 'sgs', 'fiu-vro': 'vro', 'roa-rup': 'rup'};
const RIGHT_TO_LEFT = ['ar', 'arc', 'arz', 'azb', 'ckb', 'dv', 'fa', 'glk', 'he', 'ks', 'lrc', 'mzn', 'pnb', 'ps', 'sd', 'ug', 'ur', 'yi'];

/** The lead of an article */
export interface WikipediaSummary {
	wiki: string;
	variant: string | null;
	title: string;
	extract: string;
	url: string;
}

/** The language of a lead, for the chip shown when it is not the app's ("de") */
export const summaryLanguage = (s: WikipediaSummary): string => WIKI_LANGUAGES[s.wiki] ?? s.wiki;
export const isRightToLeft = (s: WikipediaSummary): boolean => RIGHT_TO_LEFT.indexOf(s.wiki) >= 0;

/** Empty lines out, each line trimmed */
export const cleanExtract = (text: string): string =>
	text
		.split('\n')
		.map((l) => l.trim())
		.filter((l) => l)
		.join('\n');

export function articleUrl(language: WikipediaLanguage, title: string): string {
	const path = encodeURIComponent(title.replace(/ /g, '_')).replace(/%2F/g, '/').replace(/%3A/g, ':');
	return `https://${language.wiki}.wikipedia.org/wiki/${path}${language.variant ? `?variant=${encodeURIComponent(language.variant)}` : ''}`;
}

export const cacheKeyOf = (ids: FilmIds, chain: WikipediaLanguage[]): string =>
	`imdb=${validImdb(ids) ?? ''};tmdb=${validTmdb(ids) ?? ''};${chain.map((l) => (l.variant ? `${l.wiki}:${l.variant}` : l.wiki)).join(',')}`;

export const CACHE_KEY = 'immuch360_plex_wikipedia';
export const CACHE_LIFETIME_MS = 30 * 24 * 60 * 60 * 1000;
export const CACHE_MAX = 500;

interface CacheEntry {
	at: number;
	/** null: no article (kept too, so that the film is not asked again for 30 days) */
	summary: WikipediaSummary | null;
}

function readCache(): Record<string, CacheEntry> {
	try {
		const map = JSON.parse(localStorage.getItem(CACHE_KEY) || '{}') as Record<string, CacheEntry>;
		return map && typeof map === 'object' ? map : {};
	} catch {
		return {};
	}
}

/** Deletes every lead kept (the switch turned off) */
export function clearWikipediaCache(): void {
	try {
		localStorage.removeItem(CACHE_KEY);
	} catch {
		// nothing kept
	}
}

/** The part of fetch the client reads */
export type WikiFetch = (url: string, init: {headers: Record<string, string>; signal?: AbortSignal}) => Promise<{status: number; headers: {get(name: string): string | null}; text(): Promise<string>}>;

let fetchImpl: WikiFetch | null = null;
/** The fetch of Wikimedia (a fake in the tests); the page's own by default */
export function setWikipediaFetch(fetchFn: WikiFetch | null): void {
	fetchImpl = fetchFn;
}

/** For the end to end test: the hosts it serves itself; nothing of the app sets it */
function hostOf(host: string): string {
	const injected = typeof window === 'undefined' ? undefined : (window as unknown as {__immuch360Wikimedia?: unknown}).__immuch360Wikimedia;
	return typeof injected === 'string' && /^https?:\/\//.test(injected) ? `${injected.replace(/\/+$/, '')}/${host}` : `https://${host}`;
}

export const ANSWER_MAX = 1024 * 1024;
export const TIMEOUT_MS = 5000;
const DEFAULT_PAUSE_MS = 10 * 60 * 1000;
const SHORTEST_PAUSE_MS = 60 * 1000;
const LONGEST_PAUSE_MS = 60 * 60 * 1000;

class Unanswered extends Error {}

let pausedUntil = 0;
const pending = new Map<string, Promise<WikipediaSummary | null>>();

/** For the tests: forgets the pause and the requests on their way */
export function resetWikipedia(): void {
	pausedUntil = 0;
	pending.clear();
}

function pauseFor(retryAfter: string | null, now: number): void {
	let told: number | null = null;
	if (retryAfter) {
		const seconds = Number(retryAfter.trim());
		if (Number.isFinite(seconds) && /^\d+$/.test(retryAfter.trim())) told = seconds * 1000;
		else {
			const date = Date.parse(retryAfter.trim());
			if (Number.isFinite(date)) told = date - now;
		}
	}
	const pause = Math.min(LONGEST_PAUSE_MS, Math.max(SHORTEST_PAUSE_MS, told ?? DEFAULT_PAUSE_MS));
	pausedUntil = Math.max(pausedUntil, now + pause);
}

const query = (params: Record<string, string>): string =>
	Object.keys(params)
		.map((k) => `${encodeURIComponent(k)}=${encodeURIComponent(params[k]!)}`)
		.join('&');

async function getJson(url: string, userAgent: string, signal?: AbortSignal): Promise<Record<string, unknown>> {
	if (Date.now() < pausedUntil) throw new Unanswered('paused');
	const doFetch: WikiFetch = fetchImpl ?? ((u, init) => fetch(u, init as RequestInit) as unknown as ReturnType<WikiFetch>);
	const controller = typeof AbortController === 'undefined' ? null : new AbortController();
	const onAbort = () => controller?.abort();
	signal?.addEventListener('abort', onAbort);
	const timer = setTimeout(() => controller?.abort(), TIMEOUT_MS);
	try {
		let response: Awaited<ReturnType<WikiFetch>>;
		try {
			response = await doFetch(url, {headers: {Accept: 'application/json', 'Api-User-Agent': userAgent}, signal: controller?.signal});
		} catch {
			throw new Unanswered('no answer');
		}
		const retryAfter = response.headers.get('retry-after');
		if (response.status === 429 || (response.status === 503 && retryAfter !== null)) {
			pauseFor(retryAfter, Date.now());
			throw new Unanswered('slow down');
		}
		if (response.status !== 200) throw new Unanswered('status');
		if (Number(response.headers.get('content-length')) > ANSWER_MAX) throw new Unanswered('too large');
		const text = await response.text();
		if (text.length > ANSWER_MAX) throw new Unanswered('too large');
		let json: unknown;
		try {
			json = JSON.parse(text);
		} catch {
			throw new Unanswered('not json');
		}
		if (!json || typeof json !== 'object' || Array.isArray(json)) throw new Unanswered('not an object');
		if ((json as {error?: unknown}).error) throw new Unanswered('api error');
		return json as Record<string, unknown>;
	} finally {
		clearTimeout(timer);
		signal?.removeEventListener('abort', onAbort);
	}
}

async function wikidataItem(ids: FilmIds, userAgent: string): Promise<string | null> {
	for (const [property, value] of [
		['P345', validImdb(ids)],
		['P4947', validTmdb(ids)],
	] as const) {
		if (!value) continue;
		const json = await getJson(`${hostOf('www.wikidata.org')}/w/api.php?${query({action: 'query', list: 'search', srsearch: `haswbstatement:${property}=${value}`, srlimit: '1', srprop: '', format: 'json', origin: '*'})}`, userAgent);
		const hits = (json.query as {search?: unknown} | undefined)?.search;
		if (!Array.isArray(hits)) throw new Unanswered('no results');
		const title = hits[0] && typeof hits[0] === 'object' ? (hits[0] as {title?: unknown}).title : null;
		if (typeof title === 'string' && WIKIDATA_ITEM.test(title)) return title;
	}
	return null;
}

async function sitelinks(item: string, chain: WikipediaLanguage[], userAgent: string): Promise<Record<string, string>> {
	const json = await getJson(`${hostOf('www.wikidata.org')}/w/api.php?${query({action: 'wbgetentities', ids: item, props: 'sitelinks', sitefilter: chain.map(siteIdOf).join('|'), format: 'json', origin: '*'})}`, userAgent);
	const entities = json.entities as Record<string, unknown> | undefined;
	if (!entities || typeof entities !== 'object') throw new Unanswered('no entities');
	const entity = (entities[item] ?? Object.keys(entities).map((k) => entities[k])[0]) as {sitelinks?: Record<string, {title?: unknown}>} | undefined;
	const links = entity?.sitelinks;
	const out: Record<string, string> = {};
	if (links && typeof links === 'object') {
		for (const key of Object.keys(links)) {
			const title = links[key]?.title;
			if (typeof title === 'string' && title) out[key] = title;
		}
	}
	return out;
}

async function lead(language: WikipediaLanguage, title: string, userAgent: string): Promise<WikipediaSummary | null> {
	const params: Record<string, string> = {action: 'query', prop: 'extracts', exintro: '1', explaintext: '1', redirects: '1', titles: title, format: 'json', formatversion: '2', origin: '*'};
	if (language.variant) params.variant = language.variant;
	const json = await getJson(`${hostOf(`${language.wiki}.wikipedia.org`)}/w/api.php?${query(params)}`, userAgent);
	const pages = (json.query as {pages?: unknown} | undefined)?.pages;
	if (!Array.isArray(pages)) throw new Unanswered('no pages');
	const page = pages.find((p) => p && typeof p === 'object') as {missing?: unknown; invalid?: unknown; extract?: unknown; title?: unknown} | undefined;
	if (!page || page.missing === true || page.invalid === true) return null;
	const extract = typeof page.extract === 'string' ? cleanExtract(page.extract) : '';
	if (!extract) return null;
	const found = typeof page.title === 'string' && page.title ? page.title : title;
	return {wiki: language.wiki, variant: language.variant, title: found, extract, url: articleUrl(language, found)};
}

/** The User-Agent Wikimedia asks of a client, as the Flutter app's (with "tizen" where it says dart-http) */
export const userAgentFor = (version: string | null): string => `Immuch360/${(version || '').replace(/[^0-9A-Za-z.+_-]/g, '') || 'unknown'} (https://immuch360.com; https://github.com/freeKC/Immuch360) tv-web`;

/**
 * The lead of the film's article down the chain; null when the film has no number, no article, Wikimedia does not
 * answer or asked to slow down (nothing kept then, so that it is asked again later)
 */
export function filmSummary(ids: FilmIds, chain: WikipediaLanguage[], version: string | null, now: () => number = Date.now): Promise<WikipediaSummary | null> {
	if ((!validImdb(ids) && !validTmdb(ids)) || !chain.length) return Promise.resolve(null);
	const key = cacheKeyOf(ids, chain);
	const cached = readCache()[key];
	if (cached && now() - cached.at < CACHE_LIFETIME_MS && cached.at <= now() + 86400000) return Promise.resolve(cached.summary);
	const waiting = pending.get(key);
	if (waiting) return waiting;
	const userAgent = userAgentFor(version);
	const lookup = (async () => {
		try {
			const item = await wikidataItem(ids, userAgent);
			let found: WikipediaSummary | null = null;
			if (item) {
				const titles = await sitelinks(item, chain, userAgent);
				for (const language of chain) {
					const title = titles[siteIdOf(language)];
					if (!title) continue;
					found = await lead(language, title, userAgent);
					if (found) break;
				}
			}
			keep(key, found, now());
			return found;
		} catch {
			return null;
		} finally {
			pending.delete(key);
		}
	})();
	pending.set(key, lookup);
	return lookup;
}

function keep(key: string, summary: WikipediaSummary | null, at: number): void {
	try {
		const map = readCache();
		delete map[key];
		map[key] = {at, summary};
		const keys = Object.keys(map);
		for (const old of keys.slice(0, Math.max(0, keys.length - CACHE_MAX))) delete map[old];
		localStorage.setItem(CACHE_KEY, JSON.stringify(map));
	} catch {
		// kept for nothing: asked again next time
	}
}
