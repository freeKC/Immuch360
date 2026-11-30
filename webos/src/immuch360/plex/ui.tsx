// Immuch360: what the TV's Plex screens share: the load of a screen's data (kept for the session, so that Back finds
// the screen as it was and its focus), the focus of a screen when it opens or comes back, the posters with their
// pictures loaded only near the screen and the rows of a long grid mounted only near it (a Samsung TV gives a test
// install 120 MB), the transient token of the pictures and players kept fresh, and the context of the servers.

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
	/** When that token was read or last checked (Date.now()) */
	tokenAt: number;
}

export interface PlexScreensContext {
	open: (sourceId: string) => Promise<OpenServer>;
	/** Forgets an opened server, so that the next screen connects again (Retry) */
	reopen: (sourceId: string) => void;
	/**
	 * Reads the server's transient token again: a new one (the server restarted, or the 48 hours passed) gives a new
	 * OpenServer to every screen; the same one leaves it as it was. once: at most one reading for that OpenServer (a
	 * picture that fails)
	 */
	renew: (sourceId: string, stale: OpenServer, options?: {once?: boolean}) => Promise<OpenServer>;
}

/**
 * The transient token lasts up to 48 hours and is gone when the server restarts (Plex's reference for /security/token):
 * it is read again past this age, when the app comes back to the screen, once the server answers again after it
 * stopped, and when a picture fails; a film reads one of its own as it starts (PlexPlayer)
 */
export const TOKEN_RENEW_MS = 12 * 60 * 60 * 1000;

export const PlexContext = React.createContext<PlexScreensContext | null>(null);

export function usePlexContext(): PlexScreensContext {
	const context = useContext(PlexContext);
	if (!context) throw new Error('no Plex context');
	return context;
}

const cache = new Map<string, unknown>();
const cacheListeners = new Map<string, Set<() => void>>();

/** Forgets what the screens loaded (Refresh, a removed server, sign out) */
export function forgetLoaded(prefix = ''): void {
	Array.from(cache.keys())
		.filter((key) => key.indexOf(prefix) === 0)
		.forEach((key) => cache.delete(key));
}

/** What a key loaded until now: null when it was never loaded or was forgotten */
export const loadedValue = <T,>(key: string): T | null => (cache.has(key) ? (cache.get(key) as T) : null);

/** Puts another value in the place of a key loaded before (a server with a new token): the screens on it follow */
export function replaceLoaded(key: string, value: unknown): void {
	cache.set(key, value);
	cacheListeners.get(key)?.forEach((listener) => listener());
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
	// A value put in the place of the key's (replaceLoaded) shows at once
	const [, setReplaced] = useState(0);
	useEffect(() => {
		if (key === null) return undefined;
		const listener = () => setReplaced((n) => n + 1);
		let set = cacheListeners.get(key);
		if (!set) cacheListeners.set(key, (set = new Set()));
		set.add(listener);
		return () => {
			set!.delete(listener);
			if (!set!.size) cacheListeners.delete(key);
		};
	}, [key]);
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

/** The server of a screen, opened once for the panel, its transient token kept fresh */
export function useServer(sourceId: string): Loaded<OpenServer> {
	const {open, reopen, renew} = usePlexContext();
	const loaded = useLoad(`server:${sourceId}`, () => open(sourceId));
	const {retry, data} = loaded;
	const retryAll = useCallback(() => {
		reopen(sourceId);
		retry();
	}, [reopen, retry, sourceId]);
	useEffect(() => {
		if (!data) return undefined;
		const check = () => {
			if (Date.now() - data.tokenAt >= TOKEN_RENEW_MS) void renew(sourceId, data).catch(() => undefined);
		};
		check();
		const onVisible = () => {
			if (document.visibilityState !== 'hidden') check();
		};
		document.addEventListener('visibilitychange', onVisible);
		// The server answering again after it stopped: it may have restarted, which destroys its transient tokens
		const breaker = data.client.breaker;
		let wasOpen = !!breaker?.isOpen;
		const stop = breaker
			? breaker.subscribe(() => {
					const isOpen = breaker.isOpen;
					if (wasOpen && !isOpen) void renew(sourceId, data).catch(() => undefined);
					wasOpen = isOpen;
				})
			: () => undefined;
		return () => {
			document.removeEventListener('visibilitychange', onVisible);
			stop();
		};
	}, [data, renew, sourceId]);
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
 * its first tile or poster (firstKey; Retry when the screen failed), as the grids of the Android TV app, else the first
 * spottable of its container (the header's Back)
 */
export function useScreenFocus(containerId: string, ready: boolean, focusKey: string | null | undefined, firstKey?: string | null): void {
	const done = useRef(false);
	// The keys as they are when the frame comes (a list that grows in the meantime does not cancel the focus)
	const keys = useRef({focusKey, firstKey});
	useEffect(() => {
		keys.current = {focusKey, firstKey};
	});
	useEffect(() => {
		if (!ready || done.current) return undefined;
		const raf = requestAnimationFrame(() => {
			done.current = true;
			const {focusKey: back, firstKey: first} = keys.current;
			if (back && focusPlexKey(back)) return;
			if (focusFirstTile(containerId, first)) return;
			Spotlight.focus(containerId);
		});
		return () => cancelAnimationFrame(raf);
	}, [ready, containerId]);
}

/** The first tile of a screen, or its Retry when it shows one; false when it has neither */
function focusFirstTile(containerId: string, firstKey: string | null | undefined): boolean {
	if (typeof document === 'undefined') return false;
	const screen = document.querySelector(`[data-plex-screen="${containerId}"]`);
	if (screen && screen.querySelector('[data-plex-error]') && screen.querySelector('[data-plex-key="retry"]')) return focusPlexKey('retry');
	return !!firstKey && focusPlexKey(firstKey);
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

/** How long OK is held on a poster before its menu opens (the Android TV app's long press) */
export const HOLD_MS = 600;
const ENTER = 13;

interface PosterProps {
	server: OpenServer;
	item: PlexItem;
	plexKey: string;
	onSelect: (item: PlexItem) => void;
	/** OK held on the poster: its menu (Play) */
	onHold?: (item: PlexItem) => void;
	/** A still (an episode, On Deck) rather than a poster */
	wide?: boolean;
	secondary?: string | null;
}

/** A poster of a film, a show, a season or an episode, its picture at tile size, its watched part along the bottom */
export const Poster: React.FC<PosterProps> = React.memo(({server, item, plexKey, onSelect, onHold, wide, secondary}) => {
	const node = useRef<HTMLDivElement | null>(null);
	const context = useContext(PlexContext);
	const [near, setNear] = useState(false);
	const width = wide ? 400 : 240;
	const height = wide ? 225 : 360;
	const src = useMemo(() => pictureUrl(server.client, item.thumb, width, height, server.mediaToken), [server, item.thumb, width, height]);
	// The picture that failed, so that a new token (a new src) tries again
	const [failedSrc, setFailedSrc] = useState<string | null>(null);
	const failed = failedSrc !== null && failedSrc === src;
	useEffect(() => (node.current ? observe(node.current, setNear) : undefined), []);
	// OK held: the menu opens once the time passed, and the release that follows does not open the page too
	const holdTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
	const held = useRef(false);
	useEffect(
		() => () => {
			if (holdTimer.current) clearTimeout(holdTimer.current);
		},
		[]
	);
	const keyDown = useCallback(
		(event: React.KeyboardEvent) => {
			if (!onHold || event.keyCode !== ENTER || event.repeat || holdTimer.current) return;
			held.current = false;
			holdTimer.current = setTimeout(() => {
				holdTimer.current = null;
				held.current = true;
				onHold(item);
			}, HOLD_MS);
		},
		[onHold, item]
	);
	const keyUp = useCallback((event: React.KeyboardEvent) => {
		if (event.keyCode !== ENTER || !holdTimer.current) return;
		clearTimeout(holdTimer.current);
		holdTimer.current = null;
	}, []);
	const click = useCallback(() => {
		if (held.current) {
			held.current = false;
			return;
		}
		onSelect(item);
	}, [onSelect, item]);
	// A picture refused may be a token the server no longer knows (it restarted): read once again for this server
	const fail = useCallback(() => {
		setFailedSrc(src);
		void context?.renew(server.source.id, server, {once: true}).catch(() => undefined);
	}, [context, server, src]);
	const part = watchedPart(item);
	const second = secondary === undefined ? (item.year ? String(item.year) : null) : secondary;
	return (
		<SpottableDiv className={wide ? `${css.poster} ${css.wide}` : css.poster} onClick={click} onKeyDown={onHold ? keyDown : undefined} onKeyUp={onHold ? keyUp : undefined} data-plex-key={plexKey}>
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

// The rows of a long grid (a library of thousands of films): a row of posters is mounted only within a screen and a
// half of the view, else it is an empty block of the same height, so that the TV holds a few dozen posters whatever
// the size of the library, as the lazy grids of the Android TV app. The observer's root is the page's scroller (an
// element scrolled out of it is clipped before any margin of the viewport counts); the row with the focus, and the
// row of the poster a screen comes back to, stay mounted.
export const POSTER_COLUMNS = 7;
/** The rows mounted from the start, before the observer has answered */
export const EAGER_ROWS = 4;
const ROW_MARGIN = '150% 0px 150% 0px';

interface RowWindowValue {
	watch: (element: Element, watcher: Watcher) => () => void;
	rowHeight: number;
	reportHeight: (height: number) => void;
}

const RowWindowContext = React.createContext<RowWindowValue | null>(null);

function scrollParent(element: Element | null): Element | null {
	for (let node = element?.parentElement ?? null; node; node = node.parentElement) {
		const style = window.getComputedStyle(node);
		if (/(auto|scroll)/.test(`${style.overflowY} ${style.overflow}`)) return node;
	}
	return null;
}

/** Around the rows of a screen: their observer and the height of a row, for the empty ones */
export const RowWindow: React.FC<{children: React.ReactNode}> = ({children}) => {
	const node = useRef<HTMLDivElement | null>(null);
	const rowWatchers = useRef(new Map<Element, Watcher>());
	const rowObserver = useRef<IntersectionObserver | null>(null);
	const [rowHeight, setRowHeight] = useState(0);
	useEffect(() => {
		if (typeof IntersectionObserver === 'undefined') return undefined;
		const io = new IntersectionObserver((entries) => entries.forEach((entry) => rowWatchers.current.get(entry.target)?.(entry.isIntersecting)), {root: scrollParent(node.current), rootMargin: ROW_MARGIN});
		rowObserver.current = io;
		// The rows mounted before the observer (a child's effect runs before its parent's)
		rowWatchers.current.forEach((_, element) => io.observe(element));
		return () => {
			io.disconnect();
			rowObserver.current = null;
		};
	}, []);
	const watch = useCallback((element: Element, watcher: Watcher) => {
		rowWatchers.current.set(element, watcher);
		rowObserver.current?.observe(element);
		return () => {
			rowWatchers.current.delete(element);
			rowObserver.current?.unobserve(element);
		};
	}, []);
	const reportHeight = useCallback((height: number) => setRowHeight((was) => (height > was + 1 ? height : was)), []);
	const value = useMemo(() => ({watch, rowHeight, reportHeight}), [watch, rowHeight, reportHeight]);
	return (
		<div ref={node}>
			<RowWindowContext.Provider value={value}>{children}</RowWindowContext.Provider>
		</div>
	);
};

interface PosterRowsProps {
	server: OpenServer;
	items: PlexItem[];
	/** The data-plex-key of a poster */
	keyOf: (item: PlexItem) => string;
	onSelect: (item: PlexItem) => void;
	onHold?: (item: PlexItem) => void;
	wide?: boolean | ((item: PlexItem) => boolean);
	secondary?: (item: PlexItem) => string | null;
	/** The poster the screen comes back to: its row is mounted from the start */
	pinnedKey?: string | null;
	/** How many of these rows are mounted from the start (the first rows of the screen) */
	eagerRows?: number;
}

/** The posters of a grid, 7 a row, each row mounted only near the view (inside a RowWindow) */
export const PosterRows: React.FC<PosterRowsProps> = ({server, items, keyOf, onSelect, onHold, wide, secondary, pinnedKey, eagerRows = EAGER_ROWS}) => {
	const rows = useMemo(() => {
		const out: PlexItem[][] = [];
		for (let i = 0; i < items.length; i += POSTER_COLUMNS) out.push(items.slice(i, i + POSTER_COLUMNS));
		return out;
	}, [items]);
	const pinnedRow = useMemo(() => (pinnedKey ? rows.findIndex((row) => row.some((item) => keyOf(item) === pinnedKey)) : -1), [rows, pinnedKey, keyOf]);
	return (
		<>
			{rows.map((row, index) => (
				<PosterRow
					key={index}
					server={server}
					items={row}
					keyOf={keyOf}
					onSelect={onSelect}
					onHold={onHold}
					wide={wide}
					secondary={secondary}
					eager={index < eagerRows || (pinnedRow >= 0 && Math.abs(index - pinnedRow) <= 1)}
				/>
			))}
		</>
	);
};

interface PosterRowProps extends Omit<PosterRowsProps, 'pinnedKey' | 'eagerRows'> {
	eager: boolean;
}

const PosterRow: React.FC<PosterRowProps> = React.memo(({server, items, keyOf, onSelect, onHold, wide, secondary, eager}) => {
	const windowed = useContext(RowWindowContext);
	const active = !!windowed && typeof IntersectionObserver !== 'undefined';
	const node = useRef<HTMLDivElement | null>(null);
	const [near, setNear] = useState(() => !active || eager);
	// A row mounted from the start stays until the observer has seen it near once (the screen scrolls to its poster)
	const sticky = useRef(eager);
	const watch = windowed?.watch;
	useEffect(() => {
		if (!active || !watch || !node.current) return undefined;
		const element = node.current;
		return watch(element, (isNear) => {
			if (isNear) {
				sticky.current = false;
				setNear(true);
				return;
			}
			if (sticky.current || element.contains(document.activeElement)) return;
			setNear(false);
		});
	}, [active, watch]);
	const report = windowed?.reportHeight;
	useEffect(() => {
		if (near && report && node.current && node.current.offsetHeight) report(node.current.offsetHeight);
	}, [near, report, items]);
	const shown = near || !active;
	return (
		<div ref={node} className={css.posterRow} data-plex-row={shown ? 'shown' : 'empty'} style={shown ? undefined : {height: windowed?.rowHeight || undefined}}>
			{shown && (
				<div className={css.posterGrid}>
					{items.map((item) => (
						<Poster
							key={item.ratingKey}
							server={server}
							item={item}
							plexKey={keyOf(item)}
							onSelect={onSelect}
							onHold={onHold}
							wide={typeof wide === 'function' ? wide(item) : wide}
							secondary={secondary ? secondary(item) : undefined}
						/>
					))}
				</div>
			)}
		</div>
	);
});

PosterRow.displayName = 'PosterRow';
