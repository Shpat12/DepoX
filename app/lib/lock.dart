import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'core/session.dart';
import 'main.dart' show Logo;
import 'ui.dart';

final lock = ScreenLock();

/// Kyçja e ekranit me PIN: arka e lënë pa njeri nuk mbetet e hapur për të tjerët. Punon edhe pa internet.
/// PIN-i i takon përdoruesit të kyçur në këtë pajisje dhe fshihet kur ai del.
class ScreenLock extends ChangeNotifier {
  bool locked = false;
  DateTime _last = DateTime.now();
  bool get on => local.get('pin') != null;
  int get minutes => int.tryParse(local.get('pinMinutes') ?? '') ?? 5;

  void start() {
    // Mbyllja dhe rihapja e programit nuk e anashkalon PIN-in.
    locked = on;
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
    if (!locked && on && session.stage == Stage.ready && DateTime.now().difference(_last).inSeconds >= minutes * 60) now();
  }

  void now() {
    if (!on) return;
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
    local.set('pin', '$salt ${_hash(pin, salt)}');
    local.set('pinMinutes', '$minutes');
    touch();
    notifyListeners();
  }

  void clear() {
    for (final k in ['pin', 'pinMinutes', 'pinFails', 'pinWait']) {
      local.set(k, null);
    }
    locked = false;
    notifyListeners();
  }

  /// Sekondat e mbetura pas shumë gabimeve; ruhen në pajisje, që rihapja të mos i fshijë.
  int get wait {
    final u = DateTime.tryParse(local.get('pinWait') ?? '');
    return u == null ? 0 : max(0, (u.difference(DateTime.now()).inMilliseconds / 1000).ceil());
  }

  bool unlock(String pin) {
    if (wait > 0) return false;
    final p = local.get('pin')!.split(' ');
    if (_hash(pin, p[0]) != p[1]) {
      final n = (int.tryParse(local.get('pinFails') ?? '') ?? 0) + 1;
      local.set('pinFails', '$n');
      // 5 gabime: 1 minutë pritje, pastaj 2, 4, … deri në një orë.
      if (n % 5 == 0) local.set('pinWait', DateTime.now().add(Duration(minutes: min(60, 1 << (n ~/ 5 - 1).clamp(0, 6)))).toIso8601String());
      notifyListeners();
      return false;
    }
    local.set('pinFails', null);
    local.set('pinWait', null);
    locked = false;
    touch();
    notifyListeners();
    return true;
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
    if (pin.isEmpty || lock.wait > 0) return;
    // Barkodi i skanuar gabimisht nuk është tentim për PIN.
    if (pin.length > 8) {
      setState(() => pin = '');
      return;
    }
    final ok = lock.unlock(pin);
    if (!mounted || ok) return;
    setState(() {
      pin = '';
      message = 'PIN-i është i gabuar.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final wait = lock.wait;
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
              Text(session.stage == Stage.ready ? session.me.s('name') : '', style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text(wait > 0 ? 'Shumë gabime. Provoni pas $wait sekondash.' : message.isEmpty ? 'Ekrani është i kyçur. Shkruani PIN-in.' : message, style: const TextStyle(color: Colors.white)),
              Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(pin.isEmpty ? '–' : '●' * pin.length, style: const TextStyle(color: Colors.white, fontSize: 24, letterSpacing: 6))),
              for (final row in const ['123', '456', '789']) Row(mainAxisSize: MainAxisSize.min, children: [for (final d in row.split('')) key(d, () => _add(d))]),
              Row(mainAxisSize: MainAxisSize.min, children: [key('Fshi', _back, child: const Icon(LucideIcons.delete, color: Colors.white)), key('0', () => _add('0')), key('Hap', _enter, child: const Text('Hap', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)))]),
              const SizedBox(height: 14),
              TextButton(style: TextButton.styleFrom(foregroundColor: Colors.white), onPressed: busy ? null : () => run(session.logout), child: const Text('Dil dhe kyçu me fjalëkalim')),
            ]),
          ),
        ),
      ),
    );
  }
}
