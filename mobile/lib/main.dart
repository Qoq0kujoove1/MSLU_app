// MSLU App — приложение студента МГЛУ. Поведение: docs/app-spec.md, токены: design/flutter/tokens.json.
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';

import 'data/app_state.dart';
import 'screens/gates.dart';
import 'theme/tokens.dart';
import 'ui/shell.dart';
import 'ui/widgets.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState()..start();
  precacheIcons();
  runApp(MsluApp(state: state));
}

class MsluApp extends StatelessWidget {
  const MsluApp({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: state,
      child: MaterialApp(
        title: 'MSLU App',
        debugShowCheckedModeBanner: false,
        // системной «волны» и подсветки нажатия нет: отклик даёт Press (продавливание)
        theme: ThemeData(splashFactory: NoSplash.splashFactory, highlightColor: Colors.transparent, splashColor: Colors.transparent, fontFamily: 'Golos'),
        scrollBehavior: const _NoGlow(),
        home: const _Root(),
      ),
    );
  }
}

class _NoGlow extends ScrollBehavior {
  const _NoGlow();
  // мышью тоже можно тянуть списки и ленту фото (смотрим веб-сборку на компьютере)
  @override
  Set<PointerDeviceKind> get dragDevices => {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad, PointerDeviceKind.stylus};
  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;
}

class _Root extends StatelessWidget {
  const _Root();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final sysDark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final dark = app.theme == 'dark' || (app.theme == 'system' && sysDark);
    final target = AppColors.of(dark, app.icon);
    // тема и акцент перетекают плавно (350 мс), без мигания
    return TweenAnimationBuilder<AppColors>(
      tween: _ColorsTween(end: target),
      duration: MediaQuery.of(context).disableAnimations ? Duration.zero : T.themeFade,
      builder: (context, c, _) => AppColorsScope(
        colors: c,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          // строка состояния — цвет фона экрана; на заставке светлые значки
          value: (dark || app.gate == Gate.splash ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
              .copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: c.paper),
          child: DefaultTextStyle(
            style: Fonts.sans(15, color: c.ink),
            child: ColoredBox(
              color: c.paper,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: app.gate == Gate.app ? const Shell(key: ValueKey('app')) : KeyedSubtree(key: ValueKey(app.gate), child: gatePage(context, app.gate)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ColorsTween extends Tween<AppColors> {
  _ColorsTween({required AppColors end}) : super(begin: end, end: end);
  @override
  AppColors lerp(double t) => AppColors.lerp(begin!, end!, t);
}
