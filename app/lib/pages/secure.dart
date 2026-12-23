import 'dart:convert';

import 'package:barcode/barcode.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/json.dart';
import '../core/session.dart';
import '../files.dart';
import '../main.dart' show Gate;
import '../ui.dart';

/// Fjalëkalimi dhe, me dy hapat e ndezur, kodi i dytë: i kërkon çdo ndryshim i sigurisë.
class Proof {
  final pass = ctl(), code = ctl();
  String? ticket;

  Map<String, dynamic> body([Map<String, dynamic> more = const {}]) => {'password': session.fresh ?? pass.text, 'code': orNull(code), 'ticket': ticket, ...more};

  Future<void> mail() async {
    ticket = J.of(await api.call('/auth/code', method: 'POST')).s('ticket');
    toast('Kodi u dërgua te ${session.me.s('email')}.');
  }

  List<Widget> fields() => [
        if (session.fresh == null) Txt('Fjalëkalimi im', pass, required: true, secret: true),
        if (session.me.b('twoStep')) ...[
          Txt('Kodi', code, required: true, plain: true, hint: 'Nga aplikacioni i kodeve, një kod rezervë${session.me.has('email') ? ', ose kodi që ju dërgojmë me email' : ''}'),
          if (session.me.has('email') && session.me.b('mailReady')) SendCode('Dërgo kod në email', mail),
        ],
      ];
}

/// Buton që dërgon një kod dhe tregon kur mund të dërgohet përsëri.
class SendCode extends StatefulWidget {
  const SendCode(this.label, this.send, {super.key});
  final String label;
  final Future<void> Function() send;
  @override
  State<SendCode> createState() => _SendCodeState();
}

class _SendCodeState extends State<SendCode> with Busy {
  bool sent = false;
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: Btn(sent ? 'Dërgoje përsëri' : widget.label, () => run(() async {
              await widget.send();
              if (mounted) setState(() => sent = true);
            }), icon: LucideIcons.mail, small: true, busy: busy),
      );
}

class SpareCodes extends StatelessWidget {
  const SpareCodes(this.codes, this.done, {super.key});
  final List<String> codes;
  final void Function() done;
  @override
  Widget build(BuildContext context) => Gap([
        const Text('Këto janë kodet rezervë. Secili vlen një herë: në kyçje në vend të telefonit, dhe kur e harroni fjalëkalimin. Ruajini jashtë këtij kompjuteri, p.sh. të printuara. Nuk shfaqen më.'),
        SelectableText(codes.join('\n'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, height: 1.5)),
        Wrap(spacing: 9, runSpacing: 9, children: [
          Btn('Kopjo', () async {
            await Clipboard.setData(ClipboardData(text: codes.join('\n')));
            toast('Kodet u kopjuan.');
          }, icon: LucideIcons.copy),
          Btn('Ruaj në skedar', () => saveDoc('marketetos-kodet-rezerve.txt', utf8.encode('MarketetOS, kodet rezervë për «${session.me.s('username')}»\r\nSecili vlen një herë.\r\n\r\n${codes.join('\r\n')}\r\n')).catchError(fail), icon: LucideIcons.download),
          Btn('I ruajta kodet', done, kind: K.primary),
        ]),
      ]);
}

/// Lidhja e telefonit: QR-ja, kodi i parë, pastaj kodet rezervë. Me dy hapat e ndezur, e zëvendëson telefonin e vjetër.
class PhoneSteps extends StatefulWidget {
  const PhoneSteps({super.key, required this.done, this.begun, this.extra});
  final void Function() done;
  final void Function()? begun;
  final Widget? extra;
  @override
  State<PhoneSteps> createState() => _PhoneStepsState();
}

class _PhoneStepsState extends State<PhoneSteps> {
  final proof = Proof(), code = ctl();
  J? start;
  List<String> codes = [];

  Future<void> begin() async {
    final r = J.of(await api.call('/auth/two-step/start', body: proof.body()));
    widget.begun?.call();
    if (mounted) setState(() => start = r);
  }

  @override
  Widget build(BuildContext context) {
    final s = start;
    if (codes.isNotEmpty) return SpareCodes(codes, widget.done);
    if (s == null) {
      return Gap([
        const Text('Ju duhet një aplikacion kodesh në telefon: Google Authenticator, Microsoft Authenticator ose Authy. Është falas dhe punon pa internet.'),
        FormBox(cancel: false, submit: 'Vazhdo', extra: widget.extra, onSave: begin, children: proof.fields()),
      ]);
    }
    return Gap([
      const Text('1. Hapni aplikacionin e kodeve në telefon dhe skanoni këtë kod.'),
      Center(child: Container(color: Colors.white, padding: const EdgeInsets.all(12), child: SizedBox.square(dimension: 190, child: CustomPaint(painter: QrPainter(s.s('uri')))))),
      SelectableText('Ose shkruajeni me dorë: ${s.s('secret')}'),
      FormBox(cancel: false, submit: 'Ndize', extra: Btn('Anulo', () => setState(() => start = null)), onSave: () async {
        final r = J.of(await api.call('/auth/two-step/confirm', body: {'code': code.text.trim()}));
        if (mounted) setState(() => codes = r.ss('codes'));
        await session.refresh().catchError((_) {});
      }, children: [Txt('2. Kodi 6-shifror që shfaqet', code, required: true, auto: true, plain: true, keyboard: TextInputType.number)]),
    ]);
  }
}

/// Email-i: adresa e re ruhet vetëm pasi të shkruhet kodi që mbërriti në të.
class EmailSteps extends StatefulWidget {
  const EmailSteps({super.key, required this.done, this.extra});
  final void Function() done;
  final Widget? extra;
  @override
  State<EmailSteps> createState() => _EmailStepsState();
}

class _EmailStepsState extends State<EmailSteps> {
  final proof = Proof(), email = ctl(session.me.s('email')), code = ctl();
  String? ticket;

  @override
  Widget build(BuildContext context) => ticket == null
      ? FormBox(cancel: false, submit: 'Dërgo kodin', extra: widget.extra, onSave: () async {
          final r = J.of(await api.call('/auth/email', body: proof.body({'email': email.text.trim()})));
          if (mounted) setState(() => ticket = r.s('ticket'));
        }, children: [Txt('Email-i', email, required: true, auto: true, plain: true, keyboard: TextInputType.emailAddress, placeholder: 'emri@shembull.com'), ...proof.fields()])
      : Gap([
          Text('Dërguam një kod te ${email.text.trim()}. Nëse nuk e gjeni, shikoni edhe te «Spam».'),
          FormBox(cancel: false, submit: 'Verifiko', extra: Btn('Ndrysho adresën', () => setState(() {
                    ticket = null;
                    code.clear();
                    proof.code.clear();
                  })), onSave: () async {
            await api.call('/auth/email/confirm', body: {'ticket': ticket, 'code': code.text.trim()});
            await session.refresh().catchError((_) {});
            toast('Email-i u verifikua.');
            widget.done();
          }, children: [Txt('Kodi nga email-i', code, required: true, auto: true, plain: true, keyboard: TextInputType.number)]),
        ]);
}

/// Shërbimi që dërgon email-et e serverit; vetëm Super Admin-i.
class MailForm extends StatefulWidget {
  const MailForm({super.key, required this.done, this.extra, this.now});
  final void Function() done;
  final Widget? extra;
  final J? now;
  @override
  State<MailForm> createState() => _MailFormState();
}

class _MailFormState extends State<MailForm> {
  late final now = widget.now;
  late final host = ctl(now?.s('host')), port = ctl(now?.has('port') ?? false ? '${now!.i('port')}' : '587'), user = ctl(now?.s('username')), secret = ctl(), sender = ctl(now?.s('sender')), pass = ctl();
  late String security = now?.sn('security') ?? 'starttls', kind = (now?.has('host') ?? false) && now!.s('host') != 'smtp.gmail.com' ? 'other' : 'gmail';

  @override
  Widget build(BuildContext context) {
    final gmail = kind == 'gmail';
    return FormBox(cancel: false, submit: 'Lidhe dhe ruaje', extra: widget.extra, onSave: () async {
      final from = gmail ? user.text.trim() : sender.text.trim();
      await api.call('/admin/mail', method: 'PUT', body: {
        'host': gmail ? 'smtp.gmail.com' : host.text.trim(), 'port': gmail ? 587 : int.tryParse(port.text.trim()) ?? 0, 'security': gmail ? 'starttls' : security, 'username': user.text.trim(),
        // Google e shfaq fjalëkalimin e aplikacionit me hapësira.
        'secret': gmail ? secret.text.replaceAll(' ', '') : secret.text, 'sender': from, 'password': session.fresh ?? pass.text,
      });
      await session.refresh().catchError((_) {});
      toast('Shërbimi i email-it u lidh.');
      widget.done();
    }, children: [
      Sel('Shërbimi', kind, const [('gmail', 'Gmail'), ('other', 'Tjetër (SMTP)')], (v) => setState(() => kind = v)),
      if (gmail) ...[
        Txt('Adresa Gmail', user, required: true, plain: true, keyboard: TextInputType.emailAddress),
        Txt('Fjalëkalimi i aplikacionit', secret, required: now == null || !now!.b('ready'), secret: true, hint: 'Jo fjalëkalimi i Gmail-it. Krijohet te llogaria Google: Siguria, pastaj «App passwords».'),
      ] else ...[
        Txt('Serveri SMTP', host, required: true, plain: true, placeholder: 'smtp.shembull.com'),
        Half(Txt('Porta', port, required: true, plain: true, keyboard: TextInputType.number)),
        Half(Sel('Siguria', security, const [('starttls', 'STARTTLS (587)'), ('tls', 'TLS (465)'), ('none', 'Pa enkriptim, brenda rrjetit')], (v) => setState(() {
              security = v;
              if (v == 'starttls') port.text = '587';
              if (v == 'tls') port.text = '465';
            }))),
        Txt('Përdoruesi i shërbimit', user, plain: true),
        Txt('Fjalëkalimi i shërbimit', secret, secret: true, hint: now?.b('ready') ?? false ? 'Bosh = mbetet i njëjti' : null),
        Txt('Adresa dërguese', sender, required: true, plain: true, placeholder: 'noreply@shembull.com', keyboard: TextInputType.emailAddress),
      ],
      if (session.fresh == null) Txt('Fjalëkalimi im', pass, required: true, secret: true),
    ]);
  }
}

/// Pas krijimit të llogarisë: email-i, telefoni dhe kodet rezervë, njëri pas tjetrit.
class SecurePage extends StatefulWidget {
  const SecurePage({super.key});
  @override
  State<SecurePage> createState() => _SecurePageState();
}

class _SecurePageState extends State<SecurePage> {
  final skipped = <String>{};
  // Hapi mbetet i hapur derisa të mbarojë vetë, edhe pasi serveri e quan të kryer: kodet rezervë duhen parë.
  late String? step = _next();

  @override
  void initState() {
    super.initState();
    session.securing = true;
    if (step == null) WidgetsBinding.instance.addPostFrameCallback((_) => session.secured());
  }

  String? _next() {
    final me = session.me, own = session.superAdmin || me.s('kind') == 'owner';
    if (session.superAdmin && !me.b('mailReady') && !skipped.contains('mail')) return 'mail';
    if (own && me.b('mailReady') && !me.has('email') && !skipped.contains('email')) return 'email';
    if (!me.b('twoStep') && !skipped.contains('phone')) return 'phone';
    return null;
  }

  void go([String? skip]) {
    if (skip != null) skipped.add(skip);
    final n = _next();
    n == null ? session.secured() : setState(() => step = n);
  }

  @override
  Widget build(BuildContext context) {
    Widget later(String s) => Btn('Më vonë', () => go(s), kind: K.ghost);
    final (title, text, form) = switch (step) {
      'mail' => ('Shërbimi i email-it', 'Serveri e përdor për t\'ju dërguar kodet, juve dhe pronarëve.', MailForm(done: go, extra: later('mail'))),
      'email' => ('Email-i juaj', 'Me të e rivendosni vetë fjalëkalimin nëse e harroni.', EmailSteps(done: go, extra: later('email'))),
      'phone' => ('Kyçja me dy hapa', 'Edhe nëse dikush e mëson fjalëkalimin tuaj, nuk hyn dot pa telefonin tuaj.${session.me.b('twoStepRequired') ? ' Për këtë llogari është e detyrueshme.' : ''}', PhoneSteps(done: go, extra: session.me.b('twoStepRequired') ? Btn('Dil', session.logout, kind: K.ghost) : later('phone'))),
      _ => ('', '', const SizedBox()),
    };
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: Panel(key: ValueKey(step), title: title, child: Gap([Muted(text, small: false), form]))),
          ),
        ),
      ),
    );
  }
}

/* ── Paneli te Siguria ── */

class EmailPanel extends StatefulWidget {
  const EmailPanel({super.key});
  @override
  State<EmailPanel> createState() => _EmailPanelState();
}

class _EmailPanelState extends State<EmailPanel> {
  @override
  Widget build(BuildContext context) {
    final me = session.me;
    return Panel(title: 'Email-i im', child: Gap([
      if (me.has('email')) Text('${me.s('email')}, i verifikuar. Këtu ju vijnë kodet dhe njoftimet e sigurisë.')
      else if (me.b('mailReady')) const Text('Pa email nuk e rivendosni dot vetë fjalëkalimin me kod.')
      else Text(session.superAdmin ? 'Lidhni së pari shërbimin e email-it.' : 'Serveri nuk dërgon ende email. E lidh administratori.'),
      if (me.b('mailReady')) Btn(me.has('email') ? 'Ndërro email-in' : 'Shto email-in', () async {
        await modal<void>(context, 'Email-i im', (m) => EmailSteps(done: () => m.mounted ? Navigator.pop(m) : null));
        if (mounted) setState(() {});
      }, icon: LucideIcons.mail),
    ]));
  }
}

class TwoStepPanel extends StatefulWidget {
  const TwoStepPanel({super.key});
  @override
  State<TwoStepPanel> createState() => _TwoStepPanelState();
}

class _TwoStepPanelState extends State<TwoStepPanel> {
  bool adding = false;

  Future<void> open(String title, Widget Function(BuildContext) child) async {
    await modal<void>(context, title, child);
    if (mounted) setState(() {});
  }

  void phone() => open('Ndërro telefonin', (m) => PhoneSteps(done: () => Navigator.pop(m)));

  void codes() {
    final proof = Proof();
    var fresh = <String>[];
    open('Kode të reja rezervë', (m) => Live(builder: (_, set) => fresh.isNotEmpty
        ? SpareCodes(fresh, () => Navigator.pop(m))
        : FormBox(submit: 'Krijo kodet', onSave: () async {
            final r = J.of(await api.call('/auth/two-step/codes', body: proof.body()));
            set(() => fresh = r.ss('codes'));
            await session.refresh().catchError((_) {});
          }, children: [const Text('Kodet e vjetra nuk vlejnë më.'), ...proof.fields()])));
  }

  void off() {
    final proof = Proof();
    open('Fik kyçjen me dy hapa', (m) => FormBox(submit: 'Fike', onSave: () async {
          await api.call('/auth/two-step/off', body: proof.body());
          await session.refresh().catchError((_) {});
          toast('Kyçja me dy hapa u fik.');
          if (m.mounted) Navigator.pop(m);
        }, children: [const Text('Pas kësaj, llogaria mbrohet vetëm me fjalëkalim.'), ...proof.fields()]));
  }

  @override
  Widget build(BuildContext context) {
    final me = session.me, on = me.b('twoStep'), left = me.i('spareLeft');
    return Panel(title: 'Kyçja me dy hapa', child: on && !adding
        ? Gap([
            const Text('E ndezur: në çdo kyçje me fjalëkalim kërkohet edhe një kod.'),
            if (left <= 3) Note(left == 0 ? 'Nuk keni më kode rezervë. Krijoni të reja.' : 'Ju kanë mbetur vetëm $left kode rezervë. Krijoni të reja.', bad: true) else Muted('Kode rezervë të papërdorura: $left', small: false),
            Wrap(spacing: 9, runSpacing: 9, children: [Btn('Kode të reja rezervë', codes), Btn('Ndërro telefonin', phone), if (!me.b('twoStepRequired')) Btn('Fike', off, kind: K.danger)]),
          ])
        : Gap([
            const Text('Edhe nëse dikush e mëson fjalëkalimin tuaj, nuk hyn dot pa telefonin tuaj.'),
            PhoneSteps(begun: () => adding = true, done: () => setState(() => adding = false)),
          ]));
  }
}

/// Dritarja «Siguria» e Super Adminit.
class AdminSecurity extends StatefulWidget {
  const AdminSecurity({super.key, required this.password});
  final Widget password;
  @override
  State<AdminSecurity> createState() => _AdminSecurityState();
}

class _AdminSecurityState extends State<AdminSecurity> {
  int turn = 0;
  @override
  Widget build(BuildContext context) => Gap([
        const TwoStepPanel(), EmailPanel(key: ValueKey(turn)), widget.password,
        Fetch('/admin/mail', (context, q) => Panel(title: 'Shërbimi i email-it', child: Load(q, () => Gap([
              Text(q.row!.b('ready') ? 'Email-et dërgohen nga ${q.row!.s('sender')} përmes ${q.row!.s('host')}.' : 'Pa të, as ju, as pronarët nuk mund ta rivendosin fjalëkalimin me kod në email.'),
              Btn(q.row!.b('ready') ? 'Ndrysho' : 'Lidhe', () async {
                await modal<void>(context, 'Shërbimi i email-it', (m) => MailForm(now: q.row, done: () => m.mounted ? Navigator.pop(m) : null));
                q.reload();
                if (mounted) setState(() => turn++);
              }, icon: LucideIcons.mail),
            ])))),
      ]);
}

/* ── Para kyçjes ── */

/// Një server i ri: krijohet Super Admin-i.
class SetupPage extends StatefulWidget {
  const SetupPage({super.key});
  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  final code = ctl(), user = ctl('admin'), pass = ctl(), again = ctl();
  @override
  Widget build(BuildContext context) => Gate(Gap([
        Text('Server i ri', style: Theme.of(context).textTheme.headlineSmall),
        const Muted('Krijoni llogarinë e administratorit. Kodi i instalimit shfaqet te serveri, te rreshtat e parë të «docker compose logs app».', small: false),
        FormBox(cancel: false, submit: 'Krijo administratorin', onSave: () async {
          if (!RegExp(r'^[A-Za-z0-9._@\-]{3,60}$').hasMatch(user.text.trim())) throw const Fail('Përdoruesi: 3–60 shkronja pa ë/ç, numra ose . _ @ -');
          if (pass.text != again.text) throw const Fail('Fjalëkalimet nuk përputhen.');
          final r = J.of(await api.call('/auth/setup', body: {'code': code.text.trim(), 'username': user.text.trim(), 'password': pass.text}));
          await session.enter(r.s('token'), fresh: pass.text);
        }, children: [
          Txt('Kodi i instalimit', code, required: true, auto: true, plain: true, placeholder: 'xxxx-xxxx-xxxx'), Txt('Përdoruesi', user, required: true, plain: true),
          Txt('Fjalëkalimi', pass, required: true, secret: true, min: 8, hint: 'P.sh. tri fjalë të rastit'), Txt('Përsërite', again, required: true, secret: true, min: 8),
        ]),
        Align(alignment: Alignment.centerRight, child: Btn('Ndërro serverin', session.changeServer, kind: K.ghost, small: true)),
      ]));
}

/// «Kam harruar fjalëkalimin»: me dy hapat e ndezur duhen dy mënyra të ndryshme.
class ForgotForm extends StatefulWidget {
  const ForgotForm(this.username, this.back, {super.key});
  final String username;
  final void Function() back;
  @override
  State<ForgotForm> createState() => _ForgotFormState();
}

class _ForgotFormState extends State<ForgotForm> {
  static const ways = [('email', 'Kod me email'), ('app', 'Aplikacioni i kodeve'), ('spare', 'Kod rezervë')];
  late final user = ctl(widget.username);
  final code = ctl(), next = ctl(), again = ctl();
  String? ticket;
  String way = 'email';
  List<String> proved = [];
  bool done = false, mail = true;

  Future<void> guarded(Future<void> Function() f) async {
    try {
      await f();
    } on ApiError catch (e) {
      if (e.code == 'reset_over' && mounted) {
        setState(() {
          ticket = null;
          proved = [];
          done = false;
          code.clear();
        });
      }
      rethrow;
    }
  }

  Future<void> start() async {
    final r = J.of(await api.call('/auth/reset/start', body: {'username': user.text.trim()}));
    if (!mounted) return;
    setState(() {
      ticket = r.s('ticket');
      mail = r.b('mail');
      way = mail ? 'email' : 'app';
    });
  }

  Future<void> send() => guarded(() async {
        await api.call('/auth/reset/email', body: {'ticket': ticket});
        toast('Nëse llogaria ka email të verifikuar, kodi mbërrin brenda pak minutash. Shikoni edhe te «Spam».');
      });

  Future<void> prove() => guarded(() async {
        final r = J.of(await api.call('/auth/reset/prove', body: {'ticket': ticket, 'way': way, 'code': code.text.trim()}));
        if (!mounted) return;
        setState(() {
          proved = r.ss('proved');
          done = r.b('done');
          code.clear();
          way = left.isEmpty ? way : left.first.$1;
        });
      });

  Future<void> finish() => guarded(() async {
        if (next.text != again.text) throw const Fail('Fjalëkalimet nuk përputhen.');
        final r = J.of(await api.call('/auth/reset/finish', body: {'ticket': ticket, 'password': next.text}));
        await session.enter(r.s('token'));
        toast('Fjalëkalimi u ndryshua.${session.me.b('twoStep') && !proved.contains('app') ? ' Nëse e keni humbur telefonin, ndërrojeni te «Kyçja me dy hapa».' : ''}');
      });

  List<(String, String)> get left => [for (final w in ways) if (!proved.contains(w.$1) && (mail || w.$1 != 'email')) w];

  @override
  Widget build(BuildContext context) => Gap([
        Text('Fjalëkalim i ri', style: Theme.of(context).textTheme.headlineSmall),
        if (ticket == null) ...[
          const Muted('Për pronarin dhe administratorin. Punëtorëve ua vendos pronari te «Punëtorët».', small: false),
          FormBox(cancel: false, submit: 'Vazhdo', onSave: start, children: [Txt('Përdoruesi', user, required: true, auto: true, plain: true)]),
        ] else if (!done) ...[
          Muted(proved.isEmpty ? 'Vërtetoni që jeni ju.' : 'Mënyra e parë u pranua. Kjo llogari ka kyçje me dy hapa, prandaj duhet edhe një mënyrë tjetër.', small: false),
          FormBox(cancel: false, submit: 'Vazhdo', onSave: prove, children: [
            Sel('Mënyra', way, left, (v) => setState(() {
                  way = v;
                  code.clear();
                })),
            if (way == 'email') SendCode('Dërgo kodin', send),
            Txt(way == 'email' ? 'Kodi nga email-i' : way == 'app' ? 'Kodi nga aplikacioni' : 'Kodi rezervë', code, required: true, plain: true),
          ]),
          const Muted('S\'keni asnjërën? Pronari telefonon administratorin, që i vendos fjalëkalim të përkohshëm.'),
        ] else
          FormBox(cancel: false, submit: 'Vendos fjalëkalimin', onSave: finish, children: [Txt('Fjalëkalimi i ri', next, required: true, auto: true, secret: true, min: 8), Txt('Përsërite', again, required: true, secret: true, min: 8)]),
        Btn('Kthehu te kyçja', widget.back, kind: K.ghost),
      ]);
}

class QrPainter extends CustomPainter {
  const QrPainter(this.text);
  final String text;
  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()..color = Colors.black;
    for (final b in Barcode.qrCode().make(text, width: size.width, height: size.height)) {
      if (b is BarcodeBar && b.black) canvas.drawRect(Rect.fromLTWH(b.left, b.top, b.width + .3, b.height + .3), ink);
    }
  }

  @override
  bool shouldRepaint(QrPainter old) => old.text != text;
}
