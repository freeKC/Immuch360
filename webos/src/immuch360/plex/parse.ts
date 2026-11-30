// Immuch360: what a Plex Media Server answers, read into the shapes of the TV's Plex screens. Plain functions without
// I/O, ports of the Flutter app's plex_api.dart and plex_films.dart (films, details, streams, ratings, external ids)
// and of the LG bridge's plex.js (folder listings), with the show, season and episode items the TV screens add.
//
// What these answers hold is the owner's library: shown on the TV, never logged or sent anywhere else.

type Json = Record<string, unknown>;

export function container(json: unknown): Json | null {
	const c = json && typeof json === 'object' ? (json as {MediaContainer?: unknown}).MediaContainer : null;
	return c && typeof c === 'object' ? (c as Json) : null;
}

/** The elements of both arrays of the container, Directory first, in order */
export function elements(json: unknown): Json[] {
	const c = container(json);
	if (!c) return [];
	const out: Json[] = [];
	for (const name of ['Directory', 'Metadata']) {
		const list = c[name];
		if (Array.isArray(list)) for (const e of list) if (e && typeof e === 'object') out.push(e as Json);
	}
	return out;
}

export const str = (value: unknown): string | null => (typeof value === 'string' && value ? value : typeof value === 'number' && Number.isFinite(value) ? String(value) : null);
export const text = (value: unknown): string | null => (typeof value === 'string' && value.trim() ? value.trim() : null);
export const int = (value: unknown): number | null => {
	if (typeof value === 'number' && Number.isFinite(value)) return Math.round(value);
	if (typeof value === 'string' && /^-?\d+$/.test(value)) return Number(value);
	return null;
};
const num = (value: unknown): number | null => (typeof value === 'number' && Number.isFinite(value) ? value : typeof value === 'string' && value && Number.isFinite(Number(value)) ? Number(value) : null);
const bool = (value: unknown): boolean => value === true || value === 1 || value === '1' || value === 'true';

/** The agents of personal media: a movie section matched by one of them is "Other videos", not a film library */
export const PERSONAL_MEDIA_AGENTS = ['tv.plex.agents.none', 'com.plexapp.agents.none'];

export type SectionType = 'movie' | 'show' | 'photo';

export interface PlexSection {
	key: string;
	title: string;
	type: SectionType;
	/** A movie section whose agent looks the films up: it opens on the films page */
	films: boolean;
	/** The language of the library ("fr-FR", "xn" for none), for the Wikipedia chain */
	language: string | null;
}

/** The libraries the TV shows: films and other videos, shows, photos (music left out), in the server's order */
export function parseSections(json: unknown): PlexSection[] {
	const out: PlexSection[] = [];
	for (const e of elements(json)) {
		const key = str(e.key);
		const type = e.type;
		if (!key || (type !== 'movie' && type !== 'show' && type !== 'photo')) continue;
		const agent = str(e.agent);
		out.push({key, title: str(e.title) ?? key, type, films: type === 'movie' && (agent === null || PERSONAL_MEDIA_AGENTS.indexOf(agent) < 0), language: str(e.language)});
	}
	return out;
}

/** The kind of an item of a listing */
export type ItemType = 'movie' | 'show' | 'season' | 'episode' | 'clip' | 'photo' | 'other';

/** An item of a grid or a row (a film, a show, a season, an episode) before its full details come */
export interface PlexItem {
	ratingKey: string;
	type: ItemType;
	title: string;
	/** "titleSort", for the order by title */
	sortTitle: string;
	year: number | null;
	thumb: string | null;
	art: string | null;
	contentRating: string | null;
	durationMs: number | null;
	viewOffsetMs: number | null;
	viewCount: number;
	addedAt: number | null;
	/** A season's or an episode's number */
	index: number | null;
	/** An episode's season number */
	parentIndex: number | null;
	/** The show of a season or an episode */
	showTitle: string | null;
	/** Seasons: how many episodes, and how many watched */
	leafCount: number | null;
	viewedLeafCount: number | null;
	/** The ratingKey of the show (a season, an episode), and of the season (an episode) */
	grandparentRatingKey: string | null;
	parentRatingKey: string | null;
}

const ITEM_TYPES: ItemType[] = ['movie', 'show', 'season', 'episode', 'clip', 'photo'];

export function parseItem(e: Json): PlexItem | null {
	const ratingKey = str(e.ratingKey);
	if (!ratingKey) return null;
	const type = typeof e.type === 'string' && ITEM_TYPES.indexOf(e.type as ItemType) >= 0 ? (e.type as ItemType) : 'other';
	const title = str(e.title) ?? '';
	const added = int(e.addedAt);
	return {
		ratingKey,
		type,
		title,
		sortTitle: (str(e.titleSort) ?? title).toLowerCase(),
		year: int(e.year),
		thumb: str(e.thumb),
		art: str(e.art),
		contentRating: str(e.contentRating),
		durationMs: int(e.duration),
		viewOffsetMs: int(e.viewOffset),
		viewCount: int(e.viewCount) ?? 0,
		addedAt: added && added > 0 ? added * 1000 : null,
		index: int(e.index),
		parentIndex: int(e.parentIndex),
		showTitle: str(e.grandparentTitle) ?? (type === 'season' ? str(e.parentTitle) : null),
		leafCount: int(e.leafCount),
		viewedLeafCount: int(e.viewedLeafCount),
		grandparentRatingKey: str(e.grandparentRatingKey) ?? (type === 'season' ? str(e.parentRatingKey) : null),
		parentRatingKey: type === 'episode' ? str(e.parentRatingKey) : null,
	};
}

/** The items of a page of a listing, and what the page tells of the whole */
export interface ItemsPage {
	items: PlexItem[];
	/** Elements the page held, those left out included */
	count: number;
	totalSize: number | null;
}

export function parseItems(json: unknown): ItemsPage {
	const list = elements(json);
	const items: PlexItem[] = [];
	for (const e of list) {
		const item = parseItem(e);
		if (item) items.push(item);
	}
	const total = container(json)?.totalSize;
	return {items, count: list.length, totalSize: typeof total === 'number' && total >= 0 ? total : null};
}

/**
 * The items of a library found by the server's own search (/hubs/search): the titles its search matches besides the
 * one typed (original titles, other spellings), as the Flutter app adds them (plex_film_list.dart); only those of the
 * section and of the kind asked
 */
export function parseHubResults(json: unknown, sectionKey: string, type: ItemType): PlexItem[] {
	const c = container(json);
	const out: PlexItem[] = [];
	const hubs = c && Array.isArray(c.Hub) ? (c.Hub as Json[]) : [];
	for (const hub of hubs) {
		if (!hub || typeof hub !== 'object' || !Array.isArray(hub.Metadata)) continue;
		for (const e of hub.Metadata as Json[]) {
			if (!e || typeof e !== 'object' || e.type !== type) continue;
			const section = str(e.librarySectionID);
			if (section !== null && section !== sectionKey) continue;
			const item = parseItem(e);
			if (item && !out.some((o) => o.ratingKey === item.ratingKey)) out.push(item);
		}
	}
	return out;
}

/** The kind of a stream of a part (Plex streamType) */
export type StreamType = 'video' | 'audio' | 'subtitle' | 'other';

export interface PlexStream {
	id: number;
	type: StreamType;
	/** Its place in the file, null for a side file */
	index: number | null;
	/** The path of a stream that is a file of its own ("/library/streams/123") */
	key: string | null;
	codec: string | null;
	profile: string | null;
	language: string | null;
	languageCode: string | null;
	languageTag: string | null;
	title: string | null;
	displayTitle: string | null;
	extendedDisplayTitle: string | null;
	channels: number | null;
	isDefault: boolean;
	/** The stream the account picked last, in any Plex app */
	selected: boolean;
	forced: boolean;
	colorTrc: string | null;
	doviProfile: number | null;
}

const IMAGE_SUBTITLE_CODECS = ['pgs', 'hdmv_pgs_subtitle', 'vobsub', 'dvd_subtitle', 'dvb_subtitle', 'dvdsub'];

export const isSidecar = (s: PlexStream): boolean => s.type === 'subtitle' && s.key !== null;
export const isTextSubtitle = (s: PlexStream): boolean => s.type === 'subtitle' && IMAGE_SUBTITLE_CODECS.indexOf((s.codec || '').toLowerCase()) < 0;
/** The line of a menu: the server's longer line, else its shorter one, else the language */
export const streamLabel = (s: PlexStream): string => s.extendedDisplayTitle ?? s.displayTitle ?? s.title ?? s.language ?? `#${s.id}`;

export interface PlexPart {
	id: number;
	key: string;
	file: string | null;
	size: number | null;
	container: string | null;
	durationMs: number | null;
	streams: PlexStream[];
}

export interface PlexMedia {
	id: number | null;
	videoResolution: string | null;
	videoCodec: string | null;
	audioCodec: string | null;
	audioChannels: number | null;
	container: string | null;
	/** kbit/s */
	bitrate: number | null;
	width: number | null;
	height: number | null;
	parts: PlexPart[];
}

export interface PlexPerson {
	name: string;
	role: string | null;
}

export interface PlexRating {
	/** "IMDb", "Rotten Tomatoes", "TMDB", null when Plex does not say */
	source: string | null;
	value: number;
	audience: boolean;
}

/** The value of a rating as its source shows it: "8.7", "93 %" */
export const ratingText = (r: PlexRating): string => (r.source === 'Rotten Tomatoes' ? `${Math.round(r.value * 10)} %` : r.value.toFixed(1));

/** The full item of a film or an episode, from /library/metadata/{ratingKey} */
export interface PlexDetails extends PlexItem {
	originalTitle: string | null;
	tagline: string | null;
	summary: string | null;
	studio: string | null;
	genres: string[];
	directors: PlexPerson[];
	writers: PlexPerson[];
	roles: PlexPerson[];
	ratings: PlexRating[];
	imdb: string | null;
	tmdb: string | null;
	sectionKey: string | null;
	lastViewedAt: number | null;
	medias: PlexMedia[];
}

function stream(s: Json): PlexStream | null {
	const id = int(s.id);
	if (id === null) return null;
	const kind = int(s.streamType);
	return {
		id,
		type: kind === 1 ? 'video' : kind === 2 ? 'audio' : kind === 3 ? 'subtitle' : 'other',
		index: int(s.index),
		key: str(s.key),
		codec: str(s.codec)?.toLowerCase() ?? null,
		profile: str(s.profile)?.toLowerCase() ?? null,
		language: str(s.language),
		languageCode: str(s.languageCode),
		languageTag: str(s.languageTag),
		title: str(s.title),
		displayTitle: str(s.displayTitle),
		extendedDisplayTitle: str(s.extendedDisplayTitle),
		channels: int(s.channels),
		isDefault: bool(s.default),
		selected: bool(s.selected),
		forced: bool(s.forced),
		colorTrc: str(s.colorTrc)?.toLowerCase() ?? null,
		doviProfile: int(s.DOVIProfile),
	};
}

function part(p: Json, mediaContainer: string | null): PlexPart | null {
	const id = int(p.id);
	const key = str(p.key);
	if (id === null || !key) return null;
	const streams: PlexStream[] = [];
	if (Array.isArray(p.Stream)) {
		for (const s of p.Stream) {
			const parsed = s && typeof s === 'object' ? stream(s as Json) : null;
			if (parsed) streams.push(parsed);
		}
	}
	return {id, key, file: str(p.file), size: int(p.size), container: (str(p.container) ?? mediaContainer)?.toLowerCase() ?? null, durationMs: int(p.duration), streams};
}

function media(m: Json): PlexMedia {
	const c = str(m.container)?.toLowerCase() ?? null;
	const parts: PlexPart[] = [];
	if (Array.isArray(m.Part)) {
		for (const p of m.Part) {
			const parsed = p && typeof p === 'object' ? part(p as Json, c) : null;
			if (parsed) parts.push(parsed);
		}
	}
	return {
		id: int(m.id),
		videoResolution: str(m.videoResolution)?.toLowerCase() ?? null,
		videoCodec: str(m.videoCodec)?.toLowerCase() ?? null,
		audioCodec: str(m.audioCodec)?.toLowerCase() ?? null,
		audioChannels: int(m.audioChannels),
		container: c,
		bitrate: int(m.bitrate),
		width: int(m.width),
		height: int(m.height),
		parts,
	};
}

const tags = (list: unknown): string[] => (Array.isArray(list) ? list.map((t) => (t && typeof t === 'object' ? str((t as Json).tag) : null)).filter((t): t is string => !!t) : []);
const people = (list: unknown): PlexPerson[] =>
	Array.isArray(list)
		? list
				.map((p) => (p && typeof p === 'object' && str((p as Json).tag) ? {name: str((p as Json).tag)!, role: str((p as Json).role)} : null))
				.filter((p): p is PlexPerson => !!p)
		: [];

function ratingSource(image: string | null): string | null {
	const scheme = (image || '').split('://')[0]!.toLowerCase();
	if (scheme === 'imdb') return 'IMDb';
	if (scheme === 'rottentomatoes') return 'Rotten Tomatoes';
	if (scheme === 'themoviedb' || scheme === 'tmdb') return 'TMDB';
	return null;
}

function externalIds(e: Json): {imdb: string | null; tmdb: string | null} {
	let imdb: string | null = null;
	let tmdb: string | null = null;
	const read = (guid: string | null) => {
		const match = /^([a-z.]+):\/\/([^?/]+)/.exec((guid || '').trim().toLowerCase());
		if (!match) return;
		const [, scheme, value] = match;
		if ((scheme === 'imdb' || scheme === 'com.plexapp.agents.imdb') && /^tt\d{5,}$/.test(value!)) imdb = imdb ?? value!;
		else if ((scheme === 'tmdb' || scheme === 'com.plexapp.agents.themoviedb') && /^\d+$/.test(value!)) tmdb = tmdb ?? value!;
	};
	if (Array.isArray(e.Guid)) for (const g of e.Guid) if (g && typeof g === 'object') read(str((g as Json).id));
	read(str(e.guid));
	return {imdb, tmdb};
}

/** The film or episode of an answer of /library/metadata/{ratingKey}; null when it holds no item */
export function parseDetails(json: unknown): PlexDetails | null {
	const e = elements(json)[0];
	const item = e ? parseItem(e) : null;
	if (!e || !item) return null;
	const ratings: PlexRating[] = [];
	const critic = num(e.rating);
	if (critic !== null) ratings.push({source: ratingSource(str(e.ratingImage)), value: critic, audience: false});
	const audience = num(e.audienceRating);
	if (audience !== null) ratings.push({source: ratingSource(str(e.audienceRatingImage)), value: audience, audience: true});
	const ids = externalIds(e);
	const medias: PlexMedia[] = [];
	if (Array.isArray(e.Media)) for (const m of e.Media) if (m && typeof m === 'object') medias.push(media(m as Json));
	const viewed = int(e.lastViewedAt);
	return {
		...item,
		originalTitle: str(e.originalTitle),
		tagline: text(e.tagline),
		summary: text(e.summary),
		studio: str(e.studio),
		genres: tags(e.Genre),
		directors: people(e.Director),
		writers: people(e.Writer),
		roles: people(e.Role),
		ratings,
		imdb: ids.imdb,
		tmdb: ids.tmdb,
		sectionKey: str(e.librarySectionID) ?? str(container(json)?.librarySectionID),
		lastViewedAt: viewed && viewed > 0 ? viewed * 1000 : null,
		medias,
	};
}

/** Every part of every version, in the server's order */
export const partsOf = (details: PlexDetails): PlexPart[] => details.medias.reduce<PlexPart[]>((all, m) => all.concat(m.parts), []);

/** A folder or a file of a folder listing (the folder view of a library, a photo album) */
export interface FolderEntry {
	kind: 'folder' | 'photo' | 'video';
	/** The listing path of a folder; the part key of a photo; the ratingKey's path of a video */
	ref: string;
	name: string;
	ratingKey: string | null;
	thumb: string | null;
	width: number | null;
	height: number | null;
	size: number | null;
	addedAt: number | null;
	durationMs: number | null;
}

const PHOTO_EXT = /\.(jpe?g|png|gif|webp|bmp|heic|heif|avif)$/i;

const isListingKey = (key: string): boolean => /\/(folder|children)$/.test(key.split('?')[0]!);

/** "/a/b/folder?parent=1" resolved against the listing path, as the LG bridge does with url.resolve */
export function resolveKey(listingPath: string, key: string): string {
	if (key.startsWith('/')) return key;
	const base = listingPath.split('?')[0]!;
	return base.slice(0, base.lastIndexOf('/') + 1) + key;
}

/** One page of a folder listing: a folder per listing key, a photo or a video per item with a part */
export function parseFolder(json: unknown, listingPath: string): {entries: FolderEntry[]; count: number; totalSize: number | null} {
	const list = elements(json);
	const entries: FolderEntry[] = [];
	for (const e of list) {
		const medias = Array.isArray(e.Media) ? (e.Media as Json[]) : [];
		const m = medias[0];
		const p = m && Array.isArray(m.Part) ? ((m.Part as Json[])[0] ?? null) : null;
		const title = str(e.title) ?? '';
		const added = int(e.addedAt);
		if (p && str(p.key)) {
			const file = str(p.file);
			const photo = e.type === 'photo' || (!!file && PHOTO_EXT.test(file));
			entries.push({
				kind: photo ? 'photo' : 'video',
				ref: photo ? resolveKey(listingPath, str(p.key)!) : `/library/metadata/${str(e.ratingKey) ?? ''}`,
				name: title || (file ? file.split(/[/\\]/).pop()! : ''),
				ratingKey: str(e.ratingKey),
				thumb: str(e.thumb),
				width: int(m!.width),
				height: int(m!.height),
				size: int(p.size),
				addedAt: added && added > 0 ? added * 1000 : null,
				durationMs: int(p.duration) ?? int(m!.duration),
			});
			continue;
		}
		const key = str(e.key);
		if (key && isListingKey(key)) {
			entries.push({kind: 'folder', ref: resolveKey(listingPath, key), name: title || key, ratingKey: null, thumb: null, width: null, height: null, size: null, addedAt: null, durationMs: null});
		}
	}
	const total = container(json)?.totalSize;
	return {entries, count: list.length, totalSize: typeof total === 'number' ? total : null};
}

/** The transient token of /security/token, null when the answer has none */
export function parseTransientToken(json: unknown): string | null {
	const c = container(json);
	return c && typeof c.token === 'string' && c.token ? c.token : null;
}
