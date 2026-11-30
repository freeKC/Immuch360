// Immuch360: the page of a Plex film or episode on the TV: its backdrop under a scrim, poster, title and original title,
// the facts (year, duration, audience band, three genres), the ratings as text (never their logos), Play or "Resume
// at" with "Play from the start" (Plex's position, which the TV's own timeline reports keep), "Show the folders" (the
// folder view of its library), the versions of the film (the one that fits the screen and plays here picked first, the
// user's pick remembered), tagline, synopsis, directors, writers, the cast with their initials, the technical lines
// with the size of the file, "On this device: converted by the Plex server" when the TV cannot play the file as it is,
// and "From Wikipedia" (the lead of its article down the language chain, the licence line, "Read on Wikipedia" as an
// address and a QR code for a phone: a TV opens no browser from an app), behind the switch of the Plex page.
//
// An item the server no longer knows (a rescan gives new ids, row B8) is looked for again once in its library by its
// title and year, as the Flutter app walks its paths again, and the page goes on with it.

import React, {useCallback, useEffect, useMemo, useRef, useState} from 'react';
import Button from '@enact/sandstone/Button';
import {QrCode} from '../../../components/QrCode/QrCode';
import {formatBytes} from '../../details/rows';
import {currentLocale, i18nKey, t} from '../../i18n';
import {ChoiceButton} from '../../sources/SourceTile';
import {PlexError} from '../client';
import {audienceBandOf, loadLibraryItems, titleFold, type AudienceBand} from '../films';
import {decodersFor, screenHeight} from '../engine';
import {parseDetails, parseSections, ratingText, type PlexDetails, type PlexMedia, type PlexPerson} from '../parse';
import {chooseVersion, clockText, formatNames, planPlayback, pictureUrl, resumeSeconds} from '../playback';
import {plexIdentity, rememberVersion, rememberedVersion} from '../servers';
import {plexSettings, subscribePlexSettings} from '../settings';
import {forgetLoaded, useLoad, useScreenFocus, useServer, useComeBack} from '../ui';
import {filmSummary, isRightToLeft, summaryLanguage, wikipediaChain, type WikipediaSummary} from '../wikipedia';
import type {PlexNavigation} from '../PlexPanel';
import {childLabel} from './PlexChildren';
import {listFolder} from './PlexFolder';
import {ActionButton, ErrorLine, Notice, Page, pageCss as css} from './Page';
import plex from '../plex.module.less';

export const ITEM_ID = 'plex-item';

/** What the screen that opened the item knows of it, to find it again after a rescan */
export interface ItemHint {
	title: string;
	year: number | null;
	/** The library it was listed in */
	sectionKey?: string | null;
	/** The folder it was listed in (a video of a folder) */
	folderRef?: string | null;
}

const BAND_KEYS: Record<AudienceBand, string> = {
	all: i18nKey('plex_films_audience_all'),
	age10: i18nKey('plex_films_audience_10'),
	age12: i18nKey('plex_films_audience_12'),
	age16: i18nKey('plex_films_audience_16'),
	age18: i18nKey('plex_films_audience_18'),
	unrated: i18nKey('plex_films_audience_unrated'),
};

/** "2 h 02" or "48 min" */
export function durationText(ms: number | null): string | null {
	if (!ms || ms <= 0) return null;
	const minutes = Math.round(ms / 60000);
	if (minutes < 60) return t('plex_film_duration_minutes', {minutes});
	const rest = minutes % 60;
	return t('plex_film_duration_hours', {hours: Math.floor(minutes / 60), minutes: rest < 10 ? `0${rest}` : String(rest)});
}

/** The label of a version: "4K HEVC", "1080p H264" */
export function versionLabel(media: PlexMedia): string {
	const resolution = media.videoResolution ? (/^\d+$/.test(media.videoResolution) ? `${media.videoResolution}p` : media.videoResolution.toUpperCase()) : '';
	return [resolution, (media.videoCodec || '').toUpperCase(), media.container ? media.container.toUpperCase() : ''].filter(Boolean).join(' ') || `#${media.id ?? ''}`;
}

/** The technical line of a version: "1080p H264 MKV, 4.2 GB" (the size of its files) */
export function technicalLine(media: PlexMedia): string {
	const size = media.parts.reduce((sum, p) => sum + (p.size ?? 0), 0);
	return size > 0 ? `${versionLabel(media)}, ${formatBytes(size)}` : versionLabel(media);
}

/** The year, the duration, the audience (its band, else the rating as Plex gives it), three genres */
function facts(details: PlexDetails): string {
	const band = audienceBandOf(details.contentRating);
	const audience = details.contentRating ? (band ? t(BAND_KEYS[band]) : details.contentRating) : null;
	return [details.year ? String(details.year) : null, durationText(details.durationMs), audience, details.genres.slice(0, 3).join(', ') || null].filter(Boolean).join(' · ');
}

/** "JD" of "Jane Doe", "M" of "Madonna" */
export function initialsOf(name: string): string {
	const words = name.trim().split(/\s+/).filter(Boolean);
	if (!words.length) return '?';
	const first = words[0]!.charAt(0);
	const last = words.length > 1 ? words[words.length - 1]!.charAt(0) : '';
	return (first + last).toUpperCase();
}

const languages = (details: PlexMedia, type: 'audio' | 'subtitle'): string =>
	(details.parts[0]?.streams ?? [])
		.filter((s) => s.type === type)
		.map((s) => s.language ?? s.languageCode ?? '')
		.filter((l, i, all) => l && all.indexOf(l) === i)
		.join(', ');

const Cast: React.FC<{people: PlexPerson[]}> = ({people}) => (
	<div className={plex.cast} data-plex-cast="">
		{people.slice(0, 14).map((p, i) => (
			<div key={`${p.name}:${i}`} className={plex.castPerson}>
				<div className={plex.castInitials}>{initialsOf(p.name)}</div>
				<div className={plex.castName}>{p.name}</div>
				{p.role && <div className={plex.castRole}>{p.role}</div>}
			</div>
		))}
	</div>
);

function useWikipediaOn(): boolean {
	const [on, setOn] = useState(() => plexSettings().wikipedia);
	useEffect(() => subscribePlexSettings(() => setOn(plexSettings().wikipedia)), []);
	return on;
}

/** "From Wikipedia": nothing while it loads, nothing at all when there is no article or Wikimedia does not answer */
const WikipediaBlock: React.FC<{details: PlexDetails; libraryLanguage: string | null}> = ({details, libraryLanguage}) => {
	// The lead found for these numbers and that chain; one found for another film is not shown
	const key = `${details.imdb ?? ''}|${details.tmdb ?? ''}|${libraryLanguage ?? ''}`;
	const [found, setFound] = useState<{key: string; summary: WikipediaSummary | null} | null>(null);
	const [qr, setQr] = useState(false);
	useEffect(() => {
		let alive = true;
		void filmSummary({imdb: details.imdb, tmdb: details.tmdb}, wikipediaChain(currentLocale(), libraryLanguage), plexIdentity().version).then((summary) => {
			if (alive) setFound({key, summary});
		});
		return () => {
			alive = false;
		};
	}, [details.imdb, details.tmdb, libraryLanguage, key]);
	const toggle = useCallback(() => setQr((on) => !on), []);
	const summary = found && found.key === key ? found.summary : null;
	if (!summary) return null;
	const language = summaryLanguage(summary);
	const other = language !== currentLocale().split('_')[0];
	return (
		<div className={plex.wikipedia} data-plex-wikipedia="">
			<div className={css.section}>
				{t('plex_film_wikipedia_title')}
				{other && <span className={plex.languageChip}>{language.toUpperCase()}</span>}
			</div>
			<div className={plex.summary} dir={isRightToLeft(summary) ? 'rtl' : 'ltr'}>
				{summary.extract}
			</div>
			<div className={plex.people}>{t('plex_film_wikipedia_attribution', {title: summary.title})}</div>
			<span data-plex-key="wikipedia-read">
				<Button size="small" onClick={toggle}>
					{t('plex_film_wikipedia_read')}
				</Button>
			</span>
			{qr && (
				<div className={plex.qrDialog} data-plex-wikipedia-qr="">
					<QrCode value={summary.url} className={css.qr} />
					<div>
						<div className={plex.people}>{t('webos_privacy_scan')}</div>
						<div className={plex.people}>{summary.url}</div>
					</div>
				</div>
			)}
		</div>
	);
};

export interface PlexItemPageProps {
	nav: PlexNavigation;
	sourceId: string;
	ratingKey: string;
	hint?: ItemHint;
	focusKey: string | null;
}

/** The ratingKey of the item the library or the folder now gives for this title and year, null when none */
async function findAgain(open: NonNullable<ReturnType<typeof useServer>['data']>, sourceId: string, hint: ItemHint): Promise<string | null> {
	const title = titleFold(hint.title);
	if (hint.sectionKey) {
		forgetLoaded(`server:${sourceId}:all:${hint.sectionKey}`);
		const items = await loadLibraryItems(open.client, hint.sectionKey);
		const match = items.find((i) => titleFold(i.title) === title && (hint.year === null || i.year === hint.year));
		return match?.ratingKey ?? null;
	}
	if (hint.folderRef) {
		forgetLoaded(`server:${sourceId}:folder:${hint.folderRef}`);
		const entries = await listFolder(open.client, hint.folderRef);
		const match = entries.find((e) => e.kind === 'video' && titleFold(e.name) === title);
		return match?.ratingKey ?? null;
	}
	return null;
}

export const PlexItemPage: React.FC<PlexItemPageProps> = ({nav, sourceId, ratingKey, hint, focusKey}) => {
	const server = useServer(sourceId);
	const open = server.data;
	const loaded = useLoad(open ? `server:${sourceId}:item:${ratingKey}` : null, (signal) => open!.client.json(`/library/metadata/${encodeURIComponent(ratingKey)}`, {includeGuids: 1}, {signal}).then(parseDetails));
	useComeBack(open, loaded.error, loaded.retry);
	const details = loaded.data;
	const sections = useLoad(open ? `server:${sourceId}:sections` : null, (signal) => open!.client.json('/library/sections', undefined, {signal}).then(parseSections));
	const [picked, setPicked] = useState<number | null>(() => rememberedVersion(sourceId, ratingKey));
	const decoders = useMemo(() => decodersFor(), []);
	const media = useMemo(() => (details ? chooseVersion(details, decoders, screenHeight(), picked) : null), [details, decoders, picked]);
	const plan = useMemo(() => (media ? planPlayback(media, decoders, {canConvert: plexSettings().conversion}) : null), [media, decoders]);
	const resume = details ? resumeSeconds(details.viewOffsetMs, details.durationMs) : null;
	const wikipediaOn = useWikipediaOn();
	// The search of an item gone from the server: running from its 404 until it ends
	const [lookupDone, setLookupDone] = useState(false);
	const gone = loaded.error instanceof PlexError && loaded.error.code === 'not_found';
	const lookingAgain = !!hint && gone && !lookupDone;
	useScreenFocus(ITEM_ID, !!details || (!!loaded.error && !lookingAgain) || !!server.error, focusKey ?? 'play');

	// The item gone from the server (a rescan): looked for once by its title and year where it was listed
	const lookedAgain = useRef(false);
	useEffect(() => {
		const error = loaded.error;
		if (!open || !hint || lookedAgain.current || !(error instanceof PlexError) || error.code !== 'not_found') return undefined;
		lookedAgain.current = true;
		let alive = true;
		findAgain(open, sourceId, hint)
			.then((found) => {
				if (alive && found && found !== ratingKey) nav.replace({kind: 'item', sourceId, ratingKey: found, hint});
			})
			.catch(() => undefined)
			.then(() => alive && setLookupDone(true));
		return () => {
			alive = false;
		};
	}, [open, hint, loaded.error, sourceId, ratingKey, nav]);

	const play = useCallback(
		(from: string) => {
			if (!details || !media) return;
			nav.push({kind: 'player', request: {sourceId, details, mediaId: media.id, startAt: from === 'resume' && resume ? resume : 0}});
		},
		[details, media, nav, sourceId, resume]
	);
	const pickVersion = useCallback(
		(value: string) => {
			const id = Number(value);
			setPicked(id);
			rememberVersion(sourceId, ratingKey, id);
		},
		[sourceId, ratingKey]
	);
	const openShow = useCallback(() => {
		if (details?.grandparentRatingKey) nav.push({kind: 'children', sourceId, ratingKey: details.grandparentRatingKey, title: details.showTitle ?? ''});
	}, [details, nav, sourceId]);
	// "Show the folders": the folder it was listed in, else the folder view of its library (plex_film.page.dart)
	const library = sections.data?.find((s) => s.key === (details?.sectionKey ?? hint?.sectionKey));
	const folderRef = hint?.folderRef ?? (library ? `/library/sections/${encodeURIComponent(library.key)}/folder` : null);
	const showFolders = useCallback(() => {
		if (folderRef) nav.push({kind: 'folder', sourceId, ref: folderRef, name: library?.title ?? details?.title ?? ''});
	}, [folderRef, nav, sourceId, library, details]);
	const retry = useCallback(() => {
		server.retry();
		loaded.retry();
	}, [server, loaded]);

	const poster = open && details ? pictureUrl(open.client, details.thumb, 320, 480, open.mediaToken) : null;
	const backdrop = open && details && details.art ? pictureUrl(open.client, details.art, 1280, 720, open.mediaToken) : null;
	const episode = details?.type === 'episode';
	const title = details ? details.title : '';
	const subtitle = details ? (episode ? `${details.showTitle ?? ''} · ${childLabel(details) ?? ''}` : details.originalTitle && details.originalTitle !== details.title ? details.originalTitle : null) : null;
	return (
		<Page spotlightId={ITEM_ID} title={title} subtitle={subtitle} onBack={nav.back}>
			{backdrop && <div className={plex.backdrop} style={{backgroundImage: `url("${backdrop}")`}} data-plex-backdrop="" />}
			{(loaded.loading || lookingAgain) && <Notice>{t('network_share_loading')}</Notice>}
			{!lookingAgain && <ErrorLine error={server.error || loaded.error} onRetry={retry} />}
			{details && (
				<div className={plex.filmPage}>
					<div className={plex.filmPoster}>
						<div className={plex.posterCover}>{poster && <img className={plex.posterImage} src={poster} alt="" />}</div>
					</div>
					<div className={plex.filmBody}>
						<div className={plex.facts}>{facts(details)}</div>
						{details.ratings.length > 0 && (
							<div className={plex.facts}>
								{details.ratings
									.map((r) => `${r.source ? `${r.source} ` : ''}${r.audience ? t('plex_film_rating_audience', {value: ratingText(r)}) : t('plex_film_rating_critics', {value: ratingText(r)})}`)
									.join(' · ')}
							</div>
						)}
						<div className={css.row}>
							{resume !== null ? (
								<>
									<span data-plex-key="play">
										<ActionButton icon="play" value="resume" onSelect={play}>
											{t('plex_film_resume_at', {position: clockText(resume)})}
										</ActionButton>
									</span>
									<span data-plex-key="play-start">
										<ActionButton value="start" onSelect={play}>
											{t('video_play_from_start')}
										</ActionButton>
									</span>
								</>
							) : (
								<span data-plex-key="play">
									<ActionButton icon="play" value="start" onSelect={play} disabled={!media}>
										{t('webos_plex_play')}
									</ActionButton>
								</span>
							)}
							{episode && details.grandparentRatingKey && <Button onClick={openShow}>{t('webos_plex_open_show')}</Button>}
							{folderRef && (
								<span data-plex-key="show-folders">
									<Button icon="folder" onClick={showFolders}>
										{t('plex_film_show_folders')}
									</Button>
								</span>
							)}
						</div>
						{details.medias.length > 1 && (
							<>
								<div className={css.section}>{t('plex_film_versions')}</div>
								<div className={plex.chips}>
									{details.medias.map((m) => (
										<ChoiceButton key={String(m.id)} value={String(m.id)} selected={m === media} onSelect={pickVersion}>
											{versionLabel(m)}
										</ChoiceButton>
									))}
								</div>
							</>
						)}
						{plan && plan.mode === 'convert' && <Notice>{t('plex_film_converted_here', {formats: formatNames(plan.missing)})}</Notice>}
						{details.tagline && <div className={plex.summary}>{details.tagline}</div>}
						{details.summary && <div className={plex.summary}>{details.summary}</div>}
						{details.directors.length > 0 && <div className={plex.people}>{t('plex_film_directed_by', {names: details.directors.map((p) => p.name).join(', ')})}</div>}
						{details.writers.length > 0 && <div className={plex.people}>{t('plex_film_written_by', {names: details.writers.map((p) => p.name).join(', ')})}</div>}
						{details.roles.length > 0 && (
							<>
								<div className={css.section}>{t('plex_film_cast')}</div>
								<Cast people={details.roles} />
							</>
						)}
						{media && (
							<>
								<div className={plex.people} data-plex-technical="">
									{technicalLine(media)}
								</div>
								{languages(media, 'audio') && <div className={plex.people}>{t('plex_film_audio', {languages: languages(media, 'audio')})}</div>}
								{languages(media, 'subtitle') && <div className={plex.people}>{t('plex_film_subtitles', {languages: languages(media, 'subtitle')})}</div>}
							</>
						)}
						{wikipediaOn && !episode && (details.imdb || details.tmdb) && <WikipediaBlock details={details} libraryLanguage={library?.language ?? null} />}
					</div>
				</div>
			)}
		</Page>
	);
};
