// "Send by light" of the export page (lot VQ6-SETTINGS-LIGHT): the code the other device shows typed here (it replaces
// the passphrase: the file is sealed with it), what travels with the accounts and what can be revoked, the question of
// D8 when the server makes no session for the other device (a server this device cannot reach is said so instead),
// then the warning and the sheet of every sending by light (M12) and its page. The code never stays on this screen:
// the dialog that holds it is closed before the sheet opens.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/domain/services/pairing/pairing_protocol.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_light.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/widgets/light_send/light_send_flow.dart';
import 'package:immich_mobile/providers/settings_file/settings_light.provider.dart';
import 'package:immich_ui/immich_ui.dart';

/// Sends this install's settings at [level] by light; nothing when Send by light is not offered here
Future<void> sendSettingsByLight(BuildContext context, WidgetRef ref, SettingsFileLevel level) async {
  final flow = LightSendFlow.of(ref);
  if (flow == null) {
    return;
  }
  final code = await showSettingsLightCodeDialog(context, accounts: level == SettingsFileLevel.accounts);
  if (code == null || !context.mounted) {
    return;
  }
  final sent = await ref
      .read(settingsLightSenderProvider)
      .send(context, flow, level: level, code: code, askOwnSignIn: () => askSettingsLightOwnSignIn(context));
  switch (sent) {
    case SettingsLightSent.signedInThere:
      snackbar.info(StaticTranslations.instance.settings_light_other_signed_in);
    case SettingsLightSent.serverUnreachable:
      if (context.mounted) {
        await showSettingsLightServerUnreachable(context);
      }
    case SettingsLightSent.cancelled || SettingsLightSent.sent:
      break;
  }
}

/// With accounts, this device could not reach its server: nothing is sent, the user tries again once it is reachable
Future<void> showSettingsLightServerUnreachable(BuildContext context) {
  final t = context.t;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      key: const Key('settings_light_server_unreachable'),
      title: Text(t.light_send_title),
      content: Text(t.settings_light_server_unreachable),
      actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text(t.ok))],
    ),
  );
}

/// The code of the other device, normalised; null when cancelled
Future<String?> showSettingsLightCodeDialog(BuildContext context, {required bool accounts}) => showDialog<String>(
  context: context,
  builder: (_) => SettingsLightCodeDialog(accounts: accounts),
);

class SettingsLightCodeDialog extends StatefulWidget {
  const SettingsLightCodeDialog({super.key, required this.accounts});

  final bool accounts;

  @override
  State<SettingsLightCodeDialog> createState() => _SettingsLightCodeDialogState();
}

class _SettingsLightCodeDialogState extends State<SettingsLightCodeDialog> {
  final _code = TextEditingController();
  bool _tried = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    final code = normalizeSettingsLightCode(_code.text);
    if (code == null) {
      setState(() => _tried = true);
      return;
    }
    Navigator.of(context).pop(code);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final invalid = _tried && normalizeSettingsLightCode(_code.text) == null;
    return AlertDialog(
      key: const Key('settings_light_code_dialog'),
      title: Text(t.light_send_title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.settings_light_code_intro, key: const Key('settings_light_code_intro')),
              const SizedBox(height: 16),
              TextField(
                key: const Key('settings_light_code'),
                controller: _code,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [LengthLimitingTextInputFormatter(pairingCodeLength + 4)],
                onChanged: (_) {
                  if (_tried) {
                    setState(() {});
                  }
                },
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: t.settings_light_code_label,
                  errorText: invalid ? t.settings_light_code_invalid : null,
                  errorMaxLines: 3,
                  border: const OutlineInputBorder(),
                ),
              ),
              if (widget.accounts) ...[
                const SizedBox(height: 16),
                Text(t.settings_light_accounts_line, key: const Key('settings_light_accounts_line')),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(t.cancel)),
        FilledButton(key: const Key('settings_light_code_continue'), onPressed: _submit, child: Text(t.continue$)),
      ],
    );
  }
}

/// D8: the server made no session for the other device; true when the user sends this device's own sign in
Future<bool> askSettingsLightOwnSignIn(BuildContext context) async {
  final t = context.t;
  final answer = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      key: const Key('settings_light_own_sign_in_question'),
      title: Text(t.light_send_title),
      content: Text(t.settings_light_own_sign_in_question),
      actions: [
        TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: Text(t.cancel)),
        FilledButton(
          key: const Key('settings_light_own_sign_in_send'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(t.settings_light_own_sign_in_send),
        ),
      ],
    ),
  );
  return answer ?? false;
}
