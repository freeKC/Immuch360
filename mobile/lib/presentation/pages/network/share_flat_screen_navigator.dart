// Previous and next on the big screen of the Meta Quest among the photos of a folder of a share (GitHub issue 19): from
// a photo of a share opened with "View on a big screen", in 3D or with "AI relief", the thumbstick, the panel and the
// slideshow of the viewer go through the other photos of its folder, which come at the size and the place the user
// set, as from a photo of the library (flat_screen_navigator.dart). What each photo becomes follows the buttons of the
// photo page of the shares:
//
// * passed over: a video (its own screen), a file the viewer shows as 360°, the raw file of a 360° camera, a photo
//   that carries a 3D scene, a TIFF this headset cannot decode, and a file whose head could not be read in time;
// * an Apple spatial photo and a photo of two eyes side by side go on the quad with both eyes, and so does a photo
//   whose name says its eyes are one above the other while "3D by file name" is on;
// * any other photo is a relief when the opening was one and the depth model is there, at the strength and first view
//   of the settings read at that photo, else one picture on the big screen.

import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:immich_mobile/domain/models/ai_immersive/immersive_format.dart';
import 'package:immich_mobile/domain/models/ai_immersive/relief_strength.dart';
import 'package:immich_mobile/domain/models/ai_immersive/stereo_pair_requests.dart';
import 'package:immich_mobile/domain/models/flat_stereo.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/services/ai_immersive/quest_relief.dart';
import 'package:immich_mobile/domain/services/immersive_navigation.service.dart';
import 'package:immich_mobile/domain/services/network_media.service.dart';
import 'package:immich_mobile/domain/services/raw/raw_360_detection.dart';
import 'package:immich_mobile/domain/services/tiff_decoder.dart';
import 'package:immich_mobile/platform/immersive_api.g.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/immersive_tiff.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/immersive_viewer.dart';
import 'package:immich_mobile/providers/asset_viewer/spherical_probe.provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:logging/logging.dart';

final _log = Logger('ShareFlatScreenNavigator');

/// What the photo [entry] of a share becomes on the flat screen, from what its file declares ([info]): null for a file
/// passed over. [flat3dByName] is the "3D by file name" setting; [relief] gives the relief request of a photo when the
/// opening was a relief and the headset may make one, null for the big screen.
StereoPhotoRequest? shareFlatScreenRequestOf(
  NetworkEntry entry,
  NetworkMediaInfo info, {
  bool flat3dByName = false,
  DepthReliefRequest? Function(NetworkEntry entry)? relief,
}) {
  if (!entry.isImage || entry.isVideo) {
    return null;
  }
  if (info.is360 || info.scene != null || info.rawKind != null || isRawPhotoName(entry.name)) {
    return null;
  }
  final pair = info.stereoPair;
  if (pair != null) {
    return StereoPhotoRequest.heic(pair);
  }
  final sideBySide = info.stereoPhoto;
  if (sideBySide != null) {
    // A 3D photo of a newer format keeps its greyed "View in 3D" on its page: passed over here
    final request = sideBySide.request;
    return request == null ? null : StereoPhotoRequest.sbs(request);
  }
  final stacked = flat3dByName ? stackedPhotoFormatOf(entry.name) : null;
  if (stacked != null) {
    return StereoPhotoRequest.flat3d(Flat3dRequest(stacked));
  }
  final reliefRequest = relief?.call(entry);
  return reliefRequest != null ? StereoPhotoRequest.relief(reliefRequest) : const StereoPhotoRequest.bigScreen();
}

/// The relief request of the photo [entry] of the share [sourceId] reached from the relief [opening]: the same model,
/// the [strength] and the first view [mode] of the settings read at that photo, the [quarterTurns] kept for its file,
/// and its own key of the relief cache, the one its "AI relief" button and the conversion of its folder use
DepthReliefRequest shareReliefRequestOf(
  DepthReliefRequest opening, {
  required String sourceId,
  required NetworkEntry entry,
  required int quarterTurns,
  required ReliefStrength strength,
  required ReliefViewMode mode,
}) {
  final turns = quarterTurns & 3;
  final identity = reliefIdentityOfShareFile(
    sourceId: sourceId,
    path: entry.path,
    size: entry.size,
    modified: entry.modified,
  );
  return DepthReliefRequest(
    model: opening.model,
    modelSize: opening.modelSize,
    modelId: opening.modelId,
    cacheKey: reliefCacheKey(
      identity: identity,
      modelId: opening.modelId,
      parallax: strength.parallax,
      quarterTurns: turns,
    ),
    parallax: strength.parallax,
    convergence: ReliefV1.convergence,
    quarterTurns: turns,
    mode: mode,
  );
}

/// Previous and next among the photos of a folder of a share for the flat screen of the immersive viewer, opened from
/// the photo page of the share on its photo at [index] of [items] (see the top of this file). What a file declares is
/// read as for the 360° files of a folder (see FolderImmersiveNavigator): from memory when the browser or an earlier
/// search read it, else through the media bridge with [client], for [fileTimeout] at most each. A TIFF goes as a JPEG
/// made in [tiffJpegs] on a headset that decodes none.
///
/// Photos only: nothing plays, and the page of the share stays on the photo it opened.
class ShareFlatScreenNavigator implements ImmersiveNavigator {
  ShareFlatScreenNavigator({
    required this._api,
    required this._service,
    required this._client,
    required List<ImmersiveFolderItem> items,
    required int index,
    required ImmersiveRequest request,
    required this._requestOf,
    this.fileTimeout = immersiveFolderFileTimeout,
    this._tiffJpegs,
  }) : _items = List.unmodifiable(items),
       _start = index,
       _startRequest = request,
       _index = index;

  /// Longest wait for what a file declares, see [immersiveFolderFileTimeout]
  final Duration fileTimeout;

  final ImmersiveApi _api;
  final NetworkMediaService _service;
  final http.Client _client;
  final List<ImmersiveFolderItem> _items;
  final int _start;
  final ImmersiveRequest _startRequest;
  final StereoPhotoRequest? Function(NetworkEntry entry, NetworkMediaInfo info) _requestOf;
  final TiffJpegCache? _tiffJpegs;
  int _index;
  // The files found not to open while this viewer is open (a TIFF that does not decode), which the searches then skip
  final _unplayable = <int>{};
  // What the files declare, kept from the search for the one it finds
  final _infos = <int, NetworkMediaInfo>{};

  /// The file the viewer shows, as far as this navigator knows
  NetworkEntry get currentEntry => _items[_index].entry;

  @override
  Future<bool> showAdjacent(ImmersiveAdjacentRequest request) async {
    var from = _index;
    var budget = immersiveFolderSearchLimit;
    while (budget > 0 && !request.isCancelled) {
      final found = await findAdjacentImmersiveInFolder<int>(
        items: [for (var index = 0; index < _items.length; index++) index],
        index: from,
        step: request.step,
        isCapable: (index) => _isCapable(index, request),
        limit: budget,
        isCancelled: () => request.isCancelled,
      );
      if (found == null) {
        return false;
      }
      budget -= (found.index - from).abs();
      from = found.index;
      final item = _items[found.index];
      final ImmersiveRequest shownRequest;
      try {
        shownRequest = found.index == _start ? _startRequest : await _immersiveRequest(item, _infos[found.index]!);
      } on TiffDecodeException catch (error) {
        _log.info('Skipping the TIFF ${item.entry.name} on the flat screen: $error');
        _unplayable.add(found.index);
        continue;
      } catch (error, stackTrace) {
        // One file that cannot be prepared does not stop the slideshow: the next one may do
        _log.warning('Could not prepare ${item.entry.name} for the flat screen', error, stackTrace);
        _unplayable.add(found.index);
        continue;
      }
      _log.info('${request.step > 0 ? 'Next' : 'Previous'} photo of the share on the flat screen: ${item.entry.name}');
      final shown = await request.show((requestId) => showImmersiveRequest(_api, requestId, shownRequest));
      if (shown) {
        _index = found.index;
      }
      return shown;
    }
    return false;
  }

  Future<bool> _isCapable(int index, ImmersiveAdjacentRequest request) async {
    if (index == _start) {
      return true;
    }
    final entry = _items[index].entry;
    if (_unplayable.contains(index) || entry.isVideo || !entry.isImage) {
      return false;
    }
    final info = await _detect(index, request);
    if (info == null) {
      return false;
    }
    _infos[index] = info;
    return _requestOf(entry, info) != null;
  }

  /// What the viewer is given for [item]: its URL, or the JPEG of a TIFF, and the request of the quad
  Future<ImmersiveRequest> _immersiveRequest(ImmersiveFolderItem item, NetworkMediaInfo info) async {
    final stereo = _requestOf(item.entry, info);
    if (stereo == null) {
      throw StateError('${item.entry.name} no longer shows on the flat screen');
    }
    final jpegs = _tiffJpegs;
    final jpeg = jpegs == null ? null : await shareTiffJpegUrl(jpegs, _client, url: item.url, entry: item.entry);
    return ImmersiveRequest(
      url: jpeg ?? item.url.toString(),
      isVideo: false,
      title: item.entry.name,
      view: stereoPhotoSphereView,
      stereoPair: stereo.toImmersiveJson(),
    );
  }

  /// What the file at [index] declares, null when that is unknown
  Future<NetworkMediaInfo?> _detect(int index, ImmersiveAdjacentRequest request) async {
    final item = _items[index];
    final known = _infos[index] ?? _service.cached(item.entry);
    if (known != null || request.isCancelled) {
      return known;
    }
    try {
      return await _service
          .detect(item.entry, httpRangeReader(_client, item.url), thorough: true, isWanted: () => !request.isCancelled)
          .timeout(fileTimeout);
    } on TimeoutException {
      _log.info('${item.entry.name} took too long to read, skipped');
      return null;
    }
  }

  @override
  void onProgress(String url, int positionMs, int durationMs) {
    // Photos only: nothing plays
  }

  @override
  void onClosed(String url, ImmersiveStereoLayout stereoLayout, ImmersiveSphereCoverage coverage, int positionMs) {
    // The page of the share stays on the photo it opened: nothing to follow
    _log.fine('The flat screen of the share closed on ${currentEntry.name}');
  }
}
