import 'package:barcode/barcode.dart';
import 'package:material_ui/material_ui.dart';

import '../core/coupon.dart';
import '../core/json.dart';
import '../core/print.dart';
import '../core/session.dart';
import '../main.dart';
import '../theme.dart';
import '../ui.dart';

/// Kuponi në ekran: klienti e skanon QR-në pa letër.
Future<void> showCoupon(BuildContext context, J sale, J coupon, {J? back}) async {
  final lines = await printer.couponPaper(sale, coupon, session.business, storeOf(sale), back: back);
  if (context.mounted) await modal<void>(context, 'Kuponi fiskal', (_) => Center(child: Paper(lines)));
}

/// I njëjti dokument që shkon te printeri, i vizatuar në ekran. Letra është gjithmonë e bardhë.
class Paper extends StatelessWidget {
  const Paper(this.lines, {super.key});
  final List<PLine> lines;
  @override
  Widget build(BuildContext context) {
    const ink = Color(0xff111111), size = 13.0;
    Widget text(PLine l) {
      final s = TextStyle(color: ink, fontSize: size * (l.big ? 1.45 : l.small ? .82 : 1), fontWeight: l.bold ? FontWeight.w700 : FontWeight.w400);
      if (l.center) return Text(l.left, textAlign: TextAlign.center, style: s);
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (l.left.isNotEmpty) Expanded(child: Text(l.left, style: s)),
        if (l.left.isEmpty) Expanded(child: Text(l.right, style: s, textAlign: TextAlign.right)) else if (l.right.isNotEmpty) Padding(padding: const EdgeInsets.only(left: 6), child: Text(l.right, style: s)),
      ]);
    }

    return Container(
      width: 340, padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6), border: Border.all(color: context.p.line)),
      child: Gap(by: 3, [
        for (final l in lines)
          switch (l.kind) {
            PKind.logo => Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 190, maxHeight: 90), child: Image.memory(l.logo!))),
            PKind.mark => Center(child: Image.memory(l.logo!, width: 92, semanticLabel: 'RKS MF')),
            PKind.qr => Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Center(child: Semantics(label: 'Kodi QR', child: CustomPaint(size: const Size.square(220), painter: _Qr(l.left))))),
            PKind.rule || PKind.hash || PKind.edges => const Divider(color: Color(0x66000000), height: 9),
            PKind.line => const Divider(color: ink, height: 7, thickness: 1.3),
            PKind.cols => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(flex: 10, child: Text(l.left, style: const TextStyle(color: ink, fontSize: size))),
                Expanded(flex: 7, child: Text(l.mid!, textAlign: TextAlign.center, style: const TextStyle(color: ink, fontSize: size))),
                Expanded(flex: 5, child: Text(l.right, textAlign: TextAlign.right, style: const TextStyle(color: ink, fontSize: size))),
              ]),
            PKind.text => text(l),
          },
      ]),
    );
  }
}

class _Qr extends CustomPainter {
  const _Qr(this.data);
  final String data;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = const Color(0xff000000);
    for (final e in Barcode.qrCode().make(data, width: size.width, height: size.height)) {
      if (e is BarcodeBar && e.black) canvas.drawRect(Rect.fromLTWH(e.left, e.top, e.width, e.height), p);
    }
  }

  @override
  bool shouldRepaint(_Qr old) => old.data != data;
}
