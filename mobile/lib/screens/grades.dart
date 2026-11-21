// «Оценки»: ближайшие экзамены и прошлые сессии. Баллов и среднего балла нет (решение 2026-10-15).
import 'package:flutter/widgets.dart';

import '../core/time.dart';
import '../theme/tokens.dart';
import '../ui/shell.dart';
import '../ui/widgets.dart';
import 'home.dart';

class GradesScreen extends StatefulWidget {
  const GradesScreen({super.key});
  @override
  State<GradesScreen> createState() => _GradesScreenState();
}

class _GradesScreenState extends State<GradesScreen> {
  int? sem;

  @override
  Widget build(BuildContext context) {
    final app = context.app, c = context.c, tk = todayKey();
    final ss = app.sessions.take(4).toList();
    final cur = ss.isEmpty ? null : ss.firstWhere((s) => s.semester == sem, orElse: () => ss.first);
    return ScreenScroll(children: [
      TitleHeader('Оценки', sub: '${app.me?.semester ?? ''} семестр'),
      const SecHead('Ближайшие экзамены', top: 0),
      if (app.exams.isEmpty) Hint('Даты экзаменов ещё не назначены.', pad: const EdgeInsets.fromLTRB(2, 0, 2, 6)),
      for (final e in app.exams) () {
        final k = dayKey(e.at), left = daysBetween(tk, k), soon = left <= 14;
        return CardBox(
          margin: const EdgeInsets.only(bottom: 8),
          radius: T.rMd,
          pad: const EdgeInsets.fromLTRB(12, 12, 14, 12),
          child: Row(children: [
            Container(
              width: 56, padding: const EdgeInsets.fromLTRB(0, 7, 0, 6),
              decoration: BoxDecoration(color: c.blueSoft, borderRadius: BorderRadius.circular(12)),
              child: Column(children: [
                Text('${dayNum(k)}', style: Fonts.serif(24, color: c.accentText, height: 1)),
                Text('${monthsS[monthIdx(k)]}, ${ws[weekdayIdx(k)].toLowerCase()}', style: Fonts.sans(12, w: 600, color: c.accentText)),
              ]),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${e.subject}${e.credit ? ' · зачёт' : ''}', style: Fonts.sans(15.5, w: 600, color: c.ink, height: 1.3)),
                const SizedBox(height: 3),
                Text('${e.teacher} · ${left == 0 ? 'сегодня' : 'через $left дн.'} · ${hm(e.at)}${e.room.isNotEmpty ? ', ${e.building}, ауд. ${e.room}' : ''}',
                    style: Fonts.sans(13.5, w: soon ? 600 : 400, color: soon ? c.warn : c.ink2)),
              ]),
            ),
          ]),
        );
      }(),
      const SecHead('Прошлые сессии'),
      if (cur == null)
        Hint('Прошлых сессий пока нет.', pad: const EdgeInsets.fromLTRB(2, 0, 2, 6))
      else ...[
        Seg(
          items: [for (final s in ss) ('${s.semester}', '${s.semester} семестр')],
          value: '${cur.semester}',
          onChanged: (v) => setState(() => sem = int.parse(v)),
          margin: const EdgeInsets.only(bottom: 14),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(2, 0, 2, 8), child: Text(cur.title, style: Fonts.sans(13, w: 600, color: c.ink2))),
        // при смене семестра въезжают все строки (KeyedSubtree перезапускает анимацию)
        KeyedSubtree(
          key: ValueKey(cur.semester),
          child: Column(children: [
            for (final (i, (subj, kind, mark)) in cur.results.indexed)
              _Stagger(
                i: i,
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
          ]),
        ),
      ],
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
  const _Stagger({required this.i, required this.child});
  final int i;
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
  void dispose() { _a.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _a,
        builder: (_, child) { final t = T.ease.transform(_a.value); return Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 8 * (1 - t)), child: child)); },
        child: widget.child,
      );
}
