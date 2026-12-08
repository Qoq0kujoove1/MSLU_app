// Каркас: раздел, плавающее стеклянное меню с каплей, плашка связи, баннер push, тост.
// docs/app-spec.md, разделы 2–3 и 14.
import 'dart:async';
import 'dart:ui';

import 'package:flutter/widgets.dart';

import '../core/perf.dart';
import '../core/web_bridge.dart';
import '../core/time.dart';
import '../data/app_state.dart';
import '../data/models.dart';
import '../screens/grades.dart';
import '../screens/home.dart';
import '../screens/homework.dart';
import '../screens/notifications.dart';
import '../screens/profile.dart';
import '../screens/schedule.dart';
import '../theme/tokens.dart';
import 'panels.dart';
import 'widgets.dart';

const tabs = [('home', 'Главная', 'home'), ('cal', 'Пары', 'cal'), ('grades', 'Оценки', 'chart'), ('hw', 'ДЗ', 'task'), ('me', 'Профиль', 'user')];

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);
  static AppState of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

extension AppX on BuildContext {
  AppState get app => AppScope.of(this);
  /// Без подписки на изменения (для обработчиков нажатий).
  AppState get appRead => (getElementForInheritedWidgetOfExactType<AppScope>()!.widget as AppScope).notifier!;
}

/// Переключение раздела извне (быстрые действия, «Все ДЗ ›»).
class TabsCtl extends ChangeNotifier {
  String tab = 'home';
  int dir = 1;
  void go(String t) {
    if (t == tab) return;
    final ids = tabs.map((e) => e.$1).toList();
    dir = ids.indexOf(t) > ids.indexOf(tab) ? 1 : -1;
    tab = t;
    notifyListeners();
  }
}

class TabsScope extends InheritedNotifier<TabsCtl> {
  const TabsScope({super.key, required TabsCtl ctl, required super.child}) : super(notifier: ctl);
  static TabsCtl of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<TabsScope>()!.notifier!;
}

extension TabsX on BuildContext {
  void goTab(String t) { panels.closeAll(); (getElementForInheritedWidgetOfExactType<TabsScope>()!.widget as TabsScope).notifier!.go(t); }
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  final tabsCtl = TabsCtl();
  final panels = Panels();

  @override
  void initState() {
    super.initState();
    panels.onFirstPanel = (t) => Future.delayed(const Duration(milliseconds: 450), () { if (mounted) context.appRead.say(t); });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c, app = context.app;
    return TabsScope(
      ctl: tabsCtl,
      child: PanelsScope(
        panels: panels,
        child: PopScope(
          canPop: false,
          onPopInvokedWithResult: (did, _) { if (!did) panels.back(); }, // системный «назад» закрывает панель
          child: ColoredBox(
            color: c.paper,
            child: Stack(children: [
              PanelHost(
                panels: panels,
                base: Stack(children: [
                  Positioned.fill(child: _Tabs(ctl: tabsCtl)),
                  // под строкой состояния — фон экрана: на Android приложение рисуется до самого верха,
                  // и прокрученный текст заезжал под часы
                  Positioned(left: 0, right: 0, top: 0, height: MediaQuery.paddingOf(context).top, child: ColoredBox(color: c.paper)),
                  const Positioned(left: 0, right: 0, top: 0, child: _Banner()),
                  Positioned(left: 0, right: 0, bottom: 0, child: RepaintBoundary(child: _GlassNav(ctl: tabsCtl))),
                ]),
              ),
              if (app.updateReady) const _UpdatePill(),
              _PushBanner(note: app.push),
              _Toast(text: app.toast),
            ]),
          ),
        ),
      ),
    );
  }
}

double navGap(BuildContext c) { final b = MediaQuery.paddingOf(c).bottom; return b - 16 > 8 ? b - 16 : 8; }

/// Раздел: новый въезжает на 24 px со стороны раздела за 260 мс; старый исчезает сразу.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.ctl});
  final TabsCtl ctl;
  @override
  Widget build(BuildContext context) {
    final t = TabsScope.of(context).tab;
    final screen = switch (t) {
      'cal' => const ScheduleScreen(),
      'grades' => const GradesScreen(),
      'hw' => const HomeworkScreen(),
      'me' => const ProfileScreen(),
      _ => const HomeScreen(),
    };
    return _SlideIn(key: ValueKey(t), dir: ctl.dir, child: screen);
  }
}

class _SlideIn extends StatefulWidget {
  const _SlideIn({super.key, required this.child, required this.dir});
  final Widget child;
  final int dir;
  @override
  State<_SlideIn> createState() => _SlideInState();
}

class _SlideInState extends State<_SlideIn> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: T.tabSwitch);
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) { _a.value = 1; } else if (_a.value == 0 && !_a.isAnimating) { _a.forward(); }
  }
  @override
  void dispose() { _t.dispose(); _a.dispose(); super.dispose(); }
  late final _t = CurvedAnimation(parent: _a, curve: T.ease);
  // FadeTransition и SlideTransition меняют только слой — содержимое раздела не перестраивается каждый кадр
  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _t,
        child: SlideTransition(
          position: Tween(begin: Offset(widget.dir * 24 / MediaQuery.sizeOf(context).width, 0), end: Offset.zero).animate(_t),
          child: widget.child,
        ),
      );
}

/// Общая обёртка раздела: отступы, прокрутка под меню, «потянуть — обновить».
/// Идёт ли прокрутка: на это время замирают необязательные анимации (пульс «Идёт сейчас»).
/// «Закончилась» — через 0,5 с после последнего движения: колесо мыши и короткие жесты дают пачку
/// мелких начал и концов прокрутки, и без задержки анимация запускалась бы снова между ними.
final scrolling = ValueNotifier(false);
Timer? _scrollIdle;
void _scrolled() {
  scrolling.value = true;
  _scrollIdle?.cancel();
  _scrollIdle = Timer(const Duration(milliseconds: 500), () => scrolling.value = false);
}

class ScreenScroll extends StatelessWidget {
  const ScreenScroll({super.key, required this.children, this.fab});
  final List<Widget> children;
  final Widget? fab;
  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final banner = context.app.bannerText != null ? 30.0 : 0.0;
    return Stack(children: [
      PullToRefresh(
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n is ScrollUpdateNotification || n is OverscrollNotification) _scrolled();
            return false;
          },
          child: ListView(
          physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
          padding: EdgeInsets.fromLTRB(T.screenX, pad.top + 4 + banner, T.screenX, navGap(context) + 84),
          children: children,
        ),
        ),
      ),
      if (fab != null) Positioned(right: 20, bottom: navGap(context) + 78, child: fab!),
    ]);
  }
}

/// Потянуть вниз — обновить: сопротивление 0,5, порог 70 px, не больше 120 px.
class PullToRefresh extends StatefulWidget {
  const PullToRefresh({super.key, required this.child});
  final Widget child;
  @override
  State<PullToRefresh> createState() => _PullToRefreshState();
}

class _PullToRefreshState extends State<PullToRefresh> with SingleTickerProviderStateMixin {
  double _pull = 0;
  bool _armed = false, _busy = false, _atTop = true;
  double? _y0;
  late final _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 800));

  @override
  void dispose() { _spin.dispose(); super.dispose(); }

  Future<void> _release() async {
    _y0 = null;
    if (_armed && !_busy) {
      setState(() { _busy = true; _pull = 56; });
      _spin.repeat();
      final app = context.appRead;
      await app.refresh();
      app.say(app.netDown ? 'Нет сети: показываем данные на ${app.lastOk != null ? hm(app.lastOk!) : '—'}' : 'Расписание обновлено в ${hm(Clock.now())}');
      if (!mounted) return; // пока обновлялось, перешли в другой раздел — этого экрана уже нет
      _spin.stop();
    }
    if (mounted) setState(() { _busy = false; _armed = false; _pull = 0; });
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (e) { if (_atTop && !_busy) _y0 = e.position.dy; },
      onPointerMove: (e) {
        if (_y0 == null || _busy) return;
        final dy = e.position.dy - _y0!;
        if (dy < 0 && _pull == 0) { _y0 = null; return; }
        final d = (dy * .5).clamp(0, T.pullMax).toDouble();
        final armed = d >= T.pullLimit;
        if (armed != _armed) { if (armed) haptic(); }
        setState(() { _pull = d; _armed = armed; });
      },
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) { if (n.metrics.axis == Axis.vertical) _atTop = n.metrics.pixels <= 0; return false; },
        child: Stack(children: [
          AnimatedContainer(
            duration: _y0 != null ? Duration.zero : const Duration(milliseconds: 320),
            curve: T.ease,
            transform: Matrix4.translationValues(0, _pull, 0),
            child: widget.child,
          ),
          if (_pull > 0)
            Positioned(
              top: MediaQuery.paddingOf(context).top + _pull - 40,
              left: 0, right: 0,
              child: IgnorePointer(
                child: Opacity(
                  opacity: (_pull / 30).clamp(0, 1),
                  child: _PullBadge(progress: (_pull / T.pullLimit).clamp(0, 1), armed: _armed, busy: _busy, spin: _spin),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Индикатор «потянуть — обновить»: тонкое кольцо на карточке, дорисовывается по мере протягивания;
/// у порога — акцентным цветом, во время обновления — крутится. Без надписей.
class _PullBadge extends StatelessWidget {
  const _PullBadge({required this.progress, required this.armed, required this.busy, required this.spin});
  final double progress;
  final bool armed, busy;
  final Animation<double> spin;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Center(
      child: Container(
        width: 34, height: 34,
        decoration: BoxDecoration(color: c.card, shape: BoxShape.circle, border: Border.all(color: c.line)),
        child: busy
            ? RotationTransition(turns: spin, child: CustomPaint(painter: _Ring(.3, c.blue)))
            : CustomPaint(painter: _Ring(progress * .92, armed ? c.blue : c.ink3)),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  _Ring(this.part, this.color);
  final double part;
  final Color color;
  @override
  void paint(Canvas canvas, Size s) {
    if (part <= 0) return;
    final p = Paint()..style = PaintingStyle.stroke..strokeWidth = 2..strokeCap = StrokeCap.round..color = color;
    canvas.drawArc((Offset.zero & s).deflate(9), -1.5708, 6.2832 * part, false, p);
  }
  @override
  bool shouldRepaint(_Ring o) => o.part != part || o.color != color;
}

extension BannerX on AppState {
  /// Плашка связи: одна за раз (раздел 14).
  (String, String, bool)? get banner {
    if (netDown && lastOk != null) return ('wifi', 'Нет связи с сервером · данные на ${hm(lastOk!)}', false);
    if (sync?.status == 'stale') return ('server', 'Нет связи с МГЛУ · расписание от ${ago(sync!.age)}', false);
    if (sync?.status == 'failed') return ('alert', 'МГЛУ прислал неполные данные · показываем прежнее расписание', true);
    return null;
  }
  String? get bannerText => banner?.$2;
}

class _Banner extends StatelessWidget {
  const _Banner();
  @override
  Widget build(BuildContext context) {
    final b = context.app.banner, c = context.c;
    if (b == null) return const SizedBox.shrink();
    final fg = b.$3 ? c.bad : c.warn;
    return Container(
      color: b.$3 ? c.badSoft : c.warnSoft,
      padding: EdgeInsets.fromLTRB(20, MediaQuery.paddingOf(context).top + 6, 20, 6),
      child: Row(children: [
        Ic(b.$1, size: 16, color: fg), const SizedBox(width: 8),
        Expanded(child: Text(b.$2, style: Fonts.sans(13, w: 600, color: fg), maxLines: 1, overflow: TextOverflow.ellipsis)),
      ]),
    );
  }
}

/// Нижнее меню — «жидкое стекло»: размытие и насыщенность того, что под ним, полупрозрачная заливка,
/// тонкий световой кант. Подсветка раздела — капля: перетекает, вытягиваясь в пути, с пружинкой.
/// Прижать и вести пальцем — капля становится линзой и едет за пальцем, отпустили — открылся раздел.
class _GlassNav extends StatefulWidget {
  const _GlassNav({required this.ctl});
  final TabsCtl ctl;
  @override
  State<_GlassNav> createState() => _GlassNavState();
}

class _GlassNavState extends State<_GlassNav> with SingleTickerProviderStateMixin {
  late final _pill = AnimationController(vsync: this, duration: const Duration(milliseconds: 560));
  double _from = 0, _to = 0;
  double? _lensX;
  int? _hover;
  double? _x0;

  int get _idx => tabs.indexWhere((t) => t.$1 == widget.ctl.tab);

  @override
  void initState() {
    super.initState();
    _from = _to = _idx.toDouble();
    widget.ctl.addListener(_moved);
  }

  @override
  void dispose() { widget.ctl.removeListener(_moved); _pill.dispose(); super.dispose(); }

  void _moved() {
    final i = _idx.toDouble();
    setState(() {}); // подписи и иконки меню — под новый раздел
    if (i == _to) return;
    _from = _lensX != null ? _lensX! : _currentPos();
    _to = i;
    if (MediaQuery.of(context).disableAnimations) { _from = i; setState(() {}); return; }
    _pill.forward(from: 0);
  }

  double _currentPos() => _from + (_to - _from) * const Cubic(.25, .8, .25, 1).transform(_pill.value);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(valueListenable: Perf.lite, builder: (context, lite, _) => _nav(context, lite));

  Widget _nav(BuildContext context, bool lite) {
    final c = context.c;
    final w = MediaQuery.sizeOf(context).width - 20, inner = w - 10, cell = inner / tabs.length;
    return Padding(
      padding: EdgeInsets.fromLTRB(10, 0, 10, navGap(context)),
      child: Listener(
        onPointerDown: (e) => _x0 = e.localPosition.dx,
        onPointerMove: (e) {
          if (_x0 == null) return;
          if (_lensX == null && (e.localPosition.dx - _x0!).abs() < 8) return;
          final x = ((e.localPosition.dx - 5) / cell - .5).clamp(0, tabs.length - 1.0).toDouble();
          final h = x.round();
          if (h != _hover) haptic();
          setState(() { _lensX = x; _hover = h; });
        },
        onPointerUp: (_) {
          _x0 = null;
          if (_lensX == null) return;
          final h = _hover!;
          _from = _lensX!;
          setState(() { _lensX = null; _hover = null; });
          if (tabs[h].$1 != widget.ctl.tab) { context.goTab(tabs[h].$1); } else { _to = -1; _moved(); }
        },
        onPointerCancel: (_) => setState(() { _x0 = null; _lensX = null; _hover = null; }),
        // в светлой теме белое стекло на светлом фоне сливалось: мягкая тень снизу отделяет меню от экрана
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(32),
            boxShadow: c.dark ? null : const [BoxShadow(color: Color(0x240B1B3A), blurRadius: 22, spreadRadius: -6, offset: Offset(0, 8))],
          ),
          child: ClipRRect(
          borderRadius: BorderRadius.circular(32),
          child: _glass(
            lite,
            CustomPaint(
              foregroundPainter: _Rim(c.dark),
              child: Container(
                height: 64,
                padding: const EdgeInsets.all(5),
                // экономно: без размытия, почти непрозрачная заливка — меню читается и без стекла
                color: c.card.withValues(alpha: lite ? .96 : (c.dark ? .60 : .66)),
                child: Stack(children: [
                  AnimatedBuilder(
                    animation: _pill,
                    builder: (_, __) {
                      final lens = _lensX != null;
                      final t = _pill.value;
                      double pos, sx = 1, sy = 1;
                      if (lens) {
                        pos = _lensX!; sx = 1.14; sy = 1.22;
                      } else {
                        pos = _from + (_to - _from) * const Cubic(.25, .8, .25, 1).transform(t);
                        final stretch = 1 + ((_to - _from).abs() * cell / 420).clamp(0, .45);
                        // в пути вытягивается, у цели сплющивается и встаёт на место
                        if (t < .42) { sx = 1 + (stretch - 1) * (t / .42); } else if (t < .72) { sx = stretch + (.94 - stretch) * ((t - .42) / .3); } else if (t < .88) { sx = .94 + .08 * ((t - .72) / .16); } else { sx = 1.02 - .02 * ((t - .88) / .12); }
                        sy = 1 / (sx > 0 ? (sx < 1 ? 1 : sx) : 1);
                        if (sx < 1) sy = 1.06;
                      }
                      return Positioned(
                        left: pos * cell, top: 0, width: cell, height: 54,
                        child: Transform.scale(
                          scaleX: sx, scaleY: sy,
                          child: Container(
                            decoration: BoxDecoration(
                              color: c.blueSoft.withValues(alpha: lens ? .45 : .75),
                              borderRadius: BorderRadius.circular(27),
                              border: Border.all(color: const Color(0xFFFFFFFF).withValues(alpha: c.dark ? .07 : (lens ? .35 : .18))),
                              boxShadow: [BoxShadow(color: (c.dark ? const Color(0xFF000000) : const Color(0xFF0B1B3A)).withValues(alpha: lens ? .4 : .25),
                                  blurRadius: lens ? 24 : 8, spreadRadius: lens ? -8 : -4, offset: Offset(0, lens ? 10 : 2))],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  Row(children: [
                    for (var i = 0; i < tabs.length; i++)
                      Expanded(
                        child: Press(
                          scale: .9, dim: false,
                          label: tabs[i].$2,
                          onTap: () { haptic(); context.goTab(tabs[i].$1); },
                          child: SizedBox(
                            height: 54,
                            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                              AnimatedScale(
                                scale: i == _idx ? 1.12 : 1, duration: const Duration(milliseconds: 280), curve: T.ease,
                                child: Ic(tabs[i].$3, color: i == _idx || i == _hover ? c.accentText : c.ink3),
                              ),
                              const SizedBox(height: 3),
                              Text(tabs[i].$2, style: Fonts.sans(11.5, w: i == _idx ? 700 : 500, color: i == _idx || i == _hover ? c.accentText : c.ink3)),
                            ]),
                          ),
                        ),
                      ),
                  ]),
                ]),
              ),
            ),
          ),
          ),
        ),
      ),
    );
  }

  /// Размытие того, что под меню, — самое дорогое в кадре прокрутки: на слабом телефоне его нет.
  Widget _glass(bool lite, Widget child) {
    if (lite) return child;
    final c = context.c;
    return BackdropFilter(
      filter: ImageFilter.compose(outer: ImageFilter.blur(sigmaX: 24, sigmaY: 24), inner: ColorFilter.matrix(_saturate(c.dark ? 1.7 : 1.9))),
      child: child,
    );
  }

  static List<double> _saturate(double s) {
    const r = .2126, g = .7152, b = .0722;
    final i = 1 - s;
    return [r * i + s, g * i, b * i, 0, 0, r * i, g * i + s, b * i, 0, 0, r * i, g * i, b * i + s, 0, 0, 0, 0, 0, 1, 0];
  }
}

/// Световой кант: ярче сверху, гаснет к бокам, слегка отсвечивает снизу.
class _Rim extends CustomPainter {
  _Rim(this.dark);
  final bool dark;
  @override
  void paint(Canvas canvas, Size s) {
    // в тёмной теме — светлый кант; в светлой белый кант на белом не виден, поэтому тонкая тёмная линия
    final a = dark ? [.26, .06, .02, .10] : [.10, .07, .07, .12];
    final base = dark ? const Color(0xFFFFFFFF) : const Color(0xFF0B1B3A);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: const [0, .35, .65, 1],
              colors: [for (final x in a) base.withValues(alpha: x)])
          .createShader(Offset.zero & s);
    canvas.drawRRect(RRect.fromRectAndRadius((Offset.zero & s).deflate(.5), const Radius.circular(32)), p);
  }
  @override
  bool shouldRepaint(_Rim o) => o.dark != dark;
}

/// Push, пока приложение открыто: баннер сверху на 7 с, нажатие открывает шторку.
class _PushBanner extends StatefulWidget {
  const _PushBanner({required this.note});
  final ValueNotifier<Note?> note;
  @override
  State<_PushBanner> createState() => _PushBannerState();
}

class _PushBannerState extends State<_PushBanner> {
  Timer? _t;
  Note? _n;
  bool _on = false;
  @override
  void initState() { super.initState(); widget.note.addListener(_show); }
  // уехал за край — убрать совсем: иначе он с тяжёлой тенью рисовался бы каждый кадр за экраном
  void _gone() { if (!_on && mounted) setState(() => _n = null); }
  @override
  void dispose() { widget.note.removeListener(_show); _t?.cancel(); super.dispose(); }
  void _show() {
    final n = widget.note.value;
    if (n == null) return;
    setState(() { _n = n; _on = true; });
    _t?.cancel();
    _t = Timer(const Duration(seconds: 7), () { if (mounted) setState(() => _on = false); });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c, n = _n;
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 400), curve: T.ease,
      left: 10, right: 10, top: _on ? MediaQuery.paddingOf(context).top + 8 : -160,
      onEnd: _gone,
      child: n == null
          ? const SizedBox.shrink()
          : Press(
              scale: .975,
              onTap: () { setState(() => _on = false); openNotifications(context); },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(22), border: Border.all(color: c.line),
                    boxShadow: const [BoxShadow(color: Color(0x800B1B3A), blurRadius: 40, spreadRadius: -14, offset: Offset(0, 18))]),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  ClipRRect(borderRadius: BorderRadius.circular(10), child: AppIcon(context.app.icon, size: 38)),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [Text('MSLU App', style: Fonts.sans(12, w: 500, color: c.ink3)), const Spacer(), Text('сейчас', style: Fonts.sans(12, w: 500, color: c.ink3))]),
                      const SizedBox(height: 1),
                      Text(n.title, style: Fonts.sans(14.5, w: 700, color: c.ink)),
                      Text(n.body, maxLines: 2, overflow: TextOverflow.ellipsis, style: Fonts.sans(13.5, color: c.ink2, height: 1.35)),
                    ]),
                  ),
                ]),
              ),
            ),
    );
  }
}

/// Веб-версия: вышла новая — плашка над меню «Новая версия · Обновить» (перезагружает страницу).
class _UpdatePill extends StatelessWidget {
  const _UpdatePill();
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Positioned(
      left: 16, right: 16, bottom: navGap(context) + 76,
      child: Center(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          decoration: BoxDecoration(color: c.solid, borderRadius: BorderRadius.circular(999)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Ic('up', size: 18, color: c.onSolid), const SizedBox(width: 8),
            Text('Вышла новая версия', style: Fonts.sans(14, w: 600, color: c.onSolid)),
            const SizedBox(width: 10),
            Press(
              label: 'Обновить приложение', onTap: webReload,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(color: c.blue, borderRadius: BorderRadius.circular(999)),
                child: Text('Обновить', style: Fonts.sans(14, w: 700, color: const Color(0xFFFFFFFF))),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Тост: тёмная плашка над меню, 2,2 с, новый заменяет старый.
class _Toast extends StatefulWidget {
  const _Toast({required this.text});
  final ValueNotifier<String?> text;
  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> {
  Timer? _t;
  String _s = '';
  bool _on = false;
  @override
  void initState() { super.initState(); widget.text.addListener(_show); }
  @override
  void dispose() { widget.text.removeListener(_show); _t?.cancel(); super.dispose(); }
  void _show() {
    final s = widget.text.value;
    if (s == null) return;
    setState(() { _s = s; _on = true; });
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 2200), () { if (mounted) setState(() => _on = false); });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Positioned(
      left: 0, right: 0, bottom: navGap(context) + 80,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: _on ? 1 : 0, duration: const Duration(milliseconds: 200),
          child: AnimatedSlide(
            offset: _on ? Offset.zero : const Offset(0, .3), duration: const Duration(milliseconds: 200),
            child: Center(
              child: Container(
                constraints: const BoxConstraints(maxWidth: 320),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                decoration: BoxDecoration(color: c.solid, borderRadius: BorderRadius.circular(14)),
                child: Text(_s, textAlign: TextAlign.center, style: Fonts.sans(14, w: 600, color: c.onSolid)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
