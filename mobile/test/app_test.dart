// Проверки приложения на поддельном сервере (ответы — в формате API стенда).
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mslu_app/core/perf.dart';
import 'package:mslu_app/core/time.dart';
import 'package:mslu_app/data/api.dart';
import 'package:mslu_app/data/app_state.dart';
import 'package:mslu_app/data/biometric.dart';
import 'package:mslu_app/main.dart';
import 'package:mslu_app/screens/home.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// «Сейчас» на сервере — четверг 19 ноября 2026, 14:50: идёт пара 14:30–15:50.
const serverTime = '2026-11-19T14:50:00+03:00';

class FakeServer {
  int refreshCalls = 0;
  bool expireNext = false;
  final calls = <String>[];

  Map<String, dynamic> l(String id, String s, String e, String subj, {String b = 'Остоженка 36', String r = '403'}) => {
        'id': id, 'starts_at': '2026-11-19T$s:00+03:00', 'ends_at': '2026-11-19T$e:00+03:00', 'subject': subj, 'kind': 'seminar',
        'teacher': 'Ирина Павлова', 'building': b, 'room': r, 'floor': null, 'online_url': null, 'subgroup': null, 'status': 'scheduled', 'change': null,
      };

  Future<http.Response> handle(http.Request q) async {
    final p = q.url.path;
    calls.add(p);
    http.Response j(Object o, [int s = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), s, headers: {'content-type': 'application/json'});
    if (p == '/api/v1/auth/login') {
      final b = jsonDecode(q.body);
      if (b['password'] != 'mslu2026') return j({'error': {'code': 'INVALID_CREDENTIALS', 'message': 'Неверный логин или пароль. Проверьте раскладку и Caps Lock.'}}, 401);
      return j({'access_token': 'a1', 'refresh_token': 'r1', 'expires_in': 28800});
    }
    if (p == '/api/v1/auth/refresh') { refreshCalls++; return j({'access_token': 'a2', 'refresh_token': 'r2'}); }
    if (expireNext && q.headers['authorization'] == 'Bearer a1') {
      return j({'error': {'code': 'TOKEN_EXPIRED', 'message': 'Токен истёк'}}, 401);
    }
    return switch (p) {
      '/api/v1/me' => j({'display_name': 'Анна Иванова', 'email': 'anna@example.test', 'group': {'code': 'ЛГ-О-231', 'course_year': 3, 'program': 'Лингвистика'}, 'semester': 5, 'contacts': {'phone': '', 'email': 'anna@example.test'}}),
      '/api/v1/schedule' => j({
          'sync': {'status': 'ok', 'schedule_version': 1, 'age_seconds': 3}, 'server_time': serverTime,
          'lessons': [l('x1', '14:30', '15:50', 'Философия'), l('x2', '16:00', '17:20', 'Стилистика', b: 'Остоженка 38с1', r: '101')],
        }),
      '/api/v1/notifications' => j({'items': [], 'unread': 2}),
      '/api/v1/exams' => j({'items': []}),
      '/api/v1/grades/sessions' => j({'sessions': [
          {'semester': 4, 'title': 'Летняя сессия 2026', 'results': [{'subject': 'Лексикология', 'kind': 'Экзамен', 'mark': 5}]},
          {'semester': 3, 'title': 'Зимняя сессия 2026', 'results': [{'subject': 'Фонетика', 'kind': 'Экзамен', 'mark': 4}]},
        ]}),
      '/api/v1/homework' => j({'items': [{'id': 'note:1', 'subject': 'Философия', 'text': 'Реферат', 'due_at': '2026-11-20T23:59:00+03:00', 'author': 'Для себя', 'done': false}]}),
      '/api/v1/documents' => j({'items': []}),
      '/api/v1/settings/notifications' => j({'schedule_changes': true, 'new_grades': true, 'homework_updates': true, 'announcements': false}),
      _ => j({'error': {'code': 'NOT_FOUND', 'message': 'нет'}}, 404),
    };
  }
}

/// Биометрия для тестов: отвечает по очереди из answers (по умолчанию «подтверждено»).
class FakeBio extends Biometric {
  FakeBio(this.answers);
  final List<bool> answers;
  int asked = 0;
  @override
  Future<String?> kind() async => 'finger';
  @override
  Future<bool> confirm(String reason) async { asked++; return answers.isEmpty ? true : answers.removeAt(0); }
}

Future<(AppState, FakeServer)> boot(WidgetTester t) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final srv = FakeServer();
  final st = AppState(api: Api(client: MockClient(srv.handle), base: 'http://test'), prefs: await SharedPreferences.getInstance(), pollEvery: const Duration(hours: 1));
  await t.binding.setSurfaceSize(const Size(393, 852));
  await t.pumpWidget(MsluApp(state: st));
  await t.runAsync(st.start);
  await t.pump(const Duration(milliseconds: 400));
  return (st, srv);
}

Future<void> done(WidgetTester t, AppState st) async {
  await t.pump(const Duration(seconds: 3)); // тосты
  await t.pumpWidget(const SizedBox());
  st.dispose();
}

Future<void> signIn(WidgetTester t, AppState st, [String pass = 'mslu2026']) async {
  await t.enterText(find.byType(EditableText).at(0), 'anna.ivanova');
  await t.enterText(find.byType(EditableText).at(1), pass);
  await t.runAsync(() => st.signIn('anna.ivanova', pass));
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('без сохранённой сессии — экран входа; неверный пароль — ошибка', (t) async {
    final (st, _) = await boot(t);
    expect(find.text('Вход'), findsOneWidget);
    final err = await t.runAsync(() => st.signIn('anna', 'qwerty'));
    expect(err, 'Неверный логин или пароль. Проверьте раскладку и Caps Lock.');
    expect(await st.signIn('', ''), 'Введите логин и пароль.');
    await done(t, st);
  });

  testWidgets('после входа Главная: идёт пара, дальше сегодня, ДЗ, колокольчик', (t) async {
    final (st, _) = await boot(t);
    await signIn(t, st);
    expect(find.text('Привет, Анна'), findsOneWidget);
    expect(find.text('Идёт сейчас'), findsOneWidget);
    expect(find.text('Философия'), findsWidgets);
    expect(find.textContaining('Дальше сегодня', findRichText: true), findsOneWidget);
    expect(find.text('Стилистика'), findsOneWidget);
    // задания и экзамены — отдельными блоками
    expect(find.textContaining(RegExp(r'^Задания'), findRichText: true), findsOneWidget);
    expect(find.textContaining(RegExp(r'^Экзамены$'), findRichText: true), findsOneWidget);
    expect(find.text('Экзамены не назначены'), findsOneWidget);
    expect(find.text('Реферат'), findsOneWidget);
    expect(find.text('2'), findsWidgets); // непрочитанные
    await done(t, st);
  });

  testWidgets('карточка пары: свайп влево не закрывает, вправо за порог — закрывает', (t) async {
    final (st, _) = await boot(t);
    await signIn(t, st);
    await t.tap(find.text('Стилистика'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Маршрут до корпуса'), findsOneWidget);
    expect(find.text('Вход в корпус'), findsOneWidget);

    await t.dragFrom(const Offset(200, 400), const Offset(-250, 0));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Маршрут до корпуса'), findsOneWidget, reason: 'влево — не «назад»');

    final g = await t.startGesture(const Offset(40, 400));
    for (var i = 0; i < 20; i++) { await g.moveBy(const Offset(10, 0)); await t.pump(const Duration(milliseconds: 30)); } // медленно, 200 px > 35 %
    await g.up();
    await t.pump(); // первый кадр запускает анимацию,
    await t.pump(const Duration(milliseconds: 400)); // панель уезжает 340 мс…
    await t.pump(); // …и закрывается следующим кадром
    expect(find.text('Маршрут до корпуса'), findsNothing);
    expect(find.text('Привет, Анна'), findsOneWidget);
    await done(t, st);
  });

  testWidgets('короткий свайп вправо — пружиной назад', (t) async {
    final (st, _) = await boot(t);
    await signIn(t, st);
    await t.tap(find.text('Стилистика'));
    await t.pump(const Duration(milliseconds: 400));
    final g = await t.startGesture(const Offset(40, 400));
    for (var i = 0; i < 8; i++) { await g.moveBy(const Offset(10, 0)); await t.pump(const Duration(milliseconds: 60)); } // 80 px < 35 %
    await g.up();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Маршрут до корпуса'), findsOneWidget);
    await done(t, st);
  });

  testWidgets('меню: переход в «Пары» и «ДЗ»', (t) async {
    final (st, _) = await boot(t);
    await signIn(t, st);
    await t.tap(find.text('Пары'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Расписание'), findsOneWidget);
    expect(find.text('День'), findsOneWidget);
    await t.tap(find.text('ДЗ'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Домашние задания'), findsOneWidget);
    expect(find.text('Активных: 1'), findsOneWidget);
    await done(t, st);
  });

  testWidgets('карта корпусов: «Как найти» с фото, свайп вправо по ленте фото не закрывает карту', (t) async {
    final (st, _) = await boot(t);
    await signIn(t, st);
    await t.tap(find.text('Стилистика'));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Показать на карте'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Карта корпусов'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Вход в Остоженку 38с1'), 300, scrollable: find.byType(Scrollable).last);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Как найти', findRichText: true), findsOneWidget);
    expect(find.byType(Image), findsWidgets);
    final g = await t.startGesture(t.getCenter(find.text('Вход в Остоженку 38с1')));
    for (var i = 0; i < 20; i++) { await g.moveBy(const Offset(12, 0)); await t.pump(const Duration(milliseconds: 20)); }
    await g.up();
    await t.pump(); await t.pump(const Duration(milliseconds: 500)); await t.pump();
    expect(find.text('Карта корпусов'), findsOneWidget, reason: 'лента фото листается, панель остаётся');
    await done(t, st);
  });

  test('истёкший access-токен: одно продление на все ждущие запросы', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final srv = FakeServer();
    final api = Api(client: MockClient(srv.handle), base: 'http://test');
    await api.login('anna', 'mslu2026');
    srv.expireNext = true;
    await Future.wait([api.get('/api/v1/me'), api.get('/api/v1/exams'), api.get('/api/v1/homework')]);
    expect(srv.refreshCalls, 1);
  });

  testWidgets('раздел не пересоздаётся при открытии и закрытии панели (прокрутка на месте)', (t) async {
    final (st, _) = await boot(t);
    await signIn(t, st);
    final list = find.descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable)).first;
    final pos = t.state<ScrollableState>(list).position;
    expect(pos.maxScrollExtent, greaterThan(40));
    pos.jumpTo(40);
    await t.pump();
    const y = 40.0;
    final el = t.element(find.byType(HomeScreen));
    await t.tap(find.text('Стилистика'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Маршрут до корпуса'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Назад'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump();
    expect(find.text('Маршрут до корпуса'), findsNothing);
    expect(identical(t.element(find.byType(HomeScreen)), el), isTrue, reason: 'тот же элемент — раздел не пересоздан');
    expect(t.state<ScrollableState>(list).position.pixels, y);
    await done(t, st);
  });

  testWidgets('экономная графика: меню без размытия, переключатель в профиле', (t) async {
    final (st, _) = await boot(t);
    await signIn(t, st);
    expect(find.byType(BackdropFilter), findsOneWidget);
    Perf.choose('lite');
    await t.pump();
    expect(find.byType(BackdropFilter), findsNothing);
    Perf.choose('');
    await t.pump();
    expect(find.byType(BackdropFilter), findsOneWidget);
    await done(t, st);
  });

  testWidgets('вход по отпечатку: включается в профиле, при следующем запуске — экран разблокировки', (t) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final srv = FakeServer();
    final prefs = await SharedPreferences.getInstance();
    await t.binding.setSurfaceSize(const Size(393, 852));
    AppState make(FakeBio b) => AppState(api: Api(client: MockClient(srv.handle), base: 'http://test'), prefs: prefs, pollEvery: const Duration(hours: 1), bio: b);

    // первый запуск: вход паролем, затем включаем отпечаток (включение требует подтверждения)
    final st = make(FakeBio([false]));
    await t.pumpWidget(MsluApp(state: st));
    await t.runAsync(st.start);
    await t.pump(const Duration(milliseconds: 400));
    await signIn(t, st);
    await t.runAsync(() => st.setBio(true));
    expect(st.bioOn, isFalse, reason: 'не подтвердили — не включаем');
    await t.runAsync(() => st.setBio(true));
    expect(st.bioOn, isTrue);
    await t.pump(const Duration(seconds: 3));
    await t.pumpWidget(const SizedBox());
    st.dispose();

    // второй запуск: сессия сохранена — сначала отпечаток; первая попытка неудачная, вторая — вход
    final bio = FakeBio([false, true]);
    final st2 = make(bio);
    await t.pumpWidget(MsluApp(state: st2));
    await t.runAsync(st2.start);
    await t.pump(const Duration(milliseconds: 400));
    expect(st2.gate, Gate.locked);
    await t.runAsync(() async { await Future<void>.delayed(const Duration(milliseconds: 50)); });
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Приложение защищено'), findsOneWidget);
    expect(find.textContaining('Не получилось'), findsOneWidget);
    await t.runAsync(() => st2.unlock());
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Привет, Анна'), findsOneWidget);
    expect(bio.asked, 2);

    // выход — биометрия выключается, следующий вход паролем
    await t.runAsync(() => st2.signOut());
    expect(st2.bioOn, isFalse);
    await done(t, st2);
  });

  testWidgets('«Пары»: листание пальцем в обе стороны — день, неделя, месяц', (t) async {
    final (st, _) = await boot(t);
    await signIn(t, st);
    await t.tap(find.text('Пары'));
    await t.pump(const Duration(milliseconds: 400));
    String skip(String k, int dir) => weekdayIdx(k) == 6 ? addDays(k, dir) : k;
    Future<void> swipe(double dx) async {
      final g = await t.startGesture(const Offset(200, 700));
      for (var i = 0; i < 12; i++) { await g.moveBy(Offset(dx / 12, 0)); await t.pump(const Duration(milliseconds: 16)); }
      await g.up();
      await t.pump(const Duration(milliseconds: 300)); // старая лента уезжает…
      await t.pump(const Duration(milliseconds: 400)); // …новая въезжает
    }
    final today = todayKey(), next = skip(addDays(today, 1), 1);
    expect(find.text(dayLabel(today)), findsOneWidget);
    await swipe(-200); // влево — следующий день
    expect(find.text(dayLabel(next)), findsOneWidget);
    await swipe(200); // вправо — обратно
    expect(find.text(dayLabel(today)), findsOneWidget);
    await swipe(-40); // коротко — пружиной на место
    expect(find.text(dayLabel(today)), findsOneWidget);

    await t.tap(find.text('Месяц'));
    await t.pump(const Duration(milliseconds: 400));
    final m = monthIdx(today);
    expect(find.textContaining(monthsN[m]), findsOneWidget);
    await swipe(-200);
    expect(find.textContaining(monthsN[(m + 1) % 12]), findsOneWidget);
    await swipe(200);
    expect(find.textContaining(monthsN[m]), findsOneWidget);
    await done(t, st);
  });

  testWidgets('«Оценки»: прошлые сессии листаются пальцем, как дни', (t) async {
    final (st, _) = await boot(t);
    await signIn(t, st);
    await t.tap(find.text('Оценки').last);
    await t.pump(const Duration(milliseconds: 400));
    Future<void> swipe(double dx) async {
      final g = await t.startGesture(const Offset(200, 600));
      for (var i = 0; i < 12; i++) { await g.moveBy(Offset(dx / 12, 0)); await t.pump(const Duration(milliseconds: 16)); }
      await g.up();
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 600));
    }
    expect(find.text('Лексикология'), findsOneWidget);
    await swipe(-200); // влево — следующая вкладка (3 семестр)
    expect(find.text('Фонетика'), findsOneWidget);
    expect(find.text('Лексикология'), findsNothing);
    await swipe(-200); // дальше некуда — остаёмся
    expect(find.text('Фонетика'), findsOneWidget);
    await swipe(200); // вправо — обратно
    expect(find.text('Лексикология'), findsOneWidget);
    await done(t, st);
  });
}
