// Immuch360: the real-time transcoding of an Immich server (3.0.0 and later), for the viewer and the About page
// (src/immuch360/video/realtime.ts): whether the server offers it, and the requests of its HLS stream.

import {APIError, type APIClient} from './client';
import type {RealtimeOffer, RealtimeSource} from '../immuch360/video/realtime';

/** An answer of the server serves for this long */
export const REALTIME_ANSWER_MS = 60000;

export class ImmichRealtime implements RealtimeSource {
	private answer: RealtimeOffer | null = null;
	private answeredAt = 0;
	private asking: Promise<RealtimeOffer> | null = null;

	constructor(private readonly client: APIClient) {}

	known(): RealtimeOffer | null {
		return this.answer;
	}

	offer(fresh = false): Promise<RealtimeOffer> {
		if (this.asking) return this.asking;
		if (!fresh && this.answer !== null && this.answer !== 'unknown' && Date.now() - this.answeredAt < REALTIME_ANSWER_MS) return Promise.resolve(this.answer);
		this.asking = this.client.fetch<{realtimeTranscoding?: unknown}>('/server/features').then(
			({realtimeTranscoding}) => this.answered(typeof realtimeTranscoding === 'boolean' ? (realtimeTranscoding ? 'on' : 'off') : 'absent'),
			(error: unknown) => this.answered(error instanceof APIError && error.status === 404 ? 'absent' : 'unknown')
		);
		return this.asking;
	}

	private answered(offer: RealtimeOffer): RealtimeOffer {
		this.answer = offer;
		this.answeredAt = Date.now();
		this.asking = null;
		return offer;
	}

	playlistUrl(assetId: string): string {
		return this.client.getRealtimePlaylistUrl(assetId);
	}

	authorize(url: string): string {
		return this.client.authorizeMediaUrl(url);
	}

	end(assetId: string, sessionId: string): void {
		void this.client.endRealtimeSession(assetId, sessionId);
	}
}
