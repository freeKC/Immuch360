// Immuch360: the audio and subtitle menus of a Plex film on the TV: Plex's names for the tracks ("Français (AC3 5.1)",
// "English (SRT External)"), the account's pick first, the user's pick written back to Plex. A port of the Flutter
// app's plex_tracks.dart for Samsung's AVPlay: AVPlay lists the tracks inside the file by its own indexes
// (getTotalTrackInfo); they are matched to Plex's streams by their order among the tracks of their kind, and only when
// the counts and the languages agree, so that a track never gets the name of another. Subtitle files beside the film
// are drawn by the page (subtitles.ts). The HTML video element of the TV cannot switch the audio of a file: there,
// another audio track plays through the server's conversion, which takes the track Plex has for the account.

import type {AvplayTrack} from '../video/avplaySession';
import {isSidecar, isTextSubtitle, streamLabel, type PlexPart, type PlexStream} from './parse';

export interface TrackChoice {
	/** "a:<plex stream id>", "s:<id>", "off" */
	id: string;
	label: string;
	stream: PlexStream | null;
	/** The index of the track in AVPlay's list, for a track inside the file AVPlay reported */
	avplayIndex: number | null;
	/** A subtitle file beside the film, drawn by the page */
	sidecar: boolean;
	/** A picture subtitle inside the file, drawn into the picture by the server's conversion */
	burn?: boolean;
}

const LANGUAGE_ALIASES: Record<string, string> = {fre: 'fra', ger: 'deu', dut: 'nld', chi: 'zho', cze: 'ces', gre: 'ell', per: 'fas', rum: 'ron', slo: 'slk', alb: 'sqi', arm: 'hye', baq: 'eus', bur: 'mya', geo: 'kat', ice: 'isl', mac: 'mkd', mao: 'mri', may: 'msa', tib: 'bod', wel: 'cym'};
const TWO_TO_THREE: Record<string, string> = {fr: 'fra', en: 'eng', de: 'deu', es: 'spa', it: 'ita', pt: 'por', nl: 'nld', ja: 'jpn', zh: 'zho', ko: 'kor', ru: 'rus', ar: 'ara', sv: 'swe', no: 'nor', da: 'dan', fi: 'fin', pl: 'pol', cs: 'ces', el: 'ell', tr: 'tur', he: 'heb', hu: 'hun', ro: 'ron', uk: 'ukr', hi: 'hin', th: 'tha', vi: 'vie'};

function normalLanguage(code: string | null | undefined): string | null {
	const c = (code || '').toLowerCase().split(/[-_]/)[0]!;
	if (!c || c === 'und' || c === 'unknown') return null;
	if (c.length === 2) return TWO_TO_THREE[c] ?? c;
	return LANGUAGE_ALIASES[c] ?? c;
}

/** Whether a track's language (from the player) and a Plex stream's agree; a track that tells none agrees */
export function languagesAgree(trackLanguage: string | null, stream: PlexStream): boolean {
	const track = normalLanguage(trackLanguage);
	if (!track) return true;
	const plex = normalLanguage(stream.languageCode) ?? normalLanguage(stream.languageTag);
	return !plex || plex === track;
}

const embeddedOf = (part: PlexPart, type: 'audio' | 'subtitle') => part.streams.filter((s) => s.type === type && !isSidecar(s)).sort((a, b) => (a.index ?? 0) - (b.index ?? 0));

/** The AVPlay index of each embedded Plex stream of a type, when the counts and the languages agree */
export function matchTracks(part: PlexPart, tracks: AvplayTrack[], type: 'audio' | 'subtitle'): Map<number, number> {
	const streams = embeddedOf(part, type);
	const kind = type === 'audio' ? 'AUDIO' : 'TEXT';
	const player = tracks.filter((t) => t.type === kind);
	const out = new Map<number, number>();
	if (player.length !== streams.length) return out;
	for (let i = 0; i < streams.length; i++) {
		if (!languagesAgree(player[i]!.language, streams[i]!)) return new Map();
	}
	streams.forEach((s, i) => out.set(s.id, player[i]!.index));
	return out;
}

/** The audio menu: every audio track of the file with Plex's name */
export function audioChoices(part: PlexPart, tracks: AvplayTrack[]): TrackChoice[] {
	const matched = matchTracks(part, tracks, 'audio');
	return embeddedOf(part, 'audio').map((s) => ({id: `a:${s.id}`, label: streamLabel(s), stream: s, avplayIndex: matched.get(s.id) ?? null, sidecar: false}));
}

/** At most this many subtitle files are read for a film (Flutter: 12) */
export const MAX_SIDECARS = 12;

/** The subtitle menu: Off, the text subtitles inside the file AVPlay matched, the text files beside the film */
export function subtitleChoices(part: PlexPart, tracks: AvplayTrack[], offLabel: string): TrackChoice[] {
	const matched = matchTracks(part, tracks, 'subtitle');
	const inside = embeddedOf(part, 'subtitle')
		.filter((s) => isTextSubtitle(s) && matched.has(s.id))
		.map((s) => ({id: `s:${s.id}`, label: streamLabel(s), stream: s, avplayIndex: matched.get(s.id)!, sidecar: false}));
	const beside = part.streams
		.filter((s) => isSidecar(s) && isTextSubtitle(s))
		.slice(0, MAX_SIDECARS)
		.map((s) => ({id: `s:${s.id}`, label: streamLabel(s), stream: s, avplayIndex: null, sidecar: true}));
	return [{id: 'off', label: offLabel, stream: null, avplayIndex: null, sidecar: false} as TrackChoice].concat(inside, beside);
}

/**
 * The picture subtitles inside the file (PGS, VobSub): no TV player draws them from a page, so picking one has the
 * Plex server draw it into the picture of its conversion (row F13; the Android TV app's libmpv draws them itself)
 */
export function pictureSubtitleChoices(part: PlexPart): TrackChoice[] {
	return embeddedOf(part, 'subtitle')
		.filter((s) => !isTextSubtitle(s))
		.map((s) => ({id: `s:${s.id}`, label: streamLabel(s), stream: s, avplayIndex: null, sidecar: false, burn: true}));
}

/** The subtitle Plex has for the account, else Off ("off") */
export function initialSubtitle(choices: TrackChoice[]): string {
	const picked = choices.find((c) => c.stream?.selected);
	if (picked) return picked.id;
	return 'off';
}
