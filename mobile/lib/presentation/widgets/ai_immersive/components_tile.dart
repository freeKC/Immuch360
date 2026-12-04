// The AI components of this device in the settings (design-final 2026-10-26, sections 2.2, 4.6 and 5; spec 5.2: know
// the space they take, remove them): each component with its name, its licence (a link), its state and sizes (to
// download and on the disk before the installation, from the catalogue), Remove; then the space the folder really
// takes and Remove all. Shared by the computers ("AI and 3D" of This computer, lot A5c) and the Meta Quest (its
// advanced settings, lot A9b), which pass the components of their system and the way to cancel what uses them.
//
// Every Remove asks one question first: what goes and its size, that it can be downloaded again, Cancel the safe
// answer. A removal is refused while a conversion runs: the same question then says that Remove cancels it first,
// never a second question in a row. A file the system keeps (a loaded DLL on Windows) is freed at the next start,
// which the row and a message say. Nothing is downloaded from here unless the user taps Download, which opens the
// install sheet.
//
// On a computer (design-final 2026-10-27, sections 7.1 and 9.1) the tile is given its system and shows the groups of
// features: "3D photos: 116 MB", "3D scenes: 378 MB", and the 360° panoramas once their engine is in the catalogue,
// each with the size of all it needs, a shared component counted in each group (what its Download takes when nothing
// is installed). Each component is listed under the first group that needs it; Download and Remove act on a whole
// group, Remove shown only where it would remove something, and a component another installed group needs stays, its
// row saying which ("Kept while 3D scenes use it"). While the components are being moved to another folder, nothing
// is downloaded nor removed from here. The Quest keeps the one list of phase 1.
//
// An older version waiting for its update (issue 21) says which version is installed and which this app brings, its
// group offers Update in place of Download (the install sheet, which updates it), and a computer passes [onUpdate] for
// the Update of each component (the updater of ai_components_updater.dart, with its pause and its questions).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/ai_immersive/ai_components_manifest.dart';
import 'package:immich_mobile/domain/services/ai_immersive/ai_components_service.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/widgets/ai_immersive/install_sheet.dart';
import 'package:immich_mobile/providers/ai_immersive/ai_components.provider.dart';
import 'package:immich_mobile/utils/bytes_units.dart';
import 'package:logging/logging.dart';

final _log = Logger('AiComponentsTile');

/// See the top of this file. [components] are those of this system (aiComponentsFor); [onCancelConversions] stops
/// what uses them (the conversions on a computer, the relief on the Quest), run when the user answers Remove while
/// one runs. Its future must complete only once nothing uses the components any more (the queue stopped, the ONNX
/// Runtime session or the relief closed): the tile tries the removal right after, and when that try is refused, it
/// says the conversion is still stopping and removes nothing. [canDownload] false (the AI features off) leaves Remove only.
class AiComponentsTile extends ConsumerStatefulWidget {
  const AiComponentsTile({
    super.key,
    this.components = const [],
    required this.onCancelConversions,
    this.canDownload = true,
    this.platform,
    this.onUpdate,
    this.enhanceComponents = const [],
  });

  /// The one list of a system without groups (the Quest)
  final List<AiComponent> components;

  /// The system whose groups of features are shown (a computer); [components] is then left aside
  final AiPlatform? platform;
  final Future<void> Function() onCancelConversions;
  final bool canDownload;

  /// Updates one component whose older version is installed; null where the group's Update is the only way
  final Future<void> Function(AiComponent component)? onUpdate;

  /// The components of "Enhance (AI)" on this computer (issue 27): they belong to no group of features, so each is
  /// listed under Enhance (AI) with its own Remove, those a group lists apart; they are downloaded by Enhance itself
  final List<AiComponent> enhanceComponents;

  @override
  ConsumerState<AiComponentsTile> createState() => _AiComponentsTileState();
}

class _AiComponentsTileState extends ConsumerState<AiComponentsTile> {
  late final AiComponentsService _service = ref.read(aiComponentsServiceProvider);

  /// The space the components of the AI really take, the .part files included (the AV2 decoder apart, which the
  /// settings of the videos show); null until measured
  int? _spaceUsed;
  bool _removing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    try {
      await _service.load();
      final used = await _service.aiSpaceUsed();
      if (mounted) {
        setState(() => _spaceUsed = used);
      }
    } catch (error, stack) {
      _log.warning('the components folder could not be read', error, stack);
    }
  }

  /// Removes [component], or every component when null, once the user said so
  Future<void> _remove(AiComponent? component) {
    final t = context.t;
    final size = formatBytes(component == null ? _spaceUsed ?? 0 : AiComponentsService.diskBytesOf([component]));
    final question = component == null
        ? t.ai_immersive_remove_all_confirm(size: size)
        : t.ai_immersive_remove_confirm(name: component.title, size: size);
    return _removeWith(question, () => component == null ? _service.removeAll() : _service.remove(component));
  }

  /// Removes the components of [group], those another installed group needs apart, once the user said so; [removed]
  /// are those that go
  Future<void> _removeGroup(AiFeatureGroup group, List<AiComponent> removed) {
    final t = context.t;
    final question = t.ai_immersive_remove_group_confirm(
      feature: aiFeatureGroupName(t, group),
      size: formatBytes(AiComponentsService.diskBytesOf(removed)),
    );
    return _removeWith(question, () async => (await _service.removeGroup(widget.platform!, group)).outcome);
  }

  /// Asks [question], then removes with [attempt]; a conversion that runs is named in the same question and cancelled
  /// first
  Future<void> _removeWith(String question, Future<AiRemoveOutcome> Function() attempt) async {
    final t = context.t;
    final messenger = ScaffoldMessenger.maybeOf(context);
    var converting = _service.inUse();
    if (!await _askToRemove(question, converting: converting)) {
      return;
    }
    // A conversion that began while the question was open: named before anything is cancelled
    if (!converting && _service.inUse()) {
      converting = true;
      if (!mounted || !await _askToRemove(question, converting: true)) {
        return;
      }
    }
    if (!mounted) {
      return;
    }
    setState(() => _removing = true);
    try {
      if (converting) {
        await widget.onCancelConversions();
      }
      final outcome = await attempt();
      final message = switch (outcome) {
        AiRemoveOutcome.removed => null,
        AiRemoveOutcome.nextStart => t.ai_immersive_removed_next_start,
        // After the cancel: what used the components had not stopped yet
        AiRemoveOutcome.busy => t.ai_immersive_components_still_busy,
        AiRemoveOutcome.writeFailed => t.ai_immersive_remove_failed,
      };
      if (message != null) {
        messenger?.showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) {
        setState(() => _removing = false);
      }
      await _refresh();
    }
  }

  /// The one question before a removal: [question] names what goes and its size, and says it can be downloaded again;
  /// [converting], that Remove cancels the conversion first. Cancel, the safe answer, has the focus; Escape or a click
  /// outside the dialog answers it too.
  Future<bool> _askToRemove(String question, {required bool converting}) async {
    final answer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('ai_components_remove_question'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(question),
            if (converting) ...[const SizedBox(height: 12), Text(context.t.ai_immersive_remove_confirm_conversion)],
          ],
        ),
        actions: [
          TextButton(
            key: const Key('ai_components_remove_cancel'),
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.t.cancel),
          ),
          TextButton(
            key: const Key('ai_components_remove_confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.t.ai_immersive_remove),
          ),
        ],
      ),
    );
    return answer ?? false;
  }

  Future<void> _install(List<AiComponent> missing) async {
    await showAiInstallSheet(context, missing);
    await _refresh();
  }

  /// The Update of [component], when the computer gives one and downloads are allowed
  VoidCallback? _updateOf(AiComponent component) {
    final update = widget.onUpdate;
    if (update == null || !widget.canDownload || _service.isMoving) {
      return null;
    }
    return () => unawaited(update(component).whenComplete(_refresh));
  }

  /// A group: its title and size, Download and Remove, then the components it brings
  Widget _group(BuildContext context, AiPlatform platform, AiGroupComponents group) {
    final t = context.t;
    final missing = aiMissingComponents(_service, group.all);
    // What removeGroup takes: a component of the group installed (or damaged) that no other installed group keeps
    bool goes(AiComponent component) {
      final state = _service.statusOf(component).state;
      return (state == AiComponentState.installed ||
              state == AiComponentState.damaged ||
              state == AiComponentState.outdated) &&
          _service.groupsUsing(platform, component, besides: group.group).isEmpty;
    }

    final removed = group.all.where(goes).toList();
    // Older versions alone: the install sheet updates them
    final updating =
        missing.isNotEmpty &&
        missing.every((component) => _service.statusOf(component).state == AiComponentState.outdated);
    final moving = _service.isMoving;
    final name = group.group.name;
    return Column(
      key: Key('ai_components_group_$name'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          title: Text(aiFeatureGroupTitle(t, group), style: const TextStyle(fontWeight: FontWeight.w500)),
          trailing: Wrap(
            spacing: 4,
            children: [
              if (missing.isNotEmpty && widget.canDownload)
                TextButton(
                  key: Key('ai_components_group_download_$name'),
                  onPressed: moving ? null : () => unawaited(_install(missing)),
                  child: Text(updating ? t.ai_immersive_update : t.ai_immersive_download),
                ),
              if (removed.isNotEmpty)
                IconButton(
                  key: Key('ai_components_group_remove_$name'),
                  icon: const Icon(Icons.delete_outline_rounded),
                  tooltip: t.ai_immersive_remove,
                  onPressed: _removing || moving ? null : () => unawaited(_removeGroup(group.group, removed)),
                ),
            ],
          ),
        ),
        for (final component in group.own)
          _ComponentRow(
            component: component,
            status: _service.statusOf(component),
            onRemove: null,
            inGroup: true,
            keptFor: _service.groupsUsing(platform, component, besides: group.group).firstOrNull,
            installedVersion: _service.installedVersionOf(component),
            onUpdate: _updateOf(component),
          ),
      ],
    );
  }

  /// The components of Enhance (AI) that no group lists, each with its own Remove; nothing when there is none
  Widget _enhance(BuildContext context, List<AiGroupComponents> groups) {
    final grouped = {
      for (final group in groups)
        for (final component in group.all) component.id,
    };
    final own = [
      for (final component in widget.enhanceComponents)
        if (!grouped.contains(component.id)) component,
    ];
    if (own.isEmpty) {
      return const SizedBox.shrink();
    }
    final moving = _service.isMoving;
    return Column(
      key: const Key('ai_components_enhance'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          title: Text(context.t.ai_enhance_action, style: const TextStyle(fontWeight: FontWeight.w500)),
        ),
        for (final component in own)
          _ComponentRow(
            component: component,
            status: _service.statusOf(component),
            onRemove: _removing || moving ? null : () => unawaited(_remove(component)),
            installedVersion: _service.installedVersionOf(component),
            onUpdate: _updateOf(component),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final platform = widget.platform;
    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) {
        final groups = platform == null ? null : aiComponentGroupsFor(platform, catalogue: _service.catalogue);
        final missing = groups == null ? aiMissingComponents(_service, widget.components) : const <AiComponent>[];
        final used = _spaceUsed;
        final hasFiles = used != null && used > 0;
        final moving = _service.isMoving;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              key: const Key('ai_components_total'),
              leading: const Icon(Icons.memory_rounded),
              title: Text(t.ai_immersive_components, style: const TextStyle(fontWeight: FontWeight.w500)),
              subtitle: used == null ? null : Text(t.ai_immersive_components_total(size: formatBytes(used))),
            ),
            if (groups == null)
              for (final component in widget.components)
                _ComponentRow(
                  component: component,
                  status: _service.statusOf(component),
                  onRemove: _removing || moving ? null : () => unawaited(_remove(component)),
                  installedVersion: _service.installedVersionOf(component),
                  onUpdate: _updateOf(component),
                )
            else ...[for (final group in groups) _group(context, platform!, group), _enhance(context, groups)],
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  if (missing.isNotEmpty && widget.canDownload)
                    TextButton(
                      key: const Key('ai_components_download'),
                      onPressed: moving ? null : () => unawaited(_install(missing)),
                      child: Text(t.ai_immersive_download),
                    ),
                  if (hasFiles)
                    TextButton(
                      key: const Key('ai_components_remove_all'),
                      onPressed: _removing || moving ? null : () => unawaited(_remove(null)),
                      child: Text(t.ai_immersive_remove_all),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The name of a group of features, as the line of a shared component says it
String aiFeatureGroupName(Translations t, AiFeatureGroup group) => switch (group) {
  AiFeatureGroup.photos => t.ai_immersive_feature_photos,
  AiFeatureGroup.scenes => t.ai_immersive_feature_scenes,
  AiFeatureGroup.panoramas => t.ai_immersive_feature_panoramas,
  AiFeatureGroup.splats => t.ai_immersive_feature_splats,
  AiFeatureGroup.av2 => t.av2_decoder_name,
  AiFeatureGroup.videos => t.ai_immersive_feature_videos,
};

/// "3D scenes: 378 MB", the size of all the components a group needs, from the catalogue: those it shares with another
/// group counted too, what its Download takes when none is installed
String aiFeatureGroupTitle(Translations t, AiGroupComponents group) {
  final size = formatBytes(AiComponentsService.diskBytesOf(group.all));
  return switch (group.group) {
    AiFeatureGroup.photos => t.ai_immersive_components_photos(size: size),
    AiFeatureGroup.scenes => t.ai_immersive_components_scenes(size: size),
    AiFeatureGroup.panoramas => t.ai_immersive_components_panoramas(size: size),
    AiFeatureGroup.splats => t.ai_immersive_components_splats(size: size),
    // Never in this tile (aiComponentGroupsFor gives the groups of the AI): the video settings show the AV2 decoder
    AiFeatureGroup.av2 => t.av2_settings_not_installed(size: size),
    AiFeatureGroup.videos => t.ai_immersive_components_videos(size: size),
  };
}

class _ComponentRow extends StatelessWidget {
  const _ComponentRow({
    required this.component,
    required this.status,
    required this.onRemove,
    this.inGroup = false,
    this.keptFor,
    this.installedVersion,
    this.onUpdate,
  });

  final AiComponent component;
  final AiComponentStatus status;

  final VoidCallback? onRemove;

  /// In a group, which is removed as a whole: no Remove of its own
  final bool inGroup;

  /// The installed group that keeps this component when its own group goes
  final AiFeatureGroup? keptFor;

  /// The version installed.json gives, for an older version waiting for its update
  final String? installedVersion;

  /// The Update of an older version
  final VoidCallback? onUpdate;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final error = TextStyle(color: Theme.of(context).colorScheme.error);
    final total = status.total;
    final fraction = total == null || total == 0 ? null : (status.received / total).clamp(0.0, 1.0);
    final failure = status.failure;
    final lines = <Widget>[
      ...switch (status.state) {
        AiComponentState.installed => [Text(t.ai_immersive_size_on_disk(size: formatBytes(_diskBytes)))],
        AiComponentState.notInstalled => [
          Text(t.ai_immersive_component_not_installed),
          Text(aiComponentSizes(t, component)),
        ],
        AiComponentState.downloading => [
          Text(t.ai_immersive_downloading(name: component.title, percent: ((fraction ?? 0) * 100).floor())),
          LinearProgressIndicator(value: fraction),
        ],
        AiComponentState.damaged => [Text(t.ai_immersive_component_damaged, style: error)],
        AiComponentState.removedNextStart => [Text(t.ai_immersive_removed_next_start)],
        AiComponentState.outdated => [
          Text(
            t.ai_immersive_component_outdated(installed: installedVersion ?? '', version: component.version),
            key: Key('ai_component_outdated_${component.id}'),
          ),
          Text(aiComponentSizes(t, component)),
        ],
      },
      if (failure != null && status.state != AiComponentState.downloading)
        Text(aiDownloadFailureText(t, failure), style: error),
      if (keptFor != null && status.state == AiComponentState.installed)
        Text(t.ai_immersive_component_shared(feature: aiFeatureGroupName(t, keptFor!))),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: AiLicenceLink(component: component),
      ),
    ];
    final removable =
        !inGroup &&
        (status.state == AiComponentState.installed ||
            status.state == AiComponentState.damaged ||
            status.state == AiComponentState.outdated);
    final update = status.state == AiComponentState.outdated ? onUpdate : null;
    return ListTile(
      key: Key('ai_component_${component.id}'),
      title: Text(component.title),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: lines),
      trailing: removable || update != null
          ? Wrap(
              spacing: 4,
              children: [
                if (update != null)
                  TextButton(
                    key: Key('ai_component_update_${component.id}'),
                    onPressed: update,
                    child: Text(t.ai_immersive_update),
                  ),
                if (removable)
                  IconButton(
                    key: Key('ai_component_remove_${component.id}'),
                    icon: const Icon(Icons.delete_outline_rounded),
                    tooltip: t.ai_immersive_remove,
                    onPressed: onRemove,
                  ),
              ],
            )
          : null,
    );
  }

  /// The space of the installed component: its file and its notices, as the catalogue gives them and the service
  /// checks at each load
  int get _diskBytes => AiComponentsService.diskBytesOf([component]);
}
