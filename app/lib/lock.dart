import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'core/json.dart';
import 'core/session.dart';
import 'main.dart' show Logo;
import 'ui.dart';

final lock = ScreenLock();

/// Kyçja e ekranit me PIN: arka e lënë pa njeri nuk mbetet e hapur për të tjerët. Punon edhe pa internet.
/// Çdo përdorues i kësaj pajisjeje ka PIN-in e vet, prandaj arkëtarët ndërrohen nga i njëjti ekran.
/// PIN-i fshihet kur përdoruesi del.
class ScreenLock extends ChangeNotifier {
  bool locked = false;
  DateTime _last = DateTime.now();

  Map<String, J> get _pins => {for (final e in (local.json('pins') as Map? ?? const {}).entries) '${e.key}': J.of(e.value)};
  void _put(String id, Map<String, dynamic>? v) {
    final m = <String, Object?>{for (final e in _pins.entries) if (e.key != id) e.key: e.value.m, id: ?v};
    local.setJson('pins', m.isEmpty ? null : m);
  }

  String get _me => session.uid;
  bool get on => _pins.containsKey(_me);
  int get minutes => _pins[_me]?.i('minutes') ?? 5;

  /// Përdoruesit që hyjnë me PIN në këtë pajisje: id-ja dhe emri.
  List<(String, String)> get people {
    final pins = _pins, users = session.users;
    return [for (final e in users.entries) if (pins.containsKey(e.key)) (e.key, e.value.s('name'))];
  }

  void start() {
    // Mbyllja dhe rihapja e programit nuk e anashkalon PIN-in.
    final me = local.json('me') as Map?, old = local.get('pin');
    if (me != null && old != null) {
      _put('${me['id']}', {'hash': old, 'minutes': int.tryParse(local.get('pinMinutes') ?? '') ?? 5});
    }
    for (final k in ['pin', 'pinMinutes', 'pinFails', 'pinWait']) {
      local.set(k, null);
    }
    locked = me != null && _pins.containsKey('${me['id']}');
    HardwareKeyboard.instance.addHandler((_) {
      touch();
      return false;
    });
    Timer.periodic(const Duration(seconds: 5), (_) => check());
    AppLifecycleListener(onResume: check);
  }

  void touch() {
    if (!locked) _last = DateTime.now();
  }

  void check() {
    if (!locked && session.stage == Stage.ready && on && DateTime.now().difference(_last).inSeconds >= minutes * 60) now();
  }

  void now() {
    if (!on && people.isEmpty) return;
    locked = true;
    FocusManager.instance.primaryFocus?.unfocus();
    notifyListeners();
  }

  static String _hash(String pin, String salt) {
    final h = Hmac(sha256, utf8.encode(pin));
    var d = h.convert(utf8.encode(salt)).bytes;
    for (var i = 0; i < 20000; i++) {
      d = h.convert(d).bytes;
    }
    return base64Encode(d);
  }

  void set(String pin, int minutes) {
    if (!RegExp(r'^\d{4,8}$').hasMatch(pin)) throw const Fail('PIN-i duhet të ketë 4 deri në 8 shifra.');
    if (pin.split('').toSet().length == 1 || '0123456789 9876543210'.contains(pin)) throw const Fail('Ky PIN gjendet lehtë. Zgjidhni një tjetër.');
    final r = Random.secure(), salt = base64Encode([for (var i = 0; i < 16; i++) r.nextInt(256)]);
    _put(_me, {'hash': '$salt ${_hash(pin, salt)}', 'minutes': minutes});
    touch();
    notifyListeners();
  }

  void clear([String? id]) {
    _put(id ?? _me, null);
    if ((id ?? _me) == _me) locked = false;
    notifyListeners();
  }

  /// Sekondat e mbetura pas shumë gabimeve; ruhen në pajisje, që rihapja të mos i fshijë.
  int wait([String? id]) {
    final u = DateTime.tryParse(_pins[id ?? _me]?.s('wait') ?? '');
    return u == null ? 0 : max(0, (u.difference(DateTime.now()).inMilliseconds / 1000).ceil());
  }

  /// Hap ekranin; me PIN-in e një përdoruesi tjetër, puna vazhdon në llogarinë e tij.
  bool unlock(String pin, [String? id]) {
    final who = id ?? _me, p = _pins[who];
    if (p == null || wait(who) > 0) return false;
    final h = p.s('hash').split(' ');
    if (_hash(pin, h[0]) != h[1]) {
      final n = p.i('fails') + 1;
      // 5 gabime: 1 minutë pritje, pastaj 2, 4, … deri në një orë.
      _put(who, {...p.m, 'fails': n, if (n % 5 == 0) 'wait': DateTime.now().add(Duration(minutes: min(60, 1 << (n ~/ 5 - 1).clamp(0, 6)))).toIso8601String()});
      notifyListeners();
      return false;
    }
    _put(who, {'hash': p.s('hash'), 'minutes': p.i('minutes')});
    if (who != _me) session.switchTo(who);
    open();
    return true;
  }

  void open() {
    locked = false;
    touch();
    notifyListeners();
  }
}

/// Mbulon krejt programin. Ajo që ishte hapur mbetet siç ishte, por nuk shihet dhe nuk merr shtypje.
class LockGate extends StatelessWidget {
  const LockGate({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent, onPointerDown: (_) => lock.touch(), onPointerSignal: (_) => lock.touch(),
        child: ListenableBuilder(
          listenable: lock,
          builder: (_, _) => Stack(fit: StackFit.expand, children: [
            ExcludeFocus(excluding: lock.locked, child: Offstage(offstage: lock.locked, child: child)),
            if (lock.locked) const _LockScreen(),
          ]),
        ),
      );
}

class _LockScreen extends StatefulWidget {
  const _LockScreen();
  @override
  State<_LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<_LockScreen> with Busy {
  String pin = '', message = '';
  late final people = lock.people;
  late String who = lock.on ? session.uid : people.firstOrNull?.$1 ?? session.uid;
  late final Timer timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  @override
  void initState() {
    super.initState();
    timer;
    HardwareKeyboard.instance.addHandler(_key);
  }

  @override
  void dispose() {
    timer.cancel();
    HardwareKeyboard.instance.removeHandler(_key);
    super.dispose();
  }

  // Dalja punon edhe kur serveri nuk përgjigjet, përndryshe pajisja do të mbetej e bllokuar.
  Future<void> _forgot() async {
    try {
      await session.logout();
    } on NetworkError {
      session.leaveHere();
    }
    lock.open();
  }

  bool _key(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    final k = e.logicalKey, c = e.character;
    if (k == LogicalKeyboardKey.backspace) {
      _back();
    } else if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      _enter();
    } else if (c != null && RegExp(r'^\d$').hasMatch(c)) {
      _add(c);
    } else {
      return false;
    }
    return true;
  }

  void _add(String c) => setState(() {
        if (pin.length < 20) pin += c;
        message = '';
      });
  void _back() => setState(() => pin = pin.isEmpty ? '' : pin.substring(0, pin.length - 1));
  void _enter() {
    if (pin.isEmpty || lock.wait(who) > 0) return;
    // Barkodi i skanuar gabimisht nuk është tentim për PIN.
    if (pin.length > 8) {
      setState(() => pin = '');
      return;
    }
    final ok = lock.unlock(pin, who);
    if (!mounted || ok) return;
    setState(() {
      pin = '';
      message = 'PIN-i është i gabuar.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final wait = lock.wait(who);
    Widget key(String label, void Function() f, {Widget? child}) => Padding(
          padding: const EdgeInsets.all(5),
          child: Semantics(
            label: label, button: true, excludeSemantics: true,
            child: Material(
              color: Colors.white.withValues(alpha: .12), borderRadius: BorderRadius.circular(12), clipBehavior: Clip.antiAlias,
              child: InkWell(key: ValueKey('pin:$label'), onTap: wait > 0 ? null : f, child: SizedBox(width: 76, height: 58, child: Center(child: child ?? Text(label, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w600))))),
            ),
          ),
        );
    return Material(
      color: const Color(0xff0d4f40),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Logo(), const SizedBox(height: 22),
              if (people.length < 2)
                Text(people.firstOrNull?.$2 ?? (session.stage == Stage.ready ? session.me.s('name') : ''), style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600))
              else
                Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                  for (final (id, name) in people)
                    Semantics(
                      selected: id == who, button: true,
                      child: Material(
                        color: id == who ? Colors.white : Colors.white.withValues(alpha: .12), borderRadius: BorderRadius.circular(20), clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: ValueKey('kush:$name'),
                          onTap: () => setState(() {
                            who = id;
                            pin = message = '';
                          }),
                          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10), child: Text(name, style: TextStyle(color: id == who ? const Color(0xff0d4f40) : Colors.white, fontSize: 16, fontWeight: FontWeight.w600))),
                        ),
                      ),
                    ),
                ]),
              const SizedBox(height: 6),
              Text(wait > 0 ? 'Shumë gabime. Provoni pas $wait sekondash.' : message.isEmpty ? 'Ekrani është i kyçur. Shkruani PIN-in.' : message, style: const TextStyle(color: Colors.white)),
              Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(pin.isEmpty ? '–' : '●' * pin.length, style: const TextStyle(color: Colors.white, fontSize: 24, letterSpacing: 6))),
              for (final row in const ['123', '456', '789']) Row(mainAxisSize: MainAxisSize.min, children: [for (final d in row.split('')) key(d, () => _add(d))]),
              Row(mainAxisSize: MainAxisSize.min, children: [key('Fshi', _back, child: const Icon(LucideIcons.delete, color: Colors.white)), key('0', () => _add('0')), key('Hap', _enter, child: const Text('Hap', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)))]),
              const SizedBox(height: 14),
              TextButton(style: TextButton.styleFrom(foregroundColor: Colors.white), onPressed: () {
                if (session.stage == Stage.ready) session.another();
                lock.open();
              }, child: const Text('Përdorues tjetër, me fjalëkalim')),
              if (session.stage == Stage.ready) TextButton(style: TextButton.styleFrom(foregroundColor: Colors.white70), onPressed: busy ? null : () => run(_forgot), child: Text('Kam harruar PIN-in: dil nga ${session.me.s('name')}')),
            ]),
          ),
        ),
      ),
    );
  }
}
