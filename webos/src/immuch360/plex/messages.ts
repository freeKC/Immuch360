// Immuch360: what the TV's Plex screens say when something fails, with the texts of the Flutter app (already in the 89
// languages of i18n/) and a few of the TV's own (webos_plex_*). Never the address, the path or the token.

import {currentLocaleTag, t} from '../i18n';
import {PlexError} from './client';

/** The words of a failure of a Plex server (not plex.tv: signInErrorText); file: the failure of a film's file */
export function plexErrorText(error: unknown, {file = false}: {file?: boolean} = {}): string {
	const code = error instanceof PlexError ? error.code : 'unreachable';
	switch (code) {
		case 'stopped':
			return t('webos_plex_server_stopped_answering');
		case 'refused':
			return t('plex_token_refused');
		case 'forbidden':
			return t('plex_token_forbidden');
		case 'other_server':
			return t('plex_server_other');
		case 'not_found':
			return file ? t('plex_film_file_unreadable') : t('webos_plex_not_found');
		case 'no_connection':
			return t('webos_plex_no_secure_address');
		case 'unreachable':
			return t('webos_plex_unreachable');
		default:
			return t('plex_server_unreachable');
	}
}

/** The words of a failure of plex.tv during the sign in */
export function signInErrorText(error: unknown): string {
	const code = error instanceof PlexError ? error.code : 'unreachable';
	if (code === 'refused' || code === 'forbidden') return t('plex_signin_refused');
	if (code === 'unreachable') return t('plex_signin_unreachable');
	return t('plex_signin_failed');
}

/** A bit rate as the app shows it: "850 kbit/s", "9.6 Mbit/s", "43 Mbit/s" (one decimal below 10 Mbit/s) */
export function formatBitRate(bitsPerSecond: number, localeTag: string = currentLocaleTag()): string {
	const format = (n: number, digits: number) => {
		try {
			return n.toLocaleString(localeTag, {maximumFractionDigits: digits});
		} catch {
			return n.toFixed(digits);
		}
	};
	if (bitsPerSecond < 1000000) return t('technical_details_bit_rate_kbps', {value: format(Math.round(bitsPerSecond / 1000), 0)});
	const mbps = bitsPerSecond / 1000000;
	return t('technical_details_bit_rate_mbps', {value: format(mbps, mbps < 10 ? 1 : 0)});
}
