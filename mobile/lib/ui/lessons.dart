// Лента пар — общий элемент Главной и «Пар» (docs/app-spec.md, раздел 5).
import 'package:flutter/widgets.dart';

import '../core/time.dart';
import '../data/buildings.dart';
import '../data/models.dart';
import '../screens/lesson_card.dart';
import '../theme/tokens.dart';
import 'widgets.dart';

Color kindColor(BuildContext c, Kind k) => switch (k) {
      Kind.lec => c.c.lec, Kind.sem => c.c.sem, Kind.prac => c.c.prac, Kind.lab => c.c.lab, Kind.exam => c.c.exam,
    };

int _min(String s) => int.parse(s.substring(0, 2)) * 60 + int.parse(s.substring(3));
int gapMin(String a, String b) => _min(b) - _min(a);

class Timeline extends StatelessWidget {
  const Timeline(this.lessons, {super.key, this.prev});
  final List<Lesson> lessons;
  final Lesson? prev;
  @override
  Widget build(BuildContext context) {
    final out = <Widget>[];
    var p = prev;
    for (final l in lessons) {
      if (p != null) { final g = Between.of(p, l); if (g != null) out.add(g); }
      out.add(LessonRow(l));
      p = l;
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: out);
  }
}

class LessonRow extends StatelessWidget {
  const LessonRow(this.l, {super.key});
  final Lesson l;
  @override
  Widget build(BuildContext context) {
    final c = context.c, kc = kindColor(context, l.kind), ch = l.changes, off = l.off;
    final bg = off ? c.badSoft : ch.isNotEmpty ? c.warnSoft : c.card;
    final border = off ? c.bad : ch.isNotEmpty ? c.warn : c.line;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        width: 48,
        child: Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.t, style: Fonts.sans(14, w: 600, color: c.ink)),
            const SizedBox(height: 2),
            Text(l.e, style: Fonts.sans(14, color: c.ink3)),
          ]),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Press(
          scale: .975,
          label: '${l.subject}, ${l.t}${l.remote ? ', дистанционно' : ', аудитория ${l.room}'}${off ? ', отменена' : ''}',
          onTap: () => openLesson(context, l.id),
          child: Container(
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(T.rMd), border: Border.all(color: border)),
            child: Stack(children: [
              Positioned(left: 0, top: 12, bottom: 12, child: Container(width: 4, decoration: BoxDecoration(color: kc, borderRadius: const BorderRadius.horizontal(right: Radius.circular(3))))),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (ch.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: Row(children: [
                        Ic(ch.first.icon, size: 15, color: off ? c.bad : c.warn), const SizedBox(width: 6),
                        Text(ch.first.flag, style: Fonts.sans(12.5, w: 700, color: off ? c.bad : c.warn)),
                      ]),
                    ),
                  Text(l.subject, style: Fonts.sans(15.5, w: 600, color: c.ink, height: 1.3).copyWith(decoration: off ? TextDecoration.lineThrough : null)),
                  const SizedBox(height: 5),
                  Wrap(spacing: 12, runSpacing: 4, children: [
                    Text(kindName[l.kind]!, style: Fonts.sans(13.5, w: 600, color: kc)),
                    if (l.teacher.isNotEmpty) Text(l.teacher, style: Fonts.sans(13.5, color: c.ink2)),
                    if (l.subgroup.isNotEmpty) Text(l.subgroup, style: Fonts.sans(13.5, color: c.ink2)),
                  ]),
                  const SizedBox(height: 3),
                  l.remote
                      ? Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                          Row(mainAxisSize: MainAxisSize.min, children: [Ic('link', size: 13, color: c.accentText), const SizedBox(width: 4), Text('Дистанционно', style: Fonts.sans(13, w: 600, color: c.accentText))]),
                          Text('ссылка в карточке', style: Fonts.sans(13.5, color: c.ink2)),
                        ])
                      : Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            Ic('pin', size: 14, color: c.ink3), const SizedBox(width: 4),
                            Flexible(child: Text(l.place, maxLines: 2, overflow: TextOverflow.ellipsis, style: Fonts.sans(13.5, color: c.ink2))),
                          ]),
                          if (l.room.isNotEmpty) Text('ауд. ${l.room}', style: Fonts.sans(13.5, w: 600, color: c.ink)),
                        ]),
                ]),
              ),
            ]),
          ),
        ),
      ),
    ]);
  }
}

/// Плашка между парами: окно, смена корпуса, дорога.
class Between extends StatelessWidget {
  const Between._(this.icon, this.title, this.text, {this.warn = false, this.move = false});
  final String icon, title, text;
  final bool warn, move;

  static Widget? of(Lesson a, Lesson l) {
    if (l.off || a.off) return null;
    final g = gapMin(a.e, l.t), remote = a.remote || l.remote, moved = a.b != l.b && !remote;
    if (g >= 45) return Between._('coffee', 'Окно ${duration(g)}', 'Следующая пара в ${l.t}${l.remote ? ', дистанционно' : moved ? ', ${l.place}' : ''}');
    if (!moved) return null;
    if ({a.b, l.b}.containsAll({'o381', 'o382'})) {
      return Between._('swap', 'Смена корпуса', '${a.place} → ${l.place}, $g мин. Можно пройти внутри: переход на 2 и 3 этажах.', move: true);
    }
    final hard = (farBuildings.contains(a.b) || farBuildings.contains(l.b)) && g < 40;
    return Between._('swap', hard ? 'Дорога' : 'Смена корпуса', '${a.place} → ${l.place}, $g мин', move: true, warn: hard);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final fg = warn ? c.warn : c.ink2;
    return Container(
      margin: const EdgeInsets.fromLTRB(60, 2, 0, 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: warn ? c.warnSoft : null,
        borderRadius: BorderRadius.circular(T.rMd),
        border: Border.all(color: warn ? c.warn : c.line, width: 1.5),
      ),
      child: Row(children: [
        Ic(icon, size: 22, color: warn ? c.warn : move ? c.ink3 : c.sem),
        const SizedBox(width: 10),
        Expanded(
          child: Text.rich(TextSpan(children: [
            TextSpan(text: '$title\n', style: Fonts.sans(14, w: 600, color: warn ? c.warn : c.ink)),
            TextSpan(text: text, style: Fonts.sans(14, color: fg, height: 1.35)),
          ])),
        ),
      ]),
    );
  }
}

/// Строка «Пар нет».
class NoLessons extends StatelessWidget {
  const NoLessons(this.text, {super.key, this.title});
  final String text;
  final String? title;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    if (title == null) return Padding(padding: const EdgeInsets.fromLTRB(60, 0, 2, 6), child: Text(text, style: Fonts.sans(14, color: c.ink3)));
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 20),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(T.rMd), border: Border.all(color: c.line, width: 1.5)),
      child: Row(children: [
        Ic('coffee', color: c.sem), const SizedBox(width: 10),
        Text.rich(TextSpan(children: [TextSpan(text: '$title\n', style: Fonts.sans(14, w: 600, color: c.ink)), TextSpan(text: text, style: Fonts.sans(14, color: c.ink2))])),
      ]),
    );
  }
}

String dayParity(String k) => academicWeek(k).isEven ? 'чётная' : 'нечётная';
