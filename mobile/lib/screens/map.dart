// Карта корпусов (docs/app-spec.md, раздел 12).
// Этап 1: зоны, выбор корпуса, вход, ориентир, этажи, пары сегодня, как добраться, маршрут.
// Нарисованные планы зон (GEO_OST, zoneKp, zoneRos в прототипе) — следующий этап (CustomPainter).
import 'package:flutter/widgets.dart';

import '../data/buildings.dart';
import '../data/models.dart';
import '../theme/tokens.dart';
import '../ui/panels.dart';
import '../ui/shell.dart';
import '../ui/widgets.dart';
import 'lesson_card.dart';

void openMap(BuildContext context, String? building) =>
    context.panels.open('Карта корпусов', (_) => _Map(initial: buildings.containsKey(building) ? building! : 'o36'));

class _Map extends StatefulWidget {
  const _Map({required this.initial});
  final String initial;
  @override
  State<_Map> createState() => _MapState();
}

class _MapState extends State<_Map> {
  late String b = widget.initial;

  @override
  Widget build(BuildContext context) {
    final app = context.app, c = context.c, info = buildings[b]!;
    final today = app.today.where((l) => l.b == b && !l.off).toList();
    final (cur, nx) = app.curNext();
    final inZone = buildings.values.where((x) => x.zone == info.zone).toList();
    Widget fact(String icon, String k, String v, {bool key = false}) => Container(
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconTile(icon, size: 36, radius: 11, bg: key ? AppColors.now : c.blueSoft, fg: key ? AppColors.nowInk : c.blue),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(k, style: Fonts.sans(12.5, color: c.ink3)),
              Text(v, style: Fonts.sans(14.5, color: c.ink, height: 1.4)),
            ])),
          ]),
        );
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
      Seg(items: [for (final z in zones.entries) (z.key, z.value)], value: info.zone,
          onChanged: (z) => setState(() => b = buildings.values.firstWhere((x) => x.zone == z).key)),
      if (inZone.length > 1)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final x in inZone)
              Press(
                scale: .94, label: x.name, onTap: () { haptic(); setState(() => b = x.key); },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(color: x.key == b ? c.blue : c.card, borderRadius: BorderRadius.circular(999), border: Border.all(color: x.key == b ? c.blue : c.line)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(x.name, style: Fonts.sans(14, w: 600, color: x.key == b ? const Color(0xFFFFFFFF) : c.ink)),
                    if (cur?.b == x.key || nx?.b == x.key) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(color: AppColors.now, borderRadius: BorderRadius.circular(8)),
                        child: Text(cur?.b == x.key ? 'Вы здесь' : 'Дальше', style: Fonts.sans(11, w: 700, color: AppColors.nowInk)),
                      ),
                    ],
                  ]),
                ),
              ),
          ]),
        ),
      CardBox(
        pad: EdgeInsets.zero,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(info.name, style: Fonts.serif(22, color: c.ink, height: 1.1)),
                const SizedBox(height: 4),
                Text(info.addr, style: Fonts.sans(13.5, color: c.ink2)),
              ])),
              if (today.isNotEmpty) Chip2('${today.length} ${today.length == 1 ? 'пара' : 'пары'} сегодня', icon: 'clock'),
            ]),
          ),
          fact('door', 'Вход', info.entrance, key: true),
          if (info.landmark != null) fact('pin', 'Ориентир', info.landmark!),
          fact('layers', 'Этажи и аудитории', info.floors),
          if (today.isNotEmpty) ...[
            Container(decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))), padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text('Сегодня здесь', style: Fonts.sans(12.5, color: c.ink3))),
            for (final l in today) _HereRow(l),
          ],
        ]),
      ),
      Padding(padding: const EdgeInsets.only(top: 16), child: RouteBlock(building: b)),
      const SecHead('Как добраться', top: 6),
      CardBox(
        pad: EdgeInsets.zero,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, h) in info.how.indexed)
            Container(
              decoration: BoxDecoration(border: i == 0 ? null : Border(top: BorderSide(color: c.line))),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                IconTile(h.icon, size: 36, radius: 11), const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(h.title, style: Fonts.sans(15, w: 600, color: c.ink, height: 1.3)),
                  const SizedBox(height: 3),
                  Text(h.text, style: Fonts.sans(14, color: c.ink2, height: 1.4)),
                ])),
              ]),
            ),
          Container(
            color: c.blueSoft,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Ic('info', size: 20, color: c.blue), const SizedBox(width: 10),
              Expanded(child: Text(info.note, style: Fonts.sans(14.5, color: c.ink, height: 1.4))),
            ]),
          ),
        ]),
      ),
    ]);
  }
}

class _HereRow extends StatelessWidget {
  const _HereRow(this.l);
  final Lesson l;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Press(
      scale: .985, onTap: () => openLesson(context, l.id),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          SizedBox(width: 48, child: Text(l.t, style: Fonts.sans(15, w: 700, color: c.ink))),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.subject, style: Fonts.sans(15, w: 500, color: c.ink)),
            Text('Ауд. ${l.room} · ${kindName[l.kind]}', style: Fonts.sans(13, color: c.ink2)),
          ])),
          Ic('chev', size: 18, color: c.ink3),
        ]),
      ),
    );
  }
}
