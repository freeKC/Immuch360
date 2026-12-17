// What a selection offers on the page of the files opened with the program (opened_files.page.dart), on a computer.
// The page selects as a folder of the library does (lib/desktop/selection); its actions are those of the library that
// only read the files:
// - "Upload to Immich (N)" first, with a server: the files of the selection the server is not known to hold, as the
//   viewer of one file sends it (UploadAction), behind the same progress dialog and with the same message at the end
//   (kept when a new drop replaces the page during the upload); the other file of a split 360° recording (the _00_
//   and _10_ files of an Insta360 pair) goes with the one selected when the page holds it, since one is no recording
//   without the other. N is what the app knows: the files it sends. An opened file has no server id, so one sent
//   earlier (from the website, say) counts again; the server keeps a single copy and answers that it has it;
// - Share (Copy, Save to a folder, the share window of the system), which copies the files elsewhere;
// - Copy, in the menu of a right click and by Control C, through the selection of the timeline.
// Left out, so that nothing here changes the files: Delete and Free up space (they delete), the AI entries (they write
// new files next to the originals or into the library), Add to album and Download (the files are not on the server),
// Troubleshoot (it reads the tables of the library, which do not hold these files).

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/desktop/files/opened_files.dart';
import 'package:immich_mobile/desktop/selection/timeline_selection.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/services/raw/raw_360_detection.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/actions/action.dart';
import 'package:immich_mobile/presentation/actions/action.widget.dart';
import 'package:immich_mobile/presentation/actions/share.action.dart';
import 'package:immich_mobile/presentation/actions/upload.action.dart';
import 'package:immich_mobile/presentation/widgets/bottom_sheet/base_bottom_sheet.widget.dart';
import 'package:immich_mobile/providers/infrastructure/local_session.provider.dart';
import 'package:immich_mobile/providers/timeline/multiselect.provider.dart';
import 'package:path/path.dart' as p;

/// The files the page shows, given by the page to the actions of its selection (overridden in the page's scope)
final openedBatchProvider = Provider<OpenedBatch?>((_) => null, dependencies: const []);

/// Whether a server takes the files of the page: the server of the session; the integration test stands one in
final openedFilesHaveServerProvider = Provider<bool>((ref) => ref.watch(hasServerProvider));

/// The files of [selected] to send to the server, in the order of [batch]: those the server is not known to hold, each
/// with the other file of its split 360° recording when [batch] holds it, once each
List<LocalAsset> openedFilesToSend(Iterable<BaseAsset> selected, OpenedBatch? batch) {
  final chosen = {
    for (final asset in selected)
      if (asset is LocalAsset && !asset.isMerged) asset.id,
  };
  if (batch == null) {
    return [
      for (final asset in selected)
        if (asset is LocalAsset && chosen.contains(asset.id)) asset,
    ];
  }
  String key(String path) => p.normalize(path).toLowerCase();
  final byPath = {for (final file in batch.files) key(file.path): file};
  final pairs = <String>{};
  for (final file in batch.files) {
    final pair = splitPairOf(file.asset.name);
    if (pair == null || !chosen.contains(file.asset.id)) {
      continue;
    }
    final sibling = byPath[key(p.join(p.dirname(file.path), pair.siblingName))];
    if (sibling != null && !sibling.asset.isMerged) {
      pairs.add(sibling.asset.id);
    }
  }
  final seen = <String>{};
  return [
    for (final file in batch.files)
      if ((chosen.contains(file.asset.id) || pairs.contains(file.asset.id)) && seen.add(file.asset.id)) file.asset,
  ];
}

/// "Upload to Immich (N)" for the selection of the page, see the top of this file
class OpenedFilesUploadAction extends ActionBuilder {
  const OpenedFilesUploadAction();

  @override
  ActionItem? create(BuildContext context, WidgetRef ref) {
    if (!ref.watch(openedFilesHaveServerProvider)) {
      return null;
    }
    final selected = ref.watch(multiSelectProvider.select((state) => state.selectedAssets));
    final files = openedFilesToSend(selected, ref.watch(openedBatchProvider));
    if (files.isEmpty) {
      return null;
    }
    return ActionItem(
      icon: Icons.backup_outlined,
      label: context.t.upload_to_immich(count: files.length),
      onAction: () => uploadAssetsToImmich(context, ref, files, showProgress: true),
    );
  }
}

/// The actions of the page for its selection, in their order
const _actions = <ActionBuilder>[OpenedFilesUploadAction(), ShareAction(source: ActionSource.timeline)];

/// The entries of the menu of a right click on the page, before Copy, Select all and Unselect all
List<Widget> openedFilesMenu(BuildContext context, WidgetRef ref) => [
  ?desktopSelectionMenuEntryOf(context, ref, _actions[0], 'desktop_selection_upload'),
  ?desktopSelectionMenuEntryOf(context, ref, _actions[1], 'desktop_selection_share'),
];

/// The bottom sheet of a selection on the page
class OpenedFilesBottomSheet extends StatelessWidget {
  const OpenedFilesBottomSheet({super.key});

  @override
  Widget build(BuildContext context) => BaseBottomSheet(
    initialChildSize: 0.2,
    minChildSize: 0.15,
    maxChildSize: 0.2,
    shouldCloseOnMinExtent: false,
    actions: [for (final action in _actions) ActionColumnButton(action: action)],
  );
}
