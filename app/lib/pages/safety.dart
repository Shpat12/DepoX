import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/json.dart';
import '../core/session.dart';
import '../core/spare.dart';
import '../files.dart';
import '../ui.dart';

bool get _owner => session.me.s('kind') == 'owner';

/// Zgjedhja e dosjes; provat e zëvendësojnë.
Future<String?> Function() pickFolder = () async => (await FilePicker.pickDirectory(dialogTitle: 'Ku ruhen kopjet'))?.toFilePath();
Future<Doc?> pickCopy() => pickDoc(['kopje']);

/// Çelësat e pajisjeve të marketit, me fjalëkalimin e pronarit.
Future<List<Uint8List>> _keys(String password) async => [for (final d in J.list(await api.call('/devices/keys', body: {'password': password}))) base64Decode(d.s('secret'))];

/// Enkriptimi, kopja në USB dhe rikthimi.
class SafetyPanel extends StatefulWidget {
  const SafetyPanel({super.key});
  @override
  State<SafetyPanel> createState() => _SafetyPanelState();
}

class _SafetyPanelState extends State<SafetyPanel> with Busy {
  String mode = spare.mode;
  String? dir = spare.dir;

  void encryption(bool on) => ask(context, on ? 'Ndiz enkriptimin' : 'Fik enkriptimin', label: 'Fjalëkalimi im', secret: true, submit: on ? 'Ndize' : 'Fike',
      text: on
          ? 'Të dhënat në këtë pajisje mbyllen përsëri me çelësin e saj.'
          : 'Kush e merr këtë pajisje do të mund t\'i lexojë shitjet, klientët me borxhe dhe sesionet e hapura. Çelësi fiskal dhe kopjet në USB mbeten të enkriptuara. Fikja shënohet te «Historia».', onOk: (p) async {
        await session.saveDevice();
        await api.call('/devices/${local.vault.id}/encryption', body: {'password': p, 'on': on});
        local.setEncrypted(on);
        toast(on ? 'Enkriptimi u ndez.' : 'Enkriptimi u fik.');
        if (mounted) setState(() {});
      });

  void unlock() => ask(context, 'Hap të dhënat e kyçura', label: 'Fjalëkalimi im', secret: true, submit: 'Hapi', text: 'Çelësi merret nga serveri. Veprimet e padërguara kthehen në radhë dhe dërgohen.', onOk: (p) async {
        final keys = await _keys(p);
        var n = 0, left = 0;
        for (final f in local.locked) {
          final got = local.recover(f, keys);
          got == null ? left++ : n += got;
        }
        await _back(n);
        if (left > 0) throw Fail('$left skedar nuk u hap me asnjë çelës të këtij marketi. Mbetet në pajisje.');
        if (mounted) setState(() {});
      });

  Future<void> _back(int n) async {
    offline.reload();
    toast(n == 0 ? 'Nuk kishte veprime të reja për t\'u kthyer.' : '$n veprime u kthyen në radhë.');
    await offline.sync(session.businessId, retryFailed: true);
  }

  Future<void> fromCopy() async {
    final d = await pickCopy();
    if (d == null || !mounted) return;
    await ask(context, 'Rikthe veprimet nga kopja', label: 'Fjalëkalimi im', secret: true, submit: 'Riktheji', text: 'Veprimet e padërguara të arkës futen në radhën e kësaj pajisjeje. Ato që serveri i ka marrë tashmë nuk regjistrohen dy herë.', onOk: (p) async {
      final data = Spare.unpack('queue', d.bytes, await _keys(p));
      await _back(local.restoreQueue([for (final r in jsonDecode(utf8.decode(data)) as List) (r as Map).cast<String, Object?>()]));
    });
  }

  /// Kodi shihet vetëm me fjalëkalim: kush e ka, e hap tërë kopjen e marketit.
  void showCode() {
    final b = session.businessId, had = spare.code(b);
    ask(context, had == null ? 'Kodi i kopjes së marketit' : 'Shfaq kodin e kopjes', label: 'Fjalëkalimi im', secret: true, submit: 'Vazhdo', text: 'Kopja e marketit hapet vetëm me këtë kod.', onOk: (p) async {
      await _keys(p);
      final code = had ?? Spare.newCode();
      if (!mounted) return;
      if (had == null) {
        final ok = await ask(context, 'Shkruajeni këtë kod në letër', submit: 'E shkrova', label: 'Shkruani 5 shenjat e fundit të kodit', secret: true,
            text: '$code\n\nRuajeni në dy vende, larg kompjuterit. Pa të, kopja nuk hapet më nga askush, as nga ne.', onOk: (v) async {
          if (v.toUpperCase() != code.split('-').last) throw const Fail('Nuk përputhet. Shkruani 5 shenjat e fundit të kodit.');
          spare.setCode(b, code);
        });
        if (ok) toast('Kodi u vendos. Kopjet e marketit enkriptohen me të.');
      } else {
        await modal<void>(context, 'Kodi i kopjes', (_) => SelectableText(code, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)));
      }
      if (mounted) setState(() {});
    });
  }

  Future<void> saveNow() => run(() async {
        final d = await spare.market(api, session.businessId, session.business.s('name'));
        if (spare.on) {
          await File('${spare.dir}${Platform.pathSeparator}${d.name}').writeAsBytes(d.bytes, flush: true);
          toast('Kopja u ruajt te «${spare.dir}».');
        } else {
          await saveDoc(d.name, d.bytes);
        }
      });

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: Listenable.merge([spare, session]), builder: (context, _) {
        final enc = local.vault.encrypted, locked = local.locked.length, manage = session.can('settings.manage'), code = spare.code(session.businessId);
        return Panel(title: 'Siguria e të dhënave', child: Gap([
          Row(children: [Expanded(child: two('Të dhënat në këtë pajisje', enc ? 'Nuk lexohen jashtë këtij kompjuteri' : 'Kushdo që e merr pajisjen mund t\'i lexojë')), Pill(enc ? 'Të enkriptuara' : 'Të hapura', enc ? Tone.good : Tone.bad)]),
          if (Platform.isWindows && enc) const Muted('Vendosini Windows-it fjalëkalim: pa të, kush e ndez kompjuterin e hap edhe programin.'),
          if (session.business.s('fiscalMode') == 'live') const Muted('Kuponi fiskal kërkon që enkriptimi të mbetet gjithmonë i ndezur.')
          else if (_owner) Align(alignment: Alignment.centerLeft, child: Btn(enc ? 'Fik enkriptimin' : 'Ndiz enkriptimin', () => encryption(!enc), small: true)),
          if (locked > 0) Note(_owner ? 'Të dhënat e mëparshme të kësaj pajisjeje janë të kyçura, sepse çelësi i saj humbi.' : 'Të dhënat e mëparshme të kësaj pajisjeje janë të kyçura. I hap pronari, kur kyçet këtu.', bad: true, trailing: _owner ? Btn('Hapi', unlock, small: true) : null),
          if (manage) ...[
            const Head2('Kopja në USB ose në një kompjuter tjetër'),
            Sel('Kur ruhet', mode, const [('off', 'Kurrë'), ('offline', 'Vetëm kur nuk ka internet'), ('always', 'Gjithmonë, edhe një kopje në ditë')], (v) => setState(() => mode = v)),
            if (mode != 'off') Row(children: [Expanded(child: two('Dosja', dir ?? 'E pazgjedhur')), Btn('Zgjidh', () async {
                  final d = await pickFolder();
                  if (d != null) setState(() => dir = d);
                }, icon: LucideIcons.folder, small: true)]),
            if (mode == 'always') Muted(code == null ? 'Për kopjen e përditshme krijoni më poshtë kodin e kopjes.' : 'Kopja e përditshme ruhet kur pronari është i kyçur në këtë pajisje. Mbahen 14 të fundit.'),
            if (spare.problem case final p?) Note(p, bad: true, trailing: Btn('Provo përsëri', spare.write, small: true)),
            Align(alignment: Alignment.centerRight, child: Btn('Ruaj zgjedhjen', () => run(() async {
                  await spare.setUp(mode, dir);
                  toast(mode == 'off' ? 'Kopja në USB u fik.' : 'Kopja u ndez.');
                }), kind: K.primary, busy: busy)),
          ],
          if (_owner) ...[
            const Head2('Kopja e tërë marketit'),
            const Muted('Produktet, shitjet, borxhet dhe punëtorët, pa fjalëkalimet dhe pa fotot e faturave. Rikthehet nga administratori në çdo server.'),
            Wrap(spacing: 8, runSpacing: 8, children: [Btn(code == null ? 'Krijo kodin e kopjes' : 'Shfaq kodin', showCode, small: true), if (code != null) Btn('Ruaj kopjen tani', saveNow, small: true, icon: LucideIcons.download, busy: busy), Btn('Rikthe veprimet nga USB', fromCopy, small: true)]),
          ],
        ]));
      });
}
