// Карточка пары (docs/app-spec.md, раздел 7).
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/time.dart';
import '../data/buildings.dart';
import '../data/models.dart';
import '../theme/tokens.dart';
import '../ui/lessons.dart';
import '../ui/panels.dart';
import '../ui/shell.dart';
import '../ui/widgets.dart';
import 'gates.dart';
import 'map.dart';

void openLesson(BuildContext context, String id) {
  if (context.appRead.lesson(id) == null) { openGone(context); return; }
  context.panels.open('Пара', (context) => _LessonBody(id: id));
}

class _LessonBody extends StatelessWidget {
  const _LessonBody({required this.id});
  final String id;
  @override
  Widget build(BuildContext context) {
    final app = context.app, c = context.c, l = app.lesson(id);
    if (l == null) return const Center(child: GoneBody());
    final kc = kindColor(context, l.kind), now = Clock.now(), tk = todayKey();
    final when = l.isNow(now)
        ? [TextSpan(text: 'Идёт сейчас', style: Fonts.sans(15, w: 700, color: c.ink)), TextSpan(text: ' · осталось ${(l.end.difference(now).inSeconds / 60).ceil()} мин')]
        : l.date == tk
            ? [TextSpan(text: 'Сегодня', style: Fonts.sans(15, w: 700, color: c.ink)), TextSpan(text: ', ${dayNum(tk)} ${months[monthIdx(tk)]}')]
            : [TextSpan(text: dayLabel(l.date))];
    final known = buildings.containsKey(l.b);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
      Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: kc.withValues(alpha: .13), borderRadius: BorderRadius.circular(999)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: kc, shape: BoxShape.circle)), const SizedBox(width: 8),
            Text(kindName[l.kind]!, style: Fonts.sans(14, w: 700, color: kc)),
          ]),
        ),
      ),
      const SizedBox(height: 14),
      Text(l.subject, style: Fonts.serif(32, color: c.ink, height: 1.1, spacing: -.3)),
      const SizedBox(height: 6),
      Text.rich(TextSpan(style: Fonts.sans(15, color: c.ink2), children: when)),
      const SizedBox(height: 16),
      for (final ch in l.changes) Alert(ch.text, icon: ch.icon, bad: l.off),
      if (!l.remote && !l.off && known) RouteBlock(building: l.b!),
      ListBox(radius: T.rLg, margin: EdgeInsets.zero, children: [
        _Row('clock', 'Время', '${l.t}–${l.e}', duration(l.minutes)),
        l.remote
            ? const _Row('link', 'Место', 'Дистанционно', 'Подключение по ссылке ниже')
            : _Row('pin', 'Аудитория и место', 'Аудитория ${l.room}', '${l.place}${l.floorLabel.isNotEmpty ? ', ${l.floorLabel}' : ''}'),
        if (!l.remote && known)
          Press(
            scale: .985, label: 'Вход в корпус, показать на карте',
            onTap: () => openMap(context, l.b),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(children: [
                const IconTile('door'), const SizedBox(width: 14),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Вход в корпус', style: Fonts.sans(13, w: 500, color: c.ink3)),
                  Text('Показать на карте', style: Fonts.sans(18, w: 600, color: c.accentText)),
                ])),
                Ic('chev', size: 20, color: c.ink3),
              ]),
            ),
          ),
        _Row('user', 'Преподаватель', l.teacher.isEmpty ? 'не указан' : l.teacher),
        _Row('task', 'Тип занятия', kindName[l.kind]!, kindInfo[l.kind]),
        if (l.subgroup.isNotEmpty) _Row('users', 'Группы', l.subgroup),
        if (l.url != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const IconTile('link'), const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Ссылка на подключение', style: Fonts.sans(13, w: 500, color: c.ink3)),
                Text(l.link ?? '', style: Fonts.sans(16, w: 600, color: c.ink)),
                const SizedBox(height: 8),
                Btn('Подключиться', small: true, onTap: () => launchUrl(Uri.parse(l.url!), mode: LaunchMode.externalApplication)),
              ])),
            ]),
          ),
      ]),
    ]);
  }
}

class _Row extends StatelessWidget {
  const _Row(this.icon, this.k, this.v, [this.s]);
  final String icon, k, v;
  final String? s;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        IconTile(icon), const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k, style: Fonts.sans(13, w: 500, color: c.ink3)),
          const SizedBox(height: 2),
          Text(v, style: Fonts.sans(18, w: 600, color: c.ink, height: 1.25)),
          if (s != null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(s!, style: Fonts.sans(14, color: c.ink2, height: 1.4))),
        ])),
      ]),
    );
  }
}

/// «Маршрут до корпуса»: выбор навигатора, выбранный запоминается.
class RouteBlock extends StatefulWidget {
  const RouteBlock({super.key, required this.building});
  final String building;
  @override
  State<RouteBlock> createState() => _RouteBlockState();
}

class _RouteBlockState extends State<RouteBlock> {
  bool more = false;
  @override
  Widget build(BuildContext context) {
    final app = context.app, c = context.c, fav = app.pref('maps');
    void go(String k) { app.setPref('maps', k); launchUrl(routeUri(k, widget.building), mode: LaunchMode.externalApplication); }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        navApps.containsKey(fav)
            ? Btn('Маршрут в ${navApps[fav]!.$2}', icon: 'route', onTap: () => go(fav))
            : Btn('Маршрут до корпуса', icon: 'route', onTap: () { haptic(); setState(() => more = !more); }),
        if (navApps.containsKey(fav))
          Press(onTap: () { haptic(); setState(() => more = !more); },
              child: Padding(padding: const EdgeInsets.only(top: 10), child: Text('Другой навигатор', textAlign: TextAlign.center, style: Fonts.sans(14, w: 500, color: c.accentText)))),
        if (more)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(children: [
              for (final e in navApps.entries)
                Expanded(child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Press(
                    onTap: () => go(e.key),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10), alignment: Alignment.center,
                      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(999), border: Border.all(color: c.line)),
                      child: Text(e.value.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: Fonts.sans(13.5, w: 600, color: c.ink)),
                    ),
                  ),
                )),
            ]),
          ),
      ]),
    );
  }
}
