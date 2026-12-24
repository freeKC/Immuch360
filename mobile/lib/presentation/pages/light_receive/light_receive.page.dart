// The page "Receive by light" (lot VQ3-ANDROID-RX, plan of 20 December 2026, M4, M10, M12; plan of 17 December, D9,
// D10, D21), the same on every platform: the camera's view, blurred and darkened by default (whoever aims should not
// watch the flicker), a frame to aim with, a status line, the hints after 15 s with nothing read, the warm phone line,
// the offer (name, size, Receive or Refuse by hand, the free space checked first, a program said as such), the progress
// in checked bytes with the live rate, then the file in its place: a photo or a video opens in the viewer, where Upload
// is; anything else stays in Downloads/Immuch360, never opened. On iPhone and iPad (lot VQ5-IOS-RX) the page says where
// Photos put it (in the album, or without an album when the access to Photos is limited or add-only), and a file kept in
// the app is offered to the system's "Save to Files" sheet and to the share sheet, never opened.
//
// "Sharp camera view" shows the other screen's flicker on this one: turning it on first shows the warning, its one line
// every time and the long paragraph the first time on this device.
//
// The camera is stopped while the app is in the background and starts again by itself when it comes back; a camera
// that could not start, or was lost (taken by another app or by the system), is said with Retry.
//
// Settings mode (lot VQ6-SETTINGS-LIGHT, from Restore settings): the page makes a one-time code and shows it large, to
// be typed on the device that sends; the code is hidden as soon as the camera reads something of a signal. The file
// received is never landed: it is opened in memory with that code, then the restore page takes it with the code
// (never stored). A file sealed with another code, or not sealed at all, is refused, and the same code is kept for a
// new try.

import 'dart:async';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_ios_landing.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_landing.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_session.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_light.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immich_mobile/presentation/pages/settings_file/settings_file_import.page.dart';
import 'package:immich_mobile/providers/infrastructure/album.provider.dart';
import 'package:immich_mobile/providers/light_receive/light_receive.provider.dart';
import 'package:immich_mobile/utils/bytes_units.dart';
import 'package:logging/logging.dart';

final _log = Logger('LightReceivePage');

/// Debug builds only: the code of the settings mode, for the emulator's proof (IMMUCH360_SETTINGS_LIGHT_CODE_FOR_TEST)
const _codeForTest = String.fromEnvironment('IMMUCH360_SETTINGS_LIGHT_CODE_FOR_TEST');

/// The album photos and videos received by light land in
const lightReceiveAlbum = 'Immuch360';

/// Whether the user's backup takes the album [lightReceiveAlbum]: read from the backup's album selection, never changed
final lightReceiveBackupTakesAlbumProvider = Provider<bool>((ref) {
  final albums = ref.watch(localAlbumProvider).valueOrNull ?? const <LocalAlbum>[];
  return albums.any(
    (album) =>
        album.backupSelection == BackupSelection.selected &&
        album.name.toLowerCase() == lightReceiveAlbum.toLowerCase(),
  );
});

/// Opens the page above the tabs
Future<void> openLightReceivePage(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => const LightReceivePage()));

/// Opens the page in settings mode (Restore settings, Receive by light) above [context]
Future<void> openSettingsLightReceivePage(BuildContext context, {bool fromWelcome = false}) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => LightReceivePage(settings: true, fromWelcome: fromWelcome)));

class LightReceivePage extends ConsumerStatefulWidget {
  const LightReceivePage({super.key, this.settings = false, this.fromWelcome = false, this.code});

  /// Settings mode: see the top of this file
  final bool settings;

  /// Settings mode opened from the welcome screen: the restore page that follows knows it
  final bool fromWelcome;

  /// Settings mode: the code of a try before, kept for this one; a new code otherwise
  final String? code;

  @override
  ConsumerState<LightReceivePage> createState() => _LightReceivePageState();
}

class _LightReceivePageState extends ConsumerState<LightReceivePage> with WidgetsBindingObserver {
  LightReceiveSession? _session;
  bool _sharp = false;
  bool _askingSharp = false;
  bool _opened = false;

  /// Settings mode: the code this device shows, held in memory only (a debug build may be given it, for the emulator's
  /// proof, whose states are made on the host beforehand; a release build always makes its own)
  late final String _code =
      widget.code ?? (kDebugMode && _codeForTest.isNotEmpty ? _codeForTest : newSettingsLightCode());

  /// Settings mode: why the file received did not open
  SettingsLightError? _settingsError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }

  Future<void> _start() async {
    final make = ref.read(lightReceiveSessionProvider);
    final session = await make();
    if (!mounted) {
      await session.close();
      return;
    }
    session.settings = widget.settings;
    session.addListener(_changed);
    setState(() => _session = session);
    if (_inBackground(WidgetsBinding.instance.lifecycleState)) {
      await session.pause();
    }
    await session.start();
  }

  static bool _inBackground(AppLifecycleState? state) =>
      state == AppLifecycleState.hidden || state == AppLifecycleState.paused;

  /// No camera and no timer while the app is in the background; the camera again when it comes back
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final session = _session;
    if (session == null) {
      return;
    }
    if (_inBackground(state)) {
      unawaited(session.pause());
    } else if (state == AppLifecycleState.resumed) {
      unawaited(session.resume());
    }
  }

  void _changed() {
    final session = _session;
    if (!mounted || session == null) {
      return;
    }
    setState(() {});
    final text = session.receivedText;
    if (widget.settings && session.phase == LightReceivePhase.landed && text != null && !_opened) {
      _opened = true;
      unawaited(_openSettings(text));
      return;
    }
    final landed = session.landed;
    final type = session.landedType;
    if (session.phase == LightReceivePhase.landed &&
        landed != null &&
        type != null &&
        type.isMedia &&
        lightReceiveOpensViewer(landed) &&
        !_opened) {
      _opened = true;
      unawaited(_openViewer(landed, type));
    }
  }

  /// Settings mode: the file opened with the code, then the restore page in place of this one, given the code
  Future<void> _openSettings(String text) async {
    try {
      await openSettingsFromLight(text, _code);
    } on SettingsLightException catch (error) {
      _log.info('Settings received by light, not opened: ${error.error.name}');
      if (mounted) {
        setState(() => _settingsError = error.error);
      }
      return;
    }
    if (!mounted) {
      return;
    }
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => SettingsFileImportPage(initialText: text, code: _code, fromWelcome: widget.fromWelcome),
      ),
    );
  }

  Future<void> _openViewer(LightLanded landed, LightReceivedType type) async {
    try {
      await ref.read(lightReceiveOpenViewerProvider)(landed, type);
    } catch (error) {
      _log.warning('The received photo or video could not open in the viewer: $error');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final session = _session;
    if (session != null) {
      session.removeListener(_changed);
      unawaited(session.close());
    }
    super.dispose();
  }

  /// The warning first (its one line every time, the long paragraph the first time on this device), then the sharp view
  Future<void> _askSharp(bool on) async {
    if (!on) {
      setState(() => _sharp = false);
      return;
    }
    if (_askingSharp) {
      return;
    }
    _askingSharp = true;
    try {
      final choices = ref.read(lightReceiveChoicesProvider);
      final long = !await choices.sharpWarningRead();
      if (!mounted) {
        return;
      }
      final t = context.t;
      final shown = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          key: const Key('light_receive_sharp_warning'),
          icon: const Icon(Icons.warning_amber_rounded),
          title: Text(t.light_receive_sharp),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t.light_receive_sharp_warning, key: const Key('light_receive_sharp_warning_line')),
                if (long) ...[
                  const SizedBox(height: 12),
                  Text(t.light_receive_sharp_warning_long, key: const Key('light_receive_sharp_warning_long')),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: Text(t.cancel)),
            FilledButton(
              key: const Key('light_receive_sharp_show'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(t.light_receive_sharp_show),
            ),
          ],
        ),
      );
      if (shown != true || !mounted) {
        return;
      }
      if (long) {
        await choices.setSharpWarningRead();
      }
      if (mounted) {
        setState(() => _sharp = true);
      }
    } finally {
      _askingSharp = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final session = _session;
    final phase = session?.phase ?? LightReceivePhase.starting;
    final filming =
        phase == LightReceivePhase.searching ||
        phase == LightReceivePhase.offer ||
        phase == LightReceivePhase.receiving;
    return Scaffold(
      appBar: AppBar(title: Text(t.light_receive_title)),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.settings && _showsCode(session, phase)) _CodeCard(code: _code),
              if (widget.settings && (session?.readSomething ?? false) && filming)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(t.settings_light_receive_code_hidden, key: const Key('settings_light_code_hidden')),
                ),
              if (filming || phase == LightReceivePhase.starting) ...[
                _Preview(start: session?.cameraStart, sharp: _sharp),
                SwitchListTile(
                  key: const Key('light_receive_sharp'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(t.light_receive_sharp),
                  value: _sharp,
                  onChanged: (on) => unawaited(_askSharp(on)),
                ),
              ],
              if (session != null) ..._body(context, session),
              const SizedBox(height: 16),
              Text(
                widget.settings
                    ? t.settings_light_receive_help
                    : ref.watch(lightReceiveBackupTakesAlbumProvider)
                    ? t.light_receive_backup_takes_album
                    : ref.watch(lightReceiveIosProvider)
                    ? t.light_receive_album_help_ios
                    : t.light_receive_album_help,
                key: const Key('light_receive_help'),
                style: context.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The code shows until the camera reads something of a signal, and again when the file did not open
  bool _showsCode(LightReceiveSession? session, LightReceivePhase phase) {
    if (_settingsError != null) {
      return true;
    }
    if (session?.readSomething ?? false) {
      return false;
    }
    return phase == LightReceivePhase.starting || phase == LightReceivePhase.searching;
  }

  List<Widget> _body(BuildContext context, LightReceiveSession session) {
    final t = context.t;
    Widget line(String key, String text, {TextStyle? style}) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(text, key: Key(key), style: style),
    );
    final warningStyle = context.textTheme.bodyMedium?.copyWith(color: context.colorScheme.error);
    switch (session.phase) {
      case LightReceivePhase.starting:
        return [line('light_receive_status', t.light_receive_starting)];
      case LightReceivePhase.permissionDenied:
        return [line('light_receive_status', t.light_receive_no_permission)];
      case LightReceivePhase.noCamera:
        return [line('light_receive_status', t.light_receive_no_camera)];
      case LightReceivePhase.cameraFailed:
        return [
          line('light_receive_status', t.light_receive_camera_failed),
          if (session.canRetry)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: FilledButton(
                key: const Key('light_receive_retry'),
                onPressed: () => unawaited(session.retry()),
                child: Text(t.retry),
              ),
            ),
        ];
      case LightReceivePhase.searching:
        return [
          line('light_receive_status', t.light_receive_looking),
          if (session.showHints) ...[
            line('light_receive_hint_closer', t.light_receive_hint_closer),
            line('light_receive_hint_steady', t.light_receive_hint_steady),
            line('light_receive_hint_sender', t.light_receive_hint_sender),
          ],
          if (session.cameraStart?.slow ?? false) line('light_receive_slow', t.light_receive_slow),
          if (session.warm) line('light_receive_warm', t.light_receive_warm),
        ];
      case LightReceivePhase.offer:
        return [
          _OfferCard(offer: session.offer!, onReceive: session.receive, onRefuse: session.refuse),
          if (session.warm) line('light_receive_warm', t.light_receive_warm),
        ];
      case LightReceivePhase.receiving:
        final offer = session.offer!;
        final done = session.progress?.verifiedBytes ?? 0;
        final rate = session.rate;
        return [
          line('light_receive_status', t.light_receive_receiving(name: offer.name)),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: LinearProgressIndicator(
              key: const Key('light_receive_progress_bar'),
              value: offer.size > 0 ? min(1.0, done / offer.size) : null,
            ),
          ),
          line(
            'light_receive_progress',
            [
              t.light_receive_progress(done: formatBytes(done), fileSize: formatBytes(offer.size)),
              if (rate != null && rate > 0) '${formatBytes(rate.round())}/s',
            ].join(' · '),
          ),
          if (session.cameraStart?.slow ?? false) line('light_receive_slow', t.light_receive_slow),
          if (session.warm) line('light_receive_warm', t.light_receive_warm),
        ];
      case LightReceivePhase.checking:
        return [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          ),
          line('light_receive_status', t.light_receive_checking),
        ];
      case LightReceivePhase.landed when widget.settings:
        final error = _settingsError;
        if (error == null) {
          return [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
            line('light_receive_status', t.light_receive_checking),
          ];
        }
        return [
          line('settings_light_error', switch (error) {
            SettingsLightError.wrongCode => t.settings_light_wrong_code,
            SettingsLightError.clearFile => t.settings_light_clear_file,
            SettingsLightError.newerVersion => t.settings_file_newer_version,
            SettingsLightError.notASettingsFile => t.settings_file_not_a_settings_file,
            SettingsLightError.damaged => t.settings_file_damaged,
          }, style: warningStyle),
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: FilledButton(
              key: const Key('settings_light_again'),
              onPressed: () => Navigator.of(context).pushReplacement(
                MaterialPageRoute<void>(
                  builder: (_) => LightReceivePage(settings: true, fromWelcome: widget.fromWelcome, code: _code),
                ),
              ),
              child: Text(t.settings_light_receive_again),
            ),
          ),
        ];
      case LightReceivePhase.landed:
        final landed = session.landed!;
        final media = session.landedType?.isMedia ?? false;
        final kept = landed.path;
        return [
          line('light_receive_landed', switch (landed.place) {
            // Android: the album or Downloads
            null =>
              media ? t.light_receive_landed_media(name: landed.name) : t.light_receive_landed_file(name: landed.name),
            // iPhone and iPad
            LightLandPlace.album => t.light_receive_landed_media(name: landed.name),
            LightLandPlace.photos => t.light_receive_landed_photos(name: landed.name),
            LightLandPlace.kept =>
              media
                  ? t.light_receive_landed_kept_no_photos(name: landed.name)
                  : t.light_receive_landed_kept(name: landed.name),
            // A photo or a video Photos did not take while the access is there
            LightLandPlace.notTaken => t.light_receive_landed_kept(name: landed.name),
          }),
          if (lightReceiveKeptInApp(landed) && kept != null) _KeptActions(path: kept),
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: FilledButton(
              key: const Key('light_receive_another'),
              onPressed: () => Navigator.of(
                context,
              ).pushReplacement(MaterialPageRoute<void>(builder: (_) => const LightReceivePage())),
              child: Text(t.light_receive_another),
            ),
          ),
        ];
      case LightReceivePhase.failed:
        return [
          line('light_receive_status', switch (session.failure) {
            LightReceiveFailure.landingRefused => t.light_receive_failed_storage,
            LightReceiveFailure.landingFailed => t.light_receive_failed_landing,
            _ => t.light_receive_failed_check,
          }, style: warningStyle),
        ];
    }
  }
}

/// iPhone and iPad: a file kept in the app goes where the user chooses, through the system's "Save to Files" sheet or
/// the share sheet; the app never opens it
class _KeptActions extends ConsumerStatefulWidget {
  const _KeptActions({required this.path});

  final String path;

  @override
  ConsumerState<_KeptActions> createState() => _KeptActionsState();
}

class _KeptActionsState extends ConsumerState<_KeptActions> {
  bool _saved = false;
  bool _asking = false;

  Future<void> _ask(Future<bool> Function(LightKeptActions actions) action, {bool saves = false}) async {
    final actions = ref.read(lightReceiveKeptActionsProvider);
    if (actions == null || _asking) {
      return;
    }
    setState(() => _asking = true);
    try {
      final done = await action(actions);
      if (mounted && saves && done) {
        setState(() => _saved = true);
      }
    } catch (error) {
      _log.warning('The sheet for a kept file did not open: $error');
    } finally {
      if (mounted) {
        setState(() => _asking = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    if (_saved) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(t.light_receive_saved_to_files, key: const Key('light_receive_saved_to_files')),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            key: const Key('light_receive_save_to_files'),
            onPressed: _asking
                ? null
                : () => unawaited(_ask((actions) => actions.saveToFiles(widget.path), saves: true)),
            icon: const Icon(Icons.folder_outlined),
            label: Text(t.light_receive_save_to_files),
          ),
          OutlinedButton.icon(
            key: const Key('light_receive_share'),
            onPressed: _asking ? null : () => unawaited(_ask((actions) => actions.share(widget.path))),
            icon: const Icon(Icons.ios_share),
            label: Text(t.share),
          ),
        ],
      ),
    );
  }
}

/// Settings mode: the code to type on the other device, large
class _CodeCard extends StatelessWidget {
  const _CodeCard({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Card(
      key: const Key('settings_light_code_card'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(t.settings_light_receive_code_title, style: context.textTheme.titleMedium),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                formatSettingsLightCode(code),
                key: const Key('settings_light_receive_code'),
                style: context.textTheme.displaySmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                  fontFamily: 'monospace',
                  letterSpacing: 4,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(t.settings_light_receive_code_help, key: const Key('settings_light_receive_code_help')),
          ],
        ),
      ),
    );
  }
}

/// The camera's view, blurred and darkened unless [sharp], with the frame to aim with
class _Preview extends StatelessWidget {
  const _Preview({required this.start, required this.sharp});

  final LightCameraStart? start;
  final bool sharp;

  @override
  Widget build(BuildContext context) {
    final start = this.start;
    final id = start?.textureId;
    final turns = (start?.sensorOrientation ?? 0) ~/ 90;
    final width = start == null || start.previewWidth == 0 ? 16.0 : start.previewWidth.toDouble();
    final height = start == null || start.previewHeight == 0 ? 9.0 : start.previewHeight.toDouble();
    final ratio = turns.isOdd ? height / width : width / height;
    Widget view = id == null
        ? const ColoredBox(color: Colors.black)
        : RotatedBox(
            quarterTurns: turns,
            child: Texture(textureId: id),
          );
    if (!sharp) {
      view = Stack(
        fit: StackFit.expand,
        children: [
          ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 14, sigmaY: 14), child: view),
          const ColoredBox(color: Color(0xA6000000)),
        ],
      );
    }
    // At most a little under half the screen: the status, the offer and its buttons stay in sight below
    final maxHeight = MediaQuery.sizeOf(context).height * 0.42;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: ClipRRect(
          borderRadius: const BorderRadius.all(Radius.circular(16)),
          child: AspectRatio(
            aspectRatio: ratio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                KeyedSubtree(
                  key: Key(sharp ? 'light_receive_preview_sharp' : 'light_receive_preview_blurred'),
                  child: view,
                ),
                // The frame to aim with: the other screen's flickering area fills it
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: DecoratedBox(
                    key: Key('light_receive_frame'),
                    decoration: BoxDecoration(
                      border: Border.fromBorderSide(BorderSide(color: Colors.white70, width: 2)),
                      borderRadius: BorderRadius.all(Radius.circular(12)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The offer: the file's name and size, a program said as such, why it cannot be received, Receive and Refuse
class _OfferCard extends StatelessWidget {
  const _OfferCard({required this.offer, required this.onReceive, required this.onRefuse});

  final LightReceiveOffer offer;
  final Future<void> Function() onReceive;
  final VoidCallback onRefuse;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final theme = Theme.of(context);
    final warningStyle = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error);
    final resumed = offer.resumedBytes;
    // The library checks whole chunks: a file of one chunk stays at 0 % until its end, said without a percentage
    final percent = resumed != null && offer.size > 0 ? (resumed * 100 ~/ offer.size).clamp(0, 99) : 0;
    final block = offer.block;
    return Card(
      key: const Key('light_receive_offer'),
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              !offer.resumable || resumed == null
                  ? t.light_receive_offer_title
                  : percent > 0
                  ? t.light_receive_offer_resume(name: offer.name, percent: percent.toString())
                  : t.light_receive_offer_resume_name(name: offer.name),
              key: const Key('light_receive_offer_title'),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              t.light_receive_offer_file(name: offer.name, fileSize: formatBytes(offer.size)),
              key: const Key('light_receive_offer_file'),
            ),
            const SizedBox(height: 8),
            Text(t.light_receive_offer_anyone, key: const Key('light_receive_offer_anyone')),
            if (offer.executable) ...[
              const SizedBox(height: 8),
              Text(t.light_receive_offer_program, key: const Key('light_receive_program'), style: warningStyle),
            ],
            if (block != null) ...[
              const SizedBox(height: 8),
              Text(
                switch (block) {
                  LightOfferBlock.tooLarge => t.light_receive_offer_too_large(fileSize: formatBytes(offer.size)),
                  LightOfferBlock.noSpace => t.light_receive_offer_no_space(
                    needed: formatBytes(offer.needed),
                    free: formatBytes(offer.free ?? 0),
                  ),
                  LightOfferBlock.notSettings => t.settings_light_offer_not_settings(fileSize: formatBytes(offer.size)),
                },
                key: const Key('light_receive_block'),
                style: warningStyle,
              ),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  key: const Key('light_receive_refuse'),
                  onPressed: onRefuse,
                  child: Text(t.light_receive_refuse),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const Key('light_receive_receive'),
                  onPressed: offer.canReceive ? () => unawaited(onReceive()) : null,
                  child: Text(t.light_receive_receive),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
