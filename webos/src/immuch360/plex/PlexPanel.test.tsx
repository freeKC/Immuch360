// Immuch360: the TV's own Plex screens (PlexPanel and its screens) against the fake Plex of test/fakes/fake-plex.cjs
// (hand written answers, made up values): the sign in with the code shown, linked, the server reached at its remote
// address after a dead local one, the libraries and On Deck, a film library down to a film and its player (played as
// it is, or converted by the server), a show down to an episode, Back on each screen with the focus coming back,
// the focus on the first tile of a screen and held inside the player, a server restarted (its transient token gone),
// a server that does not answer, and sign out clearing the token.
import React from 'react';
import {act, fireEvent, render, screen, waitFor} from '@testing-library/react';
import PlexPanel from './PlexPanel';
import {setPlexFetch} from './servers';
import {forgetBreaker} from './breaker';
import {forgetLoaded} from './ui';
import {sourceStore} from '../sources/store';

// eslint-disable-next-line @typescript-eslint/no-require-imports
const fakePlex = require('../../../test/fakes/fake-plex.cjs');

const BASE = 'https://plex.test:32400';
const back = () => fireEvent.keyDown(window, {keyCode: 10009});

let fake: ReturnType<typeof fakePlex.createFakePlex>;

beforeEach(() => {
	localStorage.clear();
	for (const s of sourceStore().list()) sourceStore().remove(s.id);
	forgetLoaded();
	forgetBreaker();
	fake = fakePlex.createFakePlex({films: 30, linkAfter: 1});
	setPlexFetch(fake.asFetch());
	(window as {__immuch360PlexTv?: unknown}).__immuch360PlexTv = {plexTv: BASE, clients: BASE};
	jest.spyOn(HTMLMediaElement.prototype, 'play').mockImplementation(() => Promise.resolve());
	jest.spyOn(HTMLMediaElement.prototype, 'pause').mockImplementation(() => {});
	jest.spyOn(HTMLMediaElement.prototype, 'load').mockImplementation(() => {});
	// A TV's video element: H.264 and AAC in MP4
	jest.spyOn(HTMLMediaElement.prototype, 'canPlayType').mockImplementation((type: string) => (/avc1|mp4a/.test(type) ? 'probably' : ''));
});

afterEach(() => {
	setPlexFetch(null);
	delete (window as {__immuch360PlexTv?: unknown}).__immuch360PlexTv;
	forgetBreaker();
	jest.restoreAllMocks();
});

const paths = () => fake.requests().map((r: {path: string}) => r.path);
const focusedKey = () => document.activeElement?.closest('[data-plex-key]')?.getAttribute('data-plex-key') ?? null;
const firstKey = (prefix: string) => document.querySelector(`[data-plex-key^="${prefix}"]`)?.getAttribute('data-plex-key') ?? null;
const arrow = (key: 'ArrowUp' | 'ArrowDown' | 'ArrowLeft') => fireEvent.keyDown(window, {key, keyCode: {ArrowUp: 38, ArrowDown: 40, ArrowLeft: 37}[key]});

async function signInAndOpenServer() {
	render(<PlexPanel contentWidth={1920} />);
	fireEvent.click(screen.getByText('Sign in with Plex'));
	await screen.findByText(fakePlex.PIN_CODE);
	expect(screen.getByText(/open plex\.tv\/link and enter this code/)).toBeTruthy();
	// Linked on the first question, 2 s later; the only server is reached at once
	await screen.findByText('Libraries', undefined, {timeout: 6000});
}

test('sign in with the code: shown, linked, the remote address kept after the dead local one, libraries and On Deck', async () => {
	await signInAndOpenServer();
	expect(screen.getByText('Movies')).toBeTruthy();
	expect(screen.getByText('Series')).toBeTruthy();
	expect(screen.getAllByText('Photos').length).toBeGreaterThan(0);
	expect(screen.queryByText('Music')).toBeNull();
	expect(screen.getByText('On Deck')).toBeTruthy();
	const [server] = sourceStore().list() as {uri?: string; token?: string}[];
	expect(server!.uri).toBe(BASE);
	expect(server!.token).toBe(fakePlex.SERVER_TOKEN);
	expect(fake.requests().some((r: {scheme: string}) => r.scheme === 'http')).toBe(false);
	// Back from the server: the servers of the TV, with the one just added
	back();
	await screen.findByText('Test Plex');
	expect(screen.getByText('Sign out')).toBeTruthy();
});

test('a film library down to a film page and its player; Back closes each screen, the focus back on the poster', async () => {
	await signInAndOpenServer();
	fireEvent.click(screen.getByText('Movies'));
	await screen.findByText('Made Up Film 0001');
	expect(screen.getByText(/Order: Year, newest first/)).toBeTruthy();
	// The focus comes on the first poster, not on the header's Back
	await waitFor(() => expect(focusedKey()).toBe(firstKey('item:')));
	expect(focusedKey()).not.toBeNull();
	// OK on the poster with the remote: the focus is on it
	const poster = screen.getByText('Made Up Film 0001').closest('.spottable') as HTMLElement;
	act(() => poster.focus());
	fireEvent.click(poster);
	await screen.findByText('Play');
	back();
	await screen.findByText('Made Up Film 0001');
	await waitFor(() => expect(document.activeElement?.closest('[data-plex-key]')?.getAttribute('data-plex-key')).toBe('item:10001'));
	back();
	await screen.findByText('Libraries');
});

test('the film the HTML player cannot play is converted by the server: decision, then start.m3u8, stopped on Back', async () => {
	await signInAndOpenServer();
	fireEvent.click(screen.getAllByText('A Made Up Film')[0]!);
	const resume = await screen.findByText('Resume at 1:12:03');
	expect(screen.getByText('Play from the start')).toBeTruthy();
	expect(screen.getByText(/converted by the Plex server/)).toBeTruthy();
	fireEvent.click(resume);
	await waitFor(() => expect(document.querySelector('[data-plex-player]')?.getAttribute('data-plex-player')).toBe('convert'));
	await waitFor(() => expect(document.querySelector('video source')?.getAttribute('src')).toMatch(/start\.m3u8/));
	const decision = fake.requests().find((r: {path: string}) => r.path === '/video/:/transcode/universal/decision');
	expect(decision.query.offset).toBe('4323.000');
	expect(document.querySelector('video source')?.getAttribute('src')).toContain(`X-Plex-Token=${fakePlex.TRANSIENT_TOKEN}`);
	// The playback's id (that of the timeline reports) names the conversion's session, not the conversion's own id
	expect(decision.query['X-Plex-Session-Identifier']).toMatch(/^[0-9a-f]{32}$/);
	expect(decision.query['X-Plex-Session-Identifier']).not.toBe(decision.query.session);
	expect(document.querySelector('video source')?.getAttribute('src')).toContain(`X-Plex-Session-Identifier=${decision.query['X-Plex-Session-Identifier']}`);
	back();
	await screen.findByText('Play from the start');
	await waitFor(() => expect(paths()).toContain('/video/:/transcode/universal/stop'));
});

test('a show down to an episode; the episode a TV plays as it is, after its first bytes came', async () => {
	await signInAndOpenServer();
	fireEvent.click(screen.getByText('Series'));
	fireEvent.click(await screen.findByText('A Made Up Show'));
	fireEvent.click(await screen.findByText('Season 1'));
	fireEvent.click(await screen.findByText('Made Up Episode 1'));
	await screen.findByText('Play');
	expect(screen.getByText(/A Made Up Show · S1 E1/)).toBeTruthy();
	fireEvent.click(screen.getByText('Play'));
	await waitFor(() => expect(document.querySelector('video source')?.getAttribute('src')).toMatch(/\/library\/parts\/4020\/1700000000\/file\.mp4\?X-Plex-Token=/));
	const firstBytes = fake.requests().find((r: {path: string; range: string | null}) => r.path.indexOf('/library/parts/4020') === 0 && r.range);
	expect(firstBytes.range).toBe('bytes=0-65535');
	expect(document.querySelector('[data-plex-player]')?.getAttribute('data-plex-player')).toBe('direct');
	back();
	await screen.findByText('Play');
	back();
	await screen.findByText('Made Up Episode 2');
	back();
	await screen.findByText('Season 1');
});

test('a server that does not answer says so with Retry, and comes back with it', async () => {
	await signInAndOpenServer();
	back();
	await screen.findByText('Test Plex');
	fake.state.down = true;
	forgetLoaded();
	fireEvent.click(screen.getByText('Test Plex'));
	await screen.findByText(/stopped answering|does not answer/, undefined, {timeout: 6000});
	fake.state.down = false;
	fireEvent.click(screen.getByText('Retry'));
	await screen.findByText('Libraries', undefined, {timeout: 6000});
});

test('sign out forgets every Plex server and its token on the TV', async () => {
	await signInAndOpenServer();
	back();
	await screen.findByText('Test Plex');
	fireEvent.click(screen.getByText('Sign out'));
	fireEvent.click(screen.getAllByText('Sign out')[1]!);
	await screen.findByText('Signed out of Plex on this TV.');
	expect(screen.queryByText('Test Plex')).toBeNull();
	expect(localStorage.getItem('immuch360_sources') ?? '').not.toContain(fakePlex.SERVER_TOKEN);
});

test('an ended code offers a new one', async () => {
	fake = fakePlex.createFakePlex({pinExpires: true});
	setPlexFetch(fake.asFetch());
	render(<PlexPanel contentWidth={1920} />);
	fireEvent.click(screen.getByText('Sign in with Plex'));
	await screen.findByText(fakePlex.PIN_CODE);
	const again = await screen.findByText('Get a new code', undefined, {timeout: 6000});
	fireEvent.click(again);
	await screen.findByText(fakePlex.PIN_CODE);
	back();
	await screen.findByText('Sign in with Plex');
});

test("a Samsung TV: AVPlay plays the Matroska film as it is, Plex's track names, the audio picked switched and written back, Back closes the menu then the player", async () => {
	// eslint-disable-next-line @typescript-eslint/no-require-imports
	const {fakeAvplay} = require('../video/fakeAvplay');
	const avplay = fakeAvplay({
		durationMs: 7320000,
		tracks: [
			{index: 0, type: 'VIDEO', extra_info: '{}'},
			{index: 1, type: 'AUDIO', extra_info: '{"language":"fre"}'},
			{index: 2, type: 'AUDIO', extra_info: '{"language":"eng"}'},
			{index: 3, type: 'TEXT', extra_info: '{"language":"eng"}'},
		],
	});
	(window as {tizen?: unknown}).tizen = {application: {}};
	(window as {webapis?: unknown}).webapis = {avplay: avplay.api, appcommon: {AppCommonScreenSaverState: {SCREEN_SAVER_OFF: 0, SCREEN_SAVER_ON: 1}, setScreenSaver: () => {}}};
	try {
		await signInAndOpenServer();
		fireEvent.click(screen.getAllByText('A Made Up Film')[0]!);
		expect(await screen.findByText('Resume at 1:12:03')).toBeTruthy();
		expect(screen.queryByText(/converted by the Plex server/)).toBeNull();
		fireEvent.click(screen.getByText('Play from the start'));
		await waitFor(() => expect(document.querySelector('[data-plex-engine]')?.getAttribute('data-plex-engine')).toBe('avplay'));
		expect(document.querySelector('[data-plex-player]')?.getAttribute('data-plex-player')).toBe('direct');
		await waitFor(() => expect(avplay.names()).toContain('prepareAsync'), {timeout: 3000});
		const opened = avplay.calls.find((c: unknown[]) => c[0] === 'open');
		expect(String(opened[1])).toMatch(new RegExp(`/library/parts/4010/1700000000/file\\.mkv\\?X-Plex-Token=${fakePlex.TRANSIENT_TOKEN}`));
		act(() => avplay.prepareOk());
		// The account's French track and its subtitle file beside the film (drawn by the page, AVPlay's own silenced)
		await screen.findByText('Français (AC3 5.1)');
		await waitFor(() => expect(paths()).toContain('/library/streams/40105'));
		expect(avplay.calls.some((c: unknown[]) => c[0] === 'setSilentSubtitle' && c[1] === true)).toBe(true);
		fireEvent.click(screen.getByText('Français (AC3 5.1)'));
		fireEvent.click(await screen.findByText('English (AC3 5.1)'));
		await waitFor(() => expect(avplay.calls.some((c: unknown[]) => c[0] === 'setSelectTrack' && c[1] === 'AUDIO' && c[2] === 2)).toBe(true));
		// The menu closed by the pick, the focus is back on its button, inside the player
		await waitFor(() => expect(focusedKey()).toBe('audio'));
		const put = fake.requests().find((r: {method: string; path: string}) => r.method === 'PUT' && r.path === '/library/parts/4010');
		expect(put.query.audioStreamID).toBe('40103');
		// The subtitle menu: Off, the one inside the file AVPlay matched, the text file beside it; the picture one left out
		fireEvent.click(screen.getByText('Français Forced (SRT External)'));
		expect(await screen.findByText('English (SRT)')).toBeTruthy();
		expect(screen.getByText('No subtitles')).toBeTruthy();
		expect(screen.queryByText('Deutsch (PGS External)')).toBeNull();
		back();
		await waitFor(() => expect(screen.queryByText('No subtitles')).toBeNull());
		expect(document.querySelector('[data-plex-player]')).toBeTruthy();
		back();
		await screen.findByText('Play from the start');
		expect(avplay.names()).toContain('close');
	} finally {
		delete (window as {tizen?: unknown}).tizen;
		delete (window as {webapis?: unknown}).webapis;
	}
});

test('a Samsung TV: AVPlay failing on the Matroska film hands it to the server conversion at the same place', async () => {
	// eslint-disable-next-line @typescript-eslint/no-require-imports
	const {fakeAvplay} = require('../video/fakeAvplay');
	const avplay = fakeAvplay({durationMs: 7320000});
	(window as {tizen?: unknown}).tizen = {application: {}};
	(window as {webapis?: unknown}).webapis = {avplay: avplay.api, appcommon: {AppCommonScreenSaverState: {SCREEN_SAVER_OFF: 0, SCREEN_SAVER_ON: 1}, setScreenSaver: () => {}}};
	try {
		await signInAndOpenServer();
		fireEvent.click(screen.getAllByText('A Made Up Film')[0]!);
		fireEvent.click(await screen.findByText('Resume at 1:12:03'));
		await waitFor(() => expect(avplay.names()).toContain('prepareAsync'), {timeout: 3000});
		act(() => avplay.prepareFail('PLAYER_ERROR_NOT_SUPPORTED_FILE'));
		await waitFor(() => expect(document.querySelector('[data-plex-player]')?.getAttribute('data-plex-player')).toBe('convert'));
		await waitFor(() => expect(document.querySelector('[data-plex-engine]')?.getAttribute('data-plex-engine')).toBe('html'));
		await waitFor(() => expect(document.querySelector('video source')?.getAttribute('src')).toMatch(/start\.m3u8/));
		const decision = fake.requests().find((r: {path: string}) => r.path === '/video/:/transcode/universal/decision');
		expect(decision.query.offset).toBe('4323.000');
	} finally {
		delete (window as {tizen?: unknown}).tizen;
		delete (window as {webapis?: unknown}).webapis;
	}
});

test('the player holds the focus: inside it once the film plays, Up to its top bar, Down back to the video, never the rail', async () => {
	await signInAndOpenServer();
	fireEvent.click(screen.getByText('Series'));
	fireEvent.click(await screen.findByText('A Made Up Show'));
	fireEvent.click(await screen.findByText('Season 1'));
	fireEvent.click(await screen.findByText('Made Up Episode 1'));
	fireEvent.click(await screen.findByText('Play'));
	await waitFor(() => expect(document.querySelector('video source')?.getAttribute('src')).toMatch(/\/library\/parts\/4020\//));
	const layer = document.querySelector('[data-plex-player]')!;
	await waitFor(() => expect(layer.contains(document.activeElement)).toBe(true));
	const top = () => document.querySelector('[data-spotlight-id="plex-player-top"]')!;
	expect(top().contains(document.activeElement)).toBe(false);
	arrow('ArrowUp');
	await waitFor(() => expect(top().contains(document.activeElement)).toBe(true));
	arrow('ArrowDown');
	await waitFor(() => expect(layer.contains(document.activeElement) && !top().contains(document.activeElement)).toBe(true));
	back();
	await screen.findByText('Play');
});

test('a server restarted since the screens opened: the film reads a transient token of its own, a poster refused reads a new one', async () => {
	await signInAndOpenServer();
	const fresh = fake.restart();
	// A poster of On Deck refused (the old token): the screens get the new token and the picture is asked again
	const picture = document.querySelector('[data-plex-key^="deck:"] img') as HTMLImageElement;
	expect(picture.getAttribute('src')).toContain(`X-Plex-Token=${fakePlex.TRANSIENT_TOKEN}`);
	fireEvent.error(picture);
	await waitFor(() => expect((document.querySelector('[data-plex-key^="deck:"] img') as HTMLImageElement | null)?.getAttribute('src')).toContain(`X-Plex-Token=${fresh}`));
	const second = fake.restart();
	fireEvent.click(screen.getByText('Series'));
	fireEvent.click(await screen.findByText('A Made Up Show'));
	fireEvent.click(await screen.findByText('Season 1'));
	fireEvent.click(await screen.findByText('Made Up Episode 1'));
	fireEvent.click(await screen.findByText('Play'));
	await waitFor(() => expect(document.querySelector('video source')?.getAttribute('src')).toMatch(/\/library\/parts\/4020\//));
	expect(document.querySelector('video source')?.getAttribute('src')).toContain(`X-Plex-Token=${second}`);
});

test('a photo folder: the focus on its photos tile, and back on it after the photos', async () => {
	await signInAndOpenServer();
	fireEvent.click(document.querySelector('[data-plex-key="section:2"] .spottable') as HTMLElement);
	await screen.findByText('Made Up Album');
	await waitFor(() => expect(focusedKey()).toBe('photos'));
	fireEvent.click(document.querySelector('[data-plex-key="photos"] .spottable') as HTMLElement);
	await waitFor(() => expect(screen.queryByText('Made Up Album')).toBeNull());
	back();
	await screen.findByText('Made Up Album');
	await waitFor(() => expect(focusedKey()).toBe('photos'));
});
