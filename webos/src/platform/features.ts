// Immuch360: what the TV offers beyond a web page. On webOS the app's JS service listens on the network (the phone
// sign in) and reads shares, Plex and cameras (the media bridge). The Samsung version has no such service, so the
// phone sign in, the shares and the cameras are not offered there: a Samsung app could reach some of them otherwise
// (WebDAV over HTTP, sockets through Samsung's WebAssembly extension, a web service with a partner certificate), which
// is left for later (design notes of 23 October 2026, section 6). Plex is offered on Samsung through the page's own
// requests (plexDirect, study of 29 November 2026). The package the Samsung store gets is told apart from the one
// published on GitHub by a mark tizen/tools/build-wgt.mjs --store writes into its index.html (packageBuild): the same
// bundle, one field apart (videoTurnByHand).

import {platform, type Platform} from './detect';

/** The meta tag of index.html that names the package's build: absent in every package but the Samsung store one */
export const BUILD_META_NAME = 'immuch360-build';
/** Its content in the package for the Samsung store (immuch360-tizen.yml dispatched with "store") */
export const SAMSUNG_STORE_BUILD = 'samsung-store';

/** What can find the meta tag: the page's document, or a stand in */
export interface BuildMetaSource {
	querySelector(selector: string): {getAttribute(name: string): string | null} | null;
}

/** The build index.html names (SAMSUNG_STORE_BUILD for the Samsung store package), null for every other package */
export function packageBuild(source: BuildMetaSource | undefined = typeof document === 'undefined' ? undefined : document): string | null {
	const meta = source?.querySelector(`meta[name="${BUILD_META_NAME}"]`);
	return meta?.getAttribute('content') || null;
}

export interface Features {
	/** The phone sign in and the sign in page for the phone's browser: the TV listens for the phone */
	phonePairing: boolean;
	/** The "Network shares" page: SMB, WebDAV and DLNA shares, Plex and Tapo cameras through the media bridge */
	sources: boolean;
	/** The app holds the screen saver while a video plays (webOS keeps a playing video awake by itself) */
	holdScreenSaverForVideo: boolean;
	/** Back on the first screen closes the app, as Samsung's apps do (webOS asks with its own dialog) */
	exitOnRootBack: boolean;
	/**
	 * Back on a page of the rail other than Photos goes to Photos before it leaves the app (LG's self checklist, item
	 * 37). webOS; a Samsung TV closes the app from any page of the rail (exitOnRootBack). On both TVs Back with a popup
	 * open closes the popup only (src/hooks/useWebOSKeys.ts).
	 */
	railBackToPhotos: boolean;
	/**
	 * The viewer's video pauses when the app is hidden (Samsung: "your application must handle multitasking"). webOS
	 * suspends a hidden app by itself and keeps its behaviour.
	 */
	pauseVideoWhenHidden: boolean;
	/** The most pixels a full-size picture may have on this TV, null to follow the engine (photoSize.ts) */
	fullsizePixelCap: number | null;
	/**
	 * The WebGL video test of the About page also runs once, a few seconds after the start, so that the viewer knows
	 * before a 360° video opens whether this TV hands video frames to WebGL (src/immuch360/video/session.ts). Samsung,
	 * whose S90C gives black frames; webOS runs the test on the About page only, as before.
	 */
	probeVideoFramesAtStart: boolean;
	/**
	 * The viewer turns a video filmed upright whose frames the player shows as stored, on their side (issue 17,
	 * src/immuch360/video/orientation.ts). Samsung, whose video element leaves the file's rotation flag out; webOS
	 * leaves it to its player, as before. A turn chosen with the viewer's "Turn the picture" button applies everywhere.
	 */
	turnSidewaysVideo: boolean;
	/**
	 * Whether the size the player reports (videoWidth, videoHeight) tells that it turned the frames itself. webOS and
	 * browsers; a Samsung TV reports the turned size while it draws the frames on their side (issue 17, "player
	 * 2160 x 3840" for a 3840 x 2160 file), so there the reported size is not trusted (src/immuch360/video/orientation.ts).
	 */
	reportedVideoSizeTellsTurn: boolean;
	/**
	 * A video that needs a turn plays through Samsung's AVPlay player, which turns it with its own rotation setting: the
	 * video element of a Samsung TV ignores the turn the page gives it (issue 17, src/immuch360/video/avplayEngine.ts).
	 * Samsung, when the TV has AVPlay; webOS and browsers keep the video element for every video.
	 */
	avplayForTurn: boolean;
	/**
	 * A video filmed upright plays from the stream the Immich server converts while it plays, when the server offers it:
	 * the server turns the frames, which neither player of a Samsung TV does on every model (issue 17,
	 * src/immuch360/video/realtime.ts). Samsung; webOS turns such a video itself and keeps its player.
	 */
	serverTurnsVideo: boolean;
	/**
	 * A playing video offers "Turn the picture" (and "Fit the picture" where the proportions differ) in its top bar, which
	 * Up opens, the yellow and blue keys turn it, and a turn chosen so is kept for the video with a notice
	 * (src/immuch360/video/turnChoice.ts). Every TV, but the package of the Samsung store: its texts describe no turn of a
	 * video, since Samsung's AVPlay does not turn the picture on every model (issue 17); there Up opens no bar on a
	 * video, the yellow and blue keys leave it alone, a turn chosen in another package is not applied, and the turn the
	 * app gives an upright video by itself (turnSidewaysVideo, avplayForTurn) stays.
	 */
	videoTurnByHand: boolean;
	/**
	 * The "Network shares" page holds the app's own Plex, which the page talks to itself (src/immuch360/plex/): sign in
	 * with the code of plex.tv/link, the libraries, films, shows, the film page and the player. Samsung, where no
	 * service runs beside the page; webOS keeps its shares, Plex and cameras of the media bridge (sources).
	 */
	plexDirect: boolean;
}

/**
 * 4032 x 3024, a 12 MP phone photo: 49 MB once decoded. Samsung gives an app installed for tests at most 120 MB
 * ("Applications installed through the Tizen Studio for testing can use a maximum 120 MB of memory").
 */
export const TIZEN_FULLSIZE_MAX_PIXELS = 12192768;

export function features(on: Platform = platform(), build: string | null = packageBuild()): Features {
	if (on === 'tizen') {
		return {
			phonePairing: false,
			sources: false,
			holdScreenSaverForVideo: true,
			exitOnRootBack: true,
			railBackToPhotos: false,
			pauseVideoWhenHidden: true,
			fullsizePixelCap: TIZEN_FULLSIZE_MAX_PIXELS,
			probeVideoFramesAtStart: true,
			turnSidewaysVideo: true,
			reportedVideoSizeTellsTurn: false,
			avplayForTurn: true,
			serverTurnsVideo: true,
			videoTurnByHand: build !== SAMSUNG_STORE_BUILD,
			plexDirect: true,
		};
	}
	// webOS, and a browser in development, where service/dev.js stands in for the service
	return {
		phonePairing: true,
		sources: true,
		holdScreenSaverForVideo: false,
		exitOnRootBack: false,
		railBackToPhotos: true,
		pauseVideoWhenHidden: false,
		fullsizePixelCap: null,
		probeVideoFramesAtStart: false,
		turnSidewaysVideo: false,
		reportedVideoSizeTellsTurn: true,
		avplayForTurn: false,
		serverTurnsVideo: false,
		videoTurnByHand: true,
		plexDirect: false,
	};
}
