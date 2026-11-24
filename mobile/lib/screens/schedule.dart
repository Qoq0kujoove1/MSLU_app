// «Пары»: день, неделя, месяц (docs/app-spec.md, раздел 6).
// Свайп вправо — предыдущий день/неделя; вперёд — стрелкой или полосой дней.
import 'package:flutter/widgets.dart';

import '../core/perf.dart';
import '../core/time.dart';
import '../data/buildings.dart';
import '../theme/tokens.dart';
import '../ui/lessons.dart';
import '../ui/shell.dart';
import '../ui/widgets.dart';
import 'home.dart';

class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key});
  /// День, который открыть при входе в раздел (быстрое действие «Завтра»).
  static String? openDay;
  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  String mode = 'day';
  late String day = ScheduleScreen.openDay ?? todayKey();
  int _dir = 0;
  int _gen = 0;

  @override
  void initState() { super.initState(); ScheduleScreen.openDay = null; }

  void _set(String d, {int dir = 0, String? m}) {
    if (weekdayIdx(d) == 6 && (m ?? mode) == 'day') d = addDays(d, dir < 0 ? -1 : 1); // воскресенье пропускаем
    setState(() { day = d; _dir = dir; _gen++; if (m != null) mode = m; });
    final app = context.appRead;
    app.viewDay = d;
    final (from, to) = app.wantRange();
    if (app.lessons.isEmpty || d.compareTo(from) < 0 || d.compareTo(to) > 0) app.refresh(); // вне загруженного окна
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app, c = context.c, tk = todayKey();
    final wn = academicWeek(day), mon = mondayOf(day);
    final head = TitleHeader('Расписание', sub: '${app.me?.semester ?? ''} семестр · $wn неделя, ${wn.isEven ? 'чётная' : 'нечётная'}');
    final seg = Seg(items: const [('day', 'День'), ('week', 'Неделя'), ('month', 'Месяц')], value: mode, onChanged: (m) => _set(day, m: m));
    // точки дня — по одной на пару, цветом типа занятия (лекция, семинар, практика, лабораторная, экзамен)
    List<int> dots(String k) => [for (final l in app.on(k)) if (!l.off) l.kind.index];

    Widget arrows(String label, VoidCallback prev, VoidCallback next, String what) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(children: [
            _SmallBtn(icon: 'back', label: 'Предыдущ$what', onTap: prev),
            Expanded(child: Text(label, textAlign: TextAlign.center, style: Fonts.sans(14, w: 600, color: c.ink))),
            _SmallBtn(icon: 'chev', label: 'Следующ$what', onTap: next),
          ]),
        );

    final List<Widget> body;
    if (app.pending && app.lessons.isEmpty) {
      body = [const _Skeleton()];
    } else if (mode == 'month') {
      final first = firstOfMonth(day), last = lastOfMonth(day);
      final cells = <Widget>[for (var i = 0; i < weekdayIdx(first); i++) const SizedBox()];
      for (var k = first; k.compareTo(last) <= 0; k = addDays(k, 1)) {
        final kk = k, sel = k == day, isT = k == tk;
        cells.add(Press(
          scale: .94,
          label: '${dayNum(k)} ${months[monthIdx(k)]}, пар: ${dots(k).length}',
          onTap: () => _set(kk, m: 'day'),
          child: Container(
            decoration: BoxDecoration(color: sel ? c.ink : c.card, borderRadius: BorderRadius.circular(T.rSm),
                border: Border.all(color: sel ? c.ink : isT ? c.blue : c.line, width: isT && !sel ? 2 : 1)),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text('${dayNum(k)}', style: Fonts.sans(15, w: 600, color: sel ? c.paper : c.ink)),
              const SizedBox(height: 3),
              _Dots(dots(k), sel: sel, size: 4),
            ]),
          ),
        ));
      }
      body = [
        arrows('${monthsN[monthIdx(day)]} ${day.substring(0, 4)}', () => _set(addMonths(day, -1), dir: -1), () => _set(addMonths(day, 1), dir: 1), 'ий месяц'),
        GridView.count(
          crossAxisCount: 7, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 4, crossAxisSpacing: 4, childAspectRatio: 1 / 1.05,
          children: [for (final w in ws) Center(child: Text(w, style: Fonts.sans(12, w: 500, color: c.ink3))), ...cells],
        ),
        const KindLegend(),
        Hint('Нажмите на число, чтобы открыть день.', pad: const EdgeInsets.fromLTRB(2, 8, 2, 0)),
      ];
    } else {
      final nav = arrows(rangeLabel(mon, addDays(mon, 5)), () => _set(addDays(day, -7), dir: -1), () => _set(addDays(day, 7), dir: 1), 'ая неделя');
      if (mode == 'week') {
        body = [
          nav,
          for (var i = 0; i < 6; i++) () {
            final k = addDays(mon, i), les = app.on(k);
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 14, 2, 8),
                child: Row(children: [
                  Text('${ws[i]}, ${dayNum(k)}', style: Fonts.sans(15, w: 700, color: c.ink)),
                  if (k == tk) ...[const SizedBox(width: 8), const Chip2('сегодня')],
                ]),
              ),
              les.isEmpty ? const NoLessons('Пар нет') : Timeline(les),
            ]);
          }(),
        ];
      } else {
        final les = app.on(day);
        final places = <String>{for (final l in les.where((l) => !l.off)) l.remote ? 'remote' : (l.b ?? l.buildingRaw)};
        body = [
          nav,
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(children: [
              for (var i = 0; i < 6; i++) () {
                final k = addDays(mon, i), sel = k == day, isT = k == tk;
                return Expanded(
                  child: Press(
                    scale: .94,
                    label: dayLabel(k),
                    onTap: () => _set(k, dir: k.compareTo(day)),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      padding: const EdgeInsets.fromLTRB(0, 8, 0, 9),
                      decoration: BoxDecoration(color: sel ? c.ink : c.card, borderRadius: BorderRadius.circular(T.rSm), border: Border.all(color: sel ? c.ink : c.line)),
                      child: Column(children: [
                        Text(ws[i], style: Fonts.sans(12, w: 500, color: sel ? c.paper.withValues(alpha: .75) : c.ink3)),
                        const SizedBox(height: 3),
                        Text('${dayNum(k)}', style: Fonts.sans(17, w: 600, color: sel ? c.paper : isT ? c.blue : c.ink)),
                        const SizedBox(height: 3),
                        _Dots(dots(k), sel: sel, size: 5),
                      ]),
                    ),
                  ),
                );
              }(),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              Chip2(dayLabel(day)),
              for (final p in places) Chip2(p == 'remote' ? 'Дистанционно' : buildingName(p, p), icon: p == 'remote' ? 'link' : 'pin'),
            ]),
          ),
          les.isEmpty ? NoLessons(weekdayIdx(day) == 6 ? 'Выходной.' : 'Свободный день.', title: 'Пар нет') : Timeline(les),
        ];
      }
    }

    return _DaySwipe(
      enabled: mode != 'month',
      label: () => mode == 'week' ? 'Прошлая неделя' : '${dayNum(_prevDay())} ${months[monthIdx(_prevDay())]}',
      onBack: () => _set(mode == 'week' ? addDays(day, -7) : _prevDay(), dir: -1),
      child: ScreenScroll(children: [
        head, seg,
        _SoftIn(key: ValueKey('$mode$_gen'), dir: _dir, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body)),
      ]),
    );
  }

  String _prevDay() { var k = addDays(day, -1); if (weekdayIdx(k) == 6) k = addDays(k, -1); return k; }
}

class _SmallBtn extends StatelessWidget {
  const _SmallBtn({required this.icon, required this.label, required this.onTap});
  final String icon, label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Press(
      label: label, onTap: onTap,
      child: Container(width: 36, height: 36, alignment: Alignment.center,
          decoration: BoxDecoration(color: c.card, shape: BoxShape.circle, border: Border.all(color: c.line)), child: Ic(icon, size: 18, color: c.ink)),
    );
  }
}

/// Точки пар дня цветом типа занятия. До 4 — крупные; 5–7 — мельче и плотнее, чтобы влезли в ячейку;
/// больше 7 — первые 6 и «+».
class _Dots extends StatelessWidget {
  const _Dots(this.kinds, {required this.sel, required this.size});
  final List<int> kinds;
  final bool sel;
  final double size;
  @override
  Widget build(BuildContext context) {
    final c = context.c, many = kinds.length > 4, d = many ? size * .8 : size, gap = many ? d * .45 : d * .6;
    final shown = kinds.length > 7 ? kinds.take(6).toList() : kinds;
    return SizedBox(
      height: size,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final k in shown)
          Container(width: d, height: d, margin: EdgeInsets.symmetric(horizontal: gap / 2),
              decoration: BoxDecoration(color: c.kindOn(k, inverse: sel), shape: BoxShape.circle)),
        if (kinds.length > 7) Text('+', style: Fonts.sans(size * 2, w: 700, color: sel ? c.paper : c.ink3, height: .5)),
      ]),
    );
  }
}

/// Обозначения цветов типов занятий (под месяцем).
class KindLegend extends StatelessWidget {
  const KindLegend({super.key});
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    Widget item(int i, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: c.kindOn(i), shape: BoxShape.circle)),
          const SizedBox(width: 5),
          Text(t, style: Fonts.sans(12.5, w: 500, color: c.ink2)),
        ]);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 12, 2, 0),
      child: Wrap(spacing: 12, runSpacing: 6, children: [item(0, 'Лекция'), item(1, 'Семинар'), item(2, 'Практика'), item(3, 'Лабораторная'), item(4, 'Экзамен')]),
    );
  }
}

/// Листание: въезжает со стороны листания на 22 px, шапка и переключатели стоят на месте.
class _SoftIn extends StatefulWidget {
  const _SoftIn({super.key, required this.child, required this.dir});
  final Widget child;
  final int dir;
  @override
  State<_SoftIn> createState() => _SoftInState();
}

class _SoftInState extends State<_SoftIn> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 300));
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) { _a.value = 1; } else if (_a.value == 0 && !_a.isAnimating) { _a.forward(); }
  }
  @override
  void dispose() { _t.dispose(); _a.dispose(); super.dispose(); }
  late final _t = CurvedAnimation(parent: _a, curve: T.ease);
  @override
  Widget build(BuildContext context) =>
      FadeSlide(t: _t, from: Offset(widget.dir.sign * 22.0, widget.dir == 0 ? 8 : 0), child: widget.child);
}

/// Свайп вправо — предыдущий день. Подсказка у края с датой, на четверти ширины — цветная + вибрация.
class _DaySwipe extends StatefulWidget {
  const _DaySwipe({required this.child, required this.enabled, required this.label, required this.onBack});
  final Widget child;
  final bool enabled;
  final String Function() label;
  final VoidCallback onBack;
  @override
  State<_DaySwipe> createState() => _DaySwipeState();
}

class _DaySwipeState extends State<_DaySwipe> {
  Offset? _p0;
  String? _axis;
  double _dx = 0;
  bool _armed = false;
  DateTime _t0 = DateTime.now(), _lastScroll = DateTime(2000);

  void _end(bool cancel) {
    if (_axis == 'x') {
      final ms = DateTime.now().difference(_t0).inMilliseconds.clamp(1, 1 << 30);
      final go = !cancel && (_armed || (_dx / ms > T.flickV && _dx > T.flickMin));
      if (go) { if (!_armed) haptic(); widget.onBack(); }
    }
    setState(() { _p0 = null; _axis = null; _dx = 0; _armed = false; });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c, w = MediaQuery.sizeOf(context).width;
    final p = (_dx / (w * T.dayPagePart)).clamp(0.0, 1.0);
    return Listener(
      onPointerDown: (e) {
        if (!widget.enabled || DateTime.now().difference(_lastScroll).inMilliseconds < 150) return; // палец остановил прокрутку — не свайп
        _p0 = e.position; _axis = null; _t0 = DateTime.now();
      },
      onPointerMove: (e) {
        if (_p0 == null || _axis == 'y') return;
        final dx = e.position.dx - _p0!.dx, dy = e.position.dy - _p0!.dy;
        if (_axis == null) {
          if (Offset(dx, dy).distance < T.swipeStart) return;
          _axis = dx > 0 && dx.abs() > dy.abs() * T.swipeRatio ? 'x' : 'y';
          if (_axis == 'y') return;
          _p0 = _p0! + const Offset(T.swipeStart, 0);
        }
        final d = (e.position.dx - _p0!.dx).clamp(0.0, w);
        final armed = d >= w * T.dayPagePart;
        if (armed != _armed && armed) haptic();
        setState(() { _dx = d; _armed = armed; });
      },
      onPointerUp: (_) => _end(false),
      onPointerCancel: (_) => _end(true),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (_) { _lastScroll = DateTime.now(); return false; },
        child: Stack(children: [
          Transform.translate(offset: Offset(_dx * .6, 0), child: Opacity(opacity: 1 - (_dx / 700).clamp(0, .3), child: widget.child)),
          if (_axis == 'x')
            Positioned(
              left: 12, top: MediaQuery.sizeOf(context).height * .45,
              child: Opacity(
                opacity: (p * 1.5).clamp(0, 1),
                child: Transform.translate(
                  offset: Offset(-(1 - p) * 24, 0),
                  child: Container(
                    height: 40, padding: const EdgeInsets.symmetric(horizontal: 14), alignment: Alignment.center,
                    decoration: BoxDecoration(color: _armed ? c.blue : c.card, borderRadius: BorderRadius.circular(20),
                        boxShadow: const [BoxShadow(color: Color(0x2E0B1B3A), blurRadius: 14, offset: Offset(0, 4))]),
                    child: Text(widget.label(), style: Fonts.sans(14, w: 600, color: _armed ? const Color(0xFFFFFFFF) : c.ink2)),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Скелетон, пока группа ни разу не синхронизировалась: «ещё не загрузили» ≠ «пар нет».
class _Skeleton extends StatelessWidget {
  const _Skeleton();
  @override
  Widget build(BuildContext context) => Column(children: [
        for (var i = 0; i < 4; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Shimmer(width: 44, height: 16), const SizedBox(width: 12),
              Expanded(child: Shimmer(height: 78, radius: 14)),
            ]),
          ),
      ]);
}

/// Серая заглушка с переливом (1,6 с).
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, this.width, required this.height, this.radius = 8});
  final double? width;
  final double height, radius;
  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // экономная графика — серая заглушка без перелива
    if (!MediaQuery.of(context).disableAnimations && !Perf.lite.value && !_a.isAnimating) _a.repeat();
  }
  @override
  void dispose() { _a.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return AnimatedBuilder(
      animation: _a,
      builder: (_, __) {
        final x = 1.3 - 2.6 * Curves.easeInOut.transform(_a.value);
        return Container(
          width: widget.width, height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            gradient: LinearGradient(
              begin: Alignment(x - 1, 0), end: Alignment(x + 1, 0),
              colors: [c.line, Color.lerp(c.line, c.card, .75)!, c.line], stops: const [.38, .5, .62],
            ),
          ),
        );
      },
    );
  }
}
