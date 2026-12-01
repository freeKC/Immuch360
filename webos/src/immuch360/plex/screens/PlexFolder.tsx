// Immuch360: the folders of a Plex library on the TV (Plex's folder view, a photo library falling back to its albums):
// a folder per tile, the photos of the folder in one first tile that opens the app's own grid, viewer and slideshow
// (360° photos included), and each video as a tile that plays it (rows C5 and C9: the Android TV app opens the player
// on the videos of a folder, with the previous and the next one), from Plex's position, the server converting it when
// the TV cannot play it. Pages of 200, 20 000 entries per folder at most, as the Flutter app reads them. A folder or a
// video the server no longer knows (a rescan gives new keys, row B8) is looked for again once by its name in the folder
// above it.

import React, {useCallback, useEffect, useMemo, useRef, useState} from 'react';
import {AssetGridView} from '../../../components/AssetGridView';
import {RepositoryProvider} from '../../../domain/RepositoryContext';
import type {DayGroup} from '../../../domain/types';
import {t} from '../../i18n';
import {SourceRepository} from '../../sources/repository';
import {SourceTile} from '../../sources/SourceTile';
import type {BridgeInfo, ListedFile} from '../../sources/types';
import {PlexError, type PlexServerClient} from '../client';
import {titleFold} from '../films';
import {parseDetails, parseFolder, type FolderEntry, type PlexItem} from '../parse';
import {directUrl, pictureUrl, resumeSeconds} from '../playback';
import {PosterRows, RowWindow, focusPlexKey, forgetLoaded, useLoad, useScreenFocus, useServer, type OpenServer, useComeBack} from '../ui';
import type {PlexNavigation} from '../PlexPanel';
import {ErrorLine, Notice, Page, pageCss as css} from './Page';

export const FOLDER_ID = 'plex-folder';
const PAGE = 200;
const MAX_ENTRIES = 20000;

/** Every entry of a folder, in pages; a photo library whose folder view is refused shows its albums */
export async function listFolder(client: PlexServerClient, ref: string, signal?: AbortSignal): Promise<FolderEntry[]> {
	const read = async (path: string) => {
		const entries: FolderEntry[] = [];
		let start = 0;
		for (;;) {
			const page = parseFolder(await client.json(path, {'X-Plex-Container-Start': start, 'X-Plex-Container-Size': PAGE}, {signal}), path);
			entries.push(...page.entries);
			start += page.count;
			const more = page.totalSize === null ? page.count >= PAGE : start < page.totalSize;
			if (!page.count || !more || start >= MAX_ENTRIES) return entries;
		}
	};
	try {
		return await read(ref);
	} catch (error) {
		const folderView = /^\/library\/sections\/([^/]+)\/folder$/.exec(ref);
		if (folderView && error instanceof PlexError && (error.status === 400 || error.status === 404 || error.status === 410)) return read(`/library/sections/${folderView[1]}/all`);
		throw error;
	}
}

const NO_BRIDGE: BridgeInfo = {port: 0, token: '', host: '', node: '', smb: false};

/** The photos of a folder as the files of the app's grid and viewer, read from the server by the page itself */
function photoRepository(server: OpenServer, photos: FolderEntry[]): SourceRepository {
	const files: ListedFile[] = photos.map((p) => ({ref: p.ref, name: p.name, kind: 'image', mime: null, size: p.size, width: p.width, height: p.height, thumb: p.thumb, modified: p.addedAt}));
	const screen = {width: Math.min(3840, window.screen?.width || 1920), height: Math.min(2160, window.screen?.height || 1080)};
	return new SourceRepository(NO_BRIDGE, server.source, files, {
		unsupportedCaption: t('webos_not_on_tv'),
		screen,
		fetch: (url, init) => fetch(url, init),
		urlFor: (route, file, extra) => {
			const {client, mediaToken} = server;
			if (route === 'thumb') return pictureUrl(client, String(extra?.t ?? file.thumb ?? file.ref), 320, 240, mediaToken) ?? '';
			if (route === 'photo') return pictureUrl(client, file.ref, Number(extra?.w) || screen.width, Number(extra?.h) || screen.height, mediaToken) ?? '';
			if (route === 'file') return directUrl(client, {id: 0, key: file.ref, file: null, size: null, container: null, durationMs: null, streams: []}, mediaToken);
			return '';
		},
	});
}

const videoKey = (item: PlexItem) => `video:${item.ratingKey}`;
const noSecondary = () => null;

const asItem = (entry: FolderEntry): PlexItem => ({
	ratingKey: entry.ratingKey ?? entry.ref,
	type: 'clip',
	title: entry.name,
	sortTitle: entry.name.toLowerCase(),
	year: null,
	thumb: entry.thumb,
	art: null,
	contentRating: null,
	durationMs: entry.durationMs,
	viewOffsetMs: null,
	viewCount: 0,
	addedAt: entry.addedAt,
	index: null,
	parentIndex: null,
	showTitle: null,
	leafCount: null,
	viewedLeafCount: null,
	grandparentRatingKey: null,
	parentRatingKey: null,
});

/** The details of a video of a folder; one the server no longer knows is looked for again by its name in the folder */
export async function videoDetails(server: OpenServer, sourceId: string, folderRef: string, ratingKey: string, name: string) {
	const read = (key: string) => server.client.json(`/library/metadata/${encodeURIComponent(key)}`, {includeGuids: 1}).then(parseDetails);
	try {
		return await read(ratingKey);
	} catch (error) {
		if (!(error instanceof PlexError) || error.code !== 'not_found') throw error;
		forgetLoaded(`server:${sourceId}:folder:${folderRef}`);
		const again = (await listFolder(server.client, folderRef)).find((e) => e.kind === 'video' && titleFold(e.name) === titleFold(name));
		if (!again?.ratingKey || again.ratingKey === ratingKey) throw error;
		return read(again.ratingKey);
	}
}

export const PlexFolder: React.FC<{nav: PlexNavigation; sourceId: string; folderRef: string; name: string; parent?: string; focusKey: string | null}> = ({nav, sourceId, folderRef, name, parent, focusKey}) => {
	const server = useServer(sourceId);
	const open = server.data;
	const listing = useLoad(open ? `server:${sourceId}:folder:${folderRef}` : null, (signal) => listFolder(open!.client, folderRef, signal));
	useComeBack(open, listing.error, listing.retry);
	// A folder the server no longer knows: its name in the folder above, once
	const lookedAgain = useRef(false);
	useEffect(() => {
		const error = listing.error;
		if (!open || !parent || lookedAgain.current || !(error instanceof PlexError) || error.code !== 'not_found') return;
		lookedAgain.current = true;
		forgetLoaded(`server:${sourceId}:folder:${parent}`);
		listFolder(open.client, parent)
			.then((entries) => {
				const again = entries.find((e) => e.kind === 'folder' && titleFold(e.name) === titleFold(name));
				if (again && again.ref !== folderRef) nav.replace({kind: 'folder', sourceId, ref: again.ref, name: again.name, parent});
			})
			.catch(() => undefined);
	}, [open, parent, listing.error, sourceId, name, folderRef, nav]);
	const [videoError, setVideoError] = useState<unknown>(null);
	const [photosOpen, setPhotosOpen] = useState(false);
	const entries = listing.data;
	const folders = useMemo(() => (entries ?? []).filter((e) => e.kind === 'folder'), [entries]);
	const photos = useMemo(() => (entries ?? []).filter((e) => e.kind === 'photo'), [entries]);
	const videos = useMemo(() => (entries ?? []).filter((e) => e.kind === 'video' && e.ratingKey).map(asItem), [entries]);
	const firstKey = photos.length ? 'photos' : folders[0] ? `folder:${folders[0].ref}` : videos[0] ? videoKey(videos[0]) : null;
	useScreenFocus(FOLDER_ID, (!!entries || !!listing.error || !!server.error) && !photosOpen, focusKey, firstKey);
	// Back from the photos: the focus on their tile again
	const photosWereOpen = useRef(false);
	useEffect(() => {
		if (photosOpen) {
			photosWereOpen.current = true;
			return undefined;
		}
		if (!photosWereOpen.current) return undefined;
		photosWereOpen.current = false;
		const raf = requestAnimationFrame(() => focusPlexKey('photos'));
		return () => cancelAnimationFrame(raf);
	}, [photosOpen]);

	const openFolder = useCallback(
		(ref: string) => {
			const target = folders.find((f) => f.ref === ref);
			if (target) nav.push({kind: 'folder', sourceId, ref: target.ref, name: target.name, parent: folderRef});
		},
		[folders, nav, sourceId, folderRef]
	);
	// A video plays at once, from Plex's position, with the others of the folder as previous and next
	const openVideo = useCallback(
		async (item: PlexItem) => {
			if (!open) return;
			setVideoError(null);
			try {
				const details = await videoDetails(open, sourceId, folderRef, item.ratingKey, item.title);
				if (!details) throw new PlexError('not_found');
				const keys = videos.map((v) => v.ratingKey);
				nav.push({
					kind: 'player',
					request: {sourceId, details, mediaId: null, startAt: resumeSeconds(details.viewOffsetMs, details.durationMs) ?? 0, playlist: {folderRef, items: videos.map((v) => ({ratingKey: v.ratingKey, title: v.title})), index: Math.max(0, keys.indexOf(item.ratingKey))}},
				});
			} catch (error) {
				setVideoError(error);
			}
		},
		[open, sourceId, folderRef, videos, nav]
	);
	const showPhotos = useCallback(() => setPhotosOpen(true), []);
	const hidePhotos = useCallback(() => setPhotosOpen(false), []);
	const retry = useCallback(() => {
		server.retry();
		listing.retry();
	}, [server, listing]);

	const repository = useMemo(() => (open && photos.length ? photoRepository(open, photos) : null), [open, photos]);
	const groups = useMemo<DayGroup[]>(() => (repository ? [{timeBucket: `plex:${folderRef}`, label: name, assets: repository.assets, count: repository.assets.length}] : []), [repository, folderRef, name]);

	if (photosOpen && repository) {
		return (
			<RepositoryProvider repository={repository}>
				<AssetGridView
					title={name}
					subtitle={t('webos_folder_media', {count: repository.assets.length})}
					groups={groups}
					isLoading={false}
					error={null}
					isEmpty={repository.assets.length === 0}
					emptyText={t('network_share_empty_folder')}
					spotlightId="plex-photo-grid"
					onBack={hidePhotos}
					contentWidth={window.innerWidth}
				/>
			</RepositoryProvider>
		);
	}

	return (
		<Page spotlightId={FOLDER_ID} title={name} subtitle={open?.source.name ?? null} onBack={nav.back}>
			{listing.loading && <Notice>{t('network_share_loading')}</Notice>}
			<ErrorLine error={server.error || listing.error || videoError} onRetry={retry} />
			{entries && entries.length === 0 && <Notice>{t('network_share_empty_folder')}</Notice>}
			{(folders.length > 0 || photos.length > 0) && (
				<div className={css.grid}>
					{photos.length > 0 && (
						<div data-plex-key="photos">
							<SourceTile icon="picture" title={t('webos_folder_media', {count: photos.length})} value="" onSelect={showPhotos} />
						</div>
					)}
					{folders.map((f) => (
						<div key={f.ref} data-plex-key={`folder:${f.ref}`}>
							<SourceTile icon="folder" title={f.name} value={f.ref} onSelect={openFolder} />
						</div>
					))}
				</div>
			)}
			{open && videos.length > 0 && (
				<>
					<div className={css.section}>{t('webos_plex_videos')}</div>
					<RowWindow>
						<PosterRows server={open} items={videos} keyOf={videoKey} onSelect={openVideo} wide secondary={noSecondary} pinnedKey={focusKey} />
					</RowWindow>
				</>
			)}
		</Page>
	);
};
