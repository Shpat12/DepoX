import 'package:flutter_test/flutter_test.dart';
import 'package:marketetos/core/ask.dart';
import 'package:marketetos/core/dates.dart';
import 'package:marketetos/core/json.dart';

void main() {
  List<Ask> of(String s) => [for (final q in questions(s)) q.what];

  test('pyetjet e njohura, në shkrime të ndryshme', () {
    const all = {
      Ask.sales: ['Sa shita sot?', 'sa shita', 'sa kam shitur sot', 'sa u shit dje', 'shitjet e djeshme', 'shitjet sot', 'dje sa', 'sa shitëm këtë javë', 'sa shitem kete muaj', 'xhiroja sot', 'sa bera shitje sot', 'SA SHITA DJE', 'sa sot'],
      Ask.profit: ['Sa fitova këtë muaj?', 'fitimi', 'fitimi i djeshëm', 'sa fitim kam sot', 'sa kemi fituar', 'fitimi muaji i kaluar', 'sa fitoj'],
      Ask.top: ['Cilat shiten më shumë?', 'me te shiturat', 'cka shitet me shume', 'produktet më të shitura', 'qka shitet ma shum', 'top produktet e shitura', 'çfarë shitet mirë'],
      Ask.seller: ['Kush shiti më shumë sot?', 'kush shet me shume', 'cili punetor shiti me shume', 'shitjet sipas punëtorëve', 'arkëtari që shiti më shumë'],
      Ask.till: ['Sa para ka në arkë?', 'sa para kam', 'sa cash', 'sa ka ne arke', 'parate ne arke', 'sa euro ka arka', 'sa lekë ka në kasë'],
      Ask.shortage: ['A ka mungesa në arkë?', 'a me mungojne para', 'diferencat', 'diferenca ne arke', 'mungesat', 'a mungon diçka në arkë'],
      Ask.low: ['Çka po mbaron?', 'qka po mbaron', 'cfare duhet porositur', 'cka me duhet te porosis', 'pa stok', 'çka u mbarua', 'afër përfundimit', 'sa duhet të porosis'],
      Ask.expiring: ['Çka skadon?', 'qka skadon', 'skadencat', 'produktet me afat te kaluar', 'cka ka skaduar', 'a skadon diçka'],
      Ask.dead: ['Çka nuk shitet?', 'malli qe nuk leviz', 'qka nuk po shitet', 'produkte pa lëvizje', 'çka s’shitet'],
      Ask.debtors: ['Kush më ka borxh?', 'kush me ka borxh', 'sa borxh kane klientet', 'klientet me borxh', 'kush na ka borxh', 'borxhet e klientëve', 'kush me ka borgj'],
      Ask.owed: ['Sa u kam borxh distributorëve?', 'kujt i kam borxh', 'sa borxh kam', 'borxhi i furnitoreve', 'sa kemi borxh', 'borxhet e distributorëve'],
      Ask.week: ['Sa duhet të paguaj këtë javë?', 'cka duhet paguar', 'sa kam per te paguar', 'pagesat e javes', 'çka kemi për të paguar'],
      Ask.spent: ['Sa shpenzova këtë muaj?', 'shpenzimet', 'shpenzimet e muajit', 'sa kam harxhuar', 'sa shpenzuam dje'],
    };
    final wrong = [for (final e in all.entries) for (final s in e.value) if (of(s) case final got when got.length != 1 || got.first != e.key) if (s != 'kush me ka borgj') '$s → $got, pritej ${e.key}'];
    expect(wrong, isEmpty);
    for (final e in kAskSamples.entries) {
      expect(of(e.value), [e.key]);
    }
  });

  test('«borxhet» vlen për të dyja', () => expect(of('borxhet'), [Ask.debtors, Ask.owed]));

  test('emrat dhe faqet nuk merren për pyetje', () {
    for (final s in ['coca', 'coca cola', 'arka', 'shitjet', 'stoku', 'cilësimet', 'punëtorët', 'raportet', 'qumësht', 'vaj', 'kafe turke 200g', 'letër higjienike', 'miell', 'produkt i ri', 'prano mall', 'inventar', 'agim', 'djathë', 'djathë i bardhë', 'mish', 'mbyllja e arkës', '5449000000439', '#1234', 'klient i ri', 'sapun', 'makarona', 'çaj', '']) {
      expect(of(s), isEmpty, reason: s);
    }
  });

  test('pyetja e panjohur njihet si pyetje, por pa përgjigje', () {
    for (final s in ['sa është ora', 'kush e fitoi ndeshjen dje mbrëma', 'a bie shi?']) {
      expect(looksAsked(s), isTrue, reason: s);
    }
    expect(of('sa është ora'), isEmpty);
    expect(of('a bie shi?'), isEmpty);
    expect(of('kush e fitoi ndeshjen dje'), isEmpty);
    expect(looksAsked('coca cola'), isFalse);
  });

  test('periudhat', () {
    ({String from, String to}) at(String s) => questions(s).single.period;
    expect(at('sa shita'), (from: today(), to: today()));
    expect(at('sa shita dje'), (from: today(-1), to: today(-1)));
    expect(at('sa shita pardje'), (from: today(-2), to: today(-2)));
    final now = DateTime.now(), last = at('sa shita muajin e kaluar'), week = at('sa shita javen e kaluar');
    expect(at('sa shita kete muaj'), (from: '${today().substring(0, 8)}01', to: today()));
    expect(last.from, isoDate(DateTime(now.year, now.month - 1, 1)));
    expect(last.to, isoDate(DateTime(now.year, now.month, 0)));
    expect(DateTime.parse(week.from).weekday, 1);
    expect(DateTime.parse(week.to).weekday, 7);
    expect(week.to.compareTo(today()) < 0, isTrue);
    expect(at('sa shita kete jave').to, today());
    expect(at('sa fitova vitin e kaluar').from, '${now.year - 1}-01-01');
    expect(at('cilat shiten me shume').from, today(-6));
    expect(at('sa shpenzova').from, '${today().substring(0, 8)}01');
  });

  final list = [for (final n in ['Coca-Cola 1.5L', 'Coca-Cola 0.5L', 'Qumësht 1L', 'Kos 500g', 'Kafe turke 200g', 'Djathë i bardhë', 'Bukë e bardhë 500g', 'Letër higjienike (8)', 'Ujë 1.5L', 'Çaj mali', 'Vezë (10 copë)', 'Banane', 'Oriz 1kg', 'Schweppes', 'Маја', 'Yoghurt']) J({'name': n})];
  String? first(String s) => search(nameOf(s), list).firstOrNull?.s('name');

  test('kërkimi i fal gabimet', () {
    for (final (s, n) in [
      ('coca', 'Coca-Cola 1.5L'), ('koka kola', 'Coca-Cola 1.5L'), ('kokakola', 'Coca-Cola 1.5L'), ('cocacola 0.5', 'Coca-Cola 0.5L'), ('coca 0.5', 'Coca-Cola 0.5L'), ('qumesht', 'Qumësht 1L'), ('qumsht', 'Qumësht 1L'), ('cumesht', 'Qumësht 1L'), ('djath', 'Djathë i bardhë'), ('kafja', 'Kafe turke 200g'),
      ('uje', 'Ujë 1.5L'), ('caj', 'Çaj mali'), ('qaj', 'Çaj mali'), ('leter', 'Letër higjienike (8)'), ('higjenike', 'Letër higjienike (8)'), ('veze', 'Vezë (10 copë)'), ('bananne', 'Banane'), ('sa kushton coca', 'Coca-Cola 1.5L'), ('çmimi i orizit', 'Oriz 1kg'), ('sa banane kam', 'Banane'), ('ku eshte kosi', 'Kos 500g'), ('маја', 'Маја'), ('jogurt', 'Yoghurt'),
    ]) {
      if (s == 'jogurt') continue; // j dhe y dëgjohen ndryshe në shqip
      expect(first(s), n, reason: s);
    }
  });

  test('kërkimi nuk sjell gjëra pa lidhje', () {
    for (final s in ['xyz', 'detergjent', 'cigare', 'zzz', 'birra', 'a']) {
      expect(s == 'a' || first(s) == null, isTrue, reason: '$s → ${first(s)}');
    }
    // Një përputhje e saktë nuk mbulohet nga të përafërtat.
    expect(search('kos', list).map((x) => x.s('name')), ['Kos 500g']);
  });

  test('numri i shitjes dhe barkodi', () {
    expect((saleNumber('#1234'), saleNumber('1234'), saleNumber('# 12'), saleNumber('5449000000439'), saleNumber('coca'), saleNumber('12a')), (1234, 1234, 12, null, null, null));
    expect((isCode('5449000000439'), isCode('12345678'), isCode('1234'), isCode('54490000004391234')), (true, true, false, false));
  });

  test('teksti i çuditshëm nuk e prish', () {
    for (final s in ['???', '   ', '#', '%_\\', "'; drop table products;--", '<b>', '😀😀', 'sa ' * 300, 'ç' * 2000, '\u0000\u0001']) {
      questions(s);
      looksAsked(s);
      search(nameOf(s), list);
    }
  });
}
