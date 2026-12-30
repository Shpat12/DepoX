// Dy klikime të shpejta dhe ruajtja që mbaron pasi dritarja u mbyll: mbyllet vetëm dritarja e vet, kurrë faqja poshtë saj.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/theme.dart';
import 'package:marketetos/ui.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late BuildContext page;
  Future<void> open(WidgetTester t, String title, Widget Function(BuildContext) child) async {
    unawaited(modal<void>(page, title, child));
    await t.pumpAndSettle();
  }

  Future<void> start(WidgetTester t) => t.pumpWidget(MaterialApp(theme: appTheme(Brightness.light), home: Scaffold(body: Builder(builder: (c) {
        page = c;
        return const Text('faqja');
      }))));

  Future<void> twice(WidgetTester t, Finder f) async {
    final at = t.getCenter(f);
    await t.tapAt(at);
    await t.tapAt(at);
    await t.pumpAndSettle();
  }

  testWidgets('klikimi i dyfishtë mbi «X», «Anulo» dhe një buton që mbyll', (t) async {
    await start(t);
    for (final (i, find_) in [() => find.byTooltip('Mbyll').last, () => find.text('Anulo').last, () => find.text('Mbaro').last].indexed) {
      await open(t, 'e para', (_) => const SizedBox(height: 40));
      await open(t, 'e dyta', (m) => Column(children: [
            FormBox(onSave: () async {}, children: const []),
            Btn('Mbaro', () async {
              await Future<void>.delayed(const Duration(milliseconds: 1));
              if (m.mounted) shut(m);
            }),
          ]));
      await twice(t, find_());
      expect((find.text('e dyta').evaluate().length, find.text('e para').evaluate().length, find.text('faqja').evaluate().length), (0, 1, 1), reason: '$i');
      await twice(t, find.byTooltip('Mbyll'));
      expect(find.text('faqja').hitTestable(), findsOneWidget, reason: '$i');
    }
    shut(page); // faqja e parë nuk mbyllet kurrë
    await t.pumpAndSettle();
    expect(find.text('faqja'), findsOneWidget);
  });

  testWidgets('ruajtja mbaron pasi dritarja u mbyll, ose kur mbi të është hapur një tjetër', (t) async {
    await start(t);
    var saved = 0;
    Widget slow(BuildContext m) => Live(builder: (_, set) => FormBox(onSave: () async {
          await Future<void>.delayed(const Duration(seconds: 2));
          set(() => saved++);
          if (m.mounted) shut(m);
        }, children: const []));
    await open(t, 'e ngadalta', slow);
    await t.tap(find.text('Ruaj'));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.byTooltip('Mbyll'));
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect((saved, t.takeException()), (1, null));
    expect(find.text('faqja').hitTestable(), findsOneWidget);

    await open(t, 'e ngadalta', slow);
    await t.tap(find.text('Ruaj'));
    await t.pump(const Duration(milliseconds: 100));
    unawaited(modal<void>(page, 'mbi të', (_) => const SizedBox(height: 40)));
    await t.pump(const Duration(seconds: 3));
    await t.pump(const Duration(seconds: 1));
    expect((saved, find.text('e ngadalta').evaluate().length, find.text('mbi të').evaluate().length), (2, 0, 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('data me shkronja të mëdha në një kolonë të ngushtë nuk del jashtë', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.light),
      home: MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
        child: Scaffold(body: Center(child: SizedBox(width: 140, child: DateField('Skadenca', '2027-12-31', (_) {}, clear: true)))),
      ),
    ));
    expect(t.takeException(), isNull);
  });
}
