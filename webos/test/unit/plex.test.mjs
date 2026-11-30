// The TV's own Plex (src/immuch360/plex/), against the fake Plex of test/fakes/fake-plex.mjs (hand written answers,
// made up values): the breaker of a sleeping server, the client and its errors, the sign in with the code of
// plex.tv/link (shown, polled, linked, expired, failing), the choice of a server's connection (a dead local address,
// a working remote one, remembered), the libraries, a show down to an episode, the films page (paging, order,
// filters, search), the play decision (a file the TV plays, one it does not: the conversion's URL and profile), the
// resume point and the timeline reports, the tracks and subtitles, and sign out clearing every token.
/* global setImmediate, Buffer */

import {describe, test} from 'node:test';
import assert from 'node:assert/strict';
import {PlexServerBreaker, BREAKER_THRESHOLD} from '../../src/immuch360/plex/breaker.ts';
import {PlexError, PlexServerClient, joinUrl, plexHeaders} from '../../src/immuch360/plex/client.ts';
import {PlexTv, signIn, parseResources, orderConnections} from '../../src/immuch360/plex/plextv.ts';
import {connectServer, parseAddress, parseDirectHost, parseToken, typedUri, usableConnections, withRememberedFirst} from '../../src/immuch360/plex/connect.ts';
import {parseDetails, parseFolder, parseItems, parseSections, partsOf} from '../../src/immuch360/plex/parse.ts';
import {audienceBandOf, filterChoices, filterFilms, groupByYear, loadLibraryItems, sortFilms, titleFold, watchedPart, NO_FILTERS} from '../../src/immuch360/plex/films.ts';
import {chooseVersion, conversionQuery, directUrl, formatNames, missingFor, pictureUrl, planPlayback, profileExtra, reportTimeline, resumeSeconds, selectStreams, startConversion, stopConversion, tvDecoders} from '../../src/immuch360/plex/playback.ts';
import {audioChoices, initialSubtitle, languagesAgree, matchTracks, subtitleChoices} from '../../src/immuch360/plex/tracks.ts';
import {cueAt, parseSubtitles, plainCueText, subtitleFormatOf} from '../../src/immuch360/plex/subtitles.ts';
import {openServer, plexIdentity, plexServers, removeServer, signOutOfPlex, sourceOf} from '../../src/immuch360/plex/servers.ts';
import {createSourceStore} from '../../src/immuch360/sources/store.ts';
import {parseAvplayTracks, AvplaySession, activeAvplaySession, subscribeAvplaySubtitles} from '../../src/immuch360/video/avplaySession.ts';
import {fakeAvplay} from '../../src/immuch360/video/fakeAvplay.ts';
import {ACCOUNT_TOKEN, EPISODE, FILM_MKV, FILM_MP4, MACHINE_ID, PIN_CODE, SEASON, SERVER_TOKEN, SHOW, TRANSIENT_TOKEN, createFakePlex} from '../fakes/fake-plex.cjs';

const identity = {clientId: '0123456789abcdef0123456789abcdef', version: '0.4.0', device: 'Samsung TV', platform: 'Chrome'};
const BASE = 'https://plex.test:32400';

function memoryStorage() {
	const map = new Map();
	return {getItem: (k) => (map.has(k) ? map.get(k) : null), setItem: (k, v) => map.set(k, String(v)), map};
}

const settle = async () => {
	for (let i = 0; i < 30; i++) await new Promise((resolve) => setImmediate(resolve));
};

/** A clock and timers the test moves by hand */
function manualTime(start = 1_000_000) {
	let now = start;
	let next = 1;
	const timers = new Map();
	return {
		now: () => now,
		setTimeout: (run, ms) => {
			const id = next++;
			timers.set(id, {at: now + ms, run});
			return id;
		},
		clearTimeout: (id) => timers.delete(id),
		async advance(ms) {
			const end = now + ms;
			for (;;) {
				const due = [...timers.entries()].filter(([, t]) => t.at <= end).sort((a, b) => a[1].at - b[1].at)[0];
				if (!due) break;
				timers.delete(due[0]);
				now = due[1].at;
				due[1].run();
				await settle();
			}
			now = end;
		},
		pending: () => timers.size,
	};
}

const serverClient = (fake, breaker = null, token = SERVER_TOKEN) => new PlexServerClient({base: BASE, token}, fake.asFetch(), identity, breaker);

describe('the breaker of a Plex server', () => {
	test('opens after three network failures, lets one probe through after 2 s doubling to 30 s, closes on an answer', () => {
		const clock = manualTime();
		const breaker = new PlexServerBreaker({now: clock.now, setTimeout: clock.setTimeout, clearTimeout: clock.clearTimeout});
		for (let i = 0; i < BREAKER_THRESHOLD; i++) breaker.failed(breaker.admit());
		assert.equal(breaker.isOpen, true);
		assert.equal(breaker.admit(), null, 'refused at once while the wait runs');
		assert.equal(breaker.retryInMs, 2000);
		const waits = [];
		for (let i = 0; i < 6; i++) {
			clock.advance(breaker.retryInMs);
			const probe = breaker.admit();
			assert.equal(probe.isProbe, true);
			assert.equal(breaker.admit(), null, 'one probe at a time');
			breaker.failed(probe);
			waits.push(breaker.retryInMs);
		}
		assert.deepEqual(waits, [4000, 8000, 16000, 30000, 30000, 30000]);
		clock.advance(30000);
		breaker.answered(breaker.admit());
		assert.equal(breaker.isOpen, false);
		assert.equal(breaker.everReached, true);
	});

	test('an open breaker probes by itself until the server answers again, Retry probes at once', async () => {
		const clock = manualTime();
		const breaker = new PlexServerBreaker({now: clock.now, setTimeout: clock.setTimeout, clearTimeout: clock.clearTimeout});
		let probes = 0;
		let up = false;
		breaker.onProbe = async () => {
			probes++;
			const permit = breaker.admit();
			if (!permit) return;
			if (up) breaker.answered(permit);
			else breaker.failed(permit);
		};
		for (let i = 0; i < 3; i++) breaker.failed(breaker.admit());
		await clock.advance(2000);
		assert.equal(probes, 1);
		await clock.advance(4000);
		assert.equal(probes, 2);
		up = true;
		breaker.probeNow();
		await clock.advance(0);
		assert.equal(probes, 3);
		assert.equal(breaker.isOpen, false);
	});
});

describe('the client of a Plex server', () => {
	test('sends the X-Plex headers with the token in a header, never in the URL, and reads JSON', async () => {
		const fake = createFakePlex();
		const sections = parseSections(await serverClient(fake).json('/library/sections'));
		assert.deepEqual(sections.map((s) => [s.key, s.type, s.films]), [['1', 'movie', true], ['2', 'photo', false], ['3', 'show', false]]);
		const request = fake.requests().at(-1);
		assert.equal(request.token, 'server');
		assert.equal(request.query['X-Plex-Token'], undefined);
		const headers = plexHeaders(identity, 'abc');
		assert.equal(headers['X-Plex-Product'], 'Immuch360');
		assert.equal(headers['X-Plex-Platform'], 'Chrome');
		assert.equal(headers['X-Plex-Client-Identifier'], identity.clientId);
		assert.equal(joinUrl('https://a:1/', '/x', {b: 'c d', e: null}), 'https://a:1/x?b=c%20d');
	});

	test('a refused token, a missing item and a server that does not answer are told apart, without their address', async () => {
		const fake = createFakePlex();
		await assert.rejects(serverClient(fake, null, 'wrong').json('/library/sections'), (e) => e instanceof PlexError && e.code === 'refused' && !/plex\.test/.test(e.message));
		await assert.rejects(serverClient(fake).json('/library/metadata/999999'), (e) => e.code === 'not_found');
		fake.state.down = true;
		await assert.rejects(serverClient(fake).json('/library/sections'), (e) => e.code === 'unreachable');
	});

	test('a server that answered then stopped "stopped answering", and the open breaker spares the network', async () => {
		const fake = createFakePlex();
		const breaker = new PlexServerBreaker();
		const client = serverClient(fake, breaker);
		await client.json('/identity');
		fake.state.down = true;
		for (let i = 0; i < 3; i++) await assert.rejects(client.json('/library/sections'), (e) => e.code === 'stopped');
		assert.equal(breaker.isOpen, true);
		const before = fake.requests().length;
		await assert.rejects(client.json('/library/sections'), (e) => e.code === 'stopped');
		assert.equal(fake.requests().length, before, 'refused by the breaker without a request');
		breaker.dispose();
	});
});

describe('the sign in with the code of plex.tv/link', () => {
	const endpoints = {plexTv: BASE, clients: BASE};

	test('shows the code, asks every 2 s, is linked on the second question, then lists the servers of the account', async () => {
		const fake = createFakePlex({linkAfter: 2});
		const clock = manualTime();
		const states = [];
		const plexTv = new PlexTv(fake.asFetch(), identity, endpoints, clock.now);
		signIn(plexTv, (s) => states.push(s), {now: clock.now, timers: clock});
		await settle();
		assert.deepEqual(states.map((s) => s.kind), ['requesting', 'waiting']);
		assert.equal(states[1].pin.code, PIN_CODE);
		await clock.advance(2000);
		assert.equal(states.length, 2, 'not linked after the first question');
		await clock.advance(2000);
		assert.equal(states.at(-1).kind, 'authorised');
		assert.equal(states.at(-1).token, ACCOUNT_TOKEN);
		const pins = fake.requests().filter((r) => r.path.startsWith('/api/v2/pins'));
		assert.deepEqual(pins.map((r) => r.method), ['POST', 'GET', 'GET']);
		const servers = await plexTv.servers(ACCOUNT_TOKEN);
		assert.equal(servers.length, 1, 'the player of the account is left out');
		assert.equal(servers[0].machineId, MACHINE_ID);
		assert.equal(servers[0].accessToken, SERVER_TOKEN);
		assert.equal(clock.pending(), 0, 'no question after the link');
	});

	test('a code plex.tv forgot (404) and a code past its life end as expired; Cancel stops the questions', async () => {
		const forgot = createFakePlex({pinExpires: true});
		const clock = manualTime();
		const states = [];
		signIn(new PlexTv(forgot.asFetch(), identity, endpoints, clock.now), (s) => states.push(s), {now: clock.now, timers: clock});
		await settle();
		await clock.advance(2000);
		assert.equal(states.at(-1).kind, 'expired');

		const never = createFakePlex({linkAfter: 1e9});
		const clock2 = manualTime();
		const states2 = [];
		signIn(new PlexTv(never.asFetch(), identity, endpoints, clock2.now), (s) => states2.push(s), {now: clock2.now, timers: clock2});
		await settle();
		await clock2.advance(901000);
		assert.equal(states2.at(-1).kind, 'expired');

		const clock3 = manualTime();
		const states3 = [];
		const stop = signIn(new PlexTv(never.asFetch(), identity, endpoints, clock3.now), (s) => states3.push(s), {now: clock3.now, timers: clock3});
		await settle();
		stop();
		await clock3.advance(10000);
		assert.deepEqual(states3.map((s) => s.kind), ['requesting', 'waiting']);
	});

	test('plex.tv not answering three times in a row fails the sign in as unreachable', async () => {
		const fake = createFakePlex({linkAfter: 1e9});
		const clock = manualTime();
		const states = [];
		signIn(new PlexTv(fake.asFetch(), identity, endpoints, clock.now), (s) => states.push(s), {now: clock.now, timers: clock});
		await settle();
		fake.state.down = true;
		await clock.advance(6000);
		assert.equal(states.at(-1).kind, 'failed');
		assert.equal(states.at(-1).error.code, 'unreachable');
	});

	test('the resources: owned servers first, connections local then remote then relay, IPv6 out', () => {
		const servers = parseResources([
			{name: 'b', provides: 'server', clientIdentifier: 'B', owned: false, connections: []},
			{name: 'a', provides: 'client,server', clientIdentifier: 'A', owned: true, connections: [
				{uri: 'https://relay', relay: true}, {uri: 'https://remote'}, {uri: 'https://local', local: true}, {uri: 'https://v6', IPv6: true}]},
		]);
		assert.deepEqual(servers.map((s) => s.name), ['a', 'b']);
		assert.deepEqual(servers[0].connections.map((c) => c.uri), ['https://local', 'https://remote', 'https://relay']);
		assert.deepEqual(orderConnections([{uri: 'r', relay: true}, {uri: 'l', local: true}]).map((c) => c.uri), ['l', 'r']);
	});
});

describe('the connection to a server', () => {
	test('only https connections, never IPv6: a token never goes in clear', () => {
		const kept = usableConnections([
			{uri: 'http://192.0.2.2:32400', local: true, relay: false, ipv6: false},
			{uri: 'https://[2001:db8::1]:32400', local: false, relay: false, ipv6: false},
			{uri: 'https://1-2-3-4.0123456789abcdef0123456789abcdef.plex.direct:32400/', local: true, relay: false, ipv6: false},
		]);
		assert.deepEqual(kept.map((c) => c.uri), ['https://1-2-3-4.0123456789abcdef0123456789abcdef.plex.direct:32400']);
	});

	test('a dead local address and a working remote one: the remote one answers with the machine id and is kept', async () => {
		const fake = createFakePlex();
		const servers = await new PlexTv(fake.asFetch(), identity, {plexTv: BASE, clients: BASE}).servers(ACCOUNT_TOKEN);
		const connections = usableConnections(servers[0].connections);
		assert.deepEqual(connections.map((c) => c.uri), [fake.state.deadLocal, BASE]);
		const connected = await connectServer(connections, {fetch: fake.asFetch(), identity, machineId: MACHINE_ID, token: SERVER_TOKEN, localTimeoutMs: 50});
		assert.equal(connected.connection.uri, BASE);
		assert.equal(fake.requests().some((r) => r.scheme === 'http'), false, 'nothing asked over http');
		await assert.rejects(connectServer(connections, {fetch: fake.asFetch(), identity, machineId: 'f'.repeat(40), token: SERVER_TOKEN}), (e) => e.code === 'other_server');
		await assert.rejects(connectServer([], {fetch: fake.asFetch(), identity, machineId: null, token: null}), (e) => e.code === 'no_connection');
	});

	test('the remembered connection is tried first; when it stops answering another is kept with the source', async () => {
		const fake = createFakePlex();
		const store = createSourceStore(memoryStorage());
		const connections = [{uri: fake.state.deadLocal, local: true, relay: false}, {uri: BASE, local: false, relay: false}];
		const server = {name: 'Test Plex', machineId: MACHINE_ID, owned: true, accessToken: SERVER_TOKEN, connections: []};
		const source = sourceOf(server, {connection: connections[0], identity: {machineId: MACHINE_ID}}, connections, ACCOUNT_TOKEN, 'src1');
		store.save(source);
		assert.deepEqual(withRememberedFirst(connections, BASE).map((c) => c.uri), [BASE, fake.state.deadLocal]);
		const opened = await openServer(source, {fetchFn: fake.asFetch(), identity, store});
		assert.equal(opened.source.uri, BASE);
		assert.equal(store.get('src1').uri, BASE, 'the connection that answered is remembered');
		assert.equal(store.get('src1').token, SERVER_TOKEN, 'the server keeps its own token, not the account one');
		opened.client.breaker.dispose();
	});

	test('typed addresses and tokens: plex.direct, View XML with its token, IP and port, IPv6 refused, JWT expiry', () => {
		const hash = '0123456789abcdef0123456789abcdef';
		const direct = parseAddress(`https://192-0-2-10.${hash}.plex.direct:32400/library/metadata/1?X-Plex-Token=abcdefghijklmnopqrst`);
		assert.equal(direct.host, '192.0.2.10');
		assert.equal(direct.hash, hash);
		assert.equal(direct.token.token, 'abcdefghijklmnopqrst');
		assert.equal(typedUri(direct), `https://192-0-2-10.${hash}.plex.direct:32400`);
		const ip = parseAddress('192.0.2.10:32400');
		assert.equal(typedUri(ip), null, 'a bare IP needs its plex.direct name from plex.tv');
		assert.equal(parseAddress('[2001:db8::1]:32400'), 'ipv6');
		assert.equal(parseAddress('2001:db8::1'), 'ipv6');
		assert.equal(parseAddress('not a host!'), 'invalid');
		assert.equal(parseDirectHost(`01-2-3-4.${hash}.plex.direct`), null);
		const payload = Buffer.from(JSON.stringify({exp: 1000})).toString('base64url');
		const header = Buffer.from(JSON.stringify({alg: 'HS256'})).toString('base64url');
		const jwt = parseToken(`${header}.${payload}.sig`);
		assert.equal(jwt.kind, 'jwt');
		assert.equal(jwt.expires, 1000 * 1000);
		assert.equal(parseToken('abcdefghijklmnopqrst').kind, 'legacy');
		assert.equal(parseToken('https://app.plex.tv/desktop'), null);
	});
});

describe('the libraries, a show down to an episode', () => {
	test('sections (music left out), the folder view, a show, its seasons, a season, its episodes, an episode', async () => {
		const fake = createFakePlex();
		const client = serverClient(fake);
		const folder = parseFolder(await client.json('/library/sections/1/folder'), '/library/sections/1/folder');
		assert.ok(folder.entries.some((e) => e.kind === 'folder' && e.ref.startsWith('/library/sections/1/folder?parent=')));
		const shows = parseItems(await client.json('/library/sections/3/all', {type: 2})).items;
		assert.deepEqual(shows.map((s) => [s.ratingKey, s.type]), [[SHOW, 'show']]);
		const seasons = parseItems(await client.json(`/library/metadata/${SHOW}/children`)).items;
		assert.deepEqual(seasons.map((s) => [s.type, s.index, s.leafCount]), [['season', 1, 2], ['season', 2, 0]]);
		const episodes = parseItems(await client.json(`/library/metadata/${SEASON}/children`)).items;
		assert.deepEqual(episodes.map((e) => [e.ratingKey, e.type, e.parentIndex, e.index, e.showTitle]), [[EPISODE, 'episode', 1, 1, 'A Made Up Show'], ['522', 'episode', 1, 2, 'A Made Up Show']]);
		const episode = parseDetails(await client.json(`/library/metadata/${EPISODE}`));
		assert.equal(episode.type, 'episode');
		assert.equal(episode.grandparentRatingKey, SHOW);
		assert.equal(partsOf(episode)[0].key, '/library/parts/4020/1700000000/file.mp4');
		const deck = parseItems(await client.json('/library/onDeck')).items;
		// A film, an episode, and the extra film of the 0.5.0 rows (Dolby Vision 5, two versions)
		assert.deepEqual(deck.map((i) => i.type), ['movie', 'episode', 'movie']);
	});

	test('the film page: streams, ratings as text, external ids, the version that fits and plays', async () => {
		const fake = createFakePlex();
		const film = parseDetails(await serverClient(fake).json(`/library/metadata/${FILM_MKV}`, {includeGuids: 1}));
		assert.equal(film.title, 'A Made Up Film');
		assert.equal(film.viewOffsetMs, 4323000);
		assert.deepEqual(film.ratings.map((r) => r.source), ['Rotten Tomatoes', 'Rotten Tomatoes']);
		const part = film.medias[0].parts[0];
		assert.deepEqual(part.streams.map((s) => s.type), ['video', 'audio', 'audio', 'subtitle', 'subtitle', 'subtitle']);
		assert.equal(chooseVersion(film, tvDecoders('avplay', () => true), 2160, null), film.medias[0]);
		assert.equal(resumeSeconds(film.viewOffsetMs, film.durationMs), 4323);
		assert.equal(resumeSeconds(10000, 7320000), null, 'not in the first 30 s');
		assert.equal(resumeSeconds(7300000, 7320000), null, 'not in the last 2 minutes');
	});
});

describe('the films page', () => {
	test('every film in pages of 1000, then ordered, filtered and searched on the TV', async () => {
		const fake = createFakePlex({films: 1500});
		const films = await loadLibraryItems(serverClient(fake), '1');
		assert.equal(films.length, 1500);
		const pages = fake.requests().filter((r) => r.path === '/library/sections/1/all');
		assert.equal(pages.length, 2);
		assert.equal(pages[0].query.excludeElements.indexOf('Media') >= 0, true, 'the light pass');
		const newest = sortFilms(films, 'yearNewest');
		assert.ok(newest[0].year >= newest[1].year);
		assert.equal(newest.at(-1).year, null, 'unknown year last');
		const byTitle = sortFilms(films, 'title');
		assert.ok(byTitle[0].sortTitle <= byTitle[1].sortTitle);
		assert.equal(filterFilms(films, NO_FILTERS, 'lete elan').length, 1, 'accents and apostrophes ignored');
		assert.equal(filterFilms(films, NO_FILTERS, 'ÉLAN')[0].title, 'L’Été Élan');
		const unwatched = filterFilms(films, {...NO_FILTERS, unwatched: true}, '');
		assert.ok(unwatched.every((f) => f.viewCount === 0) && unwatched.length < films.length);
		const nineties = filterFilms(films, {...NO_FILTERS, decades: [1990]}, '');
		assert.ok(nineties.length > 0 && nineties.every((f) => f.year >= 1990 && f.year < 2000));
		const teens = filterFilms(films, {...NO_FILTERS, bands: ['age12'], decades: [1990]}, '');
		assert.ok(teens.every((f) => audienceBandOf(f.contentRating) === 'age12' && f.year < 2000));
		const choices = filterChoices(films);
		assert.ok(choices.decades[0].value > choices.decades.at(-1).value);
		assert.ok(choices.bands.some((b) => b.value === 'unrated'));
		const groups = groupByYear(newest);
		assert.equal(groups.reduce((n, g) => n + g.items.length, 0), 1500);
		assert.equal(groups.at(-1).year, null);
	});

	test('audience bands of the main rating systems, the title fold, the watched part', () => {
		assert.equal(audienceBandOf('PG-13'), 'age12');
		assert.equal(audienceBandOf('fr/12'), 'age12');
		assert.equal(audienceBandOf('de/16'), 'age16');
		assert.equal(audienceBandOf('gb/15'), 'age16');
		assert.equal(audienceBandOf('fr/Tous publics avec avertissement'), 'all');
		assert.equal(audienceBandOf(''), 'unrated');
		assert.equal(audienceBandOf('zz/WEIRD'), null);
		assert.equal(titleFold("L'Œuvre Été"), 'loeuvre ete');
		assert.equal(watchedPart({viewOffsetMs: 600000, durationMs: 5400000}).toFixed(2), '0.11');
		assert.equal(watchedPart({viewOffsetMs: null, durationMs: 5400000}), null);
	});
});

describe('the play decision', () => {
	test('AVPlay plays the Matroska film with AC-3 as it is; the HTML element cannot, and the server converts it', async () => {
		const fake = createFakePlex();
		const film = parseDetails(await serverClient(fake).json(`/library/metadata/${FILM_MKV}`));
		const avplay = planPlayback(film.medias[0], tvDecoders('avplay', () => false));
		assert.equal(avplay.mode, 'direct');
		assert.equal(avplay.audio.id, 40102, "the account's French track");
		const html = planPlayback(film.medias[0], tvDecoders('html', (type) => /avc1/.test(type)));
		assert.equal(html.mode, 'convert');
		assert.deepEqual(html.missing, ['container mkv', 'audio ac3']);
		assert.equal(formatNames(html.missing), 'MKV, AC3');
	});

	test('a DTS track the TV cannot decode gives way to another track it decodes, else to the conversion', () => {
		const stream = (id, codec, extra = {}) => ({id, type: 'audio', index: id, key: null, codec, profile: null, language: null, languageCode: null, languageTag: null, title: null, displayTitle: codec, extendedDisplayTitle: null, channels: 6, isDefault: false, selected: false, forced: false, colorTrc: null, doviProfile: null, ...extra});
		const media = (streams) => ({id: 1, videoResolution: '1080', videoCodec: 'h264', audioCodec: 'dca', audioChannels: 6, container: 'mkv', bitrate: 9000, width: 1920, height: 1080, parts: [{id: 9, key: '/library/parts/9/f.mkv', file: null, size: 1, container: 'mkv', durationMs: 1, streams: [{...stream(0, 'h264'), type: 'video'}, ...streams]}]});
		const decoders = tvDecoders('avplay', () => false);
		const switched = planPlayback(media([stream(1, 'dca', {selected: true}), stream(2, 'ac3')]), decoders);
		assert.equal(switched.mode, 'direct');
		assert.equal(switched.audio.id, 2);
		assert.equal(switched.audioSwitched.codec, 'dca');
		const only = planPlayback(media([stream(1, 'truehd', {selected: true})]), decoders);
		assert.equal(only.mode, 'convert');
		assert.deepEqual(missingFor(only.media, only.part, decoders, only.audio), ['audio truehd']);
		const big = media([stream(1, 'aac')]);
		big.width = 7680;
		big.height = 4320;
		assert.equal(planPlayback(big, decoders).mode, 'convert', 'above the decoder of a 4K TV');
	});

	test('the HTML element cannot pick the audio track of a file: a first track it cannot decode goes to the conversion', () => {
		const stream = (id, codec, extra = {}) => ({id, type: 'audio', index: id, key: null, codec, profile: null, language: null, languageCode: null, languageTag: null, title: null, displayTitle: codec, extendedDisplayTitle: null, channels: 6, isDefault: false, selected: false, forced: false, colorTrc: null, doviProfile: null, ...extra});
		const media = {id: 1, videoResolution: '1080', videoCodec: 'h264', audioCodec: 'dca', audioChannels: 6, container: 'mp4', bitrate: 9000, width: 1920, height: 1080, parts: [{id: 9, key: '/library/parts/9/f.mp4', file: null, size: 1, container: 'mp4', durationMs: 1, streams: [{...stream(0, 'h264'), type: 'video'}, stream(1, 'dca', {selected: true}), stream(2, 'aac')]}]};
		const html = tvDecoders('html', (type) => /avc1|mp4a/.test(type));
		assert.equal(html.canSwitchAudio, false);
		const plan = planPlayback(media, html);
		assert.equal(plan.mode, 'convert', 'the element would play the DTS track the file starts with');
		assert.equal(plan.audioSwitched, null);
		assert.deepEqual(plan.missing, ['audio dca']);
		const avplay = planPlayback(media, tvDecoders('avplay', () => false));
		assert.equal(avplay.mode, 'direct', 'AVPlay picks the AAC track itself');
		assert.equal(avplay.audio.id, 2);
	});

	test('the conversion: decision first with the profile extra, then start.m3u8 with the transient token, stop on leaving', async () => {
		const fake = createFakePlex();
		const client = serverClient(fake);
		const request = {ratingKey: FILM_MKV, session: 'sess1', mediaIndex: 0, offsetSeconds: 754, audioCodecs: ['eac3', 'ac3']};
		const started = await startConversion(client, request, TRANSIENT_TOKEN);
		const decision = fake.requests().find((r) => r.path === '/video/:/transcode/universal/decision');
		assert.equal(decision.token, 'server', 'the decision carries the server token in its header');
		assert.equal(decision.query.offset, '754.000');
		assert.equal(decision.query.directStream, '1');
		assert.match(decision.profileExtra, /append-transcode-target-audio-codec\(.*audioCodec=eac3,ac3\)/);
		assert.match(started.url, /^https:\/\/plex\.test:32400\/video\/:\/transcode\/universal\/start\.m3u8\?/);
		assert.match(started.url, new RegExp(`X-Plex-Token=${TRANSIENT_TOKEN}`));
		assert.match(started.url, /X-Plex-Client-Profile-Extra=/);
		assert.match(started.url, /X-Plex-Platform=Chrome/);
		assert.doesNotMatch(started.url, new RegExp(SERVER_TOKEN), 'the player never gets the server token');
		assert.equal(conversionQuery(request).session, 'sess1');
		// The playback's id, the one of the timeline reports, names the session of the conversion on the server
		const tied = conversionQuery({...request, playbackSession: 'play1'});
		assert.equal(tied.session, 'sess1', 'the conversion keeps its own id for session= and stop');
		assert.equal(tied['X-Plex-Session-Identifier'], 'play1');
		const withPlayback = await startConversion(client, {...request, playbackSession: 'play1'}, TRANSIENT_TOKEN);
		assert.match(withPlayback.url, /X-Plex-Session-Identifier=play1/);
		assert.equal(fake.requests().filter((r) => r.path === '/video/:/transcode/universal/decision').at(-1).query['X-Plex-Session-Identifier'], 'play1');
		assert.equal(profileExtra([]), '');
		await stopConversion(client, 'sess1');
		assert.equal(fake.requests().at(-1).path, '/video/:/transcode/universal/stop');
		assert.equal(fake.requests().at(-1).query.session, 'sess1');
		const refused = createFakePlex({decision: 4005});
		assert.equal(await startConversion(serverClient(refused), request, TRANSIENT_TOKEN), null);
	});

	test('the direct URL and the pictures carry the transient token in their query', () => {
		const client = serverClient(createFakePlex());
		const url = directUrl(client, {id: 4020, key: '/library/parts/4020/1700000000/file.mp4'}, TRANSIENT_TOKEN);
		assert.equal(url, `${BASE}/library/parts/4020/1700000000/file.mp4?X-Plex-Token=${TRANSIENT_TOKEN}&X-Plex-Client-Identifier=${identity.clientId}&X-Plex-Product=Immuch360&X-Plex-Platform=Chrome`);
		const picture = pictureUrl(client, '/library/metadata/401/thumb/1', 240, 360, TRANSIENT_TOKEN);
		assert.match(picture, /\/photo\/:\/transcode\?width=240&height=360&minSize=1&upscale=0&url=%2Flibrary%2Fmetadata%2F401%2Fthumb%2F1&X-Plex-Token=/);
		assert.equal(pictureUrl(client, null, 1, 1, null), null);
	});

	test('the timeline reports where the film stands, the tracks picked are written back', async () => {
		const fake = createFakePlex();
		const client = serverClient(fake);
		await reportTimeline(client, {ratingKey: FILM_MP4, durationMs: 2000}, 'playing', 1234.4, 's1');
		await reportTimeline(client, {ratingKey: FILM_MP4, durationMs: 2000}, 'stopped', 1900, 's1');
		const reports = fake.requests().filter((r) => r.path === '/:/timeline');
		assert.deepEqual(reports.map((r) => [r.query.state, r.query.time, r.query.ratingKey, r.query.key, r.query.duration]), [
			['playing', '1234', FILM_MP4, `/library/metadata/${FILM_MP4}`, '2000'],
			['stopped', '1900', FILM_MP4, `/library/metadata/${FILM_MP4}`, '2000'],
		]);
		await selectStreams(client, 4010, {subtitleStreamID: 0});
		const put = fake.requests().at(-1);
		assert.deepEqual([put.method, put.path, put.query.subtitleStreamID, put.query.allParts], ['PUT', '/library/parts/4010', '0', '1']);
		fake.state.down = true;
		await reportTimeline(client, {ratingKey: FILM_MP4, durationMs: 2000}, 'paused', 10, 's1');
	});
});

describe('the tracks and the subtitles', () => {
	const film = async () => parseDetails(await serverClient(createFakePlex()).json(`/library/metadata/${FILM_MKV}`)).medias[0].parts[0];

	test("AVPlay's tracks get Plex's names when the counts and languages agree, never another track's", async () => {
		const part = await film();
		const tracks = parseAvplayTracks([
			{index: 0, type: 'VIDEO', extra_info: '{}'},
			{index: 1, type: 'AUDIO', extra_info: '{"language":"fre"}'},
			{index: 2, type: 'AUDIO', extra_info: '{"language":"eng"}'},
			{index: 3, type: 'TEXT', extra_info: '{"track_lang":"en"}'},
		]);
		assert.deepEqual([...matchTracks(part, tracks, 'audio').entries()], [[40102, 1], [40103, 2]]);
		assert.deepEqual(audioChoices(part, tracks).map((c) => [c.label, c.avplayIndex]), [['Français (AC3 5.1)', 1], ['English (AC3 5.1)', 2]]);
		const subtitles = subtitleChoices(part, tracks, 'No subtitles');
		assert.deepEqual(subtitles.map((c) => [c.id, c.sidecar, c.avplayIndex]), [['off', false, null], ['s:40104', false, 3], ['s:40105', true, null]], 'the picture subtitles beside the film are left out');
		assert.equal(initialSubtitle(subtitles), 's:40105', "the account's pick");
		const swapped = parseAvplayTracks([{index: 1, type: 'AUDIO', extra_info: '{"language":"eng"}'}, {index: 2, type: 'AUDIO', extra_info: '{"language":"fre"}'}]);
		assert.equal(matchTracks(part, swapped, 'audio').size, 0);
		assert.equal(languagesAgree('fr', {languageCode: 'fra'}), true);
		assert.equal(languagesAgree('und', {languageCode: 'fra'}), true);
	});

	test('SubRip, WebVTT and ASS texts read from their content, their cues found at the time', () => {
		const srt = '1\n00:00:01,000 --> 00:00:03,500\n<i>Hello</i>\n\n2\n00:00:03,000 --> 00:00:05,000\nWorld\n';
		assert.equal(subtitleFormatOf(srt, 'vtt'), 'srt');
		const cues = parseSubtitles(srt, 'srt');
		assert.equal(cueAt(cues, 2), 'Hello');
		assert.equal(cueAt(cues, 3.2), 'Hello\nWorld');
		assert.equal(cueAt(cues, 6), '');
		const vtt = 'WEBVTT\n\n00:01.000 --> 00:02.000 align:middle\nOne\n';
		assert.equal(subtitleFormatOf(vtt), 'vtt');
		assert.equal(cueAt(parseSubtitles(vtt, 'vtt'), 1.5), 'One');
		const ass = '[Script Info]\nTitle: x\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,{\\an8}Top, with a comma\\Nsecond\n';
		assert.equal(subtitleFormatOf(ass), 'ass');
		assert.equal(cueAt(parseSubtitles(ass, 'ass'), 1.5), 'Top, with a comma\nsecond');
		assert.equal(plainCueText('a &amp; <b>b</b>'), 'a & b');
		assert.equal(subtitleFormatOf('<SAMI>', 'smi'), null);
	});

	test('the AVPlay session lists the tracks once prepared, plays the one picked, gives the subtitle texts', () => {
		const fake = fakeAvplay({tracks: [{index: 1, type: 'AUDIO', extra_info: '{"language":"eng"}'}, {index: 2, type: 'TEXT', extra_info: '{"language":"fra"}'}]});
		const session = new AvplaySession({
			api: fake.api, url: 'https://x/f.mkv?X-Plex-Token=t', startAt: 0, autoplay: true, turn: {info: null, manual: null},
			area: () => null, viewportWidth: () => 1920, onChange: () => {}, onEvent: () => {}, onFailed: () => {}, onTurnShown: () => {},
		});
		session.start();
		assert.equal(activeAvplaySession(), session);
		assert.deepEqual(session.tracks(), [], 'nothing before prepared');
		fake.prepareOk();
		assert.deepEqual(session.tracks().map((t) => [t.index, t.type, t.language]), [[1, 'AUDIO', 'eng'], [2, 'TEXT', 'fra']]);
		assert.equal(session.selectTrack('AUDIO', 1), 'ok');
		assert.equal(session.silentSubtitle(false), 'ok');
		const seen = [];
		const stop = subscribeAvplaySubtitles((text, ms) => seen.push([text, ms]));
		fake.subtitle('Bonjour', 1500);
		stop();
		assert.deepEqual(seen, [['Bonjour', 1500]]);
		assert.ok(fake.calls.some((c) => c[0] === 'setSelectTrack' && c[1] === 'AUDIO' && c[2] === 1));
		session.close();
		assert.equal(activeAvplaySession(), null);
	});
});

describe('sign out', () => {
	test('forgets every Plex server and its token on the TV, other sources stay', async () => {
		const storage = memoryStorage();
		const store = createSourceStore(storage);
		store.save({id: 'nas', kind: 'smb', name: 'NAS', host: 'nas', share: 'p'});
		const connections = [{uri: BASE, local: false, relay: false}];
		const server = {name: 'Test Plex', machineId: MACHINE_ID, owned: true, accessToken: SERVER_TOKEN, connections: []};
		store.save(sourceOf(server, {connection: connections[0]}, connections, ACCOUNT_TOKEN, 'p1'));
		store.save(sourceOf({...server, name: 'Second'}, {connection: connections[0]}, connections, ACCOUNT_TOKEN, 'p2'));
		assert.equal(plexServers(store).length, 2);
		assert.ok(storage.getItem('immuch360_sources').indexOf(SERVER_TOKEN) >= 0);
		removeServer('p2', store);
		assert.deepEqual(plexServers(store).map((s) => s.id), ['p1']);
		assert.equal(signOutOfPlex(store), 1);
		assert.equal(plexServers(store).length, 0);
		assert.equal(storage.getItem('immuch360_sources').indexOf(SERVER_TOKEN), -1, 'no token left in the storage');
		assert.deepEqual(store.list().map((s) => s.id), ['nas']);
		assert.equal(plexIdentity(store).clientId.length, 32);
	});
});

describe('what the Plex screens say', () => {
	test('a sleeping server, a refused token, a missing item, an unreadable file, a server with no secure address; never the address', async () => {
		const {plexErrorText, signInErrorText} = await import('../../src/immuch360/plex/messages.ts');
		assert.match(plexErrorText(new PlexError('stopped')), /stopped answering/);
		assert.match(plexErrorText(new PlexError('unreachable')), /NAS may be asleep/);
		assert.match(plexErrorText(new PlexError('refused', 401)), /refused this token/);
		assert.match(plexErrorText(new PlexError('not_found', 404)), /no longer has this item/);
		assert.match(plexErrorText(new PlexError('not_found', 404), {file: true}), /cannot read this film's file/);
		assert.match(plexErrorText(new PlexError('no_connection')), /no secure address/);
		assert.match(signInErrorText(new PlexError('unreachable')), /plex\.tv does not answer/);
		assert.match(signInErrorText(new PlexError('refused', 401)), /refused the sign in/);
	});
});
