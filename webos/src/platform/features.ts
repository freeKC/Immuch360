// Immuch360: what the TV offers beyond a web page. On webOS the app's JS service listens on the network (the phone
// sign in) and reads shares, Plex and cameras (the media bridge). The Samsung version has no such service, so the
// phone sign in, the shares and the cameras are not offered there: a Samsung app could reach some of them otherwise
// (WebDAV over HTTP, sockets through Samsung's WebAssembly extension, a web service with a partner certificate), which
// is left for later (design notes of 23 October 2026, section 6). Plex is offered on Samsung through the page's own
// requests (plexDirect, study of 29 November 2026).

import {platform, type Platform} from './detect';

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

export function features(on: Platform = platform()): Features {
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
		plexDirect: false,
	};
}
