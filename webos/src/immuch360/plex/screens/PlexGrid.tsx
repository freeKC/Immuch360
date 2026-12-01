// Immuch360: the films page of a Plex film library on the TV, and the shows page of a show library: every poster, 7 a
// row, under year headers with their counts when the order is by year (newest first by default, as the Android TV
// app); the order (year newest or oldest, title, recently added), the filters (not watched, decades, years, audience
// bands from the content ratings) and the search (accents and apostrophes ignored, 300 ms after the last key). Back
// closes the filters, then clears the search, then goes back. The focus comes on the first poster, or back on the one
// left; the rows of posters are mounted near the screen only, their pictures too (ui.tsx, PosterRows). The search also
// takes what the server's own search finds for the text (/hubs/search: original titles, other spellings), as the
// Android TV app; a page of the library that failed after the first leaves the films read so far with "Some films
// could not be loaded" and Retry. OK held on a poster opens its menu: its title and year, Play (row D9).

import React, {useCallback, useEffect, useMemo, useRef, useState} from 'react';
import Button from '@enact/sandstone/Button';
import {FieldRow} from '../../../components/FieldRow/FieldRow';
import {useWebOSKeys} from '../../../hooks/useWebOSKeys';
import {i18nKey, t} from '../../i18n';
import {ChoiceButton} from '../../sources/SourceTile';
import {FILM_SORTS, NO_FILTERS, filterChoices, filterFilms, groupByYear, isFiltered, loadLibraryItems, searchLibrary, sortFilms, type AudienceBand, type FilmFilters, type FilmSort} from '../films';
import {parseDetails, type PlexItem} from '../parse';
import {resumeSeconds} from '../playback';
import {plexErrorText} from '../messages';
import {EAGER_ROWS, POSTER_COLUMNS, PosterRows, RowWindow, focusPlexKey, forgetLoaded, useLoad, useScreenFocus, useServer, useComeBack} from '../ui';
import type {PlexNavigation, PlexScreen} from '../PlexPanel';
import {ErrorLine, Notice, Page, pageCss as css} from './Page';
import plex from '../plex.module.less';

export const GRID_ID = 'plex-grid';
const SEARCH_DELAY_MS = 300;

export interface GridState {
	sort: FilmSort;
	filters: FilmFilters;
	search: string;
}

const SORT_KEYS: Record<FilmSort, string> = {
	yearNewest: i18nKey('plex_films_sort_year_newest'),
	yearOldest: i18nKey('plex_films_sort_year_oldest'),
	title: i18nKey('plex_films_sort_title'),
	added: i18nKey('plex_films_sort_added'),
};

const BAND_KEYS: Record<AudienceBand, string> = {
	all: i18nKey('plex_films_audience_all'),
	age10: i18nKey('plex_films_audience_10'),
	age12: i18nKey('plex_films_audience_12'),
	age16: i18nKey('plex_films_audience_16'),
	age18: i18nKey('plex_films_audience_18'),
	unrated: i18nKey('plex_films_audience_unrated'),
};

const toggled = <T,>(list: T[], value: T): T[] => (list.indexOf(value) >= 0 ? list.filter((v) => v !== value) : list.concat([value]));

type GridScreen = Extract<PlexScreen, {kind: 'grid'}>;

const itemKey = (item: PlexItem) => `item:${item.ratingKey}`;

export const PlexGrid: React.FC<{nav: PlexNavigation; screen: GridScreen; focusKey: string | null}> = ({nav, screen, focusKey}) => {
	const {sourceId, section} = screen;
	const shows = section.type === 'show';
	const server = useServer(sourceId);
	const open = server.data;
	const itemsKey = open ? `server:${sourceId}:all:${section.key}` : null;
	const items = useLoad(itemsKey, (signal) => loadLibraryItems(open!.client, section.key, {type: shows ? 2 : 1, signal}));
	useComeBack(open, items.error, items.retry);
	const [state, setState] = useState<GridState>(() => screen.state ?? {sort: 'yearNewest', filters: NO_FILTERS, search: ''});
	const [typed, setTyped] = useState(state.search);
	const [filtersOpen, setFiltersOpen] = useState(false);

	// The state goes with the screen, for when it comes back from a film
	const {keep} = nav;
	useEffect(() => keep({...screen, state}), [state]); // eslint-disable-line react-hooks/exhaustive-deps

	useEffect(() => {
		if (typed === state.search) return undefined;
		const timer = setTimeout(() => setState((s) => ({...s, search: typed})), SEARCH_DELAY_MS);
		return () => clearTimeout(timer);
	}, [typed, state.search]);

	const all = items.data;
	// What the server's search finds for the text, among the items of this library
	const found = useLoad(open && state.search.trim().length >= 2 ? `server:${sourceId}:search:${section.key}:${state.search.trim().toLowerCase()}` : null, (signal) =>
		searchLibrary(open!.client, section.key, state.search, {type: shows ? 2 : 1, signal}).then((list) => list.map((i) => i.ratingKey))
	);
	const foundKeys = useMemo(() => (found.data ? new Set(found.data) : null), [found.data]);
	const shown = useMemo(() => (all ? sortFilms(filterFilms(all, state.filters, state.search, foundKeys), state.sort) : []), [all, state, foundKeys]);
	const groups = useMemo(() => (state.sort === 'yearNewest' || state.sort === 'yearOldest' ? groupByYear(shown) : [{year: null, items: shown, flat: true}]), [shown, state.sort]);
	// The rows of posters above each group, for the first rows mounted from the start
	const rowsBefore = useMemo(
		() => groups.reduce<number[]>((out, _group, index) => out.concat([index ? out[index - 1]! + Math.ceil(groups[index - 1]!.items.length / POSTER_COLUMNS) : 0]), []),
		[groups]
	);

	const closeFilters = useCallback(() => setFiltersOpen(false), []);
	const clearSearch = useCallback(() => {
		setTyped('');
		setState((s) => ({...s, search: ''}));
	}, []);

	useScreenFocus(GRID_ID, !!all || !!items.error || !!server.error, focusKey, shown[0] ? itemKey(shown[0]) : null);
	// The filters take the focus on their "Show the films"; closed, it goes back to the Filters button
	const filtersWereOpen = useRef(false);
	useEffect(() => {
		if (!filtersOpen && !filtersWereOpen.current) return undefined;
		filtersWereOpen.current = filtersOpen;
		const raf = requestAnimationFrame(() => focusPlexKey(filtersOpen ? 'filters-apply' : 'filters'));
		return () => cancelAnimationFrame(raf);
	}, [filtersOpen]);

	const nextSort = useCallback(() => setState((s) => ({...s, sort: FILM_SORTS[(FILM_SORTS.indexOf(s.sort) + 1) % FILM_SORTS.length]!})), []);
	const openFilters = useCallback(() => setFiltersOpen(true), []);
	const folders = useCallback(() => nav.push({kind: 'folder', sourceId, ref: `/library/sections/${encodeURIComponent(section.key)}/folder`, name: section.title}), [nav, sourceId, section]);
	const refresh = useCallback(() => {
		if (itemsKey) forgetLoaded(itemsKey);
		items.retry();
	}, [itemsKey, items]);
	const openItem = useCallback(
		(item: PlexItem) =>
			item.type === 'show'
				? nav.push({kind: 'children', sourceId, ratingKey: item.ratingKey, title: item.title})
				: nav.push({kind: 'item', sourceId, ratingKey: item.ratingKey, hint: {title: item.title, year: item.year, sectionKey: section.key}}),
		[nav, sourceId, section.key]
	);
	// OK held on a poster: its menu (title and year, Play); Back closes it
	const [held, setHeld] = useState<PlexItem | null>(null);
	const [heldError, setHeldError] = useState<unknown>(null);
	const hold = useCallback((item: PlexItem) => {
		setHeldError(null);
		setHeld(item);
	}, []);
	const closeHeld = useCallback(() => setHeld(null), []);
	useEffect(() => {
		if (!held) return undefined;
		const raf = requestAnimationFrame(() => focusPlexKey('held-play'));
		return () => cancelAnimationFrame(raf);
	}, [held]);
	const playHeld = useCallback(async () => {
		if (!held || !open) return;
		if (held.type === 'show') {
			setHeld(null);
			openItem(held);
			return;
		}
		try {
			const details = parseDetails(await open.client.json(`/library/metadata/${encodeURIComponent(held.ratingKey)}`, {includeGuids: 1}));
			if (!details) throw new Error('no item');
			setHeld(null);
			nav.push({kind: 'player', request: {sourceId, details, mediaId: null, startAt: resumeSeconds(details.viewOffsetMs, details.durationMs) ?? 0}});
		} catch (error) {
			setHeldError(error);
		}
	}, [held, open, openItem, nav, sourceId]);
	useWebOSKeys({onBack: held ? closeHeld : filtersOpen ? closeFilters : state.search ? clearSearch : undefined});
	const retry = useCallback(() => {
		server.retry();
		items.retry();
	}, [server, items]);

	if (filtersOpen && all) {
		return <Filters items={all} state={state} onChange={setState} onClose={closeFilters} shows={shows} />;
	}

	const count = shown.length;
	return (
		<Page
			spotlightId={GRID_ID}
			title={section.title}
			subtitle={all ? (shows ? t('webos_plex_shows_count', {count}) : t('plex_films_count', {count})) : null}
			onBack={nav.back}
		>
			<div className={plex.toolbar}>
				<FieldRow value={typed} onChange={setTyped} placeholder={t('plex_films_search_hint')} />
				<Button size="small" onClick={nextSort} data-plex-key="sort">
					{`${t('plex_films_filter_sort')}: ${t(SORT_KEYS[state.sort])}`}
				</Button>
				<Button size="small" icon="list" onClick={openFilters} selected={isFiltered(state.filters)} data-plex-key="filters">
					{t('webos_plex_filters')}
				</Button>
				{!shows && (
					<Button size="small" icon="folder" onClick={folders}>
						{t('plex_films_show_folders')}
					</Button>
				)}
				<Button size="small" icon="refresh" onClick={refresh} aria-label={t('webos_plex_refresh')} />
			</div>
			{items.loading && <Notice>{t('network_share_loading')}</Notice>}
			<ErrorLine error={server.error || items.error} onRetry={retry} />
			{all && all.failed && <ErrorLine error={all.failed} onRetry={refresh} text={`${t('plex_films_page_failed')} ${plexErrorText(all.failed)}`} />}
			{held && (
				<div className={plex.heldMenu} data-plex-held="">
					<div className={css.section}>{held.year ? `${held.title} (${held.year})` : held.title}</div>
					<div className={css.row}>
						<span data-plex-key="held-play">
							<Button icon="play" onClick={playHeld}>
								{t('play')}
							</Button>
						</span>
						<Button onClick={closeHeld}>{t('cancel')}</Button>
					</div>
					{heldError ? <div className={css.error}>{plexErrorText(heldError)}</div> : null}
				</div>
			)}
			{all && all.length === 0 && <Notice>{shows ? t('webos_plex_no_shows') : t('plex_films_empty')}</Notice>}
			{all && all.length > 0 && count === 0 && <Notice>{state.search ? t('plex_films_no_results', {text: state.search}) : t('plex_films_filter_empty')}</Notice>}
			{open && (
				<RowWindow>
					{groups.map((group, index) => (
						<div key={`${group.year ?? 'none'}:${index}`}>
							{!('flat' in group) && (
								<div className={plex.yearHeader}>
									{group.year === null ? t('plex_films_year_unknown') : String(group.year)}
									{` · ${shows ? t('webos_plex_shows_count', {count: group.items.length}) : t('plex_films_count', {count: group.items.length})}`}
								</div>
							)}
							<PosterRows server={open} items={group.items} keyOf={itemKey} onSelect={openItem} onHold={hold} pinnedKey={focusKey} eagerRows={Math.max(0, EAGER_ROWS - rowsBefore[index]!)} />
						</div>
					))}
				</RowWindow>
			)}
		</Page>
	);
};

const FILTERS_ID = 'plex-filters';

const Filters: React.FC<{items: PlexItem[]; state: GridState; onChange: (next: GridState) => void; onClose: () => void; shows: boolean}> = ({items, state, onChange, onClose, shows}) => {
	const choices = useMemo(() => filterChoices(items), [items]);
	const [filters, setFilters] = useState(state.filters);
	const result = useMemo(() => filterFilms(items, filters, state.search).length, [items, filters, state.search]);
	const toggleUnwatched = useCallback(() => setFilters((f) => ({...f, unwatched: !f.unwatched})), []);
	const toggleDecade = useCallback((value: string) => setFilters((f) => ({...f, decades: toggled(f.decades, Number(value))})), []);
	const toggleYear = useCallback((value: string) => setFilters((f) => ({...f, years: toggled(f.years, Number(value))})), []);
	const toggleBand = useCallback((value: string) => setFilters((f) => ({...f, bands: toggled(f.bands, value as AudienceBand)})), []);
	const apply = useCallback(() => {
		onChange({...state, filters});
		onClose();
	}, [onChange, onClose, state, filters]);
	const clear = useCallback(() => setFilters(NO_FILTERS), []);
	return (
		<Page spotlightId={FILTERS_ID} title={t('webos_plex_filters')} subtitle={shows ? t('webos_plex_shows_count', {count: result}) : t('plex_films_filter_count', {count: result})} onBack={onClose}>
			<div className={plex.chips}>
				<ChoiceButton value="unwatched" selected={filters.unwatched} onSelect={toggleUnwatched}>
					{t('plex_films_filter_unwatched')}
				</ChoiceButton>
			</div>
			{choices.decades.length > 0 && (
				<>
					<div className={css.section}>{t('webos_plex_filter_decades')}</div>
					<div className={plex.chips}>
						{choices.decades.map(({value, count}) => (
							<ChoiceButton key={value} value={String(value)} selected={filters.decades.indexOf(value) >= 0} onSelect={toggleDecade}>
								{`${t('plex_films_filter_decade', {decade: value})} (${count})`}
							</ChoiceButton>
						))}
					</div>
				</>
			)}
			{choices.years.length > 0 && (
				<>
					<div className={css.section}>{t('plex_films_filter_year')}</div>
					<div className={plex.chips}>
						{choices.years.map(({value, count}) => (
							<ChoiceButton key={value} value={String(value)} selected={filters.years.indexOf(value) >= 0} onSelect={toggleYear}>
								{`${value} (${count})`}
							</ChoiceButton>
						))}
					</div>
				</>
			)}
			{choices.bands.length > 0 && (
				<>
					<div className={css.section}>{t('plex_films_filter_audience')}</div>
					<div className={plex.chips}>
						{choices.bands.map(({value, count}) => (
							<ChoiceButton key={value} value={value} selected={filters.bands.indexOf(value) >= 0} onSelect={toggleBand}>
								{`${t(BAND_KEYS[value])} (${count})`}
							</ChoiceButton>
						))}
					</div>
					<Notice>{t('plex_films_audience_note')}</Notice>
				</>
			)}
			<div className={css.row}>
				<span data-plex-key="filters-apply">
					<Button onClick={apply}>{shows ? t('webos_plex_show_shows') : t('plex_films_filter_apply')}</Button>
				</span>
				<Button onClick={clear}>{t('webos_plex_filters_clear')}</Button>
			</div>
		</Page>
	);
};
