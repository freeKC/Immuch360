// Immuch360: which player plays the Plex films on this TV, and what it decodes. Samsung's AVPlay when the TV has it
// (it plays MKV and TS, switches audio tracks and gives the subtitles inside the file), else the HTML video element.

import {avplayApi} from '../../platform/avplay';
import {tizenInfo} from '../../platform/tizen';
import {knownDecoders} from '../video/session';
import {largestDecoded} from '../video/decoders';
import {tvDecoders, type PlayerEngine, type TvDecoders} from './playback';

export const filmEngine = (): PlayerEngine => (avplayApi() ? 'avplay' : 'html');

function canPlayType(type: string): boolean {
	if (typeof document === 'undefined') return false;
	try {
		return document.createElement('video').canPlayType(type) !== '';
	} catch {
		return false;
	}
}

/** The decoders of an engine of this TV; the decoder record of the session lifts the size limit above 4K */
export function decodersFor(engine: PlayerEngine = filmEngine()): TvDecoders {
	const largest = largestDecoded(knownDecoders());
	const maxPixels = largest === '5.7K' ? 7680 * 4320 : 3840 * 2160 * 1.15;
	return tvDecoders(engine, canPlayType, maxPixels);
}

/** The height of the TV's panel, for the version that fits it: 8K, UHD, else full HD */
export function screenHeight(): number {
	try {
		const {panel8k, uhdPanel} = tizenInfo();
		if (panel8k) return 4320;
		if (uhdPanel) return 2160;
	} catch {
		// not a Samsung TV
	}
	const h = typeof window !== 'undefined' && window.screen ? window.screen.height * (window.devicePixelRatio || 1) : 1080;
	return Math.max(1080, Math.min(4320, Math.round(h || 1080)));
}
