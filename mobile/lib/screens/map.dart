// Карта корпусов (docs/app-spec.md, раздел 12).
// Зоны с планом (map_plans.dart), выбор корпуса нажатием, вход, ориентир, этажи, пары сегодня, как добраться, маршрут.
import 'package:flutter/widgets.dart';

import '../data/buildings.dart';
import '../data/models.dart';
import '../theme/tokens.dart';
import '../ui/panels.dart';
import '../ui/shell.dart';
import '../ui/widgets.dart';
import 'lesson_card.dart';
import 'map_plans.dart';

void openMap(BuildContext context, String? building) => context.panels.open(
    'Карта корпусов',
    (_) => _Map(initial: buildings.containsKey(building) ? building! : 'o36'));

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
    Widget fact(String icon, String k, String v, {bool key = false}) =>
        Container(
          decoration:
              BoxDecoration(border: Border(top: BorderSide(color: c.line))),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconTile(icon,
                size: 36,
                radius: 11,
                bg: key ? AppColors.now : c.blueSoft,
                fg: key ? AppColors.nowInk : c.blue),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(k, style: Fonts.sans(12.5, color: c.ink3)),
                  Text(v, style: Fonts.sans(14.5, color: c.ink, height: 1.4)),
                ])),
          ]),
        );
    return ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Seg(
              items: [for (final z in zones.entries) (z.key, z.value)],
              value: info.zone,
              onChanged: (z) => setState(() =>
                  b = buildings.values.firstWhere((x) => x.zone == z).key)),
          // план зоны: здание выбирается нажатием; счётчик пар сегодня, «Вы здесь» / «Дальше»
          CardBox(
            pad: EdgeInsets.zero,
            margin: const EdgeInsets.only(bottom: 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(T.rLg),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ZonePlan(
                      zone: info.zone,
                      state: PlanState(
                        selected: b,
                        counts: {
                          for (final x in inZone)
                            x.key: app.today
                                .where((l) => l.b == x.key && !l.off)
                                .length
                        },
                        here: cur?.b,
                        next: nx != null && nx.b != cur?.b ? nx.b : null,
                      ),
                      onSelect: (k) {
                        haptic();
                        setState(() => b = k);
                      },
                    ),
                    Legend(zone: info.zone),
                  ]),
            ),
          ),
          CardBox(
            pad: EdgeInsets.zero,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                    child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                Text(info.name,
                                    style: Fonts.serif(22,
                                        color: c.ink, height: 1.1)),
                                const SizedBox(height: 4),
                                Text(info.addr,
                                    style: Fonts.sans(13.5, color: c.ink2)),
                              ])),
                          if (today.isNotEmpty)
                            Chip2(
                                '${today.length} ${today.length == 1 ? 'пара' : 'пары'} сегодня',
                                icon: 'clock'),
                        ]),
                  ),
                  fact('door', 'Вход', info.entrance, key: true),
                  if (info.landmark != null)
                    fact('pin', 'Ориентир', info.landmark!),
                  fact('layers', 'Этажи и аудитории', info.floors),
                  if (today.isNotEmpty) ...[
                    Container(
                        decoration: BoxDecoration(
                            border: Border(top: BorderSide(color: c.line))),
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: Text('Сегодня здесь',
                            style: Fonts.sans(12.5, color: c.ink3))),
                    for (final l in today) _HereRow(l),
                  ],
                ]),
          ),
          Padding(
              padding: const EdgeInsets.only(top: 16),
              child: RouteBlock(building: b)),
          const SecHead('Как добраться', top: 6),
          CardBox(
            pad: EdgeInsets.zero,
            clip: true, // голубая подсказка внизу — по скруглению
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, h) in info.how.indexed)
                    Container(
                      decoration: BoxDecoration(
                          border: i == 0
                              ? null
                              : Border(top: BorderSide(color: c.line))),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                      child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            IconTile(h.icon, size: 36, radius: 11),
                            const SizedBox(width: 12),
                            Expanded(
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                  Text(h.title,
                                      style: Fonts.sans(15,
                                          w: 600, color: c.ink, height: 1.3)),
                                  const SizedBox(height: 3),
                                  Text(h.text,
                                      style: Fonts.sans(14,
                                          color: c.ink2, height: 1.4)),
                                ])),
                          ]),
                    ),
                  Container(
                    color: c.blueSoft,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Ic('info', size: 20, color: c.blue),
                          const SizedBox(width: 10),
                          Expanded(
                              child: Text(info.note,
                                  style: Fonts.sans(14.5,
                                      color: c.ink, height: 1.4))),
                        ]),
                  ),
                ]),
          ),
          if (buildingPhotos[b] != null) ...[
            const SecHead('Как найти'),
            _Photos(photos: buildingPhotos[b]!),
            const Hint('Снимки Яндекс Карт, для внутреннего макета.',
                pad: EdgeInsets.fromLTRB(2, 8, 2, 0)),
          ],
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
      scale: .985,
      onTap: () => openLesson(context, l.id),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          SizedBox(
              width: 48,
              child: Text(l.t, style: Fonts.sans(15, w: 700, color: c.ink))),
          const SizedBox(width: 10),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(l.subject, style: Fonts.sans(15, w: 500, color: c.ink)),
                Text('Ауд. ${l.room} · ${kindName[l.kind]}',
                    style: Fonts.sans(13, color: c.ink2)),
              ])),
          Ic('chev', size: 18, color: c.ink3),
        ]),
      ),
    );
  }
}

/// Лента «Как найти»: снимки входа и вид сверху, листаются пальцем, следующий виден краем.
class _Photos extends StatelessWidget {
  const _Photos({required this.photos});
  final List<(String, String)> photos;
  @override
  Widget build(BuildContext context) {
    final w = (MediaQuery.sizeOf(context).width - 32) * .86 - 10;
    return NoSwipe(
      child: SizedBox(
        height: w * 3 / 4,
        // страница — 86 % ширины: следующий снимок виден краем, после листания встаёт к левому краю
        child: PageView.builder(
          controller: PageController(viewportFraction: .86),
          padEnds: false,
          clipBehavior: Clip.none,
          itemCount: photos.length,
          itemBuilder: (context, i) {
            final (cap, file) = photos[i];
            return Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Semantics(
                  image: true,
                  label: cap,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: SizedBox(
                      width: w,
                      child: Stack(fit: StackFit.expand, children: [
                        Image.asset('assets/photos/$file', fit: BoxFit.cover, cacheWidth: (w * MediaQuery.devicePixelRatioOf(context)).round()),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(12, 26, 12, 10),
                            decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                  Color(0x00050C1E),
                                  Color(0xC7050C1E)
                                ])),
                            child: Text(cap,
                                style: Fonts.sans(13,
                                    w: 600, color: const Color(0xFFFFFFFF))),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ));
          },
        ),
      ),
    );
  }
}
