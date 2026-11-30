// Immuch360: the subtitle files Plex knows beside a film (a .srt next to it on the disk, or one Plex downloaded), drawn
// by the page over the picture. Samsung's AVPlay takes only local files of SAMI or SMPTE-TT as external subtitles
// (Samsung's subtitles guide), and a remote file would need the download privileges: the page reads the file from the
// server (/library/streams/{id}?encoding=utf-8) and shows its cues at the player's time. The format is read from the
// text, as the Flutter app does (plex_tracks.dart subtitleTextFormatOf): a file named .vtt may hold SubRip or ASS text.

export interface Cue {
	start: number;
	end: number;
	text: string;
}

export type SubtitleFormat = 'srt' | 'vtt' | 'ass';

const SUBRIP_START = /^\d+[ \t]*\r?\n[ \t]*\d{1,2}:\d{2}:\d{2}[,.]\d{1,3}[ \t]*-->/;

/** The format of a subtitle text from its first lines, else from Plex's codec; null for one the page cannot read */
export function subtitleFormatOf(content: string, codec?: string | null): SubtitleFormat | null {
	const head = content.replace(/^\uFEFF/, '').replace(/^\s+/, '').slice(0, 1024);
	if (!head) return null;
	if (head.startsWith('WEBVTT')) return 'vtt';
	if (head.toLowerCase().startsWith('[script info]')) return 'ass';
	if (SUBRIP_START.test(head)) return 'srt';
	const c = (codec || '').toLowerCase();
	if (c === 'srt' || c === 'subrip') return 'srt';
	if (c === 'vtt' || c === 'webvtt') return 'vtt';
	if (c === 'ass' || c === 'ssa') return 'ass';
	return null;
}

/** "01:02:03,456", "02:03.456", "0:01:02.03" in seconds, null when it is no time */
function seconds(value: string): number | null {
	const match = /^(?:(\d+):)?(\d{1,2}):(\d{1,2})(?:[.,](\d{1,3}))?$/.exec(value.trim());
	if (!match) return null;
	const fraction = match[4] ? Number(`0.${match[4]}`) : 0;
	return Number(match[1] || 0) * 3600 + Number(match[2]) * 60 + Number(match[3]) + fraction;
}

/** The text of a cue without its markup: <i>, {\an8}, ASS overrides, \N line breaks */
export function plainCueText(text: string): string {
	return text
		.replace(/\{[^}]*\}/g, '')
		.replace(/\\[Nn]/g, '\n')
		.replace(/\\h/g, ' ')
		.replace(/<[^>]+>/g, '')
		.replace(/&amp;/g, '&')
		.replace(/&lt;/g, '<')
		.replace(/&gt;/g, '>')
		.replace(/&nbsp;/g, ' ')
		.split('\n')
		.map((line) => line.trim())
		.filter(Boolean)
		.join('\n');
}

function parseBlocks(content: string): Cue[] {
	const cues: Cue[] = [];
	const blocks = content.replace(/^\uFEFF/, '').replace(/\r\n?/g, '\n').split(/\n{2,}/);
	for (const block of blocks) {
		const lines = block.split('\n');
		const at = lines.findIndex((line) => line.indexOf('-->') >= 0);
		if (at < 0) continue;
		const [from, to] = lines[at]!.split('-->');
		const start = seconds(from ?? '');
		const end = seconds((to ?? '').trim().split(/\s+/)[0] ?? '');
		if (start === null || end === null || end <= start) continue;
		const text = plainCueText(lines.slice(at + 1).join('\n'));
		if (text) cues.push({start, end, text});
	}
	return cues;
}

function parseAss(content: string): Cue[] {
	const cues: Cue[] = [];
	let fields: string[] | null = null;
	let inEvents = false;
	for (const raw of content.replace(/^\uFEFF/, '').replace(/\r\n?/g, '\n').split('\n')) {
		const line = raw.trim();
		if (/^\[.*\]$/.test(line)) {
			inEvents = line.toLowerCase() === '[events]';
			continue;
		}
		if (!inEvents) continue;
		if (/^format:/i.test(line)) {
			fields = line.slice(7).split(',').map((f) => f.trim().toLowerCase());
			continue;
		}
		if (!/^dialogue:/i.test(line)) continue;
		const names = fields ?? ['layer', 'start', 'end', 'style', 'name', 'marginl', 'marginr', 'marginv', 'effect', 'text'];
		const values = line.slice(9).split(',');
		const textAt = names.indexOf('text');
		const head = values.slice(0, textAt).map((v) => v.trim());
		const body = values.slice(textAt).join(',');
		const start = seconds(head[names.indexOf('start')] ?? '');
		const end = seconds(head[names.indexOf('end')] ?? '');
		if (start === null || end === null || end <= start) continue;
		const text = plainCueText(body);
		if (text) cues.push({start, end, text});
	}
	return cues;
}

/** The cues of a subtitle file, in time order */
export function parseSubtitles(content: string, format: SubtitleFormat): Cue[] {
	const cues = format === 'ass' ? parseAss(content) : parseBlocks(content);
	return cues.sort((a, b) => a.start - b.start || a.end - b.end);
}

/** The text shown at a time: every cue that covers it, one under the other */
export function cueAt(cues: Cue[], time: number): string {
	// The first cue that may still cover the time (binary search on the start), then the few that overlap
	let low = 0;
	let high = cues.length;
	while (low < high) {
		const mid = (low + high) >> 1;
		if (cues[mid]!.start <= time) low = mid + 1;
		else high = mid;
	}
	const shown: string[] = [];
	for (let i = low - 1; i >= 0 && i >= low - 8; i--) {
		const cue = cues[i]!;
		if (cue.start <= time && time < cue.end) shown.unshift(cue.text);
	}
	return shown.join('\n');
}
