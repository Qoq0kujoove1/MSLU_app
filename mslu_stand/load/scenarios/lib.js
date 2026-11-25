// Общее для сценариев k6: адрес стенда, токены студентов из loadgen, запросы приложения.
import http from 'k6/http';
import { SharedArray } from 'k6/data';

export const BASE = __ENV.BASE || 'http://app:8000';
export const env = (k, d) => (__ENV[k] !== undefined && __ENV[k] !== '' ? __ENV[k] : d);

// [{t: access-токен, g: группа, l: логин}] — python -m app.loadgen data --tokens /load/data/tokens.json
export const users = new SharedArray('users', () => JSON.parse(open('../data/tokens.json')));
export const rnd = (n) => Math.floor(Math.random() * n);
export const pick = () => users[rnd(users.length)];
export const auth = (u, name) => ({ headers: { Authorization: `Bearer ${u.t}` }, tags: { name } });
export const summaryTrendStats = ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max', 'count'];

const json = { headers: { 'Content-Type': 'application/json' }, tags: { name: 'stand' } };
export const stand = (path, body) => http.post(`${BASE}${path}`, JSON.stringify(body || {}), json);
export const stats = (window) => http.get(`${BASE}/stand/load/stats?window=${window}`, { tags: { name: 'stand' } }).json();

// Открытие приложения: me, расписание (со since_version, если версия уже известна), уведомления.
// Одна итерация — один запрос, поэтому arrival rate сценария = запросов в секунду.
const versions = {};
export function appRequest(u) {
  const k = rnd(3);
  if (k === 0) return http.get(`${BASE}/api/v1/me`, auth(u, 'me'));
  if (k === 1) {
    const v = versions[u.l];
    const r = http.get(`${BASE}/api/v1/schedule${v ? `?since_version=${v}` : ''}`, auth(u, 'schedule'));
    if (r.status === 200) {
      const s = r.json('sync.schedule_version');
      if (s) versions[u.l] = s;
    }
    return r;
  }
  return http.get(`${BASE}/api/v1/notifications`, auth(u, 'notifications'));
}

// Пороги из раздела 10: p95 < 100 мс, ошибок < 0,5 %. Подметрики по запросам — чтобы видеть их в отчёте.
export const apiThresholds = {
  http_req_failed: ['rate<0.005'],
  'http_req_duration{name:me}': ['p(95)<100'],
  'http_req_duration{name:schedule}': ['p(95)<100'],
  'http_req_duration{name:notifications}': ['p(95)<100'],
};
