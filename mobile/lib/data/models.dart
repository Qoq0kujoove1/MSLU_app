// Данные из API (/api/v1/...). Поля — как в ответах стенда mslu_stand.
import '../core/time.dart';
import 'buildings.dart';

DateTime? _t(dynamic v) => v == null ? null : DateTime.parse(v as String);

class Me {
  Me(this.j);
  final Map<String, dynamic> j;
  String get name => j['display_name'] ?? '';
  String get firstName => name.split(' ').first;
  String get email => j['email'] ?? '';
  Map<String, dynamic> get group => (j['group'] as Map?)?.cast<String, dynamic>() ?? const {};
  String get groupCode => group['code'] ?? '';
  int? get course => group['course_year'];
  String get program => group['program'] ?? '';
  int? get semester => j['semester'];
  String get phone => (j['contacts'] as Map?)?['phone'] ?? '';
  String get contactEmail => (j['contacts'] as Map?)?['email'] ?? email;
  String get groupLine => course == null ? groupCode : '$groupCode · $course курс';

  // уровень и форма обучения, нормативный срок: бакалавриат очно — 8 семестров, очно-заочно — 9–10,
  // специалитет — 10 и больше, магистратура — 4–5. Нет данных — считаем бакалавриат очно (8).
  Map<String, dynamic> get study => (j['study'] as Map?)?.cast<String, dynamic>() ?? const {};
  String get level => study['level'] ?? 'bachelor';
  String get form => study['form'] ?? 'full_time';
  int get semestersTotal => study['semesters_total'] ?? 8;
  int get coursesTotal => (semestersTotal + 1) ~/ 2;
  bool get onLeave => study['status'] == 'academic_leave';
  String? get leaveUntil => study['leave_until'];
  String get studyLine => '${levelNames[level] ?? level} · ${formNames[form] ?? form} форма';
}

const levelNames = {'bachelor': 'Бакалавриат', 'specialist': 'Специалитет', 'master': 'Магистратура', 'postgraduate': 'Аспирантура'};
const formNames = {'full_time': 'очная', 'part_time': 'очно-заочная', 'extramural': 'заочная'};

enum Kind { lec, sem, prac, lab, exam }

const kindName = {Kind.lec: 'Лекция', Kind.sem: 'Семинар', Kind.prac: 'Практическое занятие', Kind.lab: 'Лабораторная работа', Kind.exam: 'Экзамен'};
const kindInfo = {
  Kind.lec: 'Преподаватель излагает тему, занятие для всего потока или группы.',
  Kind.sem: 'Обсуждение темы, доклады и вопросы к преподавателю.',
  Kind.prac: 'Решение задач и упражнения по пройденной теме.',
  Kind.lab: 'Самостоятельная работа с оборудованием или программами, итог — отчёт.',
  Kind.exam: 'Итоговая проверка по предмету.',
};
const _kinds = {'lecture': Kind.lec, 'seminar': Kind.sem, 'practice': Kind.prac, 'lab': Kind.lab, 'exam': Kind.exam};

/// Изменение пары, как его показывают в ленте и карточке: [текст, иконка, короткая метка].
class Change {
  const Change(this.text, this.icon, this.flag);
  final String text, icon, flag;
}

class Lesson {
  Lesson(this.j)
      : start = DateTime.parse(j['starts_at']),
        end = DateTime.parse(j['ends_at']) {
    remote = j['online_url'] != null && (j['room'] == null || j['room'] == '');
    b = remote ? 'remote' : buildingKey(j['building']);
  }
  final Map<String, dynamic> j;
  final DateTime start, end;
  late final bool remote;
  late final String? b;
  String get id => j['id'];
  String get date => dayKey(start);
  String get t => hm(start);
  String get e => hm(end);
  String get subject => j['subject'] ?? '';
  Kind get kind => _kinds[j['kind']] ?? Kind.sem;
  String get teacher => j['teacher'] ?? '';
  String get room => j['room'] ?? '';
  String get buildingRaw => j['building'] ?? '';
  String get place => remote ? 'дистанционно' : buildingName(b, buildingRaw);
  int? get floor => j['floor'];
  String get floorLabel => remote ? '' : floorText(b, room, floor);
  String? get link => (j['online_url'] as String?)?.replaceFirst(RegExp(r'^https?://'), '');
  String? get url => j['online_url'];
  bool get off => j['status'] == 'cancelled';
  String get subgroup => j['subgroup'] == null ? '' : 'подгруппа ${j['subgroup']}';
  int get minutes => end.difference(start).inMinutes;
  bool isNow(DateTime now) => !off && !start.isAfter(now) && now.isBefore(end);
  String get signature => j.toString();

  List<Change> get changes {
    final out = <Change>[];
    if (off) return [const Change('Пара отменена', 'off', 'Пара отменена')];
    final c = j['change'] as Map?;
    final o = c?['old'] as Map?, n = c?['new'] as Map?;
    if (c == null || o == null || n == null) return out;
    if (c['type'] == 'replaced') {
      if (o['room'] != n['room'] || o['building'] != n['building']) {
        final ob = buildingKey(o['building']);
        final wasRoom = o['room'] ?? 'онлайн';
        out.add(ob != null && ob != b
            ? Change('Теперь $place, ауд. $room. Была ${buildingName(ob)}, ауд. $wasRoom', 'swap', 'Замена аудитории и корпуса')
            : Change('Аудитория: теперь $room, была $wasRoom', 'swap', 'Замена аудитории'));
      }
      if (o['teacher'] != n['teacher']) out.add(Change('Преподаватель: теперь $teacher, был ${o['teacher'] ?? 'не указан'}', 'user', 'Замена преподавателя'));
    }
    if (c['type'] == 'moved' && o['starts_at'] != null) {
      final was = DateTime.parse(o['starts_at']);
      final w = dayKey(was) == date ? hm(was) : '${shortDate(dayKey(was))}, ${hm(was)}';
      out.add(Change('Время: теперь $t, было $w', 'clock', 'Перенос по времени'));
    }
    return out;
  }
}

class SyncInfo {
  SyncInfo(this.j);
  final Map<String, dynamic> j;
  String get status => j['status'] ?? 'never';
  int? get version => j['schedule_version'];
  double? get age => (j['age_seconds'] as num?)?.toDouble();
}

class Exam {
  Exam(this.j) : at = DateTime.parse(j['starts_at']);
  final Map<String, dynamic> j;
  final DateTime at;
  String get subject => j['subject'] ?? '';
  String get teacher => j['teacher'] ?? '';
  String get room => j['room'] ?? '';
  String get building => j['building'] ?? '';
  bool get credit => j['kind'] == 'credit';
}

/// Сессия по учебному плану (текущий или следующий семестр): даты сессии — из учебного календаря,
/// даты предметов — из расписания сессии; чего ещё нет — null («появится позже»).
class PlanSession {
  PlanSession(this.j);
  final Map<String, dynamic> j;
  int get semester => j['semester'];
  String get title => j['title'] ?? '';
  String? get startsOn => j['session_starts_on'];
  String? get endsOn => j['session_ends_on'];
  /// Последний семестр по нормативному сроку: сессия итоговая (госэкзамен, защита ВКР).
  bool get isFinal => j['final'] == true;
  List<PlanItem> get items => [for (final x in j['items'] as List? ?? []) PlanItem((x as Map).cast<String, dynamic>())];
}

class PlanItem {
  PlanItem(this.j);
  final Map<String, dynamic> j;
  String get subject => j['subject'] ?? '';
  /// exam, graded_credit, credit, coursework
  String get control => j['control'] ?? 'exam';
  DateTime? get at => j['starts_at'] == null ? null : DateTime.parse(j['starts_at']);
  DateTime? get consultation => j['consultation_at'] == null ? null : DateTime.parse(j['consultation_at']);
  String get building => j['building'] ?? '';
  String get room => j['room'] ?? '';
}

class Session {
  Session(this.j);
  final Map<String, dynamic> j;
  int get semester => j['semester'];
  String get title => j['title'] ?? '';
  /// Итоги с датой экзамена — для календаря сессий.
  List<({String subject, String kind, String mark, String? date})> get dated => [
        for (final r in (j['results'] as List? ?? []))
          (subject: r['subject'] as String, kind: r['kind'] as String, mark: '${r['mark']}', date: r['date'] as String?),
      ];
  List<(String, String, String)> get results =>
      [for (final r in (j['results'] as List? ?? [])) (r['subject'] as String, r['kind'] as String, '${r['mark']}')];
}

class Homework {
  Homework(this.j);
  final Map<String, dynamic> j;
  String get id => j['id'];
  String get subject => j['subject'] ?? '';
  String get text => j['text'] ?? '';
  String get author => j['author'] ?? '';
  DateTime? get due => _t(j['due_at']);
  bool get done => j['done'] == true;
  set done(bool v) => j['done'] = v;
  /// Дней до срока (по Москве); без срока — далеко.
  int get days => due == null ? 999 : daysBetween(todayKey(), dayKey(due!));
}

class DocRequest {
  DocRequest(this.j);
  final Map<String, dynamic> j;
  String get type => j['type'] ?? '';
  String? get destination => j['destination'];
  int get copies => j['copies'] ?? 1;
  DateTime? get created => _t(j['created_at']);
}

class Note {
  Note(this.j);
  final Map<String, dynamic> j;
  String get id => j['id'];
  String get title => j['title'] ?? '';
  String get body => j['body'] ?? '';
  String get type => j['type'] ?? '';
  bool get read => j['is_read'] == true;
  set read(bool v) => j['is_read'] = v;
  DateTime get at => DateTime.parse(j['created_at']);

  /// Иконка и цвет по смыслу. Лучше брать тип с сервера; пока, как на стенде, частично по тексту.
  (String, String) get look {
    if (type == 'app_update') return ('up', 'ok');
    if (type == 'document') return ('doc', 'blue');
    if (type == 'announcement') return ('mega', 'blue');
    final t = title.toLowerCase();
    if (t.contains('отмен')) return ('off', 'bad');
    if (t.contains('возвращ') || t.contains('состоится') || t.contains('новая')) return ('check', 'ok');
    if (t.contains('экзамен')) return ('cal', 'ok');
    if (t.contains('перенос')) return ('clock', 'sem');
    return ('swap', 'warn');
  }
}
