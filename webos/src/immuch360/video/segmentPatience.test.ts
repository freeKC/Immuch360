// Immuch360: a file of the stream that answers 404 or nothing (segmentPatience.ts), over a stand in of the loader of hls.js:
// the session is asked first, and the server is asked for the same file again while it lives
import {PATIENCE_MS, RETRY_GAP_MS, isWholeInit, patientLoader, playlistOf, type FileLoader, type SessionAnswer} from './segmentPatience';

const SEGMENT = 'http://nas/api/assets/v/video/stream/1d3f/5/seg_3.m4s';
type Handed = Parameters<FileLoader['load']>[2];
const stats = () => ({aborted: false, loaded: 0, total: 0, loading: {start: 0, first: 0, end: 0}});

let requests: {loader: Base; handed: Handed; url: string}[];
let log: string[];
let answers: SessionAnswer[];
let asked: string[];

class Base implements FileLoader {
	stats = stats();
	load(context: {url: string}, _settings: object, handed: Handed): void {
		if (this.stats.loading.start) throw new Error('Loader can only be used once.');
		this.stats.loading.start = 1000 + Date.now();
		requests.push({loader: this, handed, url: context.url});
	}
	abort(): void {}
	destroy(): void {
		log.push('destroyed');
	}
}
const load = (address = SEGMENT) => {
	const Loader = patientLoader(Base, {
		ask: (url) => {
			asked.push(playlistOf(url));
			return Promise.resolve(answers.shift() ?? 'alive');
		},
		onGone: () => log.push('gone'),
		onLate: (late) => log.push(`late ${late}`),
		onInit: () => log.push('init'),
		onGaveUp: () => log.push('gave up'),
	});
	const loader = new Loader({});
	const given = loader.stats;
	loader.load({url: address}, {timeout: 20000}, {
		onSuccess: (_response, told) => log.push(`success, waited ${told.loading.end - told.loading.start}, same stats ${told === given}`),
		onError: ({code}) => log.push(`error ${code}`),
		onTimeout: () => log.push('timeout'),
		onAbort: () => log.push('aborted'),
	});
	return loader;
};
const last = () => requests[requests.length - 1]!;
const settled = async () => {
	for (let i = 0; i < 5; i++) await Promise.resolve();
};
/** The server answers the last request after this long */
const answer = async (code: number, after: number, data?: ArrayBuffer) => {
	jest.advanceTimersByTime(after);
	const {loader, handed} = last();
	loader.stats.loading.first = loader.stats.loading.end = 1000 + Date.now();
	if (code === 200) handed.onSuccess({data}, loader.stats, {url: SEGMENT}, null);
	else handed.onError({code, text: ''}, {url: SEGMENT}, null, loader.stats);
	await settled();
	jest.advanceTimersByTime(0);
};
const told = () => log.filter((line) => line !== 'destroyed');

beforeEach(() => {
	jest.useFakeTimers();
	requests = [];
	log = [];
	answers = [];
	asked = [];
});
afterEach(() => jest.useRealTimers());

test('a file that comes at once: nothing is asked', async () => {
	load();
	await answer(200, 300);
	expect(told()).toEqual(['late false', 'success, waited 300, same stats true']);
	expect(asked).toEqual([]);
});

test('404 and the session lives: the same file again at once, the whole wait in the stats', async () => {
	load();
	await answer(404, 15000);
	await answer(404, 15000);
	await answer(200, 4000);
	expect(asked).toEqual(Array(2).fill('http://nas/api/assets/v/video/stream/1d3f/5/playlist.m3u8'));
	// Each with an address of its own: a cache may keep what came for the first
	expect(requests.map(({url}) => url)).toEqual([SEGMENT, `${SEGMENT}?again=2`, `${SEGMENT}?again=3`]);
	expect(told()).toEqual(['late true', 'late true', 'success, waited 34000, same stats true']);
});

const box = (type: string, size: number, given = size) => {
	const bytes = new Uint8Array(given);
	new DataView(bytes.buffer).setUint32(0, size);
	for (let i = 0; i < 4; i++) bytes[4 + i] = type.charCodeAt(i);
	return bytes;
};
const file = (...boxes: Uint8Array[]) => {
	const bytes = new Uint8Array(boxes.reduce((sum, b) => sum + b.length, 0));
	let at = 0;
	for (const b of boxes) {
		bytes.set(b, at);
		at += b.length;
	}
	return bytes.buffer;
};

test('an init file cut short, as it comes before the first segment is made: asked again until it is whole', async () => {
	const url = SEGMENT.replace('seg_3.m4s', 'init.mp4');
	load(url);
	await answer(404, 15000);
	await answer(200, 0, file(box('ftyp', 28)));
	expect(requests).toHaveLength(2);
	jest.advanceTimersByTime(RETRY_GAP_MS);
	expect(requests[2]!.url).toBe(`${url}?again=3`);
	await answer(200, 0, file(box('ftyp', 28), box('moov', 900)));
	expect(told()).toEqual(['late true', 'late true', 'init', 'success, waited 17000, same stats true']);
	// That file tells by itself that the session lives
	expect(asked).toHaveLength(1);
});

test('what a whole init file is', () => {
	expect(isWholeInit(file(box('ftyp', 28), box('moov', 900)))).toBe(true);
	expect(isWholeInit(file(box('ftyp', 28), box('moov', 900, 300)))).toBe(false);
	expect(isWholeInit(file(box('ftyp', 28)))).toBe(false);
	expect(isWholeInit(file(box('ftyp', 0, 28)))).toBe(false);
	expect(isWholeInit(new ArrayBuffer(0))).toBe(false);
});

test('404 and the session is gone: said once, hls.js hears nothing and the file is not asked for again', async () => {
	answers = ['gone'];
	load();
	await answer(404, 10);
	jest.advanceTimersByTime(60000);
	expect(told()).toEqual(['gone']);
	expect(requests).toHaveLength(1);
});

test('three waits of 15 s: it gives up, about 45 s in all', async () => {
	load();
	for (let i = 0; i < 3; i++) await answer(404, 14900);
	expect(told()).toEqual(['late true', 'late true', 'gave up']);
	jest.advanceTimersByTime(60000);
	expect(requests).toHaveLength(3);
	expect(PATIENCE_MS).toBeLessThan(3 * 15000);
});

test('a 404 at once: the next request waits a little, within the same time', async () => {
	load();
	await answer(404, 0);
	expect(requests).toHaveLength(1);
	jest.advanceTimersByTime(RETRY_GAP_MS);
	expect(requests).toHaveLength(2);
	for (let i = 0; i < 40 && !log.includes('gave up'); i++) await answer(404, RETRY_GAP_MS);
	expect(told().slice(-1)).toEqual(['gave up']);
	expect(requests.length).toBeLessThan(25);
});

test('the playlist does not answer either: a 404 is asked again, a timeout is for hls.js', async () => {
	answers = ['unknown', 'unknown'];
	load();
	await answer(404, 15000);
	expect(requests).toHaveLength(2);
	last().handed.onTimeout(last().loader.stats, {url: SEGMENT}, null);
	await settled();
	expect(told()).toEqual(['timeout']);
});

test('no answer in time: the session lives and the file is asked again; one that began to come is for hls.js', async () => {
	load();
	jest.advanceTimersByTime(20000);
	last().handed.onTimeout(last().loader.stats, {url: SEGMENT}, null);
	await settled();
	jest.advanceTimersByTime(0);
	expect(requests).toHaveLength(2);
	expect(told()).toEqual(['late true']);
	last().loader.stats.loading.first = 5;
	last().handed.onTimeout(last().loader.stats, {url: SEGMENT}, null);
	expect(told()).toEqual(['late true', 'timeout']);
});

test('any other error is for hls.js', async () => {
	load();
	await answer(503, 100);
	expect(told()).toEqual(['error 503']);
	expect(asked).toEqual([]);
});

test('a jump elsewhere while it waits: told as an abort, nothing more is asked or said', async () => {
	answers = ['alive', 'gone'];
	const loader = load();
	await answer(404, 0);
	loader.abort();
	jest.advanceTimersByTime(60000);
	expect(requests).toHaveLength(1);
	expect(told()).toEqual(['late true', 'aborted']);
	expect(loader.stats.aborted).toBe(true);

	log = [];
	const closed = load();
	last().handed.onError({code: 404, text: ''}, {url: SEGMENT}, null, last().loader.stats);
	closed.destroy();
	await settled();
	expect(told()).toEqual([]);
});
