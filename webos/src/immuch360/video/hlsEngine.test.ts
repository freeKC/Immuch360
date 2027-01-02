// Immuch360: which variant the stream goes on with (hlsEngine.ts), on the real hls.js: a server that was late with a file
// keeps the variant it converts, where another one in time but slow steps down
import Hls from 'hls.js/light';
import {openStreamPlayer} from './hlsEngine';
import type {StreamPlayerEvents} from './realtimeSession';
import type {Patience} from './segmentPatience';

let mockPatience: Patience;
jest.mock('./segmentPatience', () => ({
	...jest.requireActual('./segmentPatience'),
	patientLoader: (Base: unknown, patience: Patience) => {
		mockPatience = patience;
		return Base;
	},
}));

const events = (): StreamPlayerEvents => ({onPlaylist: jest.fn(), onInit: jest.fn(), onSegment: jest.fn(), onVariant: jest.fn(), onGone: jest.fn(), onLate: jest.fn(), onGaveUp: jest.fn(), onError: jest.fn()});
const abr = Hls.DefaultConfig.abrController.prototype;
let hls: Hls;
let given: StreamPlayerEvents;

beforeEach(() => {
	jest.spyOn(Hls.prototype, 'loadSource').mockImplementation(function (this: Hls) {
		hls = this; // eslint-disable-line @typescript-eslint/no-this-alias
	});
	jest.spyOn(Hls.prototype, 'attachMedia').mockImplementation(() => undefined);
	const level = {loadError: 0, fragmentError: 0};
	jest.spyOn(Hls.prototype, 'levels', 'get').mockReturnValue([level, level] as unknown as Hls['levels']);
	// The choice of hls.js alone: the smaller variant
	jest.spyOn(abr, 'nextAutoLevel', 'get').mockReturnValue(0);
	jest.spyOn(abr as unknown as {onFragLoaded(): void}, 'onFragLoaded').mockImplementation(() => undefined);
	given = events();
	openStreamPlayer(document.createElement('video'), 'http://nas/main.m3u8', (url) => url, given);
});
afterEach(() => {
	hls.destroy();
	jest.restoreAllMocks();
});

/** A segment of 2 s of the larger variant, which took this long */
const segment = (sn: number, ms: number) => {
	const frag = {sn, level: 1, duration: 2, stats: {loading: {start: 1000, first: 900 + ms, end: 1000 + ms}}};
	(hls as unknown as {abrController: {onFragLoaded(event: string, data: unknown): void}}).abrController.onFragLoaded('hlsFragLoaded', {frag});
};

test('the segments come in time: the variant is kept; slower than they play: the smaller one', () => {
	segment(3, 300);
	segment(4, 1500);
	expect(hls.nextAutoLevel).toBe(1);
	segment(5, 4000);
	expect(hls.nextAutoLevel).toBe(0);
});

test('a server that was late with a file: the variant is kept, its conversion under way too', () => {
	segment(3, 300);
	mockPatience.onLate(true);
	expect(given.onLate).toHaveBeenCalledWith(true);
	segment(4, 4000);
	expect(hls.nextAutoLevel).toBe(1);
});

test('a file that came in time is no late server; the init file is told to the session', () => {
	segment(3, 300);
	mockPatience.onLate(false);
	mockPatience.onInit();
	expect(given.onInit).toHaveBeenCalledTimes(1);
	segment(4, 4000);
	expect(hls.nextAutoLevel).toBe(0);
});
