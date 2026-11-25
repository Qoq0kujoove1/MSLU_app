// Проверки приложения на поддельном сервере (ответы — в формате API стенда).
import 'dart:convert';
import 'dart:typed_data';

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
import 'package:mslu_app/screens/profile.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// «Сейчас» на сервере — четверг 19 ноября 2026, 14:50: идёт пара 14:30–15:50.
const serverTime = '2026-11-19T14:50:00+03:00';

class FakeServer {
  int refreshCalls = 0;
  bool expireNext = false;
  final calls = <String>[];
  List<int>? photo;
  Map<String, dynamic> study = {'level': 'bachelor', 'form': 'full_time', 'semesters_total': 8, 'status': 'studying', 'leave_until': null};
  bool finalSemester = false;
  /// Проверка вёрстки: все названия, ФИО и тексты в 3–4 раза длиннее обычных.
  bool long = false;
  static const _longKeys = {'subject', 'title', 'text', 'body', 'teacher', 'display_name', 'program', 'building', 'kind', 'room', 'author', 'code'};
  Object? _lengthen(Object? o) => switch (o) {
        Map m => {for (final e in m.entries) e.key: _longKeys.contains(e.key) && e.value is String && (e.value as String).isNotEmpty
            ? '${e.value} ${e.value} — очень длинное название для проверки вёрстки ${e.value}' : _lengthen(e.value)},
        List l => [for (final x in l) _lengthen(x)],
        _ => o,
      };
  final settings = <String, bool>{'schedule_changes': true, 'new_grades': true, 'homework_updates': true, 'announcements': false};

  Map<String, dynamic> l(String id, String s, String e, String subj, {String b = 'Остоженка 36', String r = '403'}) => {
        'id': id, 'starts_at': '2026-11-19T$s:00+03:00', 'ends_at': '2026-11-19T$e:00+03:00', 'subject': subj, 'kind': 'seminar',
        'teacher': 'Ирина Павлова', 'building': b, 'room': r, 'floor': null, 'online_url': null, 'subgroup': null, 'status': 'scheduled', 'change': null,
      };

  Future<http.Response> handle(http.Request q) async {
    final p = q.url.path;
    calls.add(p);
    http.Response j(Object o, [int s = 200]) => http.Response.bytes(utf8.encode(jsonEncode(long ? _lengthen(o) : o)), s, headers: {'content-type': 'application/json'});
    if (p == '/api/v1/auth/login') {
      final b = jsonDecode(q.body);
      if (b['password'] != 'mslu2026') return j({'error': {'code': 'INVALID_CREDENTIALS', 'message': 'Неверный логин или пароль. Проверьте раскладку и Caps Lock.'}}, 401);
      return j({'access_token': 'a1', 'refresh_token': 'r1', 'expires_in': 28800});
    }
    if (p == '/api/v1/me/avatar') {
      if (q.method == 'PUT') { photo = q.bodyBytes; return j({'bytes': photo!.length}); }
      if (q.method == 'DELETE') { photo = null; return j({'deleted': true}); }
      return photo == null ? j({'error': {'code': 'NO_AVATAR', 'message': 'нет'}}, 404) : http.Response.bytes(photo!, 200, headers: {'content-type': 'image/jpeg'});
    }
    if (p == '/api/v1/auth/refresh') { refreshCalls++; return j({'access_token': 'a2', 'refresh_token': 'r2'}); }
    if (expireNext && q.headers['authorization'] == 'Bearer a1') {
      return j({'error': {'code': 'TOKEN_EXPIRED', 'message': 'Токен истёк'}}, 401);
    }
    return switch (p) {
      '/api/v1/me' => j({'display_name': 'Анна Иванова', 'email': 'anna@example.test', 'group': {'code': 'ЛГ-О-231', 'course_year': 3, 'program': 'Лингвистика'}, 'semester': 5, 'contacts': {'phone': '', 'email': 'anna@example.test'}, 'study': study}),
      '/api/v1/schedule' => j({
          'sync': {'status': 'ok', 'schedule_version': 1, 'age_seconds': 3}, 'server_time': serverTime,
          'lessons': [l('x1', '14:30', '15:50', 'Философия'), l('x2', '16:00', '17:20', 'Стилистика', b: 'Остоженка 38с1', r: '101')],
        }),
      '/api/v1/notifications' => j({'items': [], 'unread': 2}),
      '/api/v1/exams' => j({'items': []}),
      '/api/v1/grades/sessions' => j({'sessions': [
          {'semester': 4, 'title': 'Летняя сессия 2026', 'results': [{'subject': 'Лексикология', 'kind': 'Экзамен', 'mark': 5, 'date': '2026-06-20'}]},
          {'semester': 3, 'title': 'Зимняя сессия 2026', 'results': [{'subject': 'Фонетика', 'kind': 'Экзамен', 'mark': 4, 'date': '2026-01-20'}]},
        ]}),
      '/api/v1/homework' => j({'items': [{'id': 'note:1', 'subject': 'Философия', 'text': 'Реферат', 'due_at': '2026-11-20T23:59:00+03:00', 'author': 'Для себя', 'done': false}]}),
      '/api/v1/documents' => j({'items': []}),
      '/api/v1/grades/plan' => j({'current_semester': 5, 'sessions': [
          {'semester': 5, 'title': 'Зимняя сессия', 'final': finalSemester, 'session_starts_on': '2027-01-09', 'session_ends_on': '2027-01-31', 'items': [
            {'subject': 'Философия', 'control': 'exam', 'starts_at': '2027-01-12T10:00:00+03:00', 'building': 'Остоженка 36', 'room': '110'},
            {'subject': 'Стилистика', 'control': 'coursework', 'starts_at': null},
            if (finalSemester) {'subject': 'Выпускная квалификационная работа', 'control': 'thesis', 'starts_at': null},
          ]},
          if (!finalSemester) {'semester': 6, 'title': 'Летняя сессия', 'session_starts_on': null, 'session_ends_on': null, 'items': [
            {'subject': 'Теория перевода', 'control': 'graded_credit', 'starts_at': null},
          ]},
        ]}),
      '/api/v1/settings/notifications' => j(settings..addAll(q.method == 'POST' ? (jsonDecode(q.body) as Map).cast<String, bool>() : const {})),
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
    await swipe(-320); // влево — следующий день
    expect(find.text(dayLabel(next)), findsOneWidget);
    await swipe(320); // вправо — обратно
    expect(find.text(dayLabel(today)), findsOneWidget);
    await swipe(-40); // коротко — пружиной на место
    expect(find.text(dayLabel(today)), findsOneWidget);

    await t.tap(find.text('Месяц'));
    await t.pump(const Duration(milliseconds: 400));
    final m = monthIdx(today);
    expect(find.textContaining(monthsN[m]), findsOneWidget);
    await swipe(-320);
    expect(find.textContaining(monthsN[(m + 1) % 12]), findsOneWidget);
    await swipe(320);
    expect(find.textContaining(monthsN[m]), findsOneWidget);
    await done(t, st);
  });

  testWidgets('«Оценки»: текущая сессия, ниже календарь экзаменов — месяцы, семестры, выбор дня, прошлые с оценками', (t) async {
    final (st, _) = await boot(t);
    await signIn(t, st);
    await t.tap(find.text('Оценки').last);
    await t.pump(const Duration(milliseconds: 400));
    // только текущая сессия
    expect(find.text('Зимняя сессия'), findsOneWidget);
    expect(find.text('Летняя сессия'), findsNothing);
    expect(find.text('Расписание экзаменов', findRichText: true), findsOneWidget);
    // календарь открыт на месяце ближайшего экзамена
    expect(find.text('Январь 2027'), findsOneWidget);
    expect(find.text('5 семестр · зимняя сессия'), findsOneWidget);
    expect(find.text('Философия'), findsNWidgets(2), reason: 'в текущей сессии и в календаре');
    expect(find.text('Дата появится позже'), findsOneWidget, reason: 'без даты — в месяце своей сессии');
    // выбрали день — под календарём только он
    Finder sem(bool Function(String) ok) => find.byWidgetPredicate((w) => w is Semantics && ok(w.properties.label ?? ''));
    final cell = sem((l) => l.startsWith('12 января'));
    await t.ensureVisible(cell);
    await t.pump(const Duration(milliseconds: 200));
    await t.tap(cell);
    await t.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 5; i++) { await t.pump(const Duration(milliseconds: 100)); } // старый список доиграл исчезновение
    expect(find.text(dayLabel('2027-01-12')), findsOneWidget);
    expect(find.text('Дата появится позже'), findsNothing);
    // стрелкой — следующий месяц с экзаменами (пустые пропускаются): летняя сессия 6 семестра
    Future<void> settle() async { await t.pump(const Duration(milliseconds: 300)); for (var i = 0; i < 8; i++) { await t.pump(const Duration(milliseconds: 100)); } }
    await t.tap(sem((l) => l == 'Следующий месяц с экзаменами'));
    await settle();
    expect(find.text('Июнь 2027'), findsOneWidget);
    expect(find.text('6 семестр · летняя сессия'), findsOneWidget);
    // назад — сразу январь 2027, без пустых месяцев между ними
    await t.tap(sem((l) => l == 'Предыдущий месяц с экзаменами'));
    await settle();
    expect(find.text('Январь 2027'), findsOneWidget);
    // выпадающий список: только месяцы с экзаменами, каждый один раз
    await t.tap(sem((l) => l == 'Выбрать месяц'));
    await settle();
    for (final k in ['Январь 2026', 'Июнь 2026', 'Июнь 2027']) { expect(find.text(k), findsOneWidget); }
    expect(find.text('Февраль 2027'), findsNothing);
    await t.tap(find.text('Июнь 2026'));
    await settle();
    expect(find.text('Июнь 2026'), findsOneWidget, reason: 'список закрылся, месяц выбран');
    expect(find.text('4 семестр · летняя сессия'), findsOneWidget);
    expect(find.text('Лексикология'), findsOneWidget);
    expect(sem((l) => l == 'Оценка: 5'), findsOneWidget);
    await done(t, st);
  });

  testWidgets('аватар: стикер выбирается и виден на аватарке; фото — кнопками галереи и камеры', (t) async {
    final (st, _) = await boot(t);
    await signIn(t, st);
    await t.tap(find.text('Профиль'));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byType(Avatar).first);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Из галереи'), findsOneWidget);
    expect(find.text('Снять фото'), findsOneWidget);
    expect(find.text('Убрать фото'), findsNothing, reason: 'фото не загружено');
    await t.tap(find.text('🇫🇷'));
    await t.pump(const Duration(milliseconds: 300));
    expect(st.pref('sticker'), '🇫🇷');
    expect(find.text('🇫🇷'), findsNWidgets(2), reason: 'в сетке и на аватарке');
    await t.tap(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Без флага'));
    await t.pump(const Duration(milliseconds: 300));
    expect(st.pref('sticker'), '');
    await done(t, st);
  });

  testWidgets('фото профиля: загрузка на сервер и удаление', (t) async {
    final (st, srv) = await boot(t);
    await signIn(t, st);
    expect(st.avatar, isNull);
    final jpeg = Uint8List.fromList(List.generate(300, (i) => i % 256));
    expect(await t.runAsync(() => st.setAvatar(jpeg)), isNull);
    expect(srv.photo, jpeg, reason: 'байты ушли на сервер как есть');
    expect(st.avatar, jpeg);
    expect(await t.runAsync(() => st.dropAvatar()), isNull);
    expect(st.avatar, isNull);
    await done(t, st);
  });

  testWidgets('профиль: уведомления — отдельный экран, переключатель работает, свайп вправо закрывает', (t) async {
    final (st, _) = await boot(t);
    await signIn(t, st);
    await t.tap(find.text('Профиль'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Замены и отмены'), findsNothing, reason: 'в профиле — только строка-ссылка');
    expect(find.text('3 из 4'), findsOneWidget);
    await t.tap(find.text('Уведомления').last);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Что присылать'), findsOneWidget);
    await t.tap(find.text('Объявления'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump(const Duration(milliseconds: 300));
    expect(st.settings['announcements'], isTrue);
    final g = await t.startGesture(const Offset(40, 400));
    for (var i = 0; i < 20; i++) { await g.moveBy(const Offset(10, 0)); await t.pump(const Duration(milliseconds: 30)); }
    await g.up();
    await t.pump(); await t.pump(const Duration(milliseconds: 400)); await t.pump();
    expect(find.text('Что присылать'), findsNothing);
    expect(find.text('все включены'), findsOneWidget);
    await done(t, st);
  });

  testWidgets('срок обучения: очно-заочная (9 семестров), последний семестр — итоговая сессия, академический отпуск', (t) async {
    final (st, srv) = await boot(t);
    srv.study = {'level': 'bachelor', 'form': 'part_time', 'semesters_total': 9, 'status': 'studying', 'leave_until': null};
    await signIn(t, st);
    await t.tap(find.text('Профиль'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Бакалавриат · очно-заочная форма'), findsOneWidget);
    expect(find.textContaining('3 курс из 5'), findsOneWidget);
    await t.tap(find.text('Оценки').last);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('5 семестр из 9'), findsOneWidget);
    expect(find.textContaining('итоговая'), findsNothing);
    await done(t, st);

    // магистратура: текущий семестр — последний; академический отпуск
    final (st2, srv2) = await boot(t);
    srv2.study = {'level': 'master', 'form': 'full_time', 'semesters_total': 5, 'status': 'academic_leave', 'leave_until': '2027-02-01'};
    srv2.finalSemester = true;
    await signIn(t, st2);
    await t.tap(find.text('Оценки').last);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('5 семестр из 5'), findsOneWidget);
    expect(find.text('Зимняя сессия · итоговая'), findsOneWidget);
    expect(find.textContaining('следующей сессии не будет'), findsOneWidget);
    expect(find.text('Защита ВКР'), findsNWidgets(2), reason: 'в текущей сессии и в календаре экзаменов (дата позже)');
    expect(find.textContaining('Академический отпуск до'), findsOneWidget);
    expect(find.text('Летняя сессия'), findsNothing);
    await done(t, st2);
  });

  testWidgets('«Пары»: начали листать вбок — список вверх-вниз не прокручивается', (t) async {
    final (st, _) = await boot(t);
    await signIn(t, st);
    await t.tap(find.text('Пары'));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Неделя'));
    await t.pump(const Duration(milliseconds: 600));
    final list = find.byType(Scrollable).first;
    final pos = t.state<ScrollableState>(list).position;
    expect(pos.maxScrollExtent, greaterThan(30), reason: 'прокрутить есть куда');
    final y0 = pos.pixels;
    final g = await t.startGesture(const Offset(300, 600));
    for (var i = 0; i < 6; i++) { await g.moveBy(const Offset(-15, 0)); await t.pump(const Duration(milliseconds: 16)); } // вбок
    for (var i = 0; i < 10; i++) { await g.moveBy(const Offset(0, -30)); await t.pump(const Duration(milliseconds: 16)); } // потом вверх
    expect(pos.pixels, y0, reason: 'жест уже горизонтальный — прокрутки нет');
    await g.up();
    await t.pump(const Duration(milliseconds: 800));
    await done(t, st);
  });

  testWidgets('вёрстка: длинные названия на узком экране нигде не вылезают за рамки', (t) async {
    // любой «вылезший» текст или блок Flutter сообщает как ошибку — тест падает на первом таком экране
    final (st, srv) = await boot(t);
    srv.long = true;
    srv.finalSemester = true;
    srv.study = {'level': 'specialist', 'form': 'part_time', 'semesters_total': 5, 'status': 'academic_leave', 'leave_until': '2027-02-01'};
    await t.binding.setSurfaceSize(const Size(320, 640));
    await signIn(t, st);
    Future<void> settle() async { for (var i = 0; i < 6; i++) { await t.pump(const Duration(milliseconds: 150)); } }
    Future<void> scrollAll() async {
      for (var i = 0; i < 8; i++) {
        final s = find.byType(Scrollable);
        if (s.evaluate().isEmpty) return;
        await t.drag(s.first, const Offset(0, -400), warnIfMissed: false);
        await settle();
      }
    }
    Finder sem(bool Function(String) ok) => find.byWidgetPredicate((w) => w is Semantics && ok(w.properties.label ?? ''));
    Future<void> tab(String name) async { await t.tap(find.text(name).last); await settle(); }

    await scrollAll(); // Главная
    await tab('Пары');
    for (final m in ['День', 'Неделя', 'Месяц']) { await t.tap(find.text(m)); await settle(); await scrollAll(); await t.drag(find.byType(Scrollable).first, const Offset(0, 3000), warnIfMissed: false); await settle(); }
    await tab('Оценки');
    await scrollAll();
    // все месяцы календаря экзаменов и выпадающий список
    for (var i = 0; i < 12; i++) {
      final back = sem((l) => l == 'Предыдущий месяц с экзаменами');
      if (back.evaluate().isEmpty) break;
      await t.ensureVisible(back); await t.tap(back, warnIfMissed: false); await settle();
    }
    for (var i = 0; i < 12; i++) {
      final next = sem((l) => l == 'Следующий месяц с экзаменами');
      if (next.evaluate().isEmpty) break;
      await t.ensureVisible(next); await t.tap(next, warnIfMissed: false); await settle();
    }
    final pick = sem((l) => l == 'Выбрать месяц');
    await t.ensureVisible(pick); await t.tap(pick); await settle();
    await tab('ДЗ'); await scrollAll();
    await tab('Профиль'); await scrollAll();
    await t.drag(find.byType(Scrollable).first, const Offset(0, 3000), warnIfMissed: false); await settle();
    await t.tap(find.byType(Avatar).first); await settle(); await scrollAll();
    // панели: каждую открыть, прокрутить до конца и закрыть кнопкой «Назад»
    Future<void> back() async { final b = sem((l) => l == 'Назад'); if (b.evaluate().isNotEmpty) { await t.tap(b.last, warnIfMissed: false); await settle(); } }
    await back();
    var opened = 0;
    for (final (row, marker) in [('Карта корпусов', 'Обозначения'), ('Справка об обучении', 'Отправить заявку'), ('Настройки уведомлений', 'Что присылать'), ('Сменить пароль', 'Новый пароль')]) {
      await t.drag(find.byType(Scrollable).first, const Offset(0, 3000), warnIfMissed: false); await settle();
      final f = sem((l) => l == row);
      for (var i = 0; i < 6 && f.evaluate().isEmpty; i++) { await t.drag(find.byType(Scrollable).first, const Offset(0, -300), warnIfMissed: false); await settle(); }
      await t.tap(f.first, warnIfMissed: false); await settle();
      if (find.text(marker).evaluate().isNotEmpty) opened++;
      await scrollAll(); await back();
    }
    expect(opened, 4, reason: 'все четыре панели профиля действительно открывались');
    // уведомления (шторка) и карточка пары с главной
    await tab('Главная');
    await t.tap(sem((l) => l.startsWith('Уведомления')).first, warnIfMissed: false); await settle(); await scrollAll();
    await t.tap(sem((l) => l == 'Закрыть уведомления').first, warnIfMissed: false); await settle();
    await tab('Пары');
    await t.tap(find.text('День')); await settle();
    final lesson = find.textContaining('Стилистика');
    await t.ensureVisible(lesson.first); await settle();
    expect(lesson, findsWidgets);
    await t.tap(lesson.first, warnIfMissed: false); await settle();
    expect(find.text('Пара'), findsWidgets, reason: 'карточка пары открылась');
    await scrollAll(); await back();
    // новое ДЗ
    await tab('ДЗ');
    await t.tap(sem((l) => l == 'Добавить задание').first, warnIfMissed: false); await settle();
    expect(find.text('Новое ДЗ'), findsWidgets, reason: 'форма нового ДЗ открылась');
    await scrollAll(); await back();
    expect(t.takeException(), isNull);
    await done(t, st);
  });
}
