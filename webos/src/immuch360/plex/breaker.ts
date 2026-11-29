// Immuch360: the health of each Plex server as the TV sees it, a port of the Flutter app's PlexServerBreaker
// (mobile/lib/infrastructure/network/plex/plex_server_breaker.dart, release 46, the sleeping NAS of 11 November 2026).
//
// One breaker per server, shared by every request of the page to it (libraries, films, posters' token, tracks,
// timeline reports). After THRESHOLD network failures in a row (refused, reset, no answer in time) it opens: requests
// fail at once without touching the network, but for one probe at a time, let through after a wait that doubles from
// FIRST_PROBE_MS up to MAX_PROBE_MS. While open, a timer sends that probe by itself (onProbe, /identity), so that the
// screens saying "The Plex server stopped answering" come back alone; it stops PROBE_FOR_MS after the last request, so
// a TV left on the error page does not ask all night. Retry lets one probe through at once (probeNow).
//
// It also remembers whether the server answered in this run of the app (everReached): a failure then is a server that
// stopped, never a reason to tell the user to set up remote access.

export const BREAKER_THRESHOLD = 3;
export const BREAKER_FIRST_PROBE_MS = 2000;
export const BREAKER_MAX_PROBE_MS = 30000;
export const BREAKER_PROBE_FOR_MS = 10 * 60 * 1000;

export interface BreakerClock {
	now: () => number;
	setTimeout: (run: () => void, ms: number) => unknown;
	clearTimeout: (handle: unknown) => void;
}

const realClock: BreakerClock = {
	now: () => Date.now(),
	setTimeout: (run, ms) => setTimeout(run, ms),
	clearTimeout: (handle) => clearTimeout(handle as ReturnType<typeof setTimeout>),
};

/** What admit() gives a request let through */
export interface BreakerPermit {
	isProbe: boolean;
}

export class PlexServerBreaker {
	private open = false;
	private failures = 0;
	private delay = 0;
	private nextProbe: number | null = null;
	private probing = false;
	private lastSuccess: number | null = null;
	private lastDemand = 0;
	private timer: unknown = null;
	private listeners = new Set<() => void>();
	/** The light request an open breaker sends by itself (the connection's /identity), null when none is set */
	onProbe: (() => Promise<unknown>) | null = null;

	constructor(private readonly clock: BreakerClock = realClock) {}

	get isOpen(): boolean {
		return this.open;
	}

	get everReached(): boolean {
		return this.lastSuccess !== null;
	}

	get failuresInARow(): number {
		return this.failures;
	}

	/** The wait before the next probe of an open breaker, 0 when one may go now or when closed */
	get retryInMs(): number {
		if (!this.open || this.nextProbe === null) return 0;
		return Math.max(0, this.nextProbe - this.clock.now());
	}

	subscribe(listener: () => void): () => void {
		this.listeners.add(listener);
		return () => this.listeners.delete(listener);
	}

	/** A permit for a request now, null when it must not go (open, and not the probe's turn) */
	admit(): BreakerPermit | null {
		this.lastDemand = this.clock.now();
		if (!this.open) return {isProbe: false};
		if (this.probing) return null;
		if (this.nextProbe !== null && this.clock.now() < this.nextProbe) return null;
		this.probing = true;
		return {isProbe: true};
	}

	/** The server answered, whatever it said (a 404 or a 401 is an answer): closes the breaker */
	answered(permit: BreakerPermit): void {
		this.lastSuccess = this.clock.now();
		this.failures = 0;
		if (permit.isProbe) this.probing = false;
		if (this.open) {
			this.open = false;
			this.probing = false;
			this.delay = 0;
			this.nextProbe = null;
			this.cancelTimer();
			this.notify();
		}
	}

	/** A request let through failed on the network */
	failed(permit: BreakerPermit): void {
		if (this.open) {
			if (!permit.isProbe) return;
			this.probing = false;
			this.failures += 1;
			this.delay = Math.min(this.delay * 2, BREAKER_MAX_PROBE_MS);
			this.nextProbe = this.clock.now() + this.delay;
			this.schedule();
			this.notify();
			return;
		}
		this.failures += 1;
		if (this.failures >= BREAKER_THRESHOLD) {
			this.open = true;
			this.probing = false;
			this.delay = BREAKER_FIRST_PROBE_MS;
			this.nextProbe = this.clock.now() + this.delay;
			this.schedule();
			this.notify();
		}
	}

	/** A request let through ended without telling anything of the server (cancelled by its page) */
	released(permit: BreakerPermit): void {
		if (permit.isProbe && this.open) {
			this.probing = false;
			this.schedule();
		}
	}

	/** Retry: the next request is the probe, at once */
	probeNow(): void {
		this.lastDemand = this.clock.now();
		if (!this.open) return;
		this.nextProbe = this.clock.now();
		this.schedule();
	}

	/** Back to the first state (a server removed and added again) */
	reset(): void {
		this.open = false;
		this.failures = 0;
		this.delay = 0;
		this.nextProbe = null;
		this.probing = false;
		this.lastSuccess = null;
		this.cancelTimer();
	}

	dispose(): void {
		this.cancelTimer();
		this.listeners.clear();
		this.onProbe = null;
	}

	private cancelTimer(): void {
		if (this.timer !== null) this.clock.clearTimeout(this.timer);
		this.timer = null;
	}

	private schedule(): void {
		this.cancelTimer();
		if (!this.onProbe) return;
		if (this.clock.now() - this.lastDemand > BREAKER_PROBE_FOR_MS) return;
		this.timer = this.clock.setTimeout(() => this.probeByItself(), this.retryInMs);
	}

	private probeByItself(): void {
		this.timer = null;
		const probe = this.onProbe;
		if (!this.open || !probe || this.probing) return;
		// Due now, whatever the clock says: a timer may fire a hair early
		this.nextProbe = this.clock.now();
		probe()
			.catch(() => undefined)
			.then(() => {
				if (this.open && !this.probing && this.timer === null) {
					this.nextProbe = this.clock.now() + this.delay;
					this.schedule();
				}
			});
	}

	private notify(): void {
		this.listeners.forEach((listener) => listener());
	}
}

const breakers = new Map<string, PlexServerBreaker>();

/** The breaker of the server of a source, made on first use */
export function breakerOf(sourceId: string): PlexServerBreaker {
	let breaker = breakers.get(sourceId);
	if (!breaker) {
		breaker = new PlexServerBreaker();
		breakers.set(sourceId, breaker);
	}
	return breaker;
}

/** Retry somewhere on the page: every open breaker lets one probe through at once */
export function probeAllNow(): void {
	breakers.forEach((breaker) => breaker.probeNow());
}

/** Forgets the breaker of a removed source (and every one, without an id: the tests) */
export function forgetBreaker(sourceId?: string): void {
	if (sourceId === undefined) {
		breakers.forEach((breaker) => breaker.dispose());
		breakers.clear();
		return;
	}
	breakers.get(sourceId)?.dispose();
	breakers.delete(sourceId);
}
