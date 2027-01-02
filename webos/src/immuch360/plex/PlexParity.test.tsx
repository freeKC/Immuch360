// Immuch360: the rows of the Plex parity table built in release Tizen 0.5.0, against the fake Plex of
// test/fakes/fake-plex.cjs (hand written answers, made up values): the servers of the home network, Look up, Test with
// the server's card and its address outside home, the name, the library it opens on, Edit with the discard question;
// Films across the servers; the server's search; a page of the library that fails; OK held on a poster; the film
// page's backdrop, cast, size, Show the folders and Wikipedia; an item and a folder found again after a rescan; the
// videos of a folder played with Next; Dolby Vision 5, the slow link's offers and a picture subtitle drawn by the
// server; the conversion setting off.
import React from 'react';
import {act, fireEvent, render, screen, waitFor} from '@testing-library/react';
import PlexPanel from './PlexPanel';
import {allConnections, plexServers, setPlexFetch} from './servers';
import {forgetBreaker} from './breaker';
import {forgetLoaded} from './ui';
import {setPlexSetting} from './settings';
import {CACHE_KEY, resetWikipedia, setWikipediaFetch, type WikiFetch} from './wikipedia';
import {sourceStore} from '../sources/store';

// eslint-disable-next-line @typescript-eslint/no-require-imports
const fakePlex = require('../../../test/fakes/fake-plex.cjs');

// The TV keyboard's field as a plain input (Sandstone's popup input does not run in jsdom)
jest.mock('@enact/sandstone/Input', () => ({
	__esModule: true,
	default: ({value, onChange, placeholder, type}: {value?: string; onChange?: (e: {value: string}) => void; placeholder?: string; type?: string}) => (
		<input value={value ?? ''} placeholder={placeholder} type={type} onChange={(e) => onChange?.({value: e.target.value})} />
	),
}));

const BASE = 'https://plex.test:32400';
const HASH = '0123456789abcdef0123456789abcdef';
const back = () => fireEvent.keyDown(window, {keyCode: 10009});

let fake: ReturnType<typeof fakePlex.createFakePlex>;

beforeEach(() => {
	localStorage.clear();
	for (const s of sourceStore().list()) sourceStore().remove(s.id);
	forgetLoaded();
	forgetBreaker();
	resetWikipedia();
	fake = fakePlex.createFakePlex({films: 30, linkAfter: 1, lanAddress: '192.168.1.20'});
	setPlexFetch(fake.asFetch());
	setWikipediaFetch(fake.asFetch() as unknown as WikiFetch);
	(window as {__immuch360PlexTv?: unknown}).__immuch360PlexTv = {plexTv: BASE, clients: BASE};
	(window as {__immuch360Wikimedia?: unknown}).__immuch360Wikimedia = BASE;
	jest.spyOn(HTMLMediaElement.prototype, 'play').mockImplementation(() => Promise.resolve());
	jest.spyOn(HTMLMediaElement.prototype, 'pause').mockImplementation(() => {});
	jest.spyOn(HTMLMediaElement.prototype, 'load').mockImplementation(() => {});
	jest.spyOn(HTMLMediaElement.prototype, 'canPlayType').mockImplementation((type: string) => (/avc1|mp4a/.test(type) ? 'probably' : ''));
});

afterEach(() => {
	setPlexFetch(null);
	setWikipediaFetch(null);
	delete (window as {__immuch360PlexTv?: unknown}).__immuch360PlexTv;
	delete (window as {__immuch360Wikimedia?: unknown}).__immuch360Wikimedia;
	delete (window as {webapis?: unknown}).webapis;
	localStorage.removeItem('immich_accounts');
	forgetBreaker();
	jest.restoreAllMocks();
});

const paths = () => fake.requests().map((r: {path: string}) => r.path);
const requestsTo = (path: string) => fake.requests().filter((r: {path: string}) => r.path === path);
const input = (placeholder: string) => screen.getByPlaceholderText(placeholder) as HTMLInputElement;
const type = (field: HTMLInputElement, value: string) => fireEvent.change(field, {target: {value}});
const key = (selector: string) => document.querySelector(`[data-plex-key="${selector}"]`);
const spottable = (selector: string) => {
	const marked = key(selector);
	return (marked?.classList.contains('spottable') ? marked : marked?.querySelector('.spottable, button')) as HTMLElement;
};

async function signInAndOpenServer() {
	render(<PlexPanel contentWidth={1920} />);
	fireEvent.click(screen.getByText('Sign in with Plex'));
	await screen.findByText(fakePlex.PIN_CODE);
	await screen.findByText('Libraries', undefined, {timeout: 6000});
}

test('the servers of the home network (around the Immich server at home): found without a token, the address filled, Look up shows its card', async () => {
	// The Immich server of the TV's account at home: its /24 is asked (the TV's own address is not read: no network.public)
	localStorage.setItem('immich_accounts', JSON.stringify({version: 2, accounts: [{id: 'a1', baseUrl: 'http://192.168.1.10:2283', method: 'API_KEY', apiKey: 'k', addedAt: 1}], defaultAccountId: 'a1', lastActiveAccountId: 'a1'}));
	render(<PlexPanel contentWidth={1920} />);
	fireEvent.click(screen.getByText('Add a Plex server'));
	await screen.findByText('Found on the network');
	const found = await screen.findByText('192.168.1.20:32400, Plex 1.42.1.10060-4e8b05daf, id 00000000', undefined, {timeout: 6000});
	// 253 addresses asked, none with a token; the TV's own left out
	const lan = fake.requests().filter((r: {scheme: string}) => r.scheme === 'http');
	expect(lan.length).toBeGreaterThan(250);
	expect(lan.some((r: {carriedToken?: boolean}) => r.carriedToken)).toBe(false);
	fireEvent.click(found);
	expect(input('https://1-2-3-4.….plex.direct:32400').value).toBe('192.168.1.20:32400');
	fireEvent.click(screen.getByText('Look up'));
	await screen.findByText(new RegExp(`id ${fakePlex.MACHINE_ID}`));
});

test('a server by its address and token: tested (its card, libraries, its address outside home), named, a library to open on, saved; Edit, Back asks first', async () => {
	render(<PlexPanel contentWidth={1920} />);
	fireEvent.click(screen.getByText('Add a Plex server'));
	// No home network to ask (no Network API, no Immich server at home): no scan field, rather than "No Plex server found"
	await screen.findByText('Look up');
	expect(screen.queryByText('Found on the network')).toBeNull();
	expect(screen.queryByText('No Plex server found on this network.')).toBeNull();
	type(input('https://1-2-3-4.….plex.direct:32400'), `https://192-168-1-20.${HASH}.plex.direct:32400`);
	// A token that ends: the day it ends is said; shown in clear on Show password
	const ends = `${btoa('{"alg":"HS256"}')}.${btoa('{"exp":4102444800}')}.c2ln`.replace(/[=]/g, '');
	const token = document.querySelector('input[type="password"]') as HTMLInputElement;
	type(token, ends);
	expect(screen.getByText(/This token ends on .* type a new one then\./)).toBeTruthy();
	fireEvent.click(screen.getByText('Show password'));
	expect((document.querySelector('[data-plex-key="token"] input') as HTMLInputElement).type).toBe('text');
	type(document.querySelector('[data-plex-key="token"] input') as HTMLInputElement, fakePlex.SERVER_TOKEN);
	expect(screen.getByText(/PlexOnlineToken value/)).toBeTruthy();
	fireEvent.click(screen.getByText('Connect'));
	await screen.findByText('Connected: 3 libraries');
	expect(screen.getByText(new RegExp(`Test Plex, Plex 1\\.42\\.1\\.10060-4e8b05daf, id ${fakePlex.MACHINE_ID}`))).toBeTruthy();
	expect(screen.getByText(`The server says it is reachable at ${fakePlex.PUBLIC_ADDRESS}:32400.`)).toBeTruthy();
	expect(paths()).toEqual(expect.arrayContaining(['/myplex/account', '/:/prefs']));
	// A name of its own, and the library it opens on
	type(input('Test Plex'), 'Home films');
	fireEvent.click(screen.getByText('Series'));
	fireEvent.click(screen.getByText('Save'));
	// Opened on its library, its page behind it
	await screen.findByText('A Made Up Show');
	const [saved] = plexServers();
	expect(saved!.name).toBe('Home films');
	expect(saved!.startSection).toBe('3');
	expect(saved!.learned?.host).toBe(fakePlex.PUBLIC_ADDRESS);
	expect(allConnections(saved!).map((c) => c.uri)).toContain(`https://203-0-113-7.${HASH}.plex.direct:32400`);
	back();
	await screen.findByText('Libraries');
	// Edit: a name outside home is refused (a page cannot resolve it), an IPv4 and its port are kept
	fireEvent.click(screen.getByText('Edit'));
	await screen.findByText('Edit the Plex server');
	type(input('203.0.113.7'), 'home.example.net');
	expect(screen.getByText(/cannot look up a name/)).toBeTruthy();
	type(input('203.0.113.7'), '198.51.100.9');
	type(input('32400'), '32401');
	// Back with changes asks first; Keep editing stays
	back();
	await screen.findByText('Discard the changes?');
	fireEvent.click(screen.getByText('Keep editing'));
	expect(screen.queryByText('Discard the changes?')).toBeNull();
	fireEvent.click(screen.getByText('Save'));
	await screen.findByText('Libraries');
	expect(plexServers()[0]!.outside).toEqual({host: '198.51.100.9', port: 32401});
	expect(allConnections(plexServers()[0]!).map((c) => c.uri)).toContain(`https://198-51-100-9.${HASH}.plex.direct:32401`);
});

test('a start library chosen in Edit does not open at once when Edit goes back to the server page', async () => {
	await signInAndOpenServer();
	fireEvent.click(screen.getByText('Edit'));
	await screen.findByText('Edit the Plex server');
	fireEvent.click(screen.getByText('Connect'));
	await screen.findByText('Connected: 3 libraries');
	fireEvent.click(screen.getByText('Series'));
	fireEvent.click(screen.getByText('Save'));
	await screen.findByText('Libraries');
	await new Promise((resolve) => setTimeout(resolve, 300));
	expect(plexServers()[0]!.startSection).toBe('3');
	expect(document.querySelector('[data-plex-screen="plex-grid"]')).toBeNull();
	expect(document.querySelector('[data-plex-screen="plex-server"]')).not.toBeNull();
});

test('Films: the only film library of the servers opens at once; the server search adds what it finds; a page that fails says so', async () => {
	await signInAndOpenServer();
	back();
	await screen.findByText('Test Plex');
	fireEvent.click(screen.getByText('Films'));
	await screen.findByText('Made Up Film 0001');
	expect(screen.getByText('Movies')).toBeTruthy();
	// "secret" is in no title: the server's own search finds film 0007 by its original title
	type(input('Search a title'), 'secret');
	await waitFor(() => expect(paths()).toContain('/hubs/search'));
	await screen.findByText('Made Up Film 0007');
	expect(screen.queryByText('Made Up Film 0001')).toBeNull();
	expect(requestsTo('/hubs/search')[0].query.sectionId).toBe('1');
	back();
	await screen.findByText('Made Up Film 0001');
	// 1500 films, the second page failing: the first 1000 stay, with the bar and Retry
	fake.state.films = fakePlex.madeUpFilms(1500);
	fake.state.failPageAt = 1000;
	fireEvent.click(screen.getByLabelText('Refresh'));
	await screen.findByText(/Some films could not be loaded\./);
	expect(screen.getByText('1,000 films')).toBeTruthy();
	fake.state.failPageAt = null;
	fireEvent.click(screen.getAllByText('Retry')[0]!);
	await screen.findByText('1,500 films');
	// 5 s, the usual limit, is what it takes on a loaded machine
}, 20000);

test('OK held on a poster opens its menu, the release does not open the page; Play there plays the film', async () => {
	await signInAndOpenServer();
	fireEvent.click(screen.getByText('Movies'));
	const poster = (await screen.findByText('Made Up Film 0001')).closest('.spottable') as HTMLElement;
	act(() => poster.focus());
	fireEvent.keyDown(poster, {keyCode: 13, key: 'Enter'});
	await new Promise((resolve) => setTimeout(resolve, 750));
	await waitFor(() => expect(document.querySelector('[data-plex-held]')).toBeTruthy());
	expect(document.querySelector('[data-plex-held]')!.textContent).toContain('Made Up Film 0001 (1996)');
	fireEvent.keyUp(poster, {keyCode: 13, key: 'Enter'});
	await new Promise((resolve) => setTimeout(resolve, 100));
	expect(document.querySelector('[data-plex-screen="plex-item"]')).toBeNull();
	// Back closes the menu only
	back();
	await waitFor(() => expect(document.querySelector('[data-plex-held]')).toBeNull());
	expect(document.querySelector('[data-plex-screen="plex-grid"]')).toBeTruthy();
	// A short press: its release opens the page (the release of a held OK above was the same click, left out)
	act(() => poster.focus());
	fireEvent.keyDown(poster, {keyCode: 13, key: 'Enter'});
	fireEvent.keyUp(poster, {keyCode: 13, key: 'Enter'});
	await waitFor(() => expect(document.querySelector('[data-plex-screen="plex-item"]')).toBeTruthy());
	back();
	const again = (await screen.findByText('Made Up Film 0001')).closest('.spottable') as HTMLElement;
	act(() => again.focus());
	fireEvent.keyDown(again, {keyCode: 13, key: 'Enter'});
	await new Promise((resolve) => setTimeout(resolve, 750));
	fireEvent.keyUp(again, {keyCode: 13, key: 'Enter'});
	fireEvent.click(spottable('held-play'));
	await waitFor(() => expect(document.querySelector('[data-plex-player]')).toBeTruthy());
});

test('the film page: backdrop, cast with initials, size of the file, Show the folders, and Wikipedia behind its switch', async () => {
	await signInAndOpenServer();
	fireEvent.click(screen.getAllByText('A Made Up Film')[0]!);
	await screen.findByText('Resume at 1:12:03');
	expect(document.querySelector('[data-plex-backdrop]')?.getAttribute('style')).toMatch(/art%2F1700000000|art\/1700000000/);
	expect(document.querySelector('[data-plex-cast]')).toBeTruthy();
	expect(document.querySelector('[data-plex-technical]')!.textContent).toBe('1080p H264 MKV, 8.2 GB');
	// The lead of the English article, found by the film's IMDb number only
	await screen.findByText('From Wikipedia');
	expect(screen.getByText(/A Made Up Film is a film made up for the tests\./)).toBeTruthy();
	expect(screen.getByText('From the Wikipedia article "A Made Up Film", CC BY-SA 4.0')).toBeTruthy();
	const search = requestsTo('/www.wikidata.org/w/api.php')[0];
	expect(search.query.srsearch).toBe('haswbstatement:P345=tt0000401');
	expect(search.token).toBeNull();
	fireEvent.click(screen.getByText('Read on Wikipedia'));
	await screen.findByText('https://en.wikipedia.org/wiki/A_Made_Up_Film');
	expect(localStorage.getItem(CACHE_KEY)).toContain('A Made Up Film');
	// Show the folders: the folder view of its library
	fireEvent.click(screen.getByText('Show the folders'));
	await screen.findByText('Holidays');
	back();
	await screen.findByText('Resume at 1:12:03');
	back();
	back();
	await screen.findByText('Test Plex');
	// Off: no lead, the kept ones deleted, nothing asked of Wikimedia
	fireEvent.click(screen.getByText('Film details from Wikipedia'));
	expect(localStorage.getItem(CACHE_KEY)).toBeNull();
	const asked = requestsTo('/www.wikidata.org/w/api.php').length;
	fireEvent.click(screen.getByText('Test Plex'));
	fireEvent.click((await screen.findAllByText('A Made Up Film'))[0]!);
	await screen.findByText('Resume at 1:12:03');
	await new Promise((resolve) => setTimeout(resolve, 300));
	expect(screen.queryByText('From Wikipedia')).toBeNull();
	expect(requestsTo('/www.wikidata.org/w/api.php').length).toBe(asked);
});

test('after a rescan: a film and a folder the server no longer knows are found again by their title and name', async () => {
	await signInAndOpenServer();
	fireEvent.click(screen.getByText('Movies'));
	const poster = await screen.findByText('Made Up Film 0001');
	fake.rescan();
	fireEvent.click(poster);
	await screen.findByText('Play');
	expect(paths()).toEqual(expect.arrayContaining(['/library/metadata/10001', '/library/metadata/60001']));
	expect(screen.getByText('Made Up Film 0001')).toBeTruthy();
	back();
	await screen.findByText('Made Up Film 0001');
	fireEvent.click(screen.getByText('Show the folders'));
	const holidays = await screen.findByText('Holidays');
	fake.state.folderRescan = true;
	fireEvent.click(holidays);
	await screen.findByText('Test Pattern');
	expect(fake.requests().some((r: {path: string; query: {parent?: string}}) => r.query.parent === '901')).toBe(true);
});

test('the videos of a folder play at once, with Next and Previous', async () => {
	await signInAndOpenServer();
	fireEvent.click(screen.getByText('Movies'));
	await screen.findByText('Made Up Film 0001');
	fireEvent.click(screen.getByText('Show the folders'));
	fireEvent.click(await screen.findByText('Holidays'));
	fireEvent.click(await screen.findByText('Test Pattern'));
	await waitFor(() => expect(document.querySelector('[data-plex-player]')).toBeTruthy());
	await waitFor(() => expect(document.querySelector('video source')?.getAttribute('src')).toMatch(/\/library\/parts\/4020\//));
	expect(key('previous')).toBeNull();
	fireEvent.click(spottable('next'));
	await waitFor(() => expect(document.querySelector('[data-plex-player]')?.textContent).toContain('Two Parts'));
	expect(key('previous')).toBeTruthy();
	expect(key('next')).toBeNull();
	expect(paths()).toContain('/library/metadata/202');
});

/** The film playing as the page sees it: not paused, past its start (jsdom's element never plays) */
function playing(at = 5) {
	const video = document.querySelector('video[data-immuch360-video]') as HTMLVideoElement;
	Object.defineProperty(video, 'paused', {configurable: true, get: () => false});
	Object.defineProperty(video, 'currentTime', {
		configurable: true,
		get: () => at,
		set() {
			// the jump of the player: the time stays
		},
	});
	return video;
}

test('Dolby Vision 5 played as it is says so and offers the conversion; a slow link offers a lighter version or a conversion at 70 %', async () => {
	await signInAndOpenServer();
	fireEvent.click(screen.getByText('A Made Up Extra Film'));
	await screen.findByText('Play');
	fireEvent.click(screen.getByText('Play'));
	await waitFor(() => expect(document.querySelector('video source')?.getAttribute('src')).toMatch(/\/library\/parts\/4020\//));
	await screen.findByText('Dolby Vision profile 5: colours may be wrong on this device');
	expect(screen.getByText('Let the server convert it')).toBeTruthy();
	// The film plays, then stalls: the link is measured on the file and is slower than the 900 Gbit/s it says it needs
	const video = playing();
	await new Promise((resolve) => setTimeout(resolve, 1300));
	act(() => {
		video.dispatchEvent(new Event('waiting'));
	});
	await screen.findByText(/The server sends this video at .*, it needs 900,000 Mbit\/s: it will pause now and then/);
	const probe = fake.requests().find((r: {path: string; range: string | null}) => r.path.indexOf('/library/parts/4020') === 0 && r.range && r.range !== 'bytes=0-65535');
	expect(probe.range).toMatch(/^bytes=0-2097151$/);
	expect(screen.getByText('Play the 1080p H264 MP4 version')).toBeTruthy();
	const convert = screen.getByText(/^Let the server convert it to /);
	fireEvent.click(convert);
	await waitFor(() => expect(document.querySelector('[data-plex-player]')?.getAttribute('data-plex-player')).toBe('convert'));
	await waitFor(() => expect(paths()).toContain('/video/:/transcode/universal/decision'));
	const decision = requestsTo('/video/:/transcode/universal/decision')[0];
	expect(Number(decision.query.maxVideoBitrate)).toBeLessThanOrEqual(20000);
	expect(Number(decision.query.maxVideoBitrate)).toBeGreaterThanOrEqual(1500);
});

test('a picture subtitle inside the file is drawn into the picture by the server', async () => {
	await signInAndOpenServer();
	fireEvent.click(screen.getByText('A Made Up Extra Film'));
	fireEvent.click(await screen.findByText('Play'));
	await waitFor(() => expect(document.querySelector('video source')?.getAttribute('src')).toMatch(/\/library\/parts\/4020\//));
	act(() => {
		document.querySelector('video[data-immuch360-video]')!.dispatchEvent(new Event('loadedmetadata'));
	});
	fireEvent.click(await screen.findByText('No subtitles'));
	fireEvent.click(await screen.findByText('Deutsch (PGS)'));
	await waitFor(() => expect(document.querySelector('[data-plex-player]')?.getAttribute('data-plex-player')).toBe('convert'));
	await waitFor(() => expect(paths()).toContain('/video/:/transcode/universal/decision'));
	const put = fake.requests().find((r: {method: string; path: string}) => r.method === 'PUT' && r.path === '/library/parts/4030');
	expect(put.query.subtitleStreamID).toBe('40306');
	expect(requestsTo('/video/:/transcode/universal/decision')[0].query.subtitles).toBe('burn');
});

test('the conversion setting off: the film the TV cannot play is tried as it is, its silent audio said, the server never asked to convert', async () => {
	setPlexSetting('conversion', false);
	await signInAndOpenServer();
	fireEvent.click(screen.getAllByText('A Made Up Film')[0]!);
	await screen.findByText('Resume at 1:12:03');
	expect(screen.queryByText(/converted by the Plex server/)).toBeNull();
	fireEvent.click(screen.getByText('Play from the start'));
	await waitFor(() => expect(document.querySelector('[data-plex-player]')?.getAttribute('data-plex-player')).toBe('direct'));
	await screen.findByText('This film has no sound this device can play');
	expect(paths()).not.toContain('/video/:/transcode/universal/decision');
});
