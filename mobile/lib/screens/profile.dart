// «Профиль»: карта, справка, контакты, уведомления, оформление, безопасность (раздел 10).
import 'package:flutter/material.dart' show Material, MaterialType, TextField, InputDecoration;
import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/perf.dart';
import '../data/biometric.dart';
import '../theme/tokens.dart';
import '../ui/panels.dart';
import '../ui/shell.dart';
import '../ui/widgets.dart';
import 'forms.dart';
import 'home.dart';
import 'map.dart';

/// Пароль меняется только на сайте МГЛУ — адрес уточнить у ИТ МГЛУ.
const msluPasswordUrl = 'https://lk.mslu.example/password';

const notifySettings = [('Замены и отмены', 'schedule_changes'), ('Новые оценки', 'new_grades'), ('Дедлайны ДЗ', 'homework_updates'), ('Объявления', 'announcements')];
const _notifyInfo = {
  'schedule_changes': 'Пару перенесли, отменили или сменили аудиторию',
  'new_grades': 'Появилась оценка за экзамен или зачёт',
  'homework_updates': 'Новое задание или близкий срок сдачи',
  'announcements': 'Объявления факультета и вуза',
};

/// «Уведомления»: какие push присылать. Закрывается кнопкой «Назад» или свайпом вправо, как любая панель.
void openNotifySettings(BuildContext context) => context.panels.open('Уведомления', (context) {
      final app = context.app, c = context.c;
      return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
        Text('Что присылать', style: Fonts.serif(26, color: c.ink)),
        const SizedBox(height: 6),
        Text('Уведомления приходят на этот телефон, даже когда приложение закрыто.', style: Fonts.sans(14.5, color: c.ink2, height: 1.45)),
        const SizedBox(height: 14),
        ListBox(margin: EdgeInsets.zero, children: [
          for (final (t, k) in notifySettings)
            Semantics(
              toggled: app.settings[k] ?? false,
              child: Press(
                scale: .975, label: t,
                onTap: () { haptic(); app.setSetting(k, !(app.settings[k] ?? false)); },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(t, style: Fonts.sans(15, color: c.ink)),
                        const SizedBox(height: 2),
                        Text(_notifyInfo[k] ?? '', style: Fonts.sans(12.5, color: c.ink3, height: 1.3)),
                      ]),
                    ),
                    const SizedBox(width: 10),
                    Switch2(on: app.settings[k] ?? false),
                  ]),
                ),
              ),
            ),
        ]),
        Hint('Замены и отмены пар лучше не выключать — это главное, ради чего нужно приложение.', pad: const EdgeInsets.fromLTRB(4, 10, 4, 0)),
      ]);
    });
const themes = [('system', 'Как в системе'), ('light', 'Светлая'), ('dark', 'Тёмная')];

/// Стикеры на аватарку — флаги: страны языков, которые изучают в МГЛУ, и Россия.
const stickers = [
  ('🇷🇺', 'Россия'), ('🇬🇧', 'Великобритания'), ('🇺🇸', 'США'), ('🇩🇪', 'Германия'), ('🇫🇷', 'Франция'),
  ('🇪🇸', 'Испания'), ('🇮🇹', 'Италия'), ('🇵🇹', 'Португалия'), ('🇧🇷', 'Бразилия'), ('🇲🇽', 'Мексика'),
  ('🇨🇳', 'Китай'), ('🇯🇵', 'Япония'), ('🇰🇷', 'Корея'), ('🇮🇳', 'Индия'), ('🇻🇳', 'Вьетнам'),
  ('🇦🇪', 'ОАЭ (арабский)'), ('🇹🇷', 'Турция'), ('🇮🇷', 'Иран (персидский)'), ('🇬🇷', 'Греция'), ('🇳🇱', 'Нидерланды'),
  ('🇵🇱', 'Польша'), ('🇨🇿', 'Чехия'), ('🇷🇸', 'Сербия'), ('🇫🇮', 'Финляндия'), ('🇸🇪', 'Швеция'),
  ('🇳🇴', 'Норвегия'), ('🇰🇿', 'Казахстан'), ('🇺🇿', 'Узбекистан'), ('🇦🇲', 'Армения'),
];

/// Аватар: своё фото (с сервера) или буква на выбранном цвете; стикер — значком в правом нижнем углу.
/// Цвет и стикер хранятся на устройстве, фото — на сервере.
class Avatar extends StatelessWidget {
  const Avatar({super.key, this.size = 44, this.sticker = true});
  final double size;
  final bool sticker;
  @override
  Widget build(BuildContext context) {
    final app = context.app, c = context.c;
    final idx = int.tryParse(app.pref('avatar-c', '0')) ?? 0;
    final letter = (app.me?.name.isNotEmpty ?? false) ? app.me!.name[0] : '?';
    // показываем только флаги из списка: стикеры прошлой версии (эмодзи) больше не выводятся
    final st = sticker && stickers.any((x) => x.$1 == app.pref('sticker')) ? app.pref('sticker') : '';
    final photo = app.avatar;
    final face = Container(
      width: size, height: size, alignment: Alignment.center,
      decoration: BoxDecoration(
        color: idx == 0 ? c.blue : AppColors.avatar[idx.clamp(0, 5)], shape: BoxShape.circle,
        image: photo == null ? null : DecorationImage(image: MemoryImage(photo), fit: BoxFit.cover),
      ),
      child: photo == null ? Text(letter, style: Fonts.serif(size * .4, color: const Color(0xFFFFFFFF))) : null,
    );
    if (st.isEmpty) return face;
    final s = size * .42;
    return SizedBox(
      width: size, height: size,
      child: Stack(clipBehavior: Clip.none, children: [
        face,
        Positioned(
          right: -size * .04, bottom: -size * .04,
          child: Container(
            width: s, height: s, alignment: Alignment.center,
            decoration: BoxDecoration(color: c.card, shape: BoxShape.circle, border: Border.all(color: c.paper, width: size > 60 ? 3 : 1.5)),
            child: Text(st, style: TextStyle(fontSize: s * .6, height: 1.1)),
          ),
        ),
      ]),
    );
  }
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool edit = false;
  final phone = TextEditingController(), mail = TextEditingController();
  String err = '';

  @override
  void dispose() { phone.dispose(); mail.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final app = context.app, c = context.c, me = app.me;
    Widget row(String icon, String t, VoidCallback onTap, {Color? color, bool chev = true}) => Press(
          scale: .975, onTap: onTap, label: t,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(children: [
              Ic(icon, color: color ?? c.ink), const SizedBox(width: 12),
              Expanded(child: Text(t, style: Fonts.sans(15, w: color != null ? 600 : 400, color: color ?? c.ink))),
              if (chev) Ic('chev', size: 18, color: c.ink3),
            ]),
          ),
        );
    Widget kv(String icon, String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(children: [
            Ic(icon, color: c.ink3), const SizedBox(width: 12),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(k, style: Fonts.sans(12.5, color: c.ink3)),
              Text(v, style: Fonts.sans(15.5, w: 600, color: c.ink)),
            ]),
          ]),
        );

    return ScreenScroll(children: [
      const TitleHeader('Профиль', bell: false),
      CardBox(
        child: Row(children: [
          Press(
            label: 'Сменить аватар', onTap: () => openAvatar(context),
            child: Stack(clipBehavior: Clip.none, children: [
              const Avatar(size: 64),
              Positioned(right: -2, bottom: -2, child: Container(width: 26, height: 26, alignment: Alignment.center,
                  decoration: BoxDecoration(color: c.card, shape: BoxShape.circle, border: Border.all(color: c.line)), child: Ic('edit', size: 14, color: c.blue))),
            ]),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(me?.name ?? '', style: Fonts.serif(20, color: c.ink)),
              Text('${me?.groupLine ?? ''}${me?.course != null ? ' из ${me!.coursesTotal}' : ''}\n${me?.program ?? ''}\n${me?.studyLine ?? ''}',
                  style: Fonts.sans(13.5, color: c.ink2, height: 1.35)),
            ]),
          ),
        ]),
      ),
      ListBox(children: [row('map', 'Карта корпусов', () => openMap(context, null)), row('doc', 'Справка об обучении', () => openCertificate(context))]),
      SecHead('Контакты', link: edit ? null : 'Изменить', onLink: () => setState(() { edit = true; err = ''; phone.text = me?.phone ?? ''; mail.text = me?.contactEmail ?? ''; })),
      if (edit)
        CardBox(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Field(label: 'Телефон', controller: phone, keyboard: TextInputType.phone),
            Field(label: 'Почта', controller: mail, keyboard: TextInputType.emailAddress),
            if (err.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(err, style: Fonts.sans(13.5, w: 600, color: c.bad))),
            Row(children: [
              Expanded(child: Btn('Сохранить', onTap: () async {
                final e = await app.saveContacts(phone.text.trim(), mail.text.trim());
                if (!mounted) return;
                if (e != null) { setState(() => err = e); } else { setState(() => edit = false); app.say('Контакты сохранены'); }
              })),
              const SizedBox(width: 8),
              Expanded(child: Btn('Отмена', ghost: true, onTap: () => setState(() => edit = false))),
            ]),
          ]),
        )
      else
        ListBox(margin: EdgeInsets.zero, children: [kv('phone', 'Телефон', (me?.phone.isEmpty ?? true) ? 'не указан' : me!.phone), kv('mail', 'Почта', me?.contactEmail ?? '')]),
      // уведомления — отдельным экраном, как карта корпусов: строка с итогом, внутри переключатели
      ListBox(children: [
        Press(
          scale: .975, label: 'Настройки уведомлений', onTap: () => openNotifySettings(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(children: [
              Ic('bell', color: c.ink), const SizedBox(width: 12),
              Expanded(child: Text('Уведомления', style: Fonts.sans(15, color: c.ink))),
              Text(() {
                final on = notifySettings.where((x) => app.settings[x.$2] ?? false).length;
                return on == 0 ? 'выключены' : on == notifySettings.length ? 'все включены' : '$on из ${notifySettings.length}';
              }(), style: Fonts.sans(14, color: c.ink3)),
              const SizedBox(width: 6),
              Ic('chev', size: 18, color: c.ink3),
            ]),
          ),
        ),
      ]),
      const SecHead('Оформление'),
      Seg(items: themes, value: app.theme, onChanged: (v) => app.setPref('theme', v), margin: const EdgeInsets.only(bottom: 10)),
      ListBox(margin: EdgeInsets.zero, children: [
        Press(
          scale: .975, label: 'Иконка приложения', onTap: () => openIcons(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(children: [
              ClipRRect(borderRadius: BorderRadius.circular(7), child: AppIcon(app.icon, size: 26)),
              const SizedBox(width: 12),
              Expanded(child: Text('Иконка приложения', style: Fonts.sans(15, color: c.ink))),
              Text(appIconNames[app.icon] ?? '', style: Fonts.sans(14, color: c.ink3)), const SizedBox(width: 6),
              Ic('chev', size: 18, color: c.ink3),
            ]),
          ),
        ),
        // экономная графика: без размытия под меню, пульса и перелива; сама включается на слабом телефоне
        ValueListenableBuilder<bool>(
          valueListenable: Perf.lite,
          builder: (context, lite, _) => Semantics(
            toggled: lite,
            child: Press(
              scale: .975, label: 'Экономная графика',
              onTap: () { haptic(); app.setPref('fx', lite ? 'full' : 'lite'); },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Экономная графика', style: Fonts.sans(15, color: c.ink)),
                      const SizedBox(height: 2),
                      Text(app.pref('fx').isEmpty && Perf.auto ? 'Включилась сама: телефону тяжело' : 'Без размытия и пульса — плавнее на слабых телефонах',
                          style: Fonts.sans(12.5, color: c.ink3, height: 1.3)),
                    ]),
                  ),
                  const SizedBox(width: 10),
                  Switch2(on: lite),
                ]),
              ),
            ),
          ),
        ),
      ]),
      const SecHead('Безопасность'),
      ListBox(margin: EdgeInsets.zero, children: [
        // только если на телефоне есть и настроена биометрия
        if (app.bioKind != null)
          Semantics(
            toggled: app.bioOn,
            child: Press(
              scale: .975, label: 'Вход ${bioName(app.bioKind)}',
              onTap: () { haptic(); app.setBio(!app.bioOn); },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(children: [
                  Ic(bioIcon(app.bioKind), size: 22, color: c.ink2), const SizedBox(width: 14),
                  Expanded(child: Text('Вход ${bioName(app.bioKind)}', style: Fonts.sans(15, color: c.ink))),
                  Switch2(on: app.bioOn),
                ]),
              ),
            ),
          ),
        row('lock', 'Сменить пароль', () => openPasswordInfo(context)),
        row('logout', 'Выйти на этом устройстве', () => app.signOut(), color: c.bad, chev: false),
      ]),
      Hint('Пароль общий с учётной записью МГЛУ и меняется только на сайте вуза.', pad: const EdgeInsets.fromLTRB(4, 8, 4, 0)),
    ]);
  }
}

/// «Сменить пароль»: требования к новому паролю и переход на сайт МГЛУ (пароль общий с учётной записью вуза,
/// в приложении не меняется и не хранится).
void openPasswordInfo(BuildContext context) => context.panels.open('Смена пароля', (_) => const _Password());

class _Password extends StatelessWidget {
  const _Password();
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    Widget need(String t, String ex) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(children: [
            Container(width: 26, height: 26, alignment: Alignment.center, decoration: BoxDecoration(color: c.okSoft, shape: BoxShape.circle),
                child: Ic('check', size: 15, color: c.ok)),
            const SizedBox(width: 12),
            Expanded(child: Text(t, style: Fonts.sans(15, w: 500, color: c.ink))),
            Text(ex, style: Fonts.sans(14, w: 600, color: c.ink3)),
          ]),
        );
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
      Text('Новый пароль', style: Fonts.serif(26, color: c.ink)),
      const SizedBox(height: 6),
      Text('Пароль общий с учётной записью МГЛУ и меняется на сайте вуза.', style: Fonts.sans(14.5, color: c.ink2, height: 1.45)),
      const SizedBox(height: 16),
      Text('В пароле обязательно должны быть:', style: Fonts.sans(14, w: 600, color: c.ink2)),
      const SizedBox(height: 8),
      ListBox(margin: EdgeInsets.zero, children: [
        need('Заглавные буквы', 'A–Z'),
        need('Строчные буквы', 'a–z'),
        need('Цифры', '0–9'),
        need('Специальные символы', '! @ # % ?'),
      ]),
      const SizedBox(height: 10),
      const Alert('Пароль без любого из этих символов не подойдёт — сайт его не примет.', icon: 'alert', weight: 500),
      const SizedBox(height: 6),
      Btn('Перейти на сайт МГЛУ', icon: 'link', onTap: () => launchUrl(Uri.parse(msluPasswordUrl), mode: LaunchMode.externalApplication)),
      Hint('После смены пароля приложение попросит войти заново — не позже чем через час.', center: true),
    ]);
  }
}

/// Поле ввода с подписью сверху.
class Field extends StatelessWidget {
  const Field({super.key, required this.label, required this.controller, this.keyboard, this.hint, this.obscure = false, this.suffix, this.bad = false, this.onChanged, this.autofill});
  final String label;
  final TextEditingController controller;
  final TextInputType? keyboard;
  final String? hint;
  final bool obscure, bad;
  final Widget? suffix;
  final ValueChanged<String>? onChanged;
  final Iterable<String>? autofill;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: Fonts.sans(13, w: 500, color: c.ink2)),
        const SizedBox(height: 6),
        Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.only(left: 14),
          decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(12), border: Border.all(color: bad ? c.bad : c.line, width: 1.5)),
          child: Row(children: [
            Expanded(
              child: Material(
                type: MaterialType.transparency,
                child: TextField(
                  controller: controller, obscureText: obscure, keyboardType: keyboard, autofillHints: autofill, onChanged: onChanged,
                  style: Fonts.sans(16, color: c.ink), cursorColor: c.blue,
                  decoration: InputDecoration.collapsed(hintText: hint, hintStyle: Fonts.sans(16, color: c.ink3)),
                ),
              ),
            ),
            if (suffix != null) suffix! else const SizedBox(width: 14),
          ]),
        ),
      ]),
    );
  }
}

/// Панель выбора иконки: меняет знак и акцентный цвет. На устройстве — альтернативная иконка
/// (iOS setAlternateIconName, Android activity-alias) — подключим при сборке под платформы.
void openIcons(BuildContext context) {
  context.panels.open('Иконка приложения', (context) {
    final app = context.app, c = context.c;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
      Hint('Знак «М» в пузыре в разных стилях. Акцентный цвет приложения подстраивается под иконку.', pad: const EdgeInsets.only(bottom: 14)),
      GridView.count(
        crossAxisCount: 3, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: .82,
        children: [
          for (final e in appIconNames.entries)
            Press(
              label: e.value,
              onTap: () { haptic(); app.setPref('icon', e.key); app.say('Иконка: ${e.value}'); },
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(T.rMd), border: Border.all(color: app.icon == e.key ? c.blue : const Color(0x00000000), width: 2)),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  ClipRRect(borderRadius: BorderRadius.circular(14), child: AppIcon(e.key, size: 60)),
                  const SizedBox(height: 8),
                  Text(e.value, textAlign: TextAlign.center, style: Fonts.sans(13, w: app.icon == e.key ? 600 : 400, color: app.icon == e.key ? c.ink : c.ink2)),
                ]),
              ),
            ),
        ],
      ),
    ]);
  });
}

/// Аватар: цвет буквы. Фото — следующий этап.
void openAvatar(BuildContext context) => context.panels.open('Фото профиля', (_) => const _AvatarPanel());

class _AvatarPanel extends StatefulWidget {
  const _AvatarPanel();
  @override
  State<_AvatarPanel> createState() => _AvatarPanelState();
}

class _AvatarPanelState extends State<_AvatarPanel> {
  bool busy = false;

  Future<void> _pick(ImageSource src) async {
    final app = context.appRead;
    final XFile? f;
    try {
      // 1024 px и сжатие — фото уходит быстро и укладывается в лимит сервера (512 КБ); квадрат сервер вырежет сам
      f = await ImagePicker().pickImage(source: src, maxWidth: 1024, maxHeight: 1024, imageQuality: 82, requestFullMetadata: false);
    } catch (_) {
      app.say(src == ImageSource.camera ? 'Нет доступа к камере' : 'Не получилось открыть галерею');
      return;
    }
    if (f == null) return; // передумали
    setState(() => busy = true);
    final err = await app.setAvatar(await f.readAsBytes());
    if (!mounted) return;
    setState(() => busy = false);
    app.say(err ?? 'Фото обновлено');
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app, c = context.c, cur = int.tryParse(app.pref('avatar-c', '0')) ?? 0, st = app.pref('sticker');
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
      const SizedBox(height: 6),
      Center(child: Stack(alignment: Alignment.center, children: [
        const Avatar(size: 132),
        if (busy) Container(width: 132, height: 132, decoration: const BoxDecoration(color: Color(0x66000000), shape: BoxShape.circle),
            child: const Center(child: Spinner(color: Color(0xFFFFFFFF), size: 28))),
      ])),
      const SizedBox(height: 18),
      Row(children: [
        Expanded(child: Btn('Из галереи', icon: 'image', small: true, onTap: busy ? null : () => _pick(ImageSource.gallery))),
        const SizedBox(width: 8),
        Expanded(child: Btn('Снять фото', icon: 'camera', small: true, ghost: true, onTap: busy ? null : () => _pick(ImageSource.camera))),
      ]),
      if (app.avatar != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Center(child: Press(
            onTap: () async { final e = await app.dropAvatar(); app.say(e ?? 'Фото удалено — снова буква'); },
            child: Padding(padding: const EdgeInsets.all(8), child: Text('Убрать фото', style: Fonts.sans(14.5, w: 600, color: c.bad))),
          )),
        ),
      const SecHead('Флаг на аватарку'),
      GridView.count(
        crossAxisCount: 5, shrinkWrap: true, padding: EdgeInsets.zero, physics: const NeverScrollableScrollPhysics(), mainAxisSpacing: 8, crossAxisSpacing: 8,
        children: [
          _StickerCell(on: st.isEmpty, label: 'Без флага', onTap: () => app.setPref('sticker', ''), child: Ic('off', size: 22, color: c.ink3)),
          for (final (e, name) in stickers)
            _StickerCell(on: st == e, label: name, onTap: () => app.setPref('sticker', e), child: Text(e, style: const TextStyle(fontSize: 26, height: 1.1))),
        ],
      ),
      if (app.avatar == null) ...[
        const SecHead('Цвет с буквой'),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var i = 0; i < AppColors.avatar.length; i++)
            Press(
              label: 'Цвет аватара',
              onTap: () { haptic(); app.setPref('avatar-c', '$i'); },
              child: Container(
                width: 36, height: 36, margin: const EdgeInsets.symmetric(horizontal: 5),
                decoration: BoxDecoration(color: i == 0 ? c.blue : AppColors.avatar[i], shape: BoxShape.circle, border: Border.all(color: c.paper, width: 3),
                    boxShadow: [BoxShadow(color: i == cur ? c.ink : c.line, spreadRadius: i == cur ? 2 : 1)]),
              ),
            ),
        ]),
      ],
      Hint('Фото видите только вы. Флаг и цвет хранятся на этом телефоне.', center: true, pad: const EdgeInsets.only(top: 18)),
    ]);
  }
}

class _StickerCell extends StatelessWidget {
  const _StickerCell({required this.on, required this.label, required this.onTap, required this.child});
  final bool on;
  final String label;
  final VoidCallback onTap;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Press(
      scale: .9, label: label,
      onTap: () { haptic(); onTap(); },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? c.blueSoft : c.card, borderRadius: BorderRadius.circular(16),
          border: Border.all(color: on ? c.blue : c.line, width: on ? 2 : 1),
        ),
        child: child,
      ),
    );
  }
}
