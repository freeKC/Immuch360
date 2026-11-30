// Immuch360: the rows of a long Plex grid on the TV (ui.tsx, RowWindow and PosterRows): with a library of 3000 films,
// only the rows near the view hold posters (an observer stands in for the TV's IntersectionObserver), the row of the
// poster a screen comes back to is there from the start, a row mounts once near and empties once far, the row with
// the focus stays.
import React from 'react';
import {act, render} from '@testing-library/react';
import {PlexServerClient} from './client';
import type {PlexItem} from './parse';
import {EAGER_ROWS, POSTER_COLUMNS, PosterRows, RowWindow, type OpenServer} from './ui';

type Report = (entries: {target: Element; isIntersecting: boolean}[]) => void;

class FakeObserver {
	static last: FakeObserver | null = null;
	readonly elements = new Set<Element>();
	constructor(readonly report: Report) {
		FakeObserver.last = this;
	}
	observe(element: Element) {
		this.elements.add(element);
	}
	unobserve(element: Element) {
		this.elements.delete(element);
	}
	disconnect() {
		this.elements.clear();
	}
}

const film = (n: number): PlexItem => ({
	ratingKey: String(10000 + n),
	type: 'movie',
	title: `Made Up Film ${n}`,
	sortTitle: `made up film ${n}`,
	year: 2000,
	thumb: null,
	art: null,
	contentRating: null,
	durationMs: null,
	viewOffsetMs: null,
	viewCount: 0,
	addedAt: null,
	index: null,
	parentIndex: null,
	showTitle: null,
	leafCount: null,
	viewedLeafCount: null,
	grandparentRatingKey: null,
	parentRatingKey: null,
});

const films = Array.from({length: 3000}, (_, i) => film(i));
const keyOf = (item: PlexItem) => `item:${item.ratingKey}`;
const server = {
	source: {id: 'plex-1'},
	client: new PlexServerClient({base: 'https://plex.test:32400', token: null}, async () => ({status: 200, headers: {get: () => null}, text: async () => ''}), {clientId: 'x', version: '0', device: 'TV', platform: 'Chrome'}),
	mediaToken: null,
	tokenAt: 0,
} as unknown as OpenServer;
const posters = () => document.querySelectorAll('[data-plex-key^="item:"]').length;
const rows = () => Array.from(document.querySelectorAll('[data-plex-row]'));

let saved: unknown;
beforeEach(() => {
	saved = (window as {IntersectionObserver?: unknown}).IntersectionObserver;
	(window as {IntersectionObserver?: unknown}).IntersectionObserver = FakeObserver;
	FakeObserver.last = null;
});
afterEach(() => {
	(window as {IntersectionObserver?: unknown}).IntersectionObserver = saved;
});

const grid = (pinnedKey: string | null = null) => (
	<RowWindow>
		<PosterRows server={server} items={films} keyOf={keyOf} onSelect={() => undefined} pinnedKey={pinnedKey} />
	</RowWindow>
);

test('3000 films: only the first rows hold posters, every row is there to keep the height', () => {
	render(grid());
	expect(rows()).toHaveLength(Math.ceil(3000 / POSTER_COLUMNS));
	expect(posters()).toBe(EAGER_ROWS * POSTER_COLUMNS);
	expect(FakeObserver.last!.elements.size).toBe(rows().length);
});

test('the poster a screen comes back to: its row and its neighbours are there from the start', () => {
	render(grid('item:12100'));
	expect(document.querySelector('[data-plex-key="item:12100"]')).toBeTruthy();
	expect(posters()).toBe((EAGER_ROWS + 3) * POSTER_COLUMNS);
});

test('a row mounts once near the view and empties once far; the row with the focus stays', () => {
	render(grid());
	const observer = FakeObserver.last!;
	const row = rows()[200]!;
	act(() => observer.report([{target: row, isIntersecting: true}]));
	expect(row.querySelectorAll('[data-plex-key]')).toHaveLength(POSTER_COLUMNS);
	act(() => observer.report([{target: row, isIntersecting: false}]));
	expect(row.querySelectorAll('[data-plex-key]')).toHaveLength(0);
	// The first row: seen near, then the focus in it while the observer calls it far
	const first = rows()[0]!;
	act(() => observer.report([{target: first, isIntersecting: true}]));
	act(() => (first.querySelector('.spottable') as HTMLElement).focus());
	act(() => observer.report([{target: first, isIntersecting: false}]));
	expect(first.querySelectorAll('[data-plex-key]')).toHaveLength(POSTER_COLUMNS);
	expect(posters()).toBeLessThanOrEqual(EAGER_ROWS * POSTER_COLUMNS);
});
