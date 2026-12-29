import 'dart:async';

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'core/api.dart' show NetworkError;
import 'core/dates.dart';
import 'core/json.dart';
import 'core/session.dart';
import 'lock.dart';
import 'main.dart';
import 'pages/admin.dart';
import 'pages/ask.dart';
import 'pages/audit.dart';
import 'pages/customers.dart';
import 'pages/dashboard.dart';
import 'pages/finance.dart';
import 'pages/pos.dart';
import 'pages/products.dart';
import 'pages/reports.dart';
import 'pages/sales.dart';
import 'pages/secure.dart';
import 'pages/settings.dart';
import 'pages/shifts.dart';
import 'pages/staff.dart';
import 'pages/stock.dart';
import 'pages/supply.dart';
import 'pages/update.dart';
import 'theme.dart';
import 'ui.dart';

typedef _Nav = ({String id, String label, IconData icon, List<String> perms, Widget Function() page});
final List<_Nav> _nav = [
  (id: 'home', label: 'Kryefaqja', icon: LucideIcons.house, perms: [], page: DashboardPage.new),
  (id: 'pos', label: 'Arka', icon: LucideIcons.shoppingBasket, perms: ['pos.sell'], page: PosPage.new),
  (id: 'sales', label: 'Shitjet', icon: LucideIcons.receipt, perms: ['sales.view', 'pos.sell'], page: SalesPage.new),
  (id: 'shifts', label: 'Mbyllja e arkës', icon: LucideIcons.clipboardCheck, perms: ['shifts.manage', 'pos.sell'], page: ShiftsPage.new),
  (id: 'products', label: 'Produktet', icon: LucideIcons.package, perms: ['products.manage', 'products.price'], page: ProductsPage.new),
  (id: 'stock', label: 'Stoku', icon: LucideIcons.boxes, perms: ['stock.view'], page: StockPage.new),
  (id: 'supply', label: 'Furnizimi', icon: LucideIcons.truck, perms: ['supply.manage', 'supply.pay'], page: SupplyPage.new),
  (id: 'customers', label: 'Klientët', icon: LucideIcons.notebookPen, perms: ['customers.manage'], page: CustomersPage.new),
  (id: 'finance', label: 'Financat', icon: LucideIcons.wallet, perms: ['expenses.manage', 'reports.view'], page: FinancePage.new),
  (id: 'reports', label: 'Raportet', icon: LucideIcons.chartColumn, perms: ['reports.view'], page: ReportsPage.new),
  (id: 'staff', label: 'Punëtorët', icon: LucideIcons.users, perms: ['staff.manage', 'staff.pay'], page: StaffPage.new),
  (id: 'audit', label: 'Historia', icon: LucideIcons.history, perms: ['audit.view'], page: AuditPage.new),
  (id: 'settings', label: 'Cilësimet', icon: LucideIcons.settings, perms: [], page: SettingsPage.new),
];

/// Menyja e ndarë; [_nav] mbetet radha e butonave poshtë në telefon.
const _groups = [('', ['home', 'pos']), ('Shitja', ['sales', 'shifts', 'customers']), ('Malli', ['products', 'stock', 'supply']), ('Paratë', ['finance', 'reports'])];
const _more = ['staff', 'audit', 'settings'];

final _alerts = ValueNotifier(0);
Widget _badge(String id, Widget icon) => id != 'stock' || _alerts.value == 0 || !session.can('stock.view') ? icon : Badge(label: Text('${_alerts.value}'), child: icon);

/// Faqja e hapur; e ndryshojnë menyja dhe lidhjet brenda faqeve.
final page = ValueNotifier('home');

/// Hap faqen dhe i thotë çka të bëjë, p.sh. «prano mall» te Furnizimi.
void goTo(String to, [String? what, J? of]) {
  if (what != null) wish.value = (page: to, what: what, of: of ?? J(const {}));
  page.value = to;
}

/// Faqet që sheh ky përdorues.
List<({String id, String label, IconData icon})> get openPages => [for (final n in _nav) if (session.canAny(n.perms)) (id: n.id, label: n.label, icon: n.icon)];

Future<void> _leave(BuildContext context) async {
  final n = session.superAdmin ? 0 : offline.of(session.businessId).length;
  if (n > 0 && !await ask(context, 'Ka shitje të padërguara', submit: 'Dil gjithsesi', onOk: (_) async {},
      text: '$n veprime janë ruajtur vetëm në këtë pajisje. Ato mbeten këtu dhe dërgohen kur të kyçet përsëri dikush nga ky market.')) {
    return;
  }
  try {
    await session.logout();
  } on NetworkError {
    if (context.mounted) await _move(context);
  } catch (e) {
    fail(e);
  }
}

/// Serveri nuk përgjigjet: ose mungon interneti, ose serveri ka marrë adresë tjetër.
Future<void> _move(BuildContext context) => modal<void>(context, 'Serveri nuk përgjigjet', (_) => FormBox(submit: 'Ndërro adresën', onSave: () async => session.moveServer(), extra: Btn('Dil nga llogaria', session.leaveHere), children: [Text(
    'Adresa tani: ${Uri.parse(api.base).host}\n\nNëse mungon vetëm interneti, mbylleni këtë dritare dhe vazhdoni të shisni: shitjet dërgohen vetë kur të kthehet.\n\nNëse serveri ka adresë të re, ndërrojeni këtu. Do të duhet të kyçeni përsëri. Shitjet e padërguara mbeten në pajisje.\n\nMund të dilni edhe tani, por kyçja me fjalëkalim kërkon internet.')]));

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  /// Programi hapet te arka; kush nuk shet, te kryefaqja.
  String get _start => !session.superAdmin && session.can('pos.sell') ? 'pos' : 'home';
  bool narrow = local.flag('menuHidden');

  /// Kujtesat për llogarinë dalin edhe te arka, sepse ajo hapet e para; atje mbyllen deri në kyçjen tjetër.
  bool told = false;
  Widget _remind(bool pos, String label) => Row(mainAxisSize: MainAxisSize.min, children: [Btn(label, session.secure, small: true), if (pos) IcoBtn(LucideIcons.x, 'Më vonë', () => setState(() => told = true))]);
  @override
  void initState() {
    super.initState();
    page.value = _start;
    wish.value = null;
    HardwareKeyboard.instance.addHandler(_keys);
    page.addListener(_check);
    timer = Timer.periodic(const Duration(minutes: 3), (_) => _check());
    _check();
  }

  /// Ctrl + K e hap kutinë nga cilado faqe, por jo mbi një dritare tjetër.
  bool _keys(KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.keyK || !(HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed)) return false;
    if (!mounted || session.superAdmin || session.stores.isEmpty || lock.locked || ModalRoute.of(context)?.isCurrent != true) return false;
    askBox(context);
    return true;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_keys);
    page.removeListener(_check);
    timer.cancel();
    super.dispose();
  }

  late final Timer timer;
  DateTime? _asked;

  /// Numri te «Stoku»: produktet afër përfundimit ose skadencës, i dukshëm nga çdo faqe.
  Future<void> _check() async {
    final now = DateTime.now();
    if (session.superAdmin || !session.can('stock.view') || !api.online.value || (_asked != null && now.difference(_asked!).inSeconds < 20)) return;
    _asked = now;
    try {
      final r = J.of(await api.call('/alerts${qs({'storeId': session.storeId})}'));
      if (mounted) _alerts.value = r.i('low') + r.i('expiring');
    } catch (_) {
      // Provohet përsëri herën tjetër.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (session.superAdmin) {
      return Scaffold(body: SafeArea(child: Column(children: [
        Container(color: const Color(0xff0d4f40), padding: const EdgeInsets.fromLTRB(18, 8, 8, 8), child: Row(children: [const Logo(size: 22), const Spacer(), Text(session.me.s('name'), style: const TextStyle(color: Colors.white)), IconButton(tooltip: 'Siguria', color: Colors.white, icon: const Icon(LucideIcons.shieldCheck, size: 20), onPressed: () => modal<void>(context, 'Siguria', (_) => const AdminSecurity(password: PasswordPanel()))), IconButton(tooltip: 'Dil', color: Colors.white, icon: const Icon(LucideIcons.logOut, size: 20), onPressed: () => _leave(context))])),
        const Expanded(child: AdminPage()),
      ])));
    }
    return ListenableBuilder(listenable: Listenable.merge([page, offline, spare, api.online, session, lock, _alerts]), builder: (context, _) => _shell(context));
  }

  /// Me orë të gabuar shitjet pa internet dhe raportet «Sot» bien në ditë tjetër.
  String? _clock() {
    if (api.clockBroken) return 'Ora e kompjuterit është kthyer mbrapa (${fmtTime(DateTime.now().toIso8601String())}). Shitjet shënohen me kohën e fundit të njohur. Rregulloni orën; ndoshta duhet ndërruar bateria e kompjuterit.';
    final off = api.skew.value.inMinutes, zone = session.me.nn('utcOffset');
    if (off.abs() >= 5) return 'Ora e kësaj pajisjeje është ${off.abs() >= 120 ? '${off.abs() ~/ 60} orë' : '${off.abs()} minuta'} ${off > 0 ? 'përpara' : 'prapa'}. Rregullojeni te cilësimet e saj, përndryshe shitjet shënohen në kohë të gabuar.';
    if (zone != null && zone != DateTime.now().timeZoneOffset.inSeconds) return 'Zona kohore e kësaj pajisjeje nuk është ajo e marketit. Rregullojeni te cilësimet e saj, përndryshe «Sot» tregon ditë tjetër.';
    return null;
  }

  Widget _shell(BuildContext context) {
    final p = context.p, phone = context.phone;
    final nav = _nav.where((n) => session.canAny(n.perms)).toList();
    final at = nav.firstWhere((n) => n.id == page.value, orElse: () => nav.first);
    final stores = session.stores;
    final since = offline.oldest(session.businessId), waited = since == null ? null : DateTime.now().difference(since);
    final pending = offline.of(session.businessId), failed = pending.any((i) => i.error != null);
    final body = Column(children: [
      Container(
        decoration: BoxDecoration(color: p.surface, border: Border(bottom: BorderSide(color: p.line))), padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
        child: Row(children: [
          if (!phone) Padding(padding: const EdgeInsets.only(right: 6), child: _badge(narrow ? 'stock' : '', IcoBtn(LucideIcons.menu, narrow ? 'Shfaq menynë' : 'Largo menynë', () => setState(() => local.setFlag('menuHidden', narrow = !narrow))))),
          if (stores.length > 1)
            Expanded(child: Align(alignment: Alignment.centerLeft, child: SizedBox(width: phone ? 170 : 240, child: Sel('Pika e shitjes', session.storeId, [('', 'Të gjitha pikat'), for (final s in stores) (s.s('id'), s.s('name'))], session.setStore, bare: true))))
          else
            Expanded(child: Text(stores.firstOrNull?.s('name') ?? '', overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
          // Te arka mbetet vetëm lupa: atje shkruan skaneri, dhe dy fusha do ta ngatërronin.
          if (stores.isNotEmpty)
            if (phone || at.id == 'pos') IcoBtn(LucideIcons.search, 'Kërko ose pyet', () => askBox(context).then((_) => page.value == 'pos' ? goTo('pos', 'scan') : null)) else Expanded(flex: 2, child: Center(child: AskField(() => askBox(context)))),
          if (!api.online.value) Tooltip(message: 'Ndërro adresën e serverit', child: InkWell(borderRadius: BorderRadius.circular(20), onTap: () => _move(context), child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: ListenableBuilder(listenable: lan, builder: (_, _) => Pill(lan.near.isEmpty ? 'Pa internet' : 'Rrjeti lokal, ${lan.near.length + 1} pajisje', lan.near.isEmpty ? Tone.warn : Tone.good))))),
          if (pending.isNotEmpty) Padding(padding: const EdgeInsets.only(left: 6), child: InkWell(onTap: () => offline.sync(session.businessId, retryFailed: true).then((_) {
                if (offline.of(session.businessId).any((i) => i.error != null)) page.value = 'settings';
              }), child: Pill('${pending.length} pa dërguar', failed ? Tone.bad : Tone.warn))),
          if (!phone) Padding(padding: const EdgeInsets.only(left: 12), child: Muted(session.me.s('name'), small: false)),
          // Te arka njoftimi i plotë do ta ndërpriste shitjen: mjafton shenja.
          if (at.id == 'pos') ListenableBuilder(listenable: updater, builder: (context, _) => updater.quiet ? const SizedBox.shrink() : Badge(smallSize: 8, child: IcoBtn(LucideIcons.download, 'Ka version të ri', () => updateNow(context, updater.newest!)))),
          if (lock.on) IcoBtn(LucideIcons.lock, 'Kyç ekranin', lock.now),
          IcoBtn(LucideIcons.logOut, 'Dil', () => _leave(context)),
        ]),
      ),
      if (session.oldServer) const Note('Serveri është më i vjetër se aplikacioni. Përditësojeni serverin, përndryshe disa pjesë nuk punojnë.', bad: true),
      if (waited != null && waited.inHours >= 1)
        Note('${pending.length} veprime presin prej ${waited.inHours >= 24 ? '${waited.inDays} ditësh' : '${waited.inHours} orësh'} dhe gjenden vetëm në këtë pajisje. Lidheni me internetin që të dërgohen.', bad: waited.inHours >= 24),
      if (_clock() case final x?) Note(x, bad: true),
      if (local.locked.isNotEmpty && at.id != 'settings') Note('Të dhënat e mëparshme të kësaj pajisjeje janë të kyçura. I hap pronari te Cilësimet.', bad: true, trailing: Btn('Cilësimet', () => page.value = 'settings', small: true)),
      if (at.id != 'pos') const UpdateNote(),
      if (spare.problem case final x? when at.id != 'settings') Note(x, bad: true),
      if (session.me.b('subscriptionExpired')) const Note('Abonimi ka skaduar. Të dhënat i shihni, por nuk mund të regjistroni shitje. Kontaktoni administratorin.', bad: true),
      if ((at.id == 'home' || at.id == 'pos' && !told) && session.me.s('kind') == 'owner' && !session.oldServer)
        if (!session.me.b('twoStep'))
          Note('Llogaria juaj mbrohet vetëm me fjalëkalim. Lidhni telefonin, që askush të mos hyjë në vendin tuaj.', trailing: _remind(at.id == 'pos', 'Mbroje tani'))
        else if (session.me.b('mailReady') && !session.me.has('email'))
          Note('Shtoni email-in tuaj, që ta rivendosni vetë fjalëkalimin nëse e harroni.', trailing: _remind(at.id == 'pos', 'Shto email-in')),
      Expanded(child: stores.isEmpty ? const Empty('Nuk keni qasje në asnjë pikë shitjeje. Kontaktoni pronarin.') : KeyedSubtree(key: ValueKey('${at.id}:${session.storeId}'), child: at.page())),
    ]);
    return PopScope(
      canPop: at.id == _start,
      onPopInvokedWithResult: (did, _) {
        if (!did) page.value = _start;
      },
      child: Scaffold(
        body: SafeArea(child: phone ? body : Row(children: [if (!narrow) _side(nav, at), Expanded(child: body)])),
        bottomNavigationBar: phone ? _tabs(nav, at) : null,
      ),
    );
  }

  bool more = false;

  /// Menyja sipas grupeve, e njëjta anash dhe në telefon. Kush sheh vetëm një nga faqet e «Më shumë», e gjen atë drejtpërdrejt.
  List<Widget> _menu(List<_Nav> nav, _Nav at, Widget Function(_Nav) row, Widget Function(String) title, Widget Function(bool open, void Function() tap) toggle, void Function() flip) {
    List<_Nav> of(List<String> ids) => [for (final id in ids) for (final n in nav) if (n.id == id) n];
    final rest = of(_more), open = more || rest.contains(at);
    return [
      for (final (name, ids) in _groups) if (of(ids) case final l when l.isNotEmpty) ...[if (name.isNotEmpty) title(name), for (final n in l) row(n)],
      if (rest.length > 1) ...[const SizedBox(height: 8), toggle(open, flip)],
      if (rest.length == 1 || open) for (final n in rest) Padding(padding: EdgeInsets.only(left: rest.length > 1 ? 12 : 0), child: row(n)),
    ];
  }

  Widget _row(String label, Widget icon, bool on, void Function() tap, {Widget? end}) => Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Semantics(
          selected: on, button: true,
          child: Material(
            color: on ? Pal.tag : Colors.transparent, borderRadius: BorderRadius.circular(9), clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: tap,
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8), child: Row(children: [icon, const SizedBox(width: 11), Expanded(child: Text(label, style: TextStyle(color: on ? Pal.tagInk : Colors.white, fontWeight: on ? FontWeight.w700 : FontWeight.w500))), ?end])),
            ),
          ),
        ),
      );

  Widget _side(List<_Nav> nav, _Nav at) => Container(
        width: 218, color: context.p.side,
        child: Material(
          type: MaterialType.transparency,
          child: ListView(padding: const EdgeInsets.all(10), children: [
            const Padding(padding: EdgeInsets.fromLTRB(11, 12, 10, 18), child: Logo()),
            ..._menu(nav, at, (n) => _row(n.label, _badge(n.id, Icon(n.icon, size: 19, color: n == at ? Pal.tagInk : Colors.white)), n == at, () => page.value = n.id),
                (t) => Padding(padding: const EdgeInsets.fromLTRB(11, 9, 10, 3), child: Text(t.toUpperCase(), style: TextStyle(fontSize: 11.5, letterSpacing: .5, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: .62)))),
                (open, tap) => _row('Më shumë', const Icon(LucideIcons.ellipsis, size: 19, color: Colors.white), false, tap, end: Icon(open ? LucideIcons.chevronUp : LucideIcons.chevronDown, size: 17, color: Colors.white)),
                () => setState(() => more = !more)),
          ]),
        ),
      );

  Widget _tabs(List<_Nav> nav, _Nav at) {
    final p = context.p, first = nav.take(4).toList();
    Widget tab(String label, IconData icon, bool on, void Function() tap, {String badge = ''}) => Expanded(
        child: Semantics(
            selected: on, button: true,
            child: InkWell(onTap: tap, child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Column(mainAxisSize: MainAxisSize.min, children: [_badge(badge, Icon(icon, size: 21, color: on ? p.brand : p.muted)), const SizedBox(height: 3), Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: on ? FontWeight.w700 : FontWeight.w500, color: on ? p.brand : p.muted))])))));
    return Material(
      color: p.surface, shape: Border(top: BorderSide(color: p.line)),
      child: SafeArea(top: false, child: Row(children: [
        for (final n in first) tab(n.label.split(' ').first, n.icon, n == at, () => page.value = n.id, badge: n.id),
        tab('Menyja', LucideIcons.menu, badge: first.any((n) => n.id == 'stock') ? '' : 'stock', !first.contains(at), () => showModalBottomSheet<void>(
            context: context, isScrollControlled: true, useSafeArea: true, backgroundColor: p.surface,
            builder: (c) => StatefulBuilder(builder: (c, set) => SafeArea(child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(padding: const EdgeInsets.all(16), child: Row(children: [Expanded(child: Text(session.me.s('name'), style: const TextStyle(fontWeight: FontWeight.w700))), IcoBtn(LucideIcons.x, 'Mbyll', () => Navigator.pop(c))])),
              ..._menu(nav, at, (n) => ListTile(dense: true, visualDensity: VisualDensity.compact, leading: _badge(n.id, Icon(n.icon, size: 20)), title: Text(n.label, style: const TextStyle(fontSize: 16)), selected: n == at, selectedColor: p.brand, onTap: () {
                    Navigator.pop(c);
                    page.value = n.id;
                  }),
                  (t) => Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 2), child: Text(t.toUpperCase(), style: TextStyle(fontSize: 12, letterSpacing: .5, fontWeight: FontWeight.w600, color: p.muted))),
                  (open, tap) => ListTile(dense: true, visualDensity: VisualDensity.compact, leading: const Icon(LucideIcons.ellipsis, size: 20), title: const Text('Më shumë', style: TextStyle(fontSize: 16)), trailing: Icon(open ? LucideIcons.chevronUp : LucideIcons.chevronDown, size: 18), onTap: tap),
                  () => set(() => more = !more)),
              const SizedBox(height: 8),
            ])))))),
      ])),
    );
  }
}
