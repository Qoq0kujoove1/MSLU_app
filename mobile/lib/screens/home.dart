// Главная: «что у меня прямо сейчас и куда идти» (docs/app-spec.md, раздел 4).
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/perf.dart';
import '../core/time.dart';
import '../data/models.dart';
import '../theme/tokens.dart';
import '../ui/lessons.dart';
import '../ui/panels.dart';
import '../ui/shell.dart';
import '../ui/widgets.dart';
import 'forms.dart';
import 'lesson_card.dart';
import 'map.dart';
import 'notifications.dart';
import 'profile.dart';
import 'schedule.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Timer? _minute;
  @override
  void initState() {
    super.initState();
    _minute = Timer.periodic(const Duration(seconds: 20), (_) { if (mounted) setState(() {}); }); // минуты до конца, прогресс
  }
  @override
  void dispose() { _minute?.cancel(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final app = context.app, c = context.c, tk = todayKey(), now = Clock.now();
    final les = app.today, real = les.where((l) => !l.off).toList();
    final (cur, nx) = app.curNext();
    final hero = cur ?? nx;
    final parity = dayParity(tk);
    final summary = hero == null ? (real.isNotEmpty ? 'пары закончились' : 'пар нет') : '${plural(real.length, pPairs)} до ${real.last.e}';
    final after = app.nextAfterToday();
    final quickB = hero != null ? (hero.remote ? null : hero.b) : (after != null && !after.remote ? after.b : null);

    return ScreenScroll(children: [
      const HomeHeader(),
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 0, 2, 14),
        child: Row(children: [
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: shortDate(tk), style: Fonts.sans(14, w: 600, color: c.ink)),
                TextSpan(text: ' · $parity · $summary', style: Fonts.sans(14, color: c.ink2)),
              ]),
              maxLines: 1, overflow: TextOverflow.ellipsis,
            ),
          ),
        ]),
      ),
      _QuickRow(building: quickB),
      if (hero == null)
        Empty(
          icon: real.isNotEmpty ? 'check' : 'coffee',
          title: real.isNotEmpty ? 'На сегодня всё' : 'Пар сегодня нет',
          text: after != null
              ? 'Ближайшая пара — ${after.date == addDays(tk, 1) ? 'завтра' : shortDate(after.date)} в ${after.t}, ${after.place}.'
              : 'В ближайшие недели занятий нет.',
          action: 'Открыть расписание',
          onAction: () => context.goTab('cal'),
        )
      else ...[
        _NowCard(l: hero, live: cur != null, now: now, flash: app.flash.contains(hero.id)),
        Builder(builder: (context) {
          final rest = les.where((l) => l != hero && l.start.isAfter(hero.start)).toList();
          final n = rest.where((l) => !l.off).length;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SecHead('Дальше сегодня', count: n > 0 ? plural(n, pPairs) : null, link: 'Расписание', onLink: () => context.goTab('cal')),
            rest.isEmpty ? const NoLessons('Больше пар сегодня нет') : Timeline(rest, prev: hero),
          ]);
        }),
      ],
      const _Tasks(),
      const _Exams(),
    ]);
  }
}

class HomeHeader extends StatelessWidget {
  const HomeHeader({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.app, c = context.c, me = app.me;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 14),
      child: Row(children: [
        Press(onTap: () => context.goTab('me'), label: 'Открыть профиль', child: Avatar(size: 44)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Привет, ${me?.firstName ?? ''}', style: Fonts.serif(22, w: 600, color: c.ink, height: 1.15)),
            const SizedBox(height: 2),
            Text(me?.groupLine ?? '', style: Fonts.sans(13, color: c.ink2)),
          ]),
        ),
        RoundBtn(icon: 'bell', label: 'Уведомления: ${app.unread} новых', badge: app.unread, onTap: () => openNotifications(context)),
      ]),
    );
  }
}

/// Шапка разделов: «Расписание / 5 семестр · …» и колокольчик.
class TitleHeader extends StatelessWidget {
  const TitleHeader(this.title, {super.key, this.sub, this.bell = true});
  final String title;
  final String? sub;
  final bool bell;
  @override
  Widget build(BuildContext context) {
    final c = context.c, app = context.app;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 14),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Fonts.serif(30, color: c.ink, height: 1.1, spacing: -.3)),
            if (sub != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(sub!, style: Fonts.sans(14, w: 500, color: c.ink2))),
          ]),
        ),
        if (bell) RoundBtn(icon: 'bell', label: 'Уведомления', badge: app.unread, onTap: () => openNotifications(context)),
      ]),
    );
  }
}

class _QuickRow extends StatelessWidget {
  const _QuickRow({this.building});
  final String? building;
  @override
  Widget build(BuildContext context) {
    final app = context.app, c = context.c;
    final tw = app.tomorrow() == addDays(todayKey(), 1) ? 'Завтра' : wd[weekdayIdx(app.tomorrow())];
    Widget b(String icon, String t, VoidCallback onTap) => Expanded(
          child: Press(
            scale: .94, label: t, onTap: onTap,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 4),
              padding: const EdgeInsets.fromLTRB(4, 10, 4, 9),
              decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: c.line)),
              child: Column(children: [
                Ic(icon, size: 20, color: c.blue), const SizedBox(height: 5),
                FittedBox(fit: BoxFit.scaleDown, child: Text(t, maxLines: 1, style: Fonts.sans(12.5, w: 600, color: c.ink))),
              ]),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(children: [
        b('map', 'Карта', () => openMap(context, building)),
        b('doc', 'Справка', () => openCertificate(context)),
        b('plus', 'Новое ДЗ', () => openAddHomework(context)),
        b('cal', tw, () { ScheduleScreen.openDay = app.tomorrow(); context.goTab('cal'); }),
      ]),
    );
  }
}

class _NowCard extends StatelessWidget {
  const _NowCard({required this.l, required this.live, required this.now, required this.flash});
  final Lesson l;
  final bool live, flash;
  final DateTime now;
  @override
  Widget build(BuildContext context) {
    final c = context.c, ch = l.changes;
    final left = (l.end.difference(now).inSeconds / 60).ceil().clamp(1, 999);
    final pct = (now.difference(l.start).inSeconds / l.end.difference(l.start).inSeconds).clamp(0.0, 1.0);
    final toStart = (l.start.difference(now).inSeconds / 60).ceil().clamp(1, 99999);
    final border = ch.isNotEmpty ? c.warn : live ? c.blue : c.line;
    final room = l.remote
        ? Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('Онлайн', style: Fonts.serif(30, color: live ? c.blue : c.ink, height: .9)), const SizedBox(width: 10),
            Expanded(child: Text('ссылка на подключение\nв карточке пары', style: Fonts.sans(14, color: c.ink2, height: 1.3))),
            Ic('chev', color: c.blue),
          ])
        : Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Flexible(child: Text(l.room, maxLines: 1, overflow: TextOverflow.ellipsis, style: Fonts.serif(44, color: live ? c.blue : c.ink, height: .9))),
            const SizedBox(width: 10),
            Expanded(child: Text('${l.place}\nаудитория${l.floorLabel.isNotEmpty ? ', ${l.floorLabel}' : ''}', style: Fonts.sans(14, color: c.ink2, height: 1.3))),
            Ic('chev', color: c.blue),
          ]);
    return Press(
      scale: .975,
      label: live ? 'Идёт сейчас: ${l.subject}, осталось $left минут' : 'Следующая пара: ${l.subject}',
      onTap: () => openLesson(context, l.id),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 600),
        padding: const EdgeInsets.fromLTRB(17, 16, 17, 15),
        decoration: BoxDecoration(
          color: live ? c.blueSoft : c.card,
          borderRadius: BorderRadius.circular(T.rLg),
          border: Border.all(color: border, width: live ? 1.5 : 1),
          boxShadow: flash ? const [BoxShadow(color: Color(0x99FFB938), blurRadius: 0, spreadRadius: 6)] : null,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Flexible(child: Container(
              padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
              decoration: BoxDecoration(
                  color: live ? AppColors.liveTag : c.paper, borderRadius: BorderRadius.circular(999), border: live ? null : Border.all(color: c.line)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (live) const _Pulse() else Ic('clock', size: 14, color: c.ink2),
                const SizedBox(width: 7),
                Flexible(child: Text(live ? 'Идёт сейчас' : 'Следующая пара', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: Fonts.sans(13, w: 600, color: live ? AppColors.liveTagInk : c.ink2))),
              ]),
            )),
            const SizedBox(width: 10),
            if (live)
              Text.rich(TextSpan(children: [
                TextSpan(text: '$left ', style: Fonts.serif(30, color: c.blue, height: 1)),
                TextSpan(text: 'мин осталось', style: Fonts.sans(14, w: 500, color: c.ink2)),
              ]), maxLines: 1),
          ]),
          const SizedBox(height: 12),
          if (live) ...[
            Text(l.subject, style: Fonts.serif(26, color: c.ink, height: 1.12, spacing: -.2)),
            const SizedBox(height: 4),
            Text('${kindName[l.kind]} · ${l.teacher}', style: Fonts.sans(14, color: c.ink2)),
          ] else ...[
            Text('Через ${duration(toStart)}', style: Fonts.serif(26, color: c.ink, height: 1.12, spacing: -.2)),
            const SizedBox(height: 4),
            Text(l.subject, style: Fonts.sans(16, w: 600, color: c.ink)),
            Text('${kindName[l.kind]} · ${l.teacher}', style: Fonts.sans(14, color: c.ink2)),
          ],
          const SizedBox(height: 14),
          room,
          if (ch.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(children: [Ic(ch.first.icon, size: 15, color: c.warn), const SizedBox(width: 6), Text(ch.first.flag, style: Fonts.sans(12.5, w: 700, color: c.warn))]),
            ),
          if (live) ...[
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: SizedBox(height: 6, child: Stack(children: [
                Container(color: c.blue.withValues(alpha: .2)),
                FractionallySizedBox(widthFactor: pct, child: Container(color: c.blue)),
              ])),
            ),
            const SizedBox(height: 8),
            Row(children: [Text(l.t, style: Fonts.sans(13, color: c.ink2)), const Spacer(), Text(l.e, style: Fonts.sans(13, color: c.ink2))]),
          ] else ...[
            const SizedBox(height: 14),
            Row(children: [Text('Начало ${l.t}', style: Fonts.sans(13, color: c.ink2)), const Spacer(), Text('конец ${l.e}', style: Fonts.sans(13, color: c.ink2))]),
          ],
        ]),
      ),
    );
  }
}

class _Pulse extends StatefulWidget {
  const _Pulse();
  @override
  State<_Pulse> createState() => _PulseState();
}

// Пульс заставляет рисовать кадры непрерывно: отдельный слой (RepaintBoundary), и на время прокрутки
// он замирает — кадры прокрутки не тратятся ещё и на него (scrolling — из ScreenScroll).
class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(seconds: 2));
  bool _motion = true;
  void _sync() {
    final run = _motion && !scrolling.value && !Perf.lite.value; // экономно — точка без кольца
    if (run && !_a.isAnimating) { _a.repeat(); } else if (!run && _a.isAnimating) { _a.stop(); }
  }
  @override
  void initState() { super.initState(); scrolling.addListener(_sync); Perf.lite.addListener(_sync); }
  @override
  void didChangeDependencies() { super.didChangeDependencies(); _motion = !MediaQuery.of(context).disableAnimations; _sync(); }
  @override
  void dispose() { scrolling.removeListener(_sync); Perf.lite.removeListener(_sync); _a.dispose(); super.dispose(); }
  @override
  // Расходящееся кольцо рисуем двумя кругами (CustomPainter), а не тенью: тень с меняющимся размером
  // Flutter в браузере рисует дорого, а здесь она перерисовывалась бы 60 раз в секунду.
  Widget build(BuildContext context) => RepaintBoundary(
        child: SizedBox(width: 9, height: 9, child: CustomPaint(painter: _PulsePainter(_a))),
      );
}

class _PulsePainter extends CustomPainter {
  _PulsePainter(this.a) : super(repaint: a);
  final Animation<double> a;
  final _fill = Paint()..color = AppColors.liveTagInk;
  final _ring = Paint();
  @override
  void paint(Canvas canvas, Size s) {
    final c = s.center(Offset.zero), r = s.width / 2, t = (a.value / .7).clamp(0.0, 1.0);
    if (t < 1) canvas.drawCircle(c, r + 8 * t, _ring..color = AppColors.liveTagInk.withValues(alpha: .55 * (1 - t)));
    canvas.drawCircle(c, r, _fill);
  }
  @override
  bool shouldRepaint(_PulsePainter o) => false;
}

/// «Задания и экзамены»: два ближайших ДЗ и ближайший экзамен.
/// «Задания»: три ближайших невыполненных ДЗ (остальные — «и ещё N»).
class _Tasks extends StatelessWidget {
  const _Tasks();
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final active = app.homework.where((h) => !h.done).toList()..sort((a, b) => a.days.compareTo(b.days));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SecHead('Задания', count: active.isEmpty ? null : '${active.length}', link: 'Все ДЗ', onLink: () => context.goTab('hw')),
      ListBox(margin: EdgeInsets.zero, children: [
        if (active.isEmpty) HRow(icon: 'check', title: 'Все задания сделаны', sub: 'Новые появятся здесь', onTap: () => context.goTab('hw')),
        for (final h in active.take(3)) () {
          final (b, tone) = dueBadge(h.days);
          final d = h.days;
          // плитка — сколько осталось: число дней или «!» (сегодня, просрочено)
          return HRow(icon: 'task', tone: tone, title: h.subject, sub: h.text, badge: b, onTap: () => context.goTab('hw'),
              lead: d >= 999 ? null : d < 0 ? LeadTile(icon: 'alert', tone: tone) : LeadTile(big: d == 0 ? '!' : '$d', small: d == 0 ? 'сегодня' : plural(d, pDays).split(' ').last, tone: tone));
        }(),
      ]),
      if (active.length > 3) Padding(padding: const EdgeInsets.fromLTRB(2, 8, 2, 0), child: Text('и ещё ${plural(active.length - 3, pTasks)}', style: Fonts.sans(14, color: context.c.ink3))),
    ]);
  }
}

/// «Экзамены»: два ближайших; ближе двух недель — красным.
class _Exams extends StatelessWidget {
  const _Exams();
  @override
  Widget build(BuildContext context) {
    final app = context.app, tk = todayKey();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SecHead('Экзамены', link: 'Оценки', onLink: () => context.goTab('grades')),
      ListBox(margin: EdgeInsets.zero, children: [
        if (app.exams.isEmpty) HRow(icon: 'chart', title: 'Экзамены не назначены', sub: 'Даты появятся, когда их утвердят', onTap: () => context.goTab('grades')),
        for (final e in app.exams.take(2)) () {
          final left = daysBetween(tk, dayKey(e.at));
          final k = dayKey(e.at);
          // плитка — дата экзамена, как в «Оценках»; ближе двух недель — красная
          return HRow(icon: 'chart', tone: left <= 14 ? 'bad' : '', title: e.subject, sub: '${ws[weekdayIdx(k)]}, ${hm(e.at)}${e.room.isNotEmpty ? ' · ауд. ${e.room}' : ''}',
              badge: left <= 0 ? 'сегодня' : 'через ${plural(left, pDays)}', badgeTone: left <= 14 ? 'bad' : '', onTap: () => context.goTab('grades'),
              lead: LeadTile(big: '${dayNum(k)}', small: monthsS[monthIdx(k)], tone: left <= 14 ? 'bad' : ''));
        }(),
      ]),
    ]);
  }
}

(String, String) dueBadge(int d) => d < 0 ? ('просрочено', 'bad') : d == 0 ? ('сегодня', 'bad') : d == 1 ? ('завтра', 'bad') : ('через ${plural(d, pDays)}', d <= 3 ? 'warn' : '');

/// Плитка-«число»: крупно — дни до срока или число месяца, мелко — подпись. Плотная заливка своего цвета
/// и тонкая рамка, чтобы не сливаться с карточкой (особенно в тёмной теме).
class LeadTile extends StatelessWidget {
  const LeadTile({super.key, this.big = '', this.small = '', this.tone = '', this.icon});
  final String big, small, tone;
  /// Вместо числа — значок (например, просроченное задание: подпись «просрочено» и так справа).
  final String? icon;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final col = tone == 'bad' ? c.bad : tone == 'warn' ? c.warn : c.blue;
    return Container(
      width: 46, height: 46,
      decoration: BoxDecoration(
        color: col.withValues(alpha: c.dark ? .2 : .13), borderRadius: BorderRadius.circular(13),
        border: Border.all(color: col.withValues(alpha: c.dark ? .45 : .3)),
      ),
      child: icon != null ? Center(child: Ic(icon!, size: 22, color: col)) : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Text(big, style: Fonts.serif(20, color: col, height: 1)),
        const SizedBox(height: 1),
        Text(small, maxLines: 1, style: Fonts.sans(9.5, w: 700, color: col, height: 1.1)),
      ]),
    );
  }
}

class HRow extends StatelessWidget {
  const HRow({super.key, required this.icon, required this.title, this.sub, this.badge, this.tone = '', String? badgeTone, this.onTap, this.lead})
      : badgeTone = badgeTone ?? tone;
  final String icon, title, tone, badgeTone;
  final String? sub, badge;
  final VoidCallback? onTap;
  /// Плитка слева вместо значка: число дней, дата.
  final Widget? lead;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    Color fg(String t) => t == 'bad' ? c.bad : t == 'warn' ? c.warn : c.blue;
    return Press(
      scale: .975, onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [
          lead ?? IconTile(icon, size: 42, bg: fg(tone).withValues(alpha: c.dark ? .2 : .13), fg: fg(tone)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Fonts.sans(15, w: 600, color: c.ink, height: 1.3)),
              if (sub != null) Text(sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: Fonts.sans(13, color: c.ink2)),
            ]),
          ),
          if (badge != null) Padding(padding: const EdgeInsets.only(left: 12), child: Text(badge!, style: Fonts.sans(12.5, w: 700, color: badgeTone.isEmpty ? c.ink3 : fg(badgeTone)))),
        ]),
      ),
    );
  }
}
