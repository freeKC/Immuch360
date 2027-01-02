// When a server video plays from the stream the server converts while it plays, rather than from the files it keeps (the
// original, and its stored copy): which videos may (streamFitness), what the app does by itself, offers or leaves to
// the user (decideRealtime), and which version of the stream it asks for (chooseVariant). Plan of 2 January 2027,
// section 4.
//
// - A video is ordinary, special (360°, 180°, 3D, Spatial, a raw file of a 360° camera) or unknown. Converted, a special
//   video is a small flat picture: the app never does it by itself, and never takes unknown for ordinary.
// - The app converts by itself only when nothing the server keeps can play and no picture was shown. A slow connection
//   or a weak device only leads to an offer, once per video. A network error leads to nothing: the same server would
//   convert.
// - One way within one playback (RealtimeLadder): the file the app chose, the other file the server keeps, the stream,
//   the failure panel. Only the user's own press goes anywhere.
//
// Pure Dart, no player, no network and no clock: the players give what they know and get a decision.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:immich_mobile/domain/models/exif.model.dart';
import 'package:immich_mobile/domain/models/flat_stereo.dart';
import 'package:immich_mobile/domain/models/realtime_conversion.dart';
import 'package:immich_mobile/domain/models/spatial_media.dart';
import 'package:immich_mobile/domain/services/native_playback_error.dart';
import 'package:immich_mobile/domain/services/raw/raw_360_detection.dart';
import 'package:immich_mobile/domain/services/spherical_probe.dart';
import 'package:immich_mobile/domain/services/video_source_policy.dart';
import 'package:immich_mobile/platform/video_decoder_api.g.dart';

// ---------------------------------------------------------------------------------------------------------------------
// What the decoder check says

/// What the decoder check says of a file, for these rules only: the players go on reading [DecodeVerdict.supported]
enum DecodeAnswer {
  decodes,

  /// No decoder of the device takes it, by the list of the decoders
  refused,

  /// It decodes, and dropped frames when it was measured: a weak device, or a busy moment of it
  tooSlow,

  /// Nothing is known: no answer, or a codec the check does not know, which it calls supported without any frame size
  unknown,
}

DecodeAnswer decodeAnswerOf(DecodeVerdict? verdict) {
  if (verdict == null) {
    return DecodeAnswer.unknown;
  }
  if (!verdict.supported) {
    return verdict.measured == true ? DecodeAnswer.tooSlow : DecodeAnswer.refused;
  }
  return verdict.maxWidth > 0 && verdict.maxHeight > 0 ? DecodeAnswer.decodes : DecodeAnswer.unknown;
}

// ---------------------------------------------------------------------------------------------------------------------
// Which videos

/// Whether the converted stream shows the same video: see [streamFitness]
enum StreamFitness {
  /// Known not to be special
  ordinary,

  /// 360°, 180°, 3D, Spatial, the raw file of a 360° camera, the moving part of a photo
  special,

  /// Not known yet, or only guessed: never converted by itself, never offered
  unknown,
}

/// What is known of a video at this moment. [exif] and [probe] are null until they arrive, and when they fail.
@immutable
class VideoFacts {
  const VideoFacts({
    required this.name,
    this.width,
    this.height,
    this.exif,
    this.probe,
    this.viewedAs360 = false,
    this.stereoLayoutPicked = false,
    this.motionPhoto = false,
  });

  final String name;

  /// The frame as it shows, turned upright
  final int? width;
  final int? height;

  /// What the server told of it, a [ExifInfo.projectionType] included
  final ExifInfo? exif;

  /// What its original declares. One without any track read a file that is no MP4 nor MOV.
  final SphericalProbe? probe;

  /// The user views it as 360°, or the scan of the device found it 360°
  final bool viewedAs360;

  /// The user picked a 3D layout for it
  final bool stereoLayoutPicked;

  /// The moving part of a live or motion photo
  final bool motionPhoto;
}

/// Whether the video [facts] tell of may be converted without losing what it is. What is known to be special wins over
/// everything else, at once; ordinary needs the exif and the file to have been read, and nothing that looks like a 360°
/// or 3D video whose maker wrote no tag:
/// - a 2:1 frame (a 360° picture, or the 18:9 of many phones), and the other shapes of a sphere without a tag: 4:1 and
///   1:1 (two eyes), 1:2 (two halves stacked);
/// - the frame shapes [guessSpatialLayout] takes for two eyes;
/// - 360, 180, VR, pano or 3D in the name;
/// - two video tracks of the same size, as the lenses of a 360° camera.
StreamFitness streamFitness(VideoFacts facts) {
  final exif = facts.exif;
  final probe = facts.probe;
  final projection = exif?.projectionType;
  final special =
      facts.viewedAs360 ||
      facts.stereoLayoutPicked ||
      facts.motionPhoto ||
      (projection != null && projection != ProjectionType.none) ||
      isRawVideoName(facts.name) ||
      guessFlatStereoFormat(fileName: facts.name, width: facts.width, height: facts.height, isVideo: true) != null ||
      (probe != null &&
          (probe.hasSphericalMetadata || probe.halfSphere != null || probe.stereo != null || probe.multiview != null));
  if (special) {
    return StreamFitness.special;
  }
  if (exif == null || probe == null || _unreadMp4(facts.name, probe)) {
    return StreamFitness.unknown;
  }
  final size =
      _size(facts.width, facts.height) ?? _size(exif.width, exif.height) ?? _size(probe.codedWidth, probe.codedHeight);
  if (size == null || _mayBeSphereOrStereo(size) || _sphereOrStereoName.hasMatch(facts.name.toLowerCase())) {
    return StreamFitness.unknown;
  }
  return _twinVideoTracks(probe) ? StreamFitness.unknown : StreamFitness.ordinary;
}

typedef _Size = ({int width, int height});

_Size? _size(int? width, int? height) =>
    width == null || height == null || width <= 0 || height <= 0 ? null : (width: width, height: height);

final _mp4Name = RegExp(r'\.(mp4|m4v|mov|qt)$', caseSensitive: false);

// A file named MP4 or MOV in which the probe found no track: cut short or damaged, its tags were not read
bool _unreadMp4(String name, SphericalProbe probe) =>
    probe.tracks.isEmpty && probe.codec == null && _mp4Name.hasMatch(name);

// 360 and 180 as numbers of their own (not 360p, 640x360, 1360 or 180000), vr and 3d as words, pano at the start of one
final _sphereOrStereoName = RegExp(
  r'(?<![0-9])(?<![0-9]x)(360|180)(?![0-9p])|(?<![a-z])vr(?![a-z])|(?<![a-z])pano|equirect|(?<![a-z0-9])3d(?![a-z0-9])',
);

bool _mayBeSphereOrStereo(_Size size) {
  final ratio = size.width / size.height;
  return const [4.0, 2.0, 1.0, 0.5].any((shape) => (ratio / shape - 1).abs() <= 0.02) ||
      guessSpatialLayout(width: size.width, height: size.height) != SpatialStereoLayout.auto;
}

bool _twinVideoTracks(SphericalProbe probe) {
  final tracks = probe.videoTracks;
  return tracks.length > 1 &&
      tracks.first.codedWidth != null &&
      tracks[0].codedWidth == tracks[1].codedWidth &&
      tracks[0].codedHeight == tracks[1].codedHeight;
}

/// Where a video plays from: only a video of the server on this screen has the stream
enum VideoPlace {
  server,

  /// A few seconds, shorter than the opening of the stream
  motionPhoto,

  /// A file of the device the server does not have
  deviceOnly,

  /// Plex, Jellyfin, Emby, a share, a camera
  elsewhere,

  /// Google Cast: the other device cannot reach the app's local address
  casting;

  bool get hasStream => this == server;
}

/// What the server says of its conversion while a video plays: [unknown], not read yet or an old server, is never [on]
enum RealtimeServer { on, off, unknown }

/// The button that asks for the conversion by hand
enum ManualConversion {
  hidden,
  plain,

  /// With the words that 360° and 3D need the original
  withWarning,
}

// ---------------------------------------------------------------------------------------------------------------------
// The ladder

/// What the app knows of a file the server keeps, for the ladder
enum StoredFile {
  /// The decoder check accepts it, or knows nothing of it
  mayPlay,

  /// Measured too slow on this device: it is not played by itself, and it is no reason to convert by itself
  tooSlow,

  /// No decoder takes it, or it failed for that while it played
  cannotPlay,

  /// The server has no copy of its own
  absent,
}

StoredFile storedFileOf(DecodeVerdict? verdict) => switch (decodeAnswerOf(verdict)) {
  DecodeAnswer.decodes || DecodeAnswer.unknown => StoredFile.mayPlay,
  DecodeAnswer.tooSlow => StoredFile.tooSlow,
  DecodeAnswer.refused => StoredFile.cannotPlay,
};

enum PlayedVersion { original, copy, stream }

/// How far one playback of one video went: [loaded] is the version in the player, [original] and [copy] what is known of
/// the two files, [streamOpens] whether the stream is being prepared while [loaded] stays. A file that failed stays
/// failed, a stream that failed is not asked again by itself, and [frameShown], [offered] and [byHand] stay once true:
/// this is what makes the ladder one way. A new playback starts a new one.
@immutable
class RealtimeLadder {
  const RealtimeLadder({
    required this.loaded,
    this.original = StoredFile.mayPlay,
    this.copy = StoredFile.absent,
    this.streamOpens = false,
    this.streamFailed = false,
    this.frameShown = false,
    this.offered = false,
    this.byHand = false,
  });

  final PlayedVersion loaded;
  final StoredFile original;
  final StoredFile copy;
  final bool streamOpens;
  final bool streamFailed;

  /// A picture of a file was shown in this playback
  final bool frameShown;

  /// The one offer of this playback was made
  final bool offered;

  /// The user chose the version: a press at the button, a file forced in the details, or "Always the original"
  final bool byHand;

  /// What is known of the file in the player; null for the stream
  StoredFile? get loadedFile => switch (loaded) {
    PlayedVersion.original => original,
    PlayedVersion.copy => copy,
    PlayedVersion.stream => null,
  };

  /// The file of the server to try next; null when there is none that may play
  PlayedVersion? get otherFile => switch (loaded) {
    PlayedVersion.original when copy == StoredFile.mayPlay => PlayedVersion.copy,
    PlayedVersion.copy when original == StoredFile.mayPlay => PlayedVersion.original,
    _ => null,
  };

  /// The first picture came
  RealtimeLadder showedFrame() => _with(frameShown: true);

  /// The stream is in the player
  RealtimeLadder streamLoaded() => _with(loaded: PlayedVersion.stream, streamOpens: false);

  /// The user asked for [version], an offer accepted included: anywhere, and nothing by itself after it
  RealtimeLadder pressed(PlayedVersion version) => version == PlayedVersion.stream
      ? _with(byHand: true, streamOpens: true, streamFailed: false)
      : _with(byHand: true, streamOpens: false, loaded: version);

  /// What the decoder check says, when it comes late; a file that failed stays failed
  RealtimeLadder knowing({StoredFile? original, StoredFile? copy}) => _with(
    original: this.original == StoredFile.cannotPlay ? null : original,
    copy: this.copy == StoredFile.cannotPlay ? null : copy,
  );

  /// The version in the player cannot play
  RealtimeLadder _failed() => switch (loaded) {
    PlayedVersion.original => _with(original: StoredFile.cannotPlay),
    PlayedVersion.copy => _with(copy: StoredFile.cannotPlay),
    PlayedVersion.stream => _with(streamFailed: true),
  };

  RealtimeLadder _with({
    PlayedVersion? loaded,
    StoredFile? original,
    StoredFile? copy,
    bool? streamOpens,
    bool? streamFailed,
    bool? frameShown,
    bool? offered,
    bool? byHand,
  }) => RealtimeLadder(
    loaded: loaded ?? this.loaded,
    original: original ?? this.original,
    copy: copy ?? this.copy,
    streamOpens: streamOpens ?? this.streamOpens,
    streamFailed: streamFailed ?? this.streamFailed,
    frameShown: frameShown ?? this.frameShown,
    offered: offered ?? this.offered,
    byHand: byHand ?? this.byHand,
  );

  @override
  bool operator ==(Object other) =>
      other is RealtimeLadder &&
      other.loaded == loaded &&
      other.original == original &&
      other.copy == copy &&
      other.streamOpens == streamOpens &&
      other.streamFailed == streamFailed &&
      other.frameShown == frameShown &&
      other.offered == offered &&
      other.byHand == byHand;

  @override
  int get hashCode => Object.hash(loaded, original, copy, streamOpens, streamFailed, frameShown, offered, byHand);

  @override
  String toString() =>
      'RealtimeLadder(${loaded.name}, original: ${original.name}, copy: ${copy.name}'
      '${streamOpens ? ', stream opens' : ''}${streamFailed ? ', stream failed' : ''}'
      '${frameShown ? ', frame shown' : ''}${offered ? ', offered' : ''}${byHand ? ', by hand' : ''})';
}

// ---------------------------------------------------------------------------------------------------------------------
// The decision

/// What just happened to the version in the player ([streamNotOpened]: to the stream being prepared)
enum RealtimeSignal {
  /// Before it loads, the decoder check answered
  opening,

  /// The decoder refused it, its container is not read, or it gives no picture
  cannotPlay,

  /// It stopped for a reason the player does not tell
  stopped,

  /// The connection is measured too slow for it
  slowLink,

  /// It keeps waiting, and nothing measures why
  waits,

  /// The device drops its frames
  weakDevice,

  /// No network, a server that does not answer, 401, 403, 5xx
  network,

  /// The stream being prepared did not open
  streamNotOpened,
}

/// The signal of an error of a native player; null, a text that is no token of the app, tells no reason
RealtimeSignal signalOfPlaybackError(NativePlaybackError? error) => switch (error?.kind) {
  NativePlaybackErrorKind.decoder || NativePlaybackErrorKind.noFrame => RealtimeSignal.cannotPlay,
  NativePlaybackErrorKind.stalled => RealtimeSignal.network,
  NativePlaybackErrorKind.stopped || null => RealtimeSignal.stopped,
};

/// What the decision depends on beside the ladder
@immutable
class RealtimeSituation {
  const RealtimeSituation({
    required this.fitness,
    required this.server,
    this.setting = RealtimeConversion.automatic,
    this.place = VideoPlace.server,
    this.streamIsLighter,
    this.copyIsLighter = false,
    this.specialByHand = true,
  });

  final StreamFitness fitness;
  final RealtimeServer server;
  final RealtimeConversion setting;
  final VideoPlace place;

  /// See [streamIsLighterThan]; null while unknown
  final bool? streamIsLighter;

  /// The server's copy is known to need less than the original, little enough for the connection
  final bool copyIsLighter;

  /// Whether the user may have a 360° or 3D video converted with the button
  final bool specialByHand;

  /// The button that asks for the conversion, whatever the setting
  ManualConversion get button {
    if (!place.hasStream || server != RealtimeServer.on) {
      return ManualConversion.hidden;
    }
    return switch (fitness) {
      StreamFitness.ordinary => ManualConversion.plain,
      StreamFitness.unknown => ManualConversion.withWarning,
      StreamFitness.special => specialByHand ? ManualConversion.withWarning : ManualConversion.hidden,
    };
  }
}

enum RealtimeStep {
  /// Nothing changes
  keep,

  /// Plays [RealtimeDecision.version] by itself
  change,

  /// Offers [RealtimeDecision.version]
  offer,

  /// The failure panel, with [RealtimeDecision.button]
  panel,
}

/// Why, for the words on the screen and for the logs
enum RealtimeReason {
  /// A file the server keeps may play
  filePlays,

  /// Nothing the server keeps can play
  nothingPlays,
  always,
  slowLink,
  waits,
  weakDevice,
  network,
  stopped,
  streamOpens,
  streamPlays,
  streamFailed,

  /// The stream needs about as much as the original
  streamTooHeavy,
  alreadyOffered,
  chosenByHand,
  onRequestOnly,
  frameShown,
  special,
  notKnownOrdinary,
  noStreamHere,
  serverOff,

  /// The server did not say whether it converts: worth one more read, then the same question again
  serverUnknown,
}

/// What to do ([step], [version] for a change or an offer), why, the [button] of the panel, and the [ladder] to go on
/// with. After a change to the stream, the ladder still holds the version in the player until
/// [RealtimeLadder.streamLoaded].
@immutable
class RealtimeDecision {
  const RealtimeDecision._(this.step, this.reason, this.ladder, {this.version, this.button = ManualConversion.hidden});

  final RealtimeStep step;
  final RealtimeReason reason;
  final RealtimeLadder ladder;
  final PlayedVersion? version;
  final ManualConversion button;

  /// The server converts the video without having been asked
  bool get converts => step == RealtimeStep.change && version == PlayedVersion.stream;

  @override
  String toString() => 'RealtimeDecision(${step.name}${version == null ? '' : ' ${version!.name}'}, ${reason.name})';
}

/// What to do when [signal] happens in a playback that went as far as [ladder], see the head of the file
RealtimeDecision decideRealtime(RealtimeSignal signal, RealtimeLadder ladder, RealtimeSituation situation) {
  RealtimeDecision keep(RealtimeReason reason, [RealtimeLadder? next]) =>
      RealtimeDecision._(RealtimeStep.keep, reason, next ?? ladder);
  switch (signal) {
    case RealtimeSignal.network:
      return keep(RealtimeReason.network);
    case RealtimeSignal.slowLink:
      return _offer(RealtimeReason.slowLink, ladder, situation);
    case RealtimeSignal.waits:
      return _offer(RealtimeReason.waits, ladder, situation);
    case RealtimeSignal.weakDevice:
      return _offer(RealtimeReason.weakDevice, ladder, situation);
    case RealtimeSignal.opening:
      if (ladder.loaded == PlayedVersion.stream || ladder.streamOpens) {
        return keep(RealtimeReason.streamPlays);
      }
      if (ladder.byHand) {
        return keep(RealtimeReason.chosenByHand);
      }
      final stored = ladder.original == StoredFile.mayPlay || ladder.copy == StoredFile.mayPlay;
      if (situation.setting == RealtimeConversion.always) {
        final blocked = _blocked(ladder, situation);
        if (blocked == null) {
          return _convert(RealtimeReason.always, ladder);
        }
        if (stored) {
          return keep(blocked);
        }
      }
      return stored ? keep(RealtimeReason.filePlays) : _nothingPlays(ladder, situation);
    case RealtimeSignal.cannotPlay:
      final next = ladder._failed();
      if (ladder.streamOpens) {
        return keep(RealtimeReason.streamOpens, next);
      }
      return ladder.loaded == PlayedVersion.stream
          ? _panel(RealtimeReason.streamFailed, next, situation)
          : _nextFile(next, situation);
    case RealtimeSignal.stopped:
      if (ladder.streamOpens) {
        return keep(RealtimeReason.streamOpens);
      }
      return ladder.loaded == PlayedVersion.stream
          ? _panel(RealtimeReason.streamFailed, ladder._failed(), situation)
          : _panel(RealtimeReason.stopped, ladder, situation);
    case RealtimeSignal.streamNotOpened:
      if (!ladder.streamOpens) {
        return keep(RealtimeReason.streamFailed);
      }
      final next = ladder._with(streamOpens: false, streamFailed: true);
      final goesOn = switch (next.loadedFile) {
        StoredFile.mayPlay || null => true,
        StoredFile.tooSlow => next.frameShown,
        StoredFile.cannotPlay || StoredFile.absent => false,
      };
      return goesOn ? keep(RealtimeReason.streamFailed, next) : _nextFile(next, situation);
  }
}

// The file in the player does not play: the other one the server keeps, else what is left
RealtimeDecision _nextFile(RealtimeLadder ladder, RealtimeSituation situation) {
  final other = ladder.otherFile;
  return other != null && !ladder.byHand
      ? RealtimeDecision._(RealtimeStep.change, RealtimeReason.filePlays, ladder._with(loaded: other), version: other)
      : _nothingPlays(ladder, situation);
}

// Neither file plays: the stream by itself when nothing forbids it, offered when a file is only too slow, else the panel
RealtimeDecision _nothingPlays(RealtimeLadder ladder, RealtimeSituation situation) {
  final blocked = _blocked(ladder, situation);
  if (blocked != null) {
    return _panel(blocked, ladder, situation);
  }
  final onlyTooSlow = ladder.original == StoredFile.tooSlow || ladder.copy == StoredFile.tooSlow;
  if (!onlyTooSlow || situation.setting == RealtimeConversion.always) {
    return _convert(RealtimeReason.nothingPlays, ladder);
  }
  final offer = _offer(RealtimeReason.weakDevice, ladder, situation);
  return offer.step == RealtimeStep.offer ? offer : _panel(offer.reason, ladder, situation);
}

/// Why the app may not convert by itself, null when it may. The server comes last: [RealtimeReason.serverUnknown] means
/// that its answer is all that is missing.
RealtimeReason? _blocked(RealtimeLadder ladder, RealtimeSituation situation) {
  if (ladder.byHand) {
    return RealtimeReason.chosenByHand;
  }
  if (ladder.frameShown) {
    return RealtimeReason.frameShown;
  }
  return _noStream(ladder, situation);
}

// Why the stream is neither played by itself nor offered
RealtimeReason? _noStream(RealtimeLadder ladder, RealtimeSituation situation) {
  if (!situation.place.hasStream) {
    return RealtimeReason.noStreamHere;
  }
  switch (situation.fitness) {
    case StreamFitness.special:
      return RealtimeReason.special;
    case StreamFitness.unknown:
      return RealtimeReason.notKnownOrdinary;
    case StreamFitness.ordinary:
      break;
  }
  if (ladder.streamFailed) {
    return RealtimeReason.streamFailed;
  }
  if (situation.setting == RealtimeConversion.onRequest) {
    return RealtimeReason.onRequestOnly;
  }
  return switch (situation.server) {
    RealtimeServer.on => null,
    RealtimeServer.off => RealtimeReason.serverOff,
    RealtimeServer.unknown => RealtimeReason.serverUnknown,
  };
}

RealtimeDecision _convert(RealtimeReason reason, RealtimeLadder ladder) =>
    RealtimeDecision._(RealtimeStep.change, reason, ladder._with(streamOpens: true), version: PlayedVersion.stream);

RealtimeDecision _panel(RealtimeReason reason, RealtimeLadder ladder, RealtimeSituation situation) =>
    RealtimeDecision._(RealtimeStep.panel, reason, ladder, button: situation.button);

// A lighter version for [cause], once per playback: the server's copy when it is lighter, which costs the server
// nothing, else the stream
RealtimeDecision _offer(RealtimeReason cause, RealtimeLadder ladder, RealtimeSituation situation) {
  RealtimeDecision keep(RealtimeReason reason) => RealtimeDecision._(RealtimeStep.keep, reason, ladder);
  RealtimeDecision offer(PlayedVersion version) =>
      RealtimeDecision._(RealtimeStep.offer, cause, ladder._with(offered: true), version: version);
  if (ladder.loaded == PlayedVersion.stream || ladder.streamOpens) {
    return keep(RealtimeReason.streamPlays);
  }
  if (ladder.offered) {
    return keep(RealtimeReason.alreadyOffered);
  }
  final noStream = _noStream(ladder, situation);
  final copyServes =
      situation.copyIsLighter && ladder.loaded == PlayedVersion.original && ladder.copy == StoredFile.mayPlay;
  // The copy needs neither the function of the server nor a stream that works, only a video and a setting that allow it
  if (copyServes &&
      const {
        null,
        RealtimeReason.streamFailed,
        RealtimeReason.serverOff,
        RealtimeReason.serverUnknown,
      }.contains(noStream) &&
      situation.setting != RealtimeConversion.onRequest) {
    return offer(PlayedVersion.copy);
  }
  if (noStream != null) {
    return keep(noStream);
  }
  return situation.streamIsLighter == false ? keep(RealtimeReason.streamTooHeavy) : offer(PlayedVersion.stream);
}

// ---------------------------------------------------------------------------------------------------------------------
// Which version of the stream

/// The limits of the version asked, each a value of its own for the lots that tune them
abstract final class StreamVariantRule {
  /// The largest short side asked; 1440 and 2160, which an administrator may add, are not
  static const maxShortSide = 1080;

  /// The largest on a slow connection whose rate is not known
  static const slowLinkShortSide = 720;

  /// The share of a slow connection the stream may take
  static const linkShare = 0.8;

  /// An offer is worth it up to this share of the rate of the original
  static const offerShare = 0.7;
}

/// One version the server offers, from its #EXT-X-STREAM-INF line: [codec] is its video codec ("avc1.640028"),
/// [bandwidth] its bits per second
@immutable
class StreamVariant {
  const StreamVariant({
    required this.index,
    required this.width,
    required this.height,
    required this.bandwidth,
    required this.codec,
  });

  final int index;
  final int width;
  final int height;
  final int bandwidth;
  final String codec;

  int get shortSide => math.min(width, height);

  @override
  String toString() => 'StreamVariant($index, $codec $width x $height, $bandwidth bit/s)';
}

/// The version of the stream to ask for, kept for the whole playback (a change starts the conversion again); null when
/// the device plays none of them.
///
/// H.264, the lightest to encode and the one every device decodes, unless [verdictOf] refuses it; else HEVC when
/// [verdictOf] knows it decodes. AV1 is never asked. Of these, the largest up to [maxShortSide], the short side of the
/// original ([originalShortSide]) and that of the screen in pixels ([screenShortSide]), each ignored while unknown; on a
/// [slowLink], the largest that needs less than [StreamVariantRule.linkShare] of [linkBitRate] (bits per second), or up
/// to [StreamVariantRule.slowLinkShortSide] when the rate is unknown. When none is that small, the smallest.
StreamVariant? chooseVariant(
  Iterable<StreamVariant> variants, {
  required DecodeVerdict? Function(StreamVariant variant) verdictOf,
  int? originalShortSide,
  int? screenShortSide,
  bool slowLink = false,
  int? linkBitRate,
  int maxShortSide = StreamVariantRule.maxShortSide,
}) {
  final h264 = <StreamVariant>[];
  final hevc = <StreamVariant>[];
  for (final variant in variants.where((variant) => variant.shortSide <= maxShortSide)) {
    final answer = decodeAnswerOf(verdictOf(variant));
    switch (videoCodecName(variant.codec.split('.').first)) {
      case 'H.264' when answer == DecodeAnswer.decodes || answer == DecodeAnswer.unknown:
        h264.add(variant);
      case 'HEVC' when answer == DecodeAnswer.decodes:
        hevc.add(variant);
    }
  }
  bool fits(StreamVariant variant) =>
      variant.shortSide <= (originalShortSide ?? maxShortSide) &&
      variant.shortSide <= (screenShortSide ?? maxShortSide) &&
      (!slowLink ||
          (linkBitRate == null
              ? variant.shortSide <= StreamVariantRule.slowLinkShortSide
              : variant.bandwidth < linkBitRate * StreamVariantRule.linkShare));
  for (final versions in [h264, hevc]) {
    final fitting = versions.where(fits);
    if (fitting.isNotEmpty) {
      return fitting.reduce((a, b) => b.shortSide > a.shortSide ? b : a);
    }
  }
  final playable = [...h264, ...hevc];
  return playable.isEmpty ? null : playable.reduce((a, b) => b.shortSide < a.shortSide ? b : a);
}

/// Whether a stream of [bandwidth] is worth offering in place of an original of [originalBitRate], both in bits per
/// second: it needs at most [StreamVariantRule.offerShare] of it. Null when a rate is unknown.
bool? streamIsLighterThan({required int? bandwidth, required int? originalBitRate}) =>
    bandwidth == null || originalBitRate == null || bandwidth <= 0 || originalBitRate <= 0
    ? null
    : bandwidth <= originalBitRate * StreamVariantRule.offerShare;
