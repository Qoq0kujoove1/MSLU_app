// Заставка, вход, загрузка и экраны ошибок (docs/app-spec.md, раздел 15).
import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

import '../core/time.dart';
import '../data/app_state.dart';
import '../data/biometric.dart';
import '../theme/tokens.dart';
import '../ui/panels.dart';
import '../ui/shell.dart';
import '../ui/widgets.dart';
import 'profile.dart';
import 'schedule.dart';

class Splash extends StatefulWidget {
  const Splash({super.key});
  @override
  State<Splash> createState() => _SplashState();
}

class _SplashState extends State<Splash> with SingleTickerProviderStateMixin {
  late final _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200))..repeat();
  @override
  void dispose() { _a.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    return ColoredBox(
      color: AppColors.splash,
      child: Column(children: [
        Expanded(
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AnimatedBuilder(animation: _a, builder: (_, child) => Transform.scale(scale: 1 + .07 * sin(_a.value * pi), child: child),
                  child: ClipRRect(borderRadius: BorderRadius.circular(24), child: AppIcon(app.icon, size: 96))),
              const SizedBox(height: 22),
              Text('MSLU App', style: Fonts.serif(36, color: const Color(0xFFFFFFFF))),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(30, 0, 30, 50),
          child: Column(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: SizedBox(width: 132, height: 4, child: AnimatedBuilder(animation: _a, builder: (_, __) {
                final x = (_a.value * 2.2 % 1) * 1.42 - .42;
                return Stack(children: [
                  Container(color: const Color(0x2EFFFFFF)),
                  Positioned(left: 132 * x, width: 132 * .42, top: 0, bottom: 0, child: Container(color: AppColors.now)),
                ]);
              })),
            ),
            const SizedBox(height: 12),
            Text('Загружаем расписание…', style: Fonts.sans(14, color: const Color(0xB8FFFFFF))),
            const SizedBox(height: 12),
            Text('Московский государственный лингвистический университет', textAlign: TextAlign.center, style: Fonts.sans(11.5, color: const Color(0x7AFFFFFF), height: 1.4)),
          ]),
        ),
      ]),
    );
  }
}

/// Загрузка: скелетон Главной на месте будущих блоков.
class Loading extends StatelessWidget {
  const Loading({super.key});
  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return ColoredBox(
      color: context.c.paper,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, pad.top + 12, 16, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Shimmer(width: 44, height: 44, radius: 22), const SizedBox(width: 12),
            const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Shimmer(width: 180, height: 18), SizedBox(height: 8), Shimmer(width: 120, height: 12)])),
            const Shimmer(width: 44, height: 44, radius: 22),
          ]),
          const SizedBox(height: 14),
          const Row(children: [Shimmer(width: 112, height: 28, radius: 999), SizedBox(width: 12), Shimmer(width: 72, height: 28, radius: 999), SizedBox(width: 12), Shimmer(width: 120, height: 28, radius: 999)]),
          const SizedBox(height: 14),
          const Shimmer(height: 196, radius: 22),
          const SizedBox(height: 24),
          const Shimmer(width: 160, height: 20),
          const SizedBox(height: 12),
          for (var i = 0; i < 3; i++)
            const Padding(padding: EdgeInsets.only(bottom: 10), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Shimmer(width: 44, height: 16), SizedBox(width: 12), Expanded(child: Shimmer(height: 78, radius: 14)),
            ])),
        ]),
      ),
    );
  }
}

class Login extends StatefulWidget {
  const Login({super.key});
  @override
  State<Login> createState() => _LoginState();
}

class _LoginState extends State<Login> with SingleTickerProviderStateMixin {
  final login = TextEditingController(), pass = TextEditingController();
  late final _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 350));
  bool show = false, busy = false, help = false;
  String err = '';

  @override
  void dispose() { login.dispose(); pass.dispose(); _shake.dispose(); super.dispose(); }

  Future<void> _go() async {
    setState(() { busy = true; err = ''; });
    final e = await context.appRead.signIn(login.text, pass.text);
    if (!mounted) return;
    setState(() { busy = false; err = e ?? ''; });
    if (e != null) _shake.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c, app = context.app, pad = MediaQuery.paddingOf(context);
    void clear(String _) { if (err.isNotEmpty) setState(() => err = ''); }
    return ColoredBox(
      color: c.paper,
      child: ListView(padding: EdgeInsets.fromLTRB(24, pad.top + 40, 24, 24), children: [
        Row(children: [ClipRRect(borderRadius: BorderRadius.circular(11), child: AppIcon(app.icon, size: 44)), const SizedBox(width: 12), Text('MSLU App', style: Fonts.serif(22, color: c.ink))]),
        const SizedBox(height: 38),
        AnimatedBuilder(
          animation: _shake,
          builder: (_, child) => Transform.translate(offset: Offset(sin(_shake.value * pi * 4) * 6 * (1 - _shake.value), 0), child: child),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Вход', style: Fonts.serif(38, color: c.ink, height: 1.08)),
            const SizedBox(height: 8),
            Text('Используйте учётную запись МГЛУ', style: Fonts.sans(16, color: c.ink2)),
            const SizedBox(height: 26),
            Field(label: 'Логин', controller: login, bad: err.isNotEmpty, onChanged: clear, autofill: const ['username']),
            Field(
              label: 'Пароль', controller: pass, obscure: !show, bad: err.isNotEmpty, onChanged: clear, autofill: const ['password'],
              suffix: Press(
                label: show ? 'Скрыть пароль' : 'Показать пароль', onTap: () => setState(() => show = !show),
                child: SizedBox(width: 48, height: 48, child: Center(child: Ic(show ? 'eyeoff' : 'eye', color: c.ink3))),
              ),
            ),
            if (err.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 14), child: Semantics(liveRegion: true, child: Text(err, style: Fonts.sans(14, w: 600, color: c.bad, height: 1.4)))),
            Btn(busy ? 'Входим…' : 'Войти', busy: busy, onTap: _go),
          ]),
        ),
        const SizedBox(height: 20),
        Press(onTap: () => setState(() => help = !help), child: Text('Не получается войти?', style: Fonts.sans(14.5, w: 600, color: c.accentText))),
        if (help)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text('Логин и пароль те же, что в личном кабинете МГЛУ. Забыли пароль — сбросьте его там. Не помогло: напишите в поддержку.',
              style: Fonts.sans(14.5, color: c.ink2, height: 1.5))),
        const SizedBox(height: 26),
        Text('Сессия действует до 30 дней, повторно входить не придётся.', style: Fonts.sans(13, color: c.ink3, height: 1.45)),
      ]),
    );
  }
}

/// Сессия сохранена, вход по биометрии включён: системное окно открывается само;
/// отменили — кнопка «Войти …» вызывает его снова, «Войти с паролем» — обычный вход.
class Locked extends StatefulWidget {
  const Locked({super.key});
  @override
  State<Locked> createState() => _LockedState();
}

class _LockedState extends State<Locked> {
  bool busy = false, failed = false;

  @override
  void initState() {
    super.initState();
    // в браузере (iPhone через сайт) Face ID открывается только по нажатию — там ждём кнопку
    if (!kIsWeb) WidgetsBinding.instance.addPostFrameCallback((_) => _go());
  }

  Future<void> _go() async {
    if (busy) return;
    setState(() { busy = true; failed = false; });
    final ok = await context.appRead.unlock();
    if (mounted && !ok) setState(() { busy = false; failed = true; });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c, app = context.app, name = bioName(app.bioKind);
    return ColoredBox(
      color: c.paper,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [ClipRRect(borderRadius: BorderRadius.circular(11), child: AppIcon(app.icon, size: 44)), const SizedBox(width: 12), Text('MSLU App', style: Fonts.serif(22, color: c.ink))]),
            const Spacer(),
            Center(child: Press(onTap: _go, label: 'Войти $name', child: IconTile(bioIcon(app.bioKind), size: 88, radius: 28, fg: c.blue))),
            const SizedBox(height: 22),
            Text('Приложение защищено', textAlign: TextAlign.center, style: Fonts.serif(28, color: c.ink)),
            const SizedBox(height: 8),
            Text(failed ? 'Не получилось. Попробуйте ещё раз или войдите с паролем.' : 'Подтвердите, что это вы',
                textAlign: TextAlign.center, style: Fonts.sans(15, color: failed ? c.bad : c.ink2, height: 1.4)),
            const Spacer(),
            Btn('Войти $name', icon: bioIcon(app.bioKind), busy: busy, onTap: _go),
            const SizedBox(height: 10),
            Btn('Войти с паролем', ghost: true, onTap: () => app.signOut()),
          ]),
        ),
      ),
    );
  }
}

/// Экран ошибки: картинка-плитка, заголовок, текст, 1–2 кнопки.
class ErrorPage extends StatefulWidget {
  const ErrorPage({super.key, required this.icon, required this.title, required this.text, required this.a, this.b, this.tone = '', this.code});
  final String icon, title, text, tone;
  final String? code;
  final (String, Future<void> Function()) a;
  final (String, Future<void> Function())? b;
  @override
  State<ErrorPage> createState() => _ErrorPageState();
}

class _ErrorPageState extends State<ErrorPage> {
  bool busy = false;
  @override
  Widget build(BuildContext context) {
    final c = context.c, pad = MediaQuery.paddingOf(context);
    final (bg, fg) = widget.tone == 'bad' ? (c.badSoft, c.bad) : widget.tone == 'warn' ? (c.warnSoft, c.warn) : (c.blueSoft, c.blue);
    return ColoredBox(
      color: c.paper,
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, pad.top + 40, 24, pad.bottom + 28),
        child: Column(children: [
          Expanded(
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Stack(children: [
                  Container(width: 136, height: 136, decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(42)), alignment: Alignment.center,
                      child: Container(width: 86, height: 86, alignment: Alignment.center, decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(27)),
                          child: Ic(widget.icon, size: 42, color: fg))),
                  if (widget.tone != 'bad')
                    Positioned(right: 8, top: 8, child: Container(width: 24, height: 24, decoration: BoxDecoration(color: AppColors.now, shape: BoxShape.circle, border: Border.all(color: c.paper, width: 4)))),
                ]),
                const SizedBox(height: 30),
                Text(widget.title, textAlign: TextAlign.center, style: Fonts.serif(30, color: c.ink, height: 1.15)),
                const SizedBox(height: 10),
                ConstrainedBox(constraints: const BoxConstraints(maxWidth: 300),
                    child: Text(widget.text, textAlign: TextAlign.center, style: Fonts.sans(16, color: c.ink2, height: 1.5))),
                if (widget.code != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(widget.code!, style: Fonts.sans(12.5, w: 500, color: c.ink3))),
              ]),
            ),
          ),
          Btn(busy ? 'Проверяем…' : widget.a.$1, busy: busy, onTap: () async { setState(() => busy = true); await widget.a.$2(); if (mounted) setState(() => busy = false); }),
          if (widget.b != null) ...[const SizedBox(height: 10), Btn(widget.b!.$1, ghost: true, onTap: () => widget.b!.$2())],
        ]),
      ),
    );
  }
}

Widget gatePage(BuildContext context, Gate g) {
  final app = context.app;
  Future<void> retry() => app.refresh();
  return switch (g) {
    Gate.splash => const Splash(),
    Gate.login => const Login(),
    Gate.locked => const Locked(),
    Gate.loading => const Loading(),
    Gate.offline => ErrorPage(icon: 'wifi', title: 'Нет сети', text: 'Чтобы загрузить расписание в первый раз, нужен интернет. Подключитесь к Wi-Fi или мобильной сети.', a: ('Повторить', retry)),
    Gate.server => ErrorPage(icon: 'server', title: 'Сервер не отвечает', text: 'Проблема на нашей стороне, ваши данные в безопасности. Попробуйте через пару минут.',
        code: 'Код 503 · ${hm(Clock.now())}', a: ('Повторить', retry), b: ('Открыть сохранённое расписание', () async => app.openSaved())),
    Gate.session => ErrorPage(icon: 'lock', title: 'Сессия завершена', text: 'Прошло 30 дней или пароль сменили на другом устройстве. Войдите снова.',
        a: ('Войти', () async => app.signOut())),
    Gate.disabled => ErrorPage(icon: 'off', tone: 'bad', title: 'Аккаунт отключён', text: 'Доступ закрыт, данные на этом устройстве удалены. Если это ошибка, обратитесь в деканат.',
        a: ('Связаться с деканатом', () async => app.say('Деканат: телефон и почта откроются здесь')), b: ('Выйти', () async => app.signOut())),
    Gate.app => const SizedBox.shrink(),
  };
}

/// «Этой пары больше нет» — открыли пару по ссылке, а её уже нет.
void openGone(BuildContext context) => context.panels.open('Пара', (_) => const GoneBody());

class GoneBody extends StatelessWidget {
  const GoneBody({super.key});
  @override
  Widget build(BuildContext context) => ErrorPage(
        icon: 'search', title: 'Этой пары больше нет', text: 'Её отменили или убрали из расписания.',
        a: ('К расписанию', () async => context.goTab('cal')),
      );
}
