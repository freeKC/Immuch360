// Immuch360: the two Plex settings of the TV, as the Android TV app has them in Settings (the TV app has no settings
// page: they are switches of the Plex page): "Film details from Wikipedia" and "Let the media server convert what this
// device cannot play", both on by default as in the Flutter app (viewer_config.dart). Kept in localStorage.

const KEY = 'immuch360_plex_settings';

export interface PlexSettings {
	/** The lead of the film's Wikipedia article on its page; off deletes the leads kept */
	wikipedia: boolean;
	/** The Plex server converts a film the TV cannot play as it is; off: the TV tries it as it is, else says it cannot */
	conversion: boolean;
}

const DEFAULTS: PlexSettings = {wikipedia: true, conversion: true};

type Listener = () => void;
const listeners = new Set<Listener>();

export function plexSettings(): PlexSettings {
	try {
		const saved = JSON.parse(localStorage.getItem(KEY) || '{}') as Partial<PlexSettings>;
		return {wikipedia: typeof saved.wikipedia === 'boolean' ? saved.wikipedia : DEFAULTS.wikipedia, conversion: typeof saved.conversion === 'boolean' ? saved.conversion : DEFAULTS.conversion};
	} catch {
		return {...DEFAULTS};
	}
}

export function setPlexSetting<K extends keyof PlexSettings>(name: K, value: PlexSettings[K]): void {
	const next = {...plexSettings(), [name]: value};
	try {
		localStorage.setItem(KEY, JSON.stringify(next));
	} catch {
		// kept for this run only
	}
	listeners.forEach((listener) => listener());
}

export function subscribePlexSettings(listener: Listener): () => void {
	listeners.add(listener);
	return () => {
		listeners.delete(listener);
	};
}
