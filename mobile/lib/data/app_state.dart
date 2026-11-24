// Состояние приложения: вход, данные, опрос сервера, настройки устройства.
// Один ChangeNotifier на всё приложение — команде проще, чем набор провайдеров (MVP).
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/perf.dart';
import '../core/time.dart';
import 'api.dart';
import 'biometric.dart';
import 'models.dart';

/// Какой экран показан поверх приложения (docs/app-spec.md, раздел 15).
enum Gate { splash, login, locked, loading, app, offline, server, session, disabled }

class AppState extends ChangeNotifier {
  AppState({Api? api, SharedPreferences? prefs, this.pollEvery = const Duration(seconds: 30), this.bio = const Biometric()})
      : api = api ?? Api(),
        _prefs = prefs;

  final Api api;
  final Biometric bio;
  /// Чем можно входить на этом устройстве ('face' / 'finger'), null — биометрии нет.
  String? bioKind;
  bool get bioOn => bioKind != null && pref('bio') == '1';
  AppLifecycleListener? _life;
  DateTime? _hiddenAt;
  final Duration pollEvery;
  SharedPreferences? _prefs;
  Timer? _timer;
  bool _busy = false;
  int _tick = 0;

  Gate gate = Gate.splash;
  Me? me;
  List<Lesson> lessons = [];
  Map<String, List<Lesson>> byDay = {};
  SyncInfo? sync;
  bool pending = false;
  int? _version;
  String _range = '';
  List<Exam> exams = [];
  List<Session> sessions = [];
  /// Будущие сессии по учебному плану: текущий и следующий семестр.
  List<PlanSession> plan = [];
  List<Homework> homework = [];
  List<DocRequest> docs = [];
  Map<String, bool> settings = {};
  int _settingsGen = 0;
  List<Note> notes = [];
  /// Веб-версия: номер этой сборки (build_flutter.ps1 передаёт его и в version.json). Сервер отдаёт другой —
  /// вышла новая версия: показываем «Обновить». На телефоне обновления ставит магазин.
  static const buildId = String.fromEnvironment('MSLU_BUILD');
  bool updateReady = false;
  Future<void> checkUpdate() async {
    if (!kIsWeb || buildId.isEmpty || updateReady) return;
    try {
      final r = await http.get(Uri.base.resolve('version.json?t=${DateTime.now().millisecondsSinceEpoch}'));
      final b = '${(jsonDecode(r.body) as Map)['build_number']}';
      if (r.statusCode == 200 && b.isNotEmpty && b != buildId) { updateReady = true; notifyListeners(); }
    } catch (_) {} // нет сети — проверим в следующий раз
  }
  /// Своё фото профиля (JPEG с сервера); null — буква на цвете.
  Uint8List? avatar;
  int unread = 0;
  String? _lastNote;
  bool _firstNotes = true;
  DateTime? lastOk;
  bool netDown = false;
  /// Пары, изменившиеся в последнем обновлении: на главной вспыхивают один раз.
  final Set<String> flash = {};

  /// Новое уведомление, пока приложение открыто (баннер сверху).
  final ValueNotifier<Note?> push = ValueNotifier(null);
  /// Сообщение для тоста.
  final ValueNotifier<String?> toast = ValueNotifier(null);
  void say(String t) { toast.value = null; toast.value = t; }

  // ===== настройки устройства =====
  String pref(String k, [String d = '']) => _prefs?.getString('mslu-$k') ?? d;
  Future<void> setPref(String k, String v) async {
    await _prefs?.setString('mslu-$k', v);
    if (k == 'fx') Perf.choose(v);
    notifyListeners();
  }
  String get theme => pref('theme', 'system');
  String get icon => pref('icon', 'classic');

  // ===== запуск и вход =====
  Future<void> start() async {
    _prefs ??= await SharedPreferences.getInstance();
    await Perf.init(pref('fx'));
    bioKind = await bio.kind();
    _life ??= AppLifecycleListener(onHide: () => _hiddenAt = DateTime.now(), onShow: () { _lockIfAway(); checkUpdate(); });
    var had = false;
    try { had = await api.restore(); } catch (_) {} // хранилище недоступно — просто экран входа, а не вечная заставка
    if (!had) { gate = Gate.login; notifyListeners(); return; }
    if (bioOn) { gate = Gate.locked; notifyListeners(); return; } // сессия есть, но сначала отпечаток / Face ID
    gate = Gate.loading;
    notifyListeners();
    await refresh();
    _timer = Timer.periodic(pollEvery, (_) => refresh());
  }

  // ===== биометрия =====
  /// Свернули больше чем на 5 минут — при возвращении снова спросить биометрию.
  static const lockAfter = Duration(minutes: 5);
  void _lockIfAway() {
    final away = _hiddenAt == null ? Duration.zero : DateTime.now().difference(_hiddenAt!);
    if (gate == Gate.app && bioOn && away >= lockAfter) { _timer?.cancel(); gate = Gate.locked; notifyListeners(); }
  }

  /// Разблокировать по биометрии; false — не подтвердили (окно можно вызвать снова).
  Future<bool> unlock() async {
    if (!await bio.confirm('Вход в MSLU App')) return false;
    gate = me != null ? Gate.app : Gate.loading; // вернулись из фона — данные уже в памяти
    notifyListeners();
    await refresh();
    _timer?.cancel();
    _timer = Timer.periodic(pollEvery, (_) => refresh());
    return true;
  }

  /// Включить вход по биометрии — только подтвердив её сейчас (чтобы не запереть себя).
  Future<void> setBio(bool on) async {
    if (on && !await bio.confirm('Включить вход ${bioName(bioKind)}')) return;
    if (!on) bio.forget();
    await setPref('bio', on ? '1' : '');
    say(on ? 'Теперь вход ${bioName(bioKind)}' : 'Вход ${bioName(bioKind)} выключен');
  }

  Future<String?> signIn(String login, String password) async {
    if (login.trim().isEmpty || password.isEmpty) return 'Введите логин и пароль.';
    try {
      await api.login(login.trim(), password);
    } on ApiError catch (e) {
      if (e.network) return 'Нет сети. Для входа нужен интернет.';
      if (e.code == 'ACCOUNT_DISABLED') return 'Аккаунт отключён. Обратитесь в деканат.';
      return e.message; // тексты ошибок входа сервер даёт готовые
    } catch (e) {
      // что угодно ещё (хранилище, сбой браузера) — сказать об этом, а не висеть на «Входим…»
      debugPrint('signIn: $e');
      return 'Не получилось войти на этом устройстве. Попробуйте ещё раз.';
    }
    _reset();
    gate = Gate.loading;
    notifyListeners();
    await refresh();
    _timer?.cancel();
    _timer = Timer.periodic(pollEvery, (_) => refresh());
    if (me != null) say('С возвращением, ${me!.firstName}');
    return null;
  }

  Future<void> signOut({Gate to = Gate.login}) async {
    _timer?.cancel();
    await _prefs?.remove('mslu-bio'); // вышли — следующий вход паролем, биометрию включают заново
    bio.forget();
    await api.logout();
    _reset();
    gate = to;
    notifyListeners();
  }

  void _reset() {
    me = null; avatar = null; lessons = []; byDay = {}; sync = null; _version = null; _range = ''; exams = []; sessions = []; plan = [];
    homework = []; docs = []; settings = {}; notes = []; unread = 0; _lastNote = null; _firstNotes = true; lastOk = null; netDown = false;
  }

  /// Экран «Сервер не отвечает» → «Открыть сохранённое» / «Повторить».
  void openSaved() { gate = Gate.app; notifyListeners(); }

  // ===== опрос сервера =====
  /// Окно расписания: с понедельника недели начала открытого месяца до +6 недель (и конца месяца + 8 дней).
  String? viewDay;
  (String, String) wantRange() {
    final tk = todayKey(), d = viewDay ?? tk, a = d.compareTo(tk) < 0 ? d : tk;
    final from = mondayOf(firstOfMonth(a));
    var to = addDays(tk, 42);
    final need = addDays(lastOfMonth(d), 8);
    if (need.compareTo(to) > 0) to = need;
    return (from, to);
  }

  Future<void> refresh() async {
    if (_busy || !api.signedIn) return;
    _busy = true;
    var changed = false;
    try {
      if (me == null) {
        me = Me(await api.get('/api/v1/me'));
        try { avatar = await api.avatar(); } catch (_) {} // нет фото или сбой — останется буква
        changed = true;
      }
      final (from, to) = wantRange();
      final range = '$from|$to';
      var url = '/api/v1/schedule?from=$from&to=$to';
      if (_version != null && _range == range) url += '&since_version=$_version';
      final r = await api.get(url);
      if (r['server_time'] != null) Clock.syncWith(DateTime.parse(r['server_time']));
      final s = SyncInfo((r['sync'] as Map).cast<String, dynamic>());
      if (sync?.status != s.status) changed = true;
      sync = s;
      if (r['pending'] == true) {
        pending = true;
      } else if (r['not_modified'] != true) {
        _setLessons([for (final l in r['lessons'] as List) Lesson((l as Map).cast<String, dynamic>())]);
        _version = s.version; _range = range; pending = false; changed = true;
      }
      final n = await api.get('/api/v1/notifications${_lastNote != null ? '?after=${Uri.encodeComponent(_lastNote!)}' : ''}');
      final items = [for (final x in n['items'] as List) Note((x as Map).cast<String, dynamic>())];
      if (items.isNotEmpty) {
        notes = [...items, ...notes].take(40).toList();
        _lastNote = items.first.j['created_at'];
        if (!_firstNotes) push.value = items.first;
        changed = true;
        _tick = 0; // новое уведомление: заодно перечитать ДЗ, справки и экзамены
      }
      _firstNotes = false;
      if (n['unread'] != unread) { unread = n['unread'] ?? 0; changed = true; }
      if (_tick++ % 5 == 0) changed = await _loadSlow() || changed;
      netDown = false;
      lastOk = Clock.now();
      if (gate != Gate.app && gate != Gate.locked) { gate = Gate.app; changed = true; } // запрос, начатый до блокировки, её не снимает
    } on ApiError catch (e) {
      changed = true;
      if (e.ended) {
        _timer?.cancel();
        _reset();
        gate = e.code == 'ACCOUNT_DISABLED' ? Gate.disabled : Gate.session;
      } else if (e.code == 'ACCOUNT_DISABLED') {
        gate = Gate.disabled;
      } else {
        netDown = true;
        if (lastOk == null && (gate == Gate.loading || gate == Gate.app)) gate = e.network ? Gate.offline : Gate.server;
      }
    } finally {
      _busy = false;
    }
    if (changed) notifyListeners();
  }

  Future<bool> _loadSlow() async {
    unawaited(checkUpdate());
    final gen = _settingsGen;
    final res = await Future.wait(['/api/v1/exams', '/api/v1/grades/sessions', '/api/v1/homework', '/api/v1/documents', '/api/v1/settings/notifications'].map(api.get));
    exams = [for (final x in res[0]['items'] as List) Exam((x as Map).cast<String, dynamic>())];
    sessions = [for (final x in res[1]['sessions'] as List) Session((x as Map).cast<String, dynamic>())];
    homework = [for (final x in res[2]['items'] as List) Homework((x as Map).cast<String, dynamic>())];
    docs = [for (final x in res[3]['items'] as List) DocRequest((x as Map).cast<String, dynamic>())];
    if (gen == _settingsGen) settings = res[4].map((k, v) => MapEntry(k, v == true)); // пока переключали — ответ устарел
    try {
      final p = await api.get('/api/v1/grades/plan');
      plan = [for (final x in p['sessions'] as List) PlanSession((x as Map).cast<String, dynamic>())];
    } on ApiError catch (e) {
      if (e.status != 404) rethrow; // сервер без учебного плана — раздел покажет ближайшие экзамены
    }
    return true;
  }

  void _setLessons(List<Lesson> list) {
    final old = {for (final l in lessons) l.id: l.signature};
    if (_version != null) {
      for (final l in list) {
        if (old.containsKey(l.id) && old[l.id] != l.signature) flash.add(l.id);
      }
      if (flash.isNotEmpty) Timer(const Duration(milliseconds: 1800), flash.clear);
    }
    lessons = list..sort((a, b) => a.start.compareTo(b.start));
    byDay = {};
    for (final l in lessons) { (byDay[l.date] ??= []).add(l); }
  }

  // ===== что «сейчас» =====
  List<Lesson> on(String day) => byDay[day] ?? const [];
  List<Lesson> get today => on(todayKey());
  (Lesson?, Lesson?) curNext() {
    final now = Clock.now(), act = today.where((l) => !l.off);
    Lesson? cur, nx;
    for (final l in act) {
      if (l.isNow(now)) cur ??= l;
      if (l.start.isAfter(now)) nx ??= l;
    }
    return (cur, nx);
  }

  Lesson? lesson(String id) { for (final l in lessons) { if (l.id == id) return l; } return null; }
  Lesson? nextAfterToday() { final now = Clock.now(); for (final l in lessons) { if (!l.off && l.start.isAfter(now)) return l; } return null; }

  /// Завтра для быстрого действия: воскресенье пропускаем.
  String tomorrow() { var k = addDays(todayKey(), 1); if (weekdayIdx(k) == 6) k = addDays(k, 1); return k; }

  // ===== действия =====
  Future<void> markRead() async {
    if (unread == 0) return;
    unread = 0;
    for (final n in notes) { n.read = true; }
    notifyListeners();
    try { await api.post('/api/v1/notifications/read'); } catch (_) {}
  }

  Future<void> toggleHomework(Homework h) async {
    h.done = !h.done;
    notifyListeners();
    try {
      await api.post('/api/v1/homework/done', {'id': h.id, 'done': h.done});
    } on ApiError catch (e) {
      h.done = !h.done;
      notifyListeners();
      say(e.network ? 'Нет сети: отметка не сохранилась' : e.message);
    }
  }

  Future<String?> addHomework(String subject, String text, int days) async {
    try {
      await api.post('/api/v1/homework', {'subject': subject, 'text': text, 'days': days});
      await _loadSlow();
      notifyListeners();
      return null;
    } on ApiError catch (e) {
      return e.network ? 'Нет сети. Попробуйте позже.' : e.message;
    }
  }

  /// Переключатель меняется сразу и не «отскакивает» от фонового обновления.
  Future<void> setSetting(String key, bool v) async {
    final gen = ++_settingsGen;
    settings = {...settings, key: v};
    notifyListeners();
    try {
      final r = await api.post('/api/v1/settings/notifications', {key: v});
      if (gen == _settingsGen) settings = r.map((k, v) => MapEntry(k, v == true));
    } on ApiError catch (e) {
      if (gen == _settingsGen) settings = {...settings, key: !v};
      say(e.network ? 'Нет сети: настройка не сохранилась' : e.message);
    }
    notifyListeners();
  }

  Future<String?> saveContacts(String phone, String email) async {
    try {
      await api.post('/api/v1/me/contacts', {'phone': phone, 'email': email});
      me = Me(await api.get('/api/v1/me'));
      notifyListeners();
      return null;
    } on ApiError catch (e) {
      return e.network ? 'Нет сети. Попробуйте позже.' : e.message;
    }
  }

  Future<String?> orderDocument(String type, String destination, int copies) async {
    try {
      await api.post('/api/v1/documents', {'type': type, 'destination': destination, 'copies': copies});
      await _loadSlow();
      notifyListeners();
      return null;
    } on ApiError catch (e) {
      return e.network ? 'Нет сети. Заявку можно отправить, когда появится интернет.' : e.message;
    }
  }

  // ===== фото профиля =====
  Future<String?> setAvatar(Uint8List bytes) async {
    try {
      await api.putAvatar(bytes);
      avatar = await api.avatar() ?? bytes; // сервер хранит уже обрезанный квадрат 256×256
      notifyListeners();
      return null;
    } on ApiError catch (e) {
      if (e.network) return 'Нет сети: фото не загрузилось';
      return e.message;
    }
  }

  Future<String?> dropAvatar() async {
    try {
      await api.dropAvatar();
      avatar = null;
      notifyListeners();
      return null;
    } on ApiError catch (e) {
      return e.network ? 'Нет сети: попробуйте позже' : e.message;
    }
  }

  List<String> get subjects {
    final s = <String>{for (final l in lessons) l.subject};
    for (final h in homework) { s.add(h.subject); }
    return s.where((x) => x.isNotEmpty).toList()..sort();
  }

  @override
  void dispose() { _timer?.cancel(); _life?.dispose(); super.dispose(); }
}
