// A fake Plex for the tests of the TV's own Plex (src/immuch360/plex/): plex.tv (the PIN of plex.tv/link, the
// account's resources) and one Plex Media Server, written by hand after Plex's documented answers
// (https://developer.plex.tv/pms/, python-plexapi) and the fixtures of the Flutter app (test/fixtures/plex, copied
// into webos/test/fixtures/plex). Every title, id, token and address is made up; nothing comes from a real library.
//
// handle() answers one request; asFetch() turns it into the PlexFetch of the unit tests; startFakePlex() serves it
// over HTTPS for the end to end test (tizen/test/e2e/run.mjs) with a throwaway certificate made by openssl.
//
// What it records (requests) holds the method, the path, the query and which token came (server, transient, account,
// none), for the tests to check: the timeline reports, the transcoder's decision, start and stop, the tracks written
// back, and that no request carried a token over plain http.

/* global __dirname */
'use strict';
// CommonJS, so that the node test runner, jest and the end to end test all load it.
const {readFileSync, mkdtempSync} = require('node:fs');
const {tmpdir} = require('node:os');
const {join, resolve} = require('node:path');
const {execFileSync} = require('node:child_process');
const {Buffer} = require('node:buffer');

const HERE = __dirname;
const FIXTURES = resolve(HERE, '..', 'fixtures', 'plex');
const CLIP = resolve(HERE, '..', '..', 'src', 'immuch360', 'diagnostics', 'probe.mp4');

const MACHINE_ID = '0000000000000000000000000000000000000001';
const ACCOUNT_TOKEN = 'fake-account-token-0001';
const SERVER_TOKEN = 'fake-server-token-00001';
const TRANSIENT_TOKEN = 'fake-transient-token-01';
const PIN_CODE = 'TV42';
const FILM_MKV = '401';
const FILM_MP4 = '402';
const SHOW = '501';
// A film of On Deck with two versions: a 4K one that needs more than any link brings (the slow link's offer), Dolby
// Vision profile 5, a picture subtitle inside the file; and a lighter 1080p one
const FILM_EXTRA = '403';
// The IMDb number of the fixture's film (metadata_film.json) and the Wikidata item of the fake Wikimedia
const WIKIDATA_ITEM = 'Q401';
const PUBLIC_ADDRESS = '203.0.113.7';
const SEASON = '511';
const EPISODE = '521';

const fixture = (name) => JSON.parse(readFileSync(join(FIXTURES, name), 'utf8'));

// A 1 x 1 grey PNG for every picture of the photo transcoder
const PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkaGj4DwAEhQGAz3gZ2wAAAABJRU5ErkJggg==', 'base64');

const SRT = '1\n00:00:00,500 --> 00:00:04,000\nUne ligne inventée\n\n2\n00:00:05,000 --> 00:00:08,000\n<i>Deuxième</i> ligne\n';

/** n made up films for the light pass, years 1995 to 2006, a few without a year, ratings of several systems; base: the
 * first ratingKey (another after a rescan, which gives new ids) */
function madeUpFilms(count, base = 10000) {
	const ratings = ['PG-13', 'fr/12', 'de/16', 'R', 'G', 'NR', 'TV-MA', 'gb/15'];
	const films = [];
	for (let i = 0; i < count; i++) {
		const year = i % 97 === 0 ? undefined : 1995 + (i % 12);
		films.push({
			ratingKey: String(base + i),
			key: `/library/metadata/${base + i}`,
			type: 'movie',
			title: i === 3 ? 'L’Été Élan' : `Made Up Film ${String(i).padStart(4, '0')}`,
			titleSort: i === 3 ? 'Ete Elan' : `Made Up Film ${String(i).padStart(4, '0')}`,
			year,
			contentRating: ratings[i % ratings.length],
			thumb: `/library/metadata/${base + i}/thumb/1700000000`,
			addedAt: 1600000000 + i,
			duration: 5400000,
			viewCount: i % 5 === 0 ? 1 : undefined,
			viewOffset: i % 11 === 0 ? 600000 : undefined,
		});
	}
	return films;
}

function filmDetails(ratingKey) {
	const json = fixture('metadata_film.json');
	const element = json.MediaContainer.Metadata[0];
	if (ratingKey === FILM_MP4) {
		Object.assign(element, {ratingKey: FILM_MP4, key: `/library/metadata/${FILM_MP4}`, title: 'A Made Up Clip Film', originalTitle: undefined, viewOffset: 0, viewCount: 0, duration: 2000});
		element.Media = [
			{
				id: 4020,
				duration: 2000,
				width: 256,
				height: 128,
				audioCodec: 'aac',
				videoCodec: 'h264',
				container: 'mp4',
				Part: [
					{
						id: 4020,
						key: '/library/parts/4020/1700000000/file.mp4',
						duration: 2000,
						file: '/data/movies/Clip/clip.mp4',
						size: readFileSync(CLIP).length,
						container: 'mp4',
						Stream: [
							{id: 40201, streamType: 1, index: 0, codec: 'h264', default: true, displayTitle: '128p (H.264)'},
							{id: 40202, streamType: 2, index: 1, codec: 'aac', languageCode: 'eng', language: 'English', displayTitle: 'English (AAC Stereo)', selected: true, default: true},
							{id: 40205, streamType: 3, key: '/library/streams/40205', codec: 'srt', languageCode: 'fra', language: 'Français', displayTitle: 'Français (SRT External)'},
						],
					},
				],
			},
		];
	}
	return json;
}

/** The extra film: two versions of the clip, the first said to be 4K at an absurd rate, Dolby Vision 5, a PGS inside */
function extraFilm() {
	const json = filmDetails(FILM_MP4);
	const element = json.MediaContainer.Metadata[0];
	const clip = element.Media[0];
	const heavy = JSON.parse(JSON.stringify(clip));
	Object.assign(heavy, {id: 4030, bitrate: 900000000, videoResolution: '4k', width: 256, height: 128});
	heavy.Part[0].id = 4030;
	heavy.Part[0].Stream[0].DOVIProfile = 5;
	heavy.Part[0].Stream.push({id: 40306, streamType: 3, index: 2, codec: 'pgs', languageCode: 'deu', language: 'Deutsch', displayTitle: 'Deutsch (PGS)'});
	const light = JSON.parse(JSON.stringify(clip));
	Object.assign(light, {id: 4031, bitrate: 800, videoResolution: '1080'});
	light.Part[0].id = 4031;
	Object.assign(element, {ratingKey: FILM_EXTRA, key: `/library/metadata/${FILM_EXTRA}`, title: 'A Made Up Extra Film', Guid: undefined, guid: undefined, Media: [heavy, light]});
	return json;
}

/** A video of the folder view (the fixture's Test Pattern and Two Parts) as the clip, under its own key and title */
function folderVideo(ratingKey, title) {
	const json = filmDetails(FILM_MP4);
	Object.assign(json.MediaContainer.Metadata[0], {ratingKey, key: `/library/metadata/${ratingKey}`, title, Guid: undefined, guid: undefined, viewOffset: 0});
	return json;
}

const showChildren = () => ({
	MediaContainer: {
		size: 2,
		parentTitle: 'A Made Up Show',
		Directory: [
			{ratingKey: SEASON, key: `/library/metadata/${SEASON}/children`, type: 'season', title: 'Season 1', index: 1, parentRatingKey: SHOW, parentTitle: 'A Made Up Show', leafCount: 2, viewedLeafCount: 1, thumb: `/library/metadata/${SEASON}/thumb/1`},
			{ratingKey: '512', key: '/library/metadata/512/children', type: 'season', title: 'Season 2', index: 2, parentRatingKey: SHOW, parentTitle: 'A Made Up Show', leafCount: 0, viewedLeafCount: 0},
		],
	},
});

const episodeElement = (ratingKey, index, extra = {}) => ({
	ratingKey,
	key: `/library/metadata/${ratingKey}`,
	type: 'episode',
	title: `Made Up Episode ${index}`,
	index,
	parentIndex: 1,
	parentRatingKey: SEASON,
	grandparentRatingKey: SHOW,
	grandparentTitle: 'A Made Up Show',
	duration: 2000,
	thumb: `/library/metadata/${ratingKey}/thumb/1`,
	...extra,
});

const seasonChildren = () => ({MediaContainer: {size: 2, Metadata: [episodeElement(EPISODE, 1, {viewCount: 1}), episodeElement('522', 2, {viewOffset: 900000, duration: 2400000})]}});

function episodeDetails() {
	const clip = filmDetails(FILM_MP4).MediaContainer.Metadata[0].Media;
	return {MediaContainer: {size: 1, Metadata: [episodeElement(EPISODE, 1, {summary: 'Made up for the tests.', Media: clip})]}};
}

/**
 * The fake. options: films (count of the light pass), linkAfter (polls before the PIN is linked), pinExpires (the
 * PIN check answers 404), deadLocal (the URI of a local connection that answers nothing), down (the server answers
 * nothing), decision (the transcoder's decision code), sectionTitles (the title of a library by its key, in place of
 * the fixture's: {2: 'A long name'})
 */
function createFakePlex(options = {}) {
	const state = {
		base: options.base || 'https://plex.test:32400',
		deadLocal: options.deadLocal || 'https://192.0.2.1:32400',
		films: madeUpFilms(options.films ?? 1500),
		linkAfter: options.linkAfter ?? 2,
		pinExpires: !!options.pinExpires,
		down: !!options.down,
		decision: options.decision ?? 1001,
		// The transient token the server gives now; restart() forgets it, as a restarted Plex Media Server does
		transient: TRANSIENT_TOKEN,
		restarts: 0,
		polls: 0,
		requests: [],
		// What the server says of its address outside home (/myplex/account); null: nothing
		publicAddress: options.publicAddress === undefined ? PUBLIC_ADDRESS : options.publicAddress,
		// The start of the page of the library that fails (a server that stops in the middle of the light pass)
		failPageAt: null,
		// The folder view after a rescan: the folder "Holidays" under another key, the old one gone
		folderRescan: false,
		// Wikimedia asking to slow down
		wikimediaBusy: false,
		// The address at home where the server answers /identity over plain http, for the scan of the home network
		lanAddress: options.lanAddress || null,
		sectionTitles: options.sectionTitles || {},
	};

	const tokenKind = (token) => (token === SERVER_TOKEN ? 'server' : token === state.transient ? 'transient' : token === ACCOUNT_TOKEN ? 'account' : token ? 'other' : null);
	const json = (body, status = 200) => ({status, headers: {'content-type': 'application/json'}, body: JSON.stringify(body)});
	const text = (body, type = 'text/plain', status = 200) => ({status, headers: {'content-type': type}, body});
	const empty = (status = 200) => ({status, headers: {}, body: ''});

	/** One request: method, URL (absolute), headers (lower or any case) */
	function handle(method, url, headers = {}) {
		const lower = {};
		for (const [k, v] of Object.entries(headers || {})) lower[k.toLowerCase()] = v;
		const parsed = new URL(url, state.base);
		const query = Object.fromEntries(parsed.searchParams.entries());
		const token = lower['x-plex-token'] || query['X-Plex-Token'] || null;
		const kind = tokenKind(token);
		const path = parsed.pathname;
		state.requests.push({method, path, query: {...query, 'X-Plex-Token': query['X-Plex-Token'] ? tokenKind(query['X-Plex-Token']) : undefined}, token: kind, scheme: parsed.protocol.replace(':', ''), range: lower.range || null, profileExtra: lower['x-plex-client-profile-extra'] || query['X-Plex-Client-Profile-Extra'] || null});

		// plex.tv
		if (path === '/api/v2/pins' && method === 'POST') return json({id: 7001, code: PIN_CODE, expiresIn: 900}, 201);
		const pin = /^\/api\/v2\/pins\/(\d+)$/.exec(path);
		if (pin) {
			if (state.pinExpires) return empty(404);
			state.polls += 1;
			return json({id: Number(pin[1]), code: PIN_CODE, authToken: state.polls >= state.linkAfter ? ACCOUNT_TOKEN : null});
		}
		if (path === '/api/v2/resources') {
			if (kind !== 'account') return empty(401);
			return json([
				{name: 'A Player', provides: 'player', clientIdentifier: 'player-1', owned: true},
				{
					name: 'Test Plex',
					provides: 'server',
					clientIdentifier: MACHINE_ID,
					owned: true,
					accessToken: SERVER_TOKEN,
					connections: [
						{protocol: 'https', uri: state.deadLocal, local: true, relay: false, IPv6: false},
						{protocol: 'http', uri: 'http://192.0.2.2:32400', local: true, relay: false, IPv6: false},
						{protocol: 'https', uri: 'https://[2001:db8::1]:32400', local: false, relay: false, IPv6: true},
						{protocol: 'https', uri: state.base, local: false, relay: false, IPv6: false},
					],
				},
			]);
		}

		// Wikimedia (the end to end test and the jest tests point the app's Wikimedia hosts at /<host>/ of this fake)
		const wiki = /^\/(www\.wikidata\.org|[a-z-]+\.wikipedia\.org)\/w\/api\.php$/.exec(path);
		if (wiki) {
			if (state.wikimediaBusy) return {status: 429, headers: {'retry-after': '120'}, body: ''};
			if (wiki[1] === 'www.wikidata.org' && query.list === 'search') return json({query: {search: query.srsearch === 'haswbstatement:P345=tt0000401' ? [{title: WIKIDATA_ITEM}] : []}});
			if (wiki[1] === 'www.wikidata.org' && query.action === 'wbgetentities') return json({entities: {[WIKIDATA_ITEM]: {sitelinks: {enwiki: {title: 'A Made Up Film'}, frwiki: {title: 'Un film inventé'}}}}});
			const lead = wiki[1] === 'fr.wikipedia.org' ? 'Un film inventé est un film inventé pour les tests.' : 'A Made Up Film is a film made up for the tests.\n\nIt never existed.';
			return json({query: {pages: [{title: query.titles, extract: lead}]}});
		}

		// The Plex Media Server
		if (path === '/identity') return json(fixture('identity.json'));
		if (kind !== 'server' && kind !== 'transient') return text('<html><body>401 Unauthorized</body></html>', 'text/html', 401);
		if (path === '/') return json(fixture('server_root.json'));
		if (path === '/security/token') return json({MediaContainer: {size: 0, token: state.transient}});
		if (path === '/library/sections') {
			const sections = fixture('sections.json');
			for (const directory of sections.MediaContainer.Directory) if (state.sectionTitles[directory.key]) directory.title = state.sectionTitles[directory.key];
			return json(sections);
		}
		if (path === '/library/onDeck') return json({MediaContainer: {size: 3, Metadata: [{...filmDetails(FILM_MKV).MediaContainer.Metadata[0], Media: undefined}, episodeElement('522', 2, {viewOffset: 900000, duration: 2400000}), {...extraFilm().MediaContainer.Metadata[0], Media: undefined}]}});
		if (path === '/myplex/account') return state.publicAddress ? json({MyPlex: {publicAddress: state.publicAddress, publicPort: 32400, mappingState: 'mapped', authToken: 'never-read'}}) : json({MyPlex: {}});
		if (path === '/:/prefs') return json({MediaContainer: {size: 2, Setting: [{id: 'ManualPortMappingMode', value: false}, {id: 'customConnections', value: ''}]}});
		if (path === '/hubs/search') {
			// The server's search finds film 0007 by an original title its own title does not hold
			const hit = /secret/i.test(query.query || '') ? state.films.filter((f) => f.title === 'Made Up Film 0007') : [];
			return json({MediaContainer: {size: 1, Hub: [{type: 'movie', hubIdentifier: 'movie', Metadata: hit.map((f) => ({...f, librarySectionID: Number(query.sectionId)}))}, {type: 'actor', Metadata: [{type: 'actor', ratingKey: '9', title: 'Secret Actor'}]}]}});
		}
		const all = /^\/library\/sections\/(\d+)\/all$/.exec(path);
		if (all) {
			const start = Number(lower['x-plex-container-start'] ?? query['X-Plex-Container-Start'] ?? 0);
			const size = Number(lower['x-plex-container-size'] ?? query['X-Plex-Container-Size'] ?? 50);
			if (all[1] === '3') {
				const shows = [{ratingKey: SHOW, key: `/library/metadata/${SHOW}/children`, type: 'show', title: 'A Made Up Show', year: 2020, thumb: `/library/metadata/${SHOW}/thumb/1`, leafCount: 2}];
				return json({MediaContainer: {size: shows.length, totalSize: shows.length, offset: 0, Metadata: shows}});
			}
			if (state.failPageAt !== null && start >= state.failPageAt) return empty(500);
			const list = state.films.slice(start, start + size);
			return json({MediaContainer: {size: list.length, totalSize: state.films.length, offset: start, Metadata: list}});
		}
		const children = /^\/library\/metadata\/(\d+)\/children$/.exec(path);
		if (children) {
			if (children[1] === SHOW) return json(showChildren());
			if (children[1] === SEASON) return json(seasonChildren());
			return json({MediaContainer: {size: 0}});
		}
		const metadata = /^\/library\/metadata\/(\d+)$/.exec(path);
		if (metadata) {
			if (metadata[1] === FILM_MKV || metadata[1] === FILM_MP4) return json(filmDetails(metadata[1]));
			if (metadata[1] === EPISODE) return json(episodeDetails());
			if (metadata[1] === FILM_EXTRA) return json(extraFilm());
			if (metadata[1] === '201') return json(folderVideo('201', 'Test Pattern'));
			if (metadata[1] === '202') return json(folderVideo('202', 'Two Parts'));
			const film = state.films.find((f) => f.ratingKey === metadata[1]);
			if (film) {
				const details = filmDetails(FILM_MP4);
				Object.assign(details.MediaContainer.Metadata[0], {...film, Media: details.MediaContainer.Metadata[0].Media});
				return json(details);
			}
			return empty(404);
		}
		// The photo library's folder: two made up photos and an album
		if (path === '/library/sections/2/folder') {
			const photo = (n) => ({ratingKey: `30${n}`, key: `/library/metadata/30${n}`, type: 'photo', title: `Made Up Photo ${n}`, thumb: `/library/metadata/30${n}/thumb/1`, addedAt: 1600000300 + n, Media: [{width: 1920, height: 1080, Part: [{key: `/library/parts/30${n}/1700000000/file.jpg`, file: `/photos/made-up-${n}.jpg`, size: 1000}]}]});
			return json({MediaContainer: {size: 3, totalSize: 3, offset: 0, Metadata: [{key: '/library/sections/2/folder?parent=501', title: 'Made Up Album'}, photo(1), photo(2)]}});
		}
		if (path.indexOf('/library/sections/') === 0 && /\/folder$/.test(path)) {
			if (state.folderRescan && query.parent === '101') return empty(404);
			const root = fixture('folder_root.json');
			if (query.parent === '101' || query.parent === '901') {
				root.MediaContainer.Metadata = root.MediaContainer.Metadata.filter((e) => !/folder\?parent=/.test(e.key || ''));
				root.MediaContainer.size = root.MediaContainer.totalSize = root.MediaContainer.Metadata.length;
			}
			else if (state.folderRescan) root.MediaContainer.Metadata.forEach((e) => (e.key = (e.key || '').replace('parent=101', 'parent=901')));
			return json(root);
		}
		if (/^\/library\/parts\/\d+$/.test(path) && method === 'PUT') return empty(200);
		if (/^\/library\/parts\/4020\//.test(path)) {
			const bytes = readFileSync(CLIP);
			const range = /^bytes=(\d+)-(\d*)$/.exec(lower.range || '');
			if (range) {
				const from = Number(range[1]);
				const to = Math.min(bytes.length - 1, range[2] ? Number(range[2]) : bytes.length - 1);
				return {status: 206, headers: {'content-type': 'video/mp4', 'content-range': `bytes ${from}-${to}/${bytes.length}`, 'accept-ranges': 'bytes'}, body: bytes.subarray(from, to + 1)};
			}
			return {status: 200, headers: {'content-type': 'video/mp4', 'accept-ranges': 'bytes'}, body: bytes};
		}
		if (/^\/library\/parts\/4010\//.test(path)) {
			// The film's file: a few bytes stand for the Matroska file the HTML element cannot play anyway
			return {status: lower.range ? 206 : 200, headers: {'content-type': 'video/x-matroska', 'content-range': 'bytes 0-15/16'}, body: Buffer.alloc(16)};
		}
		if (/^\/library\/streams\/\d+$/.test(path)) return text(SRT, 'text/plain; charset=utf-8');
		if (path === '/photo/:/transcode') return {status: 200, headers: {'content-type': 'image/png'}, body: PNG};
		if (path === '/video/:/transcode/universal/decision') {
			return json({MediaContainer: {size: 1, generalDecisionCode: state.decision, transcodeDecisionCode: state.decision, transcodeDecisionText: 'Direct play not available; Conversion OK.'}});
		}
		if (path === '/video/:/transcode/universal/start.m3u8') return text('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=2000000\nsession/x/base/index.m3u8\n', 'application/vnd.apple.mpegurl');
		if (path === '/video/:/transcode/universal/stop') return empty(200);
		if (path === '/:/timeline') return json({MediaContainer: {size: 0}});
		return empty(404);
	}

	/** The PlexFetch of the unit tests; a down server, or the dead local address, fails as the network does */
	function asFetch() {
		return async (url, init = {}) => {
			if (init.signal?.aborted) throw Object.assign(new Error('aborted'), {name: 'AbortError'});
			// The scan of the home network: /identity at the server's address at home, the one request without a token
			if (state.lanAddress && !state.down && url.indexOf(`http://${state.lanAddress}:32400/identity`) === 0) {
				const sent = init.headers?.['X-Plex-Token'] || /X-Plex-Token=/.test(url);
				state.requests.push({method: init.method || 'GET', path: '/identity', query: {}, token: sent ? 'sent' : null, scheme: 'http', lan: true, carriedToken: !!sent});
				const identity = JSON.stringify(fixture('identity.json'));
				return {status: 200, headers: {get: (name) => (name.toLowerCase() === 'content-length' ? String(identity.length) : null)}, text: async () => identity};
			}
			if (state.down || url.indexOf(state.deadLocal) === 0 || url.indexOf('http://') === 0) {
				state.requests.push({method: init.method || 'GET', path: new URL(url).pathname, query: {}, token: null, scheme: url.split(':')[0], failed: true, carriedToken: !!(init.headers?.['X-Plex-Token'] || /X-Plex-Token=/.test(url))});
				throw new TypeError('Failed to fetch');
			}
			const answer = handle(init.method || 'GET', url, init.headers);
			const body = typeof answer.body === 'string' ? answer.body : Buffer.from(answer.body).toString('latin1');
			return {status: answer.status, headers: {get: (name) => (name.toLowerCase() === 'content-length' ? String(body.length) : answer.headers[name.toLowerCase()] ?? null)}, text: async () => body};
		};
	}

	/** The library rescanned: every film gets a new ratingKey, the old ones answer 404 (row B8) */
	function rescan() {
		state.films = madeUpFilms(state.films.length, 60000);
	}

	/** The server restarted: the transient tokens it gave are gone, the next one is another (made up) */
	function restart() {
		state.restarts += 1;
		state.transient = `fake-transient-token-r${state.restarts}`;
		return state.transient;
	}

	return {state, handle, asFetch, restart, rescan, requests: () => state.requests};
}

/** A throwaway certificate for 127.0.0.1, made by openssl in a new folder */
function certificate() {
	const dir = mkdtempSync(join(tmpdir(), 'fake-plex-cert-'));
	const key = join(dir, 'key.pem');
	const cert = join(dir, 'cert.pem');
	execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2', '-keyout', key, '-out', cert, '-subj', '/CN=127.0.0.1', '-addext', 'subjectAltName=IP:127.0.0.1'], {stdio: 'ignore'});
	return {key: readFileSync(key), cert: readFileSync(cert)};
}

/** The fake over HTTPS on 127.0.0.1: {url, deadLocal, fake, close} */
async function startFakePlex(options = {}) {
	const https = require('node:https');
	const net = require('node:net');
	// A port that answers nothing: taken then closed
	const deadPort = await new Promise((done) => {
		const s = net.createServer();
		s.listen(0, '127.0.0.1', () => {
			const {port} = s.address();
			s.close(() => done(port));
		});
	});
	const fake = createFakePlex({...options, deadLocal: `https://127.0.0.1:${deadPort}`});
	const server = https.createServer(certificate(), (req, res) => {
		const cors = {'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': 'GET, POST, PUT, OPTIONS'};
		if (req.method === 'OPTIONS') {
			res.writeHead(204, cors);
			res.end();
			return;
		}
		const chunks = [];
		req.on('data', (chunk) => chunks.push(chunk));
		req.on('end', () => {
			if (fake.state.down) {
				req.socket.destroy();
				return;
			}
			const answer = fake.handle(req.method, req.url, req.headers);
			res.writeHead(answer.status, {...cors, ...answer.headers});
			res.end(answer.body);
		});
	});
	await new Promise((done) => server.listen(0, '127.0.0.1', done));
	const url = `https://127.0.0.1:${server.address().port}`;
	fake.state.base = url;
	return {url, deadLocal: fake.state.deadLocal, fake, close: () => new Promise((done) => server.close(() => done()))};
}

module.exports = {MACHINE_ID, ACCOUNT_TOKEN, SERVER_TOKEN, TRANSIENT_TOKEN, PIN_CODE, FILM_MKV, FILM_MP4, FILM_EXTRA, PUBLIC_ADDRESS, SHOW, SEASON, EPISODE, madeUpFilms, createFakePlex, startFakePlex};
