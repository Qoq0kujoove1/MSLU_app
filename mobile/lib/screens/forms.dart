// Справка об обучении (только заказ) и новое ДЗ — заметка для себя (разделы 9 и 11).
import 'package:flutter/widgets.dart';

import '../core/time.dart';
import '../theme/tokens.dart';
import '../ui/panels.dart';
import '../ui/shell.dart';
import '../ui/widgets.dart';
import 'homework.dart';
import 'profile.dart';

class Pick extends StatelessWidget {
  const Pick(this.text, {super.key, required this.on, required this.onTap});
  final String text;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Press(
      scale: .94, label: text, onTap: () { haptic(); onTap(); },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 280),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(color: on ? c.solid : c.paper, borderRadius: BorderRadius.circular(999), border: Border.all(color: on ? c.solid : c.line, width: 1.5)),
        child: Text(text, style: Fonts.sans(14, w: 500, color: on ? c.onSolid : c.ink)),
      ),
    );
  }
}

const certKinds = ['По месту требования', 'В военкомат', 'Для стипендии'];

void openCertificate(BuildContext context) => context.panels.open('Справка об обучении', (_) => const _Cert());

class _Cert extends StatefulWidget {
  const _Cert();
  @override
  State<_Cert> createState() => _CertState();
}

class _CertState extends State<_Cert> {
  String kind = certKinds.first;
  int n = 1;
  bool busy = false;
  String err = '';
  final to = TextEditingController();
  @override
  void dispose() { to.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final app = context.app, c = context.c;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
      CardBox(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Новая справка', style: Fonts.sans(17, w: 600, color: c.ink)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [for (final k in certKinds) Pick(k, on: k == kind, onTap: () => setState(() => kind = k))]),
          const SizedBox(height: 14),
          Field(label: 'Куда (необязательно)', controller: to, hint: 'Например, по месту работы'),
          Text('Экземпляров', style: Fonts.sans(13, w: 500, color: c.ink2)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, children: [for (final x in [1, 2, 3]) Pick('$x', on: x == n, onTap: () => setState(() => n = x))]),
          const Hint('Заявка уходит в МГЛУ. Справку готовит и выдаёт вуз, в приложении её статуса нет.'),
          if (err.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(err, style: Fonts.sans(13.5, w: 600, color: c.bad))),
          Btn('Отправить заявку', busy: busy, onTap: () async {
            setState(() { busy = true; err = ''; });
            final e = await app.orderDocument(kind, to.text.trim(), n);
            if (!mounted) return;
            setState(() { busy = false; err = e ?? ''; });
            if (e == null) { to.clear(); app.say('Заявка отправлена в МГЛУ'); }
          }),
        ]),
      ),
      const SecHead('Отправленные заявки'),
      if (app.docs.isEmpty) const Hint('Пока заявок нет.', pad: EdgeInsets.symmetric(horizontal: 4, vertical: 8)),
      for (final d in app.docs)
        CardBox(
          margin: const EdgeInsets.only(bottom: 8), radius: T.rMd, pad: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(d.type, style: Fonts.sans(15.5, w: 600, color: c.ink)),
            const SizedBox(height: 3),
            Text('${d.created != null ? ddmm(d.created!) : ''} · ${d.copies} экз.${d.destination != null ? ' · ${d.destination}' : ''}', style: Fonts.sans(13, color: c.ink2)),
          ]),
        ),
    ]);
  }
}

void openAddHomework(BuildContext context) => context.panels.open('Новое ДЗ', (_) => const _AddHw());

class _AddHw extends StatefulWidget {
  const _AddHw();
  @override
  State<_AddHw> createState() => _AddHwState();
}

class _AddHwState extends State<_AddHw> {
  String? subj;
  int days = 1;
  bool busy = false;
  String err = '';
  final text = TextEditingController();
  @override
  void dispose() { text.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final app = context.app, c = context.c, subjects = app.subjects;
    subj ??= subjects.isNotEmpty ? subjects.first : null;
    final lv = dueLevel(days);
    final due = DateTime.parse('${addDays(todayKey(), days)}T23:59:00+03:00');
    final word = days == 0 ? 'Сегодня, 23:59' : days == 1 ? 'Завтра, 23:59' : '${ws[weekdayIdx(dayKey(due))]}, ${dayNum(dayKey(due))} ${months[monthIdx(dayKey(due))]}';
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
      CardBox(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Предмет', style: Fonts.sans(13, w: 500, color: c.ink2)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [for (final s in subjects) Pick(s, on: s == subj, onTap: () => setState(() => subj = s))]),
          const SizedBox(height: 14),
          Field(label: 'Что нужно сделать', controller: text, hint: 'Например, реферат по теме 5', bad: err.isNotEmpty, onChanged: (_) { if (err.isNotEmpty) setState(() => err = ''); }),
          Text('Срок', style: Fonts.sans(13, w: 500, color: c.ink2)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (d, l) in const [(0, 'Сегодня'), (1, 'Завтра'), (3, 'Через 3 дня'), (7, 'Через неделю')]) Pick(l, on: d == days, onTap: () => setState(() => days = d)),
          ]),
          const SizedBox(height: 12),
          Align(alignment: Alignment.centerLeft, child: DueBadge(lv, '$word · ${const {'red': 'Срочно', 'yel': 'Скоро', 'grn': 'Есть время'}[lv]}')),
          const SizedBox(height: 14),
          if (err.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(err, style: Fonts.sans(13.5, w: 600, color: c.bad))),
          Btn('Добавить', busy: busy, onTap: () async {
            if (text.text.trim().isEmpty) { setState(() => err = 'Напишите, что нужно сделать.'); return; }
            setState(() => busy = true);
            final e = await app.addHomework(subj ?? '', text.text.trim(), days);
            if (!mounted) return;
            setState(() { busy = false; err = e ?? ''; });
            if (e == null) { context.panels.back(); app.say('Добавлено в ДЗ'); }
          }),
        ]),
      ),
      const Hint('Заметка для себя: в МГЛУ не уходит.', pad: EdgeInsets.fromLTRB(4, 10, 4, 0)),
    ]);
  }
}
