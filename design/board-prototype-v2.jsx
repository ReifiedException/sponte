import { useState, useEffect } from "react";

/* ────────────────────────────────────────────────────────────────
   Прототип личной доски v2 — «работа без статусов»
   Три языка интерфейса: украинский (по умолчанию), английский, русский.
   Словарь каждого языка подобран, а не переведён механически.
   ──────────────────────────────────────────────────────────────── */

const NOW = new Date("2026-08-11T14:00:00");
const DAY = 24 * 3600 * 1000;
const ago = (days, hours = 0) => new Date(NOW - days * DAY - hours * 3600 * 1000);

function slavPlural(n, one, few, many) {
  const m10 = n % 10, m100 = n % 100;
  if (m10 === 1 && m100 !== 11) return one;
  if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) return few;
  return many;
}
const dayWord = {
  uk: (n) => slavPlural(n, "день", "дні", "днів"),
  ru: (n) => slavPlural(n, "день", "дня", "дней"),
  en: (n) => (n === 1 ? "day" : "days"),
};
const fmtAge = (lang, date) => {
  const d = Math.floor((NOW - date) / DAY);
  if (d === 0) {
    const h = Math.floor((NOW - date) / 3600000);
    if (h <= 0) return { uk: "щойно", en: "just now", ru: "только что" }[lang];
    return { uk: `${h} год тому`, en: `${h}h ago`, ru: `${h} ч назад` }[lang];
  }
  if (d === 1) return { uk: "учора", en: "yesterday", ru: "вчера" }[lang];
  return { uk: `${d} ${dayWord.uk(d)} тому`, en: `${d} days ago`, ru: `${d} ${dayWord.ru(d)} назад` }[lang];
};
const fmtDur = (lang, date) => {
  const d = Math.floor((NOW - date) / DAY);
  if (d === 0) return { uk: "від сьогодні", en: "since today", ru: "с сегодня" }[lang];
  return `${d} ${dayWord[lang](d)}`;
};

/* ── словари интерфейса ── */

const L = {
  uk: {
    board: "Моя дошка", sub: "вівторок, 11 серпня",
    zones: ["Роблю", "Чекаю", "Просять увійти", "Спостерігаю"],
    emptyDoing: "Зараз ви не працюєте в жодній задачі",
    emptyWaits: "Оголошених очікувань немає",
    emptyInvites: "Нових запрошень немає",
    emptyWatch: "Ви ні за чим не спостерігаєте",
    footer: "Жодних статусів. Усе, що ви бачите, виведено з дій людей.",
    back: "← Моя дошка",
    states: { moving: "рухається", stalled: "стоїть — причини видно", cooling: "остигає", cold: "охолола", done: "завершена" },
    working: (n) => `${n} ${n === 1 ? "працює" : "працюють"}`,
    waitingN: (n) => `${n} ${n === 1 ? "чекає" : "чекають"}`,
    noActive: "активних учасників немає",
    activity: (age) => `активність ${age}`,
    doneTask: "задачу завершено",
    waitsYou: (n) => `${n} чекає на вас`,
    who: "Хто в задачі", links: "Зв'язки", history: "Що відбувалося",
    softLink: "Тут знадобиться результат: ",
    roleWorks: "працює", roleWatches: "спостерігає",
    roleWaits: (what, dur) => `чекає: ${what} · ${dur}`,
    youWaitMeta: (title, dur) => `${title} · чекаєте ${dur}`,
    btnWait: "Скажу, чого чекаю…", btnPart: "Моя частина закінчена", btnComplete: "Завершити задачу",
    waitPh: "Чого ви чекаєте? Наприклад: відповіді бухгалтерії",
    declare: "Оголосити", cancel: "Скасувати",
    gotIt: (what) => `Дочекався: ${what}`,
    reopen: "Перевідкрити…", reopenPh: "Причина — обов'язкова", reopenDo: "Перевідкрити",
    invFrom: (n) => `${n} запрошує вас у задачу`,
    requester: (n, note) => `Замовник: ${n} (${note}) — спостерігає`,
    accept: "Увійти в задачу", decline: "Відхилити", redirect: "Перенаправити", to: "Кому:",
    toasts: {
      accepted: "Ви увійшли — задача в зоні «Роблю»",
      declined: "Запрошення відхилено — Андрій це побачить",
      redirected: (n) => `Запрошення перенаправлено: ${n}`,
      waitSet: "Очікування видно всім учасникам",
      waitRes: "Очікування закрито — ви знову працюєте",
      partDone: "Ваша частина закінчена. Ви залишились спостерігачем",
      completed: "Задачу завершено. Решта учасників це побачать",
      reopened: "Задачу перевідкрито. Ви не стали активним учасником автоматично",
    },
  },
  en: {
    board: "My board", sub: "Tuesday, August 11",
    zones: ["Doing", "Waiting", "Asked to join", "Watching"],
    emptyDoing: "You're not working in any task right now",
    emptyWaits: "No declared waits",
    emptyInvites: "No new invitations",
    emptyWatch: "You're not watching anything",
    footer: "No statuses. Everything you see is derived from what people did.",
    back: "← My board",
    states: { moving: "moving", stalled: "waiting — reasons visible", cooling: "cooling", cold: "cold", done: "completed" },
    working: (n) => `${n} working`,
    waitingN: (n) => `${n} waiting`,
    noActive: "no active participants",
    activity: (age) => `activity ${age}`,
    doneTask: "task completed",
    waitsYou: (n) => `${n} is waiting for you`,
    who: "Who's in", links: "Links", history: "What happened",
    softLink: "Will use the result of: ",
    roleWorks: "working", roleWatches: "watching",
    roleWaits: (what, dur) => `waiting on ${what} · ${dur}`,
    youWaitMeta: (title, dur) => `${title} · waiting for ${dur}`,
    btnWait: "I'm waiting on…", btnPart: "My part is done", btnComplete: "Complete the task",
    waitPh: "What are you waiting on? e.g. a reply from accounting",
    declare: "Declare", cancel: "Cancel",
    gotIt: (what) => `Got it: ${what}`,
    reopen: "Reopen…", reopenPh: "Reason — required", reopenDo: "Reopen",
    invFrom: (n) => `${n} invites you into a task`,
    requester: (n, note) => `Requester: ${n} (${note}) — watching`,
    accept: "Step in", decline: "Decline", redirect: "Redirect", to: "To:",
    toasts: {
      accepted: "You're in — the task is under Doing",
      declined: "Invitation declined — Andrii will see that",
      redirected: (n) => `Invitation redirected to ${n}`,
      waitSet: "Your wait is visible to everyone in the task",
      waitRes: "Wait closed — you're back at work",
      partDone: "Your part is done. You stayed on as a watcher",
      completed: "Task completed. The others will see it",
      reopened: "Task reopened. You did not automatically become active",
    },
  },
  ru: {
    board: "Моя доска", sub: "вторник, 11 августа",
    zones: ["Делаю", "Жду", "Просят войти", "Наблюдаю"],
    emptyDoing: "Сейчас вы ни в одной задаче не работаете",
    emptyWaits: "Объявленных ожиданий нет",
    emptyInvites: "Новых приглашений нет",
    emptyWatch: "Вы ни за чем не наблюдаете",
    footer: "Никаких статусов. Всё, что вы видите, выведено из действий людей.",
    back: "← Моя доска",
    states: { moving: "движется", stalled: "стоит — причины видны", cooling: "остывает", cold: "остыла", done: "завершена" },
    working: (n) => `${n} ${slavPlural(n, "работает", "работают", "работают")}`,
    waitingN: (n) => `${n} ${slavPlural(n, "ждёт", "ждут", "ждут")}`,
    noActive: "активных участников нет",
    activity: (age) => `активность ${age}`,
    doneTask: "задача завершена",
    waitsYou: (n) => `${n} ждёт вас`,
    who: "Кто в задаче", links: "Связи", history: "Что происходило",
    softLink: "Здесь пригодится результат: ",
    roleWorks: "работает", roleWatches: "наблюдает",
    roleWaits: (what, dur) => `ждёт: ${what} · ${dur}`,
    youWaitMeta: (title, dur) => `${title} · ждёте ${dur}`,
    btnWait: "Скажу, чего жду…", btnPart: "Моя часть закончена", btnComplete: "Завершить задачу",
    waitPh: "Чего вы ждёте? Например: ответа от бухгалтерии",
    declare: "Объявить", cancel: "Отмена",
    gotIt: (what) => `Дождался: ${what}`,
    reopen: "Переоткрыть…", reopenPh: "Причина переоткрытия — обязательна", reopenDo: "Переоткрыть",
    invFrom: (n) => `${n} приглашает вас в задачу`,
    requester: (n, note) => `Заказчик: ${n} (${note}) — наблюдает`,
    accept: "Войти в задачу", decline: "Отклонить", redirect: "Переадресовать", to: "Кому:",
    toasts: {
      accepted: "Вы вошли — задача в зоне «Делаю»",
      declined: "Приглашение отклонено — Андрей это увидит",
      redirected: (n) => `Приглашение переадресовано: ${n}`,
      waitSet: "Ожидание видно всем участникам",
      waitRes: "Ожидание закрыто — вы снова работаете",
      partDone: "Ваша часть закончена. Вы остались наблюдателем",
      completed: "Задача завершена. Остальные участники это увидят",
      reopened: "Задача переоткрыта. Вы не стали активным участником автоматически",
    },
  },
};

/* ── люди ── */

const NAMES = {
  me: { uk: "Ви", en: "You", ru: "Вы" },
  oksana: { uk: "Оксана", en: "Oksana", ru: "Оксана" },
  andrii: { uk: "Андрій", en: "Andrii", ru: "Андрей" },
  lena: { uk: "Олена", en: "Lena", ru: "Лена" },
  marta: { uk: "Марта", en: "Marta", ru: "Марта" },
  dmytro: { uk: "Дмитро", en: "Dmytro", ru: "Дмитрий" },
  ihor: { uk: "Ігор С.", en: "Ihor S.", ru: "Игорь С." },
  serhii: { uk: "Сергій", en: "Serhii", ru: "Сергей" },
};
const NOTES = {
  finance: { uk: "замовник, фінансовий відділ", en: "requester, finance", ru: "заказчик, финансовый отдел" },
  hop: { uk: "head of product", en: "head of product", ru: "head of product" },
  security: { uk: "замовник, безпека", en: "requester, security", ru: "заказчик, безопасность" },
  marketing: { uk: "замовник, маркетинг", en: "requester, marketing", ru: "заказчик, маркетинг" },
  procurement: { uk: "закупівлі", en: "procurement", ru: "закупки" },
};

/* ── события: мок-данные с текстом на трёх языках,
      действия пользователя — по ключам, рендерятся на текущем языке ── */

const EVK = {
  uk: {
    accepted: () => "прийняли запрошення і увійшли в задачу",
    wait_declared: (p) => `оголосили очікування: ${p.what}`,
    wait_resolved: () => "очікування закрито",
    part_done: () => "моя частина закінчена — вийшли з задачі",
    stayed: () => "залишились спостерігачем",
    completed: () => "завершили задачу",
    reopened: (p) => `перевідкрили задачу: ${p.reason}`,
  },
  en: {
    accepted: () => "accepted the invitation and stepped in",
    wait_declared: (p) => `declared a wait: ${p.what}`,
    wait_resolved: () => "closed the wait",
    part_done: () => "my part is done — stepped out",
    stayed: () => "stayed on as a watcher",
    completed: () => "completed the task",
    reopened: (p) => `reopened the task: ${p.reason}`,
  },
  ru: {
    accepted: () => "приняли приглашение и вошли в задачу",
    wait_declared: (p) => `объявили ожидание: ${p.what}`,
    wait_resolved: () => "ожидание закрыто",
    part_done: () => "моя часть закончена — вышли из задачи",
    stayed: () => "остались наблюдателем",
    completed: () => "завершили задачу",
    reopened: (p) => `переоткрыли задачу: ${p.reason}`,
  },
};

/* ── задачи-примеры ── */

const T = (uk, en, ru) => ({ uk, en, ru });

const initialTasks = [
  {
    id: "t1",
    title: T("Розширення сайту опитувань для фінансистів", "Survey site expansion for the finance team", "Расширение сайта опросов для финансистов"),
    desc: T(
      "Додати блок порівняння періодів і вивантаження в таблицю. Замовлення фінансового відділу.",
      "Add period comparison and spreadsheet export. Requested by the finance department.",
      "Добавить блок сравнения периодов и выгрузку в таблицу. Заказ финансового отдела."
    ),
    open: true,
    participants: [
      { who: "oksana", role: "active", note: "finance", waiting: null, waitsForMe: true },
      { who: "me", role: "active", waiting: null },
      { who: "andrii", role: "observer", note: "hop", waiting: null },
    ],
    links: [{ kind: "soft", title: T("Опитування користувачів сайту (завершена)", "Site user survey (completed)", "Опрос пользователей сайта (завершена)") }],
    events: [
      { ts: ago(21), who: "oksana", text: T("створила задачу і спостерігає", "created the task and is watching", "создала задачу и наблюдает") },
      { ts: ago(20), who: "me", text: T("увійшли в задачу", "stepped in", "вошли в задачу") },
      { ts: ago(19), who: "oksana", text: T("увійшла в задачу", "stepped in", "вошла в задачу") },
      { ts: ago(6), who: "me", text: T(
        "доповнили задачу: «косметична переробка форм — новий функціонал захаращував початковий варіант»",
        "extended the task: “cosmetic rework of the forms — the new features cluttered the original layout”",
        "дополнили задачу: «косметическая переработка форм — новый функционал загромождал первоначальный вариант»"
      ) },
      { ts: ago(1), who: "me", text: T("відмітили ~3 год: верстка блоку порівняння", "noted ~3h: layout of the comparison block", "отметили ~3 ч: вёрстка блока сравнения") },
      { ts: ago(0, 3), who: "oksana", text: T(
        "чекає на вас: «перевірити підписи в нових полях — термінологія»",
        "is waiting for you: “check the labels on the new fields — terminology”",
        "ждёт вас: «проверить подписи в новых полях — терминология»"
      ) },
    ],
  },
  {
    id: "t2",
    title: T("Рекомендації з безпеки Slack-інтеграцій", "Security recommendations for Slack integrations", "Рекомендации по безопасности Slack-интеграций"),
    desc: T(
      "Оцінка ризиків ботів і вебхуків для внутрішніх каналів. Замовлення служби безпеки.",
      "Risk assessment of bots and webhooks in internal channels. Requested by the security team.",
      "Оценка рисков ботов и вебхуков для внутренних каналов. Заказ службы безопасности."
    ),
    open: true,
    participants: [
      { who: "lena", role: "observer", note: "security", waiting: null },
      { who: "me", role: "active", waiting: { what: T("відповіді вендора щодо scopes ботів", "a vendor reply about bot scopes", "ответа вендора о scopes ботов"), since: ago(12) } },
    ],
    links: [],
    events: [
      { ts: ago(26), who: "lena", text: T("створила задачу і спостерігає", "created the task and is watching", "создала задачу и наблюдает") },
      { ts: ago(25), who: "me", text: T("увійшли в задачу", "stepped in", "вошли в задачу") },
      { ts: ago(14), who: "me", text: T("відмітили ~4 год: аудит наявних вебхуків", "noted ~4h: audit of existing webhooks", "отметили ~4 ч: аудит существующих вебхуков") },
      { ts: ago(12), who: "me", text: T("оголосили очікування: відповіді вендора щодо scopes ботів", "declared a wait: a vendor reply about bot scopes", "объявили ожидание: ответа вендора о scopes ботов") },
    ],
  },
  {
    id: "t3",
    title: T("Дослідження Claude Skills для маркетингу", "Claude Skills research for marketing", "Исследование Claude Skills для маркетинга"),
    desc: T(
      "Що з механіки скілів застосовне для генерації кампаній. Замовлення відділу маркетингу.",
      "What of the skills mechanics applies to campaign generation. Requested by marketing.",
      "Что из механики скиллов применимо для генерации кампаний. Заказ отдела маркетинга."
    ),
    open: true,
    participants: [
      { who: "marta", role: "observer", note: "marketing", waiting: null },
      { who: "me", role: "active", waiting: null },
    ],
    links: [],
    events: [
      { ts: ago(15), who: "marta", text: T("створила задачу і спостерігає", "created the task and is watching", "создала задачу и наблюдает") },
      { ts: ago(13), who: "me", text: T("увійшли в задачу", "stepped in", "вошли в задачу") },
      { ts: ago(6), who: "me", text: T("відмітили ~2 год: огляд публічних прикладів", "noted ~2h: review of public examples", "отметили ~2 ч: обзор публичных примеров") },
    ],
  },
  {
    id: "t4",
    title: T("Пілот AI-асистента підтримки", "Support AI assistant pilot", "Пилот AI-ассистента поддержки"),
    desc: T("Перевірка асистента на реальних зверненнях другої лінії.", "Testing the assistant on real second-line tickets.", "Проверка ассистента на реальных обращениях второй линии."),
    open: true,
    participants: [
      { who: "dmytro", role: "active", waiting: null },
      { who: "ihor", role: "active", waiting: { what: T("вивантаження звернень від підтримки", "a ticket export from support", "выгрузки обращений от поддержки"), since: ago(2) } },
      { who: "me", role: "observer", waiting: null },
    ],
    links: [],
    events: [
      { ts: ago(9), who: "dmytro", text: T("увійшов у задачу", "stepped in", "вошёл в задачу") },
      { ts: ago(0, 5), who: "dmytro", text: T("відмітив ~2 год: розмітка тестових діалогів", "noted ~2h: labeling test dialogs", "отметил ~2 ч: разметка тестовых диалогов") },
    ],
  },
  {
    id: "t5",
    title: T("Політика використання генеративних моделей", "Generative model usage policy", "Политика использования генеративных моделей"),
    desc: T("Внутрішній документ: що можна, що не можна, хто відповідає.", "Internal document: what's allowed, what's not, who's accountable.", "Внутренний документ: что можно, что нельзя, кто отвечает."),
    open: true,
    participants: [
      { who: "andrii", role: "active", note: "hop", waiting: null },
      { who: "me", role: "observer", waiting: null },
    ],
    links: [],
    events: [
      { ts: ago(14), who: "andrii", text: T("доповнив задачу: розділ про персональні дані", "extended the task: a section on personal data", "дополнил задачу: раздел о персональных данных") },
    ],
  },
];

const initialInvites = [
  {
    id: "inv1",
    taskId: "t6",
    from: "andrii",
    context: T(
      "Потрібен твій погляд на архітектуру: Сергій із закупівель просить дашборд залишків. Тиждень-два, не більше.",
      "Need your take on the architecture: Serhii from procurement asks for a stock dashboard. A week or two, no more.",
      "Нужен твой взгляд на архитектуру: Сергей из закупок просит дашборд остатков. Неделя-две, не больше."
    ),
  },
];

const hiddenTasks = {
  t6: {
    id: "t6",
    title: T("MVP дашборда закупівель", "Procurement dashboard MVP", "MVP дашборда закупок"),
    desc: T(
      "Залишки та строки поставок на одному екрані. Замовлення відділу закупівель.",
      "Stock and delivery timelines on one screen. Requested by procurement.",
      "Остатки и сроки поставок в одном экране. Заказ отдела закупок."
    ),
    open: true,
    participants: [
      { who: "serhii", role: "observer", note: "procurement", waiting: null },
      { who: "andrii", role: "active", note: "hop", waiting: null },
    ],
    links: [],
    events: [
      { ts: ago(3), who: "serhii", text: T("створив задачу і спостерігає", "created the task and is watching", "создал задачу и наблюдает") },
      { ts: ago(2), who: "andrii", text: T("увійшов у задачу", "stepped in", "вошёл в задачу") },
    ],
  },
};

/* ── вычисление картины ── */

const tr = (v, lang) => (typeof v === "object" && v !== null && v[lang] !== undefined ? v[lang] : v);

function lastActivity(task) {
  return task.events.length ? task.events[task.events.length - 1].ts : ago(99);
}
function taskState(task) {
  if (!task.open) return "done";
  const actives = task.participants.filter((p) => p.role === "active");
  if (actives.length > 0 && actives.every((p) => p.waiting)) return "stalled";
  const d = Math.floor((NOW - lastActivity(task)) / DAY);
  if (d >= 10) return "cold";
  if (d >= 5) return "cooling";
  return "moving";
}
function picture(task, lang) {
  const S = L[lang];
  if (!task.open) return S.doneTask;
  const actives = task.participants.filter((p) => p.role === "active");
  const working = actives.filter((p) => !p.waiting).length;
  const waiting = actives.filter((p) => p.waiting).length;
  const parts = [];
  if (working) parts.push(S.working(working));
  if (waiting) parts.push(S.waitingN(waiting));
  if (!actives.length) parts.push(S.noActive);
  return `${parts.join(", ")} · ${S.activity(fmtAge(lang, lastActivity(task)))}`;
}

const STATE_META = {
  moving: { edge: "linear-gradient(180deg,#D98A2B,#B4690E)", dot: "#B4690E" },
  stalled: { edge: "linear-gradient(180deg,#6D8FC0,#4A6FA5)", dot: "#4A6FA5" },
  cooling: { edge: "linear-gradient(180deg,#C4C8C3,#9AA0A6)", dot: "#9AA0A6" },
  cold: { edge: "#D8DAD5", dot: "#C2C5C0" },
  done: { edge: "#2F5D50", dot: "#2F5D50" },
};

/* ── компонент ── */

export default function Board() {
  const [lang, setLang] = useState("uk");
  const [tasks, setTasks] = useState(initialTasks);
  const [invites, setInvites] = useState(initialInvites);
  const [openId, setOpenId] = useState(null);
  const [toast, setToast] = useState(null);
  const S = L[lang];

  useEffect(() => {
    if (!toast) return;
    const t = setTimeout(() => setToast(null), 2600);
    return () => clearTimeout(t);
  }, [toast]);

  const say = (msg) => setToast(msg);
  const update = (id, fn) => setTasks((ts) => ts.map((t) => (t.id === id ? fn(structuredClone(t)) : t)));
  const addEvent = (t, k, p) => {
    t.events.push({ ts: NOW, who: "me", k, p });
    return t;
  };

  const declareWait = (id, what) =>
    update(id, (t) => {
      t.participants.find((p) => p.who === "me").waiting = { what, since: NOW };
      return addEvent(t, "wait_declared", { what });
    });
  const resolveWait = (id) =>
    update(id, (t) => {
      t.participants.find((p) => p.who === "me").waiting = null;
      return addEvent(t, "wait_resolved");
    });
  const leaveTask = (id) =>
    update(id, (t) => {
      const me = t.participants.find((p) => p.who === "me");
      me.role = "observer";
      me.waiting = null;
      addEvent(t, "part_done");
      return addEvent(t, "stayed");
    });
  const completeTask = (id) => update(id, (t) => ((t.open = false), addEvent(t, "completed")));
  const reopenTask = (id, reason) => update(id, (t) => ((t.open = true), addEvent(t, "reopened", { reason })));

  const acceptInvite = (inv) => {
    const t = structuredClone(hiddenTasks[inv.taskId]);
    t.participants.push({ who: "me", role: "active", waiting: null });
    t.events.push({ ts: NOW, who: "me", k: "accepted" });
    setTasks((ts) => [...ts, t]);
    setInvites((is) => is.filter((i) => i.id !== inv.id));
    say(S.toasts.accepted);
  };
  const declineInvite = (inv) => {
    setInvites((is) => is.filter((i) => i.id !== inv.id));
    say(S.toasts.declined);
  };
  const redirectInvite = (inv, toWho) => {
    setInvites((is) => is.filter((i) => i.id !== inv.id));
    say(S.toasts.redirected(NAMES[toWho][lang]));
  };

  const mine = tasks.filter((t) => t.participants.some((p) => p.who === "me" && p.role === "active"));
  const doing = mine.filter((t) => t.open && !t.participants.find((p) => p.who === "me").waiting);
  const waits = mine.filter((t) => t.open && t.participants.find((p) => p.who === "me").waiting);
  const watching = tasks.filter((t) => t.participants.some((p) => p.who === "me" && p.role === "observer"));
  const doneMine = mine.filter((t) => !t.open);
  const current = tasks.find((t) => t.id === openId);

  return (
    <div className="root">
      <style>{css}</style>

      {!current && (
        <main className="board">
          <header className="hdr">
            <div className="hdr-row">
              <h1>{S.board}</h1>
              <LangSwitch lang={lang} setLang={setLang} />
            </div>
            <p className="sub">{S.sub}</p>
          </header>

          <Zone title={S.zones[0]} hint={doing.length + doneMine.length === 0 ? S.emptyDoing : null}>
            {[...doing, ...doneMine].map((t) => (
              <TaskCard key={t.id} task={t} lang={lang} onOpen={() => setOpenId(t.id)} />
            ))}
          </Zone>

          <Zone title={S.zones[1]} hint={waits.length === 0 ? S.emptyWaits : null}>
            {waits.map((t) => {
              const w = t.participants.find((p) => p.who === "me").waiting;
              return (
                <button key={t.id} className="waitrow" onClick={() => setOpenId(t.id)}>
                  <span className="waitwhat">{tr(w.what, lang)}</span>
                  <span className="waitmeta">{S.youWaitMeta(tr(t.title, lang), fmtDur(lang, w.since))}</span>
                </button>
              );
            })}
          </Zone>

          <Zone title={S.zones[2]} hint={invites.length === 0 ? S.emptyInvites : null}>
            {invites.map((inv) => (
              <InviteCard key={inv.id} inv={inv} task={hiddenTasks[inv.taskId]} lang={lang}
                onAccept={() => acceptInvite(inv)} onDecline={() => declineInvite(inv)} onRedirect={(w) => redirectInvite(inv, w)} />
            ))}
          </Zone>

          <Zone title={S.zones[3]} hint={watching.length === 0 ? S.emptyWatch : null}>
            {watching.map((t) => (
              <WatchRow key={t.id} task={t} lang={lang} onOpen={() => setOpenId(t.id)} />
            ))}
          </Zone>

          <footer className="foot">{S.footer}</footer>
        </main>
      )}

      {current && (
        <TaskView task={current} lang={lang} setLang={setLang} onBack={() => setOpenId(null)}
          onWait={declareWait} onResolve={resolveWait} onLeave={leaveTask}
          onComplete={completeTask} onReopen={reopenTask} say={say} />
      )}

      {toast && <div className="toast">{toast}</div>}
    </div>
  );
}

function LangSwitch({ lang, setLang }) {
  return (
    <div className="langs" role="group" aria-label="Language">
      {["uk", "en", "ru"].map((l) => (
        <button key={l} className={`lang ${lang === l ? "on" : ""}`} onClick={() => setLang(l)}>
          {{ uk: "УКР", en: "ENG", ru: "РУС" }[l]}
        </button>
      ))}
    </div>
  );
}

function Zone({ title, hint, children }) {
  return (
    <section className="zone">
      <h2>{title}</h2>
      {hint ? <p className="hint">{hint}</p> : children}
    </section>
  );
}

function TaskCard({ task, lang, onOpen }) {
  const st = taskState(task);
  const meta = STATE_META[st];
  const waiter = task.participants.find((p) => p.waitsForMe);
  return (
    <button className={`card ${st}`} onClick={onOpen}>
      <span className="edge" style={{ background: meta.edge }} />
      <span className="cardbody">
        <span className="title">{tr(task.title, lang)}</span>
        <span className="picture">{picture(task, lang)}</span>
        {waiter && task.open && <span className="badge">{L[lang].waitsYou(NAMES[waiter.who][lang])}</span>}
      </span>
    </button>
  );
}

function WatchRow({ task, lang, onOpen }) {
  const st = taskState(task);
  return (
    <button className={`watchrow ${st}`} onClick={onOpen}>
      <span className="dot" style={{ background: STATE_META[st].dot }} />
      <span className="wr-title">{tr(task.title, lang)}</span>
      <span className="wr-pic">{picture(task, lang)}</span>
    </button>
  );
}

function InviteCard({ inv, task, lang, onAccept, onDecline, onRedirect }) {
  const [redir, setRedir] = useState(false);
  const S = L[lang];
  const req = task.participants[0];
  return (
    <div className="invite">
      <p className="inv-from">{S.invFrom(NAMES[inv.from][lang])}</p>
      <p className="inv-title">{tr(task.title, lang)}</p>
      <p className="inv-ctx">«{tr(inv.context, lang)}»</p>
      <p className="inv-cust">{S.requester(NAMES[req.who][lang], NOTES[req.note][lang])}</p>
      {!redir ? (
        <div className="btnrow">
          <button className="btn primary" onClick={onAccept}>{S.accept}</button>
          <button className="btn" onClick={onDecline}>{S.decline}</button>
          <button className="btn" onClick={() => setRedir(true)}>{S.redirect}</button>
        </div>
      ) : (
        <div className="btnrow">
          <span className="redir-label">{S.to}</span>
          {["dmytro", "ihor", "lena"].map((w) => (
            <button key={w} className="btn" onClick={() => onRedirect(w)}>{NAMES[w][lang]}</button>
          ))}
          <button className="btn ghost" onClick={() => setRedir(false)}>{S.cancel}</button>
        </div>
      )}
    </div>
  );
}

function TaskView({ task, lang, setLang, onBack, onWait, onResolve, onLeave, onComplete, onReopen, say }) {
  const [waitInput, setWaitInput] = useState(null);
  const [reopenInput, setReopenInput] = useState(null);
  const S = L[lang];
  const me = task.participants.find((p) => p.who === "me");
  const iAmActive = me && me.role === "active";
  const st = taskState(task);

  const renderEvent = (e) => (e.text ? tr(e.text, lang) : EVK[lang][e.k](e.p || {}));

  return (
    <main className="taskview">
      <div className="hdr-row">
        <button className="back" onClick={onBack}>{S.back}</button>
        <LangSwitch lang={lang} setLang={setLang} />
      </div>

      <div className="tv-head">
        <span className="tv-state" style={{ color: STATE_META[st].dot }}>● {S.states[st]}</span>
        <h1>{tr(task.title, lang)}</h1>
        <p className="tv-picture">{picture(task, lang)}</p>
        <p className="tv-desc">{tr(task.desc, lang)}</p>
      </div>

      <section className="tv-block">
        <h3>{S.who}</h3>
        <ul className="people">
          {task.participants.map((p) => (
            <li key={p.who}>
              <span className="p-name">
                {NAMES[p.who][lang]}
                {p.note ? ` — ${NOTES[p.note][lang]}` : ""}
              </span>
              <span className="p-role">
                {p.role === "active"
                  ? p.waiting
                    ? S.roleWaits(tr(p.waiting.what, lang), fmtDur(lang, p.waiting.since))
                    : S.roleWorks
                  : S.roleWatches}
              </span>
            </li>
          ))}
        </ul>
      </section>

      {task.links.length > 0 && (
        <section className="tv-block">
          <h3>{S.links}</h3>
          {task.links.map((l, i) => (
            <p key={i} className="link">
              {S.softLink}
              <em>{tr(l.title, lang)}</em>
            </p>
          ))}
        </section>
      )}

      <section className="tv-block">
        <h3>{S.history}</h3>
        <ul className="history">
          {[...task.events].reverse().map((e, i) => (
            <li key={i}>
              <span className="h-when">{fmtAge(lang, e.ts)}</span>
              <span className="h-what">
                <b>{NAMES[e.who][lang]}</b> {renderEvent(e)}
              </span>
            </li>
          ))}
        </ul>
      </section>

      <div className="actions">
        {task.open && iAmActive && !me.waiting && waitInput === null && (
          <>
            <button className="btn" onClick={() => setWaitInput("")}>{S.btnWait}</button>
            <button className="btn" onClick={() => { onLeave(task.id); say(S.toasts.partDone); }}>{S.btnPart}</button>
            <button className="btn primary" onClick={() => { onComplete(task.id); say(S.toasts.completed); }}>{S.btnComplete}</button>
          </>
        )}
        {task.open && iAmActive && !me.waiting && waitInput !== null && (
          <div className="waitform">
            <input autoFocus placeholder={S.waitPh} value={waitInput} onChange={(e) => setWaitInput(e.target.value)} />
            <button className="btn primary" disabled={!waitInput.trim()}
              onClick={() => { onWait(task.id, waitInput.trim()); setWaitInput(null); say(S.toasts.waitSet); }}>
              {S.declare}
            </button>
            <button className="btn ghost" onClick={() => setWaitInput(null)}>{S.cancel}</button>
          </div>
        )}
        {task.open && iAmActive && me.waiting && (
          <button className="btn primary" onClick={() => { onResolve(task.id); say(S.toasts.waitRes); }}>
            {S.gotIt(tr(me.waiting.what, lang))}
          </button>
        )}
        {!task.open && reopenInput === null && (
          <button className="btn" onClick={() => setReopenInput("")}>{S.reopen}</button>
        )}
        {!task.open && reopenInput !== null && (
          <div className="waitform">
            <input autoFocus placeholder={S.reopenPh} value={reopenInput} onChange={(e) => setReopenInput(e.target.value)} />
            <button className="btn primary" disabled={!reopenInput.trim()}
              onClick={() => { onReopen(task.id, reopenInput.trim()); setReopenInput(null); say(S.toasts.reopened); }}>
              {S.reopenDo}
            </button>
            <button className="btn ghost" onClick={() => setReopenInput(null)}>{S.cancel}</button>
          </div>
        )}
      </div>
    </main>
  );
}

/* ── стили ── */

const css = `
@import url('https://fonts.googleapis.com/css2?family=IBM+Plex+Sans:ital,wght@0,400;0,500;0,600;1,400&family=Spectral:ital,wght@0,500;1,400;1,500&display=swap&subset=cyrillic');

:root{
  --paper:#FAFAF7; --ink:#1F2421; --muted:#6B7267; --line:#E5E4DE;
  --card:#FFFFFF; --spruce:#2F5D50; --spruce-d:#254A40; --ochre:#B4690E; --blue:#4A6FA5;
}
*{box-sizing:border-box;margin:0}
.root{min-height:100vh;background:var(--paper);color:var(--ink);
  font-family:'IBM Plex Sans',system-ui,sans-serif;font-size:15px;line-height:1.45;
  padding:0 0 60px}
.board,.taskview{max-width:640px;margin:0 auto;padding:28px 18px 0}
.hdr-row{display:flex;justify-content:space-between;align-items:baseline;gap:12px}
.hdr h1{font-family:'Spectral',serif;font-weight:500;font-size:30px;letter-spacing:-0.01em}
.sub{color:var(--muted);font-size:13px;margin-top:2px}
.langs{display:flex;gap:2px;background:#EFEFEA;border-radius:8px;padding:2px}
.lang{font-family:inherit;font-size:11.5px;font-weight:600;letter-spacing:.04em;border:none;
  background:transparent;color:var(--muted);padding:4px 9px;border-radius:6px;cursor:pointer}
.lang.on{background:var(--card);color:var(--ink);box-shadow:0 1px 2px rgba(31,36,33,.1)}
.lang:focus-visible{outline:2px solid var(--spruce);outline-offset:1px}
.zone{margin-top:30px}
.zone h2{font-size:12px;font-weight:600;letter-spacing:0.09em;text-transform:uppercase;color:var(--muted);
  border-bottom:1px solid var(--line);padding-bottom:6px;margin-bottom:12px}
.hint{color:var(--muted);font-size:13.5px;font-style:italic;font-family:'Spectral',serif}

.card{display:flex;width:100%;text-align:left;background:var(--card);border:1px solid var(--line);
  border-radius:10px;margin-bottom:10px;cursor:pointer;padding:0;overflow:hidden;
  transition:border-color .15s, box-shadow .15s}
.card:hover,.card:focus-visible{border-color:#c9ccc4;box-shadow:0 1px 6px rgba(31,36,33,.07);outline:none}
.card:focus-visible{outline:2px solid var(--spruce);outline-offset:2px}
.edge{width:5px;flex:none;align-self:stretch}
.cardbody{padding:13px 15px;display:flex;flex-direction:column;gap:4px;flex:1}
.title{font-weight:600;font-size:15.5px}
.picture{font-family:'Spectral',serif;font-style:italic;color:var(--muted);font-size:14px}
.card.cooling .title{color:#565B54}
.card.cooling{background:#FCFCFA}
.card.cold{opacity:.62}
.badge{align-self:flex-start;font-size:12.5px;color:#8A4B0A;background:#F7EBDB;
  padding:2px 9px;border-radius:99px;margin-top:2px}

.waitrow{display:flex;flex-direction:column;gap:2px;width:100%;text-align:left;
  background:transparent;border:none;border-left:3px solid var(--blue);
  padding:6px 0 6px 12px;margin-bottom:8px;cursor:pointer;font-family:inherit}
.waitrow:focus-visible{outline:2px solid var(--spruce);outline-offset:2px}
.waitwhat{font-size:15px;color:var(--ink)}
.waitmeta{font-size:12.5px;color:var(--muted)}

.invite{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:15px 16px;margin-bottom:10px}
.inv-from{font-size:13px;color:var(--muted)}
.inv-title{font-weight:600;font-size:15.5px;margin:3px 0 6px}
.inv-ctx{font-family:'Spectral',serif;font-style:italic;font-size:14.5px;margin-bottom:6px}
.inv-cust{font-size:12.5px;color:var(--muted);margin-bottom:12px}
.btnrow{display:flex;gap:8px;flex-wrap:wrap;align-items:center}
.redir-label{font-size:13px;color:var(--muted)}

.watchrow{display:grid;grid-template-columns:10px 1fr;column-gap:10px;row-gap:1px;width:100%;
  text-align:left;background:transparent;border:none;padding:7px 0;cursor:pointer;align-items:baseline;font-family:inherit}
.watchrow:focus-visible{outline:2px solid var(--spruce);outline-offset:2px}
.dot{width:8px;height:8px;border-radius:50%}
.wr-title{font-size:14.5px;font-weight:500;color:var(--ink)}
.wr-pic{grid-column:2;font-family:'Spectral',serif;font-style:italic;font-size:13px;color:var(--muted)}
.watchrow.cold .wr-title{color:var(--muted)}

.btn{font-family:inherit;font-size:14px;padding:8px 14px;border-radius:8px;cursor:pointer;
  border:1px solid var(--line);background:var(--card);color:var(--ink);transition:background .12s}
.btn:hover{background:#F3F3EF}
.btn:focus-visible{outline:2px solid var(--spruce);outline-offset:2px}
.btn.primary{background:var(--spruce);border-color:var(--spruce);color:#fff}
.btn.primary:hover{background:var(--spruce-d)}
.btn.primary:disabled{opacity:.45;cursor:default}
.btn.ghost{border-color:transparent;background:transparent;color:var(--muted)}

.foot{margin-top:44px;text-align:center;color:var(--muted);font-size:12.5px;
  font-family:'Spectral',serif;font-style:italic}

.back{background:none;border:none;color:var(--spruce);font-size:14px;cursor:pointer;padding:0;font-family:inherit}
.back:focus-visible{outline:2px solid var(--spruce);outline-offset:2px}
.taskview .hdr-row{margin-bottom:18px}
.tv-state{font-size:12.5px;font-weight:600;letter-spacing:.04em}
.tv-head h1{font-family:'Spectral',serif;font-weight:500;font-size:24px;margin:4px 0 6px;line-height:1.2}
.tv-picture{font-family:'Spectral',serif;font-style:italic;color:var(--muted);font-size:15px}
.tv-desc{margin-top:10px;font-size:14.5px}
.tv-block{margin-top:26px}
.tv-block h3{font-size:12px;font-weight:600;letter-spacing:.09em;text-transform:uppercase;color:var(--muted);
  border-bottom:1px solid var(--line);padding-bottom:5px;margin-bottom:10px}
.people{list-style:none;padding:0}
.people li{display:flex;justify-content:space-between;gap:12px;padding:5px 0;flex-wrap:wrap}
.p-name{font-weight:500}
.p-role{color:var(--muted);font-size:13.5px}
.link{font-size:14px;color:var(--muted)}
.link em{color:var(--ink);font-style:normal;font-weight:500}
.history{list-style:none;padding:0}
.history li{display:grid;grid-template-columns:96px 1fr;gap:10px;padding:6px 0;border-bottom:1px dashed #EEEDE8;font-size:14px}
.h-when{color:var(--muted);font-size:12.5px;padding-top:2px}
.h-what b{font-weight:600}
.actions{position:sticky;bottom:0;margin-top:28px;padding:14px 0 18px;background:linear-gradient(transparent,var(--paper) 30%);
  display:flex;gap:8px;flex-wrap:wrap}
.waitform{display:flex;gap:8px;flex-wrap:wrap;width:100%}
.waitform input{flex:1;min-width:220px;font-family:inherit;font-size:14px;padding:8px 12px;
  border:1px solid var(--line);border-radius:8px;background:var(--card);color:var(--ink)}
.waitform input:focus{outline:2px solid var(--spruce);outline-offset:1px}

.toast{position:fixed;left:50%;bottom:22px;transform:translateX(-50%);
  background:var(--ink);color:#fff;font-size:13.5px;padding:9px 16px;border-radius:99px;
  box-shadow:0 4px 16px rgba(0,0,0,.18);animation:up .2s ease;max-width:90vw;text-align:center}
@keyframes up{from{opacity:0;transform:translate(-50%,8px)}to{opacity:1;transform:translate(-50%,0)}}
@media (prefers-reduced-motion: reduce){.toast{animation:none}}
`;
