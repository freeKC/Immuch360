// Immuch360: a Plex film or episode playing on the TV, in the app's own video player (Sandstone's player of the viewer,
// VideoPlayer.tsx: its transport bar, 10 s jumps, the screen saver held, the pause when the app is hidden), through
// Samsung's AVPlay when the TV has it, else the HTML video element.
//
// Before it plays: the version and the player chosen from the file's streams (playback.ts); the file played as it is
// when the TV decodes it, else converted by the Plex server (HLS). As it is: the first 64 KiB of the file are awaited
// first, up to 3 minutes, with "Waiting for the server…" (a NAS that wakes up); a 404 says the server cannot read the
// file now. AVPlay failing hands over to the HTML element at the same time, the HTML element failing to the server's
// conversion, as the Android TV app hands over from its device player.
//
// While it plays: the focus stays in the player (its own Spotlight layer, as the viewer's), on the video once it
// plays; Up reaches the top bar with the audio and subtitle menus (Plex's names, the account's pick first, the user's
// pick written back to Plex, the focus back on the menu's button), Down goes back to the video; subtitles beside the
// film and those AVPlay gives from inside the file are drawn by the page; the position goes to Plex every 10 s, at
// each pause and when it stops (timeline), with the playback's id that the conversion carries too. Back closes the
// player, the conversion stopped on the server. Every film reads a transient token of its own as it starts (a server
// restarted since the screens opened has forgotten theirs).
//
// As on Android TV: the conversion only when the setting of the Plex page allows it (else the film is tried as it is,
// "This film has no sound this device can play" when its audio cannot play); a Dolby Vision profile 5 file played as
// it is says its colours may be wrong, with the server's conversion offered; a picture subtitle inside the file (PGS)
// is drawn into the picture by the server's conversion; a film that stalls on a link slower than it needs (its rate
// measured on a few MB of the file) offers a lighter version, or the conversion at 70 % of the link; the videos of a
// folder have Previous and Next.

import React, {useCallback, useEffect, useMemo, useRef, useState} from 'react';
import Button from '@enact/sandstone/Button';
import Spotlight from '@enact/spotlight';
import {PLAYER_SPOTLIGHT_ID, VideoPlayer, VIDEO_MARK, type VideoPlayerApi} from '../../../components/MediaViewer/VideoPlayer';
import {useWebOSKeys} from '../../../hooks/useWebOSKeys';
import {createSpotlightContainer, forceFocus} from '../../../utils/spotlight';
import {t} from '../../i18n';
import {playPauseWantsPlay, remoteAction, SEEK_STEP_SECONDS, VIDEO_STALL_MS} from '../../keys';
import {ChoiceButton} from '../../sources/SourceTile';
import {activeAvplaySession, subscribeAvplaySubtitles, type AvplayFailure} from '../../video/avplaySession';
import {PlexError} from '../client';
import {formatBitRate} from '../messages';
import {plexSettings} from '../settings';
import {decodersFor, filmEngine, screenHeight} from '../engine';
import {plexErrorText} from '../messages';
import type {PlexDetails} from '../parse';
import {
	TIMELINE_EVERY_MS,
	MAX_VIDEO_BITRATE_KBPS,
	chooseVersion,
	conversionKbpsFor,
	isDolbyVision5,
	lighterVersion,
	neededBps,
	resumeSeconds,
	clockText,
	directUrl,
	formatNames,
	newSession,
	planPlayback,
	readTransientToken,
	reportTimeline,
	selectStreams,
	startConversion,
	stopConversion,
	type PlayerEngine,
	type TimelineState,
} from '../playback';
import {cueAt, parseSubtitles, subtitleFormatOf, type Cue} from '../subtitles';
import {audioChoices, initialSubtitle, pictureSubtitleChoices, subtitleChoices, type TrackChoice} from '../tracks';
import {focusPlexKey, useServer, type OpenServer} from '../ui';
import type {PlexNavigation} from '../PlexPanel';
import plex from '../plex.module.less';
import {ActionButton} from './Page';
import {videoDetails} from './PlexFolder';
import {versionLabel} from './PlexItemPage';

export interface PlayRequest {
	sourceId: string;
	details: PlexDetails;
	mediaId: number | null;
	/** Where to start, in seconds */
	startAt: number;
	/** The videos of the folder it was opened from, for Previous and Next */
	playlist?: {folderRef: string; items: {ratingKey: string; title: string}[]; index: number};
}

export const PLAYER_TOP_ID = 'plex-player-top';
/** The player's layer: the focus cannot leave it for the rail or the page behind the film */
export const PLAYER_LAYER_ID = 'plex-player';
const Layer = createSpotlightContainer({enterTo: 'last-focused'});
const Top = createSpotlightContainer({enterTo: 'last-focused'});

/** The focus into a container of the player; the first spottable of it when Spotlight cannot (not laid out yet) */
function focusInPlayer(spotlightId: string): void {
	forceFocus(spotlightId);
	const layer = document.querySelector('[data-plex-player]');
	if (!layer) return;
	const inside = spotlightId === PLAYER_LAYER_ID ? layer : (layer.querySelector(`[data-spotlight-id="${spotlightId}"]`) ?? layer);
	if (inside.contains(document.activeElement)) return;
	const first = (inside.classList.contains('spottable') ? inside : inside.querySelector('.spottable')) as HTMLElement | null;
	first?.focus();
}
const Menu = createSpotlightContainer({enterTo: 'default-element'});

/** How long the first bytes of a film may take (a NAS waking up), and when "Waiting for the server…" shows */
export const FIRST_BYTES_MS = 180000;
const WAITING_NOTICE_MS = 1500;
const NOTICE_MS = 6000;
const OFFER_MS = 12000;
/** How much of the file the link is measured on, and how often at most */
export const LINK_PROBE_BYTES = 2 * 1024 * 1024;
const LINK_PROBE_EVERY_MS = 120000;

const MIME: Record<string, string> = {mp4: 'video/mp4', m4v: 'video/mp4', mov: 'video/quicktime', mkv: 'video/x-matroska', matroska: 'video/x-matroska', webm: 'video/webm', mpegts: 'video/mp2t', ts: 'video/mp2t', avi: 'video/x-msvideo'};
const HLS = 'application/vnd.apple.mpegurl';

type Phase = {kind: 'preparing'} | {kind: 'waiting'} | {kind: 'playing'} | {kind: 'failed'; text: string};

interface Source {
	url: string;
	type: string;
	startAt: number;
	/** Where the conversion starts in the film: the player's times count from there unless the stream keeps the film's */
	offset: number;
}

const markOf = (target: EventTarget | null) => target instanceof HTMLElement && target.hasAttribute(VIDEO_MARK);

export const PlexPlayer: React.FC<{nav: PlexNavigation; request: PlayRequest}> = ({nav, request}) => {
	const server = useServer(request.sourceId);
	const open = server.data;
	const {details} = request;
	const [engine, setEngine] = useState<PlayerEngine>(() => filmEngine());
	const decoders = useMemo(() => decodersFor(engine), [engine]);
	const media = useMemo(() => details.medias.find((m) => m.id === request.mediaId) ?? chooseVersion(details, decoders, screenHeight(), null), [details, request.mediaId, decoders]);
	// The setting of the Plex page: whether the server may convert what the TV cannot play
	const canConvert = useMemo(() => plexSettings().conversion, []);
	const plan = useMemo(() => (media ? planPlayback(media, decoders, {canConvert}) : null), [media, decoders, canConvert]);
	const [convert, setConvert] = useState(() => plan?.mode === 'convert');
	// A picture subtitle drawn into the conversion, and the video rate asked of it (a slow link)
	const [burn, setBurn] = useState(false);
	const [maxKbps, setMaxKbps] = useState(MAX_VIDEO_BITRATE_KBPS);
	// What the player offers over the video: the slow link's choices, the Dolby Vision notice
	const [offer, setOffer] = useState<{kind: 'slow'; got: number; need: number; lighter: typeof media} | {kind: 'dolby'} | null>(null);
	const [startAt, setStartAt] = useState(request.startAt);
	const [attempt, setAttempt] = useState(0);
	const [phase, setPhase] = useState<Phase>({kind: 'preparing'});
	const [source, setSource] = useState<Source | null>(null);
	const [notice, setNotice] = useState<string | null>(null);
	const dolbyTold = useRef(false);
	const apiRef = useRef<VideoPlayerApi | null>(null);
	const session = useRef(newSession());
	const conversion = useRef<string | null>(null);
	const sourceRef = useRef<Source | null>(null);
	// Whether the film really played (the timeline reports wait for it)
	const started = useRef(false);
	useEffect(() => {
		sourceRef.current = source;
	}, [source]);

	const say = useCallback((text: string) => setNotice(text), []);
	useEffect(() => {
		if (!notice) return undefined;
		const timer = setTimeout(() => setNotice(null), NOTICE_MS);
		return () => clearTimeout(timer);
	}, [notice]);

	// The time of the film the player has reached, in seconds
	const filmTime = useCallback((): number => {
		const state = apiRef.current?.getMediaState();
		const current = state?.currentTime ?? 0;
		const s = sourceRef.current;
		if (!s || !s.offset) return current;
		// copyts keeps the film's times in the converted stream; without it the stream starts at 0
		return current + 1 >= s.offset ? current : s.offset + current;
	}, []);

	// What the TV plays: the file as it is once its first bytes came, or the server's conversion
	useEffect(() => {
		if (!open || !media || !plan) return undefined;
		const controller = typeof AbortController === 'undefined' ? null : new AbortController();
		let alive = true;
		const part = plan.part;
		setSource(null);
		setPhase({kind: 'preparing'});
		const waitingTimer = setTimeout(() => alive && setPhase((p) => (p.kind === 'preparing' ? {kind: 'waiting'} : p)), WAITING_NOTICE_MS);
		const run = async () => {
			// A transient token of the film's own (the screens' one is gone when the server restarted since)
			const token = (await readTransientToken(open.client, controller?.signal).catch(() => null)) ?? open.mediaToken;
			if (!alive) throw new PlexError('cancelled');
			if (!convert) {
				await open.client.text(part.key, undefined, {headers: {Range: 'bytes=0-65535'}, expect: [200, 206], timeoutMs: FIRST_BYTES_MS, signal: controller?.signal, maxBytes: 64 * 1024 * 1024});
				const container = (part.container ?? media.container ?? '').toLowerCase();
				return {url: directUrl(open.client, part, token), type: MIME[container] ?? 'video/mp4', startAt, offset: 0};
			}
			// The account's audio pick is what the conversion takes
			if (plan.audio && plan.audioSwitched) await selectStreams(open.client, part.id, {audioStreamID: plan.audio.id});
			if (conversion.current) void stopConversion(open.client, conversion.current);
			const id = newSession();
			conversion.current = id;
			const audioCodecs = ['eac3', 'ac3'].filter((c) => decoders.audio.indexOf(c) >= 0);
			const begun = await startConversion(
				open.client,
				{ratingKey: details.ratingKey, session: id, playbackSession: session.current, mediaIndex: Math.max(0, details.medias.indexOf(media)), offsetSeconds: startAt, audioCodecs, subtitles: burn ? 'burn' : 'auto', maxVideoBitrateKbps: maxKbps},
				token,
				controller?.signal
			);
			if (!begun) throw new PlexError('status');
			return {url: begun.url, type: HLS, startAt: 0, offset: startAt};
		};
		run().then(
			(next) => {
				clearTimeout(waitingTimer);
				if (!alive) return;
				setSource(next);
				setPhase({kind: 'playing'});
			},
			(error) => {
				clearTimeout(waitingTimer);
				if (!alive || (error instanceof PlexError && error.code === 'cancelled')) return;
				const text = convert && error instanceof PlexError && error.code === 'status' ? t('webos_plex_cannot_convert') : plexErrorText(error, {file: true});
				setPhase({kind: 'failed', text});
			}
		);
		return () => {
			alive = false;
			clearTimeout(waitingTimer);
			controller?.abort();
		};
		// startAt, burn and the rate are read when the source is made, not followed
		// eslint-disable-next-line react-hooks/exhaustive-deps
	}, [open, media, plan, convert, attempt]);

	// What is said once: the conversion and why, the audio track switched, where it resumed
	useEffect(() => {
		if (!source || !plan) return;
		if (convert && plan.missing.length) say(t('film_player_converted_because', {formats: formatNames(plan.missing)}));
		else if (!convert && plan.noSound) say(t('film_audio_none'));
		else if (plan.audioSwitched && plan.audio) say(t('film_audio_switched', {track: plan.audio.displayTitle ?? plan.audio.language ?? '', codec: formatNames([`audio ${plan.audioSwitched.codec}`])}));
		else if (request.startAt > 0 && attempt === 0) say(t('video_resumed_at', {position: clockText(request.startAt)}));
		// Dolby Vision profile 5 played as it is: no Samsung TV has its reshaping (Samsung's tables: HDR10 and HDR10+)
		if (!convert && isDolbyVision5(plan.part) && !dolbyTold.current) {
			dolbyTold.current = true;
			setOffer({kind: 'dolby'});
		}
	}, [source]); // eslint-disable-line react-hooks/exhaustive-deps

	// AVPlay failing: the HTML element at the same time; the HTML element failing: the server converts it
	const onAvplayFailed = useCallback(
		(failure: AvplayFailure) => {
			setStartAt(failure.at || 0);
			setEngine('html');
			// A file the video element cannot play either goes to the server's conversion at once
			if (canConvert && media && planPlayback(media, decodersFor('html')).mode === 'convert') setConvert(true);
		},
		[media, canConvert]
	);
	// (a <source> the element cannot play raises its error on the <source>, the element's own error stays null; a file
	// that never starts within VIDEO_STALL_MS fails the same way)
	const handOver = useCallback(() => {
		const at = filmTime();
		if (!convert && canConvert) {
			setStartAt(at);
			setConvert(true);
			say(t('film_player_now_conversion'));
		} else setPhase({kind: 'failed', text: t('webos_plex_cannot_play')});
	}, [convert, canConvert, filmTime, say]);
	useEffect(() => {
		if (!source || engine !== 'html') return undefined;
		const onError = (event: Event) => {
			const target = event.target as Element | null;
			const video = target && target.nodeName === 'SOURCE' ? target.parentElement : target;
			if (markOf(video) && video instanceof HTMLVideoElement) handOver();
		};
		document.addEventListener('error', onError, true);
		const stall = setTimeout(() => {
			const state = apiRef.current?.getMediaState();
			if (!started.current && !(state && (state.currentTime ?? 0) > 0)) handOver();
		}, VIDEO_STALL_MS);
		return () => {
			document.removeEventListener('error', onError, true);
			clearTimeout(stall);
		};
	}, [source, engine, handOver]);

	// The timeline: where the film stands, every 10 s, at each pause and play, and when it stops; nothing before the
	// film really played, so that a film that never started leaves Plex's position as it was
	const lastTime = useRef(request.startAt);
	useEffect(() => {
		if (!open || !source) return undefined;
		let last: TimelineState | null = null;
		let lastAt = 0;
		const item = {ratingKey: details.ratingKey, durationMs: details.durationMs};
		const tick = () => {
			const state = apiRef.current?.getMediaState();
			if (!state) return;
			const time = filmTime();
			if (!state.paused && time > 0) started.current = true;
			if (!started.current) return;
			if (time > 0) lastTime.current = time;
			const now: TimelineState = state.paused ? 'paused' : 'playing';
			if (now !== last || Date.now() - lastAt >= TIMELINE_EVERY_MS) {
				last = now;
				lastAt = Date.now();
				void reportTimeline(open.client, item, now, lastTime.current * 1000, session.current);
			}
		};
		const timer = setInterval(tick, 1000);
		return () => clearInterval(timer);
	}, [open, source, details, filmTime]);
	useEffect(
		() => () => {
			if (!open) return;
			if (started.current) void reportTimeline(open.client, {ratingKey: details.ratingKey, durationMs: details.durationMs}, 'stopped', lastTime.current * 1000, session.current);
			if (conversion.current) void stopConversion(open.client, conversion.current);
		},
		[open, details]
	);

	// A film that stalls once it played, as it is: the link is measured on a few MB of the file near where it stands; a
	// link slower than the film needs offers a lighter version, or the conversion at 70 % of the link (film_slow_link.dart)
	const lastProbe = useRef(0);
	useEffect(() => {
		if (!open || !source || !media || !plan) return undefined;
		const need = neededBps(media);
		const conversionRate = convert ? maxKbps * 1000 : null;
		if (!need && conversionRate === null) return undefined;
		let alive = true;
		const onWaiting = (event: Event) => {
			if (!markOf(event.target) || !started.current || Date.now() - lastProbe.current < LINK_PROBE_EVERY_MS) return;
			lastProbe.current = Date.now();
			const part = plan.part;
			const duration = details.durationMs ?? 0;
			// Converted, the file is not what comes: only a direct film is measured on its own bytes
			if (convert) return;
			const from = part.size && duration ? Math.max(0, Math.min(part.size - LINK_PROBE_BYTES, Math.floor((part.size * filmTime() * 1000) / duration))) : 0;
			const began = Date.now();
			void open.client
				.text(part.key, undefined, {headers: {Range: `bytes=${from}-${from + LINK_PROBE_BYTES - 1}`}, expect: [200, 206], timeoutMs: 30000, maxBytes: LINK_PROBE_BYTES * 2})
				.then(({text}) => {
					if (!alive) return;
					const seconds = Math.max(0.001, (Date.now() - began) / 1000);
					const got = Math.round((text.length * 8) / seconds);
					if (need && got < need) setOffer({kind: 'slow', got, need, lighter: lighterVersion(details.medias, media, got, need)});
				})
				.catch(() => undefined);
		};
		document.addEventListener('waiting', onWaiting, true);
		return () => {
			alive = false;
			document.removeEventListener('waiting', onWaiting, true);
		};
	}, [open, source, media, plan, convert, maxKbps, details, filmTime]);
	useEffect(() => {
		if (!offer) return undefined;
		const timer = setTimeout(() => setOffer(null), OFFER_MS);
		return () => clearTimeout(timer);
	}, [offer]);
	const closeOffer = useCallback(() => setOffer(null), []);
	// A slow link stalls the film anyway: its choices take the focus (the Dolby Vision notice leaves it on the video)
	useEffect(() => {
		if (offer?.kind !== 'slow') return undefined;
		const raf = requestAnimationFrame(() => Spotlight.focus('plex-player-offer'));
		return () => cancelAnimationFrame(raf);
	}, [offer]);
	// The offers: the lighter version (the player again on it), or the server's conversion
	const playLighter = useCallback(() => {
		if (offer?.kind !== 'slow' || !offer.lighter) return;
		setOffer(null);
		nav.replace({kind: 'player', request: {...request, mediaId: offer.lighter.id, startAt: filmTime()}});
	}, [offer, nav, request, filmTime]);
	const convertForLink = useCallback(() => {
		const kbps = offer?.kind === 'slow' ? conversionKbpsFor(offer.got) : MAX_VIDEO_BITRATE_KBPS;
		setOffer(null);
		setMaxKbps(kbps);
		setStartAt(filmTime());
		if (convert) setAttempt((n) => n + 1);
		else setConvert(true);
	}, [offer, convert, filmTime]);

	// The videos of a folder: Previous and Next play the one before or after, from Plex's position
	const playlist = request.playlist;
	const [stepError, setStepError] = useState<unknown>(null);
	const step = useCallback(
		async (value: string) => {
			if (!open || !playlist) return;
			const index = playlist.index + (value === 'next' ? 1 : -1);
			const target = playlist.items[index];
			if (!target) return;
			try {
				const next = await videoDetails(open, request.sourceId, playlist.folderRef, target.ratingKey, target.title);
				if (!next) throw new PlexError('not_found');
				nav.replace({kind: 'player', request: {sourceId: request.sourceId, details: next, mediaId: null, startAt: resumeSeconds(next.viewOffsetMs, next.durationMs) ?? 0, playlist: {...playlist, index}}});
			} catch (error) {
				setStepError(error);
			}
		},
		[open, playlist, request.sourceId, nav]
	);
	useEffect(() => {
		if (stepError) say(plexErrorText(stepError));
	}, [stepError, say]);

	// The tracks, once the player knows the file
	const [audio, setAudio] = useState<TrackChoice[]>([]);
	const [subtitles, setSubtitles] = useState<TrackChoice[]>([]);
	const [audioId, setAudioId] = useState<string | null>(null);
	const [subtitleId, setSubtitleId] = useState('off');
	const [cues, setCues] = useState<Cue[] | null>(null);
	const chosenSubtitle = useRef<string | null>(null);
	const [line, setLine] = useState('');
	const applySubtitle = useCallback(
		async (choice: TrackChoice | undefined, opened: OpenServer) => {
			const avplay = engine === 'avplay' ? activeAvplaySession() : null;
			setCues(null);
			setLine('');
			if (!choice || choice.id === 'off' || !choice.stream || choice.burn) {
				avplay?.silentSubtitle(true);
				return;
			}
			if (choice.avplayIndex !== null && avplay) {
				avplay.selectTrack('TEXT', choice.avplayIndex);
				avplay.silentSubtitle(false);
				return;
			}
			avplay?.silentSubtitle(true);
			if (!choice.stream.key) return;
			try {
				const {text} = await opened.client.text(choice.stream.key, {encoding: 'utf-8'}, {timeoutMs: 8000, maxBytes: 8 * 1024 * 1024});
				const format = subtitleFormatOf(text, choice.stream.codec);
				setCues(format ? parseSubtitles(text, format) : []);
			} catch {
				say(t('webos_plex_subtitle_failed'));
			}
		},
		[engine, say]
	);
	useEffect(() => {
		if (!open || !plan) return undefined;
		const onMetadata = (event: Event) => {
			if (!markOf(event.target)) return;
			const tracks = engine === 'avplay' ? (activeAvplaySession()?.tracks() ?? []) : [];
			const audioList = audioChoices(plan.part, tracks);
			// The picture subtitles inside the file too, which the server's conversion draws into the picture
			const subtitleList = subtitleChoices(plan.part, tracks, t('webos_plex_subtitles_off')).concat(canConvert ? pictureSubtitleChoices(plan.part) : []);
			setAudio(audioList);
			setSubtitles(subtitleList);
			const current = plan.audio ? audioList.find((c) => c.stream?.id === plan.audio!.id) : undefined;
			setAudioId(current?.id ?? audioList[0]?.id ?? null);
			if (current && current.avplayIndex !== null && !convert) activeAvplaySession()?.selectTrack('AUDIO', current.avplayIndex);
			// The pick of this playback first (a picture subtitle the conversion draws), else the account's
			const first = chosenSubtitle.current ?? initialSubtitle(subtitleList.filter((c) => !c.burn));
			setSubtitleId(first);
			void applySubtitle(
				subtitleList.find((c) => c.id === first),
				open
			);
		};
		document.addEventListener('loadedmetadata', onMetadata, true);
		return () => document.removeEventListener('loadedmetadata', onMetadata, true);
	}, [open, plan, engine, convert, applySubtitle, canConvert]);

	// Subtitles beside the film, at the player's time; those inside the file from AVPlay, for their duration
	useEffect(() => {
		if (!cues) return undefined;
		const timer = setInterval(() => setLine(cueAt(cues, filmTime())), 250);
		return () => clearInterval(timer);
	}, [cues, filmTime]);
	useEffect(() => {
		let clear: ReturnType<typeof setTimeout> | null = null;
		const stop = subscribeAvplaySubtitles((text, durationMs) => {
			setLine(text);
			if (clear) clearTimeout(clear);
			clear = setTimeout(() => setLine(''), Math.max(500, durationMs || 3000));
		});
		return () => {
			stop();
			if (clear) clearTimeout(clear);
		};
	}, []);

	// The menus
	const [menu, setMenu] = useState<'audio' | 'subtitles' | null>(null);
	const closeMenu = useCallback(() => setMenu(null), []);
	const openAudio = useCallback(() => setMenu('audio'), []);
	const openSubtitles = useCallback(() => setMenu('subtitles'), []);
	// The menu takes the focus; closed (a pick, Back), the focus goes back to its button in the top bar
	const menuWas = useRef<'audio' | 'subtitles' | null>(null);
	useEffect(() => {
		const was = menuWas.current;
		menuWas.current = menu;
		if (!menu && !was) return undefined;
		const raf = requestAnimationFrame(() => {
			if (menu) Spotlight.focus('plex-player-menu');
			else if (was && !focusPlexKey(was)) focusInPlayer(PLAYER_TOP_ID);
		});
		return () => cancelAnimationFrame(raf);
	}, [menu]);
	const pickAudio = useCallback(
		async (id: string) => {
			setMenu(null);
			const choice = audio.find((c) => c.id === id);
			if (!open || !plan || !choice?.stream || id === audioId) return;
			setAudioId(id);
			await selectStreams(open.client, plan.part.id, {audioStreamID: choice.stream.id});
			const avplay = engine === 'avplay' && !convert ? activeAvplaySession() : null;
			if (avplay && choice.avplayIndex !== null && avplay.selectTrack('AUDIO', choice.avplayIndex) === 'ok') return;
			// The HTML element cannot switch the audio of a file: the server converts it with that track
			setStartAt(filmTime());
			if (convert) setAttempt((n) => n + 1);
			else setConvert(true);
		},
		[audio, audioId, open, plan, engine, convert, filmTime]
	);
	const pickSubtitle = useCallback(
		(id: string) => {
			setMenu(null);
			if (!open || !plan) return;
			const choice = subtitles.find((c) => c.id === id);
			setSubtitleId(id);
			chosenSubtitle.current = id;
			const written = selectStreams(open.client, plan.part.id, {subtitleStreamID: choice?.stream?.id ?? 0});
			if (choice?.burn || burn) {
				// A picture subtitle: the server draws it into a conversion (the pick written first, which it reads);
				// leaving it for another: back as it was, as it is when the TV plays the file
				const drawn = !!choice?.burn;
				void written.then(() => {
					setStartAt(filmTime());
					setBurn(drawn);
					if (!drawn && plan.mode === 'direct') setConvert(false);
					else if (convert) setAttempt((n) => n + 1);
					else setConvert(true);
				});
				return;
			}
			void applySubtitle(choice, open);
		},
		[open, plan, subtitles, applySubtitle, burn, convert, filmTime]
	);

	// The focus in the player from the start (its top bar while it prepares), on the video once it has a source
	useEffect(() => {
		const raf = requestAnimationFrame(() => focusInPlayer(PLAYER_LAYER_ID));
		return () => cancelAnimationFrame(raf);
	}, []);
	const hasFailure = !!server.error || phase.kind === 'failed';
	useEffect(() => {
		if (!source || hasFailure) return undefined;
		const raf = requestAnimationFrame(() => focusInPlayer(PLAYER_SPOTLIGHT_ID));
		return () => cancelAnimationFrame(raf);
	}, [source, hasFailure]);

	// The top bar shows with the player's controls, and while it has the focus
	const [controls, setControls] = useState(false);
	const [topFocused, setTopFocused] = useState(false);
	// Up from the video, its controls closed: the top bar; Down from there: the video again
	const toTop = useCallback(() => focusInPlayer(PLAYER_TOP_ID), []);
	const toVideo = useCallback(() => focusInPlayer(PLAYER_SPOTLIGHT_ID), []);
	const playing = !!source && !hasFailure && !menu && !controls;

	// The keys of the remote: play and pause, rewind and fast forward 10 s, Stop closes; Back closes a menu first
	useWebOSKeys({onBack: menu ? closeMenu : offer ? closeOffer : undefined, onArrowUp: playing && !topFocused ? toTop : undefined, onArrowDown: playing && topFocused ? toVideo : undefined});
	useEffect(() => {
		const onKeyDown = (event: KeyboardEvent) => {
			const api = apiRef.current;
			const action = remoteAction(event);
			let handled = true;
			if (action === 'stop') nav.back();
			else if (api && (action === 'rewind' || action === 'fastForward')) api.jump(action === 'rewind' ? -SEEK_STEP_SECONDS : SEEK_STEP_SECONDS);
			else if (api && (action === 'play' || action === 'pause' || action === 'playPause')) {
				if (playPauseWantsPlay(action, !api.getMediaState().paused)) api.play();
				else api.pause();
			} else handled = false;
			if (!handled) return;
			event.preventDefault();
			event.stopImmediatePropagation();
		};
		window.addEventListener('keydown', onKeyDown, {capture: true});
		return () => window.removeEventListener('keydown', onKeyDown, {capture: true});
	}, [nav]);

	const onControls = useCallback(() => setControls(!!apiRef.current?.areControlsVisible()), []);
	const onTopFocus = useCallback(() => setTopFocused(true), []);
	const onTopBlur = useCallback((event: React.FocusEvent<HTMLDivElement>) => {
		if (!event.currentTarget.contains(event.relatedTarget as Node | null)) setTopFocused(false);
	}, []);
	const retry = useCallback(() => {
		server.retry();
		setAttempt((n) => n + 1);
	}, [server]);
	useEffect(() => {
		if (phase.kind !== 'failed' && phase.kind !== 'waiting') return undefined;
		const raf = requestAnimationFrame(() => Spotlight.focus('plex-player-center'));
		return () => cancelAnimationFrame(raf);
	}, [phase.kind]);

	const title = details.type === 'episode' && details.showTitle ? `${details.showTitle} · ${details.title}` : details.title;
	const audioLabel = audio.find((c) => c.id === audioId)?.label;
	const subtitleLabel = subtitles.find((c) => c.id === subtitleId)?.label;
	const topShown = controls || topFocused || !!menu || phase.kind !== 'playing';
	const choices = menu === 'audio' ? audio : subtitles;
	const picked = menu === 'audio' ? audioId : subtitleId;
	const failure = server.error ? plexErrorText(server.error) : phase.kind === 'failed' ? phase.text : null;
	return (
		<Layer
			spotlightId={PLAYER_LAYER_ID}
			spotlightRestrict="self-only"
			className={plex.player}
			data-plex-player={convert ? 'convert' : 'direct'}
			data-plex-engine={engine}
			data-plex-source={source ? (source.type === HLS ? 'conversion' : 'part') : ''}
		>
			{source && !failure && (
				<VideoPlayer
					key={`${engine}:${source.url}`}
					src={source.url}
					type={source.type}
					engine={engine}
					startAt={source.startAt}
					onAvplayFailed={onAvplayFailed}
					apiRef={apiRef}
					onControlsAvailable={onControls}
				/>
			)}
			<Top spotlightId={PLAYER_TOP_ID} className={topShown ? plex.playerTop : `${plex.playerTop} ${plex.playerTopHidden}`} onFocus={onTopFocus} onBlur={onTopBlur}>
				<Button icon="arrowlargeleft" size="small" backgroundOpacity="transparent" onClick={nav.back} aria-label={t('back')} />
				<div className={plex.playerTitle}>{title}</div>
				{convert && <div className={plex.people}>{t('film_player_converted')}</div>}
				{audio.length > 1 && (
					<Button size="small" icon="speaker" onClick={openAudio} data-plex-key="audio">
						{audioLabel ?? t('webos_plex_audio')}
					</Button>
				)}
				{subtitles.length > 1 && (
					<Button size="small" icon="subtitle" onClick={openSubtitles} data-plex-key="subtitles">
						{subtitleLabel ?? t('video_subtitles')}
					</Button>
				)}
				{playlist && playlist.index > 0 && (
					<span data-plex-key="previous">
						<ActionButton icon="jumpbackward" value="previous" onSelect={step}>
							{t('previous')}
						</ActionButton>
					</span>
				)}
				{playlist && playlist.index < playlist.items.length - 1 && (
					<span data-plex-key="next">
						<ActionButton icon="jumpforward" value="next" onSelect={step}>
							{t('next')}
						</ActionButton>
					</span>
				)}
			</Top>
			{offer && !failure && (
				<OfferBox spotlightId="plex-player-offer" className={plex.playerOffer} data-plex-offer={offer.kind}>
					{offer.kind === 'dolby' ? (
						<>
							<div>{t('film_dolby_vision_5')}</div>
							{canConvert && (
								<div>
									<span data-plex-key="offer-convert">
										<Button size="small" onClick={convertForLink}>
											{t('film_server_convert')}
										</Button>
									</span>
								</div>
							)}
						</>
					) : (
						<>
							<div>{t('video_slow_server', {got: formatBitRate(offer.got), need: formatBitRate(offer.need)})}</div>
							<div>
								{offer.lighter && (
									<span data-plex-key="offer-lighter">
										<Button size="small" onClick={playLighter}>
											{t('video_slow_lighter_version', {version: versionLabel(offer.lighter)})}
										</Button>
									</span>
								)}
								{canConvert && (
									<span data-plex-key="offer-convert">
										<Button size="small" onClick={convertForLink}>
											{t('video_slow_server_convert', {rate: formatBitRate(conversionKbpsFor(offer.got) * 1000)})}
										</Button>
									</span>
								)}
								<Button size="small" onClick={closeOffer}>
									{t('close')}
								</Button>
							</div>
						</>
					)}
				</OfferBox>
			)}
			{menu && (
				<Menu spotlightId="plex-player-menu" className={plex.menu} spotlightRestrict="self-only">
					{choices.map((choice) => (
						<ChoiceButton key={choice.id} value={choice.id} selected={choice.id === picked} onSelect={menu === 'audio' ? pickAudio : pickSubtitle}>
							{choice.label}
						</ChoiceButton>
					))}
				</Menu>
			)}
			{notice && !failure && <div className={plex.playerNotice}>{notice}</div>}
			{line && <div className={plex.subtitleLine}>{line}</div>}
			{(failure || phase.kind === 'waiting' || (phase.kind === 'preparing' && !open)) && (
				<Center spotlightId="plex-player-center" className={plex.playerCenter}>
					{failure ? (
						<>
							<div data-plex-error="">{failure}</div>
							<Button onClick={retry}>{t('retry')}</Button>
							<Button onClick={nav.back}>{t('back')}</Button>
						</>
					) : phase.kind === 'waiting' ? (
						<>
							<div>{t('plex_film_waiting_for_server')}</div>
							<div>{t('plex_film_waiting_for_server_detail')}</div>
							<Button onClick={nav.back}>{t('cancel')}</Button>
						</>
					) : (
						<div>{t('plex_signin_connecting')}</div>
					)}
				</Center>
			)}
		</Layer>
	);
};

const Center = createSpotlightContainer({enterTo: 'default-element'});
const OfferBox = createSpotlightContainer({enterTo: 'default-element'});
