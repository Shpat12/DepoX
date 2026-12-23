// Skanimi me kamerën e telefonit te arka dhe te produkti i ri, me një kamerë të rreme që «sheh» kodet që i japim.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/scanner.dart';
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'drive.dart';

class FakeCamera extends MobileScannerPlatform {
  final _codes = StreamController<BarcodeCapture?>.broadcast();
  void see(String code) => _codes.add(BarcodeCapture(barcodes: [Barcode(rawValue: code)]));
  @override
  Stream<BarcodeCapture?> get barcodesStream => _codes.stream;
  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();
  @override
  Widget buildCameraView() => const ColoredBox(color: Colors.black);
  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async => const MobileScannerViewAttributes(cameraDirection: CameraFacing.back, currentTorchMode: TorchState.unavailable, size: Size(640, 480));
  @override
  Future<void> stop() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> updateScanWindow(Rect? window) async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('kamera te arka dhe te produkti', (t) async {
    isPhoneOs = true;
    final cam = FakeCamera();
    MobileScannerPlatform.instance = cam;
    final d = Drive(t);
    List<J> cart() => J.list(local.json(session.own('cart')));
    // Kodi qëndron para kamerës [ms] milisekonda, me nga një lexim çdo çerek sekonde.
    Future<void> hold(String code, [int ms = 600]) async {
      for (var i = 0; i < ms; i += 250) {
        cam.see(code);
        await d.tick(250);
      }
    }

    Future<void> away() => d.tick(1700);

    await d.start(server, 'kamera');
    await d.login('pronari', 'demo1234');
    await d.said('Mirë se erdhe');
    await d.ready();
    await d.go('pos');
    await d.wait(find.byTooltip('Skano me kamerë'));
    await d.tap(find.byTooltip('Skano me kamerë'));
    await d.wait(find.byType(Scanner));
    final box = find.byType(Dialog);
    Finder on(String s) => find.descendant(of: box, matching: find.textContaining(s));

    await hold('5449000000439', 4000);
    expect(cart().single.n('qty'), 1, reason: 'i mbajtur 4 sekonda, shtohet një herë');
    await d.wait(on('Coca-Cola 1.5L'));
    await d.wait(on('1,70'));
    d.step('produkti shihet menjëherë te kamera, një copë');
    await d.shot('kamera-1');

    await away();
    await hold('5449000000439');
    expect(cart().single.n('qty'), 2);
    await d.tap(find.descendant(of: box, matching: find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == 'Shto: Coca-Cola 1.5L')));
    expect(cart().single.n('qty'), 3);
    d.step('përsëri pas largimit, dhe me +');

    await hold('3830001000011');
    await d.wait(on('Qumësht 1L'));
    await hold('9999999999994');
    await d.wait(on('nuk është në katalog'));
    expect(cart().length, 2);
    await d.shot('kamera-2');
    await hold('3830001000028');
    await d.wait(on('nuk është në katalog'), gone: true);
    await d.wait(on('Kos 500g'));
    d.step('kodi i panjohur tregohet dhe skanimi vazhdon');

    // Etiketa e peshores: 201 = domate, 0,500 kg.
    await hold('2100201005007');
    await d.wait(on('Domate'));
    expect(cart().last.n('qty'), .5);
    d.step('etiketa e peshores');
    await d.shot('kamera-3');

    await d.press(t.widget<Btn>(find.descendant(of: box, matching: find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Vazhdo te shporta')))).label);
    await d.wait(find.byType(Scanner), gone: true);
    await d.wait(find.text('Coca-Cola 1.5L'));
    expect(find.text('Cash').hitTestable(), findsOneWidget);
    await d.shot('kamera-4');
    d.step('nga kamera te pagesa');

    if (find.byTooltip('Mbyll shportën').evaluate().isNotEmpty) await d.tap(find.byTooltip('Mbyll shportën'));
    await d.go('products');
    await d.press('Produkt i ri');
    await d.tap(find.byTooltip('Skano'));
    await d.wait(find.byType(Scanner));
    await hold('8690000000012');
    await d.wait(find.byType(Scanner), gone: true);
    await d.wait(find.textContaining('8690000000012'));
    d.step('barkodi te produkti i ri');
  });
}
