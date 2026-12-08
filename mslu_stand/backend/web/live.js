/* Живые данные для приложения студента на стенде.

   Скрипт вставляется после скрипта прототипа design/index.html (сборка: tools/build_app.py)
   и переопределяет его функции экранов. Данные приходят из API стенда, даты и время
   настоящие (с учётом часов стенда). Вёрстка, карта, экраны ошибок и пульт — из прототипа.
   Имена прототипа (tab, mode, sess, editC, online, view, B, KIND, chg, timeline, showPanel…)
   используются как есть, поэтому новые имена здесь начинаются с LV / lv. */

const LV={user:null,me:null,lessons:[],byDay:new Map(),sync:null,version:null,range:'',pending:false,
  exams:[],sessions:[],hwItems:[],docs:[],settings:null,notes:[],unread:0,lastNote:null,firstNotes:true,
  skew:0,lastOk:null,netDown:false,disabled:false,ready:false,flash:new Set(),day:null,
  n:0,busyReq:false,dirty:false,minute:'',certRefresh:null};
const LV_DEFAULT_USER='anna.ivanova@example.test';
const lvEsc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const lvStore={get(){try{return localStorage.getItem('mslu-user')}catch(_){return null}},
  set(v){try{localStorage.setItem('mslu-user',v)}catch(_){}}};
/* Вход: access-токен (8 часов) только в памяти, refresh — в хранилище. В приложении это
   Keychain/Keystore, на стенде localStorage. Пароль не хранится нигде. Без входа (стенд)
   студент выбирается параметром ?as= — сервер принимает его только в режиме стенда. */
const lvAuth={get(){try{return JSON.parse(localStorage.getItem('mslu-auth')||'null')}catch(_){return null}},
  set(v){try{v?localStorage.setItem('mslu-auth',JSON.stringify(v)):localStorage.removeItem('mslu-auth')}catch(_){}}};
let lvAccess=null,lvRefreshing=null;
const lvErr=(r,j)=>{const e=new Error(j.error?.message||('Ошибка '+r.status));e.code=j.error?.code;e.status=r.status;return e};
const lvJson=async r=>{try{return await r.json()}catch(_){return {}}};

function lvFetch(path,body){
  const h=body?{'Content-Type':'application/json'}:{};
  let url=path;
  if(lvAccess)h.Authorization='Bearer '+lvAccess;
  else if(!lvAuth.get())url+=(path.includes('?')?'&':'?')+'as='+encodeURIComponent(LV.user||'');
  return fetch(url,body?{method:'POST',headers:h,body:JSON.stringify(body)}:{cache:'no-store',headers:h});
}
// Одно продление на все запросы, которые ждут: второй запрос с тем же refresh сервер счёл бы кражей.
function lvRefresh(){
  return lvRefreshing||=(async()=>{try{
    const a=lvAuth.get();
    const r=await fetch('/api/v1/auth/refresh',{method:'POST',headers:{'Content-Type':'application/json'},
      body:JSON.stringify({refresh_token:a.refresh_token})});
    const j=await lvJson(r);
    if(r.ok){lvAccess=j.access_token;lvAuth.set({...a,refresh_token:j.refresh_token});return}
    if(r.status>=500)throw lvErr(r,j);   // сбой AD или сервера: токены целы, повторим позже
    lvAuth.set(null);lvAccess=null;      // сессия закрыта: пароль сменили, учётку отключили, refresh истёк
    const e=lvErr(r,j);e.ended=true;throw e;
  }finally{lvRefreshing=null}})();
}
// Запрос с произвольным телом и методом (аватар — байты картинки): тот же вход и продление токена.
async function lvRaw(path,{method='GET',body=null,type=null,headers={}}={}){
  if(!lvAccess&&lvAuth.get())await lvRefresh();
  const go=()=>{const h={...headers};let url=path;if(type)h['Content-Type']=type;
    if(lvAccess)h.Authorization='Bearer '+lvAccess;
    else if(!lvAuth.get())url+=(path.includes('?')?'&':'?')+'as='+encodeURIComponent(LV.user||'');
    return fetch(url,{method,headers:h,body,cache:'no-store'})};
  let r=await go();
  if(r.status===401&&lvAuth.get()&&(await lvJson(r.clone())).error?.code==='TOKEN_EXPIRED'){lvAccess=null;await lvRefresh();r=await go()}
  return r;
}
async function lvApi(path,body){
  if(!lvAccess&&lvAuth.get())await lvRefresh();
  let r=await lvFetch(path,body),j=await lvJson(r);
  if(r.status===401&&j.error?.code==='TOKEN_EXPIRED'&&lvAuth.get()){
    lvAccess=null;await lvRefresh();r=await lvFetch(path,body);j=await lvJson(r);
  }
  if(!r.ok){const e=lvErr(r,j);if(r.status===401&&lvAuth.get()){lvAuth.set(null);lvAccess=null;e.ended=true}throw e}
  return j;
}

/* ===== Даты: всё по Москве, «сейчас» — часы стенда ===== */
const LV_TZ='Europe/Moscow';
const lvFKey=new Intl.DateTimeFormat('sv-SE',{timeZone:LV_TZ});
const lvFHM=new Intl.DateTimeFormat('ru-RU',{timeZone:LV_TZ,hour:'2-digit',minute:'2-digit'});
const MONTHS=['января','февраля','марта','апреля','мая','июня','июля','августа','сентября','октября','ноября','декабря'];
const MONTHS_N=['Январь','Февраль','Март','Апрель','Май','Июнь','Июль','Август','Сентябрь','Октябрь','Ноябрь','Декабрь'];
const MONTHS_S=['янв','фев','мар','апр','мая','июн','июл','авг','сен','окт','ноя','дек'];
const nowMs=()=>Date.now()+LV.skew;
const keyOf=t=>lvFKey.format(new Date(t));
const hmOf=t=>lvFHM.format(new Date(t));
const todayKey=()=>keyOf(nowMs());
const kd=k=>new Date(k+'T12:00:00Z');
const addD=(k,n)=>{const d=kd(k);d.setUTCDate(d.getUTCDate()+n);return d.toISOString().slice(0,10)};
const wdI=k=>(kd(k).getUTCDay()+6)%7;
const monOf=k=>addD(k,-wdI(k));
const dnum=k=>+k.slice(8,10);
const mIdx=k=>+k.slice(5,7)-1;
const daysBetween=(a,b)=>Math.round((kd(b)-kd(a))/864e5);
const lastOfMonth=k=>addD(addD(k.slice(0,8)+'01',32).slice(0,8)+'01',-1);
const dayLabel=k=>`${WD[wdI(k)]}, ${dnum(k)} ${MONTHS[mIdx(k)]}`;
const shortDate=k=>`${WS[wdI(k)]}, ${dnum(k)} ${MONTHS[mIdx(k)]}`;
const ddmm=t=>{const k=keyOf(t);return k.slice(8,10)+'.'+k.slice(5,7)};
const rangeLbl=(a,b)=>mIdx(a)===mIdx(b)?`${dnum(a)}–${dnum(b)} ${MONTHS[mIdx(b)]}`:`${dnum(a)} ${MONTHS[mIdx(a)]} – ${dnum(b)} ${MONTHS[mIdx(b)]}`;
function acadWeek(k){
  // Осенний семестр с 1 сентября, весенний примерно с 9 февраля (уточнить по графику МГЛУ).
  const y=+k.slice(0,4),m=mIdx(k)+1;
  const start=m>=9?`${y}-09-01`:m===1?`${y-1}-09-01`:`${y}-02-09`;
  return Math.floor(daysBetween(monOf(start),monOf(k))/7)+1;
}
const ageText=s=>s==null?'—':s<60?`${Math.round(s)} с назад`:`${fmt(Math.round(s/60))} назад`;

/* ===== Пары из API → формат карточек прототипа ===== */
const BKEY={'Остоженка 36':'o36','Остоженка 38с1':'o381','Остоженка 38с2':'o382','Комсомольский пр.':'kp','Ростокино':'ros'};
const KMAP={lecture:'lec',seminar:'sem',practice:'prac',lab:'lab',exam:'exam',other:'sem'};
KIND.exam=['Экзамен','var(--bad)'];KIND_INFO.exam='Итоговая проверка по предмету.';
function bkey(name){if(!name)return '';const k=BKEY[name]||name;if(!B[k])B[k]=lvEsc(name);return k}
function lvLesson(a){
  const remote=a.online_url&&!a.room?1:0;
  const l={id:a.id,date:keyOf(a.starts_at),s:a.starts_at,en:a.ends_at,t:hmOf(a.starts_at),e:hmOf(a.ends_at),
    n:lvEsc(a.subject),nr:a.subject,k:KMAP[a.kind]||'sem',r:lvEsc(a.room||''),p:lvEsc(a.teacher||''),fl:a.floor,
    b:remote?'remote':bkey(a.building),remote,link:a.online_url?lvEsc(a.online_url.replace(/^https?:\/\//,'')):'',
    off:a.status==='cancelled'?1:0,g:a.subgroup?'подгруппа '+lvEsc(a.subgroup):''};
  const c=a.change;
  if(c&&c.old&&c.new&&!l.off){
    if(c.type==='moved'&&c.old.starts_at)l.wasT=keyOf(c.old.starts_at)===l.date?hmOf(c.old.starts_at):`${shortDate(keyOf(c.old.starts_at))}, ${hmOf(c.old.starts_at)}`;
    if(c.type==='replaced'){
      if(c.old.room!==c.new.room||c.old.building!==c.new.building){
        l.was=lvEsc(c.old.room||'онлайн');const ob=bkey(c.old.building);if(ob&&ob!==l.b)l.wasB=ob}
      if(c.old.teacher!==c.new.teacher)l.wasP=lvEsc(c.old.teacher||'не указан');
    }
  }
  return l;
}
const floorOf=l=>l.remote?'':l.fl?`${l.fl} этаж${l.b==='kp'?', учебный':''}`:(INFO[l.b]&&l.r?floorText(l.b,l.r):'');
const todayLessons=()=>LV.byDay.get(todayKey())||[];
function curNext(){
  const now=nowMs(),act=todayLessons().filter(l=>!l.off);
  return {cur:act.find(l=>new Date(l.s)<=now&&now<new Date(l.en)),nx:act.find(l=>new Date(l.s)>now)};
}
function hereBuilding(){return curNext().cur?.b||''}
function nextBuilding(){const {cur,nx}=curNext();return nx&&nx.b!==cur?.b?nx.b:''}
const placeOf=l=>l.remote?'дистанционно':B[l.b]||'';

/* ===== Шапки ===== */
const lvBell=()=>`<button class="iconbtn" id="bell" aria-label="Уведомления: ${LV.unread} новых">${ic('bell')}${LV.unread?`<span class="badge">${LV.unread}</span>`:''}</button>`;
const lvTop=(title,sub)=>`<div class="top"><div class="who"><div class="title">${title}${sub?`<small>${sub}</small>`:''}</div></div>${lvBell()}</div>`;
const lvGroupLine=()=>LV.me?`${lvEsc(LV.me.group.code)} · ${LV.me.group.course_year} курс`:'';
function hdr(sub){
  const n=LV.me?.display_name||'';
  return `<div class="top"><button class="avatar" data-go="me" aria-label="Открыть профиль"${avatarStyle()}>${avatarFace(lvEsc(n[0]||'?'))}</button>
  <div class="who"><div class="hello">Привет, ${lvEsc(n.split(' ')[0])}</div><div class="sub">${sub}</div></div>${lvBell()}</div>`;
}
function setClock(){$('#clock').textContent=hmOf(nowMs())}

/* ===== Главная ===== */
const hwDays=h=>h.due_at?daysBetween(todayKey(),keyOf(h.due_at)):99;
const shortSubj=s=>s.length>22?s.split(' ').slice(0,2).join(' ').replace(/[,(]$/,'')+'…':s;
/* Быстрые действия и аватар прототипа на живых данных: завтра — настоящая дата (воскресенье пропускаем),
   аватар — свой у каждого пользователя на этом устройстве. */
const lvTomorrow=()=>{let k=addD(todayKey(),1);if(wdI(k)===6)k=addD(k,1);return k};
const lvTomorrowWord=()=>lvTomorrow()===addD(todayKey(),1)?'Завтра':WD[wdI(lvTomorrow())];
openTomorrow=()=>{LV.day=lvTomorrow();mode='day';go('cal')};
avatarKey=()=>'avatar:'+(LV.user||'');
/* Аватар на сервере: на устройстве — только копия для показа без сети. Сервер сам перекодирует
   картинку в JPEG 256×256; копию берём с сервера, чтобы на всех устройствах было одно и то же. */
avatarWhere='Фото хранится в вашем профиле на сервере и видно только вам.';
const lvBlobUrl=b=>new Promise((ok,no)=>{const r=new FileReader();r.onload=()=>ok(r.result);r.onerror=no;r.readAsDataURL(b)});
async function lvAvatarSync(){
  const k=avatarKey(),tag=prefs.get(k+'-etag','');
  const r=await lvRaw('/api/v1/me/avatar',{headers:tag&&prefs.get(k,'')?{'If-None-Match':tag}:{}});
  if(r.status===304)return;
  if(r.status===404){if(prefs.get(k,'')){prefs.set(k,'');prefs.set(k+'-etag','');LV.dirty=true}return}
  if(!r.ok)return;
  prefs.set(k,await lvBlobUrl(await r.blob()));prefs.set(k+'-etag',r.headers.get('ETag')||'');LV.dirty=true;
}
saveAvatar=async url=>{
  const r=await lvRaw('/api/v1/me/avatar',{method:'PUT',body:await (await fetch(url)).blob(),type:'image/jpeg'});
  if(!r.ok)throw lvErr(r,await lvJson(r));
  prefs.set(avatarKey()+'-etag','');await lvAvatarSync();
};
dropAvatar=async()=>{
  const r=await lvRaw('/api/v1/me/avatar',{method:'DELETE'});
  if(!r.ok)throw lvErr(r,await lvJson(r));
  prefs.set(avatarKey(),'');prefs.set(avatarKey()+'-etag','');
};
function homeStudent(){
  const tk=todayKey(),now=nowMs(),les=todayLessons(),{cur,nx}=curNext();
  const par=acadWeek(tk)%2===0?'чётная':'нечётная',real=les.filter(l=>!l.off);
  // «Задания и экзамены»: два ближайших ДЗ текстом и ближайший экзамен — срочное видно сразу
  const active=LV.hwItems.filter(h=>!h.done).sort((a,b)=>hwDays(a)-hwDays(b));
  const hwRows=active.length?active.slice(0,2).map(h=>{const [b,bc]=dueBadge(hwDays(h));
      return hrow({i:'task',c:bc,t:lvEsc(h.subject),s:lvEsc(h.text),b,bc,go:'hw'})})
    :[hrow({i:'check',t:'Все задания сделаны',s:'Новые появятся здесь',go:'hw'})];
  const ex=LV.exams[0],exLeft=ex?daysBetween(tk,keyOf(ex.starts_at)):0;
  const exRow=ex?hrow({i:'chart',c:exLeft<=14?'bad':'warn',t:'Экзамен: '+lvEsc(shortSubj(ex.subject)),s:`${shortDate(keyOf(ex.starts_at))}, ${hmOf(new Date(ex.starts_at).getTime())}`,
      b:exLeft<=0?'сегодня':'через '+plural(exLeft,['день','дня','дней']),bc:exLeft<=14?'bad':'',go:'grades'})
    :hrow({i:'chart',t:'Экзамены не назначены',s:'Даты появятся, когда их утвердят',go:'grades'});
  const tasks=tasksBlock(hwRows,exRow)+(active.length>2?`<p class="ex-empty" style="margin:8px 2px 0">и ещё ${plural(active.length-2,['задание','задания','заданий'])}</p>`:'');
  const hero_=cur||nx;
  if(!hero_){
    const after=LV.lessons.find(l=>!l.off&&new Date(l.s)>now),done=real.length>0;
    return hdr(lvGroupLine())+todayLine(shortDate(tk),par,done?'пары закончились':'пар нет')+quickRow(after&&!after.remote?after.b:'',lvTomorrowWord())+`
    <div class="empty"><div class="ei">${ic(done?'check':'coffee')}</div><h2>${done?'На сегодня всё':'Пар сегодня нет'}</h2><p>${after
      ?`Ближайшая пара — ${after.date===addD(tk,1)?'завтра':shortDate(after.date)} в ${after.t}, ${placeOf(after)}.`
      :'В ближайшие недели занятий нет.'}</p><button class="chip" data-go="cal">Открыть расписание</button></div>${tasks}`;
  }
  const line=todayLine(shortDate(tk),par,`${plural(real.length,['пара','пары','пар'])} до ${real[real.length-1].e}`);
  const ch=chg(hero_),flag=ch.length?`<div class="flag">${ic(ch[0][1],'width:15px;height:15px')}${ch[0][2]||ch[0][0]}</div>`:'';
  const cls=(ch.length?' changed':'')+(LV.flash.has(hero_.id)?' flash':'');
  const room=hero_.remote
    ?`<div class="room"><b style="font-size:30px">Онлайн</b><span>ссылка на подключение<br>в карточке пары</span>${ic('chev')}</div>`
    :`<div class="room"><b>${hero_.r}</b><span>${B[hero_.b]||''}<br>аудитория${floorOf(hero_)?', '+floorOf(hero_):''}</span>${ic('chev')}</div>`;
  let hero;
  if(cur){
    const s=new Date(cur.s),e=new Date(cur.en),left=Math.max(1,Math.ceil((e-now)/60000)),pct=Math.round(Math.min(100,Math.max(0,(now-s)/(e-s)*100)));
    hero=`<div class="now live${cls}" data-l="${cur.id}" role="button" tabindex="0" aria-label="Идёт сейчас: ${cur.n}, осталось ${left} минут. Нажмите, чтобы открыть пару">
    <div class="nrow"><span class="tag"><i class="pulse"></i>Идёт сейчас</span><span class="remain"><b>${left}</b> мин осталось</span></div>
    <h2>${cur.n}</h2><div class="meta">${KIND[cur.k][0]} · ${cur.p}</div>${room}${flag}
    <div class="bar" role="progressbar" aria-valuenow="${pct}" aria-valuemin="0" aria-valuemax="100" aria-label="Прошло времени пары"><i style="width:${pct}%"></i></div>
    <div class="left"><span>${cur.t}</span><span>${cur.e}</span></div></div>`;
  }else{
    hero=`<div class="now next${cls}" data-l="${nx.id}" role="button" tabindex="0" aria-label="Следующая пара: ${nx.n}. Нажмите, чтобы открыть пару">
    <div class="nrow"><span class="tag">${ic('clock','width:14px;height:14px')}Следующая пара</span></div>
    <h2>Через ${fmt(Math.max(1,Math.ceil((new Date(nx.s)-now)/60000)))}</h2><div class="meta" style="font-size:16px;opacity:1;font-weight:600">${nx.n}</div><div class="meta">${KIND[nx.k][0]} · ${nx.p}</div>
    ${room}${flag}<div class="left" style="margin-top:14px"><span>Начало ${nx.t}</span><span>конец ${nx.e}</span></div></div>`;
  }
  const rest=les.filter(l=>l!==hero_&&new Date(l.s)>new Date(hero_.s)),restN=rest.filter(l=>!l.off).length;
  return hdr(lvGroupLine())+line+quickRow(hero_.remote?'':hero_.b,lvTomorrowWord())+hero+secHead('Дальше сегодня',restN?plural(restN,['пара','пары','пар']):'','cal','Расписание')
    +`<div class="tl">${rest.length?timeline(rest,tk,hero_):`<div class="wempty">Больше пар сегодня нет</div>`}</div>`+tasks;
}

/* ===== Расписание: день, неделя, месяц ===== */
function cal(){
  const tk=todayKey(),d=LV.day||tk,wn=acadWeek(d),even=wn%2===0,mon=monOf(d),on=k=>LV.byDay.get(k)||[];
  const head=lvTop('Расписание',`${LV.me?.semester||''} семестр · ${wn} неделя, ${even?'чётная':'нечётная'}`);
  const seg=`<div class="seg" role="tablist" style="margin:0 0 12px">${[['day','День'],['week','Неделя'],['month','Месяц']].map(([k,l])=>`<button role="tab" data-mode="${k}" aria-selected="${mode===k}">${l}</button>`).join('')}</div>`;
  const nav7=`<div class="wk"><button class="iconbtn sm" data-wk="-7" aria-label="Предыдущая неделя">${ic('back')}</button><span>${rangeLbl(mon,addD(mon,5))}</span><button class="iconbtn sm" data-wk="7" aria-label="Следующая неделя">${ic('chev')}</button></div>`;
  const dots=k=>Array.from({length:Math.min(on(k).filter(l=>!l.off).length,4)},()=>'<i></i>').join('');
  if(mode==='month'){
    const first=d.slice(0,8)+'01',last=lastOfMonth(d),cells=[];
    for(let i=0;i<wdI(first);i++)cells.push('<i></i>');
    for(let k=first;k<=last;k=addD(k,1))
      cells.push(`<button class="mc ${k===tk?'today':''} ${k===d?'sel':''}" data-md="${k}" aria-label="${dnum(k)} ${MONTHS[mIdx(k)]}, пар: ${on(k).filter(l=>!l.off).length}"><b>${dnum(k)}</b><span class="dots">${dots(k)}</span></button>`);
    return head+seg+`<div class="wk"><button class="iconbtn sm" data-mon="-1" aria-label="Предыдущий месяц">${ic('back')}</button><span>${MONTHS_N[mIdx(d)]} ${d.slice(0,4)}</span><button class="iconbtn sm" data-mon="1" aria-label="Следующий месяц">${ic('chev')}</button></div>
    <div class="mgrid">${WS.map(w=>`<em>${w}</em>`).join('')}${cells.join('')}</div><p class="mhint">Нажмите на число, чтобы открыть день.</p>`;
  }
  if(mode==='week'){
    let h='';
    for(let i=0;i<6;i++){const k=addD(mon,i),les=on(k);
      h+=`<div class="wsec"><div class="wh"><b>${WS[i]}, ${dnum(k)}</b>${k===tk?'<span class="chip" style="padding:2px 8px">сегодня</span>':''}</div>${les.length?`<div class="tl">${timeline(les,k)}</div>`:'<div class="wempty">Пар нет</div>'}</div>`}
    return head+seg+nav7+h;
  }
  const les=on(d);
  const strip=`<div class="week" role="tablist">${[0,1,2,3,4,5].map(i=>{const k=addD(mon,i);return `<button class="day ${k===tk?'today':''}" role="tab" data-dd="${k}" aria-selected="${k===d}"><span class="w">${WS[i]}</span><span class="d">${dnum(k)}</span><span class="dots">${dots(k)}</span></button>`}).join('')}</div>`;
  const body=les.length?timeline(les,d):`<div class="gap" style="margin:20px 0">${ic('coffee')}<div><b>Пар нет</b><br>${wdI(d)===6?'Выходной.':'Свободный день.'}</div></div>`;
  return head+seg+nav7+strip+`<div class="dayline"><span class="chip">${dayLabel(d)}</span>${[...new Set(les.filter(l=>!l.off).map(l=>l.b))].map(b=>`<span class="chip">${ic(b==='remote'?'link':'pin')}${b==='remote'?'Дистанционно':B[b]}</span>`).join('')}</div><div class="tl">${body}</div>`;
}

/* ===== Оценки: ближайшие экзамены и прошлые сессии ===== */
function grades(){
  const tk=todayKey();
  const ex=LV.exams.length?LV.exams.map(e=>{const k=keyOf(e.starts_at),left=daysBetween(tk,k);
    return `<div class="ex ${left<=14?'soon':''}"><div class="dt"><b>${dnum(k)}</b><span>${MONTHS_S[mIdx(k)]}, ${WS[wdI(k)].toLowerCase()}</span></div><div><div class="n">${lvEsc(e.subject)}${e.kind==='credit'?' · зачёт':''}</div><div class="p">${lvEsc(e.teacher||'')} · ${left===0?'сегодня':`через ${left} дн.`} · ${hmOf(e.starts_at)}${e.room?`, ${lvEsc(e.building)}, ауд. ${lvEsc(e.room)}`:''}</div></div></div>`}).join('')
    :'<p class="ex-empty">Даты экзаменов ещё не назначены.</p>';
  const ss=LV.sessions.slice(0,4);
  let past='<p class="ex-empty">Прошлых сессий пока нет.</p>';
  if(ss.length){
    const P=ss.find(s=>String(s.semester)===String(sess))||ss[0];sess=String(P.semester);
    past=`<div class="seg" style="margin:10px 0 14px">${ss.map(s=>`<button data-sess="${s.semester}" aria-pressed="${String(s.semester)===sess}">${s.semester} семестр</button>`).join('')}</div>
    <div class="grp" style="margin-top:0">${lvEsc(P.title)}</div>`+P.results.map(({subject,kind,mark})=>{const m=lvEsc(mark);
      return `<div class="res"><div><div class="n">${lvEsc(subject)}</div><div class="p">${lvEsc(kind)}</div></div><div class="mark ${m==='5'?'five':m==='зачёт'?'pass':m==='3'?'three':''}" aria-label="Оценка: ${m}">${m}</div></div>`}).join('');
  }
  return lvTop('Оценки',`${LV.me?.semester||''} семестр`)+`<div class="sec"><h3>Ближайшие экзамены</h3></div>${ex}
  <div class="sec" style="margin-bottom:0"><h3>Прошлые сессии</h3></div>${past}`;
}

/* ===== ДЗ ===== */
function lvDueWord(h){
  if(!h.due_at)return 'Без срока';
  const d=hwDays(h),k=keyOf(h.due_at),t=hmOf(h.due_at);
  return d<0?`Просрочено, ${dnum(k)} ${MONTHS[mIdx(k)]}`:d===0?`Сегодня, ${t}`:d===1?`Завтра, ${t}`:`${WS[wdI(k)]}, ${dnum(k)} ${MONTHS[mIdx(k)]}`;
}
function hw(){
  const L={red:['alert','red'],yel:['clock','yel'],grn:['clock','grn']},open=prefs.get('hw-done','')==='1';
  const act=LV.hwItems.filter(h=>!h.done).sort((a,b)=>hwDays(a)-hwDays(b)),done=LV.hwItems.filter(h=>h.done);
  const items=[...act,'bar',...(open?done:[])];   // выполненные — под строкой «Выполненные · N»
  return lvTop('Домашние задания',`Активных: ${act.length}`)+
  (LV.hwItems.length?items.map(h=>{if(h==='bar')return doneBar(done.length,open);const v=h.done?'grn':lvl(Math.max(0,hwDays(h)));
    return `<div class="hw ${h.done?'done':''}"><button class="check" data-hw="${lvEsc(h.id)}" role="checkbox" aria-checked="${!!h.done}" aria-label="Выполнено: ${lvEsc(h.subject)}">${ic('check')}</button>
    <div><div class="n">${lvEsc(h.subject)}</div><div class="d">${lvEsc(h.text)}</div><div class="f"><span class="due ${L[v][1]}">${ic(L[v][0])}${lvDueWord(h)}</span><span class="att">${lvEsc(h.author)}</span></div></div></div>`}).join('')
   :'<p class="ex-empty">Заданий нет.</p>')+`<button class="fab" id="addHw">${ic('plus')}Добавить</button>`;
}

/* ===== Профиль ===== */
const LV_SETTINGS=[['Замены и отмены','schedule_changes'],['Новые оценки','new_grades'],['Дедлайны ДЗ','homework_updates'],['Объявления','announcements']];
function me(){
  const m=LV.me||{group:{}},c=m.contacts||{},S=LV.settings||{};
  const row=(i,t,attr)=>`<button ${attr}><span style="display:flex;gap:12px;align-items:center">${ic(i)}${t}</span>${ic('chev','color:var(--ink-3);width:18px;height:18px')}</button>`;
  const contactsBlock=editC
   ?`<div class="card pad"><label class="fld"><span>Телефон</span><input id="cPhone" value="${lvEsc(c.phone)}" inputmode="tel"></label><label class="fld"><span>Почта</span><input id="cMail" value="${lvEsc(c.email)}" inputmode="email"></label><p class="err" id="cErr" role="alert"></p><div class="btnrow"><button class="btn" id="cSave">Сохранить</button><button class="btn ghost" id="cCancel">Отмена</button></div></div>`
   :`<div class="list"><div class="kv">${ic('phone')}<div><span>Телефон</span><b>${lvEsc(c.phone||'не указан')}</b></div></div><div class="kv">${ic('mail')}<div><span>Почта</span><b>${lvEsc(c.email)}</b></div></div></div>`;
  return `<div class="top"><div class="who"><div class="title">Профиль</div></div></div>
  <div class="prof">${avatarEdit(lvEsc((m.display_name||'?')[0]))}<div><b>${lvEsc(m.display_name)}</b><span>${lvEsc(m.group.code)} · ${m.group.course_year} курс<br>${lvEsc(m.group.program)}</span></div></div>
  <div class="list">${row('map','Карта корпусов','data-map')}${row('doc','Справка об обучении','data-cert')}</div>
  <div class="sec"><h3>Контакты</h3>${editC?'':`<button id="cEdit">Изменить</button>`}</div>${contactsBlock}
  <div class="sec"><h3>Уведомления</h3></div>
  <div class="list">${LV_SETTINGS.map(([l,k])=>`<button role="switch" aria-checked="${!!S[k]}" data-sw="${k}">${l}<span class="sw"></span></button>`).join('')}</div>
  ${prefsBlock()}
  <div class="sec"><h3>Безопасность</h3></div>
  <div class="list">${row('lock','Сменить пароль на сайте МГЛУ','data-pwd')}<button style="color:var(--bad);font-weight:600" id="logout"><span style="display:flex;gap:12px;align-items:center">${ic('logout')}Выйти на этом устройстве</span></button></div>
  <p class="hint" style="padding:8px 4px 0">Пароль общий с учётной записью МГЛУ и меняется только на сайте вуза.</p>`;
}

/* ===== Уведомления ===== */
function lvNoteIcon(n){
  const t=n.title||'';
  if(n.notification_type==='document'||n.type==='document')return ['doc','--blue'];
  if(/отмен/i.test(t))return ['off','--bad'];
  if(/возвращ|состоится|новая/i.test(t))return ['check','--ok'];
  if(/экзамен/i.test(t))return ['cal','--ok'];
  if(/перенос/i.test(t))return ['clock','--sem'];
  return ['swap','--warn'];
}
const lvNoteTime=n=>new Date(n.created_at).getTime()+LV.skew;
function sheet(){
  const tk=todayKey();let g='',html=sheetHead();
  if(!LV.notes.length)html+='<p class="ex-empty" style="padding:8px 2px">Пока пусто. Уведомления приходят, когда в расписании что-то меняется.</p>';
  LV.notes.forEach(n=>{
    const k=keyOf(lvNoteTime(n)),grp=k===tk?'Сегодня':k===addD(tk,-1)?'Вчера':shortDate(k);
    if(grp!==g){g=grp;html+=`<div class="grp">${g}</div>`}
    const [i,c]=lvNoteIcon(n);
    html+=`<div class="nt ${n.is_read?'':'unread'}" style="--c:var(${c});--c-soft:color-mix(in srgb,var(${c}) 14%,transparent)"><div class="ic">${ic(i)}</div><div><div class="n">${lvEsc(n.title)}</div><div class="d">${lvEsc(n.body)}</div></div><time>${hmOf(lvNoteTime(n))}</time></div>`;
  });
  $('#sheet').innerHTML=html;
}
function lvOpenSheet(){
  sheet();$('#phone').classList.add('open');
  if(!LV.unread)return;
  lvApi('/api/v1/notifications/read',{}).then(()=>{LV.unread=0;LV.notes.forEach(n=>n.is_read=true);lvRefreshView()}).catch(()=>{});
}
let lvPushT;
function lvShowPush(n){
  let p=$('#push');
  if(!p){p=document.createElement('button');p.className='push';p.id='push';$('#phone').appendChild(p);p.onclick=()=>{p.classList.remove('on');lvOpenSheet()}}
  p.innerHTML=`<span class="lg"><svg viewBox="0 0 64 64"><path d="M16 46V20l16 16 16-16v26"/></svg></span><span><span class="a"><span>MSLU App</span><span>сейчас</span></span><div class="n">${lvEsc(n.title)}</div><div class="d">${lvEsc(n.body)}</div></span>`;
  p.classList.add('on');clearTimeout(lvPushT);lvPushT=setTimeout(()=>p.classList.remove('on'),7000);
}

/* ===== Карточка пары ===== */
function openLesson(id,from){
  const l=LV.lessons.find(x=>x.id===id);if(!l){showState('gone');return}
  const [kn,kc]=KIND[l.k]||KIND.sem,dur=gapMin(l.t,l.e),now=nowMs(),tk=todayKey(),info=INFO[l.b];
  const isNow=!l.off&&new Date(l.s)<=now&&now<new Date(l.en);
  const when=isNow?`<b>Идёт сейчас</b> · осталось ${Math.ceil((new Date(l.en)-now)/60000)} мин`:l.date===tk?`<b>Сегодня</b>, ${dnum(tk)} ${MONTHS[mIdx(tk)]}`:dayLabel(l.date);
  const ch=chg(l),fl=floorOf(l);
  showPanel('Пара',`<span class="dtype" style="--c:${kc}"><i></i>${kn}</span><h2>${l.n}</h2><div class="dwhen">${when}</div>
  ${ch.map(c=>`<div class="dalert ${l.off?'bad':''}">${ic(c[1])}<div>${c[0]}</div></div>`).join('')}
  ${l.remote||l.off?'':routeBlock(l.b)}
  <div class="dcard">
   ${drow('clock','Время',`${l.t}–${l.e}`,fmt(dur))}
   ${l.remote?drow('link','Место','Дистанционно','Подключение по ссылке ниже'):drow('pin','Аудитория и место',`Аудитория ${l.r}`,`${B[l.b]||''}${fl?', '+fl:''}`)}
   ${!l.remote&&info?entryRow(l.b):''}
   ${drow('user','Преподаватель',l.p||'не указан')}
   ${drow('task','Тип занятия',kn,KIND_INFO[l.k])}
   ${l.g?drow('users','Группы',l.g):''}
   ${l.link?`<div class="drow"><div class="di">${ic('link')}</div><div><div class="dk">Ссылка на подключение</div><div class="dv" style="font-size:16px;word-break:break-all">${l.link}</div><button class="btn sm" data-toast="Открываем занятие в браузере">Подключиться</button></div></div>`:''}
  </div>`,
  'Карточка пары: всё, что нужно, чтобы дойти и не опоздать.',
  ['<b>Данные живые:</b> карточка собрана из нашей БД, куда их положил Sync worker.','Замена аудитории, преподавателя, перенос и отмена написаны вверху.','<b>Вход в корпус</b> — кнопка на карту корпусов, открытую на этом здании.','Дистанционные занятия вместо аудитории показывают ссылку и кнопку «Подключиться».'],
  from,d=>{d.querySelectorAll('[data-toast]').forEach(b=>b.onclick=()=>toast(b.dataset.toast));bindRoute(d);bindEntry(d,()=>openLesson(id,from))});
}

/* ===== Карта корпусов: та же, что в прототипе, пары — сегодняшние ===== */
function mapView(){
  const z=zoneOf(mapB),les=todayLessons().filter(l=>l.b===mapB&&!l.off),I2=INFO[mapB],ph=PHOTOS[mapB]||[],tk=todayKey();
  return `<div class="seg" style="margin:0 0 12px">${Object.keys(ZONES).map(k=>`<button data-mz="${k}" aria-pressed="${k===z}">${ZONES[k].t}</button>`).join('')}</div>
  <div class="map">${zoneSVG(z)}${legendHTML(z)}</div>
  <div class="bcard">
   <div class="bhead"><div><h3>${B[mapB]}</h3><p>${I2.addr}</p></div>${les.length?`<span class="chip">${ic('clock')}${les.length} ${les.length===1?'пара':les.length<5?'пары':'пар'} сегодня</span>`:''}</div>
   ${fact('door','Вход',I2.entrance,'key')}
   ${I2.landmark?fact('pin','Ориентир',I2.landmark):''}
   ${fact('layers','Этажи и аудитории',I2.floors)}
   ${les.length?`<div class="here"><span>Сегодня здесь</span>${les.map(l=>`<button class="bl2" data-l="${l.id}" data-date="${tk}"><b>${l.t}</b><span>${l.n}<small>Ауд. ${l.r} · ${KIND[l.k][0]}</small></span>${ic('chev')}</button>`).join('')}</div>`:''}
  </div>
  <div class="sec" style="margin:22px 2px 10px"><h3>Как добраться</h3></div>
  <div class="bcard">
   ${I2.how.map(h=>`<div class="how"><div class="hb">${ic(h.i)}</div><div><b>${h.t}</b><span>${h.d}</span></div></div>`).join('')}
   <div class="callout">${ic('info')}<div>${I2.note}</div></div>
  </div>
  ${ph.length?`<div class="sec" style="margin:22px 2px 10px"><h3>Как найти</h3></div><div class="photos" data-noswipe>${ph.map(([cap,src])=>`<figure><img src="${src}" alt="${cap}" loading="lazy"><figcaption>${cap}</figcaption></figure>`).join('')}</div><p class="mhint" style="margin-top:0">Снимки Яндекс Карт, для внутреннего макета.</p>`:''}`;
}

/* ===== Справка, новое ДЗ ===== */
function openCert(from){
  // Форма и список — из прототипа (certForm, certList). Статуса и PDF нет: справку выдаёт МГЛУ.
  let p=CERT_KINDS[0],n=1;
  const items=()=>LV.docs.map(c=>({t:lvEsc(c.type),d:ddmm(c.created_at),n:c.copies,to:lvEsc(c.destination||'')}));
  const body=()=>certForm(p,n)+certList(items());
  showPanel('Справка об обучении',`<div id="cbody">${body()}</div>`,'Справка об обучении: единственное, что приложение отправляет в МГЛУ.',
   ['Вид, куда и количество — и «Отправить заявку».','Sync worker передаёт заявку в МГЛУ (на стенде — в mslu_fake.document_requests).','Статуса и PDF нет: справку готовит и выдаёт вуз.'],from,function bind(d){
    const b=d.querySelector('#cbody');
    LV.certRefresh=()=>{if(!document.contains(b)||!$('#detail').classList.contains('on')){LV.certRefresh=null;return}b.innerHTML=body();bind(d)};
    b.querySelectorAll('[data-p]').forEach(x=>x.onclick=()=>{p=x.dataset.p;b.querySelectorAll('[data-p]').forEach(y=>y.setAttribute('aria-pressed',y===x))});
    b.querySelectorAll('[data-n]').forEach(x=>x.onclick=()=>{n=+x.dataset.n;b.querySelectorAll('[data-n]').forEach(y=>y.setAttribute('aria-pressed',y===x))});
    b.querySelector('#cOrder').onclick=async e=>{
      e.currentTarget.disabled=true;
      try{LV.docs=(await lvApi('/api/v1/documents',{type:p,copies:n,destination:b.querySelector('#cTo').value.trim()})).items;toast('Заявка отправлена в МГЛУ')}
      catch(err){toast(err.message)}
      b.innerHTML=body();bind(d);
    };
  });
}
function openAddHw(from){
  const subjects=[...new Set(LV.lessons.map(l=>l.nr))].sort();
  let subj=subjects[0]||'',days=1;
  const dueChips=[[0,'Сегодня'],[1,'Завтра'],[3,'Через 3 дня'],[7,'Через неделю']];
  const prev=()=>{const v=lvl(days),L={red:['alert','red','Срочно'],yel:['clock','yel','Скоро'],grn:['clock','grn','Есть время']}[v];
    return `<span class="due ${L[1]}">${ic(L[0])}${lvDueWord({due_at:addD(todayKey(),days)+'T23:59:00+03:00'})} · ${L[2]}</span>`};
  showPanel('Новое ДЗ',`<div class="card pad"><label class="fld"><span>Предмет</span><select id="hS">${subjects.map(s=>`<option>${lvEsc(s)}</option>`).join('')}</select></label>
  <label class="fld"><span>Что нужно сделать</span><input id="hT" placeholder="Например, реферат по теме 5"></label>
  <div class="fld"><span>Срок</span><div class="chips">${dueChips.map(([d,l])=>`<button class="pick" data-d="${d}" aria-pressed="${d===1}">${l}</button>`).join('')}</div></div>
  <div id="hPrev" style="margin:4px 0 14px">${prev()}</div><p class="err" id="herr" role="alert"></p><button class="btn" id="hAdd">Добавить</button></div>`,
  'Заметка для себя: предмет, задание и срок. Хранится в нашей БД (таблица notes).',['Цвет срока виден сразу при выборе.','Преподаватель ставит ДЗ группе только в версии после MVP.'],from,d=>{
    d.querySelector('#hS').onchange=e=>subj=e.target.value;
    d.querySelectorAll('[data-d]').forEach(b=>b.onclick=()=>{days=+b.dataset.d;d.querySelectorAll('[data-d]').forEach(y=>y.setAttribute('aria-pressed',y===b));d.querySelector('#hPrev').innerHTML=prev()});
    d.querySelector('#hAdd').onclick=async()=>{
      const text=d.querySelector('#hT').value.trim();
      if(!text){d.querySelector('#herr').textContent='Напишите, что нужно сделать.';return}
      try{await lvApi('/api/v1/homework',{subject:subj,text,days});LV.hwItems=(await lvApi('/api/v1/homework')).items;closePanel();render();toast('Добавлено в ДЗ')}
      catch(e){d.querySelector('#herr').textContent=e.message}
    };
  });
}

/* ===== Вход и выход ===== */
function loginView(showErr,note){
  const bad=showErr===true,L=$('#login'),last=(lvStore.get()||'').replace(/^-/,'')||LV_DEFAULT_USER;
  L.innerHTML=`<div class="lg2">
   <div class="brand">${LOGO}<b>MSLU App</b></div>
   <h1>Вход</h1><p class="lsub">Используйте учётную запись МГЛУ</p>
   <label class="fld ${bad?'bad':''}"><span>Логин</span><input id="ll" autocomplete="username" autocapitalize="none" value="${lvEsc(last.split('@')[0])}"></label>
   <label class="fld ${bad?'bad':''}"><span>Пароль</span><div class="pwbox"><input id="lp" type="password" autocomplete="current-password" value="mslu2026"><button class="eye" id="eye" type="button" aria-label="Показать пароль">${ic('eye')}</button></div></label>
   <p class="lerr" id="lerr" role="alert">${bad?BAD_CREDS:lvEsc(note||'')}</p>
   <button class="btn" id="lgo">Войти</button>
   <details class="help"><summary>Не получается войти?</summary><p>На стенде вход проверяет имитация AD вуза. Логин — почта студента до @: anna.ivanova, elena.smirnova, maksim.petrov, sofia.volkova… Пароль у всех mslu2026.</p></details>
   <p class="lfoot">Сессия действует до 30 дней, повторно входить не придётся.</p></div>`;
  const fail=m=>{$('#lerr').textContent=m;L.querySelectorAll('.fld').forEach(f=>f.classList.toggle('bad',!!m));if(m){const f=L.querySelector('.lg2');f.classList.remove('shake');void f.offsetWidth;f.classList.add('shake')}};
  $('#eye').onclick=()=>{const i=$('#lp'),s=i.type==='password';i.type=s?'text':'password';$('#eye').innerHTML=ic(s?'eyeoff':'eye');$('#eye').setAttribute('aria-label',s?'Скрыть пароль':'Показать пароль')};
  ['#ll','#lp'].forEach(s=>$(s).oninput=()=>{if($('#lerr').textContent){$('#lerr').textContent='';L.querySelectorAll('.fld').forEach(f=>f.classList.remove('bad'))}});
  $('#lgo').onclick=async()=>{
    if(!$('#ll').value||!$('#lp').value){fail('Введите логин и пароль.');return}
    if(!online){fail('Нет сети. Для входа нужен интернет.');return}
    const b=$('#lgo');b.disabled=true;b.innerHTML='<i class="spin2"></i>Входим…';
    try{
      const r=await fetch('/api/v1/auth/login',{method:'POST',headers:{'Content-Type':'application/json'},
        body:JSON.stringify({login:$('#ll').value,password:$('#lp').value,device_id:lvDevice(),device_name:'Стенд, браузер'})});
      const j=await lvJson(r);if(!r.ok)throw lvErr(r,j);
      $('#lp').value='';enter(j.user.email,j.user.display_name,j);
    }
    catch(e){b.disabled=false;b.textContent='Войти';fail(e.code==='ACCOUNT_DISABLED'?'Аккаунт отключён. Обратитесь в деканат.':e.status?e.message:'Сервер не отвечает. Попробуйте ещё раз.')}
  };
}
function lvReset(user){
  Object.assign(LV,{user,me:null,lessons:[],byDay:new Map(),sync:null,version:null,range:'',pending:false,exams:[],sessions:[],
    hwItems:[],docs:[],settings:null,notes:[],unread:0,lastNote:null,firstNotes:true,ready:false,disabled:false,day:null,n:0});
}
function lvDevice(){   // постоянный id устройства: повторный вход с него заменяет прежнюю сессию
  try{let id=localStorage.getItem('mslu-device');if(!id){id=crypto.randomUUID();localStorage.setItem('mslu-device',id)}return id}
  catch(_){return null}
}
/* Push: устройство регистрируется для студента (POST /api/v1/devices). На стенде вместо подписки
   Web Push — токен «stand:…»: его «доставляет» FakeSender в Sync worker, а уведомление телефон
   по-прежнему забирает опросом. В приложении здесь будет токен FCM, APNs или подписка браузера. */
function lvRegisterPush(){
  const id=lvDevice();if(!id)return;
  lvApi('/api/v1/devices',{platform:'web',token:'stand:'+id,device_id:id}).catch(()=>{});
}
function enter(email,name,tokens){
  if(tokens){lvAccess=tokens.access_token;lvAuth.set({email,refresh_token:tokens.refresh_token})}
  lvReset(email);lvStore.set(email);hideState();$('#login').classList.remove('on');setSel('app');
  tab='home';editC=false;loadingMode=true;render();sheet();lvTick();
  if(name)toast('С возвращением, '+name.split(' ')[0]);
}
function lvLogout(note){
  const a=lvAuth.get();
  if(a&&typeof note!=='string'){   // «Выйти»: сервер удаляет сессию этого устройства
    const h={'Content-Type':'application/json'};if(lvAccess)h.Authorization='Bearer '+lvAccess;
    fetch('/api/v1/auth/logout',{method:'POST',headers:h,body:JSON.stringify({refresh_token:a.refresh_token})}).catch(()=>{});
  }
  lvAuth.set(null);lvAccess=null;
  lvStore.set('-');lvReset(null);closePanel();$('#phone').classList.remove('open');
  $('#login').classList.add('on');setSel('login');loginView(false,typeof note==='string'?note:'');
}

/* ===== Переходы между экранами =====
   Раздел → раздел: старый экран сразу убирается, новый въезжает со стороны раздела,
   блоки появляются лесенкой. Подложка в нижней панели переезжает к новому разделу.
   Внутри раздела (день, неделя, семестр) содержимое въезжает со стороны листания. */
const LV_EASE='cubic-bezier(.2,.8,.2,1)';
const LV_STILL='top,seg,wk,week';   // шапка и переключатели при листании не двигаются
function lvStagger(dir,skipStill){
  if(reduce.matches)return [];
  return [...view.children].filter(el=>!(skipStill&&LV_STILL.split(',').some(c=>el.classList.contains(c)))).slice(0,9)
    .map((el,i)=>el.animate([{opacity:0,transform:`translate(${dir*22}px,${dir?0:10}px)`},{opacity:1,transform:'none'}],
      {duration:300,delay:20+i*26,easing:LV_EASE,fill:'backwards'}));
}
// busy прототипа не ставим: иначе нажатия во время анимации терялись. Новый переход прерывает текущий.
// Старый раздел исчезает сразу, новый проявляется: два раздела одновременно на экране не видны.
let lvSwap=null;
function swap(update,dir){
  if(lvSwap){lvSwap.forEach(a=>a.cancel());lvSwap=null}
  update();
  if(reduce.matches)return;
  const me=[view.animate([{opacity:0,transform:`translateX(${dir*24}px)`},{opacity:1,transform:'none'}],{duration:260,easing:LV_EASE}),...lvStagger(dir*0.6)];
  lvSwap=me;me[0].finished.catch(()=>{}).then(()=>{if(lvSwap===me)lvSwap=null});
}
let lvSoftAnims=[];
// Листание внутри раздела: въезжает всё, начиная с первого изменившегося блока (семестр в «Оценках» —
// все оценки, а не только верхние), одинаково и по очереди; то, что выше (экзамены, шапка), стоит на месте.
function soft(update,dir){
  const before=[...view.children].map(e=>e.outerHTML);
  const st=view.scrollTop;update();view.scrollTop=st;
  if(reduce.matches)return;
  lvSoftAnims.forEach(a=>a.cancel());
  const still=LV_STILL.split(',');
  const kids=[...view.children],first=kids.findIndex((el,i)=>before[i]!==el.outerHTML&&!still.some(c=>el.classList.contains(c)));
  const changed=first<0?[]:kids.slice(first).filter(el=>!still.some(c=>el.classList.contains(c)));
  lvSoftAnims=changed.map((el,i)=>el.animate([{opacity:0,transform:`translate(${(dir||0)*22}px,${dir?0:8}px)`},{opacity:1,transform:'none'}],
    {duration:300,delay:20+Math.min(i,10)*24,easing:LV_EASE,fill:'backwards'}));
}
function renderNav(){
  if(!nav.querySelector('.navpill')){
    nav.innerHTML='<i class="navpill" aria-hidden="true"></i>'+NAV.map(([id,l,i])=>`<button data-t="${id}">${ic(i)}<span>${l}</span></button>`).join('');
    nav.classList.add('has-pill');
    nav.querySelectorAll('button').forEach(b=>b.onclick=()=>{if(lvNavDragged){lvNavDragged=false;return}go(b.dataset.t)});
    lvNavDrag();
  }
  nav.querySelectorAll('button').forEach(b=>{if(b.dataset.t===tab)b.setAttribute('aria-current','page');else b.removeAttribute('aria-current')});
  lvMovePill();
}
/* Подсветка раздела — «жидкая капля»: перетекает к новому разделу, в пути вытягивается тем сильнее,
   чем дальше лететь, и с пружинкой встаёт на место. */
let lvPillX=null,lvPillAnim=null,lvNavDragged=false;
function lvMovePill(instant,fromX){
  const pill=nav.querySelector('.navpill'),b=nav.querySelector(`button[data-t="${tab}"]`);
  if(!pill||!b)return;
  if(!b.offsetWidth){requestAnimationFrame(()=>lvMovePill(true));return}
  const x=b.offsetLeft,prev=fromX??lvPillX;lvPillX=x;
  pill.style.width=b.offsetWidth+'px';pill.style.transform=`translateX(${x}px)`;
  if(prev===x&&!instant)return;   // повторная отрисовка того же раздела: летящую каплю не трогаем
  if(lvPillAnim)lvPillAnim.cancel();
  if(instant||prev==null||reduce.matches)return;
  const d=Math.abs(x-prev),s=1+Math.min(.45,d/420);
  lvPillAnim=pill.animate([
    {transform:`translateX(${prev}px) scale(1,1)`},
    {transform:`translateX(${prev+(x-prev)*.55}px) scale(${s},${1/Math.sqrt(s)})`,offset:.42},
    {transform:`translateX(${x+(x-prev)*.04}px) scale(.94,1.06)`,offset:.72},
    {transform:`translateX(${x}px) scale(1.02,.98)`,offset:.88},
    {transform:`translateX(${x}px) scale(1,1)`}],{duration:560,easing:'cubic-bezier(.25,.8,.25,1)'});
}
/* Как в Telegram: зажать меню и вести пальцем — капля превращается в линзу и едет за пальцем,
   раздел под ней подсвечивается; отпустили — открывается он. Просто нажатие работает как раньше. */
function lvNavDrag(){
  let x0=null,on=false,last=null;
  const pill=()=>nav.querySelector('.navpill'),btns=()=>[...nav.querySelectorAll('button')];
  const under=x=>btns().reduce((a,b)=>Math.abs(b.offsetLeft+b.offsetWidth/2-x)<Math.abs(a.offsetLeft+a.offsetWidth/2-x)?b:a);
  nav.addEventListener('pointerdown',e=>{if(e.button>0)return;x0=e.clientX;on=false;last=null});
  nav.addEventListener('pointermove',e=>{
    if(x0===null)return;
    if(!on){if(Math.abs(e.clientX-x0)<8)return;on=true;nav.classList.add('lens');try{nav.setPointerCapture(e.pointerId)}catch(_){}if(lvPillAnim)lvPillAnim.cancel()}
    const r=nav.getBoundingClientRect(),p=pill(),w=p.offsetWidth,s=r.width/nav.offsetWidth||1;
    const cx=(e.clientX-r.left)/s,x=Math.max(4,Math.min(nav.clientWidth-w-4,cx-w/2));
    p.style.transform=`translateX(${x}px) scale(1.14,1.22)`;lvPillX=x;
    const b=under(cx);if(b!==last){last=b;btns().forEach(z=>z.toggleAttribute('data-hover',z===b));haptic()}
  });
  const end=()=>{
    if(x0===null)return;x0=null;if(!on)return;
    on=false;lvNavDragged=true;setTimeout(()=>{lvNavDragged=false},350);
    nav.classList.remove('lens');btns().forEach(z=>z.removeAttribute('data-hover'));
    const from=lvPillX;
    if(last&&last.dataset.t!==tab)go(last.dataset.t);
    lvMovePill(false,from);
  };
  nav.addEventListener('pointerup',end);nav.addEventListener('pointercancel',end);
}
// размер окна меняется и посреди жеста (Safari прячет адресную строку): ведомую пальцем линзу не трогаем
addEventListener('resize',()=>{if(!nav.classList.contains('lens'))lvMovePill(true)});
// Панель «Подробности»: накрывает экран (CSS прототипа). Экран под ней сдвинут и затемнён — его видно,
// только пока панель тянут назад, и после закрытия он мягко возвращается на место.
new MutationObserver(()=>{
  const on=$('#detail').classList.contains('on');
  $('#phone').classList.toggle('panel-on',on);
}).observe($('#detail'),{attributes:true,attributeFilter:['class']});

// У 38с2 на плане Остоженки не было места для плашки «Вы здесь / Дальше»: свободная полоса под зданием.
if(GEO_OST.o382&&!GEO_OST.o382.pill)GEO_OST.o382.pill=[131,63];

/* ===== Рендер и обработчики ===== */
const LV_VIEWS={home:homeStudent,cal,grades,hw,me};
function render(){
  renderNav();setClock();syncPult&&syncPult();
  view.innerHTML=loadingMode?skeletonHTML():LV_VIEWS[tab]();
  view.scrollTop=0;setNotes(tab);lvBind();
}
function lvRefreshView(changed){
  // фоновое обновление: без прокрутки, не трогаем, пока человек что-то вводит.
  // Пришли новые данные (changed) — мягко проявляются только изменившиеся блоки; смена минуты — без анимации.
  if(busy||lvSwap||curState!=='app'||$('#login').classList.contains('on'))return;
  const a=document.activeElement;if(editC||(a&&view.contains(a)&&a.matches('input,select,textarea')))return;
  const before=changed?[...view.children].map(e=>e.outerHTML):null;
  const st=view.scrollTop;view.innerHTML=loadingMode?skeletonHTML():LV_VIEWS[tab]();view.scrollTop=st;lvBind();setClock();
  if(before&&!reduce.matches)[...view.children].forEach((el,i)=>{
    if(before[i]!==undefined&&before[i]!==el.outerHTML)
      el.animate([{opacity:.35,transform:'translateY(4px)'},{opacity:1,transform:'none'}],{duration:340,easing:LV_EASE});
  });
}
/* Жесты прототипа на живых данных: обновить — настоящий запрос, свайп — настоящие даты. */
refreshData=async()=>{
  LV.n=0;await lvTick();
  toast(LV.netDown||!online?`Нет связи: показываем данные на ${LV.lastOk?hmOf(LV.lastOk):'—'}`:'Обновлено в '+hmOf(nowMs()));
};
function lvCalTarget(dir){
  const d=LV.day||todayKey();
  if(mode==='month'){const f=d.slice(0,8)+'01';return dir<0?addD(f,-1).slice(0,8)+'01':addD(lastOfMonth(d),1)}
  let k=addD(d,dir*(mode==='week'?7:1));
  if(mode==='day'&&wdI(k)===6)k=addD(k,dir);   // воскресенье пропускаем: пар нет
  return k;
}
calCanPage=()=>true;
calLabel=dir=>{const k=lvCalTarget(dir);
  if(mode==='month')return MONTHS_N[mIdx(k)];
  return mode==='week'?'Неделя с '+dnum(addD(k,-wdI(k)))+' '+MONTHS[mIdx(k)]:shortDate(k)};
function calShift(dir){
  const k=lvCalTarget(dir);
  soft(()=>{LV.day=k;render();lvTick()},dir);
}
function lvBind(){
  const on=(sel,fn)=>view.querySelectorAll(sel).forEach(fn),q=id=>view.querySelector(id);
  on('[data-go]',b=>b.onclick=()=>go(b.dataset.go));
  const MODES=['day','week','month'];
  on('[data-sess]',b=>b.onclick=()=>{const s=b.dataset.sess;if(s!==sess)soft(()=>{sess=s;render()},+s<+sess?1:-1)});
  on('[data-mode]',b=>b.onclick=()=>{const m=b.dataset.mode;if(m!==mode)soft(()=>{mode=m;render()},MODES.indexOf(m)>MODES.indexOf(mode)?1:-1)});
  on('[data-dd]',b=>b.onclick=()=>{const k=b.dataset.dd,cur=LV.day||todayKey();if(k!==cur)soft(()=>{LV.day=k;render();lvTick()},k>cur?1:-1)});
  on('[data-wk]',b=>b.onclick=()=>soft(()=>{LV.day=addD(LV.day||todayKey(),+b.dataset.wk);render();lvTick()},Math.sign(+b.dataset.wk)));
  on('[data-mon]',b=>b.onclick=()=>soft(()=>{const d=LV.day||todayKey(),f=d.slice(0,8)+'01';LV.day=+b.dataset.mon<0?addD(f,-1).slice(0,8)+'01':addD(lastOfMonth(d),1);render();lvTick()},Math.sign(+b.dataset.mon)));
  on('[data-md]',b=>b.onclick=()=>{LV.day=b.dataset.md;soft(()=>{mode='day';render()},-1)});
  on('[data-hw]',b=>b.onclick=()=>lvToggleHw(b.dataset.hw));
  on('[data-sw]',b=>b.onclick=()=>lvToggleSetting(b));
  on('[data-l]',b=>{b.onclick=()=>openLesson(b.dataset.l,b);b.onkeydown=e=>{if(e.target===b&&(e.key==='Enter'||e.key===' ')){e.preventDefault();openLesson(b.dataset.l,b)}}});
  on('[data-map]',b=>b.onclick=()=>{if(b.dataset.mapb)mapB=b.dataset.mapb;openMap(b)});
  on('[data-cert]',b=>b.onclick=()=>openCert(b));
  on('[data-addhw]',b=>b.onclick=()=>openAddHw(b));
  on('[data-tomorrow]',b=>b.onclick=()=>openTomorrow());
  on('[data-avatar]',b=>b.onclick=()=>openAvatar(b,lvEsc((LV.me?.display_name||'?')[0])));
  on('[data-done-toggle]',b=>b.onclick=()=>{prefs.set('hw-done',prefs.get('hw-done','')==='1'?'':'1');soft(render)});
  on('[data-pwd]',b=>b.onclick=()=>openPasswordPage());
  bindPrefs(view);   // тема и иконка — из прототипа
  if(q('#addHw'))q('#addHw').onclick=e=>openAddHw(e.currentTarget);
  if(q('#cEdit'))q('#cEdit').onclick=()=>{editC=true;render()};
  if(q('#cCancel'))q('#cCancel').onclick=()=>{editC=false;render()};
  if(q('#cSave'))q('#cSave').onclick=async()=>{
    try{LV.me.contacts=await lvApi('/api/v1/me/contacts',{phone:q('#cPhone').value,email:q('#cMail').value});editC=false;render();toast('Контакты сохранены')}
    catch(e){q('#cErr').textContent=e.message}
  };
  if(q('#logout'))q('#logout').onclick=lvLogout;
  if(q('#refresh'))q('#refresh').onclick=async e=>{const b=e.currentTarget;b.classList.add('spin');LV.n=0;await lvTick();setTimeout(()=>b.classList.remove('spin'),500);
    toast(LV.netDown||!online?`Нет связи: показываем данные на ${LV.lastOk?hmOf(LV.lastOk):'—'}`:'Расписание обновлено в '+hmOf(nowMs()))};
  const bell=$('#bell');if(bell)bell.onclick=lvOpenSheet;
  LV.flash.forEach(id=>view.querySelectorAll(`[data-l="${CSS.escape(id)}"]`).forEach(el=>el.classList.add('flash')));
}
async function lvToggleHw(id){
  const h=LV.hwItems.find(x=>x.id===id);if(!h)return;
  h.done=!h.done;
  const sel=`[data-hw="${CSS.escape(id)}"]`;
  if(h.done)celebrate(view.querySelector(sel));   // конфетти от галочки
  lvRefreshView();
  if(h.done)bounce(view.querySelector(sel));
  try{await lvApi('/api/v1/homework/done',{id,done:h.done})}catch(e){h.done=!h.done;lvRefreshView();toast(e.message)}
}
// Новое значение сразу в данных приложения: фоновая перерисовка и фоновая загрузка настроек
// (могла уйти до нажатия и вернуть старое) больше не возвращают переключатель обратно.
async function lvToggleSetting(b){
  const k=b.dataset.sw,v=b.getAttribute('aria-checked')!=='true';
  LV.settings={...(LV.settings||{}),[k]:v};LV.settingsPending=(LV.settingsPending||0)+1;LV.settingsGen=(LV.settingsGen||0)+1;
  b.setAttribute('aria-checked',v);haptic();
  try{LV.settings=await lvApi('/api/v1/settings/notifications',{[k]:v})}
  catch(e){LV.settings={...LV.settings,[k]:!v};b.setAttribute('aria-checked',!v);toast(e.message)}
  finally{LV.settingsPending--}
}
$('#scrim').onclick=()=>$('#phone').classList.remove('open');

/* ===== Пульт: «Идёт пара / Между парами / Нет пар» двигают часы стенда ===== */
async function lvDemoClock(kind){
  const tk=todayKey(),act=LV.lessons.filter(l=>!l.off);
  if(kind==='empty'){let k=tk;for(let i=0;i<14;i++){if(!act.some(l=>l.date===k))break;k=addD(k,1)}
    return lvApi('/stand/clock',{time:'12:00',date:k})}
  const day=[...new Set(act.map(l=>l.date))].sort().find(k=>k>=tk);if(!day)return;
  const ls=act.filter(l=>l.date===day);let t=new Date(ls[0].s).getTime()+42*60000;
  if(kind==='between'){const g=ls.findIndex((l,i)=>i<ls.length-1&&new Date(ls[i+1].s)-new Date(l.en)>=45*60000);
    t=new Date(ls[Math.max(0,g)].en).getTime()+10*60000}
  return lvApi('/stand/clock',{time:hmOf(t),date:day});
}
function pultGo(k){
  closePanel();$('#phone').classList.remove('open');
  if(['cal','grades','hw','me'].includes(k)||k.startsWith('home-')){
    hideState();$('#login').classList.remove('on');loadingMode=!LV.ready;curState='app';
    if(k.startsWith('home-')){tab='home';dayState=k.slice(5);lvDemoClock(dayState).then(lvTick).catch(e=>toast(e.message))}else tab=k;
    render();
  }else{curState=k;showState(k)}
  syncPult();
}

/* ===== Опрос сервера ===== */
function lvWantRange(){
  const tk=todayKey(),d=LV.day||tk,a=d<tk?d:tk,from=monOf(a.slice(0,8)+'01');
  let to=addD(tk,42);const need=addD(lastOfMonth(d),8);if(need>to)to=need;
  return [from,to];
}
function lvSetLessons(raw){
  const old=new Map(LV.lessons.map(l=>[l.id,JSON.stringify(l)]));
  LV.lessons=raw.map(lvLesson);
  if(LV.version!=null)LV.lessons.forEach(l=>{if(old.has(l.id)&&old.get(l.id)!==JSON.stringify(l))LV.flash.add(l.id)});
  LV.byDay=new Map();LV.lessons.forEach(l=>{if(!LV.byDay.has(l.date))LV.byDay.set(l.date,[]);LV.byDay.get(l.date).push(l)});
  if(LV.flash.size)setTimeout(()=>LV.flash.clear(),1800);
}
async function lvLoadSlow(){
  const gen=LV.settingsGen;
  const [ex,ss,hw_,docs,st]=await Promise.all(['/api/v1/exams','/api/v1/grades/sessions','/api/v1/homework','/api/v1/documents','/api/v1/settings/notifications'].map(p=>lvApi(p)));
  const sig=JSON.stringify([ex,ss,hw_,docs,st]);
  if(sig!==LV.slowSig){LV.slowSig=sig;LV.dirty=true}
  const docsChanged=JSON.stringify(docs.items)!==JSON.stringify(LV.docs);
  LV.exams=ex.items;LV.sessions=ss.sessions;LV.hwItems=hw_.items;LV.docs=docs.items;
  if(!LV.settingsPending&&gen===LV.settingsGen)LV.settings=st;   // пока переключали — ответ устарел
  if(docsChanged&&LV.certRefresh)LV.certRefresh();
}
async function lvTick(){
  if(LV.busyReq||!LV.user||curState==='login')return;
  if(!online){lvBanner();setClock();return}   // «Без сети» из пульта: имитируем офлайн
  LV.busyReq=true;
  try{
    if(!LV.me){LV.me=await lvApi('/api/v1/me');LV.dirty=true;lvRegisterPush()}
    const [from,to]=lvWantRange(),range=from+'|'+to;
    let url=`/api/v1/schedule?from=${from}&to=${to}`;
    if(LV.version!=null&&LV.range===range)url+=`&since_version=${LV.version}`;
    const r=await lvApi(url);
    LV.skew=new Date(r.server_time).getTime()-Date.now();
    if(JSON.stringify(r.sync.status)!==JSON.stringify(LV.sync?.status))LV.dirty=true;
    LV.sync=r.sync;
    if(r.pending)LV.pending=true;
    else if(!r.not_modified){lvSetLessons(r.lessons);LV.version=r.sync.schedule_version;LV.range=range;LV.pending=false;LV.dirty=true}
    const n=await lvApi('/api/v1/notifications'+(LV.lastNote?`?after=${encodeURIComponent(LV.lastNote)}`:''));
    if(n.items.length){
      LV.notes=[...n.items,...LV.notes].slice(0,40);LV.lastNote=n.items[0].created_at;
      if(!LV.firstNotes)lvShowPush(n.items[0]);
      if($('#phone').classList.contains('open'))sheet();
      LV.dirty=true;LV.n=0;   // новое уведомление: заодно перечитать ДЗ, справки и экзамены
    }
    LV.firstNotes=false;
    if(n.unread!==LV.unread){LV.unread=n.unread;LV.dirty=true}
    if(LV.n++%5===0){await lvLoadSlow();await lvAvatarSync().catch(()=>{})}   // аватар мог смениться на другом устройстве
    LV.netDown=false;LV.lastOk=nowMs();
    if(LV.disabled){LV.disabled=false;LV.me=null;hideState();setSel('app');curState='app';render();toast('Доступ восстановлен')}
  }catch(e){
    if(e.ended)lvLogout(e.code==='ACCOUNT_DISABLED'?'Аккаунт отключён. Обратитесь в деканат.':e.message);
    else if(e.code==='ACCOUNT_DISABLED'){if(!LV.disabled){LV.disabled=true;closePanel();$('#phone').classList.remove('open');setSel('disabled');showState('disabled')}}
    else if(e.code==='USER_NOT_FOUND')lvLogout();
    else{LV.netDown=true;if(!LV.ready&&curState==='app'&&!LV.lastOk){setSel('server');showState('server')}}
  }finally{LV.busyReq=false}
  if(LV.disabled)return;
  const {cur,nx}=curNext();dayState=cur?'now':nx?'between':'empty';syncPult();
  const minute=hmOf(nowMs());
  if(loadingMode&&LV.me&&LV.sync&&!LV.pending&&LV.settings)revealSwap(()=>{loadingMode=false;LV.ready=true;render()});   // скелетон тает, данные проявляются
  else if(LV.dirty||(minute!==LV.minute&&tab==='home'))lvRefreshView(LV.dirty);
  LV.dirty=false;LV.minute=minute;lvBanner();setClock();
}
function lvBanner(){
  if(!online)return;   // плашку «Нет сети» показывает сам прототип
  const o=$('#offline');if(o.classList.contains('ok'))return;
  const i=n=>ic(n,'width:16px;height:16px');let t='',c='';
  if(LV.netDown&&LV.lastOk)t=`${i('wifi')}Нет связи с сервером · данные на ${hmOf(LV.lastOk)}`;
  else if(LV.sync?.status==='stale')t=`${i('server')}Нет связи с МГЛУ · расписание от ${ageText(LV.sync.age_seconds)}`;
  else if(LV.sync?.status==='failed'){t=`${i('alert')}МГЛУ прислал неполные данные · показываем прежнее расписание`;c=' bad'}
  o.className='offline'+(t?' on'+c:'');if(t)o.innerHTML=t;
}

/* ===== Запуск ===== */
(function lvBoot(){
  // Открыто на настоящем телефоне (не в рамке стенда): нарисованная строка состояния не нужна.
  if(window.top===window.self&&matchMedia('(max-width:860px)').matches)document.documentElement.classList.add('real-phone');
  const asParam=new URLSearchParams(location.search).get('as'),stored=lvStore.get(),auth=lvAuth.get();
  if(asParam)lvAuth.set(null);   // ?as= в адресе — демо стенда без входа
  if(!asParam&&!auth&&stored==='-'){lvReset(null);$('#login').classList.add('on');setSel('login');loginView();}
  else{lvReset(asParam||(auth&&auth.email)||stored||LV_DEFAULT_USER);hideState();setSel('app');loadingMode=true;render();sheet()}
  setInterval(lvTick,2000);lvTick();
})();
