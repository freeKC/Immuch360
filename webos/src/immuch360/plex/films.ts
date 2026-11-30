// Immuch360: the films page of a Plex film library on the TV: every film of the library, read once in light pages of
// 1000 (no synopsis, no cast, no file: about 1 MB for 3000 films), then ordered, filtered and searched on the TV. The
// Android TV app asks the server again for each filter (plex_films.dart, PlexFilmsQuery); the TV app reads the list
// once and filters it in the page: the same films in the same order, without a request per key of the remote, and
// without paging the grid. The audience bands, the sort orders and the accentless title search are those of the
// Flutter app (plex_films.dart audienceBandOf, plex_film_list.dart plexTitleFold).

import {PlexError, type PlexServerClient} from './client';
import {parseHubResults, parseItems, type PlexItem} from './parse';

export const FILMS_PAGE_SIZE = 1000;
/** A library larger than this keeps its first films (a TV has 120 MB for a test install) */
export const FILMS_MAX = 20000;

// The light pass: what a tile, the filters and the order need
const LIGHT = {
	type: 1,
	excludeElements: 'Media,Genre,Country,Director,Writer,Role,Producer,Collection,Similar,Guid,Label,Field,Mood,Image,UltraBlurColors',
	excludeFields: 'summary,tagline,file',
};

/** The films of a library; failed: why a page after the first could not be read (the films before it are there) */
export type LibraryItems = PlexItem[] & {failed?: PlexError | null};

/**
 * Every film of a library, light, in pages; type 2 reads the shows of a show library the same way. The first page
 * failing fails the whole; a later one gives the films read so far with failed set, for "Some films could not be
 * loaded" and Retry (plex_films_library.page.dart)
 */
export async function loadLibraryItems(client: PlexServerClient, sectionKey: string, {type = 1, signal}: {type?: 1 | 2; signal?: AbortSignal} = {}): Promise<LibraryItems> {
	const all: LibraryItems = [];
	let start = 0;
	for (;;) {
		let json: unknown;
		try {
			json = await client.json(`/library/sections/${encodeURIComponent(sectionKey)}/all`, {...LIGHT, type, 'X-Plex-Container-Start': start, 'X-Plex-Container-Size': FILMS_PAGE_SIZE}, {signal});
		} catch (error) {
			if (!all.length || (error instanceof PlexError && error.code === 'cancelled')) throw error;
			all.failed = error instanceof PlexError ? error : new PlexError('unreachable');
			return all;
		}
		const page = parseItems(json);
		all.push(...page.items);
		start += page.count;
		const more = page.totalSize === null ? page.count >= FILMS_PAGE_SIZE : start < page.totalSize;
		if (!page.count || !more || start >= FILMS_MAX) return all;
	}
}

/**
 * The films (or shows) of a library the server's own search finds for a text, besides those whose title holds it: its
 * search reads the original titles and other spellings too (/hubs/search, as plex_film_list.dart); [] when it fails
 */
export async function searchLibrary(client: PlexServerClient, sectionKey: string, text: string, {type = 1, signal}: {type?: 1 | 2; signal?: AbortSignal} = {}): Promise<PlexItem[]> {
	const query = text.trim();
	if (query.length < 2) return [];
	try {
		const json = await client.json('/hubs/search', {query, sectionId: sectionKey, limit: 30}, {signal, timeoutMs: 10000});
		return parseHubResults(json, sectionKey, type === 2 ? 'show' : 'movie');
	} catch {
		return [];
	}
}

export type FilmSort = 'yearNewest' | 'yearOldest' | 'title' | 'added';
export const FILM_SORTS: FilmSort[] = ['yearNewest', 'yearOldest', 'title', 'added'];

export type AudienceBand = 'all' | 'age10' | 'age12' | 'age16' | 'age18' | 'unrated';
export const AUDIENCE_BANDS: AudienceBand[] = ['all', 'age10', 'age12', 'age16', 'age18', 'unrated'];

export interface FilmFilters {
	years: number[];
	/** First year of each decade: 1990 for the 1990s */
	decades: number[];
	bands: AudienceBand[];
	unwatched: boolean;
}

export const NO_FILTERS: FilmFilters = {years: [], decades: [], bands: [], unwatched: false};

export const isFiltered = (f: FilmFilters): boolean => f.years.length > 0 || f.decades.length > 0 || f.bands.length > 0 || f.unwatched;

const NAMED_BANDS: Record<string, AudienceBand> = {
	G: 'all', PG: 'age10', 'PG-13': 'age12', R: 'age16', 'NC-17': 'age18', X: 'age18',
	'TV-Y': 'all', 'TV-Y7': 'all', 'TV-Y7-FV': 'all', 'TV-G': 'all', 'TV-PG': 'age10', 'TV-14': 'age16', 'TV-MA': 'age18',
	APPROVED: 'all', PASSED: 'all', NR: 'unrated', 'NOT RATED': 'unrated', UNRATED: 'unrated', UNKNOWN: 'unrated', NONE: 'unrated',
	U: 'all', TP: 'all', 'TOUS PUBLICS': 'all', UC: 'all', 'ACCORD PARENTAL': 'age12', '12A': 'age12', R18: 'age18',
	M: 'age16', 'MA15+': 'age16', 'R18+': 'age18', 'X18+': 'age18', APTA: 'all', AL: 'all',
};

const COUNTRY_BANDS: Record<string, AudienceBand> = {
	'gb/PG': 'age10', 'gb/15': 'age16', 'ca/PG': 'age10', 'ca/14A': 'age16', 'ca/18A': 'age18', 'ca/R': 'age18', 'ca/A': 'age18',
	'ca/E': 'all', 'au/PG': 'age10', 'es/A': 'all', 'it/T': 'all', 'it/VM14': 'age16', 'it/VM18': 'age18',
};

/** The band of a rating as Plex stores it ("PG-13", "fr/12", "de/16", "NR"), null for one the table does not know */
export function audienceBandOf(contentRating: string | null | undefined): AudienceBand | null {
	const raw = (contentRating || '').trim();
	if (!raw) return 'unrated';
	const slash = raw.indexOf('/');
	const country = slash > 0 ? raw.slice(0, slash).toLowerCase() : null;
	const value = (slash > 0 ? raw.slice(slash + 1) : raw).trim();
	const upper = value.toUpperCase();
	const warned = /^(.+?)\s+AVEC AVERTISSEMENT$/.exec(upper);
	if (warned) return audienceBandOf(country ? `${country}/${warned[1]}` : warned[1]);
	const named = NAMED_BANDS[upper] ?? (country ? COUNTRY_BANDS[`${country}/${upper}`] : undefined);
	if (named) return named;
	const number = /^(?:FSK\s*)?(\d{1,2})\+?$/.exec(upper);
	if (number) {
		const age = Number(number[1]);
		return age <= 6 ? 'all' : age <= 10 ? 'age10' : age <= 12 ? 'age12' : age <= 16 ? 'age16' : 'age18';
	}
	return null;
}

/** A title without accents, apostrophes or case, for the search ("Élan" finds "elan", "L'Été" finds "lete") */
export function titleFold(title: string): string {
	let folded = title;
	try {
		folded = folded.normalize('NFD');
	} catch {
		// an engine without normalize keeps the accents
	}
	return folded
		.replace(/[\u0300-\u036f]/g, '')
		.replace(/[\u2019'`\u00b4]/g, '')
		.replace(/œ/gi, 'oe')
		.replace(/æ/gi, 'ae')
		.replace(/ß/g, 'ss')
		.toLowerCase()
		.replace(/\s+/g, ' ')
		.trim();
}

const compareText = (a: string, b: string): number => (a < b ? -1 : a > b ? 1 : 0);

/** The films in an order: newest year first then by title (the Immich timeline is newest first), unknown year last */
export function sortFilms(items: PlexItem[], sort: FilmSort): PlexItem[] {
	const copy = items.slice();
	const byTitle = (a: PlexItem, b: PlexItem) => compareText(a.sortTitle, b.sortTitle);
	if (sort === 'title') return copy.sort(byTitle);
	if (sort === 'added') return copy.sort((a, b) => (b.addedAt ?? 0) - (a.addedAt ?? 0) || byTitle(a, b));
	const sign = sort === 'yearNewest' ? -1 : 1;
	return copy.sort((a, b) => {
		if (a.year === null || b.year === null) return a.year === b.year ? byTitle(a, b) : a.year === null ? 1 : -1;
		return sign * (a.year - b.year) || byTitle(a, b);
	});
}

/**
 * The films that pass the filters and the search; between kinds the filters narrow, within a kind they add up. found:
 * the ratingKeys the server's search gave for that text, which pass the search too
 */
export function filterFilms(items: PlexItem[], filters: FilmFilters, search: string, found?: Set<string> | null): PlexItem[] {
	const query = titleFold(search);
	const years = filters.years;
	const decades = filters.decades;
	return items.filter((item) => {
		if (filters.unwatched && item.viewCount > 0) return false;
		if (years.length || decades.length) {
			const y = item.year;
			if (y === null) return false;
			if (years.indexOf(y) < 0 && decades.indexOf(Math.floor(y / 10) * 10) < 0) return false;
		}
		if (filters.bands.length) {
			const band = audienceBandOf(item.contentRating);
			if (!band || filters.bands.indexOf(band) < 0) return false;
		}
		if (query && titleFold(item.title).indexOf(query) < 0 && !(found && found.has(item.ratingKey))) return false;
		return true;
	});
}

/** The values the filter popup offers, from the films themselves, with how many films hold each */
export function filterChoices(items: PlexItem[]): {decades: {value: number; count: number}[]; years: {value: number; count: number}[]; bands: {value: AudienceBand; count: number}[]} {
	const decades = new Map<number, number>();
	const years = new Map<number, number>();
	const bands = new Map<AudienceBand, number>();
	for (const item of items) {
		if (item.year !== null) {
			years.set(item.year, (years.get(item.year) ?? 0) + 1);
			const d = Math.floor(item.year / 10) * 10;
			decades.set(d, (decades.get(d) ?? 0) + 1);
		}
		const band = audienceBandOf(item.contentRating);
		if (band) bands.set(band, (bands.get(band) ?? 0) + 1);
	}
	const list = <T>(map: Map<T, number>, order: (a: T, b: T) => number) =>
		Array.from(map.keys())
			.sort(order)
			.map((value) => ({value, count: map.get(value)!}));
	return {
		decades: list(decades, (a, b) => b - a),
		years: list(years, (a, b) => b - a),
		bands: list(bands, (a, b) => AUDIENCE_BANDS.indexOf(a) - AUDIENCE_BANDS.indexOf(b)),
	};
}

/** The films in groups of one year each (the year headers of the page), for the orders by year */
export function groupByYear(items: PlexItem[]): {year: number | null; items: PlexItem[]}[] {
	const groups: {year: number | null; items: PlexItem[]}[] = [];
	for (const item of items) {
		const last = groups[groups.length - 1];
		if (last && last.year === item.year) last.items.push(item);
		else groups.push({year: item.year, items: [item]});
	}
	return groups;
}

/** The part of a film watched, 0 to 1, null when it was not started or was watched to the end */
export function watchedPart(item: Pick<PlexItem, 'viewOffsetMs' | 'durationMs'>): number | null {
	if (!item.viewOffsetMs || !item.durationMs || item.durationMs <= 0) return null;
	const part = item.viewOffsetMs / item.durationMs;
	return part > 0 && part < 1 ? part : null;
}
