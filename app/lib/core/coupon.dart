import 'dart:async';

import 'package:flutter/foundation.dart';

import '../main.dart' show printer;
import 'api.dart';
import 'fiscal.dart';
import 'json.dart';
import 'session.dart';

/// Sa kuponë të kësaj pike presin te serveri, sa i refuzoi ATK-ja, dhe a po përgjigjet ajo.
typedef Net = ({int waiting, int refused, bool down});
final fiscalNet = ValueNotifier<Net>((waiting: 0, refused: 0, down: false));

void _net(J r) => fiscalNet.value = (waiting: r.i('waiting'), refused: r.i('refused'), down: r.b('down'));

/// Kuponët që ende nuk kanë dalë as nga kjo pajisje.
int couponsHere() => offline.of(session.businessId).where((i) => i.payload['fiscal'] != null).length;

/// Kërkon nga serveri ta dërgojë kuponin tani dhe pret çka thotë ATK-ja. Pa përgjigje: «pending», dhe kuponi printohet «OFFLINE».
Future<J> sendCoupon(String id) async {
  try {
    final r = J.of(await api.call('/fiscal/coupons/$id/send', method: 'POST'));
    _net(r);
    return r;
  } on ApiError catch (e) {
    return e.status == 404 ? J({'status': 'failed', 'error': 'Serveri nuk e ruajti kuponin, sepse numri i tij është përdorur më parë.'}) : J({'status': 'pending', 'offline': true});
  } on NetworkError {
    return J({'status': 'pending', 'offline': true});
  }
}

Future<void> lookCoupons(String store) async {
  try {
    _net(J.of(await api.call('/fiscal/waiting?storeId=$store')));
  } catch (_) {
    // Pa server mbetet gjendja e fundit; shiriti «OFFLINE» del vetë.
  }
}

/// Kuponët që dolën nga kjo pajisje: lista e shitjeve mund të lexohet para se serveri ta marrë vesh.
final _out = <String>{};

/// A ka dalë origjinali? Çka di kjo pajisje dhe çka pret në radhën e saj vlen më shumë se përgjigjja e serverit.
bool couponPrinted(J c) {
  if (_out.contains(c.s('id'))) return true;
  final wait = offline.of(session.businessId).where((i) => i.path == '/fiscal/coupons/${c.s('id')}/printed').lastOrNull;
  return wait == null ? c.b('printed') : wait.payload['printed'] == true;
}

/// Printon kuponin: herën e parë origjinalin, pastaj «KOPJE E KUPONIT». [first]: sapo u lëshua dhe del menjëherë.
/// [coupon] ndryshohet: mban mend që u printua.
Future<void> printCoupon(J sale, J coupon, {J? back, bool first = false, bool drawer = false}) async {
  if (coupon.s('status') == 'failed') throw const Fail('ATK-ja nuk e ka pranuar këtë kupon, prandaj nuk printohet.');
  final original = first || !couponPrinted(coupon), store = storeOf(sale);
  final lines = await printer.couponPaper(sale, coupon, session.business, store, copy: !original, back: back);
  coupon.m['printed'] = true;
  _out.add(coupon.s('id'));
  // Serveri duhet ta dijë, që edhe nga «Shitjet» ose nga një pajisje tjetër të dalë origjinali a kopja e duhur. Pa internet pret në radhë, pas shitjes.
  Future<void> tell(bool done) => session.act(done ? 'Kuponi u printua' : 'Kuponi nuk doli nga printeri', '/fiscal/coupons/${coupon.s('id')}/printed', {'printed': done}).then<void>((_) {}, onError: (_) {}).timeout(const Duration(seconds: 3), onTimeout: () {});
  try {
    await printer.lines(lines, 'Kuponi fiskal', drawer: drawer);
  } catch (_) {
    if (original) {
      coupon.m['printed'] = false; // letra nuk doli: herën tjetër është ende origjinali
      _out.remove(coupon.s('id'));
    }
    if (first) unawaited(tell(false));
    rethrow;
  }
  if (original && !first) await tell(true);
}

J? storeOf(J sale) => session.stores.where((x) => x.s('id') == sale.s('storeId')).firstOrNull ?? session.store;

/// A ka vlerë sot ky kupon: i vërteti gjithmonë, ai i provës ose i ushtrimit vetëm sa zgjat ajo gjendje.
bool couponCounts(J c) => c.s('mode') == 'live' || c.s('mode') == session.business.s('fiscalMode');

/// Kuponi i shitjes që ATK-ja e ka marrë ose do ta marrë.
J? soldCoupon(J sale) => sale.has('fiscal') ? sale.j('fiscal') : sale.l('coupons').where((c) => c.i('type') == kSale).firstOrNull;

/// Punëtori në kupon: numri dhe emri.
String operatorId() => [if (session.me.sn('staffNo') case final n?) n.padLeft(2, '0'), session.me.s('name')].join(' ');
