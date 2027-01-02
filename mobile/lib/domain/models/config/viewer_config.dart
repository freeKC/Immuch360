import 'package:flutter/foundation.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/desktop/spatial/viewer_position.dart';
import 'package:immich_mobile/domain/models/film_player_preference.dart';
import 'package:immich_mobile/domain/models/headset_slideshow_look.dart';
import 'package:immich_mobile/domain/models/realtime_conversion.dart';

part 'viewer_config.freezed.dart';

@freezed
abstract class ViewerConfig with _$ViewerConfig {
  const factory ViewerConfig({
    @Default(true) bool loopVideo,

    /// The Looping setting of a TV (Android TV, Google TV), off by default: a film ends there, and left and right go to
    /// the next item. Its own key, so that the default of the phones stays on (see loopVideoProvider).
    @Default(false) bool loopVideoOnTv,

    /// "Remember where I stopped": a video longer than [resumeMinMinutes] minutes, a film, starts where it was left, its
    /// tile shows how much of it was watched, and it plays once whatever Looping says; a shorter one always starts from
    /// the beginning (see WatchRule). On by default, the lab rule (Settings, Asset Viewer, Videos turns it off)
    @Default(true) bool resumeVideos,

    /// The threshold of [resumeVideos], in minutes, which a film is longer than: 10 by default, 0 for every video
    @Default(10) int resumeMinMinutes,
    @Default(false) bool loadOriginalVideo,
    @Default(true) bool autoPlayVideo,
    @Default(false) bool tapToNavigate,

    /// With the remote control layout (a TV), the date and time of a photo at the bottom left of the viewer, shown with
    /// its controls, rather than over the top centre of the photo; on by default (Settings, Asset Viewer, Photos)
    @Default(true) bool tvShowDateTime,

    /// Experimental Spatial 2.5D player for stereoscopic videos on phones, on by default (Settings, Asset Viewer,
    /// Videos turns it off)
    @Default(true) bool spatial25d,

    /// Immuch360 Desktop, Spatial 2.5D of the 3D photos (release 53): what moves the view, null until the user picks
    /// one (the mouse then; the head tracker of the webcam is another lot). See lib/desktop/spatial/viewer_position.dart
    ViewerPositionKind? spatialMoveWith,

    /// Immuch360 Desktop, Spatial 2.5D: how far the view moves, in percent of the default (25 to 200)
    @Default(100) int spatialSensitivity,

    /// Immuch360 Desktop, Spatial 2.5D: the view moves the other way
    @Default(false) bool spatialReverse,

    /// Experimental: a raw 360° video whose camera recorded its motion (the gyroscope of an Insta360, CORI and GRAV of a
    /// GoPro, the attitude of a DJI Osmo 360) plays stabilised, the horizon level and the shake gone, the view following
    /// the road (issue 14). On by default, the lab rule (Settings, Asset Viewer, Videos, and the switch of the 360°
    /// player, turn it off); the Android phones, tablets and TVs apply it
    @Default(true) bool stabilizeVideos,

    /// The gyroscope of the 360° viewers of the phones and tablets: on, turning the device turns the view and drags add
    /// to it; off, touch alone turns it. One choice for the 360° photo viewer and the 360° video player (issue 20), the
    /// last one made in either; off by default, as the photo viewer always opened
    @Default(false) bool panoramaGyroscope,

    /// Meta Quest immersive viewer: the right thumbstick turns 360° photos and videos the other way. Off by default,
    /// the view then turns the way the stick is pushed, as in most headset apps (Settings, Asset Viewer, Videos)
    @Default(false) bool reverseThumbstickTurn,

    /// Meta Quest immersive viewer, experimental: a video whose file name says it holds two eyes (_SBS, _HSBS, _LR,
    /// _TB, _OU, Half-SBS...) and a photo of two eyes one above the other (_TB, _OU, _HTB...) open in 3D on a flat
    /// screen with View in 3D. On by default (Settings, Advanced turns it off); the side by side photos keep their View
    /// in 3D whatever it says (see stackedPhotoFormatOf)
    @Default(true) bool flat3dByName,

    /// Meta Quest immersive viewer, experimental: the photos of a flat screen drawn by the compositor of the headset on
    /// a quad layer, and that layer and the flat video screen sampled with its quality super sampling and sharpening.
    /// On by default (Settings, Advanced turns it off: the photos then go on the quad mesh, without filters)
    @Default(true) bool sharpFlatScreens,

    /// Meta Quest immersive viewer (issue 19): a blurred, darker copy of the photo of a flat screen fills the box the
    /// user set around it, on a compositor layer behind it. The switch of build 49, on by default; [slideshowBackground]
    /// follows it until the user picks a background (see HeadsetSlideshowLook.ofSettings)
    @Default(true) bool frostedFlatScreens,

    /// Meta Quest immersive viewer (issue 19): what surrounds the photos of a flat screen (black, the blurred photo, or
    /// the room through the passthrough), null until the user picks one in Settings, Advanced or on the panel of the
    /// viewer
    SlideshowBackground? slideshowBackground,

    /// Meta Quest immersive viewer (issue 19): how a photo of a flat screen gives way to the next one, in the slideshow
    /// and as the user browses; a cross fade by default
    @Default(SlideshowTransition.crossFade) SlideshowTransition slideshowTransition,

    /// Experimental: the Gaussian splat files of other tools (.spz, .ply) of the shares are listed and open in the
    /// immersive viewer of a Quest 3 or 3S (lot S5), and in the splat viewer of the computers, phones and tablets. On
    /// by default (Settings, Advanced turns it off)
    @Default(true) bool gaussianSplats,

    /// Meta Quest, experimental: a splat shows up to 1 000 000 gaussians rather than the 300 000 of the default, with
    /// a passing word that it may stutter. Both from the series of 8 November 2026 on a Quest 3
    /// (store/m2/quest-splat-cap-2026-11-08/series.md): 1 000 000 ran at 77 frames a second (median, 75 at least),
    /// 300 000 at 91. Off by default, unlike the other experimental settings (decision D7 of the splats, kept by
    /// FreeKC on 30 October 2026); Settings, Advanced turns it on
    @Default(false) bool largeSplats,

    /// Windows computers with two graphics chips, experimental: the splat viewer draws with the dedicated chip
    /// (WebView2's --force_high_performance_gpu), decision D2 of the splat viewer of 2 November 2026. On by default
    /// (Settings, Advanced turns it off: Windows then chooses)
    @Default(true) bool highPerformanceGpu,

    /// Computers, experimental: a splat shows whole up to what the computer's memory holds also on a graphics chip
    /// that shares that memory, which otherwise keeps its 1,000,000 strongest gaussians (lot SVC, 3 November 2026). Off
    /// by default: such a chip draws 2 million gaussians at about 33 frames per second, 4 million at 12 to 20 (an Intel
    /// UHD, measured); a dedicated graphics card shows every gaussian whatever this says
    @Default(false) bool keepAllGaussians,

    /// Experimental: a scene saved to Immich gets a small 3D sign at the bottom right of its photo (decision D1 of the
    /// splat photos, plan of 3 November 2026), so that Immich and other apps tell it apart from a photo. On by default,
    /// the lab rule (Settings, Advanced turns it off: the poster is then left clean)
    @Default(true) bool markSplatPhotos,

    /// Immuch360 Desktop, experimental: the AV2 videos (.ivf, .obu) of the folders, the shares and "Open with" play,
    /// decoded by the processor with the AV2 decoder downloaded at the first one (store/m2/av2-2026-11-02/
    /// plan-2026-11-02.md, section 1.3). On by default, the lab rule (Settings, Asset Viewer, Videos turns it off: an
    /// AV2 video then says so instead of playing)
    @Default(true) bool av2Videos,

    /// Immuch360 Desktop, Spatial 2.5D, the head tracked by the webcam (lib/desktop/spatial/spatial_settings.dart):
    /// "Use the webcam for head tracking", on by default. The webcam still opens only once [spatialWebcamConsent] is
    /// given on the card of the first time, and only while a Spatial 2.5D view is on screen; off, the view follows the
    /// mouse
    @Default(true) bool spatialWebcam,

    /// The user said yes on the card that explains the webcam, the first time the head moved the view
    @Default(false) bool spatialWebcamConsent,

    /// The webcam picked in the menu, null for the default one (never an infrared camera)
    String? spatialCamera,

    /// Experimental: the page of a film of a Plex server shows the opening of its Wikipedia article in the language of
    /// the app, found through Wikidata by the film's IMDb or TMDB number (store/m2/plex-films-2026-11-10/report.md,
    /// R8). On by default, the lab rule (Settings, Advanced, and the menu of the film page, turn it off: no request then
    /// goes to Wikimedia, and the kept articles are deleted)
    @Default(true) bool filmWikipedia,

    /// Which player plays a film of a Plex server (release 46): the app chooses from the film's streams by default,
    /// the device's own player when it decodes them all, libmpv otherwise where the build has it (the Meta Quest
    /// build); Settings, Advanced and the menu of the video page pick one (see film_player_choice.dart)
    @Default(FilmPlayerPreference.automatic) FilmPlayerPreference filmPlayer,

    /// Experimental: a Plex film that neither the device nor libmpv decodes is converted by the Plex server (its
    /// transcoder, HLS), which also takes over a film whose player failed. On by default, the lab rule (Settings,
    /// Advanced turns it off: such a film then says why it does not play)
    @Default(true) bool plexConversion,

    /// Which file of a server video the players load, null until the user picks one in the settings: the source then
    /// follows [loadOriginalVideo], which the choice replaces (see videoSourcePolicy)
    VideoSourcePolicy? videoSource,

    /// When a server video plays from the stream the server converts while it plays (see realtime_rules.dart). Nothing
    /// reads it yet: the players and the settings page come with the next lots of the plan of 2 January 2027
    @Default(RealtimeConversion.automatic) RealtimeConversion realtimeConversion,
  }) = _ViewerConfig;
}
