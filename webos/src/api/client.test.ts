// Immuch360: the requests of the API client end within 15 s and say why they failed (src/api/network.ts)
import {APIClient, APIError} from './client';
import {AuthMethod} from './types';

const client = () => new APIClient({method: AuthMethod.API_KEY, baseUrl: 'http://immich.local:2283', apiKey: 'key'});
const setOnline = (value: boolean) => Object.defineProperty(window.navigator, 'onLine', {value, configurable: true});

describe('APIClient requests without an answer', () => {
	const realFetch = global.fetch;
	afterEach(() => {
		global.fetch = realFetch;
		setOnline(true);
		jest.useRealTimers();
	});

	test('a server that never answers fails after 15 s with the timeout cause', async () => {
		jest.useFakeTimers();
		const signals: AbortSignal[] = [];
		global.fetch = jest.fn((_url: RequestInfo | URL, init?: RequestInit) => {
			if (init?.signal) signals.push(init.signal);
			return new Promise<Response>(() => {});
		}) as typeof fetch;
		const settled = client()
			.fetch('/users/me')
			.catch((error: unknown) => error);
		await jest.advanceTimersByTimeAsync(14999);
		expect(signals[0]?.aborted).toBe(false);
		await jest.advanceTimersByTimeAsync(1);
		expect(await settled).toMatchObject({name: 'APIError', kind: 'timeout', status: undefined});
		expect(signals[0]?.aborted).toBe(true);
	});

	test('a server that answers the no-cors probe but not the request refuses the app: cors', async () => {
		global.fetch = jest.fn((_url: RequestInfo | URL, init?: RequestInit) =>
			init?.mode === 'no-cors' ? Promise.resolve({type: 'opaque'} as Response) : Promise.reject(new TypeError('Failed to fetch'))
		) as typeof fetch;
		await expect(client().fetch('/users/me')).rejects.toMatchObject({kind: 'cors'});
		const probe = (global.fetch as jest.Mock).mock.calls.find(([, init]) => init?.mode === 'no-cors');
		expect(probe[0]).toBe('http://immich.local:2283/api/server/ping');
	});

	test('nothing answers at all: unreachable', async () => {
		global.fetch = jest.fn(() => Promise.reject(new TypeError('Failed to fetch'))) as typeof fetch;
		await expect(client().fetch('/users/me')).rejects.toMatchObject({kind: 'unreachable'});
	});

	test('the TV is offline: offline, without a probe', async () => {
		setOnline(false);
		global.fetch = jest.fn(() => Promise.reject(new TypeError('Failed to fetch'))) as typeof fetch;
		await expect(client().fetch('/users/me')).rejects.toMatchObject({kind: 'offline'});
		expect(global.fetch).toHaveBeenCalledTimes(1);
	});

	test('an HTTP error keeps its status and has no cause', async () => {
		global.fetch = jest.fn(() => Promise.resolve({ok: false, status: 401, statusText: 'Unauthorized'} as Response)) as typeof fetch;
		const error = await client().fetch('/users/me').catch((e: unknown) => e);
		expect(error).toBeInstanceOf(APIError);
		expect((error as APIError).status).toBe(401);
		expect((error as APIError).kind).toBeUndefined();
	});

	test("the caller's abort is passed on as it is", async () => {
		global.fetch = jest.fn(
			(_url: RequestInfo | URL, init?: RequestInit) =>
				new Promise<Response>((_resolve, reject) => {
					init?.signal?.addEventListener('abort', () => reject(Object.assign(new Error('aborted'), {name: 'AbortError'})));
				})
		) as typeof fetch;
		const controller = new AbortController();
		const pending = client().fetch('/timeline/bucket', {signal: controller.signal});
		controller.abort();
		await expect(pending).rejects.toMatchObject({name: 'AbortError'});
	});

	test('media bytes: the limit holds until the answer, not for the whole download', async () => {
		jest.useFakeTimers();
		global.fetch = jest.fn(() =>
			Promise.resolve({
				ok: true,
				status: 200,
				arrayBuffer: () => new Promise<ArrayBuffer>((resolve) => setTimeout(() => resolve(new ArrayBuffer(4)), 30000)),
			} as unknown as Response)
		) as typeof fetch;
		const pending = client().fetchMediaBytes('http://immich.local:2283/api/assets/a/thumbnail?apiKey=key');
		await jest.advanceTimersByTimeAsync(30000);
		await expect(pending).resolves.toBeInstanceOf(ArrayBuffer);
	});
	// R12 of the review: the 15 s are for the answer; a slow body on a remote link has BODY_TIMEOUT_MS
	test('a JSON answer whose body is slow: the 15 s stop at the answer, the body has 60 s', async () => {
		jest.useFakeTimers();
		const answer = (bodyMs: number) =>
			jest.fn(() =>
				Promise.resolve({
					ok: true,
					status: 200,
					statusText: 'OK',
					text: () => new Promise<string>((resolve) => setTimeout(() => resolve('{"months":12}'), bodyMs)),
				} as unknown as Response)
			) as typeof fetch;
		global.fetch = answer(30000);
		const slow = client().fetch<{months: number}>('/timeline/buckets');
		await jest.advanceTimersByTimeAsync(30000);
		await expect(slow).resolves.toEqual({months: 12});

		global.fetch = answer(10 * 60000);
		const stalled = client()
			.fetch('/timeline/buckets')
			.catch((error: unknown) => error);
		await jest.advanceTimersByTimeAsync(59999);
		let done = false;
		void stalled.then(() => {
			done = true;
		});
		await jest.advanceTimersByTimeAsync(0);
		expect(done).toBe(false);
		await jest.advanceTimersByTimeAsync(1);
		expect(await stalled).toMatchObject({name: 'APIError', kind: 'timeout'});
	});

	test('a web page at the address (not JSON) reads as a server that cannot be reached there', async () => {
		global.fetch = jest.fn(() => Promise.resolve({ok: true, status: 200, statusText: 'OK', text: () => Promise.resolve('<html>router</html>')} as Response)) as typeof fetch;
		await expect(client().fetch('/users/me')).rejects.toMatchObject({name: 'APIError', kind: 'unreachable'});
	});
});

// Immuch360: the head of an original, for the packet of a panorama made on a computer (src/immuch360/sphere/generated.ts)
describe('APIClient head of a media file', () => {
	const realFetch = global.fetch;
	afterEach(() => {
		global.fetch = realFetch;
	});

	/** An answer whose body comes in [chunks], recording what the client did with it */
	const streamed = (chunks: number[]) => {
		const seen = {reads: 0, cancelled: false, headers: undefined as HeadersInit | undefined, url: ''};
		global.fetch = jest.fn((url: RequestInfo | URL, init?: RequestInit) => {
			seen.url = String(url);
			seen.headers = init?.headers;
			let next = 0;
			const reader = {
				read: () => {
					seen.reads++;
					const size = chunks[next++];
					return Promise.resolve(size === undefined ? {done: true, value: undefined} : {done: false, value: new Uint8Array(size).fill(next)});
				},
				cancel: () => {
					seen.cancelled = true;
					return Promise.resolve();
				},
			};
			return Promise.resolve({ok: true, status: 200, body: {getReader: () => reader}} as unknown as Response);
		}) as typeof fetch;
		return seen;
	};

	test('reads the first bytes asked for, then lets the rest go, with no header that would need a preflight', async () => {
		const seen = streamed([100000, 100000, 100000]);
		const url = client().getOriginalUrl('a1');
		expect(url).toBe('http://immich.local:2283/api/assets/a1/original?apiKey=key');
		const head = await client().fetchMediaHead(url, 131072);
		expect(head?.length).toBe(131072);
		expect(head?.[0]).toBe(1);
		expect(head?.[131071]).toBe(2);
		expect(seen.reads).toBe(2);
		expect(seen.cancelled).toBe(true);
		expect(seen.headers).toBeUndefined();
	});

	test('a short file gives what it has; an error, no body to read as it comes, or a failure give null', async () => {
		streamed([5000]);
		expect((await client().fetchMediaHead('http://x/a', 131072))?.length).toBe(5000);
		global.fetch = jest.fn(() => Promise.resolve({ok: false, status: 404} as Response)) as typeof fetch;
		expect(await client().fetchMediaHead('http://x/a', 131072)).toBeNull();
		global.fetch = jest.fn(() => Promise.resolve({ok: true, status: 200, body: null} as unknown as Response)) as typeof fetch;
		expect(await client().fetchMediaHead('http://x/a', 131072)).toBeNull();
		global.fetch = jest.fn(() => Promise.reject(new TypeError('Failed to fetch'))) as typeof fetch;
		expect(await client().fetchMediaHead('http://x/a', 131072)).toBeNull();
	});

	// Chromium 53 (webOS 4): the AbortController of src/polyfills.ts, whose signal fetch does not listen to
	describe('on an engine whose fetch ignores the signal', () => {
		afterEach(() => {
			jest.useRealTimers();
		});

		test('a server that never answers gives null at the time limit', async () => {
			jest.useFakeTimers();
			global.fetch = jest.fn(() => new Promise<Response>(() => {})) as typeof fetch;
			let result: Uint8Array | null | undefined;
			void client()
				.fetchMediaHead('http://x/a', 131072, undefined, 50)
				.then((head) => {
					result = head;
				});
			await jest.advanceTimersByTimeAsync(49);
			expect(result).toBeUndefined();
			await jest.advanceTimersByTimeAsync(1);
			expect(result).toBeNull();
		});

		test('an answer whose body stops coming gives null at the time limit, and its reader is let go', async () => {
			jest.useFakeTimers();
			let cancelled = false;
			const reader = {
				read: () => new Promise(() => {}),
				cancel: () => {
					cancelled = true;
					return Promise.resolve();
				},
			};
			global.fetch = jest.fn(() => Promise.resolve({ok: true, status: 200, body: {getReader: () => reader}} as unknown as Response)) as typeof fetch;
			let result: Uint8Array | null | undefined;
			void client()
				.fetchMediaHead('http://x/a', 131072, undefined, 50)
				.then((head) => {
					result = head;
				});
			await jest.advanceTimersByTimeAsync(50);
			expect(result).toBeNull();
			expect(cancelled).toBe(true);
		});

		test('the viewer that closes gets null at once', async () => {
			global.fetch = jest.fn(() => new Promise<Response>(() => {})) as typeof fetch;
			const controller = new AbortController();
			const head = client().fetchMediaHead('http://x/a', 131072, controller.signal, 60000);
			controller.abort();
			expect(await head).toBeNull();
		});
	});
});
