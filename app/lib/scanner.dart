import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'ui.dart';

/// Skanimi me kamerë në telefon. I njëjti kod nuk lexohet dy herë brenda 1.5 sekondash.
class Scanner extends StatefulWidget {
  const Scanner(this.onCode, {super.key});
  final void Function(String) onCode;
  @override
  State<Scanner> createState() => _ScannerState();
}

class _ScannerState extends State<Scanner> {
  final c = MobileScannerController();
  String last = '';
  DateTime at = DateTime(2000);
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
              final now = DateTime.now();
              if (code == null || (code == last && now.difference(at).inMilliseconds < 1500)) return;
              last = code;
              at = now;
              widget.onCode(code);
            },
          ),
        ),
      );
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
