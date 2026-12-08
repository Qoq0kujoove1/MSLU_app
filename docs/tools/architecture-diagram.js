// node architecture-diagram.js <out.svg> <out.png>
// v3 (2026-11-17, правки по docs/review-answers.md): шаблоны расписания, Web Push, шаг 12 — сверка с AD.
const fs = require('fs');
const puppeteer = require('puppeteer-core');
const W = 2780, H = 1420;
let s = '';
const esc = t => t.replace(/&/g, '&amp;');
const box = (x, y, w, h, t, sub, o = {}) => {
  const lines = t.split('\n');
  const total = lines.length + (sub ? 0.85 : 0);
  let cy = y + h / 2 - (total - 1) * 14 - (sub ? 2 : 0);
  let out = `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="14" fill="${o.fill || '#D9D9D9'}"${o.dash ? ' stroke="#fff" stroke-width="2.5" stroke-dasharray="10 7" fill-opacity=".35"' : ''}/>`;
  const col = o.dash ? '#fff' : '#111';
  lines.forEach((l, i) => out += `<text x="${x + w / 2}" y="${cy + i * 30}" text-anchor="middle" font-size="25" font-weight="700" fill="${col}">${esc(l)}</text>`);
  if (sub) out += `<text x="${x + w / 2}" y="${cy + lines.length * 30 - 4}" text-anchor="middle" font-size="19" fill="${o.dash ? '#e8f0ff' : '#333'}">${esc(sub)}</text>`;
  return out;
};
const zone = (x, y, w, h, t, o = {}) =>
  `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="14" fill="#fff" fill-opacity="${o.op || .2}" stroke="#fff" stroke-opacity=".75" stroke-width="2"/>` +
  `<text x="${x + w / 2}" y="${o.bottom ? y + h - 14 : y + 40}" text-anchor="middle" font-size="28" font-weight="700" fill="#fff">${esc(t)}</text>`;
const arrow = (pts, o = {}) => {
  const d = pts.map((p, i) => (i ? 'L' : 'M') + p[0] + ' ' + p[1]).join(' ');
  return `<path d="${d}" fill="none" stroke="#fff" stroke-width="3" ${o.dash ? 'stroke-dasharray="12 8"' : ''} ${o.both ? 'marker-start="url(#ah)"' : ''} marker-end="url(#ah)" stroke-linejoin="round"/>`;
};
const badge = (x, y, n) =>
  `<circle cx="${x}" cy="${y}" r="17" fill="#ffd34d" stroke="#fff" stroke-width="2"/><text x="${x}" y="${y + 7}" text-anchor="middle" font-size="20" font-weight="800" fill="#1a1a1a">${n}</text>`;

s += `<defs><linearGradient id="bg" x1="0" y1="1" x2="0.1" y2="0"><stop offset="0" stop-color="#293B8F"/><stop offset="1" stop-color="#7AD5F0"/></linearGradient>
<marker id="ah" viewBox="0 0 12 12" refX="9" refY="6" markerWidth="11" markerHeight="11" orient="auto-start-reverse"><path d="M1 1L10 6L1 11" fill="none" stroke="#fff" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></marker></defs>`;
s += `<rect width="${W}" height="${H}" fill="url(#bg)"/>`;

// zones
s += zone(390, 75, 1040, 735, 'Бэкенд');
s += zone(520, 860, 640, 300, 'Инфраструктура МГЛУ', { op: .15, bottom: true });
s += zone(1570, 75, 540, 625, 'Мобильный клиент');

// left column
s += box(80, 200, 260, 190, 'Monitoring', 'Prometheus · Grafana');
s += `<text x="210" y="352" text-anchor="middle" font-size="19" fill="#333">OpenTelemetry · Sentry</text>`;
s += box(80, 470, 260, 190, 'Push-провайдер', 'FCM / APNs / Web Push', { dash: true });

// backend
s += box(470, 125, 260, 80, 'Notification', 'push пачками · повторы');
s += box(785, 125, 260, 80, 'Nginx', 'TLS · reverse proxy');
s += box(785, 265, 260, 90, 'API');
s += box(470, 410, 260, 90, 'Auth & Session');
s += box(785, 410, 260, 90, 'Schedule & Orders\n& Documents');
s += box(1110, 410, 270, 90, 'Notes manager &\nhomework');
s += box(460, 555, 920, 140, '');
s += `<text x="920" y="584" text-anchor="middle" font-size="25" font-weight="700" fill="#111">Main DB · PostgreSQL</text>`;
s += `<text x="920" y="614" text-anchor="middle" font-size="18" fill="#222">Свои данные: sessions · notes · notifications · notification_outbox · push_tokens</text>`;
s += `<text x="920" y="638" text-anchor="middle" font-size="18" fill="#222">document_requests · group_sync_state · schedule_changes · worker_heartbeats</text>`;
s += `<text x="920" y="670" text-anchor="middle" font-size="18" font-weight="700" fill="#222">Копия из МГЛУ: шаблоны · календарь · schedule_events · exams · grades · справочники</text>`;
s += box(785, 725, 260, 70, 'Sync worker', 'шаблоны → занятия · diff');

// infra
s += box(560, 940, 240, 170, 'Mail / LDAP / AD');
s += box(880, 940, 250, 170, 'БД МГЛУ', 'тестовая среда · read-only');

// что собираем из БД МГЛУ
s += `<rect x="1200" y="860" width="690" height="340" rx="14" fill="#fff" fill-opacity=".2" stroke="#fff" stroke-opacity=".75" stroke-width="2"/>`;
s += `<text x="1545" y="900" text-anchor="middle" font-size="26" font-weight="700" fill="#fff">Что собираем из БД МГЛУ (MVP, студенты)</text>`;
['Студенты: ФИО, статус (учится / отчислен / академ), группа', 'Группы и переводы между ними (с датами)', 'Расписание: шаблоны, разовые изменения, практики', 'Календарь: семестры, праздники, переносы, чётность', 'Справочники: предметы, аудитории, корпуса, звонки', 'Сессия: экзамены; итоги прошлых сессий без баллов', 'Приказы: номер, дата, тип (только чтение)'].forEach((t, i) => {
  s += `<text x="1225" y="${945 + i * 30}" font-size="20" fill="#fff">· ${esc(t)}</text>`;
});
s += `<text x="1225" y="1175" font-size="20" font-weight="700" fill="#ffd34d">Пишем в МГЛУ: только заявку на справку об обучении</text>`;

// client
s += box(1610, 125, 460, 70, 'UI', 'Flutter · BLoC');
s += box(1610, 250, 460, 80, 'Repository', 'синк по версии · сброс кэша');
s += box(1610, 385, 220, 90, 'Network layer', 'Dio · Interceptor');
s += box(1850, 385, 220, 90, 'SQLite', 'офлайн-кэш');
s += box(1610, 520, 220, 90, 'Secure Storage', 'Keystore / Keychain');
s += box(1850, 520, 220, 90, 'Push receiver', 'FCM / APNs SDK');

// client internal
s += arrow([[1840, 195], [1840, 250]], { both: true });
s += arrow([[1720, 330], [1720, 385]], { both: true });
s += arrow([[1960, 330], [1960, 385]], { both: true });
s += arrow([[1720, 475], [1720, 520]], { both: true });
s += arrow([[2070, 565], [2092, 565], [2092, 290], [2070, 290]], { dash: true });

// 1 client -> Nginx
s += arrow([[1610, 430], [1500, 430], [1500, 165], [1045, 165]]); s += badge(1500, 270, 1);
// 2 Nginx -> API
s += arrow([[915, 205], [915, 265]]); s += badge(940, 235, 2);
// API -> modules
s += arrow([[800, 350], [640, 410]]);
s += arrow([[915, 355], [915, 410]]);
s += arrow([[1030, 350], [1200, 410]]);
// 3 Auth <-> DB (sessions)
s += arrow([[535, 500], [535, 555]], { both: true }); s += badge(565, 528, 3);
// 11 Schedule <-> DB: читает расписание и статус группы, при устаревших данных ставит приоритетный синк (запись в group_sync_state)
s += arrow([[915, 500], [915, 555]], { both: true }); s += badge(957, 528, 11);
// 6 Notes <-> DB
s += arrow([[1245, 500], [1245, 555]], { both: true }); s += badge(1275, 528, 6);
// 4 Auth <-> LDAP
s += arrow([[470, 455], [405, 455], [405, 1025], [560, 1025]], { both: true }); s += badge(405, 780, 4);
// 5 Sync worker -> БД МГЛУ (прямое чтение, ответ по тому же каналу) -> наша БД
s += arrow([[915, 795], [915, 940]]); s += badge(945, 890, 5);
s += arrow([[915, 725], [915, 695]]);
// 7 Sync worker -> Notification
s += arrow([[785, 760], [430, 760], [430, 250], [600, 250], [600, 205]], { dash: true }); s += badge(430, 330, 7);
// 8 Notification -> Push provider
s += arrow([[470, 165], [365, 165], [365, 565], [340, 565]], { dash: true }); s += badge(365, 420, 8);
// 9 Push provider -> device
s += arrow([[210, 660], [210, 1250], [1960, 1250], [1960, 610]], { dash: true }); s += badge(900, 1250, 9);
// 10 monitoring
s += arrow([[340, 295], [390, 295]], { dash: true }); s += badge(300, 255, 10);
// 12 Sync worker -> LDAP/AD: раз в час учётки, изменённые с прошлой сверки (whenChanged); только чтение
s += arrow([[785, 780], [680, 780], [680, 940]]); s += badge(680, 860, 12);

// legend
const LX = 2160;
s += `<rect x="${LX}" y="75" width="580" height="1310" rx="14" fill="#0b1b4d" fill-opacity=".55" stroke="#fff" stroke-opacity=".75" stroke-width="2"/>`;
s += `<text x="${LX + 290}" y="125" text-anchor="middle" font-size="32" font-weight="700" fill="#fff">Легенда</text>`;
let y = 175;
const lt = (t, dy = 0) => s += `<text x="${LX + 120}" y="${y + dy}" font-size="22" fill="#fff">${esc(t)}</text>`;
const row = (draw, t) => { s += draw; lt(t, 6); y += 48; };
row(`<rect x="${LX + 25}" y="${y - 16}" width="70" height="32" rx="7" fill="#D9D9D9"/>`, 'Компонент системы');
row(`<rect x="${LX + 25}" y="${y - 16}" width="70" height="32" rx="7" fill="none" stroke="#fff" stroke-width="2.5" stroke-dasharray="8 5"/>`, 'Внешний сервис (не наш код)');
row(`<rect x="${LX + 25}" y="${y - 16}" width="70" height="32" rx="7" fill="#fff" fill-opacity=".25" stroke="#fff"/>`, 'Зона: бэкенд, клиент, инфраструктура вуза');
row(arrow([[LX + 25, y], [LX + 95, y]]), 'Запрос (ответ — по тому же каналу)');
row(arrow([[LX + 25, y], [LX + 95, y]], { both: true }), 'Чтение и запись');
row(arrow([[LX + 25, y], [LX + 95, y]], { dash: true }), 'Асинхронно: события, push, телеметрия');
row(badge(LX + 60, y, 'N'), 'Номер шага в сценарии ниже');
y += 14;
s += `<text x="${LX + 25}" y="${y}" font-size="26" font-weight="700" fill="#ffd34d">Как идут запросы</text>`; y += 40;
const steps = [
  ['1', 'Приложение шлёт HTTPS-запрос с access-токеном'],
  ['2', 'Nginx терминирует TLS и передаёт запрос в API'],
  ['3', 'Auth проверяет токен и запись в sessions'],
  ['', 'на каждом запросе: отзыв действует сразу'],
  ['4', 'Вход: LDAP bind; при продлении — статус учётки'],
  ['5', 'Sync worker читает БД МГЛУ (read-only),'],
  ['', 'разворачивает шаблоны и пишет в нашу БД'],
  ['6', 'Заметки и ДЗ создаются и хранятся в нашей БД'],
  ['7', 'Sync worker находит изменения: пара, оценка'],
  ['8', 'Notification шлёт push в FCM / APNs / Web Push'],
  ['9', 'Push приходит на устройство, идёт синхронизация'],
  ['10', 'Monitoring собирает метрики и трейсы бэкенда'],
  ['11', 'Schedule читает расписание и статус группы из БД;'],
  ['', 'данные устарели — ставит приоритетный синк'],
  ['12', 'Sync worker раз в час сверяет учётки с AD'],
];
steps.forEach(([n, t]) => {
  if (n) s += badge(LX + 45, y - 7, n);
  s += `<text x="${LX + 80}" y="${y}" font-size="19" fill="#fff">${esc(t)}</text>`; y += 34;
});
y += 12;
s += `<text x="${LX + 25}" y="${y}" font-size="22" font-weight="700" fill="#ffd34d">Токен доступа живёт 8 ч; истёк (401):</text>`; y += 30;
['Interceptor берёт refresh из Secure Storage,', 'тихо обновляет токен и повторяет запрос.', 'Нет сети — UI читает SQLite, синк в фоне.'].forEach(t => {
  s += `<text x="${LX + 25}" y="${y}" font-size="20" fill="#fff">${esc(t)}</text>`; y += 28;
});
y += 12;
s += `<text x="${LX + 25}" y="${y}" font-size="22" font-weight="700" fill="#ffd34d">Свежесть расписания:</text>`; y += 30;
['API отдаёт статус группы (never / ok / stale / failed)', 'и время синка: «не загрузили» ≠ «пар нет».', 'МГЛУ из запроса пользователя не опрашивается.'].forEach(t => {
  s += `<text x="${LX + 25}" y="${y}" font-size="20" fill="#fff">${esc(t)}</text>`; y += 28;
});

const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}" font-family="Arial, Helvetica, sans-serif">${s}</svg>`;
fs.writeFileSync(process.argv[2], svg);
(async () => {
  const b = await puppeteer.launch({ executablePath: 'C:/Program Files/Google/Chrome/Application/chrome.exe' });
  const p = await b.newPage(); await p.setViewport({ width: W, height: H });
  await p.setContent(`<body style="margin:0">${svg}</body>`);
  await p.screenshot({ path: process.argv[3] }); await b.close();
})();
