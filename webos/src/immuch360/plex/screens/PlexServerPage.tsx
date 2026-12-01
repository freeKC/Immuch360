// Immuch360: a Plex server on the TV: "On Deck" (the films and episodes to go on with, as Plex keeps them for the
// account), then its libraries: a film library opens on its films page, a show library on its shows, photos and other
// videos on their folders. Connecting tries the remembered address first, then the others (at home first). A server
// that does not answer says so plainly, with Retry; one that answered earlier in this run "stopped answering" (the
// sleeping NAS of the Flutter app's release 46). Edit opens its form (name, the library it opens on, its address
// outside home, its address and token); Remove forgets it and its token on the TV. A server given a library to open on
// (the Flutter app's start folder) shows that library when it is opened from the servers, its page staying behind it.

import React, {useCallback, useEffect, useRef, useState} from 'react';
import Button from '@enact/sandstone/Button';
import {t} from '../../i18n';
import {SourceTile} from '../../sources/SourceTile';
import {parseItems, parseSections, type PlexItem, type PlexSection} from '../parse';
import {removeServer} from '../servers';
import {Poster, forgetLoaded, useLoad, useScreenFocus, useServer, useComeBack} from '../ui';
import type {PlexNavigation} from '../PlexPanel';
import {ErrorLine, Notice, Page, pageCss as css} from './Page';
import plex from '../plex.module.less';

export const SERVER_ID = 'plex-server';

const sectionIcon = (section: PlexSection) => (section.type === 'photo' ? 'picture' : section.type === 'show' ? 'list' : section.films ? 'movies' : 'folder');

/** The words under a library's tile */
export function sectionKind(section: PlexSection): string {
	if (section.type === 'photo') return t('webos_plex_library_photos');
	if (section.type === 'show') return t('webos_plex_library_shows');
	return section.films ? t('plex_films_button') : t('webos_plex_library_videos');
}

export const PlexServerPage: React.FC<{nav: PlexNavigation; sourceId: string; started?: boolean; focusKey: string | null}> = ({nav, sourceId, started = false, focusKey}) => {
	const server = useServer(sourceId);
	const open = server.data;
	const sections = useLoad(open ? `server:${sourceId}:sections` : null, (signal) => open!.client.json('/library/sections', undefined, {signal}).then(parseSections));
	useComeBack(open, sections.error, sections.retry);
	const onDeck = useLoad(open ? `server:${sourceId}:ondeck` : null, (signal) =>
		open!.client
			.json('/library/onDeck', {'X-Plex-Container-Start': 0, 'X-Plex-Container-Size': 20}, {signal})
			.then((json) => parseItems(json).items)
			.catch(() => [] as PlexItem[])
	);
	const [confirm, setConfirm] = useState(false);
	useScreenFocus(SERVER_ID, !!sections.data || !!server.error || !!sections.error, focusKey, sections.data?.[0] ? `section:${sections.data[0].key}` : null);

	const list = sections.data;
	const openSection = useCallback(
		(key: string) => {
			const section = list?.find((s) => s.key === key);
			if (!section) return;
			if (section.type === 'movie' && section.films) nav.push({kind: 'grid', sourceId, section});
			else if (section.type === 'show') nav.push({kind: 'grid', sourceId, section});
			else nav.push({kind: 'folder', sourceId, ref: `/library/sections/${encodeURIComponent(section.key)}/folder`, name: section.title});
		},
		[list, nav, sourceId]
	);
	// The library the server opens on, once, when it is opened from the servers (not when coming back from it)
	const startDone = useRef(started);
	const start = open?.source.startSection ?? null;
	useEffect(() => {
		if (startDone.current || !start || !list) return;
		startDone.current = true;
		if (!list.some((s) => s.key === start)) return;
		// Kept with the screen, so that coming back to it does not open the library again
		nav.keep({kind: 'server', sourceId, started: true});
		openSection(start);
	}, [start, list, openSection, nav, sourceId]);
	// Back from Edit (or after its Save) comes to this page: a start library chosen there must not open at once
	const edit = useCallback(() => {
		nav.keep({kind: 'server', sourceId, started: true});
		nav.push({kind: 'address', sourceId});
	}, [nav, sourceId]);
	const openItem = useCallback((item: PlexItem) => nav.push({kind: 'item', sourceId, ratingKey: item.ratingKey}), [nav, sourceId]);
	const toggle = useCallback(() => setConfirm((on) => !on), []);
	const remove = useCallback(() => {
		removeServer(sourceId);
		forgetLoaded(`server:${sourceId}`);
		nav.home();
	}, [nav, sourceId]);
	const retry = useCallback(() => {
		server.retry();
		sections.retry();
	}, [server, sections]);

	const name = open?.source.name ?? '';
	return (
		<Page
			spotlightId={SERVER_ID}
			title={name || t('network_share_type_plex')}
			subtitle={open ? t('network_share_type_plex') : null}
			onBack={nav.back}
			actions={
				<>
					<Button size="small" icon="edit" onClick={edit} data-plex-key="edit">
						{t('edit')}
					</Button>
					<Button size="small" icon="trash" onClick={toggle} data-plex-key="remove">
						{t('remove')}
					</Button>
				</>
			}
		>
			{confirm && (
				<div>
					<Notice>{t('plex_remove_confirm', {name})}</Notice>
					<Notice>{t('plex_remove_note_plex_tv')}</Notice>
					<div className={css.row}>
						<Button onClick={remove} data-plex-key="remove-confirm">
							{t('remove')}
						</Button>
						<Button onClick={toggle}>{t('cancel')}</Button>
					</div>
				</div>
			)}
			{(server.loading || sections.loading) && <Notice>{t('plex_signin_connecting')}</Notice>}
			<ErrorLine error={server.error || sections.error} onRetry={retry} />
			{onDeck.data && onDeck.data.length > 0 && open && (
				<>
					<div className={css.section}>{t('webos_plex_on_deck')}</div>
					<div className={plex.rowList}>
						{onDeck.data.slice(0, 7).map((item) => (
							<Poster
								key={item.ratingKey}
								server={open}
								item={item}
								plexKey={`deck:${item.ratingKey}`}
								onSelect={openItem}
								wide={item.type === 'episode'}
								secondary={item.type === 'episode' ? item.showTitle : item.year ? String(item.year) : null}
							/>
						))}
					</div>
				</>
			)}
			{list && (
				<>
					<div className={css.section}>{t('webos_plex_libraries')}</div>
					{list.length === 0 && <Notice>{t('webos_plex_no_library')}</Notice>}
					<div className={css.grid}>
						{list.map((section) => (
							<div key={section.key} data-plex-key={`section:${section.key}`}>
								<SourceTile icon={sectionIcon(section)} title={section.title} secondary={sectionKind(section)} value={section.key} onSelect={openSection} />
							</div>
						))}
					</div>
				</>
			)}
		</Page>
	);
};
