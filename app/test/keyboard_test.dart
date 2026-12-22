import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/main.dart';
import 'package:marketetos/ui.dart' show Btn;
import 'package:material_ui/material_ui.dart';

/// Me tastierën e telefonit të hapur, fusha dhe butoni duhet të mbeten të prekshme.
void main() {
  setUpAll(() => boot(':memory:'));
  for (final (name, size, keyboard) in [('iPhone', const Size(393, 852), 336.0), ('telefon i vogël', const Size(360, 640), 300.0)]) {
    testWidgets('lidhja me serverin në $name', (t) async {
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = size
        ..padding = const FakeViewPadding(top: 59)
        ..viewPadding = const FakeViewPadding(top: 59, bottom: 34)
        ..viewInsets = FakeViewPadding(bottom: keyboard);
      addTearDown(t.view.reset);
      await t.pumpWidget(const MarketetOS());
      await t.pump(const Duration(seconds: 1));
      final f = find.byKey(const ValueKey('f:Adresa e serverit'));
      await t.ensureVisible(f);
      await t.pump(const Duration(milliseconds: 300));
      expect(f.hitTestable(), findsOneWidget);
      final b = find.widgetWithText(Btn, 'Vazhdo');
      await t.ensureVisible(b);
      await t.pump(const Duration(milliseconds: 300));
      expect(b.hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
