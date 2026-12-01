// Immuch360: "Films" of the Plex page on the TV (row C10, the Films entry of the Android TV app's Library tab): the film
// libraries of every Plex server kept on the TV, to choose one; with only one, its films page opens at once. A server
// that does not answer leaves its libraries out and says so; none at all says "No film library on your Plex servers".

import React, {useCallback, useEffect, useRef} from 'react';
import {t} from '../../i18n';
import {SourceTile} from '../../sources/SourceTile';
import {parseSections, type PlexSection} from '../parse';
import {plexServers} from '../servers';
import {useLoad, usePlexContext, useScreenFocus} from '../ui';
import type {PlexNavigation} from '../PlexPanel';
import {ErrorLine, Notice, Page, pageCss as css} from './Page';

export const FILMS_ID = 'plex-films';

interface FilmLibrary {
	sourceId: string;
	serverName: string;
	section: PlexSection;
}

const libraryKey = (l: FilmLibrary) => `${l.sourceId}|${l.section.key}`;

export const PlexFilmLibraries: React.FC<{nav: PlexNavigation; focusKey: string | null}> = ({nav, focusKey}) => {
	const {open} = usePlexContext();
	const loaded = useLoad('films:libraries', async () => {
		const servers = plexServers();
		const libraries: FilmLibrary[] = [];
		let failed: unknown = null;
		await Promise.all(
			servers.map(async (source) => {
				try {
					const server = await open(source.id);
					const sections = parseSections(await server.client.json('/library/sections'));
					for (const section of sections) if (section.type === 'movie' && section.films) libraries.push({sourceId: source.id, serverName: server.source.name, section});
				} catch (error) {
					failed = failed ?? error;
				}
			})
		);
		libraries.sort((a, b) => (a.serverName + a.section.title).localeCompare(b.serverName + b.section.title));
		return {libraries, failed};
	});
	const libraries = loaded.data?.libraries ?? null;
	const first = libraries?.[0] ? `library:${libraryKey(libraries[0])}` : null;
	useScreenFocus(FILMS_ID, !!loaded.data || !!loaded.error, focusKey, first);

	// One film library in all: its films page at once, as the Flutter app skips the choice
	const went = useRef(false);
	useEffect(() => {
		if (went.current || focusKey || !libraries || libraries.length !== 1 || loaded.data?.failed) return;
		went.current = true;
		const only = libraries[0]!;
		nav.replace({kind: 'grid', sourceId: only.sourceId, section: only.section});
	}, [libraries, focusKey, loaded.data, nav]);

	const pick = useCallback(
		(value: string) => {
			const library = libraries?.find((l) => libraryKey(l) === value);
			if (library) nav.push({kind: 'grid', sourceId: library.sourceId, section: library.section});
		},
		[libraries, nav]
	);

	return (
		<Page spotlightId={FILMS_ID} title={t('plex_films_button')} subtitle={t('plex_films_choose_library')} onBack={nav.back}>
			{loaded.loading && <Notice>{t('network_share_loading')}</Notice>}
			<ErrorLine error={loaded.error ?? loaded.data?.failed ?? null} onRetry={loaded.retry} />
			{libraries && libraries.length === 0 && <Notice>{t('plex_films_no_library')}</Notice>}
			{libraries && libraries.length > 0 && (
				<div className={css.grid}>
					{libraries.map((l) => (
						<div key={libraryKey(l)} data-plex-key={`library:${libraryKey(l)}`}>
							<SourceTile icon="movies" title={l.section.title} secondary={l.serverName} value={libraryKey(l)} onSelect={pick} />
						</div>
					))}
				</div>
			)}
		</Page>
	);
};
