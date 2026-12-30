import 'dart:io';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'core/api.dart';
import 'core/fiscal.dart';
import 'core/json.dart';
import 'core/lan.dart';
import 'core/local.dart';
import 'core/offline.dart';
import 'core/print.dart';
import 'core/read.dart';
import 'core/session.dart';
import 'core/spare.dart';
import 'core/update.dart';
import 'files.dart';
import 'lock.dart';
import 'pages/secure.dart';
import 'pages/settings.dart';
import 'shell.dart';
import 'theme.dart';
import 'ui.dart';

late final PrintService printer;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!await onlyOne()) return runApp(const _AlreadyOpen());
  await boot();
  runApp(const MarketetOS());
}

// ignore: unused_element — mbahet, që kyçi të mos lirohet derisa programi është i hapur
RandomAccessFile? _lockFile;

/// Në kompjuter programi hapet një herë: dy të hapur do të jepnin të njëjtët numra kuponash. [path] e japin provat.
/// Sistemi e liron vetë kyçin edhe kur programi mbyllet me forcë.
Future<bool> onlyOne([String? path]) async {
  if (path == null && !(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) return true;
  final RandomAccessFile f;
  try {
    f = File(path ?? '${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}marketetos.hapur').openSync(mode: FileMode.append);
  } on FileSystemException {
    return true; // pa skedarin e kyçit programi nuk ndalet
  }
  // Pas një përditësimi i vjetri duhet pak kohë për t'u mbyllur.
  for (var i = 0; i < 12; i++) {
    try {
      f.lockSync(FileLock.exclusive);
      _lockFile = f;
      return true;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }
  f.closeSync();
  return false;
}

class _AlreadyOpen extends StatelessWidget {
  const _AlreadyOpen();
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false, theme: appTheme(Brightness.light),
        home: Scaffold(body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Logo(color: Color(0xff0d4f40)), const SizedBox(height: 18), const Text('MarketetOS është tashmë i hapur në këtë kompjuter.', textAlign: TextAlign.center, style: TextStyle(fontSize: 18)),
          const SizedBox(height: 6), const Text('Gjejeni te shiriti poshtë.', textAlign: TextAlign.center), const SizedBox(height: 18), Btn('Mbylle këtë dritare', () => exit(0), kind: K.primary),
        ])))),
      );
}

/// Hap databazën dhe shërbimet; testet japin rrugën e vet të skedarit.
Future<void> boot([String? dbPath]) async {
  local = await Local.open(dbPath);
  api = Api(local);
  offline = Offline(local, api);
  lan = Lan(local, api, offline);
  photoReader = PhotoReader(local, api, lan);
  updater = Updater(local, api)..clean().ignore();
  printer = PrintService(local);
  fiscal = Fiscal(local);
  spare = Spare(local, offline);
  session = Session();
  session.onSignedOut = lock.clear;
  lock.start();
  clearDocs().ignore();
  themeMode.value = switch (local.get('theme')) { 'light' => ThemeMode.light, 'dark' => ThemeMode.dark, _ => ThemeMode.system };
}

class MarketetOS extends StatefulWidget {
  const MarketetOS({super.key});
  @override
  State<MarketetOS> createState() => _MarketetOSState();
}

class _MarketetOSState extends State<MarketetOS> {
  final nav = GlobalKey<NavigatorState>();
  late Stage last = session.stage;
  @override
  void initState() {
    super.initState();
    session.addListener(_stage);
    session.start();
  }

  @override
  void dispose() {
    session.removeListener(_stage);
    super.dispose();
  }

  // Kur mbyllet sesioni, mbyllen edhe dritaret e hapura.
  void _stage() {
    if (session.stage != last && last == Stage.ready) {
      void close() => nav.currentState?.popUntil((r) => r.isFirst);
      close();
      // Një prekje në të njëjtin çast e hap dritaren pasi u mbyllën të tjerat: ajo nuk duhet të mbetet mbi faqen e kyçjes.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (session.stage != Stage.ready) close();
      });
    }
    if (session.stage != last) clearToasts();
    last = session.stage;
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: themeMode,
        builder: (_, mode, _) => MaterialApp(
          title: 'MarketetOS', debugShowCheckedModeBanner: false, navigatorKey: nav,
          theme: appTheme(Brightness.light), darkTheme: appTheme(Brightness.dark), themeMode: mode,
          locale: const Locale('sq'), supportedLocales: const [Locale('sq')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
          // Shkronjat e telefonit ndiqen deri në 160%: mbi këtë, në një telefon të vogël butonat dalin jashtë ekranit.
          builder: (_, child) => MediaQuery.withClampedTextScaling(maxScaleFactor: 1.6, child: Toasts(child: LockGate(child: child!))),
          home: ListenableBuilder(
            listenable: session,
            builder: (_, _) => switch (session.stage) {
              Stage.opening => const Scaffold(body: Center(child: CircularProgressIndicator())),
              Stage.server => const ServerPage(),
              Stage.setup => const SetupPage(),
              Stage.login => const LoginPage(),
              Stage.ready => session.me.b('mustChangePassword') ? const Scaffold(body: SafeArea(child: _First())) : session.securing || session.me.b('twoStepDue') ? SecurePage(key: ValueKey('s${session.uid}')) : Shell(key: ValueKey(session.uid)),
            },
          ),
        ),
      );
}

class _First extends StatelessWidget {
  const _First();
  @override
  Widget build(BuildContext context) => Center(child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: const PasswordPanel(first: true))));
}

class Logo extends StatelessWidget {
  const Logo({super.key, this.size = 26, this.color = Colors.white});
  final double size;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [Icon(LucideIcons.shoppingBasket, color: Pal.tag, size: size), const SizedBox(width: 12), Text('MarketetOS', style: TextStyle(color: color, fontSize: size * .7, fontWeight: FontWeight.w700))]);
}

class Gate extends StatelessWidget {
  const Gate(this.child, {super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final form = Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 380), child: child)));
    Widget tag(String a, String b) => Container(
        width: 176, margin: const EdgeInsets.only(right: 12, bottom: 12), clipBehavior: Clip.antiAlias, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Padding(padding: const EdgeInsets.all(11), child: Text(a, style: const TextStyle(color: Pal.tagInk))), Container(color: Pal.tag, padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5), child: Text(b, style: const TextStyle(color: Pal.tagInk, fontWeight: FontWeight.w700, fontSize: 20)))]));
    return Scaffold(
      body: context.phone
          ? SafeArea(child: Column(children: [Container(width: double.infinity, color: const Color(0xff0d4f40), padding: const EdgeInsets.all(20), child: const Logo()), Expanded(child: form)]))
          : Row(children: [
              Expanded(
                  child: Container(
                      color: const Color(0xff0d4f40), padding: const EdgeInsets.all(48),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Logo(), const Spacer(),
                        const Text('Marketi juaj, i gjithi në një vend.', style: TextStyle(color: Colors.white, fontSize: 40, height: 1.1, fontWeight: FontWeight.w700, letterSpacing: -1)),
                        const Spacer(), ExcludeSemantics(child: Wrap(children: [tag('Bukë e bardhë', '0,60 €'), tag('Qumësht 1L', '1,19 €'), tag('Domate, kg', '1,49 €')])),
                      ]))),
              Expanded(child: form),
            ]),
    );
  }
}

class ServerPage extends StatefulWidget {
  const ServerPage({super.key});
  @override
  State<ServerPage> createState() => _ServerPageState();
}

class _ServerPageState extends State<ServerPage> {
  final address = TextEditingController();
  Future<void> connect() async {
    try {
      await session.connect(address.text);
    } on NeedsTrust catch (t) {
      if (!mounted) return;
      final code = t.fingerprint.toUpperCase().replaceAllMapped(RegExp('.{4}'), (m) => '${m[0]} ').trim();
      await ask(context, 'Server në rrjetin tuaj', submit: 'Po, është serveri im',
          text: 'Ky server përdor certifikatë të vetën. Pranojeni vetëm nëse është serveri i marketit tuaj.\n\nKodi i tij duhet të jetë i njëjtë me atë që shfaqet në server:\n\n$code', onOk: (_) => session.connect(address.text, trust: t.pem));
    }
  }

  @override
  Widget build(BuildContext context) => Gate(Gap([
        Text('Lidhu me serverin', style: Theme.of(context).textTheme.headlineSmall),
        const Muted('Shkruhet herën e parë dhe kur serveri ndërron adresë. Adresën jua jep administratori i MarketetOS.', small: false),
        FormBox(cancel: false, submit: 'Vazhdo', onSave: connect, children: [Txt('Adresa e serverit', address, required: true, auto: true, plain: true, keyboard: TextInputType.url, placeholder: 'market.shembull.com', hint: Platform.isAndroid || Platform.isIOS ? 'Ose adresa në rrjetin lokal, p.sh. 192.168.1.10' : 'Ose p.sh. 192.168.1.10, ose localhost në vetë serverin')]),
      ]));
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final u = TextEditingController(), p = TextEditingController(), code = TextEditingController();
  bool second = false, trust = false, forgot = false;
  String? ticket;
  @override
  void initState() {
    super.initState();
    session.look().ignore();
  }

  Future<void> mail() async {
    ticket = J.of(await api.call('/auth/login/email', body: {'username': u.text.trim(), 'password': p.text})).s('ticket');
    toast('Kodi u dërgua në email-in tuaj.');
  }

  Future<void> enter() async {
    try {
      await session.login(u.text.trim(), p.text, code: second ? code.text.trim() : null, ticket: ticket, trust: trust);
    } on ApiError catch (e) {
      if (e.code != 'code_required') rethrow;
      if (mounted) setState(() => second = true);
    }
  }

  @override
  Widget build(BuildContext context) => Gate(forgot ? ForgotForm(u.text.trim(), () => setState(() => forgot = false)) : Gap([
        Text('Kyçuni', style: Theme.of(context).textTheme.headlineSmall),
        FormBox(cancel: false, submit: 'Kyçu', onSave: enter, children: [Txt('Përdoruesi', u, required: true, auto: true, plain: true, onChanged: (_) {
                if (second) setState(() => second = false);
              }), Txt('Fjalëkalimi', p, required: true, secret: true), if (second) Txt('Kodi nga telefoni', code, required: true, auto: true, plain: true, hint: 'Kodi 6-shifror i aplikacionit të kodeve, një kod rezervë, ose kodi nga email-i'), if (second) SendCode('Dërgo kod në email', mail), if (second) Check('Mos e kërko kodin në këtë pajisje për 30 ditë', trust, (v) => setState(() => trust = v))]),
        if (lock.people.isNotEmpty) Btn('Hyr me PIN (${lock.people.map((x) => x.$2).join(', ')})', lock.now, icon: LucideIcons.lock),
        Btn('Kam harruar fjalëkalimin', () => setState(() => forgot = true), kind: K.ghost),
        Row(children: [Expanded(child: Muted('Serveri: ${Uri.parse(api.base).host}')), Btn('Ndërro', session.changeServer, kind: K.ghost, small: true)]),
      ]));
}
