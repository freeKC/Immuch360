// The Enhance group of the menu at the top right of the viewers of a computer while a video plays (lot 2 of the video
// enhancement, video_enhancements.dart): the menu of the viewer of the library and of the files opened with the app
// (viewer_kebab_menu.widget.dart), the menu of the video page of the shares and folders (network_video.page.dart), and
// in the read only mode of a computer, where the viewer has no menu, a button of its own. One switch per technology
// of [videoEnhancements], with its state line, turned at once for the video that plays. The 360° player, the Spatial
// 2.5D page and the camera pages have no such menu: a button there opens the group, which says those views are not
// enhanced yet; so does the group for an AV2 video. A photo has no group: photo enhancement is a conversion
// (lib/desktop/ai/enhance), not a live switch.
//
// Only on a computer, never in its remote control layout: a phone, a tablet, a TV and the Quest keep their menus as
// they are (the entry points below give nothing there).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/driver_upscaling_probe.dart';
import 'package:immich_mobile/desktop/video/media_kit_controller_adapter.dart';
import 'package:immich_mobile/desktop/video/video_enhancements.dart';
import 'package:immich_mobile/desktop/video/video_picture.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/extensions/theme_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:logging/logging.dart';

final _log = Logger('DesktopEnhanceGroup');

/// What the group is shown for
enum EnhanceView {
  /// A flat video of the viewer or of the video page: the switches
  video,

  /// The 360° player, the Spatial 2.5D page, a camera: one line, not enhanced yet
  notYet,
}

/// The width of the group in a menu: room for a state line on two lines at most
const enhanceGroupWidth = 320.0;

/// The groups shown now, and when the last one opened and closed: for the log of the 360° player, which says what the
/// menu was doing when its view fell to the flat frame (release-57/video-viewer.md item 3)
int _groupsOpen = 0;
DateTime? _groupOpenedAt;
DateTime? _groupClosedAt;

/// The clock of [enhanceGroupActivity], replaced by the tests
@visibleForTesting
DateTime Function() enhanceGroupClock = DateTime.now;

/// Forgets what the groups did, for the tests
@visibleForTesting
void forgetEnhanceGroupActivity() {
  _groupsOpen = 0;
  _groupOpenedAt = null;
  _groupClosedAt = null;
}

/// What the Enhance group did lately, in words for the log: open for how long, closed how long ago, or never opened
String enhanceGroupActivity() {
  final now = enhanceGroupClock();
  String since(DateTime at) => '${now.difference(at).inMilliseconds} ms';
  final opened = _groupOpenedAt;
  final closed = _groupClosedAt;
  if (_groupsOpen > 0 && opened != null) {
    return 'the Enhance group open for ${since(opened)}';
  }
  if (closed != null) {
    return 'the Enhance group closed ${since(closed)} ago';
  }
  return 'the Enhance group not opened';
}

/// Whether the group is offered here: a computer, outside its remote control layout
bool enhanceGroupOffered({required bool tv}) => CurrentPlatform.isDesktop && !tv;

/// The children of the viewer's menu for [isVideo] (a divider, then the group); none on a phone, a tablet, a TV, the
/// Quest, and for a photo
List<Widget> desktopEnhanceMenuChildren({required bool isVideo, required bool tv}) =>
    enhanceGroupOffered(tv: tv) && isVideo ? const [Divider(height: 1), DesktopEnhanceGroup()] : const [];

/// The entries of a popup menu for [isVideo] (a divider, then the group); none on a phone, a tablet, a TV, the Quest,
/// and for a photo
List<PopupMenuEntry<T>> desktopEnhancePopupEntries<T>({required bool isVideo, required bool tv}) =>
    enhanceGroupOffered(tv: tv) && isVideo
    ? [const PopupMenuDivider(), DesktopEnhancePopupEntry<T>()]
    : <PopupMenuEntry<T>>[];

/// A button that opens the group on its own: the read only viewer of a computer, the 360° player, the Spatial 2.5D
/// page, the camera pages; null on a phone, a tablet, a TV and the Quest
Widget? desktopEnhanceButton({
  required bool tv,
  EnhanceView view = EnhanceView.video,
  Color? color,
  List<Shadow>? shadows,
}) => enhanceGroupOffered(tv: tv) ? DesktopEnhanceButton(view: view, color: color, shadows: shadows) : null;

/// The group as an entry of a popup menu (PopupMenuButton): its switches turn without closing the menu
class DesktopEnhancePopupEntry<T> extends PopupMenuEntry<T> {
  const DesktopEnhancePopupEntry({super.key, this.view = EnhanceView.video});

  final EnhanceView view;

  @override
  double get height => kMinInteractiveDimension * 3;

  @override
  bool represents(T? value) => false;

  @override
  State<DesktopEnhancePopupEntry<T>> createState() => _DesktopEnhancePopupEntryState<T>();
}

class _DesktopEnhancePopupEntryState<T> extends State<DesktopEnhancePopupEntry<T>> {
  @override
  Widget build(BuildContext context) => DesktopEnhanceGroup(view: widget.view);
}

class DesktopEnhanceButton extends StatelessWidget {
  const DesktopEnhanceButton({super.key, this.view = EnhanceView.video, this.color, this.shadows});

  final EnhanceView view;

  /// The icon's colour; by default the icon theme's
  final Color? color;
  final List<Shadow>? shadows;

  @override
  Widget build(BuildContext context) => PopupMenuButton<void>(
    key: const Key('video_enhance_button'),
    tooltip: context.t.video_enhance_title,
    icon: Icon(Icons.auto_awesome_outlined, color: color, shadows: shadows),
    itemBuilder: (context) => [DesktopEnhancePopupEntry<void>(view: view)],
  );
}

/// The group: its title, then one switch per technology of [videoEnhancements] with its state line, for the video
/// that plays (activeDesktopVideo)
class DesktopEnhanceGroup extends StatefulWidget {
  const DesktopEnhanceGroup({
    super.key,
    this.view = EnhanceView.video,
    this.system,
    this.playing,
    this.enhancements = videoEnhancements,
  });

  final EnhanceView view;

  /// The computer; by default read once (the platform, the card the players plan for, the card's key)
  @visibleForTesting
  final Future<EnhanceSystem> Function()? system;

  /// The picture of the video that plays; by default that of activeDesktopVideo
  @visibleForTesting
  final ValueListenable<PictureState?>? playing;

  /// The technologies shown; [videoEnhancements] but in the tests
  @visibleForTesting
  final List<VideoEnhancement> enhancements;

  @override
  State<DesktopEnhanceGroup> createState() => _DesktopEnhanceGroupState();
}

/// The computer as the group and the settings page read it
Future<EnhanceSystem> readEnhanceSystem({bool? windows}) async {
  final onWindows = windows ?? CurrentPlatform.isWindows;
  var gpu = PictureGpu.unknown;
  try {
    gpu = await MediaKitVideoPlayerController.pictureGpuInUse();
  } catch (_) {
    gpu = PictureGpu.unknown;
  }
  String? cardKey;
  if (onWindows && desktopVideoAvailable) {
    try {
      cardKey = await DriverUpscalingProbe.cardKey();
    } catch (_) {
      cardKey = null;
    }
  }
  return EnhanceSystem(windows: onWindows, gpu: gpu, cardKey: cardKey, playerAvailable: desktopVideoAvailable);
}

class _DesktopEnhanceGroupState extends State<DesktopEnhanceGroup> {
  EnhanceSystem? _system;
  MediaKitVideoPlayerController? _active;
  final _playing = ValueNotifier<PictureState?>(null);

  /// What the entries read: the settings file (read once), then the sources each entry names, each listened to once
  late final List<Listenable> _sources = {
    VideoPictureStore.settings,
    for (final enhancement in widget.enhancements) ...enhancement.sources,
  }.toList();

  @override
  void initState() {
    super.initState();
    _groupsOpen++;
    _groupOpenedAt = enhanceGroupClock();
    _log.fine('The Enhance group opened (${widget.view.name})');
    for (final source in _sources) {
      source.addListener(_changed);
    }
    if (widget.playing == null) {
      activeDesktopVideo.addListener(_onActive);
      _onActive();
    } else {
      widget.playing!.addListener(_changed);
    }
    unawaited(VideoPictureStore.load().then((_) => _changed()));
    unawaited(_readSystem());
  }

  Future<void> _readSystem() async {
    final system = await (widget.system ?? readEnhanceSystem)();
    if (mounted) {
      setState(() => _system = system);
    }
  }

  void _onActive() {
    final active = activeDesktopVideo.value;
    if (identical(active, _active)) {
      return;
    }
    _active?.picture.removeListener(_onPicture);
    _active = active;
    active?.picture.addListener(_onPicture);
    _onPicture();
  }

  void _onPicture() {
    _playing.value = _active?.picture.value;
    _changed();
  }

  void _changed() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    if (_groupsOpen > 0) {
      _groupsOpen--;
    }
    _groupClosedAt = enhanceGroupClock();
    final opened = _groupOpenedAt;
    _log.fine(
      'The Enhance group closed (${widget.view.name})'
      '${opened == null ? '' : ' after ${_groupClosedAt!.difference(opened).inMilliseconds} ms'}',
    );
    for (final source in _sources) {
      source.removeListener(_changed);
    }
    activeDesktopVideo.removeListener(_onActive);
    _active?.picture.removeListener(_onPicture);
    widget.playing?.removeListener(_changed);
    _playing.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final secondary = context.textTheme.bodySmall?.copyWith(color: context.colorScheme.onSurfaceSecondary);
    final playing = (widget.playing ?? _playing).value;
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          Icon(Icons.auto_awesome_outlined, size: 18, color: context.colorScheme.primary),
          const SizedBox(width: 8),
          Text(t.video_enhance_title, style: context.textTheme.labelLarge),
        ],
      ),
    );
    final system = _system;
    final List<Widget> rows;
    if (widget.view == EnhanceView.notYet || notEnhancedYet(playing)) {
      rows = [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Text(t.video_enhance_not_yet, key: const Key('video_enhance_not_yet'), style: secondary),
        ),
      ];
    } else if (system == null) {
      rows = const [SizedBox(height: 48)];
    } else {
      final inputs = EnhanceInputs(
        system: system,
        settings: VideoPictureStore.settings.value,
        probe: VideoPictureStore.probe.value,
        asking: DriverUpscalingProbe.running.value,
        playing: playing,
      );
      rows = [
        for (final (enhancement, state) in enhanceStates(t, inputs, widget.enhancements))
          state.hasSwitch
              ? SwitchListTile(
                  key: Key('video_enhance_${enhancement.id}'),
                  dense: true,
                  value: state.on,
                  title: Text(state.title),
                  subtitle: Text(state.line, key: Key('video_enhance_${enhancement.id}_line'), style: secondary),
                  onChanged: state.enabled ? (on) => unawaited(turnEnhancement(enhancement, on, system)) : null,
                )
              : ListTile(
                  key: Key('video_enhance_${enhancement.id}'),
                  dense: true,
                  title: Text(state.title),
                  subtitle: Text(state.line, key: Key('video_enhance_${enhancement.id}_line'), style: secondary),
                ),
      ];
    }
    return SizedBox(
      key: const Key('video_enhance_group'),
      width: enhanceGroupWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [header, ...rows],
      ),
    );
  }
}
