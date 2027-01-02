// The rules of the stream a server converts while a video plays: which videos, what the app does by itself, offers or
// leaves to the user, one way down the ladder, and the version asked. One test per rule; the orders of failures are
// walked whole at the end of the ladder's group.

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/exif.model.dart';
import 'package:immich_mobile/domain/models/realtime_conversion.dart';
import 'package:immich_mobile/domain/models/stereo_layout.dart';
import 'package:immich_mobile/domain/services/native_playback_error.dart';
import 'package:immich_mobile/domain/services/realtime/realtime_rules.dart';
import 'package:immich_mobile/domain/services/spherical_probe.dart';
import 'package:immich_mobile/platform/video_decoder_api.g.dart';

DecodeVerdict _verdict(bool supported, {bool? measured, int maxWidth = 4096, int maxHeight = 2304}) =>
    DecodeVerdict(supported: supported, hardware: true, maxWidth: maxWidth, maxHeight: maxHeight, measured: measured);

const _track = ProbedTrack(index: 0, handlerType: 'vide', codec: 'hvc1', codedWidth: 3840, codedHeight: 2160);
const _plainFile = SphericalProbe(codec: 'hvc1', codedWidth: 3840, codedHeight: 2160, tracks: [_track]);
const _plainExif = ExifInfo();

VideoFacts _facts({
  String name = 'IMG_0042.MP4',
  int? width = 3840,
  int? height = 2160,
  ExifInfo? exif = _plainExif,
  SphericalProbe? probe = _plainFile,
  bool viewedAs360 = false,
  bool stereoLayoutPicked = false,
  bool motionPhoto = false,
}) => VideoFacts(
  name: name,
  width: width,
  height: height,
  exif: exif,
  probe: probe,
  viewedAs360: viewedAs360,
  stereoLayoutPicked: stereoLayoutPicked,
  motionPhoto: motionPhoto,
);

RealtimeSituation _situation({
  StreamFitness fitness = StreamFitness.ordinary,
  RealtimeServer server = RealtimeServer.on,
  RealtimeConversion setting = RealtimeConversion.automatic,
  VideoPlace place = VideoPlace.server,
  bool? streamIsLighter,
  bool copyIsLighter = false,
  bool specialByHand = true,
}) => RealtimeSituation(
  fitness: fitness,
  server: server,
  setting: setting,
  place: place,
  streamIsLighter: streamIsLighter,
  copyIsLighter: copyIsLighter,
  specialByHand: specialByHand,
);

// Nothing the server keeps decodes: the original is in the player's hands, and there is no copy
const _nothingDecodes = RealtimeLadder(loaded: PlayedVersion.original, original: StoredFile.cannotPlay);
const _originalPlays = RealtimeLadder(loaded: PlayedVersion.original, frameShown: true);

const _offerSignals = {
  RealtimeSignal.slowLink: RealtimeReason.slowLink,
  RealtimeSignal.waits: RealtimeReason.waits,
  RealtimeSignal.weakDevice: RealtimeReason.weakDevice,
};

void main() {
  group('the decoder check', () {
    test('a declared yes and a declared no', () {
      expect(decodeAnswerOf(_verdict(true)), DecodeAnswer.decodes);
      expect(decodeAnswerOf(_verdict(false)), DecodeAnswer.refused);
      expect(decodeAnswerOf(_verdict(false, measured: false)), DecodeAnswer.refused);
      expect(decodeAnswerOf(_verdict(false, maxWidth: 0, maxHeight: 0)), DecodeAnswer.refused);
    });

    test('a measured no is a device too slow, or busy, never one that cannot', () {
      expect(decodeAnswerOf(_verdict(false, measured: true)), DecodeAnswer.tooSlow);
      expect(decodeAnswerOf(_verdict(true, measured: true)), DecodeAnswer.decodes);
    });

    test('a codec the check does not know, which it calls supported without a size, is unknown', () {
      expect(decodeAnswerOf(_verdict(true, maxWidth: 0, maxHeight: 0)), DecodeAnswer.unknown);
      expect(decodeAnswerOf(null), DecodeAnswer.unknown);
    });

    test('for the ladder: an unknown file may play, a measured no is no failure', () {
      expect(storedFileOf(null), StoredFile.mayPlay);
      expect(storedFileOf(_verdict(true, maxWidth: 0, maxHeight: 0)), StoredFile.mayPlay);
      expect(storedFileOf(_verdict(true)), StoredFile.mayPlay);
      expect(storedFileOf(_verdict(false, measured: true)), StoredFile.tooSlow);
      expect(storedFileOf(_verdict(false)), StoredFile.cannotPlay);
    });
  });

  group('which videos', () {
    test('a 16:9 video whose exif and file were read, and say nothing of 360 or 3D, is ordinary', () {
      expect(streamFitness(_facts()), StreamFitness.ordinary);
      expect(streamFitness(_facts(width: 1080, height: 1920)), StreamFitness.ordinary);
      expect(streamFitness(_facts(exif: const ExifInfo(projectionType: .none))), StreamFitness.ordinary);
    });

    test('the exif arrives late: unknown, then ordinary', () {
      expect(streamFitness(_facts(exif: null)), StreamFitness.unknown);
      expect(streamFitness(_facts()), StreamFitness.ordinary);
    });

    test('the exif arrives late: unknown, then special, whatever the file said before', () {
      expect(streamFitness(_facts(exif: null)), StreamFitness.unknown);
      for (final projection in ProjectionType.values.where((type) => type != ProjectionType.none)) {
        final exif = ExifInfo(projectionType: projection);
        expect(streamFitness(_facts(exif: exif)), StreamFitness.special, reason: '$projection');
        expect(streamFitness(_facts(exif: exif, probe: null)), StreamFitness.special, reason: '$projection, no probe');
      }
    });

    test('a file not read, or whose reading failed, is unknown', () {
      expect(streamFitness(_facts(probe: null)), StreamFitness.unknown);
    });

    test('a file that is no MP4 was read: its exif, name and shape decide', () {
      const empty = SphericalProbe();
      expect(streamFitness(_facts(name: 'holiday.mkv', probe: empty)), StreamFitness.ordinary);
      expect(streamFitness(_facts(name: 'old.wmv', probe: empty)), StreamFitness.ordinary);
      expect(streamFitness(_facts(name: 'holiday_pano.mkv', probe: empty)), StreamFitness.unknown);
      expect(streamFitness(_facts(name: 'holiday.mkv', probe: empty, exif: null)), StreamFitness.unknown);
    });

    test('an MP4 or MOV in which nothing was found was not read: unknown', () {
      for (final name in ['a.mp4', 'a.MOV', 'a.m4v', 'a.qt']) {
        expect(
          streamFitness(_facts(name: name, probe: const SphericalProbe())),
          StreamFitness.unknown,
          reason: name,
        );
      }
    });

    test('a 360 or 3D file by its own tags is special, before the exif comes', () {
      for (final probe in const [
        SphericalProbe(hasSphericalMetadata: true, tracks: [_track]),
        SphericalProbe(halfSphere: true, tracks: [_track]),
        SphericalProbe(stereo: StereoLayout.leftRight, tracks: [_track]),
        SphericalProbe(multiview: MultiviewInfo(heroEye: 1), tracks: [_track]),
      ]) {
        expect(streamFitness(_facts(probe: probe)), StreamFitness.special, reason: '$probe');
        expect(streamFitness(_facts(probe: probe, exif: null)), StreamFitness.special, reason: '$probe, no exif');
      }
    });

    test('what the special viewers of the app take is special: raw files, 3D names, the choices of the user', () {
      for (final name in ['VID_00_001.insv', 'GS010042.360', 'CAM_0001.OSV', 'film_SBS.mp4', 'Movie.3D.Half-OU.mkv']) {
        expect(streamFitness(_facts(name: name, exif: null, probe: null)), StreamFitness.special, reason: name);
      }
      expect(streamFitness(_facts(viewedAs360: true)), StreamFitness.special);
      expect(streamFitness(_facts(stereoLayoutPicked: true)), StreamFitness.special);
      expect(streamFitness(_facts(motionPhoto: true)), StreamFitness.special);
    });

    test('a 2:1 frame without a tag is unknown: a phone films in 18:9, a 360 camera may forget its tag', () {
      expect(streamFitness(_facts(width: 2160, height: 1080)), StreamFitness.unknown);
      expect(streamFitness(_facts(width: 1080, height: 2160)), StreamFitness.unknown);
      expect(streamFitness(_facts(width: 5760, height: 2880)), StreamFitness.unknown);
      // 19.5:9 and 21:9 are neither
      expect(streamFitness(_facts(width: 2340, height: 1080)), StreamFitness.ordinary);
      expect(streamFitness(_facts(width: 2560, height: 1080)), StreamFitness.ordinary);
    });

    test('the other shapes of a sphere or of two eyes are unknown, 4:5 and 5:4 are not among them', () {
      for (final (width, height) in [(3840, 3840), (7680, 1920), (3840, 1080), (1920, 2160)]) {
        expect(
          streamFitness(_facts(width: width, height: height)),
          StreamFitness.unknown,
          reason: '$width x $height',
        );
      }
      for (final (width, height) in [(1080, 1350), (1350, 1080), (1440, 1080), (1080, 1440)]) {
        expect(
          streamFitness(_facts(width: width, height: height)),
          StreamFitness.ordinary,
          reason: '$width x $height',
        );
      }
    });

    test('360, 180, VR, pano or 3D in the name is a guess: unknown', () {
      for (final name in [
        'trip_360.mp4',
        '360video.mp4',
        'insta360 export.mp4',
        'clip 360°.mp4',
        'beach_180x180.mp4',
        'VR180 beach.mp4',
        'my vr clip.mp4',
        'Pano_0001.mp4',
        'panorama.mp4',
        'export-equirect.mp4',
        'Movie.3D.mp4',
      ]) {
        expect(streamFitness(_facts(name: name)), StreamFitness.unknown, reason: name);
      }
    });

    test('the same letters and digits inside another word or number are no guess', () {
      for (final name in [
        'clip_360p.mp4',
        'clip_640x360.mp4',
        '20241231_180000.mp4',
        'IMG_1360.MP4',
        'IMG_0360.MP4',
        'PXL_20240101_121800.mp4',
        'hispano.mp4',
        'louvre.mp4',
        'Paris ou Lyon.mp4',
        'a3d9.mp4',
      ]) {
        expect(streamFitness(_facts(name: name)), StreamFitness.ordinary, reason: name);
      }
    });

    test('two video tracks of the same size are perhaps two lenses; a small cover track is not', () {
      const second = ProbedTrack(index: 1, handlerType: 'vide', codec: 'hvc1', codedWidth: 3840, codedHeight: 2160);
      const cover = ProbedTrack(index: 1, handlerType: 'vide', codec: 'jpeg', codedWidth: 1280, codedHeight: 720);
      SphericalProbe file(ProbedTrack other) => SphericalProbe(codec: 'hvc1', tracks: [_track, other]);
      expect(streamFitness(_facts(probe: file(second))), StreamFitness.unknown);
      expect(streamFitness(_facts(probe: file(cover))), StreamFitness.ordinary);
    });

    test('the frame comes from the asset, else the exif, else the file; without any, unknown', () {
      const twoToOne = SphericalProbe(codec: 'hvc1', codedWidth: 5760, codedHeight: 2880, tracks: [_track]);
      expect(streamFitness(_facts(width: null, height: null)), StreamFitness.ordinary);
      expect(streamFitness(_facts(width: 0, height: 0, probe: twoToOne)), StreamFitness.unknown);
      expect(
        streamFitness(_facts(width: null, height: null, exif: const ExifInfo(width: 5760, height: 2880))),
        StreamFitness.unknown,
      );
      expect(
        streamFitness(_facts(name: 'a.mkv', width: null, height: null, probe: const SphericalProbe())),
        StreamFitness.unknown,
      );
    });
  });

  group('the button', () {
    test('an ordinary video has it, an unknown one with the warning', () {
      expect(_situation().button, ManualConversion.plain);
      expect(_situation(fitness: .unknown).button, ManualConversion.withWarning);
      expect(_situation(fitness: .unknown, specialByHand: false).button, ManualConversion.withWarning);
    });

    test('a special video has it with the warning, or not at all, as a later lot sets', () {
      expect(_situation(fitness: .special).button, ManualConversion.withWarning);
      expect(_situation(fitness: .special, specialByHand: false).button, ManualConversion.hidden);
    });

    test('whatever the setting', () {
      for (final setting in RealtimeConversion.values) {
        expect(_situation(setting: setting).button, ManualConversion.plain, reason: '$setting');
      }
    });

    test('hidden unless the server says it converts', () {
      expect(_situation(server: .off).button, ManualConversion.hidden);
      expect(_situation(server: .unknown).button, ManualConversion.hidden);
    });

    test('only for a video of the server on this screen', () {
      for (final place in VideoPlace.values) {
        expect(
          _situation(place: place).button,
          place == VideoPlace.server ? ManualConversion.plain : ManualConversion.hidden,
          reason: '$place',
        );
      }
    });
  });

  group('before it plays', () {
    test('nothing the server keeps decodes: converts by itself', () {
      for (final copy in [StoredFile.absent, StoredFile.cannotPlay]) {
        final ladder = RealtimeLadder(loaded: .original, original: .cannotPlay, copy: copy);
        final decision = decideRealtime(.opening, ladder, _situation());
        expect(decision.converts, isTrue);
        expect(decision.reason, RealtimeReason.nothingPlays);
        expect(decision.ladder.streamOpens, isTrue);
        expect(decision.ladder.loaded, PlayedVersion.original, reason: 'nothing leaves before the stream is ready');
      }
    });

    test('a file may play: it plays, an unknown codec included', () {
      for (final ladder in const [
        RealtimeLadder(loaded: .original),
        RealtimeLadder(loaded: .copy, original: .cannotPlay, copy: .mayPlay),
        RealtimeLadder(loaded: .original, copy: .cannotPlay),
        RealtimeLadder(loaded: .original, copy: .tooSlow),
      ]) {
        final decision = decideRealtime(.opening, ladder, _situation());
        expect((decision.step, decision.reason), (RealtimeStep.keep, RealtimeReason.filePlays), reason: '$ladder');
      }
    });

    test('a file only measured too slow: offers, never converts, and the panel once the offer was made', () {
      for (final ladder in const [
        RealtimeLadder(loaded: .original, original: .tooSlow),
        RealtimeLadder(loaded: .copy, original: .cannotPlay, copy: .tooSlow),
        RealtimeLadder(loaded: .copy, original: .tooSlow, copy: .cannotPlay),
      ]) {
        final decision = decideRealtime(.opening, ladder, _situation());
        expect((decision.step, decision.version), (RealtimeStep.offer, PlayedVersion.stream), reason: '$ladder');
        expect(decision.reason, RealtimeReason.weakDevice);
        final again = decideRealtime(.opening, decision.ladder, _situation());
        expect((again.step, again.button), (RealtimeStep.panel, ManualConversion.plain));
      }
    });

    test('a special or unknown video: the panel with the button and its warning, never converted', () {
      for (final (fitness, reason) in [
        (StreamFitness.special, RealtimeReason.special),
        (StreamFitness.unknown, RealtimeReason.notKnownOrdinary),
      ]) {
        for (final setting in RealtimeConversion.values) {
          final decision = decideRealtime(.opening, _nothingDecodes, _situation(fitness: fitness, setting: setting));
          expect((decision.step, decision.reason), (RealtimeStep.panel, reason), reason: '$setting');
          expect(decision.button, ManualConversion.withWarning);
        }
      }
    });

    test('the server must say it converts: off is off, unknown asks for its answer first', () {
      final off = decideRealtime(.opening, _nothingDecodes, _situation(server: .off));
      expect((off.step, off.reason), (RealtimeStep.panel, RealtimeReason.serverOff));
      expect(off.button, ManualConversion.hidden);
      final unknown = decideRealtime(.opening, _nothingDecodes, _situation(server: .unknown));
      expect((unknown.step, unknown.reason), (RealtimeStep.panel, RealtimeReason.serverUnknown));
      expect(unknown.button, ManualConversion.hidden);
      // The answer came: the same question again
      expect(decideRealtime(.opening, unknown.ladder, _situation()).converts, isTrue);
    });

    test('an unknown server is only asked when its answer is all that is missing', () {
      for (final situation in [
        _situation(server: .unknown, fitness: .special),
        _situation(server: .unknown, fitness: .unknown),
        _situation(server: .unknown, setting: .onRequest),
        _situation(server: .unknown, place: .deviceOnly),
      ]) {
        expect(decideRealtime(.opening, _nothingDecodes, situation).reason, isNot(RealtimeReason.serverUnknown));
      }
    });

    test('only a video of the server on this screen', () {
      for (final place in VideoPlace.values.where((place) => place != VideoPlace.server)) {
        final decision = decideRealtime(.opening, _nothingDecodes, _situation(place: place));
        expect((decision.step, decision.reason), (RealtimeStep.panel, RealtimeReason.noStreamHere), reason: '$place');
      }
    });

    test('a file the user forced plays whatever the check says', () {
      const forced = RealtimeLadder(loaded: .original, original: .cannotPlay, byHand: true);
      for (final setting in RealtimeConversion.values) {
        final decision = decideRealtime(.opening, forced, _situation(setting: setting));
        expect((decision.step, decision.reason), (RealtimeStep.keep, RealtimeReason.chosenByHand));
      }
    });
  });

  group('the setting', () {
    test('only when I ask: no conversion by itself, no offer, the button stays', () {
      final asked = _situation(setting: .onRequest, copyIsLighter: true);
      final before = decideRealtime(.opening, _nothingDecodes, asked);
      expect((before.step, before.reason), (RealtimeStep.panel, RealtimeReason.onRequestOnly));
      expect(before.button, ManualConversion.plain);
      const slow = RealtimeLadder(loaded: .original, original: .tooSlow);
      expect(decideRealtime(.opening, slow, asked).step, RealtimeStep.panel);
      const withCopy = RealtimeLadder(loaded: .original, copy: .mayPlay, frameShown: true);
      for (final signal in _offerSignals.keys) {
        expect(decideRealtime(signal, withCopy, asked).step, RealtimeStep.keep, reason: '$signal');
        // A stream that failed does not open the way to an offer
        expect(
          decideRealtime(signal, withCopy.pressed(.stream), asked).step,
          RealtimeStep.keep,
          reason: '$signal, the stream opens',
        );
        const failed = RealtimeLadder(loaded: .original, copy: .mayPlay, streamFailed: true);
        expect(decideRealtime(signal, failed, asked).step, RealtimeStep.keep, reason: '$signal, the stream failed');
      }
    });

    test('only when I ask: the other file of the server still takes over, as today', () {
      const ladder = RealtimeLadder(loaded: .original, copy: .mayPlay);
      final decision = decideRealtime(.cannotPlay, ladder, _situation(setting: .onRequest));
      expect((decision.step, decision.version), (RealtimeStep.change, PlayedVersion.copy));
    });

    test('always: an ordinary video starts from the stream', () {
      for (final ladder in const [
        RealtimeLadder(loaded: .original),
        RealtimeLadder(loaded: .copy, copy: .mayPlay),
        RealtimeLadder(loaded: .original, original: .tooSlow),
        _nothingDecodes,
      ]) {
        expect(decideRealtime(.opening, ladder, _situation(setting: .always)).converts, isTrue, reason: '$ladder');
      }
    });

    test('always: a special or unknown video keeps its original, and so does a server that does not convert', () {
      for (final (situation, reason) in [
        (_situation(setting: .always, fitness: .special), RealtimeReason.special),
        (_situation(setting: .always, fitness: .unknown), RealtimeReason.notKnownOrdinary),
        (_situation(setting: .always, server: .off), RealtimeReason.serverOff),
        (_situation(setting: .always, server: .unknown), RealtimeReason.serverUnknown),
        (_situation(setting: .always, place: .casting), RealtimeReason.noStreamHere),
      ]) {
        final decision = decideRealtime(.opening, const RealtimeLadder(loaded: .original), situation);
        expect((decision.step, decision.reason), (RealtimeStep.keep, reason));
      }
    });

    test('always: a stream that does not open leaves the file, which plays', () {
      final opening = decideRealtime(.opening, const RealtimeLadder(loaded: .original), _situation(setting: .always));
      final decision = decideRealtime(.streamNotOpened, opening.ladder, _situation(setting: .always));
      expect((decision.step, decision.ladder.loaded), (RealtimeStep.keep, PlayedVersion.original));
      expect(decideRealtime(.opening, decision.ladder, _situation(setting: .always)).converts, isFalse);
    });
  });

  group('the ladder', () {
    test('the original fails: the copy, then the stream, then the panel', () {
      const start = RealtimeLadder(loaded: .original, copy: .mayPlay);
      final copy = decideRealtime(.cannotPlay, start, _situation());
      expect((copy.step, copy.version), (RealtimeStep.change, PlayedVersion.copy));
      expect(copy.ladder.loaded, PlayedVersion.copy);
      final stream = decideRealtime(.cannotPlay, copy.ladder, _situation());
      expect(stream.converts, isTrue);
      final end = decideRealtime(.cannotPlay, stream.ladder.streamLoaded(), _situation());
      expect((end.step, end.reason), (RealtimeStep.panel, RealtimeReason.streamFailed));
      expect(end.button, ManualConversion.plain, reason: 'the button may try again');
    });

    test('the copy fails first: the original, then the stream', () {
      const start = RealtimeLadder(loaded: .copy, copy: .mayPlay);
      final original = decideRealtime(.cannotPlay, start, _situation());
      expect((original.step, original.version), (RealtimeStep.change, PlayedVersion.original));
      expect(decideRealtime(.cannotPlay, original.ladder, _situation()).converts, isTrue);
    });

    test('no copy, or one that is known not to decode: the stream at once', () {
      for (final copy in [StoredFile.absent, StoredFile.cannotPlay]) {
        final ladder = RealtimeLadder(loaded: .original, copy: copy);
        expect(decideRealtime(.cannotPlay, ladder, _situation()).converts, isTrue);
      }
    });

    test('the other file was measured too slow: an offer, not a conversion', () {
      const ladder = RealtimeLadder(loaded: .original, copy: .tooSlow);
      final decision = decideRealtime(.cannotPlay, ladder, _situation());
      expect((decision.step, decision.version), (RealtimeStep.offer, PlayedVersion.stream));
    });

    test('after a picture was shown: the other file as today, then the panel with the button', () {
      final start = const RealtimeLadder(loaded: .original, copy: .mayPlay).showedFrame();
      final copy = decideRealtime(.cannotPlay, start, _situation());
      expect((copy.step, copy.version), (RealtimeStep.change, PlayedVersion.copy));
      final end = decideRealtime(.cannotPlay, copy.ladder, _situation());
      expect((end.step, end.reason), (RealtimeStep.panel, RealtimeReason.frameShown));
      expect(end.button, ManualConversion.plain);
      for (final setting in RealtimeConversion.values) {
        expect(decideRealtime(.cannotPlay, _originalPlays, _situation(setting: setting)).step, RealtimeStep.panel);
      }
    });

    test('a file chosen by hand never switches: its failure is the panel with the button', () {
      for (final ladder in [
        const RealtimeLadder(loaded: .original, copy: .mayPlay, byHand: true),
        const RealtimeLadder(loaded: .original, copy: .mayPlay).pressed(.copy),
        const RealtimeLadder(loaded: .original).pressed(.original),
      ]) {
        final decision = decideRealtime(.cannotPlay, ladder, _situation());
        expect((decision.step, decision.reason), (RealtimeStep.panel, RealtimeReason.chosenByHand));
        expect(decision.button, ManualConversion.plain);
      }
    });

    test('a file that stopped without a reason is no decoder that refused it: the panel, and it is not failed', () {
      const ladder = RealtimeLadder(loaded: .original, copy: .mayPlay);
      final decision = decideRealtime(.stopped, ladder, _situation());
      expect((decision.step, decision.reason), (RealtimeStep.panel, RealtimeReason.stopped));
      expect(decision.ladder, ladder);
      final stream = decideRealtime(.stopped, ladder.pressed(.stream).streamLoaded(), _situation());
      expect((stream.step, stream.ladder.streamFailed), (RealtimeStep.panel, true));
    });

    test('a network error changes nothing, wherever it happens', () {
      for (final ladder in [
        _nothingDecodes,
        _originalPlays,
        const RealtimeLadder(loaded: .copy, copy: .mayPlay),
        const RealtimeLadder(loaded: .original).pressed(.stream),
        const RealtimeLadder(loaded: .original).pressed(.stream).streamLoaded(),
      ]) {
        for (final setting in RealtimeConversion.values) {
          final decision = decideRealtime(.network, ladder, _situation(setting: setting));
          expect((decision.step, decision.reason), (RealtimeStep.keep, RealtimeReason.network));
          expect(decision.ladder, ladder);
        }
      }
    });

    test('the file fails while the stream opens: the stream goes on opening, the failure is kept', () {
      final ladder = _originalPlays.pressed(.stream);
      final decision = decideRealtime(.cannotPlay, ladder, _situation());
      expect((decision.step, decision.reason), (RealtimeStep.keep, RealtimeReason.streamOpens));
      expect(decision.ladder.original, StoredFile.cannotPlay);
      expect(decision.ladder.streamFailed, isFalse);
      expect(decideRealtime(.stopped, ladder, _situation()).step, RealtimeStep.keep);
      // And it does not open either: nothing is left
      final end = decideRealtime(.streamNotOpened, decision.ladder, _situation());
      expect((end.step, end.ladder.streamOpens), (RealtimeStep.panel, false));
    });

    test('a stream that does not open after everything failed: the panel, not a second try', () {
      final opening = decideRealtime(.opening, _nothingDecodes, _situation());
      final decision = decideRealtime(.streamNotOpened, opening.ladder, _situation());
      expect((decision.step, decision.reason), (RealtimeStep.panel, RealtimeReason.streamFailed));
      expect(decideRealtime(.opening, decision.ladder, _situation()).step, RealtimeStep.panel);
    });

    test('a stream that does not open changes nothing for the file that plays, one measured too slow included', () {
      const slow = RealtimeLadder(loaded: .original, original: .tooSlow, frameShown: true);
      for (final ladder in [_originalPlays, slow]) {
        final decision = decideRealtime(.streamNotOpened, ladder.pressed(.stream), _situation());
        expect((decision.step, decision.ladder.loaded), (RealtimeStep.keep, PlayedVersion.original));
      }
    });

    test('the answer of a stream nobody waits for any more changes nothing', () {
      final ladder = _originalPlays.pressed(.stream).pressed(.original);
      final decision = decideRealtime(.streamNotOpened, ladder, _situation());
      expect(decision.step, RealtimeStep.keep);
      expect(decision.ladder, ladder);
    });

    test('the press of the user goes anywhere, a stream or a file that failed included', () {
      const end = RealtimeLadder(loaded: .stream, original: .cannotPlay, copy: .cannotPlay, streamFailed: true);
      final again = end.pressed(.stream);
      expect((again.streamOpens, again.streamFailed), (true, false));
      expect(end.pressed(.original).loaded, PlayedVersion.original);
      expect(end.pressed(.copy).loaded, PlayedVersion.copy);
    });

    test('a late answer of the decoder check counts, but never brings back a file that failed', () {
      const ladder = RealtimeLadder(loaded: .original, original: .cannotPlay, copy: .mayPlay);
      final told = ladder.knowing(original: .mayPlay, copy: .cannotPlay);
      expect((told.original, told.copy), (StoredFile.cannotPlay, StoredFile.cannotPlay));
      expect(told.knowing(copy: .mayPlay).copy, StoredFile.cannotPlay);
      expect(ladder.knowing(copy: .tooSlow).copy, StoredFile.tooSlow);
    });

    test('the exif arrives between two failures: ordinary opens the way, special closes it', () {
      const ladder = RealtimeLadder(loaded: .original, copy: .mayPlay);
      final first = decideRealtime(.cannotPlay, ladder, _situation(fitness: .unknown));
      expect(first.version, PlayedVersion.copy, reason: 'the files of the server need no exif');
      expect(decideRealtime(.cannotPlay, first.ladder, _situation()).converts, isTrue);
      expect(decideRealtime(.cannotPlay, first.ladder, _situation(fitness: .special)).step, RealtimeStep.panel);
      // It comes after the panel: the same question again
      final panel = decideRealtime(.cannotPlay, first.ladder, _situation(fitness: .unknown));
      expect((panel.step, panel.button), (RealtimeStep.panel, ManualConversion.withWarning));
      expect(decideRealtime(.opening, panel.ladder, _situation()).converts, isTrue);
    });

    test('no order of events gives more than two changes by itself, a version twice, or a second conversion', () {
      const events = [
        RealtimeSignal.cannotPlay,
        RealtimeSignal.stopped,
        RealtimeSignal.slowLink,
        RealtimeSignal.weakDevice,
        RealtimeSignal.streamNotOpened,
        RealtimeSignal.opening,
        // The first picture, and the stream in the player
        'frame',
        'loaded',
      ];
      var walks = 0;
      // Plain checks: two million steps would take a minute through expect
      void check(bool holds, String rule, List<PlayedVersion> played, RealtimeLadder ladder) {
        if (!holds) {
          fail('$rule: $played, $ladder');
        }
      }

      // [played] are the versions the app went through by itself, the one it chose first included
      void walk(RealtimeLadder ladder, RealtimeSituation situation, List<PlayedVersion> played, int offers, int left) {
        walks++;
        check(played.length <= 3, 'two changes at most', played, ladder);
        check(played.toSet().length == played.length, 'no version twice', played, ladder);
        check(offers <= 1, 'one offer', played, ladder);
        if (left == 0) {
          return;
        }
        for (final event in events) {
          if (event == 'frame') {
            walk(ladder.showedFrame(), situation, played, offers, left - 1);
          } else if (event == 'loaded') {
            if (ladder.streamOpens) {
              walk(ladder.streamLoaded(), situation, played, offers, left - 1);
            }
          } else {
            final decision = decideRealtime(event as RealtimeSignal, ladder, situation);
            if (decision.converts) {
              check(!ladder.frameShown, 'no conversion after a picture', played, ladder);
              check(situation.setting != RealtimeConversion.onRequest, 'not when I ask only', played, ladder);
            }
            walk(
              decision.ladder,
              situation,
              [...played, if (decision.step == RealtimeStep.change) decision.version!],
              offers + (decision.step == RealtimeStep.offer ? 1 : 0),
              left - 1,
            );
          }
        }
      }

      for (final setting in RealtimeConversion.values) {
        for (final original in [StoredFile.mayPlay, StoredFile.tooSlow, StoredFile.cannotPlay]) {
          for (final copy in StoredFile.values) {
            for (final loaded in [PlayedVersion.original, if (copy != StoredFile.absent) PlayedVersion.copy]) {
              walk(
                RealtimeLadder(loaded: loaded, original: original, copy: copy),
                _situation(setting: setting, copyIsLighter: true),
                [loaded],
                0,
                5,
              );
            }
          }
        }
      }
      expect(walks, greaterThan(100000));
    });
  });

  group('offers', () {
    test('a slow connection, waits or a weak device: the stream is offered, and nothing changes', () {
      for (final MapEntry(key: signal, value: reason) in _offerSignals.entries) {
        for (final setting in [RealtimeConversion.automatic, RealtimeConversion.always]) {
          final decision = decideRealtime(signal, _originalPlays, _situation(setting: setting));
          expect((decision.step, decision.version), (RealtimeStep.offer, PlayedVersion.stream), reason: '$signal');
          expect(decision.reason, reason);
          expect(decision.ladder.loaded, PlayedVersion.original);
        }
      }
    });

    test('once per video, whatever the reasons', () {
      final offered = decideRealtime(.slowLink, _originalPlays, _situation()).ladder;
      for (final signal in _offerSignals.keys) {
        final decision = decideRealtime(signal, offered, _situation());
        expect((decision.step, decision.reason), (RealtimeStep.keep, RealtimeReason.alreadyOffered));
      }
    });

    test('never for a special or unknown video', () {
      for (final fitness in [StreamFitness.special, StreamFitness.unknown]) {
        for (final signal in _offerSignals.keys) {
          final decision = decideRealtime(
            signal,
            const RealtimeLadder(loaded: .original, copy: .mayPlay),
            _situation(fitness: fitness, copyIsLighter: true),
          );
          expect(decision.step, RealtimeStep.keep, reason: '$fitness, $signal');
          expect(decision.ladder.offered, isFalse);
        }
      }
    });

    test('not for a stream about as heavy as the original; an unknown weight does not stop it', () {
      final heavy = decideRealtime(.slowLink, _originalPlays, _situation(streamIsLighter: false));
      expect((heavy.step, heavy.reason), (RealtimeStep.keep, RealtimeReason.streamTooHeavy));
      expect(heavy.ladder.offered, isFalse);
      expect(decideRealtime(.slowLink, _originalPlays, _situation(streamIsLighter: true)).step, RealtimeStep.offer);
      // Before it plays, the panel takes the place of the offer
      const slow = RealtimeLadder(loaded: .original, original: .tooSlow);
      final panel = decideRealtime(.opening, slow, _situation(streamIsLighter: false));
      expect((panel.step, panel.button), (RealtimeStep.panel, ManualConversion.plain));
    });

    test('the copy first when it is lighter, which needs no conversion', () {
      const ladder = RealtimeLadder(loaded: .original, copy: .mayPlay, frameShown: true);
      for (final server in RealtimeServer.values) {
        final decision = decideRealtime(.slowLink, ladder, _situation(server: server, copyIsLighter: true));
        expect((decision.step, decision.version), (RealtimeStep.offer, PlayedVersion.copy), reason: '$server');
      }
      expect(decideRealtime(.slowLink, ladder, _situation()).version, PlayedVersion.stream);
      // Not when it plays already, nor when it does not decode
      const onCopy = RealtimeLadder(loaded: .copy, copy: .mayPlay);
      expect(decideRealtime(.slowLink, onCopy, _situation(copyIsLighter: true)).version, PlayedVersion.stream);
      const badCopy = RealtimeLadder(loaded: .original, copy: .cannotPlay);
      expect(decideRealtime(.slowLink, badCopy, _situation(copyIsLighter: true)).version, PlayedVersion.stream);
    });

    test('not without the function of the server, after a stream that failed, on the stream, or while it opens', () {
      for (final (ladder, situation) in [
        (_originalPlays, _situation(server: .off)),
        (_originalPlays, _situation(server: .unknown)),
        (_originalPlays, _situation(place: .elsewhere)),
        (const RealtimeLadder(loaded: .original, streamFailed: true), _situation()),
        (const RealtimeLadder(loaded: .stream), _situation()),
        (_originalPlays.pressed(.stream), _situation()),
      ]) {
        expect(decideRealtime(.slowLink, ladder, situation).step, RealtimeStep.keep, reason: '$ladder');
      }
    });
  });

  group('the errors of the players', () {
    test('a decoder that refuses or gives no picture cannot play; a slow server is the network', () {
      expect(signalOfPlaybackError(const NativePlaybackError(.decoder)), RealtimeSignal.cannotPlay);
      expect(signalOfPlaybackError(const NativePlaybackError(.noFrame)), RealtimeSignal.cannotPlay);
      expect(signalOfPlaybackError(const NativePlaybackError(.stalled)), RealtimeSignal.network);
      expect(signalOfPlaybackError(const NativePlaybackError(.stopped)), RealtimeSignal.stopped);
      expect(signalOfPlaybackError(null), RealtimeSignal.stopped);
    });
  });

  group('the version of the stream', () {
    // What Immich 4.0.1 offers for a 4K original once its administrator allows every size and codec
    StreamVariant variant(int index, String codec, int height, int bandwidth) => StreamVariant(
      index: index,
      codec: codec,
      width: (height * 16 / 9).round(),
      height: height,
      bandwidth: bandwidth,
    );
    final variants = [
      variant(0, 'av01.0.04M.08', 480, 1000000),
      variant(1, 'hvc1.1.6.L90.B0', 480, 1300000),
      variant(2, 'avc1.64001f', 480, 2000000),
      variant(3, 'av01.0.05M.08', 720, 2000000),
      variant(4, 'hvc1.1.6.L93.B0', 720, 2700000),
      variant(5, 'avc1.64001f', 720, 4000000),
      variant(6, 'av01.0.08M.08', 1080, 4000000),
      variant(7, 'hvc1.1.6.L120.B0', 1080, 5400000),
      variant(8, 'avc1.640028', 1080, 8000000),
      variant(9, 'avc1.640032', 1440, 16000000),
      variant(10, 'avc1.640033', 2160, 32000000),
    ];
    DecodeVerdict? everything(StreamVariant _) => _verdict(true);
    DecodeVerdict? nothingKnown(StreamVariant _) => null;
    DecodeVerdict? noH264(StreamVariant variant) => _verdict(!variant.codec.startsWith('avc1'));

    test('H.264 at 1080, whatever else the device decodes and the server offers', () {
      expect(chooseVariant(variants, verdictOf: everything)?.index, 8);
      expect(chooseVariant(variants.reversed, verdictOf: everything)?.index, 8);
      expect(chooseVariant(variants, verdictOf: nothingKnown)?.index, 8, reason: 'every device decodes H.264');
    });

    test('HEVC only where H.264 is refused and HEVC is known to decode, never AV1', () {
      expect(chooseVariant(variants, verdictOf: noH264)?.index, 7);
      final withoutH264 = variants.where((variant) => !variant.codec.startsWith('avc1')).toList();
      expect(chooseVariant(withoutH264, verdictOf: everything)?.index, 7);
      expect(chooseVariant(withoutH264, verdictOf: nothingKnown), isNull);
      expect(chooseVariant([variants.first], verdictOf: everything), isNull);
      expect(chooseVariant(const [], verdictOf: everything), isNull);
    });

    test('a size the decoder check refuses, or measured too slow, is left out', () {
      DecodeVerdict? upTo720(StreamVariant variant) => _verdict(variant.height <= 720);
      expect(chooseVariant(variants, verdictOf: upTo720)?.index, 5);
      DecodeVerdict? slow1080(StreamVariant variant) => _verdict(variant.height <= 720, measured: true);
      expect(chooseVariant(variants, verdictOf: slow1080)?.index, 5);
    });

    test('never above the original, except the smallest there is', () {
      expect(chooseVariant(variants, verdictOf: everything, originalShortSide: 900)?.index, 5);
      expect(chooseVariant(variants, verdictOf: everything, originalShortSide: 1080)?.index, 8);
      expect(chooseVariant(variants, verdictOf: everything, originalShortSide: 360)?.index, 2);
    });

    test('the nearest to the screen without exceeding it', () {
      expect(chooseVariant(variants, verdictOf: everything, screenShortSide: 800)?.index, 5);
      expect(chooseVariant(variants, verdictOf: everything, screenShortSide: 2160)?.index, 8);
      expect(chooseVariant(variants, verdictOf: everything, screenShortSide: 320)?.index, 2);
    });

    test('an upright video counts by its short side', () {
      const upright = [
        StreamVariant(index: 5, codec: 'avc1.64001f', width: 720, height: 1280, bandwidth: 4000000),
        StreamVariant(index: 8, codec: 'avc1.640028', width: 1080, height: 1920, bandwidth: 8000000),
      ];
      expect(chooseVariant(upright, verdictOf: everything)?.index, 8);
      expect(chooseVariant(upright, verdictOf: everything, originalShortSide: 720)?.index, 5);
    });

    test('on a slow connection, what fits in 0.8 of its rate, else the smallest', () {
      StreamVariant? at(int? rate) => chooseVariant(variants, verdictOf: everything, slowLink: true, linkBitRate: rate);
      expect(at(10000001)?.index, 8);
      expect(at(10000000)?.index, 5, reason: 'under 0.8, not at it');
      expect(at(4000000)?.index, 2);
      expect(at(1000000)?.index, 2);
    });

    test('on a slow connection whose rate is unknown, 720', () {
      expect(chooseVariant(variants, verdictOf: everything, slowLink: true)?.index, 5);
    });

    test('a rate that is not the cause does not count', () {
      expect(chooseVariant(variants, verdictOf: everything, linkBitRate: 1000000)?.index, 8);
    });

    test('1440 and 2160 are not asked, even alone; the limit is a value a caller can move', () {
      final large = variants.where((variant) => variant.height > 1080);
      expect(chooseVariant(large, verdictOf: everything), isNull);
      expect(chooseVariant(variants, verdictOf: everything, maxShortSide: 2160)?.index, 10);
    });

    test('worth offering up to 70 percent of the rate of the original', () {
      expect(streamIsLighterThan(bandwidth: 7000000, originalBitRate: 10000000), isTrue);
      expect(streamIsLighterThan(bandwidth: 7000001, originalBitRate: 10000000), isFalse);
      expect(streamIsLighterThan(bandwidth: null, originalBitRate: 10000000), isNull);
      expect(streamIsLighterThan(bandwidth: 7000000, originalBitRate: null), isNull);
      expect(streamIsLighterThan(bandwidth: 7000000, originalBitRate: 0), isNull);
    });
  });
}
