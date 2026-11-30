// Immuch360: the page of a Plex film or episode on the TV: poster, title and original title, the facts (year,
// duration, audience band, three genres), the ratings as text (never their logos), Play or "Resume at" with "Play from
// the start" (Plex's position, which the TV's own timeline reports keep), the versions of the film (the one that fits
// the screen and plays here picked first, the user's pick remembered), tagline, synopsis, directors, writers, cast,
// the technical lines and "On this device: converted by the Plex server" when the TV cannot play the file as it is.

import React, {useCallback, useMemo, useState} from 'react';
import Button from '@enact/sandstone/Button';
import {i18nKey, t} from '../../i18n';
import {ChoiceButton} from '../../sources/SourceTile';
import {audienceBandOf, type AudienceBand} from '../films';
import {decodersFor, screenHeight} from '../engine';
import {parseDetails, ratingText, type PlexDetails, type PlexMedia} from '../parse';
import {chooseVersion, clockText, formatNames, planPlayback, pictureUrl, resumeSeconds} from '../playback';
import {rememberVersion, rememberedVersion} from '../servers';
import {useLoad, useScreenFocus, useServer, useComeBack} from '../ui';
import type {PlexNavigation} from '../PlexPanel';
import {childLabel} from './PlexChildren';
import {ActionButton, ErrorLine, Notice, Page, pageCss as css} from './Page';
import plex from '../plex.module.less';

export const ITEM_ID = 'plex-item';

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

function facts(details: PlexDetails): string {
	const band = audienceBandOf(details.contentRating);
	return [details.year ? String(details.year) : null, durationText(details.durationMs), band && band !== 'unrated' ? t(BAND_KEYS[band]) : null, details.genres.slice(0, 3).join(', ') || null]
		.filter(Boolean)
		.join(' · ');
}

const languages = (details: PlexMedia, type: 'audio' | 'subtitle'): string =>
	(details.parts[0]?.streams ?? [])
		.filter((s) => s.type === type)
		.map((s) => s.language ?? s.languageCode ?? '')
		.filter((l, i, all) => l && all.indexOf(l) === i)
		.join(', ');

export interface PlexItemPageProps {
	nav: PlexNavigation;
	sourceId: string;
	ratingKey: string;
	focusKey: string | null;
}

export const PlexItemPage: React.FC<PlexItemPageProps> = ({nav, sourceId, ratingKey, focusKey}) => {
	const server = useServer(sourceId);
	const open = server.data;
	const loaded = useLoad(open ? `server:${sourceId}:item:${ratingKey}` : null, (signal) => open!.client.json(`/library/metadata/${encodeURIComponent(ratingKey)}`, {includeGuids: 1}, {signal}).then(parseDetails));
	useComeBack(open, loaded.error, loaded.retry);
	const details = loaded.data;
	const [picked, setPicked] = useState<number | null>(() => rememberedVersion(sourceId, ratingKey));
	const decoders = useMemo(() => decodersFor(), []);
	const media = useMemo(() => (details ? chooseVersion(details, decoders, screenHeight(), picked) : null), [details, decoders, picked]);
	const plan = useMemo(() => (media ? planPlayback(media, decoders) : null), [media, decoders]);
	const resume = details ? resumeSeconds(details.viewOffsetMs, details.durationMs) : null;
	useScreenFocus(ITEM_ID, !!details || !!loaded.error || !!server.error, focusKey ?? 'play');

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
	const retry = useCallback(() => {
		server.retry();
		loaded.retry();
	}, [server, loaded]);

	const poster = open && details ? pictureUrl(open.client, details.thumb, 320, 480, open.mediaToken) : null;
	const episode = details?.type === 'episode';
	const title = details ? details.title : '';
	const subtitle = details ? (episode ? `${details.showTitle ?? ''} · ${childLabel(details) ?? ''}` : details.originalTitle && details.originalTitle !== details.title ? details.originalTitle : null) : null;
	return (
		<Page spotlightId={ITEM_ID} title={title} subtitle={subtitle} onBack={nav.back}>
			{loaded.loading && <Notice>{t('network_share_loading')}</Notice>}
			<ErrorLine error={server.error || loaded.error} onRetry={retry} />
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
							<div className={plex.people}>
								{`${t('plex_film_cast')}: ${details.roles
									.slice(0, 10)
									.map((p) => (p.role ? `${p.name} (${p.role})` : p.name))
									.join(', ')}`}
							</div>
						)}
						{media && (
							<>
								<div className={plex.people}>{versionLabel(media)}</div>
								{languages(media, 'audio') && <div className={plex.people}>{t('plex_film_audio', {languages: languages(media, 'audio')})}</div>}
								{languages(media, 'subtitle') && <div className={plex.people}>{t('plex_film_subtitles', {languages: languages(media, 'subtitle')})}</div>}
							</>
						)}
					</div>
				</div>
			)}
		</Page>
	);
};
