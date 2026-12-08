// «Оценки»: текущая сессия (учебный план, даты сессии и экзаменов, когда вуз их опубликует) и «Расписание экзаменов» —
// календарь по месяцам со всеми прошлыми (с оценками) и будущими сессиями. Баллов и среднего балла нет (решение 2026-10-15).
import 'package:flutter/widgets.dart';

import '../core/time.dart';
import '../data/models.dart';
import '../theme/tokens.dart';
import '../ui/shell.dart';
import '../ui/widgets.dart';
import 'home.dart';

class GradesScreen extends StatelessWidget {
  const GradesScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.app, now = app.me?.semester ?? 0, total = app.me?.semestersTotal ?? 8, c = context.c;
    final cur = app.plan.where((p) => p.semester == now).firstOrNull;
    final leave = app.me?.onLeave ?? false;
    return ScreenScroll(children: [
      TitleHeader('Оценки', sub: now > 0 ? '$now семестр из $total' : null),
      if (leave)
        Alert('Академический отпуск${app.me?.leaveUntil != null ? ' до ${shortDate(app.me!.leaveUntil!)}' : ''}. '
            'Сессий в это время нет; учебный план и прошлые оценки — ниже.', icon: 'info', weight: 500),
      if (now > total)
        CardBox(
          margin: const EdgeInsets.only(bottom: 14), color: c.okSoft, border: c.okSoft,
          child: Text('Все семестры по учебному плану пройдены. Итоги — в календаре ниже.', style: Fonts.sans(15, w: 600, color: c.ok)),
        ),
      // только текущая сессия; прошлые и будущие — в календаре ниже
      if (cur != null) _Plan(p: cur, dir: 0, next: false) else const _Upcoming(dir: 0),
      const SecHead('Расписание экзаменов'),
      const _ExamCalendar(),
    ]);
  }
}

/// Событие календаря экзаменов: прошлое — с оценкой, будущее — с формой контроля, временем и местом.
class _Ev {
  const _Ev({required this.day, required this.subject, required this.control, required this.sem, this.at, this.mark, this.place = ''});
  final String day, subject, control, place;
  final int sem;
  final DateTime? at;
  final String? mark;
}

String _controlOf(String kind) {
  final k = kind.toLowerCase();
  return k.contains('диф') ? 'graded_credit' : k.contains('зач') ? 'credit' : k.contains('курс') ? 'coursework' : 'exam';
}

/// Половина учебного года: осень года Y (сентябрь–январь) = 2Y, весна (февраль–август) = 2(Y−1)+1.
int _half(String k) {
  final y = int.parse(k.substring(0, 4)), m = monthIdx(k) + 1;
  return m >= 9 ? 2 * y : m == 1 ? 2 * (y - 1) : 2 * (y - 1) + 1;
}

/// Месяц сессии семестра s: зимняя — январь, летняя — июнь (если вуз ещё не назвал даты).
String _sessionMonth(int s, int now, String today) {
  final h = _half(today) + s - now;
  return h.isEven ? '${h ~/ 2 + 1}-01-01' : '${(h - 1) ~/ 2 + 1}-06-01';
}

Color _markColor(AppColors c, String m) => m == '5' || m == 'зачёт' ? c.ok : m == '3' ? c.warn : m == '4' ? c.blue : c.bad;

/// «Расписание экзаменов»: календарь как «Месяц» в «Парах». Заголовок — месяц и номер семестра; точки дней —
/// цветом формы контроля (будущие) или оценки (прошлые). Нажали день — под календарём его экзамены;
/// не выбран день — все экзамены месяца. Месяцы листаются стрелками и свайпом.
class _ExamCalendar extends StatefulWidget {
  const _ExamCalendar();
  @override
  State<_ExamCalendar> createState() => _ExamCalendarState();
}

class _ExamCalendarState extends State<_ExamCalendar> with SingleTickerProviderStateMixin {
  String? month, day;
  /// Открыт ли список месяцев с экзаменами (под заголовком месяца).
  bool _open = false;
  int _dir = 0;
  final _off = ValueNotifier<double>(0);
  late final _out = AnimationController(vsync: this);
  bool _flipping = false;

  @override
  void dispose() { _out.dispose(); _off.dispose(); super.dispose(); }

  Future<void> _go(String to, int dir) async {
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
    setState(() { month = to; day = null; _dir = dir; });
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
    final app = context.app, c = context.c, tk = todayKey(), now = app.me?.semester ?? 0;
    final evs = <_Ev>[
      for (final s in app.sessions)
        for (final r in s.dated)
          if (r.date != null) _Ev(day: r.date!, subject: r.subject, control: _controlOf(r.kind), sem: s.semester, mark: r.mark),
      for (final p in app.plan)
        for (final i in p.items)
          if (i.at != null)
            _Ev(day: dayKey(i.at!), subject: i.subject, control: i.control, sem: p.semester, at: i.at,
                place: [if (i.building.isNotEmpty) i.building, if (i.room.isNotEmpty) 'ауд. ${i.room}'].join(', ')),
      if (app.plan.isEmpty)
        for (final e in app.exams)
          _Ev(day: dayKey(e.at), subject: e.subject, control: e.credit ? 'credit' : 'exam', sem: now, at: e.at,
              place: [if (e.building.isNotEmpty) e.building, if (e.room.isNotEmpty) 'ауд. ${e.room}'].join(', ')),
    ]..sort((a, b) => (a.at?.toIso8601String() ?? a.day).compareTo(b.at?.toIso8601String() ?? b.day));
    // предметы без даты — в месяце своей сессии
    final undated = <String, List<PlanItem>>{};
    for (final p in app.plan) {
      final m = p.startsOn != null ? firstOfMonth(p.startsOn!) : _sessionMonth(p.semester, now, tk);
      for (final i in p.items) { if (i.at == null) (undated[m] ??= []).add(i); }
    }
    // только месяцы, где экзамены были или будут (каждый один раз); пустые месяцы листанием пропускаются
    final ms = <String>{for (final e in evs) firstOfMonth(e.day), ...undated.keys}.toList()..sort();
    if (ms.isEmpty) ms.add(firstOfMonth(tk));
    final upcoming = evs.where((e) => e.day.compareTo(tk) >= 0).firstOrNull;
    final want = month ?? (upcoming != null ? firstOfMonth(upcoming.day) : ms.last);
    final m = ms.contains(want) ? want : ms.lastWhere((x) => x.compareTo(want) <= 0, orElse: () => ms.first);
    final at = ms.indexOf(m);
    final total = app.me?.semestersTotal ?? 8;
    int semOf(String k) => now + _half(k) - _half(tk);
    final sem = semOf(m);
    final inMonth = evs.where((e) => firstOfMonth(e.day) == m).toList();
    final byDay = <String, List<_Ev>>{};
    for (final e in inMonth) { (byDay[e.day] ??= []).add(e); }
    final list = day == null ? inMonth : (byDay[day] ?? const <_Ev>[]);
    final w = MediaQuery.sizeOf(context).width;
    final session = monthIdx(m) == 0 || monthIdx(m) == 5 || monthIdx(m) == 11 || monthIdx(m) == 6;

    Widget arrow(String icon, String label, bool on, VoidCallback go) => Opacity(
          opacity: on ? 1 : .35,
          child: Press(
            label: label, onTap: on ? go : null,
            child: Container(width: 36, height: 36, alignment: Alignment.center,
                decoration: BoxDecoration(color: c.card, shape: BoxShape.circle, border: Border.all(color: c.line)), child: Ic(icon, size: 18, color: c.ink)),
          ),
        );

    final first = m, last = lastOfMonth(m);
    final cells = <Widget>[for (var i = 0; i < weekdayIdx(first); i++) const SizedBox()];
    for (var k = first; k.compareTo(last) <= 0; k = addDays(k, 1)) {
      final kk = k, sel = k == day, isT = k == tk, es = byDay[k] ?? const <_Ev>[];
      cells.add(Press(
        scale: .92,
        label: '${dayNum(k)} ${months[monthIdx(k)]}${es.isEmpty ? '' : ', экзаменов: ${es.length}'}',
        onTap: () { if (es.isEmpty && !sel) return; haptic(); setState(() => day = sel ? null : kk); },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220), curve: T.ease,
          decoration: BoxDecoration(
            color: sel ? c.solid : es.isNotEmpty ? c.card : const Color(0x00000000),
            borderRadius: BorderRadius.circular(T.rSm),
            border: Border.all(color: sel ? c.solid : isT ? c.blue : es.isNotEmpty ? c.line : const Color(0x00000000), width: isT && !sel ? 2 : 1),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text('${dayNum(k)}', style: Fonts.sans(15, w: es.isNotEmpty ? 700 : 500, color: sel ? c.onSolid : es.isNotEmpty ? c.ink : c.ink3)),
            const SizedBox(height: 3),
            SizedBox(
              height: 6,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                for (final e in es.take(3))
                  Container(width: 6, height: 6, margin: const EdgeInsets.symmetric(horizontal: 1.5),
                      decoration: BoxDecoration(color: e.mark != null ? _markColor(c, e.mark!) : _controlColor(c, e.control), shape: BoxShape.circle)),
              ]),
            ),
          ]),
        ),
      ));
    }

    return HSwipe(
      enabled: ms.length > 1 && !_open,
      off: _off,
      busy: () => _flipping,
      label: (_) => '',
      onEnd: (dir) {
        final to = at + dir;
        if (dir == 0 || to < 0 || to >= ms.length) { _back(); return; }
        _go(ms[to], dir);
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(children: [
            arrow('back', 'Предыдущий месяц с экзаменами', at > 0, () => _go(ms[at - 1], -1)),
            Expanded(
              child: Press(
                scale: .96, label: 'Выбрать месяц',
                onTap: () { haptic(); setState(() => _open = !_open); },
                child: Column(children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('${monthsN[monthIdx(m)]} ${m.substring(0, 4)}', style: Fonts.sans(15, w: 700, color: c.ink)),
                  const SizedBox(width: 4),
                  AnimatedRotation(turns: _open ? .5 : 0, duration: const Duration(milliseconds: 220), child: Ic('chev', size: 16, color: c.ink2, turns: 1)),
                ]),
                const SizedBox(height: 2),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: Text(
                    key: ValueKey(m),
                    sem > 0 && sem <= total ? '$sem семестр${session ? ' · ${monthIdx(m) == 0 || monthIdx(m) == 11 ? 'зимняя' : 'летняя'} сессия' : ''}' : '',
                    style: Fonts.sans(12.5, w: 600, color: sem == now ? c.accentText : c.ink3),
                  ),
                ),
              ]),
              ),
            ),
            arrow('chev', 'Следующий месяц с экзаменами', at < ms.length - 1, () => _go(ms[at + 1], 1)),
          ]),
        ),
        // выпадающий список месяцев с экзаменами: нажали — календарь переезжает туда
        AnimatedSize(
          duration: const Duration(milliseconds: 260), curve: T.ease, alignment: Alignment.topCenter,
          child: !_open
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ListBox(margin: EdgeInsets.zero, children: [
                    for (final (i, k) in ms.indexed) () {
                      final n = evs.where((e) => firstOfMonth(e.day) == k).length + (undated[k]?.length ?? 0);
                      final done = evs.where((e) => firstOfMonth(e.day) == k && e.mark != null).length;
                      final sk = semOf(k), sel = k == m;
                      return Press(
                        scale: .98, label: '${monthsN[monthIdx(k)]} ${k.substring(0, 4)}',
                        onTap: () { haptic(); setState(() => _open = false); if (!sel) _go(k, (i - at).sign); },
                        child: Container(
                          color: sel ? c.blueSoft : null,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                          child: Row(children: [
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text('${monthsN[monthIdx(k)]} ${k.substring(0, 4)}', style: Fonts.sans(15, w: sel ? 700 : 500, color: c.ink)),
                                Text(sk >= 1 && sk <= total ? '$sk семестр${sk == now ? ' · сейчас' : ''}' : '', style: Fonts.sans(12.5, color: sk == now ? c.accentText : c.ink3)),
                              ]),
                            ),
                            Text(done == n && n > 0 ? 'сдано $n' : plural(n, const ['предмет', 'предмета', 'предметов']),
                                style: Fonts.sans(13, w: 600, color: done == n && n > 0 ? c.ok : c.ink2)),
                            if (sel) ...[const SizedBox(width: 8), Ic('check', size: 18, color: c.accentText)],
                          ]),
                        ),
                      );
                    }(),
                  ]),
                ),
        ),
        // сетка и список идут за пальцем; новый месяц въезжает со стороны листания
        ValueListenableBuilder<double>(
          valueListenable: _off,
          builder: (_, dx, child) => Transform.translate(
            offset: Offset(dx, 0),
            child: Opacity(opacity: (1 - dx.abs() / w * 1.4).clamp(0.0, 1.0), child: child),
          ),
          child: KeyedSubtree(
            key: ValueKey(m),
            child: _Stagger(
              i: 0, dir: _dir,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                GridView.count(
                  crossAxisCount: 7, shrinkWrap: true, padding: EdgeInsets.zero, physics: const NeverScrollableScrollPhysics(),
                  // ниже, чем в «Парах»: экзаменов в месяце мало, календарь не должен занимать весь экран
                  mainAxisSpacing: 4, crossAxisSpacing: 4, childAspectRatio: 1.25,
                  children: [for (final x in ws) Center(child: Text(x, style: Fonts.sans(12, w: 500, color: c.ink3))), ...cells],
                ),
                const SizedBox(height: 12),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  switchInCurve: T.ease,
                  transitionBuilder: (child, a) => FadeSlide(t: a, from: const Offset(0, 10), child: child),
                  child: Column(
                    key: ValueKey('$m$day'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (day != null)
                        Padding(padding: const EdgeInsets.fromLTRB(2, 0, 2, 8), child: Text(dayLabel(day!), style: Fonts.sans(14, w: 600, color: c.ink2))),
                      if (list.isEmpty && (day != null || (undated[m] ?? const []).isEmpty))
                        Hint(day != null ? 'В этот день экзаменов нет.' : 'В этом месяце экзаменов нет. Листайте месяцы — сессии зимой и летом.',
                            pad: const EdgeInsets.fromLTRB(2, 0, 2, 6)),
                      for (final e in list) _EvRow(e: e, past: e.day.compareTo(tk) < 0),
                      if (day == null && (undated[m] ?? const []).isNotEmpty) ...[
                        Padding(padding: const EdgeInsets.fromLTRB(2, 6, 2, 8), child: Text('Дата появится позже', style: Fonts.sans(13, w: 600, color: c.ink3))),
                        // строками, а не «таблетками»: длинное название (госэкзамен, ВКР) переносится, а не вылезает за край
                        ListBox(margin: EdgeInsets.zero, children: [
                          for (final i in undated[m]!)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                              child: Row(children: [
                                Container(width: 8, height: 8, decoration: BoxDecoration(color: _controlColor(c, i.control), shape: BoxShape.circle)),
                                const SizedBox(width: 10),
                                Expanded(child: Text(i.subject, maxLines: 2, overflow: TextOverflow.ellipsis, style: Fonts.sans(14, w: 500, color: c.ink, height: 1.3))),
                                const SizedBox(width: 8),
                                _ControlChip(i.control),
                              ]),
                            ),
                        ]),
                      ],
                    ],
                  ),
                ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

class _EvRow extends StatelessWidget {
  const _EvRow({required this.e, required this.past});
  final _Ev e;
  final bool past;
  @override
  Widget build(BuildContext context) {
    final c = context.c, col = _controlColor(c, e.control);
    return CardBox(
      margin: const EdgeInsets.only(bottom: 8), radius: T.rMd, pad: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Row(children: [
        SizedBox(
          width: 44,
          child: Column(children: [
            Text('${dayNum(e.day)}', style: Fonts.serif(22, color: past ? c.ink3 : col, height: 1)),
            Text(monthsS[monthIdx(e.day)], style: Fonts.sans(11.5, w: 600, color: past ? c.ink3 : col)),
          ]),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(e.subject, style: Fonts.sans(15, w: 600, color: c.ink, height: 1.3)),
            const SizedBox(height: 3),
            Text(
              [_controlName[e.control] ?? '', if (e.at != null) hm(e.at!), if (e.place.isNotEmpty) e.place, '${e.sem} семестр'].join(' · '),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: Fonts.sans(12.5, color: c.ink2),
            ),
          ]),
        ),
        if (e.mark != null) ...[const SizedBox(width: 8), _Mark(e.mark!)],
      ]),
    );
  }
}

const _controlName = {
  'exam': 'Экзамен', 'graded_credit': 'Дифзачёт', 'credit': 'Зачёт', 'coursework': 'Курсовая',
  'state_exam': 'Госэкзамен', 'thesis': 'Защита ВКР',
};
const _controlPl = {
  'exam': ['экзамен', 'экзамена', 'экзаменов'], 'graded_credit': ['дифзачёт', 'дифзачёта', 'дифзачётов'],
  'credit': ['зачёт', 'зачёта', 'зачётов'], 'coursework': ['курсовая', 'курсовые', 'курсовых'],
  'state_exam': ['госэкзамен', 'госэкзамена', 'госэкзаменов'], 'thesis': ['защита ВКР', 'защиты ВКР', 'защит ВКР'],
};

Color _controlColor(AppColors c, String k) =>
    switch (k) { 'exam' => c.blue, 'graded_credit' => c.sem, 'credit' => c.ok, 'state_exam' => c.exam, 'thesis' => c.lab, _ => c.warn };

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
              Expanded(child: Text(p.isFinal ? '${p.title} · итоговая' : p.title, style: Fonts.serif(24, color: c.ink, height: 1.15))),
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
              for (final k in ['state_exam', 'thesis', 'exam', 'graded_credit', 'credit', 'coursework'])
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
      if (p.isFinal)
        Hint('Последний семестр по учебному плану: после сессии — итоговая аттестация (госэкзамен и защита ВКР), следующей сессии не будет.',
            pad: const EdgeInsets.fromLTRB(2, 0, 2, 12)),
      if (dated == 0)
        Hint(next ? 'Это план следующего семестра. Даты экзаменов и зачётов появятся, когда вуз опубликует расписание сессии.'
            : 'Даты экзаменов и зачётов появятся, когда вуз опубликует расписание сессии.', pad: const EdgeInsets.fromLTRB(2, 0, 2, 12)),
      for (final (n, i) in p.items.indexed) _Stagger(i: n + 1, dir: dir, child: _PlanRow(i: i)),
    ]);
  }
}

/// Метка вида контроля: «Экзамен», «Зачёт», «Госэкзамен», «Защита ВКР»… — в одну строку, не шире своего текста.
class _ControlChip extends StatelessWidget {
  const _ControlChip(this.control);
  final String control;
  @override
  Widget build(BuildContext context) {
    final c = context.c, col = _controlColor(c, control);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: col.withValues(alpha: .12), borderRadius: BorderRadius.circular(999)),
      child: Text(_controlName[control] ?? control, maxLines: 1, softWrap: false, style: Fonts.sans(12, w: 700, color: col)),
    );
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
