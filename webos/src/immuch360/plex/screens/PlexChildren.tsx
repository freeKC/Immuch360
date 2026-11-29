// Immuch360: a show's seasons, and a season's episodes (/library/metadata/{ratingKey}/children). OK on a season opens
// its episodes, OK on an episode its page with Play and Resume. The Android TV app browses shows by their folders; the
// TV app keeps that (the folders of a show library), and adds these screens, which the task of 29 November asked for.

import React, {useCallback} from 'react';
import {t} from '../../i18n';
import {parseItems, type PlexItem} from '../parse';
import {Poster, useLoad, useScreenFocus, useServer, useComeBack} from '../ui';
import type {PlexNavigation} from '../PlexPanel';
import {ErrorLine, Notice, Page} from './Page';
import plex from '../plex.module.less';

export const CHILDREN_ID = 'plex-children';

/** "S2 E5" of an episode, the season's title of a season */
export function childLabel(item: PlexItem): string | null {
	if (item.type === 'episode') return t('webos_plex_episode_number', {season: item.parentIndex ?? 0, episode: item.index ?? 0});
	if (item.type === 'season') return item.leafCount !== null ? t('webos_plex_episodes_count', {count: item.leafCount}) : null;
	return item.year ? String(item.year) : null;
}

export const PlexChildren: React.FC<{nav: PlexNavigation; sourceId: string; ratingKey: string; title: string; focusKey: string | null}> = ({nav, sourceId, ratingKey, title, focusKey}) => {
	const server = useServer(sourceId);
	const open = server.data;
	const children = useLoad(open ? `server:${sourceId}:children:${ratingKey}` : null, (signal) =>
		open!.client.json(`/library/metadata/${encodeURIComponent(ratingKey)}/children`, undefined, {signal}).then((json) => parseItems(json).items)
	);
	useComeBack(open, children.error, children.retry);
	useScreenFocus(CHILDREN_ID, !!children.data || !!children.error || !!server.error, focusKey);
	const select = useCallback(
		(item: PlexItem) =>
			item.type === 'season' || item.type === 'show'
				? nav.push({kind: 'children', sourceId, ratingKey: item.ratingKey, title: item.showTitle ? `${item.showTitle}, ${item.title}` : item.title})
				: nav.push({kind: 'item', sourceId, ratingKey: item.ratingKey}),
		[nav, sourceId]
	);
	const retry = useCallback(() => {
		server.retry();
		children.retry();
	}, [server, children]);
	const list = children.data;
	const episodes = !!list && list.some((item) => item.type === 'episode');
	return (
		<Page spotlightId={CHILDREN_ID} title={title} subtitle={list ? (episodes ? t('webos_plex_episodes_count', {count: list.length}) : t('webos_plex_seasons_count', {count: list.length})) : null} onBack={nav.back}>
			{children.loading && <Notice>{t('network_share_loading')}</Notice>}
			<ErrorLine error={server.error || children.error} onRetry={retry} />
			{list && list.length === 0 && <Notice>{t('network_share_empty_folder')}</Notice>}
			{open && list && (
				<div className={plex.posterGrid}>
					{list.map((item) => (
						<Poster
							key={item.ratingKey}
							server={open}
							item={item}
							plexKey={`child:${item.ratingKey}`}
							onSelect={select}
							wide={item.type === 'episode'}
							secondary={childLabel(item)}
						/>
					))}
				</div>
			)}
		</Page>
	);
};
