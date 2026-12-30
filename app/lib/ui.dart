import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException;

import 'core/api.dart' show Fail, NetworkError;
import 'core/barcode.dart';
import 'core/dates.dart';
import 'core/json.dart';
import 'core/money.dart';
import 'core/session.dart';
import 'scanner.dart';
import 'theme.dart';

/// Provat e ndryshojnë, që pjesët e telefonit të provohen edhe në kompjuter.
bool isPhoneOs = Platform.isAndroid || Platform.isIOS;

/// Enter pa e lëshuar fushën, që skaneri të vazhdojë me kodin tjetër. iPhone nuk e njeh «none».
TextInputAction get keepFocus => isPhoneOs ? TextInputAction.unspecified : TextInputAction.none;

/* ── Njoftimet ── */
class _Toast {
  _Toast(this.text, this.bad, this.action, this.run);
  final String text;
  final bool bad;
  final String? action;
  final void Function()? run;
}

final _toasts = ValueNotifier<List<_Toast>>([]);
void toast(String text, {bool bad = false, String? action, void Function()? run}) {
  final t = _Toast(text, bad, action, run);
  final l = _toasts.value;
  _toasts.value = [...l.skip(max(0, l.length - 2)), t];
  Timer(Duration(milliseconds: action != null ? 9000 : bad ? 6500 : 3500), () => _drop(t));
}

void _drop(_Toast t) => _toasts.value = [for (final x in _toasts.value) if (x != t) x];
void clearToasts() => _toasts.value = [];
void fail(Object e) => toast(switch (e) {
      // 13: disku plot; 10: disku nuk shkruan; 8: vetëm lexim.
      SqliteException(resultCode: 13) => 'Kjo pajisje nuk ka më vend në disk, prandaj asgjë nuk ruhet. Lironi vend dhe provoni përsëri.',
      SqliteException(resultCode: 10 || 8) => 'Disku i kësaj pajisjeje nuk po shkruan. Rinisni pajisjen; nëse vazhdon, thirrni teknikun.',
      SqliteException() => 'Ndodhi një gabim i papritur.',
      Exception() => '$e',
      _ => 'Ndodhi një gabim i papritur.',
    }, bad: true);

/// Qëndron mbi gjithçka, edhe mbi dritaret.
class Toasts extends StatelessWidget {
  const Toasts({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Stack(children: [
        child,
        Positioned(
          left: 12, right: 12, bottom: MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom + (context.phone ? 134 : 20),
          child: ValueListenableBuilder(
            valueListenable: _toasts,
            builder: (context, list, _) => Column(mainAxisSize: MainAxisSize.min, children: [
              for (final t in list)
                Semantics(
                  liveRegion: true,
                  child: Container(
                    margin: const EdgeInsets.only(top: 8),
                    constraints: const BoxConstraints(maxWidth: 560),
                    decoration: BoxDecoration(color: t.bad ? const Color(0xff8f1d16) : const Color(0xff14201c), borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.white24), boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 16, offset: Offset(0, 5))]),
                    child: Material(
                      type: MaterialType.transparency,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Flexible(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12), child: Text(t.text, style: const TextStyle(color: Colors.white, fontSize: 15)))),
                        if (t.action != null)
                          TextButton(
                              style: TextButton.styleFrom(foregroundColor: Pal.tag),
                              onPressed: () {
                                _drop(t);
                                t.run!();
                              },
                              child: Text(t.action!)),
                      ]),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ]);
}

/* ── Të dhënat ── */
class Q extends ChangeNotifier {
  Q() {
    api.online.addListener(_back);
    offline.sent.addListener(_load);
  }
  dynamic data;

  /// Koha e kopjes së ruajtur, kur të dhënat nuk erdhën nga serveri.
  DateTime? saved;
  void _back() {
    if (api.online.value && (saved != null || error is NetworkError)) _load();
  }

  Object? error;
  String? _path, _got;
  int _seq = 0;
  bool _dead = false;

  List<J> get list => data is List ? J.list(data) : const [];
  J? get row => data is Map ? J.of(data) : null;

  /// Thirret nga build(): ngarkon vetëm kur ndryshon rruga.
  Q use(String? path) {
    if (path != _path) {
      _path = path;
      _load();
    }
    return this;
  }

  void reload() => _load();

  /// Pret derisa të vijnë të dhënat e para ose gabimi.
  Future<void> ready() async {
    if (data != null || error != null || _dead) return;
    final done = Completer<void>();
    void look() {
      if (!done.isCompleted && (data != null || error != null)) done.complete();
    }

    addListener(look);
    await done.future.timeout(const Duration(seconds: 12), onTimeout: () {});
    if (!_dead) removeListener(look);
  }

  Future<void> _load() async {
    final path = _path, n = ++_seq;
    if (path == null) {
      data = null;
      return;
    }
    try {
      final d = await api.read(path);
      if (n != _seq || _dead) return;
      data = d.data;
      saved = d.at;
      _got = path;
      error = null;
    } catch (e) {
      if (n != _seq || _dead) return;
      error = e;
      // Të dhënat e filtrit të mëparshëm nuk duhet të duken si të këtij.
      if (path != _got) data = null;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _dead = true;
    api.online.removeListener(_back);
    offline.sent.removeListener(_load);
    super.dispose();
  }
}

mixin Queries<W extends StatefulWidget> on State<W> {
  final _all = <Q>[];
  Q query() {
    final q = Q();
    q.addListener(() {
      if (mounted) setState(() {});
    });
    _all.add(q);
    return q;
  }

  @override
  void dispose() {
    for (final q in _all) {
      q.dispose();
    }
    super.dispose();
  }
}

/// Puna që kërkohet nga kutia ose kryefaqja: faqja [page] e merr sapo të hapet, ose menjëherë kur është e hapur.
typedef Wish = ({String page, String what, J of});
final wish = ValueNotifier<Wish?>(null);

mixin Wishes<W extends StatefulWidget> on State<W> {
  String get wishPage;
  void take(String what, J of);
  void _look() {
    final w = wish.value;
    if (!mounted || w == null || w.page != wishPage) return;
    wish.value = null;
    take(w.what, w.of);
  }

  @override
  void initState() {
    super.initState();
    wish.addListener(_look);
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void dispose() {
    wish.removeListener(_look);
    super.dispose();
  }
}

/// Mbron nga klikimi i dyfishtë dhe tregon gabimin.
mixin Busy<W extends StatefulWidget> on State<W> {
  bool busy = false;
  Future<void> run(Future<void> Function() f) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await f();
    } catch (e, st) {
      fail(e);
      if (e is Error) debugPrintStack(stackTrace: st, label: '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

class Load extends StatelessWidget {
  const Load(this.q, this.child, {super.key, this.without});
  final Q q;
  final Widget Function() child;

  /// Pamja e shkurtër kur s'ka as lidhje, as kopje të ruajtur.
  final Widget Function()? without;
  @override
  Widget build(BuildContext context) {
    if (q.data != null) {
      final at = q.saved;
      return at == null ? child() : Gap(by: 6, [Muted('Pa internet: të dhënat e ruajtura më ${fmtTime(at.toIso8601String())}'), child()]);
    }
    if (q.error is NetworkError && without != null) return without!();
    if (q.error is NetworkError) return Note('Kjo pjesë nuk është ruajtur në pajisje, prandaj hapet vetëm me internet.', trailing: Btn('Provo përsëri', q.reload, small: true));
    if (q.error != null) return Note('${q.error}', bad: true, trailing: Btn('Provo përsëri', q.reload, small: true));
    return const Padding(padding: EdgeInsets.all(36), child: Center(child: SizedBox.square(dimension: 26, child: CircularProgressIndicator(strokeWidth: 3))));
  }
}

/* ── Elemente të vogla ── */
enum K { plain, primary, danger, ghost }

class Btn extends StatelessWidget {
  const Btn(this.label, this.onTap, {super.key, this.icon, this.kind = K.plain, this.small = false, this.busy = false});
  final String label;
  final IconData? icon;
  final void Function()? onTap;
  final K kind;
  final bool small, busy;
  @override
  Widget build(BuildContext context) {
    final tap = busy ? null : onTap;
    final child = Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
      if (icon != null) ...[Icon(icon, size: 18), const SizedBox(width: 7)],
      Flexible(child: Text(busy ? 'Prisni…' : label, overflow: TextOverflow.ellipsis)),
    ]);
    final s = small ? const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(34, 36)), padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)), textStyle: WidgetStatePropertyAll(TextStyle(fontFamily: 'Inter', fontSize: 14, fontWeight: FontWeight.w600))) : const ButtonStyle();
    return switch (kind) {
      K.primary => FilledButton(style: s, onPressed: tap, child: child),
      K.danger => OutlinedButton(style: s.copyWith(foregroundColor: WidgetStatePropertyAll(tap == null ? null : context.p.bad)), onPressed: tap, child: child),
      K.ghost => TextButton(style: s, onPressed: tap, child: child),
      K.plain => OutlinedButton(style: s, onPressed: tap, child: child),
    };
  }
}

class IcoBtn extends StatelessWidget {
  const IcoBtn(this.icon, this.label, this.onTap, {super.key, this.boxed = false});
  final IconData icon;
  final String label;
  final void Function()? onTap;
  final bool boxed;
  @override
  Widget build(BuildContext context) => IconButton(
      tooltip: label, onPressed: onTap, icon: Icon(icon, size: 20), color: context.p.ink,
      style: IconButton.styleFrom(fixedSize: const Size(44, 44), backgroundColor: boxed ? context.p.surface : null, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: boxed ? BorderSide(color: context.p.line) : BorderSide.none)));
}

enum Tone { plain, good, warn, bad }

class Pill extends StatelessWidget {
  const Pill(this.text, [this.tone = Tone.plain]) : super(key: null);
  final String text;
  final Tone tone;
  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final (bg, fg) = switch (tone) { Tone.good => (p.goodBg, p.good), Tone.warn => (p.warnBg, p.warn), Tone.bad => (p.badBg, p.bad), Tone.plain => (p.sunk, p.ink) };
    return Container(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3), decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)), child: Text(text, style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w600)));
  }
}

class Note extends StatelessWidget {
  const Note(this.text, {super.key, this.bad = false, this.trailing});
  final String text;
  final bool bad;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Container(
      width: double.infinity, padding: const EdgeInsets.all(13), decoration: BoxDecoration(color: bad ? context.p.badBg : context.p.warnBg, borderRadius: BorderRadius.circular(10)),
      child: Row(children: [Expanded(child: Text(text, style: TextStyle(color: bad ? context.p.bad : context.p.warn))), if (trailing != null) ...[const SizedBox(width: 10), trailing!]]));
}

class Empty extends StatelessWidget {
  const Empty(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.all(26), child: Center(child: Text(text, textAlign: TextAlign.center, style: TextStyle(color: context.p.muted))));
}

class Muted extends StatelessWidget {
  const Muted(this.text, {super.key, this.small = true});
  final String text;
  final bool small;
  @override
  Widget build(BuildContext context) => Text(text, style: TextStyle(color: context.p.muted, fontSize: small ? 13 : 15));
}

/// Dy rreshta: emri dhe një shënim i zbehtë poshtë.
Widget two(String a, String? b) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [Text(a), if (b != null && b.isNotEmpty) Muted(b)]);

const _num = [FontFeature.tabularFigures()];

class Amount extends StatelessWidget {
  const Amount(this.text, {super.key, this.color, this.bold = false, this.size});
  final String text;
  final Color? color;
  final bool bold;
  final double? size;
  @override
  Widget build(BuildContext context) => Text(text, softWrap: false, style: TextStyle(fontFeatures: _num, color: color, fontSize: size, fontWeight: bold ? FontWeight.w700 : null));
}

class Diff extends StatelessWidget {
  const Diff(this.v, {super.key, this.size, this.bold = false});
  final double? v;
  final double? size;
  final bool bold;
  @override
  Widget build(BuildContext context) => v == null
      ? const Text('—')
      : Amount('${v! > 0 ? '+' : ''}${money(v)}', size: size, bold: bold, color: v! < 0 ? context.p.bad : v! > 0 ? context.p.good : null);
}

class Panel extends StatelessWidget {
  const Panel({super.key, this.title, this.actions = const [], required this.child, this.flush = false});
  final String? title;
  final List<Widget> actions;
  final Widget child;
  final bool flush;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity, clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: context.p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: context.p.line)),
        padding: flush ? EdgeInsets.zero : const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (title != null) Padding(padding: flush ? const EdgeInsets.fromLTRB(16, 14, 16, 8) : const EdgeInsets.only(bottom: 10), child: Head2(title!, actions)),
          child,
        ]),
      );
}

class Head2 extends StatelessWidget {
  const Head2(this.title, [this.actions = const []]) : super(key: null);
  final String title;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => Row(children: [Expanded(child: Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleMedium))), for (final a in actions) Padding(padding: const EdgeInsets.only(left: 8), child: a)]);
}

/// Faqja: titulli, butonat dhe përmbajtja që rrëshqet.
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.title, this.sub, this.actions = const [], required this.children, this.onRefresh, this.bottom});
  final String title;
  final String? sub;
  final List<Widget> actions;
  final List<Widget> children;
  final void Function()? onRefresh;

  /// Shirit që qëndron poshtë, mbi listë.
  final Widget? bottom;
  @override
  Widget build(BuildContext context) {
    final list = ListView(padding: EdgeInsets.all(context.phone ? 14 : 24), physics: const AlwaysScrollableScrollPhysics(), children: [
      Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.headlineSmall)), if (sub != null) Muted(sub!, small: false)]),
        if (actions.isNotEmpty) Wrap(spacing: 8, runSpacing: 8, children: actions),
      ]),
      for (final c in children) Padding(padding: const EdgeInsets.only(top: 14), child: c),
      const SizedBox(height: 60),
    ]);
    final body = onRefresh == null ? list : RefreshIndicator(onRefresh: () async => onRefresh!(), child: list);
    return Column(children: [Expanded(child: body), if (bottom != null) Padding(padding: EdgeInsets.symmetric(horizontal: context.phone ? 10 : 24, vertical: 8), child: bottom)]);
  }
}

class Gap extends StatelessWidget {
  const Gap(this.children, {super.key, this.by = 12});
  final List<Widget> children;
  final double by;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [for (var i = 0; i < children.length; i++) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : by), child: children[i])]);
}

/// Kolona të barabarta që thyhen sipas gjerësisë.
class Cols extends StatelessWidget {
  const Cols(this.children, {super.key, this.min = 330, this.gap = 16});
  final List<Widget> children;
  final double min, gap;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, c) {
        final int n = ((c.maxWidth + gap) / (min + gap)).floor().clamp(1, children.isEmpty ? 1 : children.length);
        final cols = List.generate(n, (_) => <Widget>[]);
        for (var i = 0; i < children.length; i++) {
          cols[i % n].add(children[i]);
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < n; i++) ...[if (i > 0) SizedBox(width: gap), Expanded(child: Gap(cols[i], by: gap))]
        ]);
      });
}

class Stat {
  const Stat(this.label, this.value, {this.sub, this.bad = false});
  final String label;
  final Object value;
  final String? sub;
  final bool bad;
}

class Stats extends StatelessWidget {
  const Stats(this.items, {super.key});
  final List<Stat> items;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final p = context.p;
        final n = min(items.length, max(2, (c.maxWidth / 175).floor()));
        return Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.line)),
          child: Column(children: [
            for (var r = 0; r < items.length; r += n)
              Container(
                decoration: BoxDecoration(border: r == 0 ? null : Border(top: BorderSide(color: p.line))),
                child: IntrinsicHeight(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (var i = r; i < min(r + n, items.length); i++)
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                          decoration: BoxDecoration(border: i == r ? null : Border(left: BorderSide(color: p.line))),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Muted(items[i].label),
                            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: items[i].value is Widget ? items[i].value as Widget : Amount('${items[i].value}', bold: true, size: 22, color: items[i].bad ? p.bad : null)),
                            if (items[i].sub != null) Muted(items[i].sub!),
                          ]),
                        ),
                      ),
                  ]),
                ),
              ),
          ]),
        );
      });
}

/// Rreshta «emri … shuma», si në kupon.
class PL extends StatelessWidget {
  const PL(this.rows, {super.key});
  final List<(String, Object, int)> rows; // 0 e zakonshme, 1 nëntotal, 2 përfundimi
  @override
  Widget build(BuildContext context) => Column(children: [
        for (final (a, b, t) in rows)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(border: t > 0 ? Border(top: BorderSide(color: context.p.line, width: t == 2 ? 2 : 1)) : null),
            child: DefaultTextStyle.merge(
              style: TextStyle(fontWeight: t > 0 ? FontWeight.w700 : null, fontSize: t == 2 ? 18 : 15),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: Text(a)), const SizedBox(width: 12), b is Widget ? b : '$b'.length < 20 ? Amount('$b') : Flexible(child: Text('$b', textAlign: TextAlign.right))]),
            ),
          ),
      ]);
}

/* ── Dritaret dhe format ── */
/// Mbyll dritaren së cilës i takon [m], dhe vetëm atë. Dy klikime të shpejta, ose një ruajtje që mbaron pasi dritarja u mbyll,
/// me Navigator.pop do ta hiqnin edhe atë poshtë saj, deri te ekrani i zbrazët.
void shut<T>(BuildContext m, [T? result]) {
  final r = m.mounted ? ModalRoute.of(m) : null;
  if (r == null || r.isFirst || !r.isActive) return;
  // Mbi të u hap një tjetër ndërkohë: ajo mbetet.
  r.isCurrent ? Navigator.pop(m, result) : Navigator.of(m).removeRoute(r);
}

Future<T?> modal<T>(BuildContext context, String title, Widget Function(BuildContext) child, {bool wide = false}) => showDialog<T>(
      context: context,
      useSafeArea: false,
      builder: (c) {
        final size = MediaQuery.sizeOf(c), full = size.width < 600;
        return Dialog(
          insetPadding: full ? EdgeInsets.zero : const EdgeInsets.all(24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(full ? 0 : 16)),
          backgroundColor: c.p.surface, surfaceTintColor: Colors.transparent, clipBehavior: Clip.antiAlias,
          child: SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: full ? size.width : wide ? 920 : 520, minHeight: full ? size.height : 0),
              child: Column(mainAxisSize: full ? MainAxisSize.max : MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Padding(padding: const EdgeInsets.fromLTRB(20, 10, 10, 6), child: Row(children: [Expanded(child: Text(title, style: Theme.of(c).textTheme.titleMedium)), IcoBtn(LucideIcons.x, 'Mbyll', () => shut(c))])),
                Flexible(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), child: child(c))),
              ]),
            ),
          ),
        );
      },
    );

class _Submit extends InheritedWidget {
  const _Submit({required this.submit, required super.child});
  final void Function() submit;
  @override
  bool updateShouldNotify(_Submit o) => false;
}

/// Një fushë që zë gjysmën e gjerësisë kur ka vend.
class Half extends StatelessWidget {
  const Half(this.child, {super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
}

/// Formë me kontroll të fushave; [onSave] mund të hedhë gabim, i cili shfaqet si njoftim.
class FormBox extends StatefulWidget {
  const FormBox({super.key, required this.children, required this.onSave, this.submit = 'Ruaj', this.cancel = true, this.no = 'Anulo', this.extra, this.other});
  final List<Widget> children;
  final Future<void> Function() onSave;
  final String submit, no;
  final bool cancel;
  final Widget? extra;

  /// Mënyra e dytë për ta përfunduar, vetëm me klikim: Enter-i vlen gjithmonë për [submit].
  final (String, Future<void> Function())? other;
  @override
  State<FormBox> createState() => _FormBoxState();
}

class _FormBoxState extends State<FormBox> with Busy {
  final key = GlobalKey<FormState>();
  void save() {
    if (key.currentState!.validate()) run(widget.onSave);
  }

  @override
  Widget build(BuildContext context) => _Submit(
        submit: save,
        child: Form(
          key: key,
          child: LayoutBuilder(builder: (context, c) {
            final half = c.maxWidth < 300 ? c.maxWidth : (c.maxWidth - 12) / 2;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Wrap(spacing: 12, runSpacing: 13, children: [for (final w in widget.children) SizedBox(width: w is Half ? half : c.maxWidth, child: w)]),
              const SizedBox(height: 18),
              Wrap(alignment: WrapAlignment.end, spacing: 9, runSpacing: 9, children: [
                if (widget.extra != null) widget.extra!,
                if (widget.cancel) Btn(widget.no, () => shut(context)),
                if (widget.other case final o?) Btn(o.$1, busy ? null : () {
                  if (key.currentState!.validate()) run(o.$2);
                }),
                Btn(widget.submit, save, kind: K.primary, busy: busy),
              ]),
            ]);
          }),
        ),
      );
}

/// Enter-i në një dritare pa fusha teksti. Enter-i i skanerit vjen menjëherë pas shifrave të barkodit dhe nuk vlen si konfirmim.
class EnterKey extends StatefulWidget {
  const EnterKey({super.key, required this.child});
  final Widget child;
  @override
  State<EnterKey> createState() => _EnterKeyState();
}

class _EnterKeyState extends State<EnterKey> {
  final watch = Stopwatch();
  @override
  Widget build(BuildContext context) => Focus(
        autofocus: true,
        onKeyEvent: (node, e) {
          if (e is! KeyDownEvent) return KeyEventResult.ignored;
          if (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter) {
            if (!node.hasPrimaryFocus) return KeyEventResult.ignored; // një buton i zgjedhur me Tab
            if (!watch.isRunning || watch.elapsedMilliseconds > 400) context.getInheritedWidgetOfExactType<_Submit>()?.submit();
            return KeyEventResult.handled;
          }
          if (e.character != null) {
            watch
              ..reset()
              ..start();
          }
          return KeyEventResult.ignored;
        },
        child: widget.child,
      );
}

class Labeled extends StatelessWidget {
  const Labeled(this.label, this.child, {super.key, this.hint});
  final String label;
  final String? hint;
  final Widget child;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        ExcludeSemantics(child: Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
        const SizedBox(height: 4),
        Semantics(label: label, child: child),
        if (hint != null) Padding(padding: const EdgeInsets.only(top: 3), child: Muted(hint!)),
      ]);
}

/// Fushë teksti me etiketë. Enter e dërgon formën, përveç kur [enter] është false (p.sh. barkodi nga skaneri).
class Txt extends StatefulWidget {
  const Txt(this.label, this.c, {super.key, this.hint, this.placeholder, this.number = false, this.required = false, this.secret = false, this.auto = false, this.big = false, this.enabled = true, this.enter = true, this.min = 0, this.max, this.plain = false, this.keyboard, this.onChanged, this.dec = 2, this.most = 9999999, this.weight = false});
  final String label;
  final TextEditingController c;

  /// Për numrat: shifrat pas presjes, vlera më e madhe dhe nëse është peshë.
  final int dec;
  final double most;
  final bool weight;
  final String? hint, placeholder;
  final bool number, required, secret, auto, big, enabled, enter, plain;
  final int min;
  final int? max;
  final TextInputType? keyboard;
  final void Function(String)? onChanged;
  @override
  State<Txt> createState() => _TxtState();
}

class _TxtState extends State<Txt> {
  bool show = false;
  final focus = FocusNode();
  @override
  void initState() {
    super.initState();
    // Numri zgjidhet i tëri, që shkrimi ta zëvendësojë.
    focus.addListener(() {
      if (widget.number && focus.hasFocus) widget.c.selection = TextSelection(baseOffset: 0, extentOffset: widget.c.text.length);
    });
  }

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    return Labeled(
      w.label,
      TextFormField(
        key: ValueKey('f:${w.label}'), controller: w.c, focusNode: focus, autofocus: w.auto, enabled: w.enabled, obscureText: w.secret && !show, maxLength: w.max ?? (w.number ? 14 : w.secret ? 72 : 300),
        autocorrect: !(w.plain || w.secret || w.number), enableSuggestions: !(w.plain || w.secret), textCapitalization: w.plain || w.secret ? TextCapitalization.none : TextCapitalization.sentences,
        keyboardType: w.number ? const TextInputType.numberWithOptions(decimal: true) : w.keyboard,
        textInputAction: w.enter ? TextInputAction.done : keepFocus, onChanged: w.onChanged,
        style: TextStyle(fontSize: w.big ? 26 : 16, fontWeight: w.big ? FontWeight.w700 : null, fontFeatures: w.number ? _num : null),
        decoration: InputDecoration(hintText: w.placeholder, counterText: '', errorMaxLines: 3, suffixIcon: w.secret ? IconButton(tooltip: show ? 'Fshih' : 'Shfaq', icon: Icon(show ? LucideIcons.eyeOff : LucideIcons.eye, size: 18), onPressed: () => setState(() => show = !show)) : null),
        onFieldSubmitted: (_) {
          if (w.enter) context.getInheritedWidgetOfExactType<_Submit>()?.submit();
        },
        validator: (v) {
          final t = (v ?? '').trim();
          if (w.required && t.isEmpty) return 'Plotësojeni këtë fushë';
          if (w.number) {
            if (numberProblem(t, dec: w.dec, most: w.most, weight: w.weight) case final e?) return e;
          }
          if (w.min > 0 && t.isNotEmpty && t.length < w.min) return 'Së paku ${w.min} shenja';
          return null;
        },
      ),
      hint: w.hint,
    );
  }
}

/// Fushë e ngushtë numerike brenda tabelës.
class Cell extends StatefulWidget {
  const Cell(this.label, this.value, this.onChanged, {super.key, this.placeholder, this.dec = 3, this.most = 999999, this.weight = true});
  final int dec;
  final double most;
  final bool weight;
  final String label, value;
  final String? placeholder;
  final void Function(String) onChanged;
  @override
  State<Cell> createState() => _CellState();
}

class _CellState extends State<Cell> {
  late final c = TextEditingController(text: widget.value);
  final focus = FocusNode();
  @override
  void initState() {
    super.initState();
    focus.addListener(() {
      if (focus.hasFocus) c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
    });
  }

  @override
  void didUpdateWidget(Cell old) {
    super.didUpdateWidget(old);
    // Pas vizatimit: fusha i njofton formularit çdo ndryshim, dhe ai nuk lejohet të rivizatohet në mes.
    if (widget.value != c.text) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.value != c.text) c.text = widget.value;
      });
    }
  }

  @override
  void dispose() {
    c.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
      width: 86,
      child: Semantics(
          label: widget.label,
          child: TextFormField(
              key: ValueKey('f:${widget.label}'), controller: c, focusNode: focus, onChanged: widget.onChanged, textAlign: TextAlign.right, maxLength: 14,
              autovalidateMode: AutovalidateMode.onUnfocus, validator: (v) => numberProblem(v, dec: widget.dec, most: widget.most, weight: widget.weight), keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(hintText: widget.placeholder, counterText: '', errorMaxLines: 5, errorStyle: const TextStyle(fontSize: 11, height: 1.1), contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 10)))));
}

class Sel extends StatefulWidget {
  const Sel(this.label, this.value, this.items, this.onChanged, {super.key, this.bare = false, this.required = false, this.hint, this.add});
  final String label, value;
  final List<(String, String)> items;
  final void Function(String)? onChanged;
  final bool bare, required;
  final String? hint;

  /// Rreshti i parë që krijon një të re, p.sh. «+ Distributor i ri». Kthen id-në e saj, ose null kur anulohet.
  final (String, Future<String?> Function())? add;
  @override
  State<Sel> createState() => _SelState();
}

class _SelState extends State<Sel> {
  static const _new = '+new';
  int turn = 0;

  Future<void> _create() async {
    final id = await widget.add!.$2();
    if (!mounted) return;
    // Fusha rindërtohet, që pas anulimit të kthehet zgjedhja e mëparshme.
    setState(() => turn++);
    if (id != null) widget.onChanged!(id);
  }

  @override
  Widget build(BuildContext context) {
    final Sel(:label, :value, :bare, :required, :hint, :onChanged, :add) = widget;
    final items = [if (add != null) (_new, add.$1), ...widget.items];
    final f = DropdownButtonFormField<String>(
      key: ValueKey('f:$label:$value:${items.length}:$turn'), isExpanded: true, dropdownColor: context.p.surface, borderRadius: BorderRadius.circular(10),
      initialValue: items.any((i) => i.$1 == value) ? value : null, icon: const Icon(LucideIcons.chevronDown, size: 18), menuMaxHeight: 420,
      items: [for (final (k, l) in items) DropdownMenuItem(value: k, child: Text(l, overflow: TextOverflow.ellipsis, style: k == _new ? TextStyle(fontFamily: 'Inter', fontSize: 15, fontWeight: FontWeight.w600, color: context.p.brand) : null))],
      onChanged: onChanged == null ? null : (v) => v == _new ? _create() : onChanged(v!),
      validator: (v) => required && (v ?? '').isEmpty ? 'Zgjidhni' : null,
      style: TextStyle(fontFamily: 'Inter', fontSize: 15, color: context.p.ink),
    );
    return bare ? Semantics(label: label, child: f) : Labeled(label, f, hint: hint);
  }
}

class Check extends StatelessWidget {
  const Check(this.label, this.value, this.onChanged, {super.key, this.trailing});
  final String label;
  final bool value;
  final void Function(bool)? onChanged;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: InkWell(
          borderRadius: BorderRadius.circular(8), onTap: onChanged == null ? null : () => onChanged!(!value), excludeFromSemantics: true,
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Checkbox(value: value, onChanged: onChanged == null ? null : (v) => onChanged!(v!)),
            Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Text(label, style: TextStyle(color: onChanged == null ? context.p.muted : null)))),
            ?trailing,
          ]),
        ),
      );
}

class DateField extends StatelessWidget {
  const DateField(this.label, this.value, this.onChanged, {super.key, this.clear = false, this.bare = false, this.last});
  final String label, value;
  final void Function(String) onChanged;
  final bool clear, bare;
  final String? last;
  @override
  Widget build(BuildContext context) {
    final b = OutlinedButton(
      style: const ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 11))),
      onPressed: () async {
        final d = await showDatePicker(context: context, initialDate: value.isEmpty ? DateTime.now() : DateTime.parse(value), firstDate: DateTime(2020), lastDate: last == null ? DateTime(DateTime.now().year + 12) : DateTime.parse(last!));
        if (d != null) onChanged(isoDate(d));
      },
      child: Row(mainAxisSize: bare ? MainAxisSize.min : MainAxisSize.max, children: [
        const Icon(LucideIcons.calendar, size: 16), const SizedBox(width: 8), Flexible(child: Text(value.isEmpty ? 'Pa datë' : fmtDate(value), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500))),
        if (clear && value.isNotEmpty) Padding(padding: const EdgeInsets.only(left: 6), child: InkWell(onTap: () => onChanged(''), child: const Icon(LucideIcons.x, size: 16, semanticLabel: 'Hiqe datën'))),
      ]),
    );
    return bare ? Semantics(label: label, child: b) : Labeled(label, b);
  }
}

/// Pyetje para një veprimi; kthen true kur u krye.
Future<bool> ask(BuildContext context, String title, {String? text, String? label, required String submit, bool secret = false, int min = 0, required Future<void> Function(String) onOk}) async {
  final c = TextEditingController();
  return await modal<bool>(context, title, (m) => FormBox(submit: submit, onSave: () async {
        await onOk(c.text.trim());
        // Dalja nga llogaria i mbyll vetë dritaret; mbyllja e dytë do ta hiqte edhe faqen poshtë.
        if (m.mounted) shut(m, true);
      }, children: [if (text != null) Text(text), if (label != null) Txt(label, c, required: true, auto: true, plain: secret, min: min)])) ?? false;
}

/// Paralajmërim para një veprimi të dyshimtë. Kthen true kur s'ka çka të paralajmërohet ose kur përdoruesi e konfirmon.
Future<bool> sure(BuildContext context, List<String> warnings, {String title = 'Kontrolloni edhe një herë', String submit = 'Po, vazhdo'}) async =>
    warnings.isEmpty || await ask(context, title, text: warnings.length == 1 ? warnings.first : warnings.map((w) => '•  $w').join('\n'), submit: submit, onOk: (_) async {});

/// Sasitë në tabela që nuk janë brenda një formulari.
void checkNumbers(Iterable<String> values, {int dec = 3}) {
  for (final v in values) {
    if (numberProblem(v, dec: dec, most: 999999, weight: true) case final e?) throw Fail('«$v»: $e.');
  }
}

class Seg extends StatelessWidget {
  const Seg(this.value, this.items, this.onChanged, {super.key});
  final String value;
  final List<(String, String)> items;
  final void Function(String) onChanged;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final (k, l) in items)
            Semantics(
              selected: k == value, button: true,
              child: InkWell(
                onTap: () => onChanged(k),
                child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: k == value ? context.p.brand : context.p.line, width: 3))),
                    child: Text(l, style: TextStyle(fontWeight: FontWeight.w600, color: k == value ? context.p.ink : context.p.muted))),
              ),
            ),
        ]),
      );
}

class Chips extends StatelessWidget {
  const Chips(this.value, this.items, this.onChanged, {super.key});
  final String? value;
  final List<(String, String)> items;
  final void Function(String) onChanged;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final (k, l) in items)
            Padding(
              padding: const EdgeInsets.only(right: 7),
              child: Semantics(
                selected: k == value, button: true,
                child: Material(
                  color: k == value ? context.p.brand : context.p.surface,
                  shape: StadiumBorder(side: BorderSide(color: k == value ? context.p.brand : context.p.line)), clipBehavior: Clip.antiAlias,
                  child: InkWell(onTap: () => onChanged(k), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9), child: Text(l, style: TextStyle(color: k == value ? context.p.brandInk : context.p.ink)))),
                ),
              ),
            ),
        ]),
      );
}

class PeriodPicker extends StatelessWidget {
  const PeriodPicker(this.value, this.onChanged, {super.key});
  final Period value;
  final void Function(Period) onChanged;
  @override
  Widget build(BuildContext context) {
    final n = DateTime.now();
    final presets = <String, Period>{
      'Sot': (from: today(), to: today()), 'Dje': (from: today(-1), to: today(-1)), '7 ditë': (from: today(-6), to: today()),
      'Ky muaj': (from: isoDate(DateTime(n.year, n.month)), to: today()), 'Muaji i kaluar': (from: isoDate(DateTime(n.year, n.month - 1)), to: isoDate(DateTime(n.year, n.month, 0))),
      'Ky vit': (from: '${n.year}-01-01', to: today()), 'Viti i kaluar': (from: '${n.year - 1}-01-01', to: '${n.year - 1}-12-31'),
    };
    return Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Chips(presets.entries.where((e) => e.value == value).map((e) => e.key).firstOrNull, [for (final k in presets.keys) (k, k)], (k) => onChanged(presets[k]!)),
      Row(mainAxisSize: MainAxisSize.min, children: [
        DateField('Nga data', value.from, (d) => onChanged((from: d, to: d.compareTo(value.to) > 0 ? d : value.to)), bare: true), const SizedBox(width: 8),
        DateField('Deri më', value.to, (d) => onChanged((from: d.compareTo(value.from) < 0 ? d : value.from, to: d)), bare: true),
      ]),
    ]);
  }
}

class SearchBox extends StatelessWidget {
  const SearchBox(this.label, this.onChanged, {super.key});
  final String label;
  final void Function(String) onChanged;
  @override
  Widget build(BuildContext context) => TextField(key: ValueKey('f:$label'), onChanged: onChanged, autocorrect: false, decoration: InputDecoration(hintText: label, prefixIcon: const Icon(LucideIcons.search, size: 18)));
}

/// Filtrat në një rresht që thyhet.
class Filters extends StatelessWidget {
  const Filters(this.children, {super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, c) {
        final n = max(1, min(children.length, (c.maxWidth / 170).floor()));
        final w = (c.maxWidth - 10 * (n - 1)) / n;
        return Wrap(spacing: 10, runSpacing: 10, children: [for (final x in children) SizedBox(width: w, child: x)]);
      });
}

/* ── Tabela ── */
class Col<T> {
  const Col(this.h, this.c, {this.right = false, this.hide = false, this.w});
  final String h;
  final Object? Function(T) c;
  final bool right, hide;
  final double? w;
}

class Tbl<T> extends StatefulWidget {
  const Tbl(this.rows, this.cols, {super.key, this.onRow, this.empty = 'Nuk ka të dhëna.', this.picked, this.onPick});
  final List<T> rows;
  final List<Col<T>> cols;
  final void Function(T)? onRow;
  final String empty;

  /// Zgjedhja e disa rreshtave me kuti; kutia lart i merr të gjithë, edhe ata që ende nuk shihen.
  final Set<T>? picked;
  final void Function(Set<T>)? onPick;
  @override
  State<Tbl<T>> createState() => _TblState<T>();
}

class _TblState<T> extends State<Tbl<T>> {
  int shown = 100;
  @override
  Widget build(BuildContext context) {
    if (widget.rows.isEmpty) return Empty(widget.empty);
    final p = context.p, phone = context.phone;
    final cols = [for (final c in widget.cols) if (!(phone && c.hide)) c];
    Widget cell(Object? v, bool right) => Align(alignment: right ? Alignment.centerRight : Alignment.centerLeft, heightFactor: 1, child: v is Widget ? v : right ? Amount('${v ?? '—'}') : Text('${v ?? '—'}'));
    final picked = widget.picked, all = picked != null && picked.length >= widget.rows.length && widget.rows.every(picked.contains);
    Widget box(bool? on, String label, void Function() f) => TableCell(verticalAlignment: TableCellVerticalAlignment.middle, child: Semantics(label: label, child: Checkbox(value: on, tristate: on == null, onChanged: (_) => f())));
    final table = Table(
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: {if (picked != null) 0: const FixedColumnWidth(46), for (var i = 0; i < cols.length; i++) i + (picked == null ? 0 : 1): cols[i].w != null ? FixedColumnWidth(cols[i].w!) : cols[i].right ? const IntrinsicColumnWidth() : FlexColumnWidth(i == 0 ? 1.5 : 1)},
      children: [
        TableRow(decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))), children: [
          if (picked != null) box(all ? true : picked.isEmpty ? false : null, 'Zgjidh të gjitha', () => widget.onPick!(all ? {} : {...widget.rows})),
          for (final c in cols) Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9), child: Text(c.h, softWrap: !c.right, textAlign: c.right ? TextAlign.right : null, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted))),
        ]),
        for (final r in widget.rows.take(shown))
          TableRow(decoration: BoxDecoration(color: picked != null && picked.contains(r) ? p.brand.withValues(alpha: .08) : null, border: Border(bottom: BorderSide(color: p.line.withValues(alpha: .6)))), children: [
            if (picked != null) box(picked.contains(r), 'Zgjidh rreshtin', () => widget.onPick!(picked.contains(r) ? {for (final x in picked) if (x != r) x} : {...picked, r})),
            for (var i = 0; i < cols.length; i++)
              () {
                final body = Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11), child: cell(cols[i].c(r), cols[i].right));
                if (widget.onRow == null) return body;
                final tap = TableRowInkWell(onTap: () => widget.onRow!(r), child: body);
                return i == 0 ? tap : ExcludeFocus(child: tap);
              }(),
          ]),
      ],
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(builder: (_, box) {
        final need = (picked == null ? 0.0 : 46.0) + cols.fold(0.0, (a, c) => a + (c.w ?? (c.right ? 96 : 104)));
        final t = Material(type: MaterialType.transparency, child: table);
        return need <= box.maxWidth ? t : SingleChildScrollView(scrollDirection: Axis.horizontal, child: SizedBox(width: need + 24, child: t));
      }),
      if (widget.rows.length > shown) Padding(padding: const EdgeInsets.all(12), child: Center(child: Btn('Shfaq më shumë (${widget.rows.length - shown})', () => setState(() => shown += 200)))),
    ]);
  }
}

/* ── Grafikët: një seri, një ngjyrë; vlera e saktë shfaqet me kalim ose prekje ── */
class Bars extends StatefulWidget {
  const Bars(this.data, {super.key});
  final List<({String label, String short, double value, String note})> data;
  @override
  State<Bars> createState() => _BarsState();
}

class _BarsState extends State<Bars> {
  int? at;
  @override
  Widget build(BuildContext context) {
    final d = widget.data, p = context.p;
    if (d.isEmpty) return const Empty('Nuk ka të dhëna.');
    final top = d.fold(0.01, (a, x) => max(a, x.value)), sel = at != null && at! < d.length ? d[at!] : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(sel == null ? 'Më e larta: ${money(top < .02 ? 0 : top)}' : '${sel.label}: ${money(sel.value)} · ${sel.note}', style: TextStyle(color: sel == null ? p.muted : p.ink, fontFeatures: _num)),
      const SizedBox(height: 8),
      LayoutBuilder(builder: (_, c) {
        final every = max(1, (d.length / max(1, (c.maxWidth / 44).floor())).ceil());
        return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < d.length; i++)
            Expanded(
              child: Semantics(
                label: '${d[i].label}: ${money(d[i].value)}',
                child: MouseRegion(
                  onEnter: (_) => setState(() => at = i), onExit: (_) => setState(() => at = null),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque, onTap: () => setState(() => at = i),
                    child: ExcludeSemantics(
                      child: Column(children: [
                        SizedBox(height: 160, child: Align(alignment: Alignment.bottomCenter, child: Container(margin: EdgeInsets.symmetric(horizontal: d.length > 40 ? .5 : 2), constraints: const BoxConstraints(maxWidth: 34), height: 160 * max(0, d[i].value) / top, decoration: BoxDecoration(color: at == i ? p.brand.withValues(alpha: .7) : p.brand, borderRadius: const BorderRadius.vertical(top: Radius.circular(3)))))),
                        Container(height: 1, color: p.line),
                        SizedBox(height: 18, child: (d.length - 1 - i) % every != 0 ? null : OverflowBox(maxWidth: 60, child: Text(d[i].short, softWrap: false, style: TextStyle(fontSize: 11, color: p.muted)))),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
        ]);
      }),
    ]);
  }
}

class HBars extends StatelessWidget {
  const HBars(this.data, {super.key});
  final List<({String name, double value, String sub})> data;
  @override
  Widget build(BuildContext context) {
    if (data.isEmpty) return const Empty('Nuk ka të dhëna.');
    final top = data.fold(0.01, (a, x) => max(a, x.value));
    return Gap(by: 10, [
      for (final d in data)
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text.rich(TextSpan(text: d.name, children: [if (d.sub.isNotEmpty) TextSpan(text: '  ${d.sub}', style: TextStyle(color: context.p.muted, fontSize: 13))]))), const SizedBox(width: 8), Amount(money(d.value))]),
          const SizedBox(height: 4),
          FractionallySizedBox(widthFactor: max(.004, max(0, d.value) / top), child: Container(height: 7, decoration: BoxDecoration(color: context.p.brand, borderRadius: const BorderRadius.horizontal(right: Radius.circular(3))))),
        ]),
    ]);
  }
}

/* ── Zgjedhja e produktit ── */
class ProductSearch extends StatefulWidget {
  const ProductSearch(this.products, this.onPick, {super.key, this.count, this.step, this.unknown});
  final List<J> products;
  final void Function(J) onPick;

  /// Për skanimin me kamerë: shihni [scanProducts].
  final String? Function(J)? count;
  final void Function(J, int)? step;
  final void Function(String code)? unknown;
  @override
  State<ProductSearch> createState() => _ProductSearchState();
}

class _ProductSearchState extends State<ProductSearch> {
  final c = TextEditingController(), focus = FocusNode();
  List<J> hits = [];
  @override
  void dispose() {
    c.dispose();
    focus.dispose();
    super.dispose();
  }

  void pick(J p) {
    c.clear();
    setState(() => hits = []);
    widget.onPick(p);
    if (!isPhoneOs) focus.requestFocus();
  }

  J? find(String code) => widget.products.where((p) => p.ss('barcodes').contains(code)).firstOrNull ?? switch (twinCode(code)) { null => null, final t => widget.products.where((p) => p.ss('barcodes').contains(t)).firstOrNull };

  void enter(String v) {
    final t = v.trim(), x = find(t) ?? hits.firstOrNull;
    if (x != null) {
      pick(x);
    } else if (t.isNotEmpty) {
      toast('Produkti nuk u gjet.', bad: true);
      focus.requestFocus();
    }
  }

  Widget _field() => TextField(
      key: const ValueKey('f:Kërko produktin'), controller: c, focusNode: focus, autocorrect: false, onSubmitted: enter,
      decoration: const InputDecoration(hintText: 'Kërko ose skano produktin…', prefixIcon: Icon(LucideIcons.search, size: 18)),
      onChanged: (v) {
        final s = v.trim().toLowerCase();
        setState(() => hits = s.isEmpty ? [] : widget.products.where((p) => p.s('name').toLowerCase().contains(s) || p.ss('barcodes').any((b) => b.startsWith(s))).take(8).toList());
      },
    );

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: _field()),
          if (isPhoneOs) ...[const SizedBox(width: 8), IcoBtn(LucideIcons.camera, 'Skano me kamerë', () {
            FocusScope.of(context).unfocus();
            scanProducts(context, find: find, take: widget.onPick, count: widget.count, step: widget.step, unknown: widget.unknown);
          }, boxed: true)],
        ]),
        if (hits.isNotEmpty)
          Container(
            decoration: BoxDecoration(border: Border.all(color: context.p.line), borderRadius: BorderRadius.circular(10)), margin: const EdgeInsets.only(top: 4), clipBehavior: Clip.antiAlias,
            child: Material(
              color: context.p.surface,
              child: Column(children: [
                for (final p in hits)
                  InkWell(onTap: () => pick(p), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11), child: Row(children: [Expanded(child: Text(p.s('name'))), Muted('${qty(p.n('qty'))} ${p.s('unit')}')]))),
              ]),
            ),
          ),
      ]);
}

/// Një kërkesë brenda një dritareje: ngarkon rrugën dhe rindërton pamjen kur vijnë të dhënat.
class Fetch extends StatefulWidget {
  const Fetch(this.path, this.builder, {super.key});
  final String? path;
  final Widget Function(BuildContext, Q) builder;
  @override
  State<Fetch> createState() => _FetchState();
}

class _FetchState extends State<Fetch> with Queries {
  late final q = query();
  @override
  Widget build(BuildContext context) => widget.builder(context, q.use(widget.path));
}

/// Kthen null kur teksti është bosh, që serveri të mos ruajë shënime boshe.
String? orNull(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
TextEditingController ctl([String? v]) => TextEditingController(text: v ?? '');

/// Ndryshon pamjen e një dritareje pa krijuar klasë të re për secilën.
/// Pjesë që rifreskohet vetë, si StatefulBuilder. Kur dritarja u mbyll ndërsa pritej serveri, ndryshimi nuk ka çka të vizatojë dhe nuk është gabim.
class Live extends StatefulWidget {
  const Live({super.key, required this.builder});
  final StatefulWidgetBuilder builder;
  @override
  State<Live> createState() => _LiveState();
}

class _LiveState extends State<Live> {
  void _set(void Function() f) => mounted ? setState(f) : f();
  @override
  Widget build(BuildContext context) => widget.builder(context, _set);
}

Color stockColor(BuildContext c, double q) => q <= 0 ? c.p.bad : c.p.ink;
