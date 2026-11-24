// Общие элементы интерфейса: иконка, нажатие с откликом, карточки, капсулы, переключатели.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/tokens.dart';

void haptic() => HapticFeedback.selectionClick();

/// Разобрать все иконки заранее, пока идёт заставка: иначе первый показ раздела или панели
/// разбирает SVG прямо в кадре — на слабом телефоне это заметная заминка.
Future<void> precacheIcons() async {
  try {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    for (final a in manifest.listAssets().where((a) => a.startsWith('assets/icons/') || a.startsWith('assets/app-icons/'))) {
      final loader = SvgAssetLoader(a);
      await svg.cache.putIfAbsent(loader.cacheKey(null), () => loader.loadBytes(null));
    }
  } catch (_) {} // не получилось — иконки разберутся при первом показе, как раньше
}

/// Иконка интерфейса из assets/icons (контур 24×24, красится в color).
class Ic extends StatelessWidget {
  const Ic(this.name, {super.key, this.size = 22, this.color, this.turns = 0});
  final String name;
  final double size;
  final Color? color;
  final double turns;
  @override
  Widget build(BuildContext context) {
    final w = SvgPicture.asset('assets/icons/$name.svg', width: size, height: size,
        colorFilter: ColorFilter.mode(color ?? DefaultTextStyle.of(context).style.color ?? context.c.ink, BlendMode.srcIn));
    return turns == 0 ? w : RotatedBox(quarterTurns: turns.round(), child: w);
  }
}

/// Любая кнопка видно продавливается: отклик держится не меньше 140 мс даже при коротком касании;
/// повёл палец больше 12 px — это жест, нажатие отменяется.
class Press extends StatefulWidget {
  const Press({super.key, required this.child, this.onTap, this.scale = .92, this.label, this.dim = true});
  final Widget child;
  final VoidCallback? onTap;
  final double scale;
  final String? label;
  final bool dim;
  @override
  State<Press> createState() => _PressState();
}

class _PressState extends State<Press> {
  bool _down = false;
  DateTime _t0 = DateTime.now();
  Offset _p0 = Offset.zero;
  Timer? _delay;

  // Продавливание начинается через 70 мс: палец, положенный, чтобы прокрутить список, карточку не трогает
  // (иначе вместе с прокруткой каждый кадр перерисовывалась ещё и её анимация). Короткое нажатие всё равно
  // видно: отпустили раньше — продавливаемся сейчас и держим 140 мс.
  void _press(Offset at) {
    _p0 = at;
    _delay?.cancel();
    _delay = Timer(const Duration(milliseconds: 70), () { if (mounted) { _t0 = DateTime.now(); setState(() => _down = true); } });
  }

  void _cancel() { _delay?.cancel(); if (_down) _release(); }

  void _tapUp() {
    if (_delay?.isActive ?? false) { _delay!.cancel(); _t0 = DateTime.now(); setState(() => _down = true); }
    _release();
  }

  void _release() {
    final left = T.pressMin - DateTime.now().difference(_t0);
    Future.delayed(left.isNegative ? Duration.zero : left, () { if (mounted) setState(() => _down = false); });
  }

  @override
  void dispose() { _delay?.cancel(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    Widget w = AnimatedScale(
      scale: _down ? widget.scale : 1,
      duration: const Duration(milliseconds: 140),
      curve: T.ease,
      child: AnimatedOpacity(opacity: _down && widget.dim ? .86 : 1, duration: const Duration(milliseconds: 140), child: widget.child),
    );
    if (!on) return w;
    w = Listener(
      onPointerDown: (e) => _press(e.position),
      onPointerMove: (e) { if ((e.position - _p0).distance > 12) _cancel(); },
      onPointerUp: (e) { if ((e.position - _p0).distance > 12) { _cancel(); } else { _tapUp(); } },
      onPointerCancel: (_) => _cancel(),
      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: widget.onTap, child: w),
    );
    return Semantics(button: true, label: widget.label, child: w);
  }
}

/// Проявление со сдвигом: прозрачность — слоем (FadeTransition), содержимое каждый кадр не перестраивается.
class FadeSlide extends StatelessWidget {
  const FadeSlide({super.key, required this.t, required this.from, required this.child});
  final Animation<double> t;
  /// Откуда въезжает, в пикселях.
  final Offset from;
  final Widget child;
  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: t,
        child: AnimatedBuilder(animation: t, builder: (_, child) => Transform.translate(offset: from * (1 - t.value), child: child), child: child),
      );
}

/// Белая карточка с тонкой рамкой.
class CardBox extends StatelessWidget {
  const CardBox({super.key, required this.child, this.pad = const EdgeInsets.all(16), this.radius = T.rLg, this.color, this.border, this.margin, this.clip = false});
  final Widget child;
  /// Обрезать содержимое по скруглению — только если внутри есть цветные полосы до края (обрезка стоит
  /// каждый кадр прокрутки, поэтому по умолчанию выключена).
  final bool clip;
  final EdgeInsets pad;
  final EdgeInsetsGeometry? margin;
  final double radius;
  final Color? color, border;
  @override
  Widget build(BuildContext context) => Container(
        margin: margin,
        padding: pad,
        decoration: BoxDecoration(color: color ?? context.c.card, borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: border ?? context.c.line)),
        clipBehavior: clip ? Clip.antiAlias : Clip.none,
        child: child,
      );
}

/// Список строк в одной карточке, разделённых линиями.
class ListBox extends StatelessWidget {
  const ListBox({super.key, required this.children, this.radius = T.rMd, this.margin = const EdgeInsets.only(top: 12)});
  final List<Widget> children;
  final double radius;
  final EdgeInsets margin;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      margin: margin,
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(radius), border: Border.all(color: c.line)),
      child: Column(children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Container(height: 1, color: c.line),
          children[i],
        ]
      ]),
    );
  }
}

class Chip2 extends StatelessWidget {
  const Chip2(this.text, {super.key, this.icon, this.onTap, this.color, this.bg, this.border});
  final String text;
  final String? icon;
  final VoidCallback? onTap;
  final Color? color, bg, border;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final w = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: bg ?? c.card, borderRadius: BorderRadius.circular(999), border: Border.all(color: border ?? c.line)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Ic(icon!, size: 15, color: color ?? c.ink2), const SizedBox(width: 6)],
        Text(text, style: Fonts.sans(13, w: 500, color: color ?? c.ink2)),
      ]),
    );
    return onTap == null ? w : Press(onTap: onTap, child: w);
  }
}

/// Заголовок раздела: «Дальше сегодня  2 пары        Расписание ›».
class SecHead extends StatelessWidget {
  const SecHead(this.title, {super.key, this.count, this.link, this.onLink, this.top = 22});
  final String title;
  final String? count, link;
  final VoidCallback? onLink;
  final double top;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: EdgeInsets.fromLTRB(2, top, 2, 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        // название занимает всё, что осталось от ссылки справа; не влезает — многоточие
        Expanded(
          child: Text.rich(
            TextSpan(children: [
              TextSpan(text: title, style: Fonts.sans(17, w: 600, color: c.ink)),
              if (count != null && count!.isNotEmpty) TextSpan(text: '  $count', style: Fonts.sans(13, w: 500, color: c.ink3)),
            ]),
            maxLines: 1, overflow: TextOverflow.ellipsis,
          ),
        ),
        if (link != null)
          Press(onTap: onLink, child: Row(mainAxisSize: MainAxisSize.min, children: [Text(link!, style: Fonts.sans(14, w: 500, color: c.accentText)), Ic('chev', size: 16, color: c.accentText)])),
      ]),
    );
  }
}

/// Сегменты «День / Неделя / Месяц».
class Seg extends StatelessWidget {
  const Seg({super.key, required this.items, required this.value, required this.onChanged, this.margin = const EdgeInsets.only(bottom: 12)});
  final List<(String, String)> items;
  final String value;
  final ValueChanged<String> onChanged;
  final EdgeInsets margin;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      margin: margin,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: c.line, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        for (final (k, l) in items)
          Expanded(
            child: Press(
              scale: .96,
              label: l,
              onTap: () { if (k != value) { haptic(); onChanged(k); } },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 280),
                curve: T.ease,
                margin: const EdgeInsets.symmetric(horizontal: 1.5),
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: k == value ? c.card : const Color(0x00000000),
                  borderRadius: BorderRadius.circular(9),
                  boxShadow: k == value ? const [BoxShadow(color: Color(0x1F0B1B3A), blurRadius: 2, offset: Offset(0, 1))] : null,
                ),
                alignment: Alignment.center,
                child: Text(l, style: Fonts.sans(14, w: k == value ? 600 : 500, color: k == value ? c.ink : c.ink2)),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Переключатель iOS-вида (46×28).
class Switch2 extends StatelessWidget {
  const Switch2({super.key, required this.on});
  final bool on;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      curve: T.ease,
      width: 46, height: 28,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: on ? c.blue : c.line, borderRadius: BorderRadius.circular(14)),
      alignment: on ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(width: 22, height: 22, decoration: const BoxDecoration(color: Color(0xFFFFFFFF), shape: BoxShape.circle,
          boxShadow: [BoxShadow(color: Color(0x4D000000), blurRadius: 3, offset: Offset(0, 1))])),
    );
  }
}

/// Кнопка: основная (акцент) или «призрачная».
class Btn extends StatelessWidget {
  const Btn(this.text, {super.key, this.onTap, this.icon, this.ghost = false, this.busy = false, this.small = false});
  final String text;
  final String? icon;
  final VoidCallback? onTap;
  final bool ghost, busy, small;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final fg = ghost ? c.ink : const Color(0xFFFFFFFF);
    return Press(
      scale: .975,
      onTap: busy ? null : onTap,
      label: text,
      child: Container(
        constraints: BoxConstraints(minHeight: small ? 38 : 48),
        padding: EdgeInsets.symmetric(horizontal: small ? 14 : 20),
        decoration: BoxDecoration(color: ghost ? c.card : c.primaryButton, borderRadius: BorderRadius.circular(14),
            border: ghost ? Border.all(color: c.line) : null),
        alignment: Alignment.center,
        child: Row(mainAxisSize: small ? MainAxisSize.min : MainAxisSize.max, mainAxisAlignment: MainAxisAlignment.center, children: [
          if (busy) ...[Spinner(color: fg), const SizedBox(width: 10)] else if (icon != null) ...[Ic(icon!, size: 20, color: fg), const SizedBox(width: 8)],
          Flexible(child: Text(text, style: Fonts.sans(small ? 14 : 16, w: 600, color: fg), textAlign: TextAlign.center)),
        ]),
      ),
    );
  }
}

class Spinner extends StatefulWidget {
  const Spinner({super.key, required this.color, this.size = 16});
  final Color color;
  final double size;
  @override
  State<Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<Spinner> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 700))..repeat();
  @override
  void dispose() { _a.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => RotationTransition(
        turns: _a,
        child: SizedBox(width: widget.size, height: widget.size, child: CustomPaint(painter: _Arc(widget.color))),
      );
}

class _Arc extends CustomPainter {
  _Arc(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()..style = PaintingStyle.stroke..strokeWidth = 2.5..color = color.withValues(alpha: .35);
    final r = Offset.zero & s;
    canvas.drawArc(r.deflate(1.25), 0, 6.3, false, p);
    canvas.drawArc(r.deflate(1.25), -1.6, 1.6, false, p..color = color);
  }
  @override
  bool shouldRepaint(_Arc o) => o.color != color;
}

/// Квадратная плитка с иконкой (40×40 в карточке пары, 38 в строках главной).
class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.size = 40, this.bg, this.fg, this.radius = 12});
  final String icon;
  final double size, radius;
  final Color? bg, fg;
  @override
  Widget build(BuildContext context) => Container(
        width: size, height: size,
        decoration: BoxDecoration(color: bg ?? context.c.blueSoft, borderRadius: BorderRadius.circular(radius)),
        alignment: Alignment.center,
        child: Ic(icon, size: size * .5, color: fg ?? context.c.accentText),
      );
}

/// Плашка-предупреждение в карточке пары.
class Alert extends StatelessWidget {
  const Alert(this.text, {super.key, this.icon = 'alert', this.bad = false, this.weight = 600});
  final String text, icon;
  final bool bad;
  final int weight;
  @override
  Widget build(BuildContext context) {
    final c = context.c, fg = bad ? c.bad : c.warn;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(color: bad ? c.badSoft : c.warnSoft, borderRadius: BorderRadius.circular(T.rMd), border: Border.all(color: fg)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Ic(icon, size: 20, color: fg), const SizedBox(width: 10),
        Expanded(child: Text(text, style: Fonts.sans(14, w: weight, color: fg, height: 1.35))),
      ]),
    );
  }
}

/// Пустое состояние: плитка с иконкой, заголовок, текст, действие.
class Empty extends StatelessWidget {
  const Empty({super.key, required this.icon, required this.title, required this.text, this.action, this.onAction});
  final String icon, title, text;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return CardBox(
      pad: const EdgeInsets.symmetric(horizontal: 22, vertical: 28),
      child: Column(children: [
        IconTile(icon, size: 56, radius: 18, fg: c.blue),
        const SizedBox(height: 8),
        Text(title, style: Fonts.serif(24, color: c.ink), textAlign: TextAlign.center),
        const SizedBox(height: 8),
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260),
            child: Text(text, style: Fonts.sans(14.5, color: c.ink2, height: 1.45), textAlign: TextAlign.center)),
        if (action != null) ...[const SizedBox(height: 8), Chip2(action!, onTap: onAction)],
      ]),
    );
  }
}

/// Тонкий текст-подсказка.
class Hint extends StatelessWidget {
  const Hint(this.text, {super.key, this.pad = const EdgeInsets.fromLTRB(2, 12, 2, 14), this.center = false});
  final String text;
  final EdgeInsets pad;
  final bool center;
  @override
  Widget build(BuildContext context) => Padding(
      padding: pad, child: Text(text, textAlign: center ? TextAlign.center : TextAlign.start, style: Fonts.sans(13.5, color: context.c.ink2, height: 1.45)));
}

/// Иконка приложения выбранного стиля (assets/app-icons).
class AppIcon extends StatelessWidget {
  const AppIcon(this.name, {super.key, this.size = 44});
  final String name;
  final double size;
  @override
  Widget build(BuildContext context) => SvgPicture.asset('assets/app-icons/$name.svg', width: size, height: size);
}

const appIconNames = {'classic': 'Классика', 'china': 'Китайская печать', 'gzhel': 'Гжель', 'night': 'Ночь', 'neon': 'Неон', 'mono': 'Минимал'};

/// Листание пальцем (дни в «Парах», сессии в «Оценках»): начинается после 14 px явно горизонтального движения (вертикальная прокрутка — не наша);
/// решает расстояние (четверть ширины) или резкий рывок; на пороге — лёгкая вибрация.
class HSwipe extends StatefulWidget {
  const HSwipe({required this.child, required this.enabled, required this.off, required this.busy, required this.label, required this.onEnd});
  final Widget child;
  final bool enabled;
  final ValueNotifier<double> off;
  final bool Function() busy;
  final String Function(int dir) label;
  /// −1 — назад, 1 — вперёд, 0 — не дотянули.
  final ValueChanged<int> onEnd;
  @override
  State<HSwipe> createState() => _HSwipeState();
}

class _HSwipeState extends State<HSwipe> {
  Offset? _p0;
  String? _axis;
  bool _armed = false;
  DateTime _t0 = DateTime.now(), _lastScroll = DateTime(2000);

  void _end(bool cancel) {
    if (_axis == 'x') {
      final dx = widget.off.value, ms = DateTime.now().difference(_t0).inMilliseconds.clamp(1, 1 << 30);
      final go = !cancel && (_armed || (dx.abs() / ms > T.flickV && dx.abs() > T.flickMin));
      if (go && !_armed) haptic();
      widget.onEnd(go ? (dx < 0 ? 1 : -1) : 0);
    }
    setState(() { _p0 = null; _axis = null; _armed = false; });
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    return Listener(
      onPointerDown: (e) {
        if (!widget.enabled || widget.busy() || DateTime.now().difference(_lastScroll).inMilliseconds < 150) return; // палец остановил прокрутку — не свайп
        _p0 = e.position; _axis = null; _t0 = DateTime.now();
      },
      onPointerMove: (e) {
        if (_p0 == null || _axis == 'y') return;
        final dx = e.position.dx - _p0!.dx, dy = e.position.dy - _p0!.dy;
        if (_axis == null) {
          if (Offset(dx, dy).distance < T.swipeStart) return;
          setState(() => _axis = dx.abs() > dy.abs() * T.swipeRatio ? 'x' : 'y');
          if (_axis == 'y') return;
          _p0 = _p0! + Offset(dx.sign * T.swipeStart, 0); // без рывка на старте
        }
        final d = (e.position.dx - _p0!.dx).clamp(-w, w);
        widget.off.value = d;
        final armed = d.abs() >= w * T.dayPagePart;
        if (armed != _armed) { if (armed) haptic(); setState(() => _armed = armed); }
      },
      onPointerUp: (_) => _end(false),
      onPointerCancel: (_) => _end(true),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (_) { _lastScroll = DateTime.now(); return false; },
        child: widget.child,
      ),
    );
  }
}
