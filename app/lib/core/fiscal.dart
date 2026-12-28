import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:uuid/uuid.dart';

import 'api.dart' show Fail;
import 'dates.dart';
import 'json.dart';
import 'local.dart';
import 'money.dart';

/// Kuponi fiskal i Kosovës, sipas dokumentimit publik të ATK-së (github.com/fiskalizimi): protobuf, Base64, ECDSA P-256.
/// Kuponi nënshkruhet në arkë, sepse çelësi privat nuk lejohet të dalë prej saj dhe sepse shitja bëhet edhe pa internet.
const kSale = 1, kCancel = 2, kReturn = 3;
const _pay = {'cash': 1, 'till': 1, 'card': 2};

/* ── Protobuf ── */
class Proto {
  final _b = BytesBuilder();
  void _var(int v) {
    while (v > 127) {
      _b.addByte(v & 127 | 128);
      v >>= 7;
    }
    _b.addByte(v);
  }

  // Vlera zero dhe teksti bosh nuk shkruhen, si në proto3.
  void i(int f, int v) {
    if (v < 0) throw const Fail('Vlerë negative në kuponin fiskal.');
    if (v == 0) return;
    _var(f << 3);
    _var(v);
  }

  void s(int f, String v) {
    if (v.isNotEmpty) bytes(f, utf8.encode(v));
  }

  void bytes(int f, List<int> v) {
    _var(f << 3 | 2);
    _var(v.length);
    _b.add(v);
  }

  void f32(int f, double v) {
    if (v == 0) return;
    _var(f << 3 | 5);
    _b.add((ByteData(4)..setFloat32(0, v, Endian.little)).buffer.asUint8List());
  }

  Uint8List done() => _b.toBytes();
}

typedef FItem = ({String name, int price, String unit, double qty, int total, String rate, String type});
typedef FGroup = ({String rate, int net, int tax});

class Coupon {
  const Coupon({required this.nui, required this.no, required this.branch, required this.city, required this.operator, required this.pos, required this.app, required this.verification, required this.type, required this.time, required this.items, required this.payments, required this.groups, this.reference = 0, this.discount = 0});
  final int nui, no, branch, pos, app, type, time, reference, discount;
  final String city, operator, verification;
  final List<FItem> items;
  final List<(int, int)> payments;
  final List<FGroup> groups;
  int get tax => groups.fold(0, (a, g) => a + g.tax);
  int get net => groups.fold(0, (a, g) => a + g.net);
  int get total => net + tax;

  static Uint8List _group(FGroup g) => (Proto()..s(1, g.rate)..i(2, g.net)..i(3, g.tax)).done();

  Uint8List pos_() {
    final p = Proto()..i(1, nui)..i(2, no)..i(3, branch)..s(4, city)..s(5, operator)..i(6, pos)..i(7, app)..s(8, verification)..i(9, type)..i(10, time);
    for (final x in items) {
      p.bytes(11, (Proto()..s(1, x.name)..i(2, x.price)..s(3, x.unit)..f32(4, x.qty)..i(5, x.total)..s(6, x.rate)..s(7, x.type)).done());
    }
    for (final (t, a) in payments) {
      p.bytes(12, (Proto()..i(1, t)..i(2, a)).done());
    }
    p.i(13, total);
    for (final g in groups) {
      p.bytes(14, _group(g));
    }
    return (p..i(15, tax)..i(16, net)..i(17, reference)..i(19, discount)).done();
  }

  /// Pjesa që hyn në kodin QR dhe që qytetari e verifikon me telefon.
  Uint8List citizen() {
    final p = Proto()..i(1, nui)..i(2, no)..i(3, branch)..i(4, pos)..s(5, verification)..i(6, type)..i(7, time)..i(8, total);
    for (final g in groups) {
      p.bytes(9, _group(g));
    }
    return (p..i(10, tax)..i(11, net)).done();
  }
}

/* ── Çelësi dhe nënshkrimi ── */
final _curve = ECDomainParameters('prime256v1');
Uint8List _int(BigInt v, [int size = 32]) => Uint8List.fromList([for (var i = size - 1; i >= 0; i--) (v >> (8 * i)).toUnsigned(8).toInt()]);
BigInt _big(List<int> b) => b.fold(BigInt.zero, (a, x) => (a << 8) | BigInt.from(x));

List<int> _der(int tag, List<int> body) => [tag, if (body.length < 128) body.length else if (body.length < 256) ...[0x81, body.length] else ...[0x82, body.length >> 8, body.length & 255], ...body];
List<int> _seq(List<List<int>> l) => _der(0x30, [for (final x in l) ...x]);
List<int> _derInt(BigInt v) {
  final b = _int(v).skipWhile((x) => x == 0).toList();
  return _der(2, b.isEmpty ? [0] : b.first > 127 ? [0, ...b] : b);
}

const _ecKey = [0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01], _p256 = [0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07], _ecdsa256 = [0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02];
String _pem(String kind, List<int> der) {
  final b = base64Encode(der);
  return '-----BEGIN $kind-----\n${[for (var i = 0; i < b.length; i += 64) b.substring(i, min(i + 64, b.length))].join('\n')}\n-----END $kind-----\n';
}

class FiscalKey {
  FiscalKey(this.d);
  factory FiscalKey.of(String secret) => FiscalKey(_big(base64Decode(secret)));
  factory FiscalKey.create() {
    final r = Random.secure();
    while (true) {
      final d = _big([for (var i = 0; i < 32; i++) r.nextInt(256)]);
      if (d > BigInt.zero && d < _curve.n) return FiscalKey(d);
    }
  }
  final BigInt d;
  String get secret => base64Encode(_int(d));
  late final List<int> _spki = () {
    final q = (_curve.G * d)!;
    return _seq([_seq([_ecKey, _p256]), _der(3, [0, 4, ..._int(q.x!.toBigInteger()!), ..._int(q.y!.toBigInteger()!)])]);
  }();
  String get public => _pem('PUBLIC KEY', _spki);

  List<int> _sign(Uint8List data) {
    final s = (ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))..init(true, PrivateKeyParameter(ECPrivateKey(d, _curve)))).generateSignature(data) as ECSignature;
    return _seq([_derInt(s.r), _derInt(s.s)]);
  }

  /// Nënshkrimi në Base64 mbi tekstin Base64 të kuponit.
  String sign(String text) => base64Encode(_sign(ascii.encode(text)));

  /// Kërkesa për certifikatë që nënshkruan ATK-ja.
  String csr({required String business, required int nui, required int branch, required int pos}) {
    List<int> name(int last, int tag, String v) => _der(0x31, _seq([[0x06, 0x03, 0x55, 0x04, last], _der(tag, utf8.encode(v))]));
    final info = _seq([
      [2, 1, 0],
      _seq([name(6, 0x13, 'XK'), name(10, 0x0C, '$nui'), name(11, 0x0C, '$pos'), name(7, 0x0C, '$branch'), name(3, 0x0C, business)]),
      _spki,
      [0xA0, 0],
    ]);
    return _pem('CERTIFICATE REQUEST', _seq([info, _seq([_ecdsa256]), _der(3, [0, ..._sign(Uint8List.fromList(info))])]));
  }
}

/// Njësitë matëse sipas listës së ATK-së; ato që nuk janë aty dërgohen me emrin e tyre.
const _units = {'copë': 'CP', 'kg': 'KGN', 'g': 'GRM', 'l': 'LTR', 'pako': 'PK', 'm': 'LM', 'arkë': 'XBX', 'kuti': 'XBX', 'palë': 'PAL', 'set': 'SET', 'm2': 'MTS', 'm3': 'MTV', 'ton': 'TN'};
String unitCode(String unit) => _units[unit.trim().toLowerCase()] ?? unit;

/// Kategoritë e ATK-së që i duhen një marketi. «PM» është kodi i saj për miellin, edhe pse e njëjta shkronjë del edhe te pajisjet mjekësore.
const kKinds = {
  'AU': 'Artikuj ushqimorë', 'PJA': 'Pije joalkoolike', 'PAL': 'Pije alkoolike', 'DUH': 'Duhan', 'PP': 'Pemë dhe perime', 'MPM': 'Mish dhe produkte të mishit', 'PM': 'Produkte të miellit (bukë, byrek)',
  'KO': 'Kozmetikë', 'PS': 'Pajisje shtëpiake', 'PE': 'Pajisje elektronike', 'VM': 'Veshmbathje', 'PPP': 'Produkte të plastikës', 'PBS': 'Prodhimi bimor dhe shtazor (lule, ushqim për kafshë)', 'BM': 'Barna mjekësore',
  'MN': 'Materiale ndërtimore', 'SDG': 'Shtyp dhe dizajn grafik', 'UR': 'Ushqime restoranti', 'ST': 'Shërbime të tjera', 'TT': 'Të tjera',
};
final _guess = [
  (RegExp('duhan|cigar'), 'DUH'), (RegExp('(?<!jo)alkool|birr|ver[ëe](?![a-z])|raki|uiski|vodk'), 'PAL'), (RegExp('pije|l[ëe]ng|uj[ëe](?![a-z])|kafe|[çc]aj'), 'PJA'), (RegExp('pem[ëe]|perime|frut'), 'PP'), (RegExp('mish|sallam|suxhuk|pul[ëe]'), 'MPM'),
  (RegExp('buk[ëe]|miell|furr|byrek'), 'PM'), (RegExp('kozmetik|higjien|parfum|shampo'), 'KO'), (RegExp('ushqim|bulmet|qum[ëe]sht|djath|[ëe]mb[ëe]lsi|[çc]okoll|ngrir|konserv|vaj|sheqer|vez[ëe]|akullor'), 'AU'), (RegExp('veshje|rrob|k[ëe]puc'), 'VM'),
];

/// Kodi i kategorisë: ai që zgjodhi pronari, ose sipas emrit të saj.
String kindCode(String? chosen, String? category) => chosen ?? (category == null ? 'TT' : _guess.where((g) => g.$1.hasMatch(category.toLowerCase())).firstOrNull?.$2 ?? 'TT');

/// Norma e TVSH-së si shkronjë: A e liruar, C 0%, D 8%, E 18%.
String rateLetter(double rate, {required bool registered}) => !registered
    ? 'A'
    : switch (rate) { 0 => 'C', 8 => 'D', 18 => 'E', _ => throw Fail('TVSH ${qty(rate)}% nuk pranohet në kuponin fiskal. Lejohen 0%, 8% dhe 18%.') };

enum FiscalState { off, missing, ready }

/// Gjendja fiskale e arkave të kësaj pajisjeje: çelësi, numrat dhe kuponi i radhës.
class Fiscal {
  Fiscal(this.local) {
    // Versioni i mëparshëm e ruante çelësin e nënshkrimit të hapur.
    for (final r in local.db.select("select k, v from kv where k like 'fiscal:%'")) {
      final d = J.of(jsonDecode(r['v'] as String));
      if (d.has('secret')) local.setJson(r['k'] as String, {...d.m, 'sealed': local.vault.sealText(d.s('secret'))}..remove('secret'));
    }
  }
  final Local local;
  static String _k(String register) => 'fiscal:$register';
  J? device(String register) => local.json(_k(register)) == null ? null : J.of(local.json(_k(register)));

  /// [reg]: arka siç e njeh serveri. Nëse një pajisje tjetër e ka marrë vendin, ose arka duhet regjistruar përsëri, kjo nuk lëshon më kuponë.
  FiscalState state(J business, String? register, {J? reg}) {
    final mode = business.sn('fiscalMode') ?? 'off';
    if (mode == 'off') return FiscalState.off;
    final d = register == null ? null : device(register);
    return d == null || d.s('mode') != mode || !d.has('serial') || (reg != null && reg.m.containsKey('fiscalKey') && reg.sn('fiscalKey') != d.s('public')) ? FiscalState.missing : FiscalState.ready;
  }

  /// Arka fiskale e kësaj pajisjeje në një pikë; null kur pajisja nuk është e regjistruar aty.
  String? registerIn(J business, String store) {
    final c = local.catalog(store), all = c == null ? const <J>[] : J.of(c).l('registers'), id = local.get('register:$store');
    final r = all.where((r) => r.s('id') == id).firstOrNull ?? (all.length == 1 ? all.first : null);
    return r != null && state(business, r.s('id'), reg: r) == FiscalState.ready ? r.s('id') : null;
  }

  /// [serial] jepet nga serveri për çdo regjistrim; [today] janë kuponët që kjo arkë ka lëshuar sot nga një pajisje tjetër.
  void save(String register, {required String mode, required FiscalKey key, required int nui, required int branch, required int pos, required int app, required String city, required int serial, int today = 0, required DateTime at, String? certificate}) =>
      local.setJson(_k(register), {'mode': mode, 'sealed': local.vault.sealText(key.secret), 'public': key.public, 'nui': nui, 'branch': branch, 'pos': pos, 'app': app, 'city': city, 'serial': serial, 'seq': 0, 'day': isoDate(at), 'dayNo': today, 'certificate': certificate});

  /// Një artikull del në një rresht të vetëm: peshimet e të njëjtit mall mblidhen.
  static List<J> grouped(List<J> items) {
    final out = <String, J>{};
    for (final i in items) {
      final k = '${i.sn('productId') ?? i.s('name')}|${i.n('unitPrice')}|${i.n('vatRate')}', old = out[k];
      out[k] = old == null ? i : J({...old.m, 'qty': round3(old.n('qty') + i.n('qty')), for (final f in ['total', 'discount', 'vat', 'returnedQty']) if (old.has(f) || i.has(f)) f: f == 'returnedQty' ? round3(old.n(f) + i.n(f)) : euro(cents(old.n(f)) + cents(i.n(f)))});
    }
    return [...out.values];
  }

  /// Krijon dhe nënshkruan kuponin. [items]: productId, name, unit, qty, unitPrice, discount, total, vatRate, category, fiscalCode. [printed]: del menjëherë në letër.
  /// Për kthimet, [items] kanë edhe «vat»: pjesën e TVSH-së që kthehet.
  Map<String, dynamic> issue(String register, int type, {required List<J> items, required List<J> payments, required String operator, required bool registered, required DateTime at, int reference = 0, bool printed = true}) {
    items = grouped(items);
    final d = device(register)!;
    if (type != kSale && reference == 0) throw const Fail('Shitja origjinale nuk ka numër kuponi fiskal.');
    final sums = <String, ({int gross, int tax, double rate})>{};
    final lines = <FItem>[];
    for (final i in items) {
      final rate = registered ? i.n('vatRate') : 0.0, letter = rateLetter(rate, registered: registered), total = cents(i.n('total')), old = sums[letter];
      sums[letter] = (gross: (old?.gross ?? 0) + total, tax: (old?.tax ?? 0) + (i.has('vat') ? cents(i.n('vat')) : 0), rate: rate);
      lines.add((name: i.s('name'), price: (i.n('unitPrice') * 10000).round(), unit: unitCode(i.s('unit')), qty: i.n('qty'), total: total, rate: letter, type: kindCode(i.sn('fiscalCode'), i.sn('category'))));
    }
    final byLine = items.every((i) => i.has('vat'));
    final groups = <FGroup>[
      for (final e in (sums.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
        () {
          final tax = byLine ? e.value.tax : vatIn(e.value.gross, e.value.rate);
          return (rate: e.key, net: e.value.gross - tax, tax: tax);
        }(),
    ];
    final seq = d.i('seq') + 1, day = isoDate(at.toLocal()), dayNo = d.s('day') == day ? d.i('dayNo') + 1 : 1;
    final c = Coupon(
      nui: d.i('nui'), no: number(d.i('serial'), seq), branch: d.i('branch'), city: d.s('city'), operator: operator, pos: d.i('pos'), app: d.i('app'), verification: const Uuid().v4().replaceAll('-', '').substring(0, 16).toUpperCase(),
      type: type, time: at.millisecondsSinceEpoch ~/ 1000, items: lines, groups: groups, reference: reference, discount: items.fold(0, (a, i) => a + cents(i.n('discount'))),
      payments: [for (final p in payments) if (p.n('amount') > 0) (_pay[p.s('method')] ?? 6, cents(p.n('amount')))],
    );
    final secret = local.vault.openText(d.s('sealed'));
    if (secret == null) throw const Fail('Çelësi fiskal i kësaj arke nuk hapet. Regjistrojeni përsëri arkën te Cilësimet.');
    final key = FiscalKey.of(secret), details = base64Encode(c.pos_()), citizen = base64Encode(c.citizen()), signature = key.sign(details), qr = '$citizen|${key.sign(citizen)}';
    // Numri shpenzohet para se kuponi të përdoret: më mirë një vrimë në numërim sesa dy kuponë me të njëjtin numër.
    local.setJson(_k(register), {...d.m, 'seq': seq, 'day': day, 'dayNo': dayNo});
    return {
      'id': const Uuid().v4(), 'registerId': register, 'type': type, 'no': c.no, 'reference': reference, 'verificationNo': c.verification, 'total': euro(c.total), 'vat': euro(c.tax), 'mode': d.s('mode'),
      'issuedAt': at.toUtc().toIso8601String(), 'details': details, 'signature': signature, 'qr': qr, 'dayNo': dayNo, 'branch': d.i('branch'), 'pos': d.i('pos'), 'printed': printed,
    };
  }

  /// Numri i kuponit është i vetëm në krejt biznesin edhe kur arkat punojnë pa internet: numri i regjistrimit dhe radha, p.sh. 1000000321.
  static int number(int serial, int seq) => serial * 1000000000 + seq;
}
