import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'core/barcode.dart';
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

/// Skanon një kod të vetëm dhe e kthen.
Future<String?> scanOne(BuildContext context) {
  var done = false;
  return modal<String>(context, 'Skano barkodin', (m) => Scanner((c) {
        if (done) return;
        done = true;
        Navigator.pop(m, c);
      }));
}
