// The photo of a splat scene the computer made (lot DESK-SCENES, plan of the splat photos of 3 November 2026, section
// 12): "<name of the .spz>.jpg" beside it ("moped_splat.jpg" beside "moped_splat.spz"), a splat photo as Save to Immich
// writes one (splat_photo_writer.dart): a poster drawn from the scene (splat_poster_draw.dart; the card with its name
// when it cannot be drawn), our packet with Origin ReconstructedFromPhotos, the date of the photos or of the video it
// was made from and its quality, then the scene the headset opens (the .spz of Headset, the copy for the headset of
// Detailed and Maximum) byte for byte after the poster.
//
// A .spz carries no picture: the folder library lists photos and videos only, so a finished scene never showed in the
// Photos grid (Windows take B4 of 2 December). Its photo is a JPEG of the folder: the library shows it in the grid at
// the date of its source, beside it, with its poster as the thumbnail and the splat badge, and opens the scene from
// there as it does a splat photo of the server (splat_photo_launch.dart). The queue writes it as a companion of the
// .spz (ConversionTools.splatPhoto), after the .spz and its other companions are saved; a photo that cannot be made
// leaves the scene done all the same.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:immich_mobile/domain/models/ai_immersive/immersive_format.dart';
import 'package:immich_mobile/domain/models/splat/splat_header.dart';
import 'package:immich_mobile/domain/models/splat/splat_photo_xmp.dart';
import 'package:immich_mobile/domain/services/splat_photo/splat_photo_exif.dart';
import 'package:immich_mobile/domain/services/splat_photo/splat_photo_writer.dart';
import 'package:immich_mobile/domain/services/splat_photo/splat_poster_card.dart';
import 'package:immich_mobile/domain/services/splat_photo/splat_poster_draw.dart';
import 'package:logging/logging.dart';

final _log = Logger('SplatScenePhoto');

/// The name of the photo of the scene whose .spz is named [spzName]: "moped_splat.jpg" for "moped_splat.spz" (the
/// word "splat" of the name makes the library read its head, isSplatPhotoCandidate)
String splatScenePhotoNameOf(String spzName) => '${fileStem(spzName)}$splatPhotoExtension';

/// What the photo of a scene is made of: the [scene] it carries (the SPZ the headset opens) named [sceneName], the
/// [date] of the photos or of the video it was made from, its [quality]
class SplatScenePhotoRequest {
  const SplatScenePhotoRequest({
    required this.scene,
    required this.sceneName,
    required this.out,
    required this.date,
    required this.quality,
    required this.software,
    required this.creatorTool,
  });

  final File scene;
  final String sceneName;

  /// Where the photo is written (the .part of the companion the queue began)
  final File out;
  final DateTime date;
  final SplatQuality quality;

  /// The EXIF Software and xmp:CreatorTool, as the versions of the queue carry them
  final String software;
  final String creatorTool;
}

/// Writes the photo of a scene (see the top of this file). Throws when it cannot: the queue then leaves the scene alone.
typedef SplatScenePhotoMaker = Future<void> Function(SplatScenePhotoRequest request);

/// The date a scene of members taken at [taken] is shown at: the first of them, else [now]
DateTime splatScenePhotoDateOf(Iterable<DateTime?> taken, DateTime now) =>
    taken.whereType<DateTime>().fold<DateTime?>(
      null,
      (first, time) => first == null || time.isBefore(first) ? time : first,
    ) ??
    now;

/// Writes the photo of [request] (see the top of this file): its poster drawn by [drawPoster] (in an isolate in the
/// app), the card of [drawCard] when that fails, the caption of [caption] for its gaussians, the 3D mark when [mark]
Future<SplatPhotoWritten> writeSplatScenePhoto(
  SplatScenePhotoRequest request, {
  required String Function(int gaussians) caption,
  required String Function(int gaussians) cardLine,
  bool mark = true,
  Future<Uint8List> Function(File scene, SplatHead head, bool mark)? drawPoster,
  Future<Uint8List> Function(String name, String line, bool mark)? drawCard,
}) async {
  final length = await request.scene.length();
  final raf = await request.scene.open();
  final Uint8List first;
  try {
    first = await raf.read(math.min(splatHeadBytes, length));
  } finally {
    await raf.close();
  }
  final head = probeSplatHead(first, length);
  if (head is! SplatHead || head.format != SplatFormat.spz) {
    throw SplatPhotoWriteException(SplatPhotoWriteProblem.notSpz, '${request.sceneName}: $head');
  }
  Uint8List poster;
  var posterKind = SplatPosterKind.render;
  try {
    poster = await (drawPoster ?? _drawInIsolate)(request.scene, head, mark);
  } catch (error) {
    _log.info('The poster of ${request.sceneName} is the card: $error');
    poster = await (drawCard ?? _card)(request.sceneName, cardLine(head.gaussians), mark);
    posterKind = SplatPosterKind.card;
  }
  return writeSplatPhotoFileInIsolate(
    spz: request.scene,
    posterJpeg: poster,
    meta: SplatPhotoMeta(
      name: request.sceneName,
      date: SplatPhotoDate.of(request.date),
      software: request.software,
      creatorTool: request.creatorTool,
      description: caption(head.gaussians),
      poster: posterKind,
      origin: splatPhotoOriginReconstructed,
      quality: request.quality.name,
    ),
    out: request.out,
  );
}

Future<Uint8List> _drawInIsolate(File scene, SplatHead head, bool mark) async =>
    (await drawSplatPosterInIsolate(path: scene.path, head: head, mark: mark)).jpeg;

Future<Uint8List> _card(String name, String line, bool mark) =>
    drawSplatPosterCard(name: name, countLine: line, mark: mark);
