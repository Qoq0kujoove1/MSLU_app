// «Пары»: день, неделя, месяц (docs/app-spec.md, раздел 6).
// Листание пальцем в обе стороны: влево — следующий день / неделя / месяц, вправо — предыдущий;
// лента идёт за пальцем, отпустили за порогом — уезжает, новая въезжает с другой стороны.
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

class _ScheduleScreenState extends State<ScheduleScreen> with SingleTickerProviderStateMixin {
  String mode = 'day';
  late String day = ScheduleScreen.openDay ?? todayKey();
  int _dir = 0;
  int _gen = 0;
  /// Сдвиг ленты под пальцем (px): двигается только лента, шапка и переключатели стоят.
  final _off = ValueNotifier<double>(0);
  late final _out = AnimationController(vsync: this);
  bool _flipping = false;

  @override
  void initState() { super.initState(); ScheduleScreen.openDay = null; }
  @override
  void dispose() { _out.dispose(); _off.dispose(); super.dispose(); }

  String _step(int dir) => switch (mode) {
        'month' => addMonths(day, dir),
        'week' => addDays(day, 7 * dir),
        _ => _skipSunday(addDays(day, dir), dir),
      };
  String _skipSunday(String k, int dir) => weekdayIdx(k) == 6 ? addDays(k, dir) : k;

  /// Перелистнуть: старая лента уезжает в сторону листания (с того места, где её отпустил палец), потом новая въезжает.
  Future<void> _go(String d, int dir) async {
    if (_flipping) return;
    final w = MediaQuery.sizeOf(context).width;
    if (dir != 0 && !MediaQuery.of(context).disableAnimations) {
      _flipping = true;
      final from = _off.value, to = -dir * w * .45;
      _out.duration = Duration(milliseconds: (150 * (1 - (from / to).clamp(0.0, 1.0)) + 60).round());
      void tick() => _off.value = from + (to - from) * Curves.easeIn.transform(_out.value);
      _out.addListener(tick);
      await _out.forward(from: 0);
      _out.removeListener(tick);
      _flipping = false;
      if (!mounted) return;
    }
    _off.value = 0;
    _set(d, dir: dir);
  }

  /// Отпустили, не дотянув: лента пружиной возвращается.
  Future<void> _back() async {
    final from = _off.value;
    _out.duration = const Duration(milliseconds: 260);
    void tick() => _off.value = from * (1 - Curves.easeOutBack.transform(_out.value));
    _out.addListener(tick);
    await _out.forward(from: 0);
    _out.removeListener(tick);
    _off.value = 0;
  }

  String _label(int dir) {
    final k = _step(dir);
    return switch (mode) {
      'month' => monthsN[monthIdx(k)],
      'week' => dir < 0 ? 'Прошлая неделя' : 'Следующая неделя',
      _ => '${dayNum(k)} ${months[monthIdx(k)]}',
    };
  }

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
        arrows('${monthsN[monthIdx(day)]} ${day.substring(0, 4)}', () => _go(addMonths(day, -1), -1), () => _go(addMonths(day, 1), 1), 'ий месяц'),
        GridView.count(
          crossAxisCount: 7, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 4, crossAxisSpacing: 4, childAspectRatio: 1 / 1.05,
          children: [for (final w in ws) Center(child: Text(w, style: Fonts.sans(12, w: 500, color: c.ink3))), ...cells],
        ),
        const KindLegend(),
        Hint('Нажмите на число, чтобы открыть день.', pad: const EdgeInsets.fromLTRB(2, 8, 2, 0)),
      ];
    } else {
      final nav = arrows(rangeLabel(mon, addDays(mon, 5)), () => _go(addDays(day, -7), -1), () => _go(addDays(day, 7), 1), 'ая неделя');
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
            child: _DayStrip(
              mon: mon, day: day, today: tk, dots: dots,
              onPick: (k) { if (k != day) _go(k, k.compareTo(day)); },
            ),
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

    // стрелки (и полоса дней) стоят на месте — за пальцем идёт только лента под ними
    final fixedN = body.length > 1 ? (mode == 'day' ? 2 : 1) : 0;
    final stripAbove = body.sublist(0, fixedN);
    body.removeRange(0, fixedN);
    final w = MediaQuery.sizeOf(context).width;
    return _Swipe(
      enabled: !(app.pending && app.lessons.isEmpty),
      off: _off,
      busy: () => _flipping,
      label: _label,
      onEnd: (dir) => dir == 0 ? _back() : _go(_step(dir), dir),
      child: ScreenScroll(children: [
        head, seg, ...stripAbove,
        // лента: идёт за пальцем и гаснет к краю; новая въезжает со стороны листания
        ValueListenableBuilder<double>(
          valueListenable: _off,
          builder: (_, dx, child) => Transform.translate(
            offset: Offset(dx, 0),
            child: Opacity(opacity: (1 - dx.abs() / w * 1.4).clamp(0.0, 1.0), child: child),
          ),
          child: _SoftIn(key: ValueKey('$mode$_gen'), dir: _dir, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body)),
        ),
      ]),
    );
  }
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
      FadeSlide(t: _t, from: Offset(widget.dir.sign * 56.0, widget.dir == 0 ? 8 : 0), child: widget.child);
}

/// Листание пальцем: начинается после 14 px явно горизонтального движения (вертикальная прокрутка — не наша);
/// решает расстояние (четверть ширины) или резкий рывок; на пороге — лёгкая вибрация.
class _Swipe extends StatefulWidget {
  const _Swipe({required this.child, required this.enabled, required this.off, required this.busy, required this.label, required this.onEnd});
  final Widget child;
  final bool enabled;
  final ValueNotifier<double> off;
  final bool Function() busy;
  final String Function(int dir) label;
  /// −1 — назад, 1 — вперёд, 0 — не дотянули.
  final ValueChanged<int> onEnd;
  @override
  State<_Swipe> createState() => _SwipeState();
}

class _SwipeState extends State<_Swipe> {
  Offset? _p0;
  String? _axis;
  bool _armed = false;
  DateTime _t0 = DateTime.now(), _lastScroll = DateTime(2000);

  void _end(bool cancel) {
    if (_axis == 'x') {
      final dx = widget.off.value, ms = DateTime.now().difference(_t0).inMilliseconds.clamp(1, 1 << 30);
      final go = !cancel && (_armed || (dx.abs() / ms > T.flickV && dx.abs() > T.flickMin));
      if (go && !_armed) haptic();
      widget.onEnd(go ? (dx < 0 ? 1 : -1) : 0);
    }
    setState(() { _p0 = null; _axis = null; _armed = false; });
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    return Listener(
      onPointerDown: (e) {
        if (!widget.enabled || widget.busy() || DateTime.now().difference(_lastScroll).inMilliseconds < 150) return; // палец остановил прокрутку — не свайп
        _p0 = e.position; _axis = null; _t0 = DateTime.now();
      },
      onPointerMove: (e) {
        if (_p0 == null || _axis == 'y') return;
        final dx = e.position.dx - _p0!.dx, dy = e.position.dy - _p0!.dy;
        if (_axis == null) {
          if (Offset(dx, dy).distance < T.swipeStart) return;
          setState(() => _axis = dx.abs() > dy.abs() * T.swipeRatio ? 'x' : 'y');
          if (_axis == 'y') return;
          _p0 = _p0! + Offset(dx.sign * T.swipeStart, 0); // без рывка на старте
        }
        final d = (e.position.dx - _p0!.dx).clamp(-w, w);
        widget.off.value = d;
        final armed = d.abs() >= w * T.dayPagePart;
        if (armed != _armed) { if (armed) haptic(); setState(() => _armed = armed); }
      },
      onPointerUp: (_) => _end(false),
      onPointerCancel: (_) => _end(true),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (_) { _lastScroll = DateTime.now(); return false; },
        child: widget.child,
      ),
    );
  }
}

/// Полоса дней недели: подсветка выбранного дня переезжает к новому дню (с лёгкой пружиной), а не перескакивает.
class _DayStrip extends StatelessWidget {
  const _DayStrip({required this.mon, required this.day, required this.today, required this.dots, required this.onPick});
  final String mon, day, today;
  final List<int> Function(String) dots;
  final ValueChanged<String> onPick;
  @override
  Widget build(BuildContext context) {
    final c = context.c, idx = weekdayIdx(day).clamp(0, 5);
    final motion = !MediaQuery.of(context).disableAnimations;
    return LayoutBuilder(builder: (context, box) {
      final cell = box.maxWidth / 6;
      return SizedBox(
        height: 66,
        child: Stack(children: [
          for (var i = 0; i < 6; i++)
            Positioned(left: i * cell + 3, width: cell - 6, top: 0, bottom: 0,
                child: DecoratedBox(decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(T.rSm), border: Border.all(color: c.line)))),
          AnimatedPositioned(
            duration: motion ? const Duration(milliseconds: 380) : Duration.zero,
            curve: const Cubic(.3, 1.35, .5, 1),
            left: idx * cell + 3, width: cell - 6, top: 0, bottom: 0,
            child: DecoratedBox(decoration: BoxDecoration(color: c.ink, borderRadius: BorderRadius.circular(T.rSm))),
          ),
          Row(children: [
            for (var i = 0; i < 6; i++) () {
              final k = addDays(mon, i), sel = k == day, isT = k == today;
              return Expanded(
                child: Press(
                  scale: .94,
                  label: dayLabel(k),
                  onTap: () => onPick(k),
                  child: SizedBox(
                    height: 66,
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 200),
                        style: Fonts.sans(12, w: 500, color: sel ? c.paper.withValues(alpha: .75) : c.ink3),
                        child: Text(ws[i]),
                      ),
                      const SizedBox(height: 3),
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 200),
                        style: Fonts.sans(17, w: 600, color: sel ? c.paper : isT ? c.blue : c.ink),
                        child: Text('${dayNum(k)}'),
                      ),
                      const SizedBox(height: 3),
                      _Dots(dots(k), sel: sel, size: 5),
                    ]),
                  ),
                ),
              );
            }(),
          ]),
        ]),
      );
    });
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
