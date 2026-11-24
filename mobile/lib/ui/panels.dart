// Панели «Подробности» (карточка пары, карта, справка…) и шторка уведомлений.
// Поведение — docs/app-spec.md, раздел 3:
//  • панель открывается «накрытием»: сразу непрозрачная, содержимое въезжает на 26 px;
//  • закрывается свайпом ТОЛЬКО вправо (порог 35 % ширины, вести можно медленно), кнопкой «Назад»
//    или системным «назад»; экран под ней выезжает из сдвига −16 % и светлеет;
//  • шторка закрывается свайпом вниз (порог 25 % высоты, только если список в начале) или кнопкой.
import 'package:flutter/widgets.dart';

import '../theme/tokens.dart';
import 'widgets.dart';

class PanelSpec {
  PanelSpec({required this.title, required this.builder, this.sheet = false});
  final String title;
  final WidgetBuilder builder;
  final bool sheet;
  final key = GlobalKey();
}

/// Стек панелей. Верхняя — та, что видна; под ней предыдущая или сам раздел.
class Panels extends ChangeNotifier {
  final List<PanelSpec> stack = [];
  bool _hintShown = false;
  void Function(String)? onFirstPanel;

  void open(String title, WidgetBuilder b) {
    stack.add(PanelSpec(title: title, builder: b));
    if (!_hintShown) { _hintShown = true; onFirstPanel?.call('Свайп вправо — назад'); }
    notifyListeners();
  }

  void openSheet(WidgetBuilder b) { stack.add(PanelSpec(title: '', builder: b, sheet: true)); notifyListeners(); }

  bool back() {
    if (stack.isEmpty) return false;
    stack.removeLast();
    notifyListeners();
    return true;
  }

  void closeAll() { if (stack.isEmpty) return; stack.clear(); notifyListeners(); }
}

class PanelsScope extends InheritedNotifier<Panels> {
  const PanelsScope({super.key, required Panels panels, required super.child}) : super(notifier: panels);
  static Panels of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<PanelsScope>()!.notifier!;
}

extension PanelsX on BuildContext {
  Panels get panels => PanelsScope.of(this);
}

/// Рисует раздел и панели над ним; ведёт жест «назад».
class PanelHost extends StatefulWidget {
  const PanelHost({super.key, required this.panels, required this.base});
  final Panels panels;
  final Widget base;
  @override
  State<PanelHost> createState() => _PanelHostState();
}

class _PanelHostState extends State<PanelHost> with TickerProviderStateMixin {
  /// 0 — верхняя панель на месте, 1 — уехала целиком.
  late final AnimationController _drag = AnimationController(vsync: this);
  bool _dragging = false, _closing = false;
  int _shown = 0;

  @override
  void initState() {
    super.initState();
    widget.panels.addListener(_changed);
    _shown = widget.panels.stack.length;
  }

  @override
  void dispose() { widget.panels.removeListener(_changed); _drag.dispose(); super.dispose(); }

  void _changed() {
    if (widget.panels.stack.length != _shown) { _drag.value = 0; _dragging = _closing = false; }
    setState(() => _shown = widget.panels.stack.length);
  }

  Future<void> _finish(bool close) async {
    final motion = !MediaQuery.of(context).disableAnimations;
    if (close) {
      setState(() => _closing = true); // гаснет только уезжая; пока палец ведёт — плотная, текст не накладывается
      if (motion) await _drag.animateTo(1, duration: T.panelClose, curve: T.easeSwipe);
      widget.panels.back();
    } else {
      if (motion) await _drag.animateTo(0, duration: T.springBack, curve: T.easeSwipe); else _drag.value = 0;
      if (mounted) setState(() => _dragging = false);
    }
  }

  // Раздел (base) всегда стоит первым в одном и том же Stack: открытие и закрытие панели его не пересоздаёт
  // (раньше пересоздавался весь раздел вместе с меню — заметная заминка и сброс прокрутки).
  // Панель и экран под ней строятся один раз на жест, а не каждый кадр: в кадре меняются только сдвиг,
  // затемнение (полупрозрачная заливка поверх, а не фильтр всего экрана) и тень-полоска у края.
  @override
  Widget build(BuildContext context) {
    final st = widget.panels.stack;
    final top = st.isEmpty ? null : st.last;
    final sheet = top?.sheet ?? false;
    final base = RepaintBoundary(child: widget.base);
    final underPanel = st.length > 1 ? RepaintBoundary(child: _PanelFrame(spec: st[st.length - 2])) : null;
    final panel = top == null
        ? null
        : RepaintBoundary(
            child: _SwipeBack(
              key: top.key,
              down: sheet,
              onStart: () => setState(() => _dragging = true),
              onMove: (p) => _drag.value = p,
              onEnd: _finish,
              child: _PanelFrame(spec: top, animateIn: true),
            ),
          );
    return AnimatedBuilder(
      animation: _drag,
      builder: (context, _) {
        final q = top == null ? 1.0 : _drag.value;
        final size = MediaQuery.sizeOf(context);
        final showUnder = top == null || _dragging || q > 0;
        // экран под панелью: сдвинут на −16 % (под шторкой — уменьшен) и притемнён, к концу жеста встаёт на место
        final m = sheet
            ? (Matrix4.identity()
              ..translateByDouble(size.width / 2, size.height / 2, 0, 1)
              ..scaleByDouble(.96 + .04 * q, .96 + .04 * q, 1, 1)
              ..translateByDouble(-size.width / 2, -size.height / 2, 0, 1))
            : Matrix4.translationValues(-size.width * .16 * (1 - q), 0, 0);
        final dim = (sheet ? .06 : .1) * (1 - q);
        Widget layer(Widget child, bool visible) => Offstage(
              offstage: !visible,
              child: TickerMode(
                enabled: visible,
                child: Stack(children: [
                  Transform(transform: m, child: child),
                  if (dim > 0) Positioned.fill(child: IgnorePointer(child: ColoredBox(color: Color.fromRGBO(0, 0, 0, dim)))),
                ]),
              ),
            );
        final edge = sheet ? Offset(0, size.height * q) : Offset(size.width * q, 0);
        return Stack(children: [
          layer(base, underPanel == null && showUnder),
          if (underPanel != null) layer(underPanel, showUnder),
          if (top != null && showUnder) // тень у края панели: градиентная полоска вместо размытой тени на весь экран
            Positioned(
              left: sheet ? 0 : edge.dx - 24, top: sheet ? edge.dy - 24 : 0,
              width: sheet ? size.width : 24, height: sheet ? 24 : size.height,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: sheet ? Alignment.bottomCenter : Alignment.centerRight,
                      end: sheet ? Alignment.topCenter : Alignment.centerLeft,
                      colors: const [Color(0x260B1B3A), Color(0x000B1B3A)],
                    ),
                  ),
                ),
              ),
            ),
          if (panel != null)
            Transform.translate(
              offset: edge,
              // гаснет только уезжая; пока палец ведёт — плотная (Opacity 1 слоя не создаёт)
              child: Opacity(opacity: _closing ? (1 - q).clamp(0, 1) : 1, child: panel),
            ),
        ]);
      },
    );
  }
}

/// Панель: шапка «‹ Заголовок» и прокручиваемое тело. Шторка рисует шапку сама.
class _PanelFrame extends StatelessWidget {
  const _PanelFrame({required this.spec, this.animateIn = false});
  final PanelSpec spec;
  final bool animateIn;
  @override
  Widget build(BuildContext context) {
    final c = context.c, pad = MediaQuery.paddingOf(context);
    Widget body = spec.builder(context);
    if (animateIn) body = _CoverIn(up: spec.sheet, child: body);
    return ColoredBox(
      color: c.paper,
      child: spec.sheet
          ? Padding(padding: EdgeInsets.only(top: pad.top), child: body)
          : Column(children: [
              Padding(
                padding: EdgeInsets.fromLTRB(16, pad.top + 8, 16, 4),
                child: Row(children: [
                  RoundBtn(icon: 'back', label: 'Назад', onTap: () => context.panels.back()),
                  const SizedBox(width: 12),
                  Expanded(child: Text(spec.title, style: Fonts.sans(16, w: 600, color: c.ink), overflow: TextOverflow.ellipsis)),
                ]),
              ),
              Expanded(child: body),
            ]),
    );
  }
}

/// Круглая кнопка 44 с иконкой (назад, колокольчик, закрыть).
class RoundBtn extends StatelessWidget {
  const RoundBtn({super.key, required this.icon, required this.label, this.onTap, this.badge = 0, this.size = 44, this.turns = 0});
  final String icon, label;
  final VoidCallback? onTap;
  final int badge;
  final double size, turns;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Press(
      onTap: onTap,
      label: label,
      child: SizedBox(
        width: size, height: size,
        child: Stack(clipBehavior: Clip.none, children: [
          Container(
            width: size, height: size,
            decoration: BoxDecoration(color: c.card, shape: BoxShape.circle, border: Border.all(color: c.line)),
            alignment: Alignment.center,
            child: Ic(icon, size: size * .5, color: c.ink, turns: turns),
          ),
          if (badge > 0)
            Positioned(
              top: -2, right: -2,
              child: Container(
                constraints: const BoxConstraints(minWidth: 18), height: 18,
                padding: const EdgeInsets.symmetric(horizontal: 5),
                decoration: BoxDecoration(color: c.bad, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.paper, width: 2)),
                alignment: Alignment.center,
                child: Text('$badge', style: Fonts.sans(10, w: 700, color: const Color(0xFFFFFFFF), height: 1)),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Содержимое въезжает на 26 px и проявляется (300 мс).
class _CoverIn extends StatefulWidget {
  const _CoverIn({required this.child, this.up = false});
  final Widget child;
  final bool up;
  @override
  State<_CoverIn> createState() => _CoverInState();
}

class _CoverInState extends State<_CoverIn> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 300));
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) { _a.value = 1; } else if (!_a.isAnimating && _a.value == 0) { _a.forward(); }
  }
  @override
  void dispose() { _t.dispose(); _a.dispose(); super.dispose(); }
  late final _t = CurvedAnimation(parent: _a, curve: T.ease);
  // слоем, без перестройки содержимого панели каждый кадр
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return FadeTransition(
      opacity: _t,
      child: SlideTransition(
        position: Tween(begin: widget.up ? Offset(0, 26 / size.height) : Offset(26 / size.width, 0), end: Offset.zero).animate(_t),
        child: widget.child,
      ),
    );
  }
}

/// Жест «назад»: стартует после 14 px явно горизонтального (или, у шторки, вертикального) движения;
/// решает расстояние, резкий рывок закрывает, только если он длиннее 90 px.
class _SwipeBack extends StatefulWidget {
  const _SwipeBack({super.key, required this.child, required this.down, required this.onStart, required this.onMove, required this.onEnd});
  final Widget child;
  final bool down;
  final VoidCallback onStart;
  final ValueChanged<double> onMove;
  final Future<void> Function(bool close) onEnd;
  @override
  State<_SwipeBack> createState() => _SwipeBackState();
}

class _SwipeBackState extends State<_SwipeBack> {
  Offset? _p0;
  String? _axis; // 'go' — ведём жест, 'no' — не наш
  double _d = 0;
  DateTime _t0 = DateTime.now();
  bool _armed = false;
  final _blockScroll = ValueNotifier(false);

  bool _scrolledTop = true;

  void _down(PointerDownEvent e) {
    if (NoSwipe.hit) { NoSwipe.hit = false; _p0 = null; return; } // лента фото листается сама
    _p0 = e.position; _axis = null; _d = 0; _t0 = DateTime.now(); _armed = false; }

  void _move(PointerMoveEvent e) {
    if (_p0 == null || _axis == 'no') return;
    final dx = e.position.dx - _p0!.dx, dy = e.position.dy - _p0!.dy;
    final size = context.size!;
    if (_axis == null) {
      if (Offset(dx, dy).distance < T.swipeStart) return;
      final ok = widget.down
          ? dy > 0 && dy > dx.abs() * T.swipeRatio && _scrolledTop
          : dx > 0 && dx.abs() > dy.abs() * T.swipeRatio; // только вправо
      if (!ok) { _axis = 'no'; return; }
      _axis = 'go';
      _p0 = _p0! + (widget.down ? const Offset(0, T.swipeStart) : const Offset(T.swipeStart, 0)); // без рывка на старте
      _blockScroll.value = true;
      widget.onStart();
    }
    final dist = widget.down ? e.position.dy - _p0!.dy : e.position.dx - _p0!.dx;
    _d = dist < 0 ? 0 : dist;
    final full = widget.down ? size.height : size.width;
    widget.onMove((_d / full).clamp(0, 1));
    final armed = _d >= full * (widget.down ? T.sheetClosePart : T.panelClosePart);
    if (armed != _armed) { _armed = armed; if (armed) haptic(); }
  }

  void _up(PointerEvent e) {
    if (_axis == 'go') {
      final ms = DateTime.now().difference(_t0).inMilliseconds.clamp(1, 1 << 30);
      final flick = _d / ms > T.flickV && _d > T.flickMin;
      final close = e is! PointerCancelEvent && (_armed || flick);
      if (close && !_armed) haptic();
      widget.onEnd(close);
    }
    _p0 = null; _axis = null;
    _blockScroll.value = false;
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) { if (n.metrics.axis == Axis.vertical) _scrolledTop = n.metrics.pixels <= 0; return false; },
          child: ValueListenableBuilder<bool>(
            valueListenable: _blockScroll,
            // пока палец ведёт жест, прокрутка и нажатия под ним выключены
            builder: (_, b, child) => IgnorePointer(ignoring: b, child: child),
            child: widget.child,
          ),
        ),
      );
}

/// Область, где жест «назад» не начинается (горизонтальные ленты, как data-noswipe в прототипе).
/// Нажатие сначала доходит до неё (она глубже в дереве), потом до панели.
class NoSwipe extends StatelessWidget {
  const NoSwipe({super.key, required this.child});
  final Widget child;
  static bool hit = false;
  @override
  Widget build(BuildContext context) => Listener(onPointerDown: (_) => hit = true, child: child);
}
