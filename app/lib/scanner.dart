import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'core/barcode.dart';
import 'core/json.dart';
import 'ui.dart';

/// Skanimi me kamerë në telefon. I njëjti kod lexohet përsëri vetëm pasi të largohet nga kamera.
class Scanner extends StatefulWidget {
  const Scanner(this.onCode, {super.key});
  final void Function(String) onCode;
  @override
  State<Scanner> createState() => _ScannerState();
}

class _ScannerState extends State<Scanner> {
  final c = MobileScannerController(), gate = ScanGate();
  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          height: 280,
          child: MobileScanner(
            controller: c,
            errorBuilder: (_, e) => Center(child: Note(e.errorCode == MobileScannerErrorCode.permissionDenied ? 'Lejoni kamerën për MarketetOS te cilësimet e telefonit.' : 'Kamera nuk u hap.', bad: true)),
            onDetect: (r) {
              final code = r.barcodes.map((b) => b.rawValue).nonNulls.firstOrNull;
              // Derisa mbi kamerën është hapur një dritare tjetër (p.sh. pesha), kodet vetëm mbahen mend.
              if (code == null || !gate.take(code, DateTime.now()) || ModalRoute.of(context)?.isCurrent == false) return;
              widget.onCode(code);
            },
          ),
        ),
      );
}

/// Shenja që jep telefoni pas çdo leximi: dridhje dhe zë, të ndryshme kur kodi nuk njihet.
void scanned(bool ok) {
  ok ? HapticFeedback.mediumImpact() : HapticFeedback.heavyImpact();
  SystemSound.play(ok ? SystemSoundType.click : SystemSoundType.alert);
}

/// Skanon disa produkte radhazi dhe i tregon nën kamerë. [take] e shton produktin te lista e faqes,
/// [count] tregon sasinë e tij atje, [step] e ndryshon, [unknown] e krijon produktin që mungon.
Future<void> scanProducts(BuildContext context, {required J? Function(String code) find, required void Function(J) take, String? Function(J)? count, void Function(J, int)? step, void Function(String code)? unknown}) {
  final seen = <J>[];
  String? missing;
  return modal<void>(context, 'Skano produktet', (m) => StatefulBuilder(builder: (_, set) => Gap([
        Scanner((c) {
          final p = find(c);
          scanned(p != null);
          if (p != null) take(p);
          set(() {
            missing = p == null ? c : null;
            if (p != null) {
              seen
                ..removeWhere((x) => x.s('id') == p.s('id'))
                ..insert(0, p);
            }
          });
        }),
        if (missing case final code?) ...[
          Note('«$code» nuk është në katalog.', bad: true),
          if (unknown != null) Btn('Krijo produkt me këtë barkod', () {
            Navigator.pop(m);
            unknown(code);
          }, icon: LucideIcons.plus),
        ],
        if (seen.isEmpty) const Muted('Drejtojeni kamerën te barkodi. Kamera mbetet e hapur për disa produkte radhazi.'),
        for (final p in seen.take(5))
          Row(children: [
            Expanded(child: Text(p.s('name'), style: TextStyle(fontWeight: p == seen.first && missing == null ? FontWeight.w600 : null))),
            if (step != null) IcoBtn(LucideIcons.minus, 'Zvogëlo: ${p.s('name')}', () => set(() => step(p, -1))),
            if (count?.call(p) case final n?) Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Text(n)),
            if (step != null) IcoBtn(LucideIcons.plus, 'Shto: ${p.s('name')}', () => set(() => step(p, 1))),
          ]),
        if (seen.length > 5) Muted('dhe ${seen.length - 5} të tjera'),
        if (seen.isNotEmpty) Btn('Përfundo skanimin', () => Navigator.pop(m), kind: K.primary),
      ])));
}

/// Skanon një kod të vetëm dhe e kthen.
Future<String?> scanOne(BuildContext context) {
  var done = false;
  return modal<String>(context, 'Skano barkodin', (m) => Scanner((c) {
        if (done) return;
        done = true;
        Navigator.pop(m, c);
      }));
}
