// Immuch360: what the TV's Plex screens share: the load of a screen's data (kept for the session, so that Back finds
// the screen as it was and its focus), the focus of a screen when it opens or comes back, the posters with their
// pictures loaded only near the screen (a Samsung TV gives a test install 120 MB), and the context of the servers.

import React, {useCallback, useContext, useEffect, useMemo, useRef, useState} from 'react';
import Spotlight from '@enact/spotlight';
import {SpottableDiv} from '../../utils/spotlight';
import {PlexError, type PlexServerClient} from './client';
import {watchedPart} from './films';
import type {PlexItem} from './parse';
import {pictureUrl} from './playback';
import type {PlexServerSource} from './servers';
import css from './plex.module.less';

/** A server opened for the screens: its client at the connection that answered, and the token of the pictures */
export interface OpenServer {
	source: PlexServerSource;
	client: PlexServerClient;
	/** The transient token of the server (or its own) for the URLs of pictures and players */
	mediaToken: string | null;
}

export interface PlexScreensContext {
	open: (sourceId: string) => Promise<OpenServer>;
	/** Forgets an opened server, so that the next screen connects again (Retry) */
	reopen: (sourceId: string) => void;
}

export const PlexContext = React.createContext<PlexScreensContext | null>(null);

export function usePlexContext(): PlexScreensContext {
	const context = useContext(PlexContext);
	if (!context) throw new Error('no Plex context');
	return context;
}

const cache = new Map<string, unknown>();

/** Forgets what the screens loaded (Refresh, a removed server, sign out) */
export function forgetLoaded(prefix = ''): void {
	Array.from(cache.keys())
		.filter((key) => key.indexOf(prefix) === 0)
		.forEach((key) => cache.delete(key));
}

export interface Loaded<T> {
	data: T | null;
	error: unknown;
	loading: boolean;
	retry: () => void;
}

/** The data of a screen: from the session's cache when it was read before, else loaded; key null waits */
export function useLoad<T>(key: string | null, load: (signal: AbortSignal | undefined) => Promise<T>): Loaded<T> {
	const [attempt, setAttempt] = useState(0);
	// What the last load of this key and attempt gave; the cache serves a key read before
	const [settled, setSettled] = useState<{key: string; attempt: number; data: T | null; error: unknown} | null>(null);
	const loadRef = useRef(load);
	useEffect(() => {
		loadRef.current = load;
	});
	useEffect(() => {
		if (key === null || cache.has(key)) return undefined;
		const controller = typeof AbortController === 'undefined' ? null : new AbortController();
		let alive = true;
		loadRef.current(controller?.signal).then(
			(data) => {
				if (!alive) return;
				cache.set(key, data);
				setSettled({key, attempt, data, error: null});
			},
			(error) => {
				if (alive) setSettled({key, attempt, data: null, error});
			}
		);
		return () => {
			alive = false;
			controller?.abort();
		};
	}, [key, attempt]);
	const retry = useCallback(() => {
		if (key !== null) cache.delete(key);
		setAttempt((n) => n + 1);
	}, [key]);
	const cached = key !== null && cache.has(key) ? (cache.get(key) as T) : null;
	const mine = settled !== null && settled.key === key && settled.attempt === attempt ? settled : null;
	const data = cached ?? mine?.data ?? null;
	const error = data === null ? (mine?.error ?? null) : null;
	return {data, error, loading: key !== null && data === null && error === null, retry};
}

/** The server of a screen, opened once for the panel */
export function useServer(sourceId: string): Loaded<OpenServer> {
	const {open, reopen} = usePlexContext();
	const loaded = useLoad(`server:${sourceId}`, () => open(sourceId));
	const {retry} = loaded;
	const retryAll = useCallback(() => {
		reopen(sourceId);
		retry();
	}, [reopen, retry, sourceId]);
	return {...loaded, retry: retryAll};
}

/**
 * A screen whose data failed because its server stopped answering comes back by itself once the server answers again
 * (the breaker closes after one of its probes), as the Flutter app's pages do; a failure that came while a probe was
 * on its way, with the breaker closed since, is tried again a second later
 */
export function useComeBack(server: OpenServer | null, error: unknown, retry: () => void): void {
	useEffect(() => {
		const breaker = server?.client.breaker;
		if (!breaker || !(error instanceof PlexError) || (error.code !== 'stopped' && error.code !== 'unreachable')) return undefined;
		const timer = !breaker.isOpen ? setTimeout(retry, 1000) : null;
		const stop = breaker.subscribe(() => {
			if (!breaker.isOpen) retry();
		});
		return () => {
			stop();
			if (timer) clearTimeout(timer);
		};
	}, [server, error, retry]);
}

/**
 * The focus of a screen: once ready, the tile it was left from (focusKey, its data-plex-key) when it comes back, else
 * the first spottable of its container
 */
export function useScreenFocus(containerId: string, ready: boolean, focusKey: string | null | undefined): void {
	const done = useRef(false);
	useEffect(() => {
		if (!ready || done.current) return undefined;
		done.current = true;
		const raf = requestAnimationFrame(() => {
			if (focusKey && focusPlexKey(focusKey)) return;
			Spotlight.focus(containerId);
		});
		return () => cancelAnimationFrame(raf);
	}, [ready, containerId, focusKey]);
}

/** Focuses the spottable element marked with that data-plex-key (or inside it); false when there is none */
export function focusPlexKey(key: string): boolean {
	if (typeof document === 'undefined') return false;
	const marked = document.querySelector(`[data-plex-key="${key.replace(/["\\]/g, '')}"]`);
	if (!marked) return false;
	const target = marked.classList.contains('spottable') ? marked : marked.querySelector('.spottable');
	if (!target) return false;
	if (Spotlight.focus(target as unknown as string)) return true;
	// Spotlight refuses an element it does not see laid out yet: the element itself, which Spotlight follows
	(target as HTMLElement).focus();
	return document.activeElement === target;
}

/** The data-plex-key of the element with the focus, for the screen to come back to */
export function focusedPlexKey(): string | null {
	const current = (Spotlight.getCurrent?.() as HTMLElement | null) ?? (typeof document !== 'undefined' ? (document.activeElement as HTMLElement | null) : null);
	const element = current && current.closest ? (current.closest('[data-plex-key]') as HTMLElement | null) : null;
	return element ? element.getAttribute('data-plex-key') : null;
}

// One observer for every poster: a picture loads when its tile comes within a screen of the view, and is let go when
// it is far from it again
type Watcher = (near: boolean) => void;
let observer: IntersectionObserver | null = null;
const watchers = new Map<Element, Watcher>();

function observe(element: Element, watcher: Watcher): () => void {
	if (typeof IntersectionObserver === 'undefined') {
		watcher(true);
		return () => undefined;
	}
	if (!observer) {
		observer = new IntersectionObserver(
			(entries) => entries.forEach((entry) => watchers.get(entry.target)?.(entry.isIntersecting)),
			{rootMargin: '100% 0px 100% 0px'}
		);
	}
	watchers.set(element, watcher);
	observer.observe(element);
	return () => {
		watchers.delete(element);
		observer?.unobserve(element);
	};
}

interface PosterProps {
	server: OpenServer;
	item: PlexItem;
	plexKey: string;
	onSelect: (item: PlexItem) => void;
	/** A still (an episode, On Deck) rather than a poster */
	wide?: boolean;
	secondary?: string | null;
}

/** A poster of a film, a show, a season or an episode, its picture at tile size, its watched part along the bottom */
export const Poster: React.FC<PosterProps> = React.memo(({server, item, plexKey, onSelect, wide, secondary}) => {
	const node = useRef<HTMLDivElement | null>(null);
	const [near, setNear] = useState(false);
	const [failed, setFailed] = useState(false);
	useEffect(() => (node.current ? observe(node.current, setNear) : undefined), []);
	const width = wide ? 400 : 240;
	const height = wide ? 225 : 360;
	const src = useMemo(() => pictureUrl(server.client, item.thumb, width, height, server.mediaToken), [server, item.thumb, width, height]);
	const click = useCallback(() => onSelect(item), [onSelect, item]);
	const fail = useCallback(() => setFailed(true), []);
	const part = watchedPart(item);
	const second = secondary === undefined ? (item.year ? String(item.year) : null) : secondary;
	return (
		<SpottableDiv className={wide ? `${css.poster} ${css.wide}` : css.poster} onClick={click} data-plex-key={plexKey}>
			<div className={css.posterCover} ref={node}>
				{src && near && !failed ? <img className={css.posterImage} src={src} alt="" onError={fail} /> : <span className={css.posterLetter}>{(item.title || '?').slice(0, 1).toUpperCase()}</span>}
				{part !== null && <span className={css.progress} style={{width: `${Math.round(part * 100)}%`}} />}
			</div>
			<div className={css.posterTitle}>{item.title}</div>
			{second && <div className={css.posterSecondary}>{second}</div>}
		</SpottableDiv>
	);
});

Poster.displayName = 'Poster';
