// Çdo rol dhe çdo e drejtë e vetme: hapet çdo faqe, çdo skedë, çdo buton dhe rreshti i parë i çdo liste.
// Kërkohet: programi të mos tregojë asgjë që serveri e ndalon, të mos dalë gabim, dhe asnjë përgjigje 5xx.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/files.dart' as files;
import 'package:marketetos/shell.dart' as shell;
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';

import 'drive.dart';

/// Ndërmjetës që shënon çdo kërkesë të cilën serveri e refuzoi ose ku dështoi.
class Spy {
  final bad = <String>[];
  late final ServerSocket s;
  Future<int> open() async {
    s = await ServerSocket.bind('127.0.0.1', 0);
    final to = server.split(':');
    s.listen((a) async {
      final b = await Socket.connect(to[0], int.parse(to[1]));
      var asked = '';
      a.listen((d) {
        final m = RegExp(r'(GET|POST|PUT|DELETE) (\S+) HTTP').firstMatch(latin1.decode(d));
        if (m != null) asked = '${m[1]} ${m[2]}';
        b.add(d);
      }, onDone: b.destroy, onError: (_) => b.destroy());
      b.listen((d) {
        final m = RegExp(r'^HTTP/1\.1 (403|5\d\d|404|405)').firstMatch(latin1.decode(d.take(20).toList()));
        if (m != null) bad.add('${m[1]} $asked');
        a.add(d);
      }, onDone: a.destroy, onError: (_) => a.destroy());
    }, onError: (_) {});
    return s.port;
  }
}

const _skip = 'Fik|Ndize|Dil|Ndërro|Shiko për version|Dërgo tani|Kërko përditësim|Mbroje|Rinis|Fshi|Hiq|Ndale|Anulo|Kthe mbrapsht|Hape shkarkimin';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('të drejtat', (t) async {
    final d = Drive(t), spy = Spy();
    files.saveDoc = (n, b) async {};
    files.pickDoc = (_) async => null;
    await d.start('127.0.0.1:${await spy.open()}', 'tedrejtat');
    await d.login('pronari', 'demo1234');
    await d.entered();

    // Përdoruesit krijohen me vetë serverin, me fjalëkalimin e ndryshuar tashmë.
    final http = HttpClient();
    Future<J> post(String path, Map<String, dynamic> body, [String? token]) async {
      final q = await http.postUrl(Uri.parse('http://$server/api$path'));
      q.headers.contentType = ContentType.json;
      if (token != null) q.headers.set('Authorization', 'Bearer $token');
      q.add(utf8.encode(jsonEncode(body)));
      final r = await q.close(), text = await utf8.decodeStream(r);
      expect(r.statusCode, 200, reason: '$path $text');
      return J(jsonDecode(text) as Map<String, dynamic>);
    }

    final roles = {for (final r in J.list(await api.call('/staff/roles'))) r.s('name'): r.s('id')};
    final perms = {for (final r in J.list(await api.call('/staff/permissions'))) r.s('key'): r.s('label')};
    expect(perms.length, greaterThan(18));
    final people = <(String, String)>[];
    Future<void> add(String user, String name, {List<String> role = const [], List<String> granted = const []}) async {
      await api.call('/staff', body: {'fullName': name, 'username': user, 'password': 'nisja-1-2-3', 'active': true, 'allStores': true, 'storeIds': <String>[], 'roleIds': role, 'granted': granted, 'denied': <String>[]});
      final token = (await post('/auth/login', {'username': user, 'password': 'nisja-1-2-3'})).s('token');
      await post('/auth/password', {'current': 'nisja-1-2-3', 'next': 'dielli mbi mal'}, token);
      people.add((user, name));
    }

    for (final e in roles.entries) {
      await add('roli${people.length}', 'Roli ${e.key}', role: [e.value]);
    }
    await add('asnje', 'Pa asnjë të drejtë');
    for (final p in perms.keys) {
      await add('vetem${people.length}', 'Vetëm $p', granted: [p]);
    }

    final problems = <String>{};
    Future<void> look(String where) async {
      for (var i = 0; i < 40 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty; i++) {
        await d.tick(100);
      }
      await d.tick(150);
      final e = t.takeException();
      if (e != null) problems.add('$where: përjashtim ${'$e'.split('\n').first}');
      for (final x in spy.bad) {
        problems.add('$where: $x');
      }
      spy.bad.clear();
      for (final bad in ['Nuk keni', 'Ndodhi një gabim']) {
        if (find.textContaining(bad).evaluate().isNotEmpty) problems.add('$where: në ekran «$bad…»');
      }
      clearToasts();
    }

    Future<void> close() async {
      for (var i = 0; i < 6 && find.byType(Dialog).evaluate().isNotEmpty; i++) {
        final x = find.byTooltip('Mbyll').hitTestable();
        final top = find.byType(Dialog).evaluate().last;
        // Dritarja që po mbyllet nuk mbyllet edhe një herë: përndryshe do të hiqej faqja poshtë saj.
        if (ModalRoute.of(top)?.isCurrent == true) x.evaluate().isNotEmpty ? await t.tap(x.last) : Navigator.of(top).pop();
        await d.tick(300);
      }
    }

    // Vetë kontrolli duhet ta kapë një ndalim, përndryshe heshtja e tij nuk do të thotë asgjë.
    await d.tap(find.byTooltip('Dil'));
    await d.login('asnje', 'dielli mbi mal');
    await d.entered();
    await d.tick(1500);
    spy.bad.clear();
    await api.call('/audit').then((_) {}, onError: (_) {});
    expect(spy.bad.single, '403 GET /api/audit');
    spy.bad.clear();

    var pages = 0, clicks = 0;
    /// Butonat dhe rreshti i parë i secilës listë të kësaj pamjeje.
    Future<void> press(String where) async {
      Finder here(Type w) => find.descendant(of: find.byType(PageBody), matching: find.byType(w));
      final labels = {for (final e in here(Btn).evaluate()) if ((e.widget as Btn).onTap != null) (e.widget as Btn).label}.where((l) => !RegExp('^($_skip)').hasMatch(l)).toList();
      Future<void> one(String name, Finder Function() find_) async {
        final f = find_();
        if (f.evaluate().isEmpty) return;
        final was = shell.page.value;
        await t.ensureVisible(f.first);
        await d.tick(80);
        if (f.first.hitTestable().evaluate().isEmpty) return;
        await t.tap(f.first);
        clicks++;
        await d.tick(250);
        await look('$where → $name');
        await close();
        if (find.byTooltip('Dil').evaluate().isEmpty) fail('$where → $name: ekrani u zbraz');
        if (shell.page.value != was) {
          await look('$where → $name → ${shell.page.value}');
          await d.go(was);
          await look(where);
        }
      }

      for (final l in labels) {
        await one('«$l»', () => find.descendant(of: find.byType(PageBody), matching: find.widgetWithText(Btn, l)));
      }
      for (var i = 0; i < here(Tbl<J>).evaluate().length; i++) {
        await one('rreshti i listës ${i + 1}', () => i < here(Tbl<J>).evaluate().length ? find.descendant(of: here(Tbl<J>).at(i), matching: find.byWidgetPredicate((w) => w is InkWell && w.onTap != null)) : find.byKey(const ValueKey('asgjë')));
      }
    }

    const only = String.fromEnvironment('VETEM'); // një rol i vetëm, kur kërkohet një gabim
    for (final (user, name) in people.where((p) => only.isEmpty || p.$2.contains(only))) {
      await d.tap(find.byTooltip('Dil'));
      await d.login(user, 'dielli mbi mal');
      await d.entered();
      await look('$name: hyrja');
      for (final p in shell.openPages) {
        await d.go(p.id);
        await look('$name, ${p.label}');
        pages++;
        final tabs = [for (final e in find.descendant(of: find.byType(PageBody), matching: find.byType(Seg)).evaluate()) ...(e.widget as Seg).items.map((x) => x.$2)];
        if (tabs.isEmpty) {
          await press('$name, ${p.label}');
        }
        for (final tab in tabs) {
          final f = find.descendant(of: find.byType(Seg), matching: find.text(tab));
          if (f.evaluate().isEmpty) {
            await d.go('settings');
            await d.go(p.id);
          }
          await t.ensureVisible(f.first);
          await t.tap(f.first);
          await look('$name, ${p.label}, $tab');
          await press('$name, ${p.label}, $tab');
        }
      }
      d.step('$name: ${shell.openPages.map((p) => p.id).join(' ')}');
    }
    debugPrint('✓ ${people.length} përdorues, $pages faqe, $clicks klikime');
    expect(problems, isEmpty, reason: problems.join('\n'));
  }, timeout: const Timeout(Duration(minutes: 25)));
}
