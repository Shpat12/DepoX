import 'package:material_ui/material_ui.dart';

/// Ngjyrat e MarketetOS: jeshile e errët dhe e verdha e etiketës së çmimit.
class Pal extends ThemeExtension<Pal> {
  const Pal({required this.bg, required this.surface, required this.sunk, required this.ink, required this.muted, required this.line, required this.brand, required this.brandInk, required this.side, required this.bad, required this.badBg, required this.warn, required this.warnBg, required this.good, required this.goodBg});
  final Color bg, surface, sunk, ink, muted, line, brand, brandInk, side, bad, badBg, warn, warnBg, good, goodBg;
  static const tag = Color(0xffffd23f), tagInk = Color(0xff1b1a10);

  static const light = Pal(bg: Color(0xfff3f4f2), surface: Colors.white, sunk: Color(0xffeceeeb), ink: Color(0xff14201c), muted: Color(0xff5b6863), line: Color(0xffdcdfda), brand: Color(0xff0d4f40), brandInk: Colors.white, side: Color(0xff0d4f40),
      bad: Color(0xffb3261e), badBg: Color(0xfffdeceb), warn: Color(0xff7a4d00), warnBg: Color(0xfffff3d6), good: Color(0xff17693f), goodBg: Color(0xffe2f4e9));
  static const dark = Pal(bg: Color(0xff101413), surface: Color(0xff181e1c), sunk: Color(0xff222a27), ink: Color(0xffe9efec), muted: Color(0xff9aa8a2), line: Color(0xff2d3633), brand: Color(0xff3fae90), brandInk: Color(0xff06201a), side: Color(0xff0b2a23),
      bad: Color(0xffff8f85), badBg: Color(0xff3b1c1a), warn: Color(0xfff3c069), warnBg: Color(0xff37290f), good: Color(0xff6fd39c), goodBg: Color(0xff14301f));

  @override
  Pal copyWith() => this;
  @override
  Pal lerp(Pal? other, double t) => t < .5 ? this : other ?? this;
}

extension PalX on BuildContext {
  Pal get p => Theme.of(this).extension<Pal>()!;
  bool get phone => MediaQuery.sizeOf(this).width < 860;
}

ThemeData appTheme(Brightness b) {
  final p = b == Brightness.light ? Pal.light : Pal.dark;
  const r = BorderRadius.all(Radius.circular(10));
  OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(borderRadius: r, borderSide: BorderSide(color: c, width: w));
  final button = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(40, 44)),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 15)),
    shape: const WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: r)),
    textStyle: const WidgetStatePropertyAll(TextStyle(fontFamily: 'Inter', fontSize: 15, fontWeight: FontWeight.w600)),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
  final base = ThemeData(
    brightness: b,
    fontFamily: 'Inter',
    colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff0d4f40), brightness: b).copyWith(primary: p.brand, onPrimary: p.brandInk, surface: p.surface, onSurface: p.ink, error: p.bad, outline: p.line, onSurfaceVariant: p.muted),
    scaffoldBackgroundColor: p.bg,
    dividerColor: p.line,
    visualDensity: VisualDensity.standard,
    extensions: [p],
    textTheme: TextTheme(
      headlineSmall: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -.3, color: p.ink),
      bodyLarge: TextStyle(fontSize: 16, color: p.ink),
      titleMedium: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: p.ink),
      titleSmall: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.ink),
      bodyMedium: TextStyle(fontSize: 15, height: 1.4, color: p.ink),
      bodySmall: TextStyle(fontSize: 13, height: 1.35, color: p.muted),
    ),
    filledButtonTheme: FilledButtonThemeData(style: button),
    outlinedButtonTheme: OutlinedButtonThemeData(style: button.copyWith(foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? p.muted.withValues(alpha: .6) : p.ink), backgroundColor: WidgetStatePropertyAll(p.surface), side: WidgetStatePropertyAll(BorderSide(color: p.line)))),
    textButtonTheme: TextButtonThemeData(style: button),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true, filled: true, fillColor: p.surface, contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10), prefixIconConstraints: const BoxConstraints(minWidth: 42, minHeight: 42), suffixIconConstraints: const BoxConstraints(minWidth: 42, minHeight: 42),
      border: border(p.line), enabledBorder: border(p.line), disabledBorder: border(p.line), focusedBorder: border(p.brand, 2), errorBorder: border(p.bad), focusedErrorBorder: border(p.bad, 2),
      hintStyle: TextStyle(color: p.muted, fontWeight: FontWeight.w400),
    ),
    checkboxTheme: const CheckboxThemeData(visualDensity: VisualDensity.compact, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
  );
  // Hapësira shtesë e Material mes shkronjave nuk i duhet fontit Inter.
  TextStyle? tight(TextStyle? t) => t?.copyWith(letterSpacing: 0);
  final t = base.textTheme;
  return base.copyWith(textTheme: t.copyWith(bodyLarge: tight(t.bodyLarge), bodyMedium: tight(t.bodyMedium), bodySmall: tight(t.bodySmall), titleMedium: tight(t.titleMedium), titleSmall: tight(t.titleSmall), labelLarge: tight(t.labelLarge)));
}
