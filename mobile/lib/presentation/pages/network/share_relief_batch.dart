// "AI relief of the whole folder" on the folder page of a share, on a Meta Quest (GitHub issue 19): the headset makes
// the relief of every photo of the folder in one go (see relief_batch.dart), so that the photos then show in relief at
// once on the big screen, browsed with previous, next or the slideshow. The depth model is installed first when it is
// missing, as for the "AI relief" button. A dialog shows n of N, the photo under way and Cancel, then what was done.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/ai_immersive/ai_components_manifest.dart';
import 'package:immich_mobile/domain/models/ai_immersive/relief_strength.dart';
import 'package:immich_mobile/domain/models/ai_immersive/stereo_pair_requests.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/models/view_rotation.dart';
import 'package:immich_mobile/domain/services/ai_immersive/ai_components_service.dart';
import 'package:immich_mobile/domain/services/ai_immersive/quest_relief.dart';
import 'package:immich_mobile/domain/services/ai_immersive/relief_batch.dart';
import 'package:immich_mobile/domain/services/immersive_navigation.service.dart';
import 'package:immich_mobile/domain/services/network_media.service.dart';
import 'package:immich_mobile/domain/services/tiff_photos.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/pages/network/share_flat_screen_navigator.dart';
import 'package:immich_mobile/presentation/widgets/ai_immersive/install_sheet.dart';
import 'package:immich_mobile/presentation/widgets/ai_immersive/relief_button.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/immersive_viewer.dart';
import 'package:immich_mobile/providers/ai_immersive/ai_components.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/spherical_probe.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/view_rotation.provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:logging/logging.dart';

final _log = Logger('ShareReliefBatch');

/// The key of the folder action, for the tests
const shareReliefFolderButtonKey = Key('network_browser_relief_folder');

/// The photos of a folder a batch takes, in the order of the folder: its photos without the TIFFs, which the headset
/// does not decode
List<NetworkEntry> shareReliefCandidates(List<NetworkEntry> media) => [
  for (final entry in media)
    if (entry.isImage && !entry.isVideo && !isTiffPhoto(entry.name, mimeType: entry.mimeType)) entry,
];

/// The photo [entry] of the share [sourceId] ready for the headset, read at [url]: [info] is what its file declares,
/// null when it could not be read (passed over); a photo that has its own 3D view, carries a scene or is 360° is
/// passed over too, as on the big screen (see shareFlatScreenRequestOf with [flat3dByName]). Else the relief request
/// its "AI relief" button sends, from [model] at [modelPath], with [strength], [mode] and its kept [quarterTurns]: the
/// same key of the relief cache.
ReliefBatchPhoto? shareReliefBatchPhoto({
  required NetworkEntry entry,
  required Uri url,
  required NetworkMediaInfo? info,
  required String sourceId,
  required String modelPath,
  required AiComponent model,
  int quarterTurns = 0,
  ReliefStrength strength = ReliefStrength.normal,
  ReliefViewMode mode = ReliefViewMode.stereo,
  bool flat3dByName = false,
}) {
  if (info == null) {
    return null;
  }
  final request = questReliefRequest(
    modelPath: modelPath,
    model: model,
    identity: reliefIdentityOfShareFile(
      sourceId: sourceId,
      path: entry.path,
      size: entry.size,
      modified: entry.modified,
    ),
    quarterTurns: quarterTurns,
    mode: mode,
    strength: strength,
  );
  final stereo = shareFlatScreenRequestOf(entry, info, flat3dByName: flat3dByName, relief: (_) => request);
  return stereo is DepthReliefStereoPhotoRequest ? ReliefBatchPhoto(url: url.toString(), request: request) : null;
}

/// The words of [reason], why the headset stopped the batch
String reliefBatchStopText(Translations t, ReliefMapOutcome reason) => switch (reason) {
  ReliefMapOutcome.tooWarm => t.ai_immersive_unavailable_too_warm,
  ReliefMapOutcome.notEnoughMemory => t.ai_immersive_unavailable_memory,
  ReliefMapOutcome.notInThisVersion => t.ai_immersive_unavailable_build,
  ReliefMapOutcome.modelMissing => t.ai_immersive_unavailable_missing,
  ReliefMapOutcome.modelDamaged => t.ai_immersive_unavailable_damaged,
  _ => t.ai_immersive_relief_failed(reason: reason.name),
};

/// The folder action: installs the depth model when it is missing (the install sheet), then opens the dialog of the
/// batch on the photos of [media] (their URLs in [urls]) of the share [sourceId]. Nothing when the model is still not
/// there; a message says why.
Future<void> startShareReliefBatch(
  BuildContext context,
  WidgetRef ref, {
  required String sourceId,
  required List<NetworkEntry> media,
  required Map<String, Uri> urls,
}) async {
  // Read before the first await: the page may be gone by then
  final t = context.t;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final service = ref.read(aiComponentsServiceProvider);
  final model = ref.read(reliefComponentsProvider).firstWhere((component) => component.kind == AiComponentKind.model);
  var file = await service.verifiedFile(model);
  if (file == null) {
    if (!context.mounted) {
      return;
    }
    final installed = await showAiInstallSheet(
      context,
      aiMissingComponents(service, ref.read(reliefComponentsProvider)),
    );
    if (!installed) {
      return;
    }
    file = await service.verifiedFile(model);
  }
  if (file == null) {
    final damaged = service.statusOf(model).state == AiComponentState.damaged;
    messenger?.showSnackBar(
      SnackBar(content: Text(damaged ? t.ai_immersive_unavailable_damaged : t.ai_immersive_unavailable_missing)),
    );
    return;
  }
  if (!context.mounted) {
    return;
  }
  final photos = [
    for (final entry in shareReliefCandidates(media))
      if (urls[entry.path] case final Uri url) (entry: entry, url: url),
  ];
  final modelPath = file.path;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ShareReliefBatchDialog(sourceId: sourceId, photos: photos, modelPath: modelPath, model: model),
  );
}

/// The dialog of a batch: what it does and how many photos before Start, then n of N, the photo under way and Cancel,
/// then what was done and Close
class ShareReliefBatchDialog extends ConsumerStatefulWidget {
  const ShareReliefBatchDialog({
    super.key,
    required this.sourceId,
    required this.photos,
    required this.modelPath,
    required this.model,
  });

  final String sourceId;
  final List<ImmersiveFolderItem> photos;
  final String modelPath;
  final AiComponent model;

  @override
  ConsumerState<ShareReliefBatchDialog> createState() => _ShareReliefBatchDialogState();
}

class _ShareReliefBatchDialogState extends ConsumerState<ShareReliefBatchDialog> {
  ReliefBatch<ImmersiveFolderItem>? _batch;
  late ReliefBatchProgress _progress = ReliefBatchProgress(
    total: widget.photos.length < reliefBatchMaxPhotos ? widget.photos.length : reliefBatchMaxPhotos,
  );

  @override
  void dispose() {
    // Leaving the dialog any other way than its buttons stops the batch too
    _batch?.cancel();
    super.dispose();
  }

  void _start() {
    final api = ref.read(immersiveApiProvider);
    final session = ref.read(immersiveSessionProvider);
    final service = ref.read(networkMediaServiceProvider);
    final client = ref.read(networkBridgeClientProvider);
    final read = ProviderScope.containerOf(context, listen: false).read;
    var config = ref.read(appConfigProvider);
    var rotations = ref.read(viewRotationsProvider);
    final batch = ReliefBatch<ImmersiveFolderItem>(
      items: widget.photos,
      nameOf: (photo) => photo.entry.name,
      prepare: (photo) async {
        try {
          // Read at each photo: a strength chosen in the viewer meanwhile applies to the next one
          config = read(appConfigProvider);
          rotations = read(viewRotationsProvider);
        } catch (_) {
          // The page is gone: what was read last stands
        }
        final entry = photo.entry;
        var info = service.cached(entry);
        if (info == null) {
          try {
            info = await service
                .detect(entry, httpRangeReader(client, photo.url), thorough: true)
                .timeout(immersiveFolderFileTimeout);
          } on TimeoutException {
            _log.info('${entry.name} took too long to read, passed over');
          }
        }
        return shareReliefBatchPhoto(
          entry: entry,
          url: photo.url,
          info: info,
          sourceId: widget.sourceId,
          modelPath: widget.modelPath,
          model: widget.model,
          quarterTurns: viewRotationShareTurnsOf(
            rotations,
            widget.sourceId,
            entry.path,
            size: entry.size,
            modifiedMs: entry.modified?.millisecondsSinceEpoch,
          ),
          strength: config.aiImmersive.questStrength,
          mode: config.aiImmersive.questMode,
          flat3dByName: config.viewer.flat3dByName,
        );
      },
      makeMap: api.makeReliefMap,
      endMaps: api.endReliefMaps,
      viewerOpen: () => session.isOpen,
      onProgress: (progress) {
        if (mounted) {
          setState(() => _progress = progress);
        }
      },
    );
    setState(() => _batch = batch);
    unawaited(batch.run());
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final progress = _progress;
    final started = _batch != null;
    final String text;
    if (!started) {
      text = progress.total < widget.photos.length
          ? '${t.ai_immersive_relief_folder_intro(count: widget.photos.length)}\n\n'
                '${t.ai_immersive_relief_folder_limit(count: reliefBatchMaxPhotos)}'
          : t.ai_immersive_relief_folder_intro(count: widget.photos.length);
    } else {
      text = switch (progress.state) {
        ReliefBatchState.finished => t.ai_immersive_relief_folder_done(
          made: progress.made,
          kept: progress.kept,
          passed: progress.passed,
        ),
        ReliefBatchState.cancelled => t.ai_immersive_relief_folder_cancelled(
          done: progress.done,
          total: progress.total,
        ),
        ReliefBatchState.stopped => t.ai_immersive_relief_folder_stopped(
          done: progress.done,
          total: progress.total,
          reason: reliefBatchStopText(t, progress.stopReason ?? ReliefMapOutcome.failed),
        ),
        ReliefBatchState.paused => t.ai_immersive_relief_folder_paused,
        _ => progress.current ?? '',
      };
    }
    return AlertDialog(
      key: const Key('share_relief_batch_dialog'),
      title: Text(t.ai_immersive_relief_folder),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (started) ...[
            Text(
              t.ai_immersive_relief_folder_progress(done: progress.done, total: progress.total),
              key: const Key('share_relief_batch_progress'),
              style: context.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: progress.total == 0 ? 1 : progress.done / progress.total),
            const SizedBox(height: 12),
          ],
          Text(text, key: const Key('share_relief_batch_text'), maxLines: 6, overflow: TextOverflow.ellipsis),
        ],
      ),
      actions: [
        if (!started) ...[
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(t.cancel)),
          FilledButton(
            key: const Key('share_relief_batch_start'),
            onPressed: widget.photos.isEmpty ? null : _start,
            child: Text(t.start),
          ),
        ] else if (!progress.isOver)
          TextButton(
            key: const Key('share_relief_batch_cancel'),
            onPressed: () => _batch?.cancel(),
            child: Text(t.cancel),
          )
        else
          FilledButton(
            key: const Key('share_relief_batch_close'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(t.close),
          ),
      ],
    );
  }
}
