// Immuch360: the "Network shares" page of a TV whose page talks to Plex itself (a Samsung TV, features.ts plexDirect):
// the Plex servers kept on the TV and the screens below them, as a stack. OK on a tile opens the next screen, Back
// goes up one screen and the focus comes back to the tile it was left from; on the first screen Back is the rail's.
// Plex only: the shares, DLNA and cameras need the media bridge of the webOS service, which a Samsung TV has not.

import React, {useCallback, useMemo, useRef, useState} from 'react';
import {useWebOSKeys} from '../../hooks/useWebOSKeys';
import type {RoutePanelProps} from '../../types/navigation';
import {probeAllNow} from './breaker';
import {PlexError} from './client';
import {playToken, readTransientToken} from './playback';
import {openServer, plexServers} from './servers';
import {PlexContext, focusedPlexKey, forgetLoaded, loadedValue, replaceLoaded, type OpenServer, type PlexScreensContext} from './ui';
import {PlexAddServer} from './screens/PlexAddServer';
import {PlexChildren} from './screens/PlexChildren';
import {PlexFilmLibraries} from './screens/PlexFilmLibraries';
import {PlexFolder} from './screens/PlexFolder';
import {PlexGrid, type GridState} from './screens/PlexGrid';
import {PlexHome} from './screens/PlexHome';
import {PlexItemPage, type ItemHint} from './screens/PlexItemPage';
import {PlexPlayer, type PlayRequest} from './screens/PlexPlayer';
import {PlexServerPage} from './screens/PlexServerPage';
import {PlexSignIn} from './screens/PlexSignIn';
import type {PlexSection} from './parse';

export type PlexScreen =
	| {kind: 'home'}
	| {kind: 'signin'}
	| {kind: 'address'; sourceId?: string}
	| {kind: 'films'}
	| {kind: 'server'; sourceId: string; started?: boolean}
	| {kind: 'grid'; sourceId: string; section: PlexSection; state?: GridState}
	| {kind: 'children'; sourceId: string; ratingKey: string; title: string}
	| {kind: 'item'; sourceId: string; ratingKey: string; hint?: ItemHint}
	| {kind: 'folder'; sourceId: string; ref: string; name: string; parent?: string}
	| {kind: 'player'; request: PlayRequest};

interface Entry {
	screen: PlexScreen;
	/** The tile the screen was left from, to focus when it comes back */
	focusKey: string | null;
}

/** How the screens move: to another one, back, or back to the first */
export interface PlexNavigation {
	push: (screen: PlexScreen) => void;
	back: () => void;
	home: () => void;
	/** Keeps a screen's own state (the order and the filters of a grid) for when it comes back */
	keep: (screen: PlexScreen) => void;
	/** Puts another screen in the place of this one (the sign in done: the server's screen) */
	replace: (screen: PlexScreen) => void;
}

const PlexPanel: React.FC<RoutePanelProps> = () => {
	const [stack, setStack] = useState<Entry[]>([{screen: {kind: 'home'}, focusKey: null}]);
	const opened = useRef(new Map<string, Promise<OpenServer>>());
	// The readings of a transient token on their way, and those made once for a server whose picture failed
	const renewing = useRef(new Map<OpenServer, Promise<OpenServer>>());
	const checkedOnce = useRef(new WeakMap<OpenServer, Promise<OpenServer>>());

	const context = useMemo<PlexScreensContext>(
		() => ({
			open(sourceId) {
				let pending = opened.current.get(sourceId);
				if (!pending) {
					const source = plexServers().find((s) => s.id === sourceId);
					pending = source
						? openServer(source).then(async ({client, source: current}) => ({source: current, client, mediaToken: await playToken(client), tokenAt: Date.now()}))
						: Promise.reject(new PlexError('no_connection'));
					opened.current.set(sourceId, pending);
					pending.catch(() => opened.current.delete(sourceId));
				}
				return pending;
			},
			reopen(sourceId) {
				opened.current.delete(sourceId);
				forgetLoaded(`server:${sourceId}`);
				probeAllNow();
			},
			renew(sourceId, stale, {once = false} = {}) {
				if (once) {
					const checked = checkedOnce.current.get(stale);
					if (checked) return checked;
				}
				let pending = renewing.current.get(stale);
				if (!pending) {
					// A server that does not answer now keeps its token: only a new one read from it takes its place
					pending = readTransientToken(stale.client).then((token) => {
						renewing.current.delete(stale);
						const key = `server:${sourceId}`;
						const current = loadedValue<OpenServer>(key);
						// Signed out, removed, or opened again in the meantime: nothing to replace
						if (current !== null && current !== stale) return current;
						if (!token || token === stale.mediaToken) {
							stale.tokenAt = Date.now();
							return stale;
						}
						const next: OpenServer = {...stale, mediaToken: token, tokenAt: Date.now()};
						if (opened.current.has(sourceId)) opened.current.set(sourceId, Promise.resolve(next));
						if (current === stale) replaceLoaded(key, next);
						return next;
					});
					pending = pending.catch(() => {
						renewing.current.delete(stale);
						return loadedValue<OpenServer>(`server:${sourceId}`) ?? stale;
					});
					renewing.current.set(stale, pending);
				}
				if (once) checkedOnce.current.set(stale, pending);
				return pending;
			},
		}),
		[]
	);

	const nav = useMemo<PlexNavigation>(
		() => ({
			push(screen) {
				const focusKey = focusedPlexKey();
				setStack((current) => {
					const top = current[current.length - 1]!;
					return current.slice(0, -1).concat([{...top, focusKey}, {screen, focusKey: null}]);
				});
			},
			back() {
				setStack((current) => (current.length > 1 ? current.slice(0, -1) : current));
			},
			home() {
				opened.current.clear();
				setStack([{screen: {kind: 'home'}, focusKey: null}]);
			},
			keep(screen) {
				setStack((current) => current.slice(0, -1).concat([{...current[current.length - 1]!, screen}]));
			},
			replace(screen) {
				setStack((current) => current.slice(0, -1).concat([{screen, focusKey: null}]));
			},
		}),
		[]
	);

	const top = stack[stack.length - 1]!;
	const back = useCallback(() => nav.back(), [nav]);
	// Back goes up one screen; on the first screen it is left to the rail (the app closes on a Samsung TV)
	useWebOSKeys({onBack: stack.length > 1 ? back : undefined});

	const screen = top.screen;
	// A screen put in the place of another of its kind (the next video, an item found again after a rescan) starts anew
	const which = screen.kind === 'player' ? `${screen.request.details.ratingKey}:${screen.request.mediaId ?? ''}` : screen.kind === 'item' ? screen.ratingKey : screen.kind === 'folder' ? screen.ref : '';
	const key = `${stack.length}:${screen.kind}:${which}`;
	let body: React.ReactNode;
	switch (screen.kind) {
		case 'signin':
			body = <PlexSignIn key={key} nav={nav} />;
			break;
		case 'address':
			body = <PlexAddServer key={key} nav={nav} sourceId={screen.sourceId} />;
			break;
		case 'films':
			body = <PlexFilmLibraries key={key} nav={nav} focusKey={top.focusKey} />;
			break;
		case 'server':
			body = <PlexServerPage key={key} nav={nav} sourceId={screen.sourceId} started={!!screen.started} focusKey={top.focusKey} />;
			break;
		case 'grid':
			body = <PlexGrid key={key} nav={nav} screen={screen} focusKey={top.focusKey} />;
			break;
		case 'children':
			body = <PlexChildren key={key} nav={nav} sourceId={screen.sourceId} ratingKey={screen.ratingKey} title={screen.title} focusKey={top.focusKey} />;
			break;
		case 'item':
			body = <PlexItemPage key={key} nav={nav} sourceId={screen.sourceId} ratingKey={screen.ratingKey} hint={screen.hint} focusKey={top.focusKey} />;
			break;
		case 'folder':
			body = <PlexFolder key={key} nav={nav} sourceId={screen.sourceId} folderRef={screen.ref} name={screen.name} parent={screen.parent} focusKey={top.focusKey} />;
			break;
		case 'player':
			body = <PlexPlayer key={key} nav={nav} request={screen.request} />;
			break;
		default:
			body = <PlexHome key={key} nav={nav} focusKey={top.focusKey} />;
	}
	return <PlexContext.Provider value={context}>{body}</PlexContext.Provider>;
};

export default PlexPanel;
