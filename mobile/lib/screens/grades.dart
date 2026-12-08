// «Оценки»: семестры лентой — прошлые (итоги сессий), текущий и следующий (учебный план, даты сессии и экзаменов,
// когда вуз их опубликует). Баллов и среднего балла нет (решение 2026-10-15).
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../core/time.dart';
import '../data/models.dart';
import '../theme/tokens.dart';
import '../ui/shell.dart';
import '../ui/widgets.dart';
import 'home.dart';

class GradesScreen extends StatefulWidget {
  const GradesScreen({super.key});
  @override
  State<GradesScreen> createState() => _GradesScreenState();
}

/// Вкладка семестра: прошлый (итоги сессии) или текущий / следующий (учебный план и даты сессии).
class _Tab {
  const _Tab(this.semester, {this.past, this.plan});
  final int semester;
  final Session? past;
  final PlanSession? plan;
}

class _GradesScreenState extends State<GradesScreen> with SingleTickerProviderStateMixin {
  int? sem;
  int _dir = 0;
  /// Листание семестров пальцем, как дни в «Парах»: влево — следующий, вправо — предыдущий.
  final _off = ValueNotifier<double>(0);
  late final _out = AnimationController(vsync: this);
  bool _flipping = false;

  @override
  void dispose() { _out.dispose(); _off.dispose(); super.dispose(); }

  Future<void> _go(int to, int dir) async {
    if (_flipping) return;
    if (dir != 0 && !MediaQuery.of(context).disableAnimations) {
      _flipping = true;
      final from = _off.value, end = -dir * MediaQuery.sizeOf(context).width * .45;
      _out.duration = Duration(milliseconds: (150 * (1 - (from / end).clamp(0.0, 1.0)) + 60).round());
      void tick() => _off.value = from + (end - from) * Curves.easeIn.transform(_out.value);
      _out.addListener(tick);
      await _out.forward(from: 0);
      _out.removeListener(tick);
      _flipping = false;
      if (!mounted) return;
    }
    _off.value = 0;
    setState(() { sem = to; _dir = dir; });
  }

  Future<void> _back() async {
    final from = _off.value;
    _out.duration = const Duration(milliseconds: 260);
    void tick() => _off.value = from * (1 - Curves.easeOutBack.transform(_out.value));
    _out.addListener(tick);
    await _out.forward(from: 0);
    _out.removeListener(tick);
    _off.value = 0;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app, w = MediaQuery.sizeOf(context).width;
    final now = app.me?.semester ?? 0;
    // слева направо по времени: два прошлых семестра, текущий, следующий
    final tabs = <_Tab>[
      for (final s in app.sessions.take(2).toList().reversed) _Tab(s.semester, past: s),
      for (final p in app.plan) _Tab(p.semester, plan: p),
    ];
    if (!tabs.any((t) => t.semester == now) && now > 0) {
      tabs.add(_Tab(now)); // учебного плана ещё нет — текущий семестр с ближайшими экзаменами
      tabs.sort((a, b) => a.semester.compareTo(b.semester));
    }
    final at = tabs.isEmpty ? -1 : max(0, tabs.indexWhere((t) => t.semester == (sem ?? now)));
    final cur = at < 0 ? null : tabs[at];
    return HSwipe(
      enabled: tabs.length > 1,
      off: _off,
      busy: () => _flipping,
      label: (_) => '',
      onEnd: (dir) {
        final to = at + dir;
        if (dir == 0 || to < 0 || to >= tabs.length) { _back(); return; } // дальше листать некуда — пружиной на место
        _go(tabs[to].semester, dir);
      },
      child: ScreenScroll(children: [
        TitleHeader('Оценки', sub: '$now семестр'),
        if (cur == null)
          Hint('Данных о сессиях пока нет.', pad: const EdgeInsets.fromLTRB(2, 0, 2, 6))
        else ...[
          _SessionStrip(tabs: tabs, at: at, now: now, onPick: (to) { if (to != at) _go(tabs[to].semester, (to - at).sign); }),
          // лента семестра идёт за пальцем; при смене строки въезжают со стороны листания
          ValueListenableBuilder<double>(
            valueListenable: _off,
            builder: (_, dx, child) => Transform.translate(
              offset: Offset(dx, 0),
              child: Opacity(opacity: (1 - dx.abs() / w * 1.4).clamp(0.0, 1.0), child: child),
            ),
            child: KeyedSubtree(
              key: ValueKey(cur.semester),
              child: cur.past != null
                  ? _Past(s: cur.past!, dir: _dir)
                  : cur.plan != null
                      ? _Plan(p: cur.plan!, dir: _dir, next: cur.semester > now)
                      : _Upcoming(dir: _dir),
            ),
          ),
        ],
      ]),
    );
  }
}

/// Полоса сессий: «Зима 2026 ✓ · Лето 2026 ✓ · Зима · сейчас · Лето». Сданные — с галочкой, текущая — с точкой,
/// будущая — пустым кружком; подсветка переезжает к выбранной (как в полосе дней «Пар»). Листать можно и свайпом.
class _SessionStrip extends StatelessWidget {
  const _SessionStrip({required this.tabs, required this.at, required this.now, required this.onPick});
  final List<_Tab> tabs;
  final int at, now;
  final ValueChanged<int> onPick;

  (String, String) _label(_Tab t) {
    final title = t.past?.title ?? t.plan?.title ?? (t.semester.isOdd ? 'Зимняя сессия' : 'Летняя сессия');
    final season = title.startsWith('Зим') ? 'Зима' : 'Лето';
    final year = RegExp(r'\d{4}').firstMatch(title)?.group(0) ?? t.plan?.startsOn?.substring(0, 4);
    return (season, year ?? '${t.semester} сем.');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c, motion = !MediaQuery.of(context).disableAnimations;
    return LayoutBuilder(builder: (context, box) {
      final cell = box.maxWidth / tabs.length;
      return Container(
        height: 62, margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(color: c.line, borderRadius: BorderRadius.circular(14)),
        child: Stack(children: [
          AnimatedPositioned(
            duration: motion ? const Duration(milliseconds: 380) : Duration.zero,
            curve: const Cubic(.3, 1.35, .5, 1),
            left: at * cell + 3, width: cell - 6, top: 3, bottom: 3,
            child: DecoratedBox(decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(11),
                boxShadow: const [BoxShadow(color: Color(0x140B1B3A), blurRadius: 3, offset: Offset(0, 1))])),
          ),
          Row(children: [
            for (final (i, t) in tabs.indexed) () {
              final (season, sub) = _label(t);
              final sel = i == at;
              final past = t.semester < now, cur = t.semester == now;
              return Expanded(
                child: Press(
                  scale: .95, label: '$season $sub',
                  onTap: () { haptic(); onPick(i); },
                  child: SizedBox(
                    height: 62,
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        if (past) Ic('check', size: 13, color: c.ok)
                        else Container(width: 7, height: 7, decoration: BoxDecoration(
                            color: cur ? c.blue : const Color(0x00000000), shape: BoxShape.circle, border: Border.all(color: cur ? c.blue : c.ink3, width: 1.4))),
                        const SizedBox(width: 5),
                        Text(season, style: Fonts.sans(14, w: sel ? 700 : 500, color: sel ? c.ink : c.ink2)),
                      ]),
                      const SizedBox(height: 2),
                      Text(cur ? 'сейчас' : sub, style: Fonts.sans(12, w: cur ? 600 : 400, color: cur ? c.accentText : c.ink3)),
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

const _controlName = {'exam': 'Экзамен', 'graded_credit': 'Дифзачёт', 'credit': 'Зачёт', 'coursework': 'Курсовая'};
const _controlPl = {
  'exam': ['экзамен', 'экзамена', 'экзаменов'], 'graded_credit': ['дифзачёт', 'дифзачёта', 'дифзачётов'],
  'credit': ['зачёт', 'зачёта', 'зачётов'], 'coursework': ['курсовая', 'курсовые', 'курсовых'],
};

Color _controlColor(AppColors c, String k) => switch (k) { 'exam' => c.blue, 'graded_credit' => c.sem, 'credit' => c.ok, _ => c.warn };

/// Текущий или следующий семестр: карточка сессии (даты, сколько дней, что сдавать) и предметы по учебному плану.
class _Plan extends StatelessWidget {
  const _Plan({required this.p, required this.dir, required this.next});
  final PlanSession p;
  final int dir;
  final bool next;
  @override
  Widget build(BuildContext context) {
    final c = context.c, tk = todayKey();
    final counts = <String, int>{};
    for (final i in p.items) { counts[i.control] = (counts[i.control] ?? 0) + 1; }
    final start = p.startsOn, end = p.endsOn;
    // отсчёт — до ближайшего: начала сессии или первого экзамена (бывают и до сессии)
    final firstAt = p.items.where((i) => i.at != null).map((i) => dayKey(i.at!)).fold<String?>(null, (a, b) => a == null || b.compareTo(a) < 0 ? b : a);
    final soonest = [if (start != null) start, if (firstAt != null) firstAt]..sort();
    final left = soonest.isEmpty ? null : daysBetween(tk, soonest.first);
    final going = start != null && end != null && left! <= 0 && daysBetween(tk, end) >= 0;
    final dated = p.items.where((i) => i.at != null).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Stagger(
        i: 0, dir: dir,
        child: CardBox(
          margin: const EdgeInsets.only(bottom: 14),
          color: c.blueSoft, border: c.blueSoft,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(p.title, style: Fonts.serif(24, color: c.ink, height: 1.15))),
              if (left != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(999)),
                  child: Text(going ? 'идёт' : left > 0 ? 'через ${plural(left, pDays)}' : 'прошла',
                      style: Fonts.sans(13, w: 700, color: c.accentText)),
                ),
            ]),
            const SizedBox(height: 6),
            Text(start == null || end == null ? 'Даты сессии появятся позже' : '${shortDate(start)} — ${shortDate(end)}',
                style: Fonts.sans(14.5, w: 500, color: c.ink2)),
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final k in ['exam', 'graded_credit', 'credit', 'coursework'])
                if ((counts[k] ?? 0) > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(999)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Container(width: 8, height: 8, decoration: BoxDecoration(color: _controlColor(c, k), shape: BoxShape.circle)),
                      const SizedBox(width: 6),
                      Text(plural(counts[k]!, _controlPl[k]!), style: Fonts.sans(13, w: 600, color: c.ink)),
                    ]),
                  ),
            ]),
          ]),
        ),
      ),
      if (dated == 0)
        Hint(next ? 'Это план следующего семестра. Даты экзаменов и зачётов появятся, когда вуз опубликует расписание сессии.'
            : 'Даты экзаменов и зачётов появятся, когда вуз опубликует расписание сессии.', pad: const EdgeInsets.fromLTRB(2, 0, 2, 12)),
      for (final (n, i) in p.items.indexed) _Stagger(i: n + 1, dir: dir, child: _PlanRow(i: i)),
    ]);
  }
}

class _PlanRow extends StatelessWidget {
  const _PlanRow({required this.i});
  final PlanItem i;
  @override
  Widget build(BuildContext context) {
    final c = context.c, at = i.at, col = _controlColor(c, i.control);
    final k = at == null ? null : dayKey(at);
    final soon = k != null && daysBetween(todayKey(), k) <= 14;
    final place = [if (i.building.isNotEmpty) i.building, if (i.room.isNotEmpty) 'ауд. ${i.room}'].join(', ');
    return CardBox(
      margin: const EdgeInsets.only(bottom: 8), radius: T.rMd, pad: const EdgeInsets.fromLTRB(12, 12, 14, 12),
      child: Row(children: [
        // плитка даты; даты ещё нет — пунктирная «скоро»
        Container(
          width: 56, height: 56,
          decoration: BoxDecoration(color: k == null ? c.paper : col.withValues(alpha: .12), borderRadius: BorderRadius.circular(12),
              border: k == null ? Border.all(color: c.line) : null),
          alignment: Alignment.center,
          child: k == null
              ? Ic(i.control == 'coursework' ? 'edit' : 'clock', size: 22, color: c.ink3)
              : Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('${dayNum(k)}', style: Fonts.serif(24, color: col, height: 1)),
                  Text(monthsS[monthIdx(k)], style: Fonts.sans(12, w: 600, color: col)),
                ]),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(i.subject, style: Fonts.sans(15.5, w: 600, color: c.ink, height: 1.3)),
            const SizedBox(height: 4),
            Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: col.withValues(alpha: .12), borderRadius: BorderRadius.circular(999)),
                child: Text(_controlName[i.control] ?? i.control, style: Fonts.sans(12, w: 700, color: col)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  at == null
                      ? (i.control == 'coursework' ? 'сдаётся до сессии' : 'дата позже')
                      : '${ws[weekdayIdx(k!)].toLowerCase()}, ${hm(at)}${place.isNotEmpty ? ' · $place' : ''}',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: Fonts.sans(13, w: soon ? 600 : 400, color: soon ? c.warn : c.ink2),
                ),
              ),
            ]),
            if (i.consultation != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text('Консультация ${shortDate(dayKey(i.consultation!))}, ${hm(i.consultation!)}', style: Fonts.sans(12.5, color: c.ink3)),
              ),
          ]),
        ),
      ]),
    );
  }
}

/// Учебного плана нет — ближайшие экзамены как раньше.
class _Upcoming extends StatelessWidget {
  const _Upcoming({required this.dir});
  final int dir;
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    if (app.exams.isEmpty) return Hint('Даты экзаменов ещё не назначены.', pad: const EdgeInsets.fromLTRB(2, 0, 2, 6));
    return Column(children: [
      for (final (n, e) in app.exams.indexed)
        _Stagger(
          i: n, dir: dir,
          child: _PlanRow(i: PlanItem({'subject': e.subject, 'control': e.credit ? 'credit' : 'exam', 'starts_at': e.j['starts_at'],
              'building': e.building, 'room': e.room})),
        ),
    ]);
  }
}

/// Прошлый семестр: итоги сессии.
class _Past extends StatelessWidget {
  const _Past({required this.s, required this.dir});
  final Session s;
  final int dir;
  @override
  Widget build(BuildContext context) {
    final c = context.c, n = s.results.length;
    final ok = s.results.where((r) => !const {'2', 'незачёт', 'неявка'}.contains(r.$3.toLowerCase())).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
        child: Row(children: [
          Expanded(child: Text(s.title, style: Fonts.sans(15, w: 600, color: c.ink))),
          Ic(ok == n ? 'check' : 'alert', size: 16, color: ok == n ? c.ok : c.warn), const SizedBox(width: 4),
          Text('сдано $ok из $n', style: Fonts.sans(13, w: 600, color: ok == n ? c.ok : c.warn)),
        ]),
      ),
      for (final (i, (subj, kind, mark)) in s.results.indexed)
        _Stagger(
          i: i, dir: dir,
          child: CardBox(
            margin: const EdgeInsets.only(bottom: 8), radius: T.rMd, pad: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(subj, style: Fonts.sans(15.5, w: 600, color: c.ink, height: 1.3)),
                  const SizedBox(height: 3),
                  Text(kind, style: Fonts.sans(13, color: c.ink2)),
                ]),
              ),
              const SizedBox(width: 12),
              _Mark(mark),
            ]),
          ),
        ),
    ]);
  }
}

class _Mark extends StatelessWidget {
  const _Mark(this.m);
  final String m;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final (bg, fg) = m == '5' || m == 'зачёт' ? (c.okSoft, c.ok) : m == '3' ? (c.warnSoft, c.warn) : (c.blueSoft, c.accentText);
    return Semantics(
      label: 'Оценка: $m',
      child: Container(
        constraints: const BoxConstraints(minWidth: 48), height: 48, padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
        alignment: Alignment.center,
        child: Text(m, style: m == 'зачёт' ? Fonts.sans(14, w: 700, color: fg) : Fonts.serif(26, color: fg)),
      ),
    );
  }
}

/// Появление лесенкой: строка i въезжает с задержкой 24 мс × i.
class _Stagger extends StatefulWidget {
  const _Stagger({required this.i, required this.child, this.dir = 0});
  final int i;
  /// −1 / 1 — въезжать сбоку (листание семестров), 0 — снизу.
  final int dir;
  final Widget child;
  @override
  State<_Stagger> createState() => _StaggerState();
}

class _StaggerState extends State<_Stagger> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 300));
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) { _a.value = 1; return; }
    if (_a.value == 0 && !_a.isAnimating) Future.delayed(Duration(milliseconds: 20 + widget.i.clamp(0, 10) * 24), () { if (mounted) _a.forward(); });
  }
  @override
  void dispose() { _t.dispose(); _a.dispose(); super.dispose(); }
  late final _t = CurvedAnimation(parent: _a, curve: T.ease);
  @override
  Widget build(BuildContext context) => FadeSlide(t: _t, from: widget.dir == 0 ? const Offset(0, 8) : Offset(widget.dir * 40.0, 0), child: widget.child);
}
