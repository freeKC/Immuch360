// Immuch360: the viewer's side of realtime.ts: the server's word on its real-time conversion, for the video on screen
import {useEffect, useState} from 'react';
import {REALTIME_OFFER_MAX_MS, type RealtimeOffer, type RealtimeSource} from './realtime';

/**
 * What the server offers for the video assetId: undefined before its answer, which is then kept for the video (a later
 * change concerns the next one, never one that plays). late: the answer did not come within REALTIME_OFFER_MAX_MS.
 * Nothing is asked without a source (a share) or a video.
 */
export function useRealtimeOffer(source: RealtimeSource | undefined, assetId: string | undefined): {offer: RealtimeOffer | undefined; late: boolean} {
	const [answer, setAnswer] = useState<{assetId: string; offer: RealtimeOffer} | null>(null);
	const [lateFor, setLateFor] = useState<string | null>(null);

	useEffect(() => {
		if (!source || !assetId) return undefined;
		let live = true;
		const timer = window.setTimeout(() => setLateFor(assetId), REALTIME_OFFER_MAX_MS);
		void source.offer().then((offer) => {
			if (!live) return;
			window.clearTimeout(timer);
			setAnswer({assetId, offer});
		});
		return () => {
			live = false;
			window.clearTimeout(timer);
		};
	}, [source, assetId]);

	if (!source) return {offer: 'absent', late: false};
	return {offer: answer && answer.assetId === assetId ? answer.offer : undefined, late: lateFor === assetId};
}
