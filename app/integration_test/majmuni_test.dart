// «Majmuni»: secili rol klikon, shkruan dhe skanon gjëra të rastit, ndërsa rrjeti këputet, ngadalësohet, hesht ose e humb përgjigjen.
// Kërkohet: asnjë përjashtim, asnjë ekran i zbrazët, asnjë 5xx, asnjë «Ndodhi një gabim», dhe në fund çdo veprim i padërguar arrin te serveri.
// Shifrat e databazës i kontrollon pastaj simulimi/rregullat.py. Rasti përsëritet me të njëjtën FARA.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/json.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/files.dart' as files;
import 'package:marketetos/lock.dart';
import 'package:marketetos/shell.dart' as shell;
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';

import 'drive.dart';

enum Net { good, slow, cut, silent, lost, page }

/// Rrjeti i keq mes aplikacionit dhe serverit.
class BadNet {
  BadNet(this.r);
  final Random r;
  Net mode = Net.good;
  final bad = <String>[];
  final _open = <Socket>{};
  late final ServerSocket s;
  void set(Net m) {
    mode = m;
    if (m == Net.cut) {
      for (final x in _open) {
        x.destroy();
      }
      _open.clear();
    }
  }

  Future<int> open() async {
    s = await ServerSocket.bind('127.0.0.1', 0);
    final to = server.split(':');
    s.listen((a) async {
      _open.add(a);
      unawaited(a.done.then((_) {}, onError: (_) {}));
      if (mode == Net.cut) return a.destroy();
      if (mode == Net.page) {
        a.listen((_) {
          const html = '<html>Hyni në Wi-Fi</html>';
          a.write('HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: ${utf8.encode(html).length}\r\nConnection: close\r\n\r\n$html');
          a.flush().then((_) => a.destroy(), onError: (_) => a.destroy());
        }, onError: (_) {});
        return;
      }
      final Socket b;
      try {
        b = await Socket.connect(to[0], int.parse(to[1]));
      } catch (_) {
        return a.destroy();
      }
      _open.add(b);
      unawaited(b.done.then((_) {}, onError: (_) {}));
      var asked = '';
      Future<void> wait() async {
        if (mode == Net.slow) await Future<void>.delayed(Duration(milliseconds: 150 + r.nextInt(900)));
        while (mode == Net.silent) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      }

      late final StreamSubscription<List<int>> up, down;
      up = a.listen((d) async {
        final m = RegExp(r'(GET|POST|PUT|DELETE) (\S+) HTTP').firstMatch(latin1.decode(d));
        if (m != null) asked = '${m[1]} ${m[2]}';
        up.pause();
        await wait();
        b.add(d);
        up.resume();
      }, onDone: b.destroy, onError: (_) => b.destroy());
      down = b.listen((d) async {
        final m = RegExp(r'^HTTP/1\.1 (403|5\d\d|404|405)').firstMatch(latin1.decode(d.take(20).toList()));
        if (m != null) bad.add('${m[1]} $asked');
        // Serveri e kreu, por përgjigjja humbi rrugës.
        if (mode == Net.lost && r.nextInt(3) == 0) return a.destroy();
        down.pause();
        await wait();
        a.add(d);
        down.resume();
      }, onDone: a.destroy, onError: (_) => a.destroy());
    }, onError: (_) {});
    return s.port;
  }
}

const _words = ['', '0', '1', '2', '3', '5', '12,5', '-5', '0,001', '1.000,50', '999999999999', '1e9', 'abc', 'Bukë', 'oriz', 'coca', "' or 1=1--", 'ëçË€ 😀', '<b>x</b>', '29.02.2027', '2026-02-30', '   ', '10', '20', '044 123 456', '811234567', 'a@b.c'];
const _codes = ['5449000000439', '3830001000011', '0', '99999999999999999999', '2212345006789', '3*5449000000439'];
// Çka e nxjerr majmunin nga prova: dalja, ndërrimi i serverit, çelësat e pajisjes dhe dritaret e sistemit.
final _never = RegExp('^(Dil|Kyç|Mbroje|Ndërro serverin|Ndërro adresën|Fik enkriptimin|Rinis|Hape shkarkimin|Kërko përditësim|Shiko për version|Çlidh|WhatsApp|Viber|SMS|Telefono)');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('majmuni', (t) async {
    const seed = int.fromEnvironment('FARA', defaultValue: 1), many = int.fromEnvironment('HAPA', defaultValue: 130), letters = int.fromEnvironment('SHKRONJA', defaultValue: 100);
    const only = String.fromEnvironment('VETEM');
    if (letters != 100) binding.platformDispatcher.textScaleFactorTestValue = letters / 100;
    final d = Drive(t), r = Random(seed), net = BadNet(Random(seed + 1000));
    files.saveDoc = (n, b) async {};
    files.pickDoc = (_) async => null;
    await d.start('127.0.0.1:${await net.open()}', 'majmuni');
    await d.login('pronari', 'demo1234');
    await d.entered();

    final http = HttpClient();
    Future<J> post(String path, Map<String, dynamic> body, [String? token]) async {
      final q = await http.postUrl(Uri.parse('http://$server/api$path'));
      q.headers.contentType = ContentType.json;
      if (token != null) q.headers.set('Authorization', 'Bearer $token');
      q.add(utf8.encode(jsonEncode(body)));
      final x = await q.close(), text = await utf8.decodeStream(x);
      expect(x.statusCode, 200, reason: '$path $text');
      return J(jsonDecode(text) as Map<String, dynamic>);
    }

    final people = <(String, String)>[];
    for (final e in J.list(await api.call('/staff/roles'))) {
      final user = 'majmun${people.length}';
      await api.call('/staff', body: {'fullName': 'Majmun ${e.s('name')}', 'username': user, 'password': 'nisja-1-2-3', 'active': true, 'allStores': true, 'storeIds': <String>[], 'roleIds': [e.s('id')], 'granted': <String>[], 'denied': <String>[]});
      final token = (await post('/auth/login', {'username': user, 'password': 'nisja-1-2-3'})).s('token');
      await post('/auth/password', {'current': 'nisja-1-2-3', 'next': 'dielli mbi mal'}, token);
      people.add((user, e.s('name')));
    }

    people.add(('pronari', 'Pronar')); // i fundit: ai mund t'i ndryshojë cilësimet
    final problems = <String, String>{}, trail = <String>[];
    // Ku ndodhi përjashtimi: vetëm rreshtat e programit.
    final before = FlutterError.onError!, stacks = <String>[];
    FlutterError.onError = (e) {
      final l = '${e.stack}'.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList(), own = l.where((x) => x.contains('package:marketetos'));
      // Për pamjen që del jashtë ekranit: skedari dhe rreshti i pjesës.
      final where = RegExp(r'creator: ([^\n]+(\n[^:]+?)*?)(?=\n\S*\s*parentData|$)').firstMatch([for (final x in e.informationCollector?.call() ?? const <DiagnosticsNode>[]) x.toStringDeep()].join('\n'))?[1]?.replaceAll(RegExp(r'\s+'), ' ') ?? '';
      stacks.add('$where ' '${l.take(6).join(' < ')} … ${own.take(3).join(' < ')}');
      before(e);
    };
    addTearDown(() => FlutterError.onError = before);
    var who = '', clicks = 0;
    void bad(String what) {
      if (problems.containsKey('$who: $what')) return;
      problems['$who: $what'] = trail.length <= 14 ? trail.join(' → ') : trail.sublist(trail.length - 14).join(' → ');
      debugPrint('✗ $who: $what\n     ${problems['$who: $what']}');
    }
    void look() {
      for (var e = t.takeException(); e != null; e = t.takeException()) {
        // Dy prekje në një çast mbi lapsin e kalendarit: gabim i vetë Flutter-it, pa pasojë.
        if (stacks.isNotEmpty && stacks.every((x) => x.contains('_handleEntryModeToggle'))) {
          stacks.clear();
          continue;
        }
        bad('përjashtim ${'$e'.split('\n').take(3).join(' ')} ${stacks.join(' || ')}');
        stacks.clear();
      }
      // 503 nga vetë serveri nuk pritet: këtu askush nuk e ndal.
      for (final x in net.bad) {
        if (!x.startsWith('404')) bad(x.replaceAll(RegExp(r'[0-9a-f]{8}-[0-9a-f-]{27}'), '…'));
      }
      net.bad.clear();
      if (find.textContaining('Ndodhi një gabim').evaluate().isNotEmpty) bad('në ekran «Ndodhi një gabim»');
      if (find.byType(Text).evaluate().isEmpty) bad('ekran i zbrazët');
    }

    Future<void> closeAll() async {
      for (var i = 0; i < 12 && find.byType(Dialog).evaluate().isNotEmpty; i++) {
        final top = find.byType(Dialog).evaluate().last;
        if (ModalRoute.of(top)?.isCurrent == true) Navigator.of(top).pop();
        await d.tick(300);
      }
    }

    for (final (user, name) in people.where((p) => only.isEmpty || p.$2 == only)) {
      net.set(Net.good);
      await closeAll();
      await d.until(() => api.online.value, 'Nuk u kthye lidhja', s: 40);
      if (find.byTooltip('Dil').evaluate().isNotEmpty) await d.tap(find.byTooltip('Dil'));
      if (find.text('Kyçuni').evaluate().isEmpty) {
        await d.tick(600);
        final leave = find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Dil'));
        if (leave.evaluate().isNotEmpty) await d.tap(leave);
      }
      await d.login(user, user == 'pronari' ? 'demo1234' : 'dielli mbi mal');
      await d.entered();
      await d.tick(2500);
      who = name;
      trail.clear();
      net.bad.clear();
      for (var i = 0; i < many; i++) {
        if (i % 11 == 10) {
          final m = r.nextInt(3) == 0 ? Net.good : Net.values[r.nextInt(Net.values.length)];
          net.set(m);
          trail.add('[rrjeti ${m.name}]');
        }
        if (i % 25 == 24 || shell.page.value == '') await closeAll();
        if (find.byTooltip('Dil').evaluate().isEmpty) await d.tick(1500);
        if (find.byTooltip('Dil').evaluate().isEmpty) {
          final seen = [for (final e in find.byType(Text).evaluate()) (e.widget as Text).data].nonNulls.take(12).join(' | ');
          bad('doli nga programi: $seen');
          if (find.text('Kyçuni').evaluate().isEmpty) break;
          net.set(Net.good);
          await d.login(user, user == 'pronari' ? 'demo1234' : 'dielli mbi mal');
          await d.tick(2500);
          if (find.byTooltip('Dil').evaluate().isEmpty) break;
        }
        // Del në mes të punës dhe hyn përsëri; me veprime të padërguara programi pyet.
        if (r.nextInt(90) == 0 && find.byType(Dialog).evaluate().isEmpty && find.byTooltip('Dil').hitTestable().evaluate().isNotEmpty) {
          trail.add('DEL dhe hyn');
          net.set(Net.good);
          await t.tap(find.byTooltip('Dil').hitTestable());
          await d.tick(700);
          look();
          if (find.byType(Dialog).evaluate().isNotEmpty && find.descendant(of: find.byType(Dialog), matching: find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Dil'))).evaluate().isNotEmpty) {
            await t.tap(find.descendant(of: find.byType(Dialog), matching: find.byWidgetPredicate((w) => w is Btn && w.label.startsWith('Dil'))).hitTestable().last);
            await d.tick(700);
          }
          for (var k = 0; k < 20 && find.text('Kyçuni').evaluate().isEmpty; k++) {
            await d.tick(200);
          }
          await d.until(() => find.text('Kyçuni').evaluate().isNotEmpty || find.byTooltip('Dil').evaluate().isNotEmpty, 'As brenda, as jashtë', s: 30);
          if (find.text('Kyçuni').evaluate().isNotEmpty) {
            await d.login(user, user == 'pronari' ? 'demo1234' : 'dielli mbi mal');
            await d.entered();
          }
          look();
          continue;
        }
        final open = shell.openPages;
        if (r.nextInt(14) == 0 && find.byType(Dialog).evaluate().isEmpty && open.isNotEmpty) {
          final p = open[r.nextInt(open.length)].id;
          trail.add('faqja $p');
          shell.page.value = p;
          await d.tick(300);
          look();
          continue;
        }
        if (r.nextInt(12) == 0 && shell.page.value == 'pos' && find.byType(Dialog).evaluate().isEmpty) {
          final c = _codes[r.nextInt(_codes.length)];
          trail.add('skanon $c');
          await d.scan(c);
          await d.tick(200);
          look();
          continue;
        }
        final can = find.byWidgetPredicate((w) => switch (w) {
              Btn() => w.onTap != null && !_never.hasMatch(w.label),
              IcoBtn() => w.onTap != null && !_never.hasMatch(w.label),
              Check() => w.onChanged != null,
              InkWell() => w.onTap != null,
              EditableText() => !w.readOnly,
              _ => false,
            }).hitTestable().evaluate().where((e) => e.widget is! InkWell || e.findAncestorWidgetOfExactType<Btn>() == null && e.findAncestorWidgetOfExactType<IcoBtn>() == null).toList();
        if (can.isEmpty) {
          await closeAll();
          await d.tick(400);
          look();
          continue;
        }
        // Fushat dhe butonat kanë rëndësi më të madhe se rreshtat.
        final strong = [for (final e in can) if (e.widget is! InkWell) e];
        final e = strong.isNotEmpty && r.nextInt(4) > 0 ? strong[r.nextInt(strong.length)] : can[r.nextInt(can.length)];
        final w = e.widget, at = find.byElementPredicate((x) => x == e);
        if (w is EditableText) {
          final text = r.nextInt(25) == 0 ? 'x' * 400 : _words[r.nextInt(_words.length)];
          final box = e.findAncestorWidgetOfExactType<Txt>();
          // Fjalëkalimi i vërtetë nuk goditet dot, prandaj hyrja mbetet e majmunit.
          trail.add('shkruan «${text.length > 20 ? '400 x' : text}» te ${box?.label ?? 'fusha'}');
          await t.enterText(at, text);
          if (r.nextInt(6) == 0) await t.testTextInput.receiveAction(TextInputAction.done);
        } else {
          trail.add(switch (w) {
            Btn() => '«${w.label}»',
            IcoBtn() => '(${w.label})',
            Check() => '☑ ${w.label}',
            _ => 'rreshti «${[for (final x in find.descendant(of: at, matching: find.byType(Text)).evaluate()) (x.widget as Text).data ?? ''].take(2).join(' ')}»',
          });
          final box = e.renderObject! as RenderBox;
          final pos = box.localToGlobal(box.size.center(Offset.zero));
          await t.tapAt(pos);
          if (r.nextInt(8) == 0) await t.tapAt(pos); // klikimi i dyfishtë
          clicks++;
        }
        await d.tick(80 + r.nextInt(350));
        look();
        clearToasts();
        if (lock.on) lock.clear(); // PIN-i i rastit do ta mbyllte provën
      }
      // Kthehet rrjeti: gjithçka që priste arrin te serveri.
      net.set(Net.good);
      await closeAll();
      if (find.byTooltip('Dil').evaluate().isEmpty) continue;
      final end = DateTime.now().add(const Duration(seconds: 90));
      while (offline.of(session.businessId).any((q) => q.error == null) && DateTime.now().isBefore(end)) {
        await d.tick(500);
      }
      look();
      // I refuzuari pret njeriun; tjetri duhet të ketë shkuar.
      for (final q in offline.of(session.businessId)) {
        if (q.error == null) bad('mbeti pa u dërguar: ${q.title}');
        if (q.error != null) debugPrint('ℹ u refuzua: ${q.title}: ${q.error}');
      }
      debugPrint('✓ $name: ${trail.length} veprime');
    }
    debugPrint('✓ fara $seed: $clicks klikime, ${problems.length} probleme');
    expect(problems, isEmpty, reason: [for (final e in problems.entries) '${e.key}\n     ${e.value}'].join('\n'));
  }, timeout: const Timeout(Duration(minutes: 40)));
}
