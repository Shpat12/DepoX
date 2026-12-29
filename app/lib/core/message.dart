import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ui.dart';

/// Hapja e WhatsApp-it, Viber-it ose SMS-së; provat e zëvendësojnë.
Future<bool> Function(Uri) openLink = (u) => launchUrl(u, mode: LaunchMode.externalApplication);

/// Numri në formë ndërkombëtare, vetëm shifra: «044 123 456» → 38344123456. Null kur nuk duket si numër telefoni.
String? phoneNumber(String? s) {
  var t = (s ?? '').split(RegExp(r'[,;/]')).first.replaceAll(RegExp(r'[\s().\-]'), '');
  if (t.startsWith('+')) {
    t = t.substring(1);
  } else if (t.startsWith('00')) {
    t = t.substring(2);
  } else if (t.startsWith('0')) {
    t = '383${t.substring(1)}';
  } else if (RegExp(r'^4[3-9]\d{6}$').hasMatch(t)) {
    t = '383$t';
  }
  // «+383 (0)44…»
  if (t.startsWith('3830')) t = '383${t.substring(4)}';
  return RegExp(r'^[1-9]\d{9,14}$').hasMatch(t) ? t : null;
}

/// Një mesazh i gatshëm që mund të ndryshohet para dërgimit. Programi vetëm e hap aplikacionin e mesazheve: dërgon njeriu.
/// [opened] thirret kur u hap ose u kopjua.
Future<void> writeMessage(BuildContext context, String title, {String? phone, required String text, Future<void> Function()? opened}) {
  final c = ctl(text), to = phoneNumber(phone);
  return modal<void>(context, title, (m) {
    Future<void> copy() => Clipboard.setData(ClipboardData(text: c.text));
    Future<void> go(Uri u, String app, {bool paste = false}) async {
      try {
        if (paste) await copy();
        if (!await openLink(u)) throw Exception();
        if (paste) toast('Teksti u kopjua. Ngjiteni te biseda.');
      } catch (_) {
        await copy();
        return toast('$app nuk u hap në këtë pajisje. Teksti u kopjua, ngjiteni ku të doni.', bad: true);
      }
      await opened?.call();
      if (m.mounted) Navigator.pop(m);
    }

    return Gap([
      TextField(key: const ValueKey('f:Mesazhi'), controller: c, minLines: 3, maxLines: 10, decoration: const InputDecoration(labelText: 'Mesazhi')),
      if (to == null) Note((phone ?? '').trim().isEmpty ? 'Nuk ka numër telefoni të shënuar. Kopjojeni tekstin ose shkruani numrin te të dhënat.' : 'Numri «$phone» nuk duket i plotë. Kopjojeni tekstin ose rregulloni numrin.'),
      Wrap(spacing: 9, runSpacing: 9, alignment: WrapAlignment.end, children: [
        Btn('Kopjo', () async {
          await copy();
          toast('Teksti u kopjua.');
          await opened?.call();
          if (m.mounted) Navigator.pop(m);
        }, icon: LucideIcons.copy),
        if (to != null) ...[
          if (isPhoneOs) Btn('SMS', () => go(Uri.parse('sms:+$to?body=${Uri.encodeComponent(c.text)}'), 'SMS'), icon: LucideIcons.messageSquare),
          // Viber nuk e merr tekstin nga lidhja: hapet biseda dhe teksti ngjitet.
          Btn('Viber', () => go(Uri.parse('viber://chat?number=%2B$to'), 'Viber', paste: true), icon: LucideIcons.phone),
          Btn('WhatsApp', () => go(Uri.parse('https://wa.me/$to?text=${Uri.encodeComponent(c.text)}'), 'WhatsApp'), icon: LucideIcons.send, kind: K.primary),
        ],
      ]),
    ]);
  });
}
