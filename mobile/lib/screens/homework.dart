// «ДЗ»: активные по сроку, выполненные свёрнуты под «Выполненные · N», отметка — конфетти.
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../core/time.dart';
import '../data/models.dart';
import '../theme/tokens.dart';
import '../ui/shell.dart';
import '../ui/widgets.dart';
import 'forms.dart';
import 'home.dart';

/// Цвет срока: красный — просрочено/сегодня/завтра, жёлтый — 2–3 дня, зелёный — 4 и больше.
String dueLevel(int d) => d <= 1 ? 'red' : d <= 3 ? 'yel' : 'grn';

String dueWord(Homework h) {
  if (h.due == null) return 'Без срока';
  final d = h.days, k = dayKey(h.due!), t = hm(h.due!);
  return d < 0 ? 'Просрочено, ${dayNum(k)} ${months[monthIdx(k)]}' : d == 0 ? 'Сегодня, $t' : d == 1 ? 'Завтра, $t' : '${ws[weekdayIdx(k)]}, ${dayNum(k)} ${months[monthIdx(k)]}';
}

class DueBadge extends StatelessWidget {
  const DueBadge(this.level, this.text, {super.key});
  final String level, text;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final (bg, fg, icon) = switch (level) { 'red' => (c.badSoft, c.bad, 'alert'), 'yel' => (c.warnSoft, c.warn, 'clock'), _ => (c.okSoft, c.ok, 'clock') };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [Ic(icon, size: 14, color: fg), const SizedBox(width: 5), Text(text, style: Fonts.sans(13, w: 700, color: fg))]),
    );
  }
}

class HomeworkScreen extends StatefulWidget {
  const HomeworkScreen({super.key});
  @override
  State<HomeworkScreen> createState() => _HomeworkScreenState();
}

class _HomeworkScreenState extends State<HomeworkScreen> {
  final _confetti = GlobalKey<_ConfettiState>();

  @override
  Widget build(BuildContext context) {
    final app = context.app, c = context.c, open = app.pref('hw-done') == '1';
    final act = app.homework.where((h) => !h.done).toList()..sort((a, b) => a.days.compareTo(b.days));
    final done = app.homework.where((h) => h.done).toList();
    return Stack(children: [
      ScreenScroll(
        fab: Press(
          scale: .94, label: 'Добавить задание', onTap: () => openAddHomework(context),
          child: Container(
            height: 52, padding: const EdgeInsets.fromLTRB(16, 0, 20, 0),
            // тень только в тёмной теме: в светлой тёмная кнопка и так видна, а тень ложилась пятном на список
            decoration: BoxDecoration(color: c.solid, borderRadius: BorderRadius.circular(26),
                boxShadow: c.dark ? const [BoxShadow(color: Color(0x990B1B3A), blurRadius: 24, spreadRadius: -8, offset: Offset(0, 10))] : null),
            child: Row(mainAxisSize: MainAxisSize.min, children: [Ic('plus', color: c.onSolid), const SizedBox(width: 8), Text('Добавить', style: Fonts.sans(15, w: 600, color: c.onSolid))]),
          ),
        ),
        children: [
          TitleHeader('Домашние задания', sub: 'Активных: ${act.length}'),
          if (app.homework.isEmpty) Hint('Заданий нет.', pad: const EdgeInsets.fromLTRB(2, 0, 2, 6)),
          for (final h in act) _HwCard(h: h, onDone: _done),
          if (done.isNotEmpty)
            Press(
              scale: .975,
              onTap: () => app.setPref('hw-done', open ? '' : '1'),
              child: Container(
                margin: const EdgeInsets.fromLTRB(0, 6, 0, 10),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(T.rMd), border: Border.all(color: c.line)),
                child: Row(children: [
                  Ic('check', size: 20, color: c.ok), const SizedBox(width: 10),
                  Text('Выполненные', style: Fonts.sans(15, w: 600, color: c.ink2)),
                  const Spacer(),
                  Text('${done.length}', style: Fonts.sans(15, w: 500, color: c.ink3)), const SizedBox(width: 6),
                  AnimatedRotation(turns: open ? .25 : 0, duration: const Duration(milliseconds: 250), child: Ic('chev', size: 18, color: c.ink3)),
                ]),
              ),
            ),
          if (open) for (final h in done) _HwCard(h: h, onDone: _done),
        ],
      ),
      Positioned.fill(child: IgnorePointer(child: _Confetti(key: _confetti))),
    ]);
  }

  void _done(Homework h, Offset at) {
    final becameDone = !h.done;
    context.appRead.toggleHomework(h);
    if (becameDone) { haptic(); if (!MediaQuery.of(context).disableAnimations) _confetti.currentState?.burst(at); }
  }
}

class _HwCard extends StatelessWidget {
  const _HwCard({required this.h, required this.onDone});
  final Homework h;
  final void Function(Homework, Offset) onDone;
  @override
  Widget build(BuildContext context) {
    final c = context.c, lv = h.done ? 'grn' : dueLevel(h.days < 0 ? 0 : h.days);
    final strike = h.done ? TextDecoration.lineThrough : null;
    return CardBox(
      margin: const EdgeInsets.only(bottom: 10), radius: T.rMd, pad: const EdgeInsets.all(14),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Builder(builder: (bc) => Press(
              label: 'Выполнено: ${h.subject}',
              onTap: () {
                final box = bc.findRenderObject() as RenderBox;
                onDone(h, box.localToGlobal(box.size.center(Offset.zero)));
              },
              child: _Check(done: h.done),
            )),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(h.subject, style: Fonts.sans(15.5, w: 600, color: h.done ? c.ink3 : c.ink).copyWith(decoration: strike)),
            const SizedBox(height: 3),
            Text(h.text, style: Fonts.sans(14, color: h.done ? c.ink3 : c.ink2, height: 1.4).copyWith(decoration: strike)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              DueBadge(lv, dueWord(h)),
              Text(h.author, style: Fonts.sans(13, color: c.ink2)),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// Кружок-отметка; при отметке галочка «пружинит» (0,6 → 1,18 → 1 за 420 мс).
class _Check extends StatelessWidget {
  const _Check({required this.done});
  final bool done;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return TweenAnimationBuilder<double>(
      key: ValueKey(done),
      tween: Tween(begin: done ? .6 : 1, end: 1),
      duration: const Duration(milliseconds: 420),
      curve: const _Spring(),
      builder: (_, s, __) => Transform.scale(
        scale: s,
        child: Container(
          width: 28, height: 28, margin: const EdgeInsets.only(top: 1),
          decoration: BoxDecoration(color: done ? c.ok : null, shape: BoxShape.circle, border: Border.all(color: done ? c.ok : c.ink3, width: 2)),
          alignment: Alignment.center,
          child: done ? const Ic('check', size: 16, color: Color(0xFFFFFFFF)) : null,
        ),
      ),
    );
  }
}

class _Spring extends Curve {
  const _Spring();
  @override
  // от 0,6 до 1,18 (доля 1,45 пути) к 55 % времени, затем к 1
  double transformInternal(double t) => t < .55 ? 1.45 * (t / .55) : 1.45 - .45 * ((t - .55) / .45);
}

/// 36 конфетти из точки нажатия (≈1 с).
class _Confetti extends StatefulWidget {
  const _Confetti({super.key});
  @override
  State<_Confetti> createState() => _ConfettiState();
}

class _ConfettiState extends State<_Confetti> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300));
  final _parts = <(double, double, double, Color, bool)>[];
  Offset _at = Offset.zero;
  @override
  void dispose() { _a.dispose(); super.dispose(); }

  void burst(Offset global) {
    final c = context.c, r = Random();
    final box = context.findRenderObject() as RenderBox;
    _at = box.globalToLocal(global);
    final colors = [c.blue, AppColors.now, c.ok, const Color(0xFFF472B6), const Color(0xFF22D3EE), const Color(0xFFA78BFA)];
    _parts..clear()..addAll(List.generate(36, (i) {
      final a = r.nextDouble() * pi * 2, v = 55 + r.nextDouble() * 95;
      return (cos(a) * v, sin(a) * v - 80, r.nextDouble() * 720 - 360, colors[i % colors.length], i % 3 == 0);
    }));
    _a.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _a,
        builder: (_, __) => _a.isAnimating ? CustomPaint(painter: _ConfettiPainter(_parts, _at, _a.value)) : const SizedBox.expand(),
      );
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter(this.parts, this.at, this.t);
  final List<(double, double, double, Color, bool)> parts;
  final Offset at;
  final double t;
  @override
  void paint(Canvas canvas, Size size) {
    final e = const Cubic(.2, .7, .4, 1).transform(t);
    for (final (x, y, rot, color, round) in parts) {
      final px = at.dx + x * (e < .5 ? e * 2 : 1 + (e - .5) * .6), py = at.dy + (e < .5 ? y * e * 2 : y + 150 * (e - .5) * 2);
      final o = t < .5 ? 1.0 : 1 - (t - .5) * 2;
      canvas.save();
      canvas.translate(px, py);
      canvas.rotate(rot * e * pi / 180);
      final p = Paint()..color = color.withValues(alpha: o.clamp(0, 1));
      round ? canvas.drawCircle(Offset.zero, 4.5, p) : canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-4, -6.5, 8, 13), const Radius.circular(2)), p);
      canvas.restore();
    }
  }
  @override
  bool shouldRepaint(_ConfettiPainter o) => true;
}
