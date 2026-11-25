// Токены дизайна. Источник — design/flutter/tokens.json (он снят с прототипа design/index.html).
// Цвета берутся из контекста: context.c.ink и т. д. (см. AppColors).
import 'package:flutter/widgets.dart';

class AppColors {
  const AppColors({
    required this.dark,
    required this.ink, required this.ink2, required this.ink3,
    required this.paper, required this.card, required this.line,
    required this.blue, required this.blueInk, required this.blueSoft,
    required this.lec, required this.sem, required this.prac, required this.lab, required this.exam,
    required this.ok, required this.okSoft, required this.warn, required this.warnSoft,
    required this.bad, required this.badSoft,
    required this.nowCard, required this.primaryButton,
  });

  final bool dark;
  final Color ink, ink2, ink3, paper, card, line;
  final Color blue, blueInk, blueSoft;
  final Color lec, sem, prac, lab, exam;
  final Color ok, okSoft, warn, warnSoft, bad, badSoft;
  final Color nowCard, primaryButton;

  static const now = Color(0xFFFFB938);
  static const nowInk = Color(0xFF4A3000);
  static const liveTag = Color(0xFFE8A200);
  static const liveTagInk = Color(0xFF3A2600);
  static const splash = Color(0xFF0B1B3A);
  static const avatar = [Color(0xFF1F4FD8), Color(0xFFB8321F), Color(0xFF0E8F8A), Color(0xFF7A4FD8), Color(0xFFC0266D), Color(0xFF3F4A5C)];

  /// Сплошная заливка контрастных кнопок и выделений (кнопка «Добавить», выбранный день, тост, чипы):
  /// в светлой теме — тёмная (графит), в тёмной — молочная, как карточки светлой темы, а не голубовато-белая.
  Color get solid => dark ? const Color(0xFFF9FAFB) : ink;
  /// Текст и значки на заливке solid.
  Color get onSolid => dark ? const Color(0xFF1E2A3D) : paper;

  /// Текст «акцентного» цвета: в светлой теме сам акцент, в тёмной — светлый вариант.
  Color get accentText => dark ? blueInk : blue;

  // Один и тот же набор — один и тот же объект: тогда AppColorsScope не будит всё дерево
  // при каждом обновлении данных (сравнение по ссылке), а только при смене темы или иконки.
  static final _cache = <String, AppColors>{};
  /// Цвета типов занятий для тёмной плашки выбранного дня: берём из противоположной темы (там они контрастнее).
  Color kindOn(int i, {bool inverse = false}) {
    final k = inverse ? AppColors.of(!dark, 'classic') : this;
    return [k.lec, k.sem, k.prac, k.lab, k.exam][i];
  }

  static AppColors of(bool dark, String accent) => _cache.putIfAbsent('$dark$accent', () => _make(dark, accent));
  static AppColors _make(bool dark, String accent) {
    final a = (accents[accent] ?? accents['classic']!)[dark ? 1 : 0];
    return dark
        ? AppColors(
            dark: true,
            ink: const Color(0xFFEAF0FF), ink2: const Color(0xFFAEB9D6), ink3: const Color(0xFF8A96B6),
            paper: const Color(0xFF0A1224), card: const Color(0xFF121D38), line: const Color(0xFF22304F),
            blue: a[0], blueInk: a[1], blueSoft: a[2],
            lec: const Color(0xFF6E93FF), sem: const Color(0xFF3FD0C9), prac: const Color(0xFFFF9F5A),
            lab: const Color(0xFFFF8FC0), exam: const Color(0xFFFF8A84),
            ok: const Color(0xFF4ED391), okSoft: const Color(0xFF10301F),
            warn: const Color(0xFFFFC25C), warnSoft: const Color(0xFF3A2A08),
            bad: const Color(0xFFFF8A84), badSoft: const Color(0xFF40181A),
            nowCard: const Color(0xFF1B3FB4), primaryButton: accent == 'classic' ? const Color(0xFF2F57D6) : a[0],
          )
        : AppColors(
            dark: false,
            // светлая тема приглушена (2026-11-24, «не так броско»): без чисто белого, фон чуть серее,
            // текст графитовый вместо почти чёрного, цвета менее насыщенные; контраст текста не ниже 4,5
            ink: const Color(0xFF1E2A3D), ink2: const Color(0xFF505C70), ink3: const Color(0xFF7A8496),
            paper: const Color(0xFFEDF0F4), card: const Color(0xFFF9FAFB), line: const Color(0xFFDDE2EA),
            blue: a[0], blueInk: a[1], blueSoft: a[2],
            lec: const Color(0xFF3A5BC0), sem: const Color(0xFF2A8580), prac: const Color(0xFFC8661F),
            lab: const Color(0xFFAE4A7D), exam: const Color(0xFFB4443F),
            ok: const Color(0xFF2B7A55), okSoft: const Color(0xFFE2EFE7),
            warn: const Color(0xFF94621A), warnSoft: const Color(0xFFF6ECD9),
            bad: const Color(0xFFB4443F), badSoft: const Color(0xFFF6E3E1),
            nowCard: a[0], primaryButton: a[0],
          );
  }

  /// Акцент под иконку приложения: [светлая, тёмная] × [blue, blueInk, blueSoft].
  /// Цвета типов занятий акцент не меняет.
  static const accents = <String, List<List<Color>>>{
    'classic': [[Color(0xFF3A5BC0), Color(0xFF233C86), Color(0xFFE2E7F5)], [Color(0xFF6E93FF), Color(0xFFBCD0FF), Color(0xFF17264F)]],
    'china': [[Color(0xFFB8321F), Color(0xFF6E1A0F), Color(0xFFFBE7E2)], [Color(0xFFE8553C), Color(0xFFFFC9BE), Color(0xFF3D1712)]],
    'gzhel': [[Color(0xFF1E4DB7), Color(0xFF0F2A75), Color(0xFFE3EBFB)], [Color(0xFF5F86F0), Color(0xFFC6D6FF), Color(0xFF15254D)]],
    'night': [[Color(0xFF2E3F86), Color(0xFF141E47), Color(0xFFE4E8F5)], [Color(0xFF7C8BE0), Color(0xFFD6DCFA), Color(0xFF1C2347)]],
    'neon': [[Color(0xFFC0266D), Color(0xFF6D0F3C), Color(0xFFFCE4EF)], [Color(0xFFE0479A), Color(0xFFFFC2E0), Color(0xFF3A1129)]],
    'mono': [[Color(0xFF3F4A5C), Color(0xFF1B2230), Color(0xFFE7EAF0)], [Color(0xFF8A94A6), Color(0xFFE6EAF0), Color(0xFF262C37)]],
  };

  static AppColors lerp(AppColors a, AppColors b, double t) {
    if (t >= 1 || identical(a, b)) return b;
    if (t <= 0) return a;
    Color l(Color x, Color y) => Color.lerp(x, y, t)!;
    return AppColors(
      dark: t < .5 ? a.dark : b.dark,
      ink: l(a.ink, b.ink), ink2: l(a.ink2, b.ink2), ink3: l(a.ink3, b.ink3),
      paper: l(a.paper, b.paper), card: l(a.card, b.card), line: l(a.line, b.line),
      blue: l(a.blue, b.blue), blueInk: l(a.blueInk, b.blueInk), blueSoft: l(a.blueSoft, b.blueSoft),
      lec: l(a.lec, b.lec), sem: l(a.sem, b.sem), prac: l(a.prac, b.prac), lab: l(a.lab, b.lab), exam: l(a.exam, b.exam),
      ok: l(a.ok, b.ok), okSoft: l(a.okSoft, b.okSoft), warn: l(a.warn, b.warn), warnSoft: l(a.warnSoft, b.warnSoft),
      bad: l(a.bad, b.bad), badSoft: l(a.badSoft, b.badSoft),
      nowCard: l(a.nowCard, b.nowCard), primaryButton: l(a.primaryButton, b.primaryButton),
    );
  }
}

/// Радиусы, отступы, длительности и пороги жестов (tokens.json: radius, space, motion, gesture).
class T {
  static const rLg = 22.0, rMd = 14.0, rSm = 10.0;
  static const screenX = 16.0;
  static const ease = Cubic(.2, .8, .2, 1);
  static const easeSwipe = Cubic(.25, .8, .25, 1);
  static const pressMin = Duration(milliseconds: 140);
  static const tabSwitch = Duration(milliseconds: 260);
  static const panelClose = Duration(milliseconds: 340);
  static const springBack = Duration(milliseconds: 300);
  static const themeFade = Duration(milliseconds: 350);
  static const swipeStart = 14.0, swipeRatio = 1.6, panelClosePart = .35, sheetClosePart = .25, dayPagePart = .25;
  static const flickV = .65, flickMin = 90.0; // px/мс и px
  static const pullLimit = 70.0, pullMax = 120.0;
}

class AppColorsScope extends InheritedWidget {
  const AppColorsScope({super.key, required this.colors, required super.child});
  final AppColors colors;
  @override
  bool updateShouldNotify(AppColorsScope old) => old.colors != colors;
}

extension AppColorsX on BuildContext {
  AppColors get c => dependOnInheritedWidgetOfExactType<AppColorsScope>()!.colors;
}

/// Тексты. Шрифты переменные — насыщенность задаём и FontWeight, и осью wght.
class Fonts {
  static TextStyle sans(double size, {int w = 400, Color? color, double? height, double? spacing}) => TextStyle(
        fontFamily: 'Golos', fontSize: size, color: color, height: height, letterSpacing: spacing,
        fontWeight: FontWeight.values[(w ~/ 100) - 1], fontVariations: [FontVariation('wght', w.toDouble())],
        fontFeatures: const [FontFeature.tabularFigures()]);
  static TextStyle serif(double size, {int w = 700, Color? color, double? height, double? spacing}) => TextStyle(
        fontFamily: 'SourceSerif', fontSize: size, color: color, height: height, letterSpacing: spacing,
        fontWeight: FontWeight.values[(w ~/ 100) - 1], fontVariations: [FontVariation('wght', w.toDouble())],
        fontFeatures: const [FontFeature.tabularFigures()]);
}
