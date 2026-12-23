// The sheet before a sending by light (lot VQ1, plan of 17 December 2026, section 3.1): what is sent and about how
// long it takes, which app receives it, that anyone who films the screen can receive it, the flicker warning every
// time (and its long text the first time on this device, in a step of its own), the line of reduced motion, the
// display scale hint of a computer (and Display Zoom's of an iPhone or iPad), the brightness, and the 32 MB gate. Nothing flickers from here: the page opens on
// Continue, and the sending starts only with the user's own click on Start, under the element's warning line. On a TV
// (lot VQ-TV-SEND) its warnings speak of a screen seen from the whole room, nothing in it opens a link on the TV (the
// receiving app goes on the phone, and a TV has no browser for the site), and the remote's focus starts on Cancel. For
// a settings file sealed with the code of the other device (lot VQ6-SETTINGS-LIGHT) it names Immuch360's Receive by
// light and says what the seal means, without the link to VORQALUX's app.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_rules.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:url_launcher/url_launcher.dart';

/// VORQALUX's site and its Android app, the receiver of this lot
final vorqaluxSite = Uri.parse('https://vorqalux.com');
final vorqaluxPlayPage = Uri.parse('https://play.google.com/store/apps/details?id=com.vorqalux.app');

/// What the sheet says of one file on this device
class LightSendFacts {
  const LightSendFacts({
    required this.name,
    required this.bytes,
    required this.isVideo,
    required this.computer,
    this.estimate,
    this.hasSmallerCopy = false,
    this.reducedMotion = false,
    this.scale,
    this.iphone = false,
    this.tv = false,
    this.sealed = false,
    this.raiseBrightness = true,
  });

  final String name;
  final int bytes;
  final bool isVideo;

  /// A computer (Windows, Linux, macOS), else an Android phone or tablet, an iPhone or an iPad
  final bool computer;

  /// About how long the file takes, null when no rate can be told
  final Duration? estimate;

  /// A photo of the server whose preview can be sent instead when it is too large
  final bool hasSmallerCopy;

  /// The system asks for less motion
  final bool reducedMotion;

  /// What the display of a computer, an iPhone or an iPad does to the signal (D19), null on Android
  final LightScale? scale;

  /// An iPhone or an iPad (lot VQ5-IOS-SEND): its scale hint names Display Zoom
  final bool iphone;

  /// An Android TV or a Google TV (lot VQ-TV-SEND)
  final bool tv;

  /// A settings file sealed with the code of the other device (lot VQ6-SETTINGS-LIGHT): received by Immuch360's own
  /// Receive by light, which shows that code, and opened by nothing without it
  final bool sealed;

  /// Phones and tablets: "Raise the brightness while sending"
  final bool raiseBrightness;

  LightSendFit get fit => lightSendFitOf(bytes, isVideo: isVideo, hasSmallerCopy: hasSmallerCopy);
}

/// The user's answer
enum LightSendChoice {
  /// Continue (or "Send anyway" at a scale that blurs): the page opens
  send,

  /// "Send the smaller copy": the server's preview of the photo instead
  smaller,
}

/// The estimate in words, null when none
String? lightSendEstimateText(Duration? estimate, Translations t) {
  if (estimate == null) {
    return null;
  }
  final units = lightSendEstimateUnits(estimate);
  return units.minutes
      ? t.light_send_estimate_minutes(count: units.count)
      : t.light_send_estimate_seconds(count: units.count);
}

/// The long warning, the first time on this device: true once the user read it ("I understand"). A [tv] reads the
/// text of a screen seen from the whole room, and its remote starts on Cancel, never on "I understand"
Future<bool> showLightSendLongWarning(BuildContext context, {bool tv = false}) async {
  final t = context.t;
  final understood = await showDialog<bool>(
    context: context,
    useRootNavigator: true,
    builder: (dialogContext) => AlertDialog(
      key: const Key('light_send_long_warning'),
      icon: const Icon(Icons.warning_amber_rounded),
      title: Text(t.light_send_title),
      content: SingleChildScrollView(child: Text(tv ? t.light_send_warning_long_tv : t.light_send_warning_long)),
      actions: [
        TextButton(autofocus: tv, onPressed: () => Navigator.of(dialogContext).pop(false), child: Text(t.cancel)),
        FilledButton(
          key: const Key('light_send_understand'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(t.light_send_understand),
        ),
      ],
    ),
  );
  return understood ?? false;
}

/// The sheet of [facts]; [onBrightness] is told the brightness switch of Android. Null when the user cancels.
Future<LightSendChoice?> showLightSendSheet(
  BuildContext context,
  LightSendFacts facts, {
  void Function(bool on)? onBrightness,
  Future<bool> Function(Uri url)? openUrl,
}) => showDialog<LightSendChoice>(
  context: context,
  useRootNavigator: true,
  builder: (_) => LightSendSheet(facts: facts, onBrightness: onBrightness, openUrl: openUrl),
);

class LightSendSheet extends StatefulWidget {
  const LightSendSheet({super.key, required this.facts, this.onBrightness, this.openUrl});

  final LightSendFacts facts;
  final void Function(bool on)? onBrightness;
  final Future<bool> Function(Uri url)? openUrl;

  @override
  State<LightSendSheet> createState() => _LightSendSheetState();
}

class _LightSendSheetState extends State<LightSendSheet> {
  late bool _brightness = widget.facts.raiseBrightness;

  void _open(Uri url) =>
      unawaited((widget.openUrl ?? (url) => launchUrl(url, mode: LaunchMode.externalApplication))(url));

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final facts = widget.facts;
    final theme = Theme.of(context);
    final fit = facts.fit;
    final estimate = fit == LightSendFit.fits ? lightSendEstimateText(facts.estimate, t) : null;
    final warningStyle = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error);
    Widget line(String key, String text, {TextStyle? style}) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(text, key: Key(key), style: style),
    );

    final children = <Widget>[
      line('light_send_file', '${facts.name}, ${lightSendSizeText(facts.bytes)}', style: theme.textTheme.titleSmall),
      if (estimate != null) line('light_send_estimate', estimate),
      if (fit == LightSendFit.fits) ...[
        line('light_send_receiver', facts.sealed ? t.settings_light_sheet_receiver : t.light_send_receiver),
        // The receiving app goes on the phone that films: a TV has nothing to open it with
        if (!facts.tv && !facts.sealed)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const Key('light_send_play_link'),
              onPressed: () => _open(vorqaluxPlayPage),
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: Text(t.light_send_receiver_link),
            ),
          ),
        line('light_send_anyone', facts.sealed ? t.settings_light_sheet_sealed : t.light_send_anyone),
        line('light_send_warning', facts.tv ? t.light_send_warning_tv : t.light_send_warning, style: warningStyle),
        if (facts.reducedMotion) line('light_send_reduced_motion', t.light_send_reduced_motion, style: warningStyle),
        if (facts.scale == LightScale.resamples)
          line('light_send_scale_hint', facts.iphone ? t.light_send_scale_hint_iphone : t.light_send_scale_hint),
        if (facts.computer && facts.scale == LightScale.unknown)
          line('light_send_scale_advice', t.light_send_scale_advice),
        if (facts.computer) line('light_send_brightness_computer', t.light_send_brightness_computer),
        if (!facts.computer)
          SwitchListTile(
            key: const Key('light_send_brightness'),
            contentPadding: EdgeInsets.zero,
            title: Text(t.light_send_brightness),
            value: _brightness,
            onChanged: (on) {
              setState(() => _brightness = on);
              widget.onBrightness?.call(on);
            },
          ),
      ] else
        line(
          'light_send_too_large',
          facts.computer
              ? t.light_send_too_large_computer(fileSize: lightSendSizeText(facts.bytes))
              : facts.tv
              ? t.light_send_too_large_tv(fileSize: lightSendSizeText(facts.bytes))
              : t.light_send_too_large_phone(fileSize: lightSendSizeText(facts.bytes)),
        ),
    ];

    return AlertDialog(
      key: const Key('light_send_sheet'),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(t.light_send_title),
          // The credit stays on a TV, as text: a TV has no browser for the site
          if (facts.tv)
            Text(
              t.light_send_with_vorqalux,
              key: const Key('light_send_with_vorqalux'),
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.primary),
            )
          else
            InkWell(
              key: const Key('light_send_with_vorqalux'),
              onTap: () => _open(vorqaluxSite),
              child: Text(
                t.light_send_with_vorqalux,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.primary,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: children,
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('light_send_cancel'),
          // The remote of a TV starts here: Continue is one press away, never the first OK
          autofocus: facts.tv,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t.cancel),
        ),
        if (fit == LightSendFit.fits)
          FilledButton(
            key: const Key('light_send_continue'),
            onPressed: () => Navigator.of(context).pop(LightSendChoice.send),
            child: Text(facts.scale == LightScale.resamples ? t.light_send_anyway : t.continue$),
          ),
        if (fit == LightSendFit.photoTooLarge)
          FilledButton(
            key: const Key('light_send_smaller'),
            onPressed: () => Navigator.of(context).pop(LightSendChoice.smaller),
            child: Text(t.light_send_smaller),
          ),
      ],
    );
  }
}
