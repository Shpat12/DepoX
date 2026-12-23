// Krijimi i serverit, email-i, dy hapat dhe rivendosja e fjalëkalimit, për secilin rol.
// Serveri duhet të jetë i ri: --dart-define=SETUP=<kodi i instalimit>.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:marketetos/core/session.dart';
import 'package:marketetos/ui.dart' hide fail;
import 'package:material_ui/material_ui.dart';

import 'drive.dart';

/// Shërbim email-i për prova, me fjalëkalimin «sekret».
class Post {
  late ServerSocket s;
  final letters = <(String, String)>[];
  Future<void> open() async {
    s = await ServerSocket.bind('127.0.0.1', 0);
    s.listen((c) {
      void say(String x) => c.write('$x\r\n');
      var to = '', body = <String>[], data = false;
      say('220 prova');
      utf8.decoder.bind(c).transform(const LineSplitter()).listen((l) {
        final u = l.toUpperCase();
        if (data) {
          if (l != '.') return body.add(l);
          data = false;
          final raw = body.join('\n'), cut = raw.indexOf('\n\n');
          final text = raw.substring(cut);
          letters.add((to, raw.substring(0, cut).contains('base64') ? utf8.decode(base64.decode(text.replaceAll(RegExp(r'\s'), ''))) : _plain(text)));
          return say('250 ok');
        }
        if (u.startsWith('EHLO')) return say('250-prova\r\n250 AUTH PLAIN');
        if (u.startsWith('AUTH')) return say(utf8.decode(base64.decode(l.split(' ')[2])).endsWith('sekret') ? '235 ok' : '535 jo');
        if (u.startsWith('RCPT')) to = RegExp('<(.*)>').firstMatch(l)!.group(1)!;
        if (u.startsWith('DATA')) {
          data = true;
          body = [];
          return say('354 fol');
        }
        say(u.startsWith('QUIT') ? '221 mirupafshim' : '250 ok');
      }, onError: (_) {});
    });
  }

  List<String> codes(String to) => [for (final (a, b) in letters) if (a == to) ?RegExp(r': (\d{6})\b').firstMatch(b)?.group(1)];
}

/// Quoted-printable: «=C3=AB» dhe rreshtat e thyer me «=».
String _plain(String s) {
  final out = <int>[], t = s.replaceAll('=\n', '');
  for (var i = 0; i < t.length; i++) {
    final hex = t[i] == '=' && i + 3 <= t.length ? int.tryParse(t.substring(i + 1, i + 3), radix: 16) : null;
    if (hex == null) {
      out.addAll(utf8.encode(t[i]));
    } else {
      out.add(hex);
      i += 2;
    }
  }
  return utf8.decode(out, allowMalformed: true);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('siguria e llogarive për secilin rol', (t) async {
    final d = Drive(t), post = Post();
    await post.open();
    Finder text(String s) => find.text(s);
    Future<void> out() => d.tap(find.byTooltip('Dil'));

    // Një kod i ri nga email-i, jo ai i mëparshmi.
    Future<String> mailed(String to, Future<void> Function() ask) async {
      final n = post.codes(to).length;
      await ask();
      await d.until(() => post.codes(to).length > n, 'Kodi nuk erdhi te $to');
      return post.codes(to).last;
    }

    // Kodi i telefonit vlen një herë: pritet kodi tjetër nëse ky u përdor.
    var used = '';
    Future<String> app(String secret) async {
      await d.until(() => phoneCode(secret) != used, 'Kodi i telefonit', s: 35);
      return used = phoneCode(secret);
    }

    String wrong(String c) => c == '111111' ? '222222' : '111111';

    Future<void> verify(String mail, {String? pass}) async {
      await d.type('Email-i', 'pa-shenje');
      if (pass != null) await d.type('Fjalëkalimi im', pass);
      await d.press('Dërgo kodin');
      await d.said('nuk duket si adresë email-i');
      await d.type('Email-i', mail);
      final c = await mailed(mail, () => d.press('Dërgo kodin'));
      await d.type('Kodi nga email-i', wrong(c));
      await d.press('Verifiko');
      await d.said('Kodi është i gabuar');
      await d.type('Kodi nga email-i', c);
      await d.press('Verifiko');
      await d.said('Email-i u verifikua.');
    }

    Future<void> choose(String from, String to) async {
      await d.wait(text('Zgjidhni fjalëkalimin tuaj'));
      await d.type('Fjalëkalimi aktual', from);
      await d.type('Fjalëkalimi i ri', to);
      await d.type('Përsërite', to);
      await d.press('Ndrysho fjalëkalimin');
    }

    /* ── Serveri i ri: Super Admin-i ── */
    await d.start(server, 'siguria');
    await d.wait(text('Server i ri'));
    Future<void> setup(String code, String p, String again) async {
      await d.type('Kodi i instalimit', code);
      await d.type('Fjalëkalimi', p);
      await d.type('Përsërite', again);
      await d.press('Krijo administratorin');
    }

    await setup('aaaa-bbbb-cccc', 'dielli mbi mal', 'dielli mbi mal');
    await d.said('Kodi i instalimit është i gabuar');
    const code = String.fromEnvironment('SETUP');
    await setup(code, 'dielli mbi mal', 'dielli mbi mak');
    await d.said('Fjalëkalimet nuk përputhen.');
    await setup(code, '12345678', '12345678');
    await d.said('gjendet lehtë');
    await d.shot('50-server-i-ri');
    await setup(code.toUpperCase(), 'dielli mbi mal', 'dielli mbi mal');
    await d.wait(text('Shërbimi i email-it'));
    await d.shot('51-email-sherbimi');
    await d.choose('Shërbimi', 'Tjetër (SMTP)');
    await d.choose('Siguria', 'Pa enkriptim, brenda rrjetit');
    for (final e in {'Serveri SMTP': '127.0.0.1', 'Porta': '${post.s.port}', 'Përdoruesi i shërbimit': 'dergues', 'Fjalëkalimi i shërbimit': 'gabim', 'Adresa dërguese': 'noreply@prova.test'}.entries) {
      await d.type(e.key, e.value);
    }
    await d.press('Lidhe dhe ruaje');
    await d.said('nuk e pranoi përdoruesin');
    await d.type('Fjalëkalimi i shërbimit', 'sekret');
    await d.press('Lidhe dhe ruaje');
    await d.wait(text('Email-i juaj'));
    await verify('admin@prova.test');
    await d.wait(text('Kyçja me dy hapa'));
    expect(d.button('Më vonë'), findsNothing); // i detyrueshëm
    await d.shot('52-telefoni');
    final (adminKey, adminSpare) = await d.phone();
    used = phoneCode(adminKey);
    await d.wait(text('Marketet'));
    d.step('Super Admin-i: kodi i instalimit, shërbimi i email-it, email-i, telefoni, kodet rezervë');

    /* ── Pronari ── */
    await d.press('Market i ri');
    for (final e in {'Emri i marketit': 'Market Siguria', 'Pronari': 'Vlora', 'Telefoni': '+383 44 123 123', 'Përdoruesi i pronarit': 'vlora'}.entries) {
      await d.type(e.key, e.value);
    }
    await d.press('Krijo marketin');
    await d.wait(text('Jepini pronarit'));
    await d.shot('53-jepini-pronarit');
    final temp = t.widget<SelectableText>(find.byWidgetPredicate((w) => w is SelectableText && (w.data ?? '').startsWith('Përdoruesi:'))).data!.split(': ').last;
    expect(temp, matches(RegExp(r'^[a-z0-9]{4}-[a-z0-9]{4}-[a-z0-9]{4}$')));
    await d.press('E ruajta');
    await out();

    // Kyçja e adminit me kod nga email-i; pajisja mbahet mend.
    await d.login('admin', 'dielli mbi mal');
    await d.wait(text('Kodi nga telefoni'));
    final a = await mailed('admin@prova.test', () => d.press('Dërgo kod në email'));
    await d.type('Kodi nga telefoni', a);
    await d.check('Mos e kërko kodin në këtë pajisje për 30 ditë');
    await d.shot('54-hapi-i-dyte');
    await d.press('Kyçu');
    await d.wait(text('Marketet'));
    await out();
    await d.login('admin', 'dielli mbi mal');
    await d.wait(text('Marketet'));
    await out();
    d.step('Super Admin-i: kyçja me kod në email, pastaj pajisja e besuar');

    await d.login('vlora', temp);
    await choose(temp, 'hëna mbi det');
    await d.wait(text('Email-i juaj'));
    await d.shot('55-pronari-email');
    await verify('vlora@prova.test');
    var (key, spare) = await d.phone();
    used = phoneCode(key);
    await d.said('Mirë se erdhe');
    await d.go('settings');
    await d.see(text('Kode rezervë të papërdorura: 10'));
    await d.see(text('Email-i im'));
    await d.shot('56-pronari-siguria');
    d.step('Pronari: fjalëkalimi i përkohshëm, i veti, email-i, telefoni');

    /* ── Punëtorët: secili rol ── */
    const roles = {'Menaxher': 'men', 'Arkëtar': 'ark', 'Depoist': 'dep', 'Financier': 'fin'};
    for (final MapEntry(key: role, value: user) in roles.entries) {
      await d.go('staff');
      await d.press('Punëtor i ri');
      await d.type('Emri dhe mbiemri', role);
      await d.type('Përdoruesi', user);
      await d.type('Fjalëkalimi fillestar', 'fillestar-7');
      await d.check(role);
      if (role == 'Menaxher') await d.check('Kërko edhe kod nga telefoni në kyçje');
      await d.press('Ruaj');
      await d.said('U ruajt.');
      await d.wait(text(role));
    }
    await out();
    final keys = <String, String>{};
    for (final MapEntry(key: role, value: user) in roles.entries) {
      await d.login(user, 'fillestar-7');
      await choose('fillestar-7', 'fjala e $user');
      if (role == 'Menaxher') {
        await d.wait(text('Kyçja me dy hapa'));
        expect(d.button('Më vonë'), findsNothing);
        expect(text('Email-i juaj'), findsNothing);
        await d.shot('57-menaxheri');
        keys[role] = (await d.phone()).$1;
      }
      await d.said('Mirë se erdhe');
      await d.go('settings');
      await d.see(text('Kyçja me dy hapa'));
      expect(text('Email-i im'), findsNothing);
      expect(d.button('Fike'), findsNothing); // te menaxheri është e detyrueshme, te të tjerët e fikur
      await out();
      d.step('$role: ${role == 'Menaxher' ? 'telefoni i detyrueshëm' : 'vetëm fjalëkalimi'}');
    }
    await d.login('men', 'fjala e men');
    await d.type('Kodi nga telefoni', '000000');
    await d.press('Kyçu');
    await d.said('Kodi është i gabuar');
    await d.press('Dërgo kod në email');
    await d.said('nuk ka email të verifikuar');
    used = '';
    // Kodi i lidhjes së telefonit u përdor: pritet i radhës.
    await d.until(() => DateTime.now().second % 30 < 3, 'ora', s: 35);
    await d.type('Kodi nga telefoni', phoneCode(keys['Menaxher']!));
    await d.press('Kyçu');
    await d.said('Mirë se erdhe');
    await out();
    d.step('Menaxheri: kyçja me kodin e telefonit, i gabuari refuzohet');

    /* ── Rivendosja ── */
    Future<void> forgot(String user) async {
      await d.wait(text('Kyçuni'));
      await d.press('Kam harruar fjalëkalimin');
      await d.type('Përdoruesi', user);
      await d.press('Vazhdo');
      await d.wait(text('Vërtetoni që jeni ju.'));
    }

    Future<void> renew(String p) async {
      await d.wait(d.button('Vendos fjalëkalimin'));
      await d.type('Fjalëkalimi i ri', p);
      await d.type('Përsërite', p);
      await d.press('Vendos fjalëkalimin');
    }

    // Punëtori: asnjë kod nuk dërgohet, dhe përgjigjja është e njëjtë si për një llogari që nuk ekziston.
    final before = post.letters.length;
    for (final u in ['ark', 'men', 'askush']) {
      await forgot(u);
      await d.press('Dërgo kodin');
      await d.said('Nëse llogaria ka email të verifikuar');
      await d.type('Kodi nga email-i', '123456');
      await d.press('Vazhdo');
      await d.said('Kodi është i gabuar');
      await d.press('Kthehu te kyçja');
    }
    expect(post.letters.length, before);
    d.step('Punëtorët dhe llogaritë që nuk ekzistojnë: asnjë kod');

    await forgot('vlora');
    var c = await mailed('vlora@prova.test', () => d.press('Dërgo kodin'));
    await d.type('Kodi nga email-i', wrong(c));
    await d.press('Vazhdo');
    await d.said('Kodi është i gabuar');
    await d.type('Kodi nga email-i', c);
    await d.press('Vazhdo');
    await d.said('Mënyra e parë u pranua');
    expect(t.widget<Sel>(find.byWidgetPredicate((w) => w is Sel && w.label == 'Mënyra')).items.map((x) => x.$1), ['app', 'spare']); // email-i nuk vlen dy herë
    await d.shot('58-menyra-tjeter');
    await d.type('Kodi nga aplikacioni', await app(key));
    await d.press('Vazhdo');
    await d.wait(d.button('Vendos fjalëkalimin'));
    await d.shot('59-fjalekalimi-i-ri');
    await d.type('Fjalëkalimi i ri', 'vera në fshat');
    await d.type('Përsërite', 'vera në fshar');
    await d.press('Vendos fjalëkalimin');
    await d.said('Fjalëkalimet nuk përputhen.');
    await renew('vera në fshat');
    await d.said('Mirë se erdhe');
    expect(session.me.b('twoStep'), isTrue);
    await out();
    d.step('Pronari: email + aplikacion, hyn me fjalëkalim të ri');

    await forgot('vlora');
    await d.choose('Mënyra', 'Kod rezervë');
    await d.type('Kodi rezervë', spare[0].toLowerCase());
    await d.press('Vazhdo');
    await d.said('Mënyra e parë u pranua');
    c = await mailed('vlora@prova.test', () => d.press('Dërgo kodin'));
    await d.type('Kodi nga email-i', c);
    await d.press('Vazhdo');
    await renew('dimri në qytet');
    await d.said('Mirë se erdhe');
    d.step('Pronari pa telefon: kod rezervë + email');

    // Telefoni i ri me kod nga email-i, pastaj kode të reja, pastaj email-i i ri.
    await d.go('settings');
    await d.press('Ndërro telefonin');
    await d.type('Fjalëkalimi im', 'dimri në qytet');
    c = await mailed('vlora@prova.test', () => d.press('Dërgo kod në email'));
    await d.type('Kodi', c);
    (key, spare) = await d.phone();
    used = phoneCode(key);
    await d.press('Kode të reja rezervë');
    await d.type('Fjalëkalimi im', 'dimri në qytet');
    await d.type('Kodi', spare[0]);
    await d.press('Krijo kodet');
    final old = spare;
    spare = await d.codes();
    await d.press('Ndërro email-in');
    await d.type('Kodi', spare[0]);
    await verify('vlora.e.re@prova.test', pass: 'dimri në qytet');
    await d.wait(find.textContaining('vlora.e.re@prova.test, i verifikuar'));
    await d.until(() => post.letters.any((l) => l.$1 == 'vlora@prova.test' && l.$2.contains('adresë tjetër')), 'Njoftimi te adresa e vjetër');
    await out();
    await d.login('vlora', 'dimri në qytet');
    await d.type('Kodi nga telefoni', old[3]);
    await d.press('Kyçu');
    await d.said('Kodi është i gabuar');
    await d.type('Kodi nga telefoni', spare[1]);
    await d.press('Kyçu');
    await d.said('Mirë se erdhe');
    d.step('Pronari: telefon i ri, kode të reja, email i ri; të vjetrat nuk vlejnë');

    /* ── Pronari ia rivendos fjalëkalimin arkëtarit dhe e bën opsional kodin e menaxherit ── */
    await d.go('staff');
    await d.tap(text('ark'));
    await d.type('Fjalëkalim i ri', 'perkohsisht-3');
    await d.press('Ruaj');
    await d.said('U ruajt.');
    await out();
    await d.login('ark', 'perkohsisht-3');
    await choose('perkohsisht-3', 'fjala e re');
    await d.said('Mirë se erdhe');
    await out();
    d.step('Arkëtari: fjalëkalimin ia rivendos pronari');

    /* ── Super Admin-i ── */
    await d.login('admin', 'dielli mbi mal');
    await d.tap(text('Market Siguria'));
    await d.said('+383 44 123 123');
    await d.press('Fjalëkalim i ri për pronarin');
    await d.check('E ka humbur edhe telefonin: fike kyçjen me dy hapa');
    await d.shot('60-admini-rivendos');
    await d.type('Fjalëkalimi i përkohshëm (së paku 8 shenja)', 'perkohsisht-5');
    await d.press('Vendos');
    await d.press('E ruajta');
    await d.shut();
    await d.tap(find.byTooltip('Siguria'));
    await d.said('Email-et dërgohen nga noreply@prova.test');
    expect(d.button('Fike'), findsNothing);
    await d.shot('61-admini-siguria');
    await d.shut();
    await out();
    await d.login('vlora', 'perkohsisht-5');
    await choose('perkohsisht-5', 'ylli mbi lum');
    await d.wait(text('Kyçja me dy hapa'));
    await d.press('Më vonë');
    await d.said('Llogaria juaj mbrohet vetëm me fjalëkalim');
    await d.shot('62-pronari-pa-telefon');
    await d.press('Mbroje tani');
    await d.phone(pass: 'ylli mbi lum');
    await d.wait(find.textContaining('mbrohet vetëm me fjalëkalim'), gone: true);
    await d.until(() => post.letters.any((l) => l.$1 == 'vlora.e.re@prova.test' && l.$2.contains('mori fjalëkalim të përkohshëm')), 'Njoftimi i pronarit');
    await out();
    d.step('Super Admin-i ia kthen llogarinë pronarit që humbi gjithçka');

    // Admini vetë: kod rezervë + aplikacion, pa email.
    await forgot('admin');
    await d.choose('Mënyra', 'Kod rezervë');
    await d.type('Kodi rezervë', adminSpare[0]);
    await d.press('Vazhdo');
    await d.wait(text('Mënyra'));
    await d.choose('Mënyra', 'Aplikacioni i kodeve');
    used = '';
    await d.type('Kodi nga aplikacioni', await app(adminKey));
    await d.press('Vazhdo');
    await renew('mali mbi diell');
    await d.wait(text('Marketet'));
    await out();
    await d.login('admin', 'mali mbi diell');
    await d.wait(text('Kodi nga telefoni')); // besimi i pajisjes ra bashkë me fjalëkalimin e vjetër
    d.step('Super Admin-i: kod rezervë + aplikacion');
    for (final p in ['dielli mbi mal', 'dimri në qytet', adminKey]) {
      expect(jsonEncode([for (final r in local.db.select('select v from kv')) r['v']]), isNot(contains(p)));
    }
    await post.s.close();
  }, timeout: const Timeout(Duration(minutes: 10)));
}
