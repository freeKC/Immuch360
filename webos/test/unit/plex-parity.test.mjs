// The pure parts of the Plex parity rows of the Samsung TV app 0.5.0 (src/immuch360/plex/): the race of the addresses
// at home and outside home (B4), what the server tells of its address outside home (A20, A21, A24), the scan of the
// home network (A1, A2), Wikipedia (E9), the library read with a failed page and the server's search (D4, D7), the
// conversion setting, Dolby Vision 5, the slow link, a picture subtitle drawn by the server (F4, F7, F8, F10, F13), and
// the settings kept. Against the fake Plex of test/fakes/fake-plex.cjs (made up values) or hand made answers.
import {describe, test, beforeEach} from 'node:test';
import assert from 'node:assert/strict';
import {PlexError, PlexServerClient} from '../../src/immuch360/plex/client.ts';
import {
	OUTSIDE_HEAD_START_MS,
	connectServer,
	isPrivateIpv4,
	isPublicIpv4,
	outsideAddressProblem,
	outsideConnection,
	parseAccountAddress,
	parsePrefsAddress,
	publicAddressOf,
} from '../../src/immuch360/plex/connect.ts';
import {addressesAround, privateHostOf, scanAddresses} from '../../src/immuch360/plex/discovery.ts';
import {filterFilms, loadLibraryItems, searchLibrary, NO_FILTERS} from '../../src/immuch360/plex/films.ts';
import {parseDetails, parseHubResults, parseSections} from '../../src/immuch360/plex/parse.ts';
import {conversionKbpsFor, conversionQuery, isDolbyVision5, lighterVersion, neededBps, planPlayback, tvDecoders} from '../../src/immuch360/plex/playback.ts';
import {allConnections, hashOf, learnOutsideAddress} from '../../src/immuch360/plex/servers.ts';
import {pictureSubtitleChoices, subtitleChoices} from '../../src/immuch360/plex/tracks.ts';
import {articleUrl, cacheKeyOf, clearWikipediaCache, filmSummary, resetWikipedia, setWikipediaFetch, siteIdOf, wikipediaChain, CACHE_KEY} from '../../src/immuch360/plex/wikipedia.ts';
import {plexSettings, setPlexSetting} from '../../src/immuch360/plex/settings.ts';
import {MACHINE_ID, PUBLIC_ADDRESS, SERVER_TOKEN, createFakePlex} from '../fakes/fake-plex.cjs';

const identity = {clientId: '0123456789abcdef0123456789abcdef', version: '0.5.0', device: 'Samsung TV', platform: 'Chrome'};
const BASE = 'https://plex.test:32400';
const HASH = '0123456789abcdef0123456789abcdef';

// localStorage of a page, for the settings and the Wikipedia leads kept
const storage = new Map();
Object.defineProperty(globalThis, 'localStorage', {
	configurable: true,
	value: {getItem: (k) => (storage.has(k) ? storage.get(k) : null), setItem: (k, v) => storage.set(k, String(v)), removeItem: (k) => storage.delete(k), clear: () => storage.clear()},
});

const serverClient = (fake) => new PlexServerClient({base: BASE, token: SERVER_TOKEN}, fake.asFetch(), identity);
const identityAnswer = (machineIdentifier) => JSON.stringify({MediaContainer: {machineIdentifier, version: '1.42.1'}});
const answer = (status, body = '') => ({status, headers: {get: (name) => (name.toLowerCase() === 'content-length' ? String(body.length) : null)}, text: async () => body});

/** A fetch whose addresses answer after their delay (null: no answer until aborted), recording when each was asked */
function timedFetch(delays) {
	const asked = [];
	const started = Date.now();
	const fetchFn = (url, init) =>
		new Promise((resolve, reject) => {
			const host = new URL(url).host;
			asked.push({host, at: Date.now() - started});
			const delay = delays[host];
			const onAbort = () => reject(Object.assign(new Error('aborted'), {name: 'AbortError'}));
			init.signal?.addEventListener('abort', onAbort);
			if (delay === null) return;
			setTimeout(() => {
				init.signal?.removeEventListener('abort', onAbort);
				resolve(answer(200, identityAnswer(MACHINE_ID)));
			}, delay);
		});
	return {fetchFn, asked};
}

describe('the addresses at home and outside home (row B4)', () => {
	const home = {uri: 'https://home.test:32400', local: true, relay: false};
	const outside = {uri: 'https://outside.test:32400', local: false, relay: false};
	const relay = {uri: 'https://relay.test:8443', local: false, relay: true};

	test('outside home starts 400 ms after home, and wins when home does not answer', async () => {
		const {fetchFn, asked} = timedFetch({'home.test:32400': null, 'outside.test:32400': 10, 'relay.test:8443': 10});
		const started = Date.now();
		const connected = await connectServer([home, outside, relay], {fetch: fetchFn, identity, machineId: MACHINE_ID, token: SERVER_TOKEN, localTimeoutMs: 5000});
		assert.equal(connected.connection.uri, outside.uri);
		assert.ok(Date.now() - started < 2000, 'not after the 5 s of the address at home');
		const outsideAsked = asked.find((a) => a.host === 'outside.test:32400');
		assert.ok(outsideAsked.at >= OUTSIDE_HEAD_START_MS - 20, `outside asked at ${outsideAsked.at} ms`);
		assert.equal(asked.some((a) => a.host === 'relay.test:8443'), false, 'the relay after the address outside home only');
	});

	test('home wins when it answers within the head start; outside starts at once when home failed', async () => {
		const quick = timedFetch({'home.test:32400': 50, 'outside.test:32400': 10});
		const first = await connectServer([home, outside], {fetch: quick.fetchFn, identity, machineId: MACHINE_ID, token: SERVER_TOKEN});
		assert.equal(first.connection.uri, home.uri);
		assert.equal(quick.asked.some((a) => a.host === 'outside.test:32400'), false);
		const failing = async (url) => {
			if (url.indexOf('home.test') >= 0) throw new TypeError('Failed to fetch');
			return answer(200, identityAnswer(MACHINE_ID));
		};
		const started = Date.now();
		const second = await connectServer([home, outside], {fetch: failing, identity, machineId: MACHINE_ID, token: SERVER_TOKEN});
		assert.equal(second.connection.uri, outside.uri);
		assert.ok(Date.now() - started < OUTSIDE_HEAD_START_MS, 'no wait once home failed');
	});

	test('another server everywhere: other_server; nothing answers: unreachable', async () => {
		const other = async () => answer(200, identityAnswer('ffff'));
		await assert.rejects(connectServer([home, outside], {fetch: other, identity, machineId: MACHINE_ID, token: null}), (e) => e instanceof PlexError && e.code === 'other_server');
		const none = async () => {
			throw new TypeError('Failed to fetch');
		};
		await assert.rejects(connectServer([home, outside], {fetch: none, identity, machineId: MACHINE_ID, token: null}), (e) => e.code === 'unreachable');
	});
});

describe('the address outside home a server tells (rows A20, A21, A24)', () => {
	test('public and private IPv4', () => {
		for (const a of ['203.0.113.7', '8.8.8.8', '100.63.0.1']) assert.equal(isPublicIpv4(a), true, a);
		for (const a of ['10.0.0.1', '172.16.0.1', '192.168.1.2', '127.0.0.1', '100.64.0.1', '169.254.1.1', '224.0.0.1', '0.1.2.3', 'example.com']) assert.equal(isPublicIpv4(a), false, a);
		assert.equal(isPrivateIpv4('192.168.1.2'), true);
		assert.equal(isPrivateIpv4('203.0.113.7'), false);
	});

	test('/myplex/account and /:/prefs read as the Flutter app reads them', () => {
		const account = parseAccountAddress({MyPlex: {publicAddress: '203.0.113.7', publicPort: '32400', mappingState: 'mapped', authToken: 'x'}});
		assert.deepEqual(account, {publicAddress: '203.0.113.7', publicPort: 32400, mappingState: 'mapped'});
		assert.deepEqual(parseAccountAddress({MediaContainer: {publicAddress: '203.0.113.8'}}).publicAddress, '203.0.113.8');
		assert.equal(parseAccountAddress({}), null);
		const prefs = parsePrefsAddress({MediaContainer: {Setting: [{id: 'ManualPortMappingMode', value: true}, {id: 'ManualPortMappingPort', value: 40000}, {id: 'customConnections', value: `https://1-2-3-4.${'f'.repeat(32)}.plex.direct:1, https://198-51-100-9.${HASH}.plex.direct:32401`}]}}, HASH);
		assert.deepEqual(prefs, {manualPort: 40000, customHost: '198.51.100.9', customPort: 32401});
		assert.deepEqual(publicAddressOf({publicAddress: '203.0.113.7', publicPort: null, mappingState: 'failed'}, prefs), {host: '203.0.113.7', port: 40000, mapping: 'failed'});
		assert.deepEqual(publicAddressOf({publicAddress: '192.168.1.2', publicPort: 32400, mappingState: null}, prefs), {host: '198.51.100.9', port: 32401, mapping: null});
		assert.equal(publicAddressOf(null, null), null);
	});

	test('its connection through the plex.direct name; a typed name is refused (a page cannot resolve it)', () => {
		assert.deepEqual(outsideConnection('203.0.113.7', 32400, HASH), {uri: `https://203-0-113-7.${HASH}.plex.direct:32400`, local: false, relay: false});
		assert.equal(outsideConnection('203.0.113.7', 32400, null), null);
		assert.equal(outsideAddressProblem('home.example.net', ''), 'name');
		assert.equal(outsideAddressProblem('203.0.113.7', '70000'), 'port');
		assert.equal(outsideAddressProblem('203.0.113.7', '32401'), null);
		assert.equal(outsideAddressProblem('', ''), null);
	});

	test('learned from the server with its token, and added after the connections of the source', async () => {
		const fake = createFakePlex({films: 3});
		const learned = await learnOutsideAddress(serverClient(fake), HASH, 1234);
		assert.deepEqual(learned, {host: PUBLIC_ADDRESS, port: 32400, mapping: 'mapped', at: 1234});
		assert.ok(fake.requests().filter((r) => r.path === '/myplex/account' || r.path === '/:/prefs').every((r) => r.token === 'server'));
		assert.equal(await learnOutsideAddress(serverClient(createFakePlex({films: 3, publicAddress: null})), HASH), null);
		const source = {id: 's', kind: 'plex', name: 'P', connections: [{uri: `https://192-168-1-20.${HASH}.plex.direct:32400`, local: true, relay: false}], learned, outside: {host: '198.51.100.9', port: 32401}};
		assert.equal(hashOf(source), HASH);
		assert.deepEqual(
			allConnections(source).map((c) => c.uri),
			[`https://192-168-1-20.${HASH}.plex.direct:32400`, `https://198-51-100-9.${HASH}.plex.direct:32401`, `https://203-0-113-7.${HASH}.plex.direct:32400`]
		);
	});
});

describe('the Plex servers of the home network (rows A1, A2)', () => {
	test('the 253 other addresses of the /24 of a private address; none for another', () => {
		const around = addressesAround('192.168.1.10');
		assert.equal(around.length, 253);
		assert.equal(around.indexOf('192.168.1.10'), -1);
		assert.equal(around[0], '192.168.1.1');
		assert.deepEqual(addressesAround('203.0.113.7'), []);
		assert.deepEqual(addressesAround(null), []);
		assert.equal(privateHostOf('http://192.168.1.5:2283'), '192.168.1.5');
		assert.equal(privateHostOf('https://photos.example.net'), null);
	});

	test('each address asked /identity over http without a token; the servers that answered, once each', async () => {
		const asked = [];
		const fetchFn = async (url, init) => {
			asked.push({url, token: init.headers['X-Plex-Token'] ?? null});
			if (/^http:\/\/192\.168\.1\.(20|21):32400\/identity$/.test(url)) return answer(200, identityAnswer(MACHINE_ID));
			if (url.indexOf('192.168.1.30') >= 0) return answer(200, '<html>not plex</html>');
			throw new TypeError('Failed to fetch');
		};
		const found = await scanAddresses(addressesAround('192.168.1.10'), {fetch: fetchFn, identity, port: 32400});
		assert.equal(asked.length, 253);
		assert.ok(asked.every((a) => a.token === null && a.url.indexOf('http://') === 0));
		assert.deepEqual(found, [{address: '192.168.1.20', port: 32400, machineId: MACHINE_ID, version: '1.42.1'}]);
	});
});

describe('Wikipedia on the film page (row E9)', () => {
	beforeEach(() => {
		storage.clear();
		resetWikipedia();
	});

	test('the chain of wikis: the app language and those it borrows, the library language, English', () => {
		const wikis = (tag, library) => wikipediaChain(tag, library).map((l) => (l.variant ? `${l.wiki}:${l.variant}` : l.wiki));
		assert.deepEqual(wikis('fr', 'en-US'), ['fr', 'en']);
		assert.deepEqual(wikis('gsw', 'fr'), ['als', 'de', 'fr', 'en']);
		assert.deepEqual(wikis('zh_Hant', null), ['zh:zh-hant', 'en']);
		assert.deepEqual(wikis('sr_Latn', 'xn'), ['sr:sr-el', 'en']);
		assert.deepEqual(wikis('nb_NO', null), ['no', 'en']);
		assert.equal(siteIdOf({wiki: 'zh-yue', variant: null}), 'zh_yuewiki');
		assert.equal(articleUrl({wiki: 'fr', variant: null}, 'Un film inventé'), 'https://fr.wikipedia.org/wiki/Un_film_invent%C3%A9');
		assert.equal(cacheKeyOf({imdb: 'tt0000401', tmdb: 'bad'}, wikipediaChain('fr')), 'imdb=tt0000401;tmdb=;fr,en');
	});

	test('the lead of the French article, by the IMDb number only; kept 30 days; deleted when the switch goes off', async () => {
		const fake = createFakePlex({films: 3});
		globalThis.window = {__immuch360Wikimedia: BASE};
		try {
			setWikipediaFetch(fake.asFetch());
			const chain = wikipediaChain('fr');
			const found = await filmSummary({imdb: 'tt0000401', tmdb: '401'}, chain, '0.5.0', () => 1000);
			assert.equal(found.wiki, 'fr');
			assert.equal(found.title, 'Un film inventé');
			assert.equal(found.extract, 'Un film inventé est un film inventé pour les tests.');
			assert.equal(found.url, 'https://fr.wikipedia.org/wiki/Un_film_invent%C3%A9');
			const wikimedia = fake.requests().filter((r) => /wiki/.test(r.path));
			assert.equal(wikimedia.length, 3);
			assert.ok(wikimedia.every((r) => r.token === null && r.query.origin === '*'));
			// Only the film's number and the article's title: never a token or anything of the server
			assert.ok(!JSON.stringify(wikimedia.map((r) => r.query)).includes(SERVER_TOKEN));
			// Kept: no request the second time, nor within 30 days; asked again after
			await filmSummary({imdb: 'tt0000401', tmdb: '401'}, chain, '0.5.0', () => 1000 + 29 * 86400000);
			assert.equal(fake.requests().filter((r) => /wiki/.test(r.path)).length, 3);
			await filmSummary({imdb: 'tt0000401', tmdb: '401'}, chain, '0.5.0', () => 1000 + 31 * 86400000);
			assert.equal(fake.requests().filter((r) => /wiki/.test(r.path)).length, 6);
			assert.ok(storage.get(CACHE_KEY).includes('Un film invent'));
			clearWikipediaCache();
			assert.equal(storage.has(CACHE_KEY), false);
			// No number, no request; Wikimedia busy: nothing shown, nothing kept, every request stops for its pause
			assert.equal(await filmSummary({imdb: null, tmdb: null}, chain, null), null);
			fake.state.wikimediaBusy = true;
			assert.equal(await filmSummary({imdb: 'tt0000401', tmdb: null}, chain, null), null);
			const afterBusy = fake.requests().length;
			fake.state.wikimediaBusy = false;
			assert.equal(await filmSummary({imdb: 'tt0000401', tmdb: null}, chain, null), null);
			assert.equal(fake.requests().length, afterBusy, 'paused after the 429');
			assert.equal(storage.has(CACHE_KEY), false);
		} finally {
			setWikipediaFetch(null);
			delete globalThis.window;
		}
	});
});

describe('the films page (rows D4, D7)', () => {
	test('a page after the first failing gives the films read so far and why', async () => {
		const fake = createFakePlex({films: 1500});
		fake.state.failPageAt = 1000;
		const films = await loadLibraryItems(serverClient(fake), '1');
		assert.equal(films.length, 1000);
		assert.equal(films.failed.code, 'status');
		fake.state.failPageAt = 0;
		await assert.rejects(loadLibraryItems(serverClient(fake), '1'), (e) => e.code === 'status');
	});

	test("the server's search adds the films it finds, of this library only", async () => {
		const fake = createFakePlex({films: 30});
		const found = await searchLibrary(serverClient(fake), '1', 'secret');
		assert.deepEqual(
			found.map((f) => f.title),
			['Made Up Film 0007']
		);
		assert.deepEqual(await searchLibrary(serverClient(fake), '1', 's'), []);
		assert.deepEqual(parseHubResults({MediaContainer: {Hub: [{Metadata: [{type: 'movie', ratingKey: '1', title: 'A', librarySectionID: 2}, {type: 'movie', ratingKey: '2', title: 'B', librarySectionID: 1}]}]}}, '1', 'movie').map((i) => i.ratingKey), ['2']);
		const films = (await loadLibraryItems(serverClient(fake), '1')).slice(0, 10);
		assert.deepEqual(
			filterFilms(films, NO_FILTERS, 'secret', new Set(found.map((f) => f.ratingKey))).map((f) => f.title),
			['Made Up Film 0007']
		);
		assert.equal(parseSections(JSON.parse(JSON.stringify({MediaContainer: {Directory: [{key: '1', type: 'movie', title: 'M', agent: 'tv.plex.agents.movie', language: 'fr-FR'}]}})))[0].language, 'fr-FR');
	});
});

describe('playing (rows F4, F7, F8, F10, F13)', () => {
	const fake = createFakePlex({films: 3});
	const metadata = (key) => JSON.parse(fake.handle('GET', `${BASE}/library/metadata/${key}`, {'X-Plex-Token': SERVER_TOKEN}).body);
	const extra = () => parseDetails(metadata('403'));
	const film = () => metadata('401');
	const html = tvDecoders('html', (t) => /avc1|mp4a/.test(t));

	test('the conversion off: the file tried as it is, its silent audio said', () => {
		const details = parseDetails(film());
		assert.equal(planPlayback(details.medias[0], html).mode, 'convert');
		const plan = planPlayback(details.medias[0], html, {canConvert: false});
		assert.equal(plan.mode, 'direct');
		assert.equal(plan.noSound, true);
		assert.ok(plan.missing.includes('container mkv'));
	});

	test('Dolby Vision 5, the slow link: the rate asked of the conversion, the lighter version', () => {
		const details = extra();
		const [heavy, light] = details.medias;
		assert.equal(isDolbyVision5(heavy.parts[0]), true);
		assert.equal(isDolbyVision5(light.parts[0]), false);
		assert.equal(neededBps(heavy), 900000000000);
		assert.equal(lighterVersion(details.medias, heavy, 10000000, neededBps(heavy)), light);
		assert.equal(lighterVersion(details.medias, light, 100, neededBps(light)), null);
		assert.equal(conversionKbpsFor(10000000), 7000);
		assert.equal(conversionKbpsFor(100000), 1500);
		assert.equal(conversionKbpsFor(1e9), 20000);
		const query = conversionQuery({ratingKey: '403', session: 's', mediaIndex: 0, offsetSeconds: 0, audioCodecs: [], subtitles: 'burn', maxVideoBitrateKbps: 7000});
		assert.equal(query.subtitles, 'burn');
		assert.equal(query.maxVideoBitrate, 7000);
		assert.equal(conversionQuery({ratingKey: '403', session: 's', mediaIndex: 0, offsetSeconds: 0, audioCodecs: []}).subtitles, 'auto');
	});

	test('a picture subtitle inside the file: offered for the server to draw; the text ones as before', () => {
		const part = extra().medias[0].parts[0];
		assert.deepEqual(
			pictureSubtitleChoices(part).map((c) => [c.label, c.burn]),
			[['Deutsch (PGS)', true]]
		);
		assert.equal(subtitleChoices(part, [], 'Off').some((c) => c.burn), false);
	});
});

describe('the Plex settings of the TV', () => {
	test('both on by default, kept', () => {
		storage.clear();
		assert.deepEqual(plexSettings(), {wikipedia: true, conversion: true});
		setPlexSetting('conversion', false);
		assert.deepEqual(plexSettings(), {wikipedia: true, conversion: false});
	});
});
