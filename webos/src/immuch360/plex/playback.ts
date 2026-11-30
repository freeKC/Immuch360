// Immuch360: how a Plex film or episode plays on the TV. Before playback, from what the server told of its file (the
// container and the codecs of its streams), the TV plays it as it is when its player decodes the video and the audio
// track that plays, else the Plex server converts it (the Plex transcoder, HLS), as on Android TV
// (film_player_choice.dart, film_audio_choice.dart, film_version_choice.dart, plex_transcode.dart). There is no libmpv on
// a TV: the order is Samsung's AVPlay player as it is, then the HTML video element as it is, then the server's
// conversion (study of 29 November 2026, row G1).
//
// The player of a TV page sends no header of its own (AVPlay takes only a cookie and a user agent): the URLs it gets
// carry a token in their query, the transient token of the server (/security/token, valid up to 48 hours, gone when the
// server restarts) rather than the server's own token whenever the server gives one. Those URLs are never logged.
//
// While a film plays the TV tells the server where it is (/:/timeline, every TIMELINE_EVERY_MS and at each pause and
// stop): the Plex apps then resume it at the same place and mark it watched near its end. The Android TV app does not
// report; the TV app does, as the task of 29 November 2026 asked (a difference with Android TV, said in the lot report).

import {PLEX_PLATFORM, PLEX_PRODUCT, type PlexServerClient, type QueryParams} from './client';
import {parseTransientToken, type PlexDetails, type PlexMedia, type PlexPart, type PlexStream} from './parse';

/** What the player of the TV decodes, in Plex's names */
export interface TvDecoders {
	containers: string[];
	video: string[];
	audio: string[];
	/** HEVC is played only in these containers (Samsung's video specifications) */
	hevcContainers: string[];
	/** The most pixels of a picture the TV decodes (its panel and the session's decoder record) */
	maxPixels: number;
	/**
	 * Whether the player picks the audio track of a file it plays as it is: AVPlay does (setSelectTrack), the HTML element
	 * does not (no audioTracks on the engines of Samsung TVs): there a track it cannot decode goes to the conversion
	 */
	canSwitchAudio?: boolean;
}

export type PlayerEngine = 'avplay' | 'html';

const UHD = 3840 * 2160 * 1.15;

/**
 * The decoders of an engine. AVPlay: Samsung's video specifications for 2020 to 2025 TVs (MKV, MP4, MOV, TS, AVI,
 * WebM; H.264, HEVC, MPEG-4, MPEG-2, AV1 and VP9 where the TV answers for them; AAC, AC-3, E-AC-3, MP3, Opus, Vorbis,
 * LPCM; DTS and TrueHD on no TV year read, WMV, VC-1 and WMA dropped from 2025, left out). The HTML element: what the
 * engine says it plays (canPlayType). canPlay answers for a MIME type with codecs.
 */
export function tvDecoders(engine: PlayerEngine, canPlay: (type: string) => boolean, maxPixels: number = UHD): TvDecoders {
	const yes = (type: string) => {
		try {
			return canPlay(type);
		} catch {
			return false;
		}
	};
	// H.264 is on every Samsung TV; an HTML element is asked (a browser built without it, the end to end test)
	const video = engine === 'avplay' || yes('video/mp4; codecs="avc1.640028"') || yes('video/mp4; codecs="avc1.42E01E"') ? ['h264'] : [];
	if (engine === 'avplay' || yes('video/mp4; codecs="hvc1.1.6.L153.B0"')) video.push('hevc', 'h265');
	if (yes('video/webm; codecs="vp09.00.51.08"') || yes('video/webm; codecs="vp9"')) video.push('vp9');
	if (yes('video/mp4; codecs="av01.0.12M.08"')) video.push('av1');
	if (engine === 'avplay') video.push('mpeg4', 'mpeg2video', 'msmpeg4v3', 'vp8');
	else if (yes('video/webm; codecs="vp8"')) video.push('vp8');
	const audio = engine === 'avplay' || yes('audio/mp4; codecs="mp4a.40.2"') ? ['aac', 'mp3'] : [];
	if (engine === 'avplay') audio.push('ac3', 'eac3', 'opus', 'vorbis', 'pcm', 'lpcm', 'mp2');
	else {
		if (yes('audio/mp4; codecs="ac-3"')) audio.push('ac3');
		if (yes('audio/mp4; codecs="ec-3"')) audio.push('eac3');
		if (yes('audio/webm; codecs="opus"')) audio.push('opus');
		if (yes('audio/webm; codecs="vorbis"')) audio.push('vorbis');
		if (yes('audio/flac') || yes('audio/mp4; codecs="flac"')) audio.push('flac');
	}
	const containers = engine === 'avplay' ? ['mkv', 'matroska', 'mp4', 'm4v', 'mov', 'mpegts', 'ts', 'avi', 'webm'] : ['mp4', 'm4v', 'mov'].concat(yes('video/webm') ? ['webm'] : []);
	return {containers, video, audio, hevcContainers: ['mkv', 'matroska', 'mp4', 'm4v', 'mpegts', 'ts'], maxPixels, canSwitchAudio: engine === 'avplay'};
}

const embedded = (part: PlexPart, type: 'audio' | 'subtitle'): PlexStream[] =>
	part.streams.filter((s) => s.type === type && s.key === null).sort((a, b) => (a.index ?? 0) - (b.index ?? 0));

/** The audio track that plays first: the account's pick, else the default one, else the first */
export function audioThatPlays(part: PlexPart): PlexStream | null {
	const audio = part.streams.filter((s) => s.type === 'audio');
	return audio.find((s) => s.selected) ?? audio.find((s) => s.isDefault) ?? audio[0] ?? null;
}

/** What of a version the TV does not decode, as "video vc1", "audio dca", "container asf", "size 7680 x 4320" */
export function missingFor(media: PlexMedia, part: PlexPart, decoders: TvDecoders, audio: PlexStream | null): string[] {
	const out: string[] = [];
	const container = (part.container ?? media.container ?? '').toLowerCase();
	const videoStream = part.streams.find((s) => s.type === 'video');
	const video = (videoStream?.codec ?? media.videoCodec ?? '').toLowerCase();
	if (container && decoders.containers.indexOf(container) < 0) out.push(`container ${container}`);
	if (video) {
		if (decoders.video.indexOf(video) < 0) out.push(`video ${video}`);
		else if ((video === 'hevc' || video === 'h265') && container && decoders.hevcContainers.indexOf(container) < 0) out.push(`video ${video} in ${container}`);
		if (video === 'h264' && videoStream?.profile && /10/.test(videoStream.profile)) out.push(`video h264 ${videoStream.profile}`);
	}
	if (media.width && media.height && media.width * media.height > decoders.maxPixels) out.push(`size ${media.width} x ${media.height}`);
	const codec = (audio?.codec ?? media.audioCodec ?? '').toLowerCase();
	if (codec && decoders.audio.indexOf(codec) < 0) out.push(`audio ${codec}`);
	return out;
}

/** The best version for the TV: one it decodes that fits the screen, the remembered pick first, else the first one */
export function chooseVersion(details: PlexDetails, decoders: TvDecoders, screenHeight: number, remembered: number | null): PlexMedia | null {
	const medias = details.medias.filter((m) => m.parts.length > 0);
	if (!medias.length) return null;
	const pick = remembered === null ? null : medias.find((m) => m.id === remembered);
	if (pick) return pick;
	const decodable = medias.filter((m) => missingFor(m, m.parts[0]!, decoders, audioThatPlays(m.parts[0]!)).length === 0);
	const fits = decodable.filter((m) => !m.height || m.height <= screenHeight + 60);
	const bySize = (list: PlexMedia[]) => list.slice().sort((a, b) => (b.height ?? 0) - (a.height ?? 0));
	return bySize(fits)[0] ?? bySize(decodable)[0] ?? medias[0]!;
}

export interface PlayPlan {
	mode: 'direct' | 'convert';
	media: PlexMedia;
	part: PlexPart;
	/** The audio track to play; switched when the account's pick cannot play here */
	audio: PlexStream | null;
	audioSwitched: {from: PlexStream; codec: string} | null;
	/** What the TV cannot play, for "converted by the server (this device cannot play ...)" */
	missing: string[];
	/** Played as it is with no audio track the TV decodes (the conversion off): "This film has no sound this device can play" */
	noSound: boolean;
}

/**
 * Direct when the TV decodes the version (with another audio track if need be, on a player that can pick the track),
 * else the server's conversion
 */
export function planPlayback(media: PlexMedia, decoders: TvDecoders, {canConvert = true}: {canConvert?: boolean} = {}): PlayPlan {
	const part = media.parts[0]!;
	const first = audioThatPlays(part);
	let audio = first;
	let switched: PlayPlan['audioSwitched'] = null;
	let missing = missingFor(media, part, decoders, first);
	if (first && decoders.canSwitchAudio !== false && missing.some((m) => m.startsWith('audio '))) {
		const other = part.streams.filter((s) => s.type === 'audio' && s !== first).find((s) => decoders.audio.indexOf((s.codec ?? '').toLowerCase()) >= 0);
		if (other) {
			const rest = missingFor(media, part, decoders, other);
			if (!rest.length) {
				audio = other;
				switched = {from: first, codec: first.codec ?? ''};
				missing = rest;
			}
		}
	}
	const mode = missing.length && canConvert ? 'convert' : 'direct';
	const noSound = mode === 'direct' && missing.some((m) => m.startsWith('audio '));
	return {mode, media, part, audio, audioSwitched: switched, missing, noSound};
}

/** A Dolby Vision profile 5 video: no HDR10 or SDR picture under it, its colours wrong on a TV without Dolby Vision */
export const isDolbyVision5 = (part: PlexPart | null | undefined): boolean => part?.streams.find((s) => s.type === 'video')?.doviProfile === 5;

/** The share of a slow link the conversion may use, and the bounds of the rate asked (film_slow_link.dart) */
export const SLOW_LINK_SHARE = 0.7;
export const CONVERSION_MIN_KBPS = 1500;
export const CONVERSION_MAX_KBPS = 20000;

/** The video rate to ask of the conversion for a link of linkBps bits per second, in kbit/s */
export const conversionKbpsFor = (linkBps: number): number => Math.min(CONVERSION_MAX_KBPS, Math.max(CONVERSION_MIN_KBPS, Math.round((linkBps * SLOW_LINK_SHARE) / 1000)));

/** The bits per second a version needs (its bit rate), null when the server does not tell it */
export const neededBps = (media: PlexMedia): number | null => (media.bitrate && media.bitrate > 0 ? media.bitrate * 1000 : null);

/**
 * The version to offer for a link of linkBps while the one playing needs needBps: of the other versions lighter than
 * it, the richest the link carries with its margin, else the lightest; null when none is known to be lighter
 */
export function lighterVersion(medias: PlexMedia[], current: PlexMedia, linkBps: number, needBps: number): PlexMedia | null {
	const lighter = medias.filter((m) => m !== current && m.parts.length > 0 && neededBps(m) !== null && neededBps(m)! < needBps).sort((a, b) => neededBps(a)! - neededBps(b)!);
	if (!lighter.length) return null;
	const carried = lighter.filter((m) => neededBps(m)! <= linkBps * SLOW_LINK_SHARE);
	return carried.length ? carried[carried.length - 1]! : lighter[0]!;
}

/** A short name of each format the TV cannot play, for the conversion line ("DTS", "VC-1") */
export function formatNames(missing: string[]): string {
	const names: Record<string, string> = {dca: 'DTS', dts: 'DTS', truehd: 'TrueHD', vc1: 'VC-1', wmv3: 'WMV', wmav2: 'WMA', wmapro: 'WMA', flac: 'FLAC', hevc: 'HEVC', h265: 'HEVC', av1: 'AV1', vp9: 'VP9', mpeg4: 'MPEG-4', msmpeg4v3: 'DivX 3', mpeg2video: 'MPEG-2'};
	const out: string[] = [];
	for (const m of missing) {
		const [kind, value] = m.split(' ');
		const name = kind === 'size' ? m.slice(5) : kind === 'container' ? (value ?? '').toUpperCase() : names[value ?? ''] ?? (value ?? '').toUpperCase();
		if (name && out.indexOf(name) < 0) out.push(name);
	}
	return out.join(', ');
}

/** A random session id of a conversion or a playback */
export function newSession(): string {
	const values = new Uint8Array(16);
	if (typeof crypto !== 'undefined' && crypto.getRandomValues) crypto.getRandomValues(values);
	else for (let i = 0; i < values.length; i++) values[i] = Math.floor(Math.random() * 256);
	return Array.prototype.map.call(values, (v: number) => (v < 16 ? '0' : '') + v.toString(16)).join('');
}

export const TRANSCODE_PATH = '/video/:/transcode/universal';
export const MAX_VIDEO_BITRATE_KBPS = 20000;

export interface ConversionRequest {
	ratingKey: string;
	/** The id of this conversion on the server (session= and stop) */
	session: string;
	/**
	 * The id of the playback (X-Plex-Session-Identifier), the same in the timeline reports, so that the server ties
	 * them to its conversion; the conversion's id when not given
	 */
	playbackSession?: string;
	mediaIndex: number;
	offsetSeconds: number;
	/** The audio codecs the converted stream may carry besides AAC */
	audioCodecs: string[];
	maxVideoBitrateKbps?: number;
	videoResolution?: string;
	/** 'burn': the subtitle picked for the film (a picture one inside the file) drawn into the picture by the server */
	subtitles?: 'auto' | 'burn';
}

/** The client profile extra: the TV takes these audio codecs in 5.1 (plex_transcode.dart) */
export function profileExtra(audioCodecs: string[]): string {
	const parts: string[] = [];
	if (audioCodecs.length) parts.push(`append-transcode-target-audio-codec(type=videoProfile&context=streaming&protocol=hls&audioCodec=${audioCodecs.join(',')})`);
	for (const codec of audioCodecs) parts.push(`add-limitation(scope=videoAudioCodec&scopeName=${codec}&type=upperBound&name=audio.channels&value=6)`);
	return parts.join('+');
}

/** The query of the decision call and of start.m3u8, no token */
export function conversionQuery(request: ConversionRequest): QueryParams {
	return {
		path: `/library/metadata/${request.ratingKey}`,
		mediaIndex: request.mediaIndex,
		partIndex: 0,
		protocol: 'hls',
		fastSeek: 1,
		directPlay: 0,
		directStream: 1,
		directStreamAudio: 1,
		subtitles: request.subtitles ?? 'auto',
		subtitleSize: 100,
		audioBoost: 100,
		location: 'lan',
		hasMDE: 1,
		copyts: 1,
		mediaBufferSize: 102400,
		maxVideoBitrate: request.maxVideoBitrateKbps ?? MAX_VIDEO_BITRATE_KBPS,
		videoResolution: request.videoResolution ?? '1920x1080',
		offset: request.offsetSeconds.toFixed(3),
		session: request.session,
		'X-Plex-Session-Identifier': request.playbackSession ?? request.session,
	};
}

/** What the server answers to the decision call */
export interface ConversionDecision {
	code: number | null;
	canConvert: boolean;
}

export function parseDecision(json: unknown): ConversionDecision {
	const c = json && typeof json === 'object' ? (json as {MediaContainer?: Record<string, unknown>}).MediaContainer : null;
	const read = (v: unknown) => (typeof v === 'number' ? v : typeof v === 'string' && /^\d+$/.test(v) ? Number(v) : null);
	const code = c ? (read(c.transcodeDecisionCode) ?? read(c.generalDecisionCode) ?? read(c.mdeDecisionCode)) : null;
	return {code, canConvert: code !== null && code >= 1000 && code < 2000};
}

/** The server's transient token now, null when it gives none in its answer; a failed request throws */
export async function readTransientToken(client: PlexServerClient, signal?: AbortSignal): Promise<string | null> {
	return parseTransientToken(await client.json('/security/token', {type: 'delegation', scope: 'all'}, {signal, timeoutMs: 10000}));
}

/** The token the player's URLs carry: the server's transient one when it gives one, else its own */
export async function playToken(client: PlexServerClient, signal?: AbortSignal): Promise<string | null> {
	try {
		const token = await readTransientToken(client, signal);
		if (token) return token;
	} catch {
		// an older server, a shared user: the server's own token
	}
	return client.target.token;
}

/** The query that names the app and carries the token, for the URLs a player or an image element reads */
export function mediaQuery(client: PlexServerClient, token: string | null): QueryParams {
	return {'X-Plex-Token': token, 'X-Plex-Client-Identifier': client.identity.clientId, 'X-Plex-Product': PLEX_PRODUCT, 'X-Plex-Platform': PLEX_PLATFORM};
}

/** The URL of a part played as it is */
export const directUrl = (client: PlexServerClient, part: PlexPart, token: string | null): string => client.url(part.key, mediaQuery(client, token));

/** The URL of a picture of the server at a size, from its photo transcoder */
export function pictureUrl(client: PlexServerClient, path: string | null, width: number, height: number, token: string | null): string | null {
	if (!path) return null;
	return client.url('/photo/:/transcode', {width: Math.round(width), height: Math.round(height), minSize: 1, upscale: 0, url: path, ...mediaQuery(client, token)});
}

/** Asks the server's decision, then gives the URL of the HLS playlist of the conversion, or null when it refuses */
export async function startConversion(client: PlexServerClient, request: ConversionRequest, token: string | null, signal?: AbortSignal): Promise<{url: string; decision: ConversionDecision} | null> {
	const query = conversionQuery(request);
	const extra = profileExtra(request.audioCodecs);
	const decision = parseDecision(await client.json(`${TRANSCODE_PATH}/decision`, query, {signal, headers: {'X-Plex-Client-Profile-Extra': extra}}));
	if (!decision.canConvert) return null;
	const url = client.url(`${TRANSCODE_PATH}/start.m3u8`, {...query, ...mediaQuery(client, token), 'X-Plex-Client-Profile-Extra': extra});
	return {url, decision};
}

/** Stops a conversion on the server (leaving the player), its failure left aside */
export function stopConversion(client: PlexServerClient, session: string): Promise<void> {
	return client.send('GET', `${TRANSCODE_PATH}/stop`, {session}, {timeoutMs: 8000}).then(
		() => undefined,
		() => undefined
	);
}

export const TIMELINE_EVERY_MS = 10000;

export type TimelineState = 'playing' | 'paused' | 'stopped' | 'buffering';

/** Tells the server where the film stands: the Plex apps resume there, and mark it watched near its end */
export function reportTimeline(client: PlexServerClient, item: {ratingKey: string; durationMs: number | null}, state: TimelineState, timeMs: number, session: string): Promise<void> {
	return client
		.send('GET', '/:/timeline', {
			ratingKey: item.ratingKey,
			key: `/library/metadata/${item.ratingKey}`,
			state,
			time: Math.max(0, Math.round(timeMs)),
			duration: item.durationMs ?? undefined,
			'X-Plex-Session-Identifier': session,
		}, {timeoutMs: 10000})
		.then(
			() => undefined,
			() => undefined
		);
}

/** Writes the audio or subtitle pick back to Plex (subtitles off is 0), so that the Plex apps start with it too */
export function selectStreams(client: PlexServerClient, partId: number, pick: {audioStreamID?: number; subtitleStreamID?: number}): Promise<void> {
	return client.send('PUT', `/library/parts/${partId}`, {...pick, allParts: 1}, {timeoutMs: 10000}).then(
		() => undefined,
		() => undefined
	);
}

/** The place to resume at, in seconds, from Plex's position: not in the first 30 s, nor in the last 2 minutes or 5 % */
export function resumeSeconds(viewOffsetMs: number | null, durationMs: number | null): number | null {
	if (!viewOffsetMs || viewOffsetMs < 30000) return null;
	if (durationMs && (durationMs - viewOffsetMs < 120000 || viewOffsetMs > durationMs * 0.95)) return null;
	return Math.floor(viewOffsetMs / 1000);
}

/** "1:12:03" or "12:03" */
export function clockText(seconds: number): string {
	const s = Math.max(0, Math.floor(seconds));
	const h = Math.floor(s / 3600);
	const m = Math.floor((s % 3600) / 60);
	const sec = s % 60;
	const two = (n: number) => (n < 10 ? `0${n}` : String(n));
	return h ? `${h}:${two(m)}:${two(sec)}` : `${m}:${two(sec)}`;
}

export {embedded as embeddedStreams};
