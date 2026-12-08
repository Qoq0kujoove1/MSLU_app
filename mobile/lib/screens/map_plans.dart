// Планы зон карты корпусов: Остоженка, Комсомольский, Ростокино.
// Геометрия перенесена из прототипа (design/index.html: GEO_OST, zoneOst, zoneKp, zoneRos); подписи под названиями
// корпусов опущены на 2–3 единицы, плашки шире — шрифт Golos во flutter_svg шире, чем в браузере.
// План собирается как SVG-строка с цветами текущей темы и рисуется flutter_svg; нажатие по зданию
// определяется по его контуру в координатах плана.
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/perf.dart';
import '../theme/tokens.dart';
import '../ui/widgets.dart';

/// Что показать на плане: выбранный корпус, число пар сегодня, плашки «Вы здесь» / «Дальше».
class PlanState {
  const PlanState({required this.selected, required this.counts, this.here, this.next});
  final String selected;
  final Map<String, int> counts;
  final String? here, next;
  String? pill(String b) => b == here ? 'Вы здесь' : b == next ? 'Дальше' : null;
}

class _Zone {
  const _Zone(this.vb, this.hits);
  final Rect vb;
  /// Контуры зданий для нажатия (в координатах плана).
  final Map<String, Path> hits;
}

/// Контуры зданий (в координатах плана) — одни и те же точки для рисунка, нажатия и пульса.
final _shapes = <String, List<Offset>>{
  'o382': _pts([130, 14, 178, 14, 178, 57.2, 130, 57.2]),
  'o381': _pts([70, 38.6, 118, 38.6, 118, 84.6, 178, 84.6, 178, 135.8, 70, 135.8]),
  'o36': _pts([229, 98.6, 280, 98.6, 280, 186, 229, 186]),
  'kp': _pts([36.8, 93.2, 138.9, 195.3, 157.7, 106.5, 134.3, 101.5, 125.1, 144.7, 55.2, 74.8]),
  // Ростокино повёрнуто на 7,6° вокруг (126, 100)
  'ros': _turn(_pts([66, 74, 186, 74, 186, 126, 66, 126]), const Offset(126, 100), 7.6),
};

List<Offset> _pts(List<double> xy) => [for (var i = 0; i < xy.length; i += 2) Offset(xy[i], xy[i + 1])];

List<Offset> _turn(List<Offset> pts, Offset o, double deg) {
  final a = deg * pi / 180, ca = cos(a), sa = sin(a);
  return [for (final p in pts) Offset(o.dx + (p.dx - o.dx) * ca - (p.dy - o.dy) * sa, o.dy + (p.dx - o.dx) * sa + (p.dy - o.dy) * ca)];
}

/// Углы, скруглённые радиусом r (не больше половины соседних сторон): точка до угла, сам угол, точка после.
List<(Offset, Offset, Offset)> _corners(List<Offset> pts, double r) {
  final n = pts.length, out = <(Offset, Offset, Offset)>[];
  for (var i = 0; i < n; i++) {
    final p = pts[i], da = pts[(i - 1 + n) % n] - p, db = pts[(i + 1) % n] - p;
    final rr = min(r, min(da.distance, db.distance) / 2);
    out.add((p + da / da.distance * rr, p, p + db / db.distance * rr));
  }
  return out;
}

String _roundD(List<Offset> pts, [double r = 6]) {
  String f(double v) => v.toStringAsFixed(2);
  final b = StringBuffer();
  for (final (i, (p1, c, p2)) in _corners(pts, r).indexed) {
    b.write('${i == 0 ? 'M' : 'L'}${f(p1.dx)} ${f(p1.dy)}Q${f(c.dx)} ${f(c.dy)} ${f(p2.dx)} ${f(p2.dy)}');
  }
  return '${b}Z';
}

Path _roundPath(List<Offset> pts, [double r = 6]) {
  final p = Path();
  for (final (i, (p1, c, p2)) in _corners(pts, r).indexed) {
    i == 0 ? p.moveTo(p1.dx, p1.dy) : p.lineTo(p1.dx, p1.dy);
    p.quadraticBezierTo(c.dx, c.dy, p2.dx, p2.dy);
  }
  return p..close();
}

final _zones = <String, _Zone>{
  'ost': _Zone(const Rect.fromLTWH(20, 4, 284, 226), {for (final b in ['o382', 'o381', 'o36']) b: _roundPath(_shapes[b]!)}),
  'kp': _Zone(const Rect.fromLTWH(0, 0, 284, 226), {'kp': _roundPath(_shapes['kp']!)}),
  'ros': _Zone(const Rect.fromLTWH(0, 0, 284, 226), {'ros': _roundPath(_shapes['ros']!)}),
};

/// План зоны с выбором здания нажатием. Выбранное здание «дышит»: от контура расходятся мягкие волны.
/// Волны рисуются отдельным слоем поверх готовой картинки — SVG в кадре не пересобирается.
class ZonePlan extends StatefulWidget {
  const ZonePlan({super.key, required this.zone, required this.state, required this.onSelect});
  final String zone;
  final PlanState state;
  final ValueChanged<String> onSelect;
  @override
  State<ZonePlan> createState() => _ZonePlanState();
}

class _ZonePlanState extends State<ZonePlan> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));
  String? _svgKey;
  (String, String) _svg = ('', '');

  // экономная графика и «уменьшить движение» — одна застывшая волна
  void _sync() {
    if (Perf.lite.value || MediaQuery.of(context).disableAnimations) { _a.stop(); _a.value = .55; } else if (!_a.isAnimating) { _a.repeat(); }
  }

  @override
  void initState() { super.initState(); Perf.lite.addListener(_sync); }
  @override
  void didChangeDependencies() { super.didChangeDependencies(); _sync(); }
  @override
  void didUpdateWidget(ZonePlan old) {
    super.didUpdateWidget(old);
    if (old.state.selected != widget.state.selected && _a.isAnimating) _a.repeat(); // новая волна сразу от нового здания
  }
  @override
  void dispose() { Perf.lite.removeListener(_sync); _a.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final z = _zones[widget.zone]!, c = context.c, st = widget.state;
    // SVG-строку собираем, только когда меняется то, что на ней нарисовано
    final key = '${widget.zone}|${st.selected}|${st.counts}|${st.here}|${st.next}|${identityHashCode(c)}';
    if (key != _svgKey) { _svgKey = key; _svg = buildPlanLayers(widget.zone, st, c); }
    final sel = z.hits[st.selected];
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth, h = w * z.vb.height / z.vb.width, k = z.vb.width / w;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final p = Offset(z.vb.left + d.localPosition.dx * k, z.vb.top + d.localPosition.dy * k);
          for (final e in z.hits.entries) {
            // палец толще линии: проверяем ещё и точки вокруг касания
            for (final o in const [Offset.zero, Offset(6, 0), Offset(-6, 0), Offset(0, 6), Offset(0, -6)]) {
              if (e.value.contains(p + o)) { widget.onSelect(e.key); return; }
            }
          }
        },
        child: Semantics(
          label: 'План: ${const {'ost': 'Остоженка', 'kp': 'Комсомольский', 'ros': 'Ростокино'}[widget.zone]}',
          child: SizedBox(
            width: w, height: h,
            child: Stack(children: [
              // фон → волна → здания с подписями: волна не закрывает счётчики, входы и надписи
              Positioned.fill(child: RepaintBoundary(child: SvgPicture.string(_svg.$1, width: w, height: h, fit: BoxFit.fill))),
              if (sel != null)
                Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: PlanPulse(_a, sel, z.vb.topLeft, 1 / k, c.blue)))),
              Positioned.fill(child: RepaintBoundary(child: SvgPicture.string(_svg.$2, width: w, height: h, fit: BoxFit.fill))),
            ]),
          ),
        ),
      );
    });
  }
}

/// Волны от контура выбранного здания: кольцо растёт наружу и гаснет, внутрь здания не заходит;
/// по самому контуру — ровная яркая кромка.
class PlanPulse extends CustomPainter {
  PlanPulse(this.a, this.shape, this.origin, this.scale, this.color) : super(repaint: a);
  final Animation<double> a;
  final Path shape;
  final Offset origin;
  final double scale;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final m = Matrix4.identity()..scaleByDouble(scale, scale, 1, 1)..translateByDouble(-origin.dx, -origin.dy, 0, 1);
    final path = shape.transform(m.storage);
    for (final (shift, alpha) in const [(0.0, .5), (.5, .28)]) {
      final t = Curves.easeOut.transform((a.value + shift) % 1);
      canvas.drawPath(path, Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 2 + 24 * t
        ..color = color.withValues(alpha: alpha * (1 - t)));
    }
    // постоянное мягкое свечение вокруг здания
    canvas.drawPath(path, Paint()..style = PaintingStyle.stroke..strokeWidth = 7..strokeJoin = StrokeJoin.round..color = color.withValues(alpha: .18));
  }
  @override
  bool shouldRepaint(PlanPulse o) => o.shape != shape || o.scale != scale || o.color != color;
}

// ===== сборка SVG =====

String _hex(Color c) {
  int ch(double v) => (v * 255).round().clamp(0, 255);
  return '#${[ch(c.r), ch(c.g), ch(c.b)].map((v) => v.toRadixString(16).padLeft(2, '0')).join()}';
}

/// color-mix(in srgb, a p%, b)
Color _mix(Color a, double p, Color b) => Color.lerp(b, a, p)!;

class _Paint {
  _Paint(this.c);
  final AppColors c;
  late final walk = _hex(_mix(c.line, .45, c.paper));
  late final road = _hex(_mix(c.line, .78, c.ink3));
  late final oth = _hex(_mix(c.line, .70, c.ink3));
  late final terr = _hex(_mix(c.card, .65, c.paper));
  late final nbs = _hex(_mix(c.ink3, .45, c.line));
  late final nbr = _hex(_mix(c.card, .70, c.line));
  late final roofY = _hex(_mix(AppColors.now, .26, c.card));
  late final paper = _hex(c.paper), card = _hex(c.card), line = _hex(c.line);
  late final ink = _hex(c.ink), ink2 = _hex(c.ink2), ink3 = _hex(c.ink3);
  late final blue = _hex(c.blue), blueSoft = _hex(c.blueSoft), ok = _hex(c.ok), okSoft = _hex(c.okSoft);
  late final now = _hex(AppColors.now), nowInk = _hex(AppColors.nowInk);

  ({String roof, String shadow, String stroke}) tone(bool sel, bool tint) => (
        roof: sel ? blue : tint ? roofY : card,
        shadow: sel ? _hex(_mix(c.blue, .5, const Color(0xFF000000))) : _hex(_mix(c.ink3, .55, c.line)),
        stroke: sel ? blue : ink3,
      );

  // кисти, как в прототипе
  String rd(num x, num y, num w, num h) => '<rect x="$x" y="$y" width="$w" height="$h" fill="$walk"/>';
  String rdRoad(num x, num y, num w, num h) => '<rect x="$x" y="$y" width="$w" height="$h" fill="$road"/>';
  String dash(String d) => '<path d="$d" fill="none" stroke="$card" stroke-width="1.6" stroke-dasharray="8 7" stroke-linecap="round" opacity=".9"/>';
  String tree(num x, num y, [num r = 6]) =>
      '<circle cx="$x" cy="$y" r="$r" fill="$ok" opacity=".38"/><circle cx="${x - r * .3}" cy="${y - r * .3}" r="${r * .45}" fill="#ffffff" opacity=".45"/>';
  String trees(List<List<num>> a) => a.map((t) => tree(t[0], t[1], t.length > 2 ? t[2] : 6)).join();
  String door(num x, num y, [num w = 9, num h = 4.4]) => '<rect x="$x" y="$y" width="$w" height="$h" rx="1.6" fill="$now" stroke="$card" stroke-width=".8"/>';
  String grass(num x, num y, num w, num h, [num r = 10]) => '<rect x="$x" y="$y" width="$w" height="$h" rx="$r" fill="$okSoft" opacity=".95"/>';
  /// Мягкая тень здания: два сдвинутых полупрозрачных слоя (размытия flutter_svg не умеет).
  String shadow(String d) => '<path d="$d" transform="translate(1.5 2.5)" fill="$ink" opacity="${c.dark ? .35 : .10}"/>'
      '<path d="$d" transform="translate(3 5)" fill="$ink" opacity="${c.dark ? .2 : .06}"/>';
  String route(String d) => '<path d="$d" fill="none" stroke="$blue" stroke-width="2.5" stroke-dasharray="2 6" stroke-linecap="round"/>';

  /// Текст. middle — по центру по горизонтали; central — по центру по вертикали
  /// (dominant-baseline flutter_svg не понимает: сдвигаем базовую линию на 0,35 размера).
  String text(String t, num x, num y, {num size = 9.5, int w = 600, String? fill, bool middle = false, bool central = false, num? rot, String? halo}) {
    final yy = central ? y + size * .35 : y;
    final tr = rot != null ? ' transform="rotate($rot $x $y)"' : '';
    final a = middle ? ' text-anchor="middle"' : '';
    final base = 'x="$x" y="$yy" font-family="Golos" font-size="$size" font-weight="$w"$a$tr';
    // подпись улицы — с ореолом цвета дороги (вместо paint-order)
    final h = halo != null ? '<text $base fill="$halo" stroke="$halo" stroke-width="3" stroke-linejoin="round">$t</text>' : '';
    return '$h<text $base fill="${fill ?? ink2}">$t</text>';
  }

  String rl(String t, num x, num y, [num? rot]) => text(t, x, y, size: 8.5, fill: ink2, middle: true, rot: rot, halo: road);
  String mini(String t, num x, num y, {bool bold = false, bool middle = false, String? fill}) =>
      text(t, x, y, size: 9.5, w: bold ? 800 : 600, fill: fill ?? (bold ? ink : ink2), middle: middle);

  /// Счётчик пар сегодня и плашка «Вы здесь» / «Дальше».
  String badge(num bx, num by, int n) => n == 0
      ? ''
      : '<circle cx="$bx" cy="$by" r="9" fill="$now" stroke="$card" stroke-width="2"/>${text('$n', bx, by + .5, size: 11, w: 700, fill: nowInk, middle: true, central: true)}';
  String pill(String? t, num x, num y) => t == null
      ? ''
      : '<rect x="$x" y="$y" width="${t.length * 6.4 + 12}" height="15" rx="7.5" fill="$ink"/>${text(t, x + 6, y + 7.5, size: 10, fill: paper, central: true)}';
}

/// План целиком (одной картинкой).
String buildPlanSvg(String zone, PlanState s, AppColors c) { final (a, b) = buildPlanLayers(zone, s, c); return a.replaceFirst('</svg>', '${b.substring(b.indexOf('>') + 1)}'); }

/// Два слоя плана: фон (улицы, деревья, соседние дома) и здания с подписями — между ними рисуется волна выбранного здания.
(String, String) buildPlanLayers(String zone, PlanState s, AppColors c) {
  final p = _Paint(c), vb = _zones[zone]!.vb;
  final (bg, top) = switch (zone) { 'ost' => _ost(p, s), 'kp' => _kp(p, s), _ => _ros(p, s) };
  String svg(String body) => '<svg xmlns="http://www.w3.org/2000/svg" viewBox="${vb.left} ${vb.top} ${vb.width} ${vb.height}">$body</svg>';
  return (svg(bg), svg(top));
}

// ===== Остоженка: по плану пользователя =====
class _Geo {
  const _Geo(this.path, this.lab, this.name, this.badge, {this.sub, this.sub2, this.pill, this.doors = const [], this.tint = false});
  final String path, name;
  final List<double> lab, badge;
  final List<double>? pill;
  final String? sub, sub2;
  final List<List<double>> doors;
  final bool tint;
}

const _ostGeo = {
  'o382': _Geo('o382', [154, 30], '38с2', [176, 14], sub: '7 этажей', pill: [131, 63]),
  'o381': _Geo('o381', [124, 106], '38с1', [176, 85], pill: [101, 122], doors: [[83, 134, 9, 4.6]]),
  'o36': _Geo('o36', [254, 138], '36', [278, 99], sub: '5 этажей', sub2: '+ подвал', pill: [232, 170], doors: [[237, 94.2, 9, 4.6]], tint: true),
};

String _bld(_Paint p, String id, _Geo g, PlanState s) {
  final sel = s.selected == id, t = p.tone(sel, g.tint), d = _roundD(_shapes[g.path]!);
  final subFill = sel ? '#ffffff' : p.ink2;
  return [
    p.shadow(d),
    '<path d="$d" fill="${t.roof}" stroke="${t.stroke}" stroke-width="1.2" stroke-linejoin="round"/>',
    for (final d in g.doors) p.door(d[0], d[1], d[2], d[3]),
    p.text(g.name, g.lab[0], g.lab[1], size: 12, w: 700, fill: sel ? '#ffffff' : p.ink, middle: true, central: true),
    if (g.sub2 != null) p.mini(g.sub2!, g.lab[0], g.lab[1] + 26, middle: true, fill: subFill),
    if (g.sub != null) p.mini(g.sub!, g.lab[0], g.lab[1] + 15.5, middle: true, fill: subFill),
    p.badge(g.badge[0], g.badge[1], s.counts[id] ?? 0),
    if (g.pill != null) p.pill(s.pill(id), g.pill![0], g.pill![1]),
  ].join();
}

(String, String) _ost(_Paint p, PlanState s) {
  String fillet(num x, num y, int dir) => dir < 0
      ? '<path d="M${x - 7} ${y}H${x}V${y - 7}Q$x $y ${x - 7} ${y}Z" fill="${p.road}"/>'
      : '<path d="M${x + 7} ${y}H${x}V${y - 7}Q$x $y ${x + 7} ${y}Z" fill="${p.road}"/>';
  String zebra(num x, num w, num y) => [for (var i = 0; i < 5; i++) '<rect x="${x + 2 + i * ((w - 4) / 5)}" y="$y" width="${(w - 4) / 5 * .55}" height="6" rx="1" fill="${p.card}" opacity=".9"/>'].join();
  final bg = [
    '<rect x="20" y="4" width="284" height="226" fill="${p.paper}"/>',
    p.grass(66, 142, 116, 42),
    p.rd(20, 188, 284, 8), p.rd(54, 4, 6, 184), p.rd(24, 4, 4, 184), p.rd(184, 4, 6, 184), p.rd(218, 4, 6, 184),
    p.rdRoad(28, 4, 26, 196), p.rdRoad(190, 4, 28, 196), p.rdRoad(20, 196, 284, 34),
    fillet(28, 196, -1), fillet(54, 196, 1), fillet(190, 196, -1), fillet(218, 196, 1),
    p.dash('M41 4V184'), p.dash('M204 4V184'), p.dash('M20 213H28'), p.dash('M54 213H190'), p.dash('M218 213H304'),
    zebra(30, 22, 178), zebra(192, 24, 178),
    p.rl('ул. Остоженка', 120, 218), p.rl('Померанцев пер.', 37, 90, -90), p.rl('Еропкинский пер.', 211, 92, -90),
    p.trees([[62, 160, 6], [72, 176, 5], [168, 172, 6]]),
    p.shadow('M236 24H274Q278 24 278 28V80Q278 84 274 84H236Q232 84 232 80V28Q232 24 236 24Z'),
    '<path d="M236 24H274Q278 24 278 28V80Q278 84 274 84H236Q232 84 232 80V28Q232 24 236 24Z" fill="${p.nbr}" stroke="${p.ink3}" stroke-width="1" stroke-linejoin="round"/>',
    p.route('M241 92H204V147H88V138'),
  ].join();
  final bl = ['o382', 'o381', 'o36'].map((b) => _bld(p, b, _ostGeo[b]!, s)).join();
  // переход на 2–3 этажах: коридор между 38с1 и 38с2 поверх контуров — здания читаются как одно целое
  final link = '<rect x="115" y="40" width="18" height="11" fill="${p.roofY}"/><path d="M115 40H133M115 51H133" stroke="${p.ink3}" stroke-width="1.3" fill="none"/>';
  final extra = '<rect x="122" y="162" width="8" height="12" rx="1.5" fill="${p.ink3}"/><rect x="123.5" y="156" width="5" height="7" rx="1" fill="${p.ink3}"/>'
      '<circle cx="126" cy="153" r="3" fill="${p.ink3}"/>'
      '${p.mini('памятник', 126, 184, middle: true)}${p.mini('вход', 86, 159, bold: true, middle: true)}${p.mini('вход', 262, 90, bold: true)}';
  return (bg, bl + link + extra);
}

// ===== Комсомольский пр-т, 6: угловое здание, вход на скошенном углу =====
(String, String) _kp(_Paint p, PlanState s) {
  final sel = s.selected == 'kp', t = p.tone(sel, false);
  final path = _roundD(_shapes['kp']!);
  const frunze = 'M0 85L108 193Q122 210 150 216L244 226', lane = 'M198 0L160 176L153 218', avenue = 'M262 0L274 226';
  String st(String d, String color, num w) => '<path d="$d" fill="none" stroke="$color" stroke-width="$w"/>';
  final bg = [
    '<rect width="284" height="226" fill="${p.paper}"/>',
    '<rect x="208" y="18" width="22" height="132" rx="4" fill="${p.oth}" opacity=".8"/><rect x="6" y="160" width="40" height="40" rx="4" fill="${p.oth}" opacity=".8"/>',
    '<path d="M58 72L125 142L133 100L133 72Z" fill="${p.okSoft}" opacity=".95"/>',
    st(frunze, p.walk, 34), st(lane, p.walk, 30), st(avenue, p.walk, 54),
    st(frunze, p.road, 22), st(lane, p.road, 18), st(avenue, p.road, 42),
    p.dash(frunze), p.dash(lane), p.dash(avenue),
    p.rl('ул. Тимура Фрунзе', 50, 128, 45), p.rl('Комсомольский проспект', 268, 112, 90),
  ].join();
  // разрез здания: единственный учебный этаж — седьмой
  final sec = StringBuffer();
  for (var i = 0; i < 7; i++) {
    final top = i == 6;
    sec.write('<rect x="${10 + i * 14}" y="10" width="11" height="12" rx="2.5" fill="${top ? p.now : p.line}"${top ? '' : ' stroke="${p.ink3}" stroke-width=".6"'}/>');
  }
  final section = '$sec${p.mini('7 этаж — учебный, 7хх', 10, 36, bold: true)}${p.mini('1–6 этажи — общежитие', 10, 47)}';
  final b = [
    p.shadow(path),
    '<path d="$path" fill="${t.roof}" stroke="${t.stroke}" stroke-width="1.2" stroke-linejoin="round"/>',
    '<polygon points="132,188 138,181 144,188 138,195" fill="${p.now}" stroke="${p.card}" stroke-width=".8"/>',
    p.text('Комсомольский пр., 6', 104, 62, size: 12, w: 700, fill: p.ink, middle: true, central: true),
    p.mini('7 этажей', 104, 76.5, middle: true),
    p.badge(150, 100, s.counts['kp'] ?? 0),
    p.pill(s.pill('kp'), 60, 150),
  ].join();
  return (bg, b + section +
      '<path d="M94 206L132 192" fill="none" stroke="${p.ink3}" stroke-width=".9" stroke-dasharray="2 2"/>'
          '${p.mini('вход через общежитие,', 6, 208, bold: true)}${p.mini('на углу здания', 6, 218, bold: true)}');
}

// ===== Ростокино: жёлтое здание на огороженной территории у Яузы =====
(String, String) _ros(_Paint p, PlanState s) {
  final sel = s.selected == 'ros', t = p.tone(sel, true);
  const rot = 'rotate(7.6 126 100)';
  String fence(String d) => '<path d="$d" fill="none" stroke="${p.ink}" stroke-width="1.6" stroke-dasharray="3 2.5"/>';
  String post(num x, num y) => '<circle cx="$x" cy="$y" r="2.4" fill="${p.ink}"/>';
  String oth(num x, num y, num w, num h) => '<rect x="$x" y="$y" width="$w" height="$h" rx="4" fill="${p.oth}" opacity=".8"/>';
  String stop(num x, num y, num w, String n) => '<rect x="$x" y="$y" width="$w" height="11" rx="3" fill="${p.blue}"/>'
      '${p.text(n, x + w / 2, y + 5.8, size: 7.5, w: 700, fill: '#ffffff', middle: true, central: true)}';
  final bg = [
    '<rect width="284" height="226" fill="${p.paper}"/>',
    '<path d="M0 0H284V12C230 24 150 4 90 14S30 22 0 14Z" fill="${p.blueSoft}"/>', p.rl('р. Яуза', 230, 9),
    '<path d="M20 24L254 52L268 134L248 192L20 162Z" fill="${p.terr}"/>',
    '<path d="M0 170L284 208V214L0 176Z" fill="${p.walk}"/>',
    '<path d="M0 176L284 214V244H0Z" fill="${p.road}"/>',
    '<path d="M0 187L284 225M0 197L284 235" fill="none" stroke="${p.ink3}" stroke-width=".8" opacity=".7"/>',
    p.rl('Ростокинский пр-д', 170, 205, 7.6),
    fence('M20 162V24L254 52L268 134L248 192L212 187.3'), fence('M188 184.1L122 175.4'), fence('M98 172.2L20 162'),
    post(212, 187.3), post(188, 184.1), post(122, 175.4), post(98, 172.2),
    '<g transform="$rot">${oth(30, 34, 30, 22)}${oth(146, 34, 30, 20)}${oth(198, 42, 44, 26)}${oth(214, 100, 34, 26)}${oth(196, 138, 24, 20)}</g>',
    p.trees([[74, 50, 6], [118, 48, 5], [44, 112, 6], [52, 142, 5], [168, 152, 6], [236, 150, 6]]),
    p.route('M122.6 130L110 172'),
    stop(24, 174, 18, '25'), stop(45, 175, 16, '11'), stop(64, 176, 22, '311'),
  ].join();
  final subFill = sel ? '#ffffff' : p.ink2;
  final rd = _roundD(_shapes['ros']!);
  final b = '${p.shadow(rd)}<path d="$rd" fill="${t.roof}" stroke="${t.stroke}" stroke-width="1.2" stroke-linejoin="round"/>'
      '<g transform="$rot">'
      '<rect x="74" y="82" width="104" height="36" rx="3" fill="none" stroke="${sel ? '#ffffff' : p.line}" stroke-opacity="${sel ? .35 : 1}"/>'
      '${p.door(121, 123.4, 10, 5)}'
      '${p.text('Ростокино', 126, 98, size: 12, w: 700, fill: sel ? '#ffffff' : p.ink, middle: true, central: true)}'
      '${p.mini('5 этажей и −1', 126, 112, middle: true, fill: subFill)}'
      '${p.badge(186, 74, s.counts['ros'] ?? 0)}'
      '${p.pill(s.pill('ros'), 70, 60)}'
      '</g>';
  return (bg, '$b${p.mini('вход', 128, 146, bold: true)}${p.mini('остановка', 92, 187)}');
}

/// Обозначения под планом.
const legendKeys = {
  'ost': ['door', 'cnt', 'route', 'mon', 'bridge', 'sel', 'oth', 'road'],
  'kp': ['door', 'cnt', 'edu', 'dorm', 'sel', 'oth', 'road'],
  'ros': ['door', 'cnt', 'route', 'stop', 'fence', 'sel', 'oth', 'river'],
};

const legendNames = {
  'door': 'Вход', 'cnt': 'Пар сегодня', 'route': 'Маршрут', 'sel': 'Выбранное здание', 'oth': 'Другие здания',
  'road': 'Улицы и дороги', 'mon': 'Памятник', 'bridge': 'Переход 2–3 этажи', 'edu': 'Учебный 7 этаж',
  'dorm': 'Общежитие', 'stop': 'Остановки', 'fence': 'Ограда', 'river': 'Река',
};

class Legend extends StatelessWidget {
  const Legend({super.key, required this.zone});
  final String zone;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    Widget box(Color bg, {double w = 18, double h = 12, double r = 3, Border? border}) =>
        Container(width: w, height: h, decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(r), border: border));
    Widget mark(String k) => switch (k) {
          'door' => box(AppColors.now, w: 12, h: 6, r: 2),
          'cnt' => Container(width: 16, height: 16, alignment: Alignment.center, decoration: const BoxDecoration(color: AppColors.now, shape: BoxShape.circle),
              child: Text('1', style: Fonts.sans(10, w: 700, color: AppColors.nowInk, height: 1))),
          'route' => Row(mainAxisSize: MainAxisSize.min, children: [for (var i = 0; i < 4; i++) Container(width: 2.5, height: 2.5, margin: const EdgeInsets.only(right: 2), decoration: BoxDecoration(color: c.blue, shape: BoxShape.circle))]),
          'sel' => box(c.blue),
          'oth' => box(_mix(c.line, .7, c.ink3).withValues(alpha: .85), r: 2),
          'road' => box(_mix(c.line, .78, c.ink3), w: 22, h: 8, r: 2),
          'mon' => Ic('pin', size: 14, color: c.ink3),
          'bridge' => box(_mix(AppColors.now, .26, c.card), w: 16, h: 9, r: 0, border: Border.symmetric(horizontal: BorderSide(color: c.ink3, width: 1.3))),
          'edu' => box(AppColors.now, w: 13, h: 13),
          'dorm' => box(c.line, w: 13, h: 13, border: Border.all(color: c.ink3)),
          'stop' => Container(padding: const EdgeInsets.symmetric(horizontal: 3), height: 13, alignment: Alignment.center,
              decoration: BoxDecoration(color: c.blue, borderRadius: BorderRadius.circular(3)), child: Text('25', style: Fonts.sans(8, w: 700, color: const Color(0xFFFFFFFF), height: 1))),
          'fence' => box(const Color(0x00000000), w: 22, h: 11, r: 2, border: Border.all(color: c.ink, width: 1.6)),
          _ => box(c.blueSoft, w: 22, h: 9, r: 5, border: Border.all(color: c.blue.withValues(alpha: .25))),
        };
    final keys = legendKeys[zone]!;
    return Container(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Обозначения', style: Fonts.sans(12.5, w: 600, color: c.ink3)),
        const SizedBox(height: 9),
        for (var i = 0; i < keys.length; i += 2)
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Row(children: [
              for (final k in keys.skip(i).take(2))
                Expanded(child: Row(children: [
                  SizedBox(width: 26, child: Center(child: mark(k))), const SizedBox(width: 10),
                  Flexible(child: Text(legendNames[k]!, style: Fonts.sans(13, color: c.ink2, height: 1.25))),
                ])),
            ]),
          ),
      ]),
    );
  }
}
