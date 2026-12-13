// The whole page in one place: stations, the report card at each of them,
// three layers, the observers, the branches, the interface strings.
// Every text is {en, ru}. Numbers are {{key}} from data/numbers.js.
// tools/build.js checks both languages and writes the text version into index.html.
(function () {
  function L(en, ru) { return { en: en, ru: ru }; }
  var SM = window.SM;

  // ---------- interface ----------
  SM.ui = {
    title: L("L×Box usage statistics: what the phone sends and what the server does with it", "Статистика использования L×Box: что отправляет телефон и что с этим делает сервер"),
    desc: L("What the L×Box statistics report contains at every step from the phone to the developer's charts, what is removed before sending, who can see what, and what load it puts on the server.",
      "Что содержит отчёт статистики L×Box на каждом шаге от телефона до графиков разработчика, что из него убирается, кто что видит и какую нагрузку это создаёт на сервере."),
    eyebrow: L("L×Box · usage statistics", "L×Box · статистика использования"),
    h1: L("How L×Box usage statistics work", "Как устроена статистика L×Box"),
    lede: L("One statistics report, step by step, from the phone to the developer's charts. The card in the middle shows the report as it is at each step: the app rounds exact values and leaves out settings equal to the default, the server replaces the identifier (ID) with a fingerprint, and at night the server adds the report data to counts by group and later deletes the details kept under the fingerprint. Until the person answers the question at step 2, the app sends nothing.",
      "Один отчёт статистики по шагам: от телефона до графиков разработчика. Карточка в центре показывает отчёт в том виде, какой он имеет на каждом шаге: приложение округляет точные значения и не отправляет настройки со значением по умолчанию, сервер заменяет идентификатор (ID) отпечатком, ночью сервер прибавляет данные отчёта к общим счётчикам по группам, а подробности под отпечатком затем удаляет. Пока человек не ответил на вопрос шага 2, приложение ничего не отправляет."),
    layers: L("Layer", "Слой"),
    lSent: L("What is sent", "Что отправляется"),
    lSafe: L("What protects", "Что защищает"),
    lServer: L("Server work", "Работа сервера"),
    lSentHint: L("for the person using the app", "для того, кто пользуется приложением"),
    lSafeHint: L("each measure and what it guards against", "каждая мера и от чего она"),
    lServerHint: L("for the server owner: requests, database rows, limits", "для владельца сервера: запросы, строки базы, пределы"),
    prev: L("Back", "Назад"),
    next: L("Next", "Дальше"),
    keys: L("← → keys move between steps", "клавиши ← → переключают шаги"),
    card: L("The report", "Отчёт"),
    here: L("Here", "Здесь"),
    sentH: L("What there is at this step", "Что есть на этом шаге"),
    absentH: L("What is not here", "Чего здесь нет"),
    safeM: L("Measure", "Мера"),
    safeA: L("Against", "От чего"),
    weakH: L("Weak spots", "Слабые места"),
    serverH: L("Server load and limits at this step", "Нагрузка на сервер и пределы на этом шаге"),
    serverNone: L("The server is not involved at this step.", "Сервер на этом шаге не участвует."),
    who: L("Who sees what at this step", "Кто что видит на этом шаге"),
    sees: L("sees", "видит"),
    notSees: L("does not see", "не видит"),
    branches: L("Other outcomes at this step", "Другие варианты на этом шаге"),
    branch: L("Branch", "Ветка"),
    backToPath: L("← Back to the main steps", "← Назад к основным шагам"),
    time: L("Time after the last report from this phone", "Время после последнего отчёта с этого телефона"),
    legendRaw: L("exact value, stays on the phone", "точное значение, остаётся на телефоне"),
    legendNo: L("not read for statistics", "для статистики не читается"),
    legendChg: L("changed before sending: was → now", "изменено перед отправкой: было → стало"),
    legendGone: L("removed", "удалено"),
    legendFade: L("kept for a limited time", "хранится ограниченное время"),
    legendHash: L("replaced by a fingerprint", "заменено отпечатком"),
    was: L("was", "было"),
    textH: L("The same in plain text", "То же простым текстом"),
    textLead: L("Everything shown above, step by step, without the interactive part.", "Всё, что показано выше, по шагам, без интерактивной части."),
    sourcesH: L("Where every number comes from", "Откуда каждое число"),
    sourcesLead: L("Numbers come from the app's specification and code (links to the develop branch) and from the server's specification and code (the server repository is not public, so it is named, not linked).",
      "Числа взяты из спецификации и кода приложения (ссылки на ветку develop) и из спецификации и кода сервера (репозиторий сервера не публичный, поэтому он назван, а не дан ссылкой)."),
    numH: L("Number", "Число"),
    srcH: L("Source", "Источник"),
    foot: L("Describes the app's develop branch and the statistics server's code as of 13 December 2026. The example report and the figures in the totals are made up for the example; the rules and limits match the specifications and code.",
      "Описывает ветку develop приложения и код сервера статистики на 13 декабря 2026. Пример отчёта и цифры в итогах придуманы для примера; правила и пределы соответствуют спецификациям и коду."),
    theme: L("Light or dark theme", "Светлая или тёмная тема"),
    langBtn: L("RU", "EN"),
    langTitle: L("Переключить на русский", "Switch to English"),
    obs: {
      isp: L("Internet provider", "Оператор связи"),
      vpn: L("VPN server", "VPN-сервер"),
      cf: L("Cloudflare", "Cloudflare"),
      srv: L("Statistics server", "Сервер статистики"),
      dev: L("Developer", "Разработчик")
    }
  };

  // ---------- stations ----------
  // card rows: k — field, v — value (string or {en,ru}), st — raw|no|ok|chg|gone|fade|hash|strike|dead|new,
  // was — the value before (for chg/hash), n — a note.
  var raw = [
    { k: L("VPN on 10 Dec", "VPN 10 дек"), v: L("4 starts, first at 08:14:03, 13 h 42 min in total", "4 запуска, первый в 08:14:03, всего 13 ч 42 мин"), st: "raw" },
    { k: L("VPN on 11 Dec", "VPN 11 дек"), v: L("not started", "не включали"), st: "raw" },
    { k: L("VPN on 12 Dec", "VPN 12 дек"), v: L("3 starts, first at 00:00:00, 22 h 06 min in total", "3 запуска, первый в 00:00:00, всего 22 ч 06 мин"), st: "raw" },
    { k: L("Events, 10 Dec", "События, 10 дек"), v: L("start failed: no network, on Wi-Fi — 1 time", "запуск не удался: нет сети, на Wi-Fi — 1 раз"), st: "raw" },
    { k: L("Servers", "Серверы"), v: L("37, in 2 subscriptions; protocols VLESS and Hysteria2", "37, в 2 подписках; протоколы VLESS и Hysteria2"), st: "raw" },
    { k: L("Auto groups", "Автогруппы"), v: L("1 “Fastest” group", "1 группа «Fastest»"), st: "raw" },
    { k: L("Other settings", "Прочие настройки"), v: L("Mode VPN, IPv6 on, BitTorrent preset on (all defaults)", "режим VPN, IPv6 включён, пресет BitTorrent включён (всё по умолчанию)"), st: "raw" },
    { k: L("Device", "Устройство"), v: L("phone, 6 GB of memory, system Always-on VPN off", "телефон, 6 ГБ памяти, системный Always-on VPN выключен"), st: "raw" },
    { k: L("Installed", "Установлено"), v: L("3 Sep 2026, 17:22:09", "3 сен 2026, 17:22:09"), st: "raw" },
    { k: L("App and system", "Приложение и система"), v: L("2.28.0 from Google Play · Android 15 (API 35) · app in Russian · phone set to ru-RU", "2.28.0 из Google Play · Android 15 (API 35) · приложение на русском · телефон настроен на ru-RU"), st: "raw" },
    { k: L("Server addresses", "Адреса серверов"), v: "203.0.113.7:443, …", st: "no" },
    { k: L("Subscription links, keys, names", "Ссылки подписок, ключи, имена"), v: "https://…/sub/…", st: "no" },
    { k: L("Wi-Fi names, SIM, carrier, time zone, location", "Имена Wi-Fi, SIM, оператор, часовой пояс, место"), v: "—", st: "no" },
    { k: L("Sites, apps, rule values", "Сайты, приложения, значения правил"), v: "—", st: "no" }
  ];

  var built = [
    { k: "p", v: "\"m\"", st: "ok", n: L("product: L×Box", "продукт: L×Box") },
    { k: "id", v: "\"3b1f6c2e-8a4d-4e7b-9c15-2f0a6d8e7b41\"", st: "new", n: L("random, made on the phone when statistics were turned on", "случайный, создан на телефоне при включении статистики") },
    { k: "v", v: "\"2.28.0\"", st: "ok", n: L("app version", "версия приложения") },
    { k: "ch", v: "\"play\"", st: "ok", n: L("install channel: github, play, fdroid or other", "канал установки: github, play, fdroid или other") },
    { k: "sdk", v: "35", st: "ok", n: L("Android version (API level)", "версия Android (уровень API)") },
    { k: "lang", v: "\"ru\"", st: "ok", n: L("the app's interface language", "язык интерфейса приложения") },
    { k: "sys_lang", v: "\"ru\"", was: "ru-RU", st: "chg", n: L("language set in the phone settings, language only", "язык из настроек телефона, только язык") },
    { k: "region", v: "\"RU\"", was: "ru-RU", st: "chg", n: L("region set in the phone settings — not from SIM, network or address", "регион из настроек телефона — не по SIM, сети или адресу") },
    { k: "inst", v: "\"2026-09\"", was: L("3 Sep 2026, 17:22:09", "3 сен 2026, 17:22:09"), st: "chg", n: L("install date: the day in the first {{instDays}} days, then only the month", "дата установки: день в первые {{instDays}} дней, дальше только месяц") },
    { k: "from / to", v: "\"2026-12-10\" / \"2026-12-12\"", st: "ok", n: L("whole local days only, no time, no zone; today is never included", "только целые местные дни, без времени и пояса; сегодняшний день не входит") },
    { k: "days / active_days", v: "3 / 2", st: "ok", n: L("days in the period / days the VPN was on", "дней в периоде / дней, когда VPN включали") },
    { k: "act", v: "\"101\"", was: L("exact start and stop times", "точное время включений и выключений"), st: "chg", n: L("one mark per day: 1 — VPN was on that day, 0 — it was not", "по отметке на день: 1 — VPN в этот день включали, 0 — нет") },
    { k: "on_share", v: "0.5", was: L("13 h 42 min + 0 + 22 h 06 min of 72 h = 0.497", "13 ч 42 мин + 0 + 22 ч 06 мин из 72 ч = 0,497"), st: "chg", n: L("average share of the day with the VPN on, step {{shareStep}}", "средняя доля суток с VPN, шаг {{shareStep}}") },
    { k: "starts_per_day", v: "2.3", was: L("4 + 0 + 3 starts in 3 days = 2.333", "4 + 0 + 3 запуска за 3 дня = 2,333"), st: "chg", n: L("VPN starts per day, {{decimals}}", "запусков VPN в сутки, {{decimals}}") },
    { k: "f.1", v: "1", was: L("1 group", "1 группа"), st: "chg", n: L("Auto groups “Fastest”: bucket “one”", "Автогруппы «Fastest»: корзина «одна»") },
    { k: "f.600", v: "11", was: "37", st: "chg", n: L("servers in total: bucket 11–100", "серверов всего: корзина 11–100") },
    { k: "f.601", v: "2", was: "2", st: "chg", n: L("subscriptions: bucket 2–5", "подписок: корзина 2–5") },
    { k: "f.623 / f.635", v: "1 / 1", st: "ok", n: L("protocols in use: Hysteria2, VLESS — yes or no, nothing about the servers", "используемые протоколы: Hysteria2, VLESS — да или нет, ничего о серверах") },
    { k: "f.954 / 955 / 957", v: "0 / 5 / 0", was: L("phone, 6 GB, off", "телефон, 6 ГБ, выкл."), st: "chg", n: L("device kind, memory bucket 5–8 GB, system Always-on VPN: always sent", "тип устройства, корзина памяти 5–8 ГБ, системный Always-on VPN: отправляются всегда") },
    { k: "f.1000 / f.1001", v: "0.3 / 0.3", was: L("1 failure in 3 days", "1 сбой за 3 дня"), st: "chg", n: L("start failed for lack of network, per day: all networks / on Wi-Fi", "сбоев запуска из-за отсутствия сети в сутки: все сети / на Wi-Fi") },
    { k: L("f, other entries", "f, другие записи"), v: "…", st: "ok", n: L("the card shows part of “f”: a real report from this phone would also contain, for example, the share of VPN time on Wi-Fi and the subscription format, each only if it differs from the default", "в карточке показана часть «f»; в настоящем отчёте с этого телефона были бы ещё, например, доля времени VPN на Wi-Fi и формат подписки, каждое значение только если оно отличается от умолчания") },
    { k: L("Mode, IPv6, BitTorrent preset", "Режим, IPv6, пресет BitTorrent"), v: L("equal to the default", "равны умолчанию"), st: "gone", n: L("a setting left at its default is not sent", "настройка со значением по умолчанию не отправляется") },
    { k: L("Exact times, counts, names, addresses", "Точное время, точные числа, имена, адреса"), v: "—", st: "gone", n: L("are not included in the report in any form", "не входят в отчёт ни в каком виде") }
  ];

  function dbRows(stage) {
    // stage 0: just accepted; 1: after night 1; 2: after night 2; 3: deleted; 4: gone from backup
    var pend = stage >= 2 ? (stage >= 3 ? "dead" : "dead") : "fade";
    var card = stage >= 3 ? "dead" : "fade";
    return [
      { k: "id", v: "\"g_8s3fl6pJOhRGfy8MOX_g\"", was: "3b1f6c2e-8a4d-…", st: stage >= 3 ? "dead" : "hash", n: L("fingerprint of the ID; the ID itself is not stored", "отпечаток ID; сам ID не хранится") },
      { k: "ch, inst", v: "\"play\", \"2026-09\"", st: card, n: L("install channel and install month", "канал и месяц установки") },
      { k: "first_day, recv_day", v: "\"2026-12-13\", \"2026-12-13\"", st: card, n: L("days the first and the last report arrived, no time", "дни первого и последнего отчёта, без времени") },
      { k: "n_day", v: "1", st: card, n: L("reports accepted today (limit {{perId}})", "отчётов принято за сегодня (предел {{perId}})") },
      { k: "act_from, act", v: "\"2026-12-10\", \"101\"", st: card, n: L("map of days, last {{cardKeep}}: 1 VPN on, 0 not, . no report", "карта дней за последние {{cardKeep}}: 1 включали, 0 нет, . отчёта нет") },
      { k: "pend.v, dm.sdk, dm.lang", v: "\"2.28.0\", \"35\", \"ru\"", st: pend, n: L("version, Android, app language", "версия, Android, язык приложения") },
      { k: "pend.dm.sys_lang, region", v: "\"ru\", \"RU\"", st: pend, n: L("phone language and region", "язык и регион телефона") },
      { k: "pend.dm.on, st, inst", v: "\"0.50\", \"2-5\", \"2026-09\"", st: pend, n: L("share of the day as a step, starts as a bucket", "доля суток шагом, запуски корзиной") },
      { k: "pend.days, d, ad, hrs", v: "[[10,1],[11,0],[12,1]], 3, 2, 36", st: pend, n: L("new days of this report, VPN hours = 0.5 × 24 × 3", "новые дни отчёта, часы VPN = 0,5 × 24 × 3") },
      { k: "pend.f", v: "{\"1\":1,\"600\":11,\"601\":2,\"623\":1,\"635\":1,…,\"r1001\":0.3}", st: pend, n: L("the features of the report", "функции из отчёта") },
      { k: L("sender's address", "адрес отправителя"), v: "—", st: "strike", n: L("there is no column for it", "для него нет столбца") }
    ];
  }

  SM.stations = [
    {
      id: "phone",
      short: L("Counting", "Сбор на телефоне"),
      title: L("Counting: the phone keeps counters all the time", "Сбор: счётчики на телефоне ведутся всегда"),
      lead: L("The app keeps counters on the phone whether statistics are on or off. The counters record only when the VPN was on, how many times it started and which failures happened. The app does not copy the settings anywhere: it reads them only when it builds a report.",
        "Приложение ведёт счётчики на телефоне всегда, включена статистика или нет. Счётчики фиксируют только, когда был включён VPN, сколько раз он запускался и какие были сбои. Настройки приложение никуда не копирует: оно читает их только при сборке отчёта."),
      cardTitle: L("On the phone: raw counters", "На телефоне: сырые счётчики"),
      card: raw,
      sent: {
        items: [
          L("At this step the app sends nothing.", "На этом шаге приложение ничего не отправляет."),
          L("A journal of VPN sessions: start, stop and the kind of network under the tunnel (Wi-Fi, mobile, other, none). The VPN service writes it itself, so the records are correct even when the app window was closed.", "Журнал сессий VPN: старт, стоп и вид сети под туннелем (Wi-Fi, мобильная, другая, нет). Журнал ведёт сам VPN-сервис, поэтому записи верны и при закрытом окне приложения."),
          L("Event counters per day: “dictionary number → how many times”. Only the number and the count, never the text of an error.", "Счётчики событий по дням: «номер словаря → сколько раз». Только номер и число, никогда не текст ошибки."),
          L("While statistics are off, only the last {{offDays}} days are kept; with them on, up to {{period}} days.", "Пока статистика выключена, хранятся только последние {{offDays}} суток; при включённой — до {{period}} дней.")
        ],
        absent: [
          L("Server addresses, subscription links, keys, names and tags, rule values.", "Адреса серверов, ссылки подписок, ключи, имена и теги, значения правил."),
          L("Wi-Fi names, SIM, mobile network, time zone, location.", "Имена Wi-Fi, SIM, мобильная сеть, часовой пояс, место."),
          L("Sites you open and the list of installed apps: the app does not read them for statistics.", "Открываемые сайты и список установленных приложений: для статистики приложение их не читает.")
        ]
      },
      safe: [
        { m: L("The counters are kept in the app's folder that is excluded from backup; they are not included in the backup, the transfer to another device or the support dump.", "Счётчики хранятся в папке приложения, исключённой из резервного копирования; они не попадают ни в бэкап, ни в перенос на другое устройство, ни в дамп для поддержки."), a: L("The data ending up in your backups or support files.", "Попадание данных в бэкапы или файлы для поддержки.") },
        { m: L("Only kinds of network are recorded, not names; only counts, not contents.", "Записывается только вид сети, не имя; только число, не содержание."), a: L("A record of where you were and what you did.", "Запись о том, где вы были и что делали.") },
        { m: L("With statistics off, everything older than {{offDays}} days is erased.", "При выключенной статистике всё старше {{offDays}} суток стирается."), a: L("A long history kept on the phone without need.", "Хранение длинной истории на телефоне без необходимости.") }
      ],
      server: [],
      who: {
        isp: [L("Nothing about statistics.", "Ничего о статистике."), L("—", "—")],
        vpn: [L("Nothing about statistics.", "Ничего о статистике."), L("—", "—")],
        cf: [L("Nothing.", "Ничего."), L("—", "—")],
        srv: [L("Nothing.", "Ничего."), L("—", "—")],
        dev: [L("Nothing.", "Ничего."), L("—", "—")]
      },
      src: ["counters", "journal", "events", "cnt"],
      branches: []
    },
    {
      id: "ask",
      short: L("Consent", "Согласие"),
      title: L("Consent: the question is asked once", "Согласие: вопрос задаётся один раз"),
      lead: L("At first run the app shows the window “Help improve L×Box” once, with the box “Share anonymous usage statistics”. Statistics are turned on by OK with the box ticked, or by “OK, send” after the box was unticked. “No, thanks”, Back or a tap outside the window leave them off. When statistics are turned on, the app creates a random identifier (ID) on the phone.",
        "При первом запуске приложение один раз показывает окно «Help improve L×Box» с галочкой «Share anonymous usage statistics». Статистику включает кнопка OK при поставленной галочке или «OK, send», если галочку сняли. «No, thanks», Назад или нажатие вне окна оставляют её выключенной. При включении статистики приложение создаёт на телефоне случайный идентификатор (ID)."),
      cardTitle: L("On the phone: counters and a new ID", "На телефоне: счётчики и новый ID"),
      card: [{ k: L("Share usage statistics", "Share usage statistics"), v: L("on", "вкл."), st: "chg", was: L("off", "выкл.") },
        { k: "id", v: "3b1f6c2e-8a4d-4e7b-9c15-2f0a6d8e7b41", st: "new", n: L("random UUID; not derived from the device, not the identifier the app sends to subscription panels", "случайный UUID; не вычисляется из данных устройства и не совпадает с тем, что приложение отправляет панелям подписок") },
        { k: L("Send only through the VPN or proxy", "Send only through the VPN or proxy"), v: L("on (default)", "вкл. (по умолчанию)"), st: "ok" }].concat(raw.slice(0, 10)),
      sent: {
        items: [
          L("The app still sends nothing. The answer and the ID are kept in a separate statistics file, not in the app settings.", "Приложение по-прежнему ничего не отправляет. Ответ и ID хранятся в отдельном файле статистики, а не в настройках приложения."),
          L("The first report includes the last {{offDays}} days counted before the answer.", "Первый отчёт включает последние {{offDays}} суток, посчитанные до ответа.")
        ],
        absent: [
          L("Requests to any server before the answer: the app makes none.", "Запросы к серверам до ответа: приложение их не делает."),
          L("The ID is not derived from the phone's hardware or accounts and does not match any other identifier of the app.", "ID не вычисляется из оборудования или аккаунтов телефона и не совпадает ни с одним другим идентификатором приложения.")
        ]
      },
      safe: [
        { m: L("Statistics are off on every install and after every update until the answer.", "Статистика выключена на любой установке и после любого обновления до ответа."), a: L("Data sent without consent.", "Отправка данных без согласия.") },
        { m: L("Back and a tap outside the window count as “no”.", "Назад и нажатие вне окна считаются ответом «нет»."), a: L("Consent taken by accident.", "Согласие получено случайно.") },
        { m: L("In the F-Droid version the box starts unticked.", "В версии из F-Droid галочка сначала снята."), a: L("Statistics on by default for people who chose a store with strict rules.", "Статистика, включённая по умолчанию у тех, кто выбрал магазин со строгими правилами.") },
        { m: L("The switch and the ID are not in the settings backup: a restored backup does not turn statistics on on another phone.", "Галочка и ID не входят в бэкап настроек: восстановленный бэкап не включит статистику на другом телефоне."), a: L("One ID on two phones; statistics turned on without a new answer.", "Один ID на двух телефонах; включение статистики без нового ответа.") }
      ],
      server: [],
      who: {
        isp: [L("Nothing.", "Ничего."), L("—", "—")], vpn: [L("Nothing.", "Ничего."), L("—", "—")],
        cf: [L("Nothing.", "Ничего."), L("—", "—")], srv: [L("Nothing.", "Ничего."), L("—", "—")], dev: [L("Nothing.", "Ничего."), L("—", "—")]
      },
      src: ["consent", "prompt", "identity"],
      branches: ["decline"]
    },
    {
      id: "build",
      short: L("Building the report", "Сборка отчёта"),
      title: L("Building the report: exact values are rounded", "Сборка отчёта: точные значения округляются"),
      lead: L("The app builds one report covering the whole days since the last successful send. It replaces start and stop times with day marks, hours with a share of the day rounded to {{shareStep}}, counts with buckets and failures with a rate per day. Settings equal to the default are left out. Text values from the settings are never put into the report.",
        "Приложение собирает один отчёт за целые дни с последней успешной отправки. Время включений оно заменяет отметками по дням, часы — долей суток с шагом {{shareStep}}, числа — корзинами, сбои — частотой в сутки. Настройки со значением по умолчанию в отчёт не входят. Текстовые значения из настроек в отчёт не попадают."),
      cardTitle: L("The report as the app will send it (JSON)", "Отчёт в том виде, в каком его отправит приложение (JSON)"),
      card: built,
      sent: {
        items: [
          L("Header: product, random ID, app version, install channel, Android version, app language, phone language and region, install date (the day in the first {{instDays}} days, then the month).", "Шапка: продукт, случайный ID, версия приложения, канал установки, версия Android, язык приложения, язык и регион телефона, дата установки (день в первые {{instDays}} дней, дальше месяц)."),
          L("The period: first and last day, number of days, a 0/1 mark per day, the average share of the day with the VPN on, starts per day.", "Период: первый и последний день, число дней, отметка 0/1 на каждый день, средняя доля суток с VPN, запусков в сутки."),
          L("“f”: features, settings and failures as numbers of a fixed dictionary of {{dictSize}} entries, only values that differ from the default.", "«f»: функции, настройки и сбои номерами из постоянного словаря на {{dictSize}} записей, только значения, отличные от умолчания."),
          L("“See what is sent” in Settings shows this same body, decoded and as raw JSON, even with statistics off.", "«See what is sent» в настройках показывает это же тело в двух видах, с расшифровкой и как исходный JSON, даже при выключенной статистике.")
        ],
        absent: [
          L("Exact times, time zone, exact counts of servers or failures.", "Точное время, часовой пояс, точное число серверов или сбоев."),
          L("Server addresses, IPs, domains, subscription links or their hashes, names, tags, rule values, Wi-Fi names, package names, keys, location.", "Адреса серверов, IP, домены, ссылки подписок или их хеши, имена, теги, значения правил, имена Wi-Fi, имена пакетов, ключи, место."),
          L("Today: the period ends yesterday.", "Сегодняшний день: период заканчивается вчерашним днём.")
        ]
      },
      safe: [
        { m: L("Shares on a {{shareStep}} grid, rates with {{decimals}} and capped at {{rateMax}} a day, counts in buckets, dates without time.", "Доли сеткой {{shareStep}}, частоты с точностью {{decimals}} и не выше {{rateMax}} в сутки, числа корзинами, даты без времени."), a: L("Telling one person from another by an unusual exact figure.", "Отличить одного человека от другого по необычной точной цифре.") },
        { m: L("Only values different from the default are sent.", "Отправляются только значения, отличные от умолчания."), a: L("A long profile of every setting; most people send almost nothing in “f”.", "Длинный профиль всех настроек; у большинства «f» почти пустой.") },
        { m: L("Every value is a number from a fixed dictionary; a number means one thing forever.", "Каждое значение — номер из постоянного словаря; номер навсегда значит одно и то же."), a: L("Free text slipping into a report.", "Произвольный текст попадает в отчёт.") },
        { m: L("The screen and the sending use the same builder code.", "Экран и отправка используют один и тот же код сборки отчёта."), a: L("The screen showing one thing and the app sending another.", "Экран показывает одно, а приложение отправляет другое.") }
      ],
      weak: [L("The ID stays the same for up to {{idLife}}: during that time the server can tell that reports come from the same install (through the fingerprint), even though it does not know whose it is.", "ID не меняется до {{idLife}}: всё это время сервер может понять, что отчёты приходят с одной и той же установки (через отпечаток), хотя и не знает, чья она.")],
      server: [{ k: L("Report size", "Размер отчёта"), v: L("about 350 bytes for this example; the server accepts up to {{bodyMax}}", "около 350 байт у этого примера; сервер принимает до {{bodyMax}}") }],
      who: {
        isp: [L("Nothing yet.", "Пока ничего."), L("—", "—")], vpn: [L("Nothing yet.", "Пока ничего."), L("—", "—")],
        cf: [L("Nothing yet.", "Пока ничего."), L("—", "—")], srv: [L("Nothing yet.", "Пока ничего."), L("—", "—")],
        dev: [L("Nothing.", "Ничего."), L("The report: it exists only on the phone.", "Отчёт: он есть только на телефоне.")]
      },
      src: ["report", "builder", "dict", "dictjson"],
      branches: []
    },
    {
      id: "road",
      short: L("Transfer", "Передача"),
      title: L("Transfer: through your VPN server, over HTTPS", "Передача: через ваш VPN-сервер, по HTTPS"),
      lead: L("At most {{perDay}}, a random {{delay}} after the conditions are met, the app sends one HTTPS request. With “Send only through the VPN or proxy” on (the default), the app sends it only while the tunnel is up, and in proxy-only mode through the app's local proxy. So the server sees the address of your VPN server, not yours.",
        "Не чаще чем {{perDay}}, через случайные {{delay}} после выполнения условий, приложение отправляет один HTTPS-запрос. Если включён «Send only through the VPN or proxy» (по умолчанию включён), приложение отправляет запрос только при поднятом туннеле, а в режиме «только прокси» — через локальный прокси приложения. Поэтому сервер видит адрес вашего VPN-сервера, а не ваш."),
      cardTitle: L("In transit: an HTTPS request", "При передаче: HTTPS-запрос"),
      card: [
        { k: L("request", "запрос"), v: "POST https://{{host}}/v1/report", st: "ok" },
        { k: L("sender's address", "адрес отправителя"), v: L("198.51.100.20 — your VPN server", "198.51.100.20 — ваш VPN-сервер"), was: L("your real address", "ваш настоящий адрес"), st: "chg" },
        { k: L("encryption", "шифрование"), v: "TLS (HTTPS)", st: "ok", n: L("only the receiving server can read the body", "тело может прочитать только сервер-получатель") },
        { k: L("cookies", "куки"), v: L("none", "нет"), st: "ok" },
        { k: L("body", "тело"), v: L("the report from the previous step, unchanged", "отчёт с прошлого шага, без изменений"), st: "ok" },
        { k: L("rules", "правила"), v: L("one request, no redirects, at most {{answerMax}} of the answer read, {{timeout}} time-out", "один запрос, без перенаправлений, ответ читается не больше {{answerMax}}, ожидание {{timeout}}"), st: "ok" }
      ],
      sent: {
        items: [
          L("The report from the previous step, over HTTPS, to {{host}} (Cloudflare Workers).", "Отчёт с прошлого шага, по HTTPS на {{host}} (Cloudflare Workers)."),
          L("The app sends the request only while it is open or when it comes back from the background: it has no separate background job for statistics. If the app is closed, the report is sent at the next opening.", "Приложение отправляет запрос, только когда оно открыто или возвращается из фона: отдельной фоновой задачи для статистики у него нет. Если приложение закрыто, отчёт отправляется при следующем открытии.")
        ],
        absent: [
          L("Your real address, if the request actually passes through the tunnel.", "Ваш настоящий адрес, если запрос действительно проходит через туннель."),
          L("Cookies, account data, any other identifier.", "Куки, данные аккаунтов, любые другие идентификаторы.")
        ]
      },
      safe: [
        { m: L("“Send only through the VPN or proxy”, on by default.", "«Send only through the VPN or proxy», по умолчанию включено."), a: L("The server and the internet provider learning your real address.", "Сервер и оператор связи узнают ваш настоящий адрес.") },
        { m: L("A random delay of {{delay}}, not at the moment of connecting.", "Случайная задержка {{delay}}, не в момент подключения."), a: L("Matching the report with the moment the VPN was switched on.", "Сопоставление отчёта с моментом включения VPN.") },
        { m: L("HTTPS.", "HTTPS."), a: L("Reading the report in transit.", "Прочитать отчёт при передаче.") },
        { m: L("In proxy-only mode with a SOCKS-only proxy the app does not send the report, and does not send it directly either.", "В режиме «только прокси», если прокси работает только по SOCKS, приложение отчёт не отправляет, в том числе напрямую."), a: L("Sending from your real address without notice.", "Отправка с вашего настоящего адреса без предупреждения.") }
      ],
      weak: [
        L("The app checks that the tunnel is up, but not whether the request actually passes through it. Your own routing rules (Cloudflare sent direct, the default route direct, L×Box excluded from the tunnel) can route the request outside the VPN; then the server receives your real address. The server does not store it.", "Приложение проверяет, что туннель поднят, но не проверяет, проходит ли запрос через него на самом деле. Ваши собственные правила маршрутизации (Cloudflare напрямую, маршрут по умолчанию напрямую, L×Box исключён из туннеля) могут направить запрос в обход VPN; тогда сервер получит ваш настоящий адрес. Сервер его не хранит."),
        L("With “Send only through the VPN or proxy” off, the app can send the report whenever there is a network, from your real address.", "При выключенном «Send only through the VPN or proxy» приложение может отправить отчёт в любой момент, когда есть сеть, с вашего настоящего адреса.")
      ],
      server: [{ k: L("Requests", "Запросы"), v: L("one per report, at most {{perDay}} per install; all Workers of the account share {{limReq}}", "один на отчёт, не чаще {{perDay}} с установки; все Worker'ы аккаунта делят {{limReq}}") }],
      who: {
        isp: [L("An encrypted connection to your VPN server, as always.", "Зашифрованное соединение с вашим VPN-сервером, как всегда."), L("That a report is sent, its destination, its contents.", "Факт отправки отчёта, адрес назначения, содержимое.")],
        vpn: [L("A connection from you to {{host}}: the host name, the time and the size.", "Соединение от вас к {{host}}: имя хоста, время и размер."), L("The contents: HTTPS.", "Содержимое: HTTPS.")],
        cf: [L("Nothing yet.", "Пока ничего."), L("—", "—")],
        srv: [L("Nothing yet.", "Пока ничего."), L("—", "—")],
        dev: [L("Nothing.", "Ничего."), L("—", "—")]
      },
      src: ["report", "sender", "feat"],
      branches: []
    },
    {
      id: "door",
      short: L("Intake", "Приём данных"),
      title: L("Intake: the check, then a fingerprint instead of the ID", "Приём данных: проверка, затем отпечаток вместо ID"),
      lead: L("The server checks the report before any database access, so an invalid report is rejected without database access. After the check the server replaces the ID with an irreversible fingerprint; the original ID is not written to the database and does not appear in an answer or an error message. The server does not read the sender's address.",
        "Сервер проверяет отчёт до обращения к базе, поэтому некорректный отчёт отклоняется без обращений к базе. После проверки сервер заменяет ID необратимым отпечатком; исходный ID не записывается в базу и не попадает ни в ответ, ни в сообщение об ошибке. Адрес отправителя сервер не читает."),
      cardTitle: L("At intake: checked, ID replaced", "При приёме: проверено, ID заменён"),
      card: [
        { k: L("sender's address", "адрес отправителя"), v: "198.51.100.20", st: "strike", n: L("not read by the code, not logged, not stored", "код его не читает, в журналы и в базу он не попадает") },
        { k: "id", v: "g_8s3fl6pJOhRGfy8MOX_g", was: "3b1f6c2e-8a4d-4e7b-9c15-2f0a6d8e7b41", st: "hash", n: L("{{fpBits}}", "{{fpBits}}") },
        { k: L("size", "размер"), v: L("≤ {{bodyMax}} ✓", "≤ {{bodyMax}} ✓"), st: "ok" },
        { k: "from / to / days", v: L("to within {{toWindow}}; days = to − from + 1 ≤ {{period}} ✓", "to в окне {{toWindow}}; days = to − from + 1 ≤ {{period}} ✓"), st: "ok" },
        { k: "act / active_days", v: L("length 3, two 1s ✓", "длина 3, две единицы ✓"), st: "ok" },
        { k: "f", v: L("each number checked against the dictionary ✓", "каждый номер сверен со словарём ✓"), st: "ok", n: L("the server drops an unknown number or an impossible value and counts it as “dropped”; the rest is accepted", "неизвестный номер или недопустимое значение сервер отбрасывает и учитывает как «отброшено»; остальное принимается") },
        { k: L("answer", "ответ"), v: "200 {\"ok\":true,\"next\":1}", st: "ok", n: L("the app deletes the sent days; it sends the next report no earlier than in “next” days ({{nextRange}})", "приложение удаляет отправленные дни; следующий отчёт оно отправит не раньше чем через «next» суток ({{nextRange}})") }
      ],
      sent: {
        items: [
          L("From the request the server reads only the body and the path.", "Из запроса сервер читает только тело и путь."),
          L("If a descriptive value (version, channel, language) fails the check, the report is not rejected: the server replaces the value with “other” and counts the replacement.", "Если описательное значение (версия, канал, язык) не проходит проверку, отчёт не отклоняется: сервер заменяет значение на «other» и учитывает эту замену.")
        ],
        absent: [
          L("The sender's address: the code does not read it, call logs are off.", "Адрес отправителя: код его не читает, журналы вызовов выключены."),
          L("The ID itself: after this step the server works only with its fingerprint.", "Сам ID: после этого шага сервер работает только с его отпечатком.")
        ]
      },
      safe: [
        { m: L("The server replaces the ID with a fingerprint: {{fpBits}}. A UUID has {{uuidBits}} random bits, so the ID cannot be found from the fingerprint by trying values.", "Сервер заменяет ID отпечатком: {{fpBits}}. В UUID {{uuidBits}} случайных бита, поэтому подобрать ID по отпечатку нельзя."), a: L("Someone who has the database recovering the IDs.", "Восстановление ID тем, у кого есть база.") },
        { m: L("Call logs of the Worker are turned off; the code reads no address headers.", "Журналы вызовов Worker'а выключены; код не читает заголовки с адресом."), a: L("The VPN server's address being stored next to the report.", "Запись адреса VPN-сервера рядом с отчётом.") },
        { m: L("An invalid report is rejected before any database access.", "Некорректный отчёт отклоняется до обращения к базе."), a: L("Invalid data taking space in the database and using up its limits.", "Некорректные данные занимают место в базе и расходуют её лимиты.") },
        { m: L("The server can only stop the sending (“stop”), never turn it on.", "Сервер может только остановить отправку («stop»), но не включить."), a: L("A server deciding for the person.", "Сервер решает за человека.") }
      ],
      weak: [
        L("The fingerprint is computed without a secret key on purpose: if the key were lost, every ID would look new to the server and deletion would stop working. Anyone who has your ID (it is stored on your phone) can compute the fingerprint; with access to the database, they can find your record.", "Отпечаток вычисляется без секретного ключа намеренно: при потере ключа все ID стали бы для сервера новыми, и удаление данных перестало бы работать. Любой, у кого есть ваш ID (он хранится на вашем телефоне), может вычислить отпечаток; при доступе к базе он найдёт по нему вашу запись."),
        L("Cloudflare, which runs the server, sees the sender's address when it receives the request, as any host does.", "Cloudflare, на котором работает сервер, видит адрес отправителя при получении запроса, как любой хостинг.")
      ],
      server: [
        { k: L("Invalid report", "Некорректный отчёт"), v: L("{{costBroken}}; the reject counter is increased with chance {{sample}}", "{{costBroken}}; счётчик отказов увеличивается с вероятностью {{sample}}") },
        { k: L("Report from a new ID", "Отчёт нового ID"), v: "{{costNew}}" },
        { k: L("Report from a known ID", "Отчёт знакомого ID"), v: "{{costKnown}}" },
        { k: L("Merge with a part not yet counted", "Слияние с ещё не учтённой частью"), v: "{{costMerge}}" },
        { k: L("Exact repeat / over the per-ID limit", "Точный повтор / сверх предела на ID"), v: "{{costRepeat}}" },
        { k: L("Limits checked", "Какие пределы проверяются"), v: L("body ≤ {{bodyMax}}; “f” ≤ {{fMax}} entries; Android API {{sdkRange}}, otherwise “other”; {{perId}} accepted reports per ID per day; daily limits on new IDs and on reports in total", "тело ≤ {{bodyMax}}; «f» ≤ {{fMax}} записей; Android API {{sdkRange}}, иначе «other»; {{perId}} принятых отчёта на ID в сутки; суточные пределы на новые ID и на отчёты в целом") },
        { k: L("Counters of the limits", "Счётчики пределов"), v: L("approximate: written with chance {{sample}}, so a report costs 0.05 writes for them instead of 1", "приблизительные: пишутся с вероятностью {{sample}}, на отчёт это 0,05 записи вместо 1") },
        { k: L("CPU", "Процессор"), v: L("limit {{cpu}}; the fingerprint takes {{fpCpu}} (measured in Node, not in the Worker)", "предел {{cpu}}; отпечаток — {{fpCpu}} (замер в Node, не в Worker'е)") },
      ],
      who: {
        isp: [L("Nothing new.", "Ничего нового."), L("—", "—")],
        vpn: [L("Nothing new.", "Ничего нового."), L("—", "—")],
        cf: [L("Runs the server code; sees the request, the body and the sender's address (your VPN server's).", "Выполняет код сервера; видит запрос, тело и адрес отправителя (адрес вашего VPN-сервера)."), L("Your real address, when the request went through the tunnel.", "Ваш настоящий адрес, если запрос шёл через туннель.")],
        srv: [L("The body with the ID, only during the check.", "Тело с ID, только во время проверки."), L("The address: the code does not read it.", "Адрес: код его не читает.")],
        dev: [L("Nothing yet.", "Пока ничего."), L("—", "—")]
      },
      src: ["s_check", "s_code", "s_logs", "report"],
      branches: ["refused", "newid"]
    },
    {
      id: "db",
      short: L("Storage", "Хранение"),
      title: L("Storage: one record per fingerprint", "Хранение: одна запись на отпечаток"),
      lead: L("The server keeps one record per fingerprint and overwrites it with every report. Next to the record it keeps the part of the last report not yet counted. The slider shows what the server deletes over time: first the details, then the record itself {{cardKeep}} after the last report.",
        "Сервер хранит одну запись на отпечаток и перезаписывает её при каждом отчёте. Рядом с записью хранится ещё не учтённая часть последнего отчёта. Ползунок показывает, что сервер удаляет со временем: сначала подробности, а через {{cardKeep}} после последнего отчёта — саму запись."),
      cardTitle: L("In the database (table of records)", "В базе (таблица записей)"),
      card: dbRows(0),
      time: [
        { t: L("arrived (day 0)", "пришёл (день 0)"), card: dbRows(0), note: L("The report has been accepted. The record and the pending part are stored under the fingerprint. The sender's address is not stored.", "Отчёт принят. Под отпечатком хранятся запись и ожидающая часть. Адрес отправителя не хранится.") },
        { t: L("night 1, {{night}}", "ночь 1, {{night}}"), card: dbRows(1), note: L("The nightly count has added the pending part to the totals, without the ID. The part itself is still stored: the nightly count deletes only parts that arrived before yesterday, so that no extra database write is needed for every report. A new report from this phone would replace it.", "Ночной подсчёт прибавил ожидающую часть к итогам, без ID. Сама часть ещё хранится: ночной подсчёт удаляет только части, пришедшие раньше вчерашнего дня, чтобы не делать для каждого отчёта лишнюю запись в базу. Новый отчёт с этого телефона заменил бы эту часть.") },
        { t: L("night 2", "ночь 2"), card: dbRows(2), note: L("No new report came, so the second nightly count deletes the details: version, Android, languages, region, features. This happens within {{pendMax}}, even if one nightly count fails. If you send a report every day, the next report replaces this part, so the latest report is always stored next to the fingerprint.", "Нового отчёта не было, поэтому второй ночной подсчёт удаляет подробности: версию, Android, языки, регион, функции. Это происходит не позже {{pendMax}}, даже если один ночной подсчёт не выполнился. Если вы отправляете отчёт каждый день, следующий отчёт заменяет эту часть, поэтому рядом с отпечатком всегда хранится последний отчёт.") },
        { t: L("{{cardKeep}}", "{{cardKeep}}"), card: dbRows(3), note: L("No reports for {{cardKeep}}: the server deletes the record, that is the fingerprint, channel, install month and the map of days.", "Отчётов не было {{cardKeep}}: сервер удаляет запись, то есть отпечаток, канал, месяц установки и карту дней.") },
        { t: L("+{{backup}}", "+{{backup}}"), card: dbRows(4), note: L("Cloudflare keeps a point-in-time history of the database for {{backup}}; it cannot be turned off. The server does not read it. After that the record is not stored anywhere.", "Cloudflare хранит историю базы для отката на {{backup}}; отключить её нельзя. Сервер её не читает. После этого срока запись не хранится нигде.") },
        { t: L("{{idLife}}", "{{idLife}}"), card: dbRows(3), note: L("Even if you send every day, the app replaces the ID {{idLife}} after making it. The old record gets no more reports and is deleted {{cardKeep}} after its last report; so no record is kept longer than {{idLife}} plus {{cardKeep}}.", "Даже если вы отправляете отчёт каждый день, приложение меняет ID через {{idLife}} после создания. Старая запись больше не получает отчётов и удаляется через {{cardKeep}} после последнего отчёта; поэтому ни одна запись не хранится дольше, чем {{idLife}} плюс {{cardKeep}}.") }
      ],
      sent: {
        items: [
          L("Record: fingerprint, product, install channel, install month, days of the first and the last report, a map of the last {{cardKeep}} (1/0/.).", "Запись: отпечаток, продукт, канал установки, месяц установки, дни первого и последнего отчёта, карта последних {{cardKeep}} (1/0/.)."),
          L("Pending part: version, Android, app language, phone language and region, install date, share-of-day step, starts bucket, new days, VPN hours, the features. Kept up to {{pendMax}} after the last report.", "Ожидающая часть: версия, Android, язык приложения, язык и регион телефона, дата установки, шаг доли суток, корзина запусков, новые дни, часы VPN, функции. Хранится до {{pendMax}} после последнего отчёта.")
        ],
        absent: [
          L("The ID itself, the sender's address, headers, the time of arrival (only the day).", "Сам ID, адрес отправителя, заголовки, время прихода (только день)."),
          L("A secondary index or a history of reports: one record, overwritten.", "Вторичные индексы или история отчётов: одна запись, перезаписывается.")
        ]
      },
      safe: [
        { m: L("Details next to the fingerprint are kept at most {{pendMax}} after the last report.", "Подробности рядом с отпечатком хранятся не дольше {{pendMax}} после последнего отчёта."), a: L("A long profile of features tied to one fingerprint.", "Долгий профиль функций, привязанный к одному отпечатку.") },
        { m: L("The record is deleted {{cardKeep}} after the last report; the app changes the ID every {{idLife}}.", "Запись удаляется через {{cardKeep}} после последнего отчёта; приложение меняет ID каждые {{idLife}}."), a: L("A record about one person kept for years.", "Запись об одном человеке, которая хранится годами.") },
        { m: L("The days already marked in the map are not counted again.", "Дни, уже отмеченные в карте, второй раз не считаются."), a: L("A repeated or overlapping report counting a person twice.", "Повторный или перекрывающийся отчёт считает человека дважды.") }
      ],
      weak: [
        L("The phone language and region are stored in the same pending part as the features and are deleted with it: at the second nightly count, at most {{pendMax}}.", "Язык и регион телефона хранятся в той же ожидающей части, что и функции, и удаляются вместе с ней: при втором ночном подсчёте, не позже {{pendMax}}."),
        L("If a person sends a report every day, the latest full report is always stored next to their fingerprint.", "Если человек отправляет отчёт каждый день, рядом с его отпечатком всегда хранится последний полный отчёт.")
      ],
      server: [
        { k: L("Writes per report over its life", "Записей на отчёт за всю жизнь"), v: L("about {{writesPerReport}}: 1 at intake + fractions for counters, deleting the details and deleting the record", "около {{writesPerReport}}: 1 при приёме + доли на счётчики, удаление подробностей и удаление записи") },
        { k: L("Reads per report", "Чтений на отчёт"), v: "{{readsPerReport}}" },
        { k: L("Delete my data", "Delete my data"), v: "{{costDelete}}" },
        { k: L("Daily limits of the account", "Суточные лимиты аккаунта"), v: L("{{limWrite}}; {{limRead}}; {{limDb}}", "{{limWrite}}; {{limRead}}; {{limDb}}") },
        { k: L("Share used at 1,000 reports a day", "Доля при 1 000 отчётов в сутки"), v: "{{at1k}}" },
        { k: L("Share used at 10,000 reports a day", "Доля при 10 000 отчётов в сутки"), v: "{{at10k}}" }
      ],
      who: {
        isp: [L("Nothing.", "Ничего."), L("—", "—")],
        vpn: [L("Nothing.", "Ничего."), L("—", "—")],
        cf: [L("Hosts the database and its {{backup}} history.", "Хранит базу и её историю за {{backup}}."), L("The ID: only the fingerprint is there.", "ID: там только отпечаток.")],
        srv: [L("The record and the pending part under the fingerprint.", "Запись и ожидающую часть под отпечатком."), L("The ID, the address, any name.", "ID, адрес, любое имя.")],
        dev: [L("Can read the database from the command line: fingerprints, channels, install months, maps of days, the pending parts.", "Может прочитать базу из командной строки: отпечатки, каналы, месяцы установки, карты дней, ожидающие части."), L("Which phone a fingerprint belongs to: that needs the ID from the phone.", "Какому телефону принадлежит отпечаток: для этого нужен ID с телефона.")]
      },
      src: ["s_model", "s_code", "s_night", "privacy"],
      branches: ["delete", "off"]
    },
    {
      id: "night",
      short: L("Nightly count", "Ночной подсчёт"),
      title: L("Nightly count: per-device data is replaced by group totals", "Ночной подсчёт: данные отдельных устройств заменяются общими числами"),
      lead: L("Until the nightly count, the details of a report (version, Android, languages, region, features, days) are stored under one fingerprint. Once a day at {{night}} the database adds all pending parts to the daily totals in one pass. A total is a count for a group, a row like “on this day, this version from this channel: so many people”; there is no ID and no fingerprint in it. A version sent by fewer than {{minGroup}} IDs in a day is recorded as “other”. The details under the fingerprint are deleted later, at most {{pendMax}} after the last report (see the “Storage” step).",
        "До ночного подсчёта подробности отчёта (версия, Android, языки, регион, функции, дни) хранятся под одним отпечатком. Раз в сутки в {{night}} база за один проход прибавляет все ожидающие части к суточным итогам. Итог — число по группе, строка вида «в этот день у этой версии из этого канала: столько-то человек»; ID и отпечатка в нём нет. Версия, которую за сутки прислали меньше {{minGroup}} ID, записывается как «other». Подробности под отпечатком сервер удаляет позже, не позже {{pendMax}} после последнего отчёта (см. шаг «Хранение»)."),
      cardTitle: L("Daily totals: counts by group, no fingerprint; the example report adds “+1”", "Суточные итоги: числа по группам без отпечатка; отчёт из примера добавляет «+1»"),
      card: [
        { k: L("audience 10 Dec · 2.28.0 · play", "аудитория 10 дек · 2.28.0 · play"), v: L("present 1 412 (+1) · active 1 160 (+1)", "были 1 412 (+1) · включали 1 160 (+1)"), st: "ok", n: L("counted by the day of the period, not by the day of arrival", "считается по дню периода, а не по дню прихода") },
        { k: L("audience 11 Dec · 2.28.0 · play", "аудитория 11 дек · 2.28.0 · play"), v: L("present 1 398 (+1) · active 1 102 (+0)", "были 1 398 (+1) · включали 1 102 (+0)"), st: "ok" },
        { k: L("reporters 13 Dec · 2.28.0 · play", "отчитались 13 дек · 2.28.0 · play"), v: L("n 1 207 (+1) · VPN hours +36", "n 1 207 (+1) · часы VPN +36"), st: "ok" },
        { k: L("dimension region = RU", "разрез region = RU"), v: "8 940 (+1)", st: "ok" },
        { k: L("feature 635 (VLESS) = 1", "функция 635 (VLESS) = 1"), v: "6 315 (+1)", st: "ok" },
        { k: L("failure 1001 per day", "сбой 1001 в сутки"), v: L("events +0.9 (0.3 × 3 days)", "событий +0,9 (0,3 × 3 дня)"), st: "ok", n: L("failures are later shown per 100 hours with the VPN on", "сбои потом показываются на 100 часов с включённым VPN") },
        { k: L("version 2.28.0-test · 3 IDs", "версия 2.28.0-test · 3 ID"), v: "other", was: "2.28.0-test", st: "chg", n: L("fewer than {{minGroup}} IDs that day: otherwise the totals would keep, without a time limit, a row for a rare build with one person in it", "меньше {{minGroup}} ID за сутки: иначе в итогах бессрочно хранилась бы строка редкой сборки с одним человеком") },
        { k: "id", v: "—", st: "dead", n: L("there is no ID column in any total", "столбца ID нет ни в одном итоге") }
      ],
      sent: {
        items: [
          L("Totals per day: audience by day of the period; who reported, by version and channel; dimensions (Android, languages, region, install month, share of day, starts); features by version; dropped entries.", "Итоги по дням: аудитория по дням периода; кто отчитался — по версии и каналу; разрезы (Android, языки, регион, месяц установки, доля суток, запуски); функции по версиям; отброшенные записи."),
          L("Unique people per week and month, counted from the maps of days in the records, preliminary after the period and final {{prelim}} later.", "Число уникальных людей за неделю и месяц, по картам дней в записях: предварительное после конца периода и окончательное через {{prelim}}.")
        ],
        absent: [
          L("Any ID or fingerprint, any address, any time finer than a day.", "Ни ID, ни отпечатка, ни адреса, ни времени точнее суток."),
          L("A way to find the part of one report: totals hold only sums.", "Способа найти вклад одного отчёта: итоги содержат только суммы.")
        ]
      },
      safe: [
        { m: L("Totals have no ID; they are kept without a time limit.", "В итогах нет ID; они хранятся бессрочно."), a: L("Long-term figures that identify a person.", "Долгосрочные данные, по которым можно узнать человека.") },
        { m: L("Rare versions are replaced with “other” already when the totals are written.", "Редкие версии заменяются на «other» уже при записи итогов."), a: L("A row about one person kept without a time limit and not deleted by “Delete my data”.", "Строка об одном человеке, которая хранится бессрочно и не удаляется через «Delete my data».") },
        { m: L("The nightly count runs as one transaction and updates its own progress marker.", "Ночной подсчёт выполняется одной транзакцией и сам обновляет отметку о том, что уже обработано."), a: L("Figures doubled or lost when a count fails or runs twice.", "Удвоение или потеря цифр при сбое или повторном запуске подсчёта.") }
      ],
      server: [
        { k: L("When", "Когда"), v: "{{night}}" },
        { k: L("Database calls per night", "Обращений к базе за ночь"), v: L("at most {{nightCalls}} (limit 50 per run); all arithmetic is done by the database", "не больше {{nightCalls}} (предел 50 на запуск); всю арифметику делает база") },
        { k: L("Passes over the records", "Проходов по записям"), v: "{{nightPasses}}" },
        { k: L("Measured", "Замер"), v: "{{nightMeasured}}" },
        { k: L("A missed night", "Пропущенная ночь"), v: L("the next run also processes the missed data; nothing is doubled or lost; details are kept a day longer, within {{pendMax}}", "следующий запуск обрабатывает и пропущенные данные; ничего не удваивается и не теряется; подробности хранятся на сутки дольше, в пределах {{pendMax}}") }
      ],
      who: {
        isp: [L("Nothing.", "Ничего."), L("—", "—")], vpn: [L("Nothing.", "Ничего."), L("—", "—")],
        cf: [L("Hosts the totals.", "Хранит итоги."), L("Which people a total is made of.", "Из каких людей сложен итог.")],
        srv: [L("Sums by day, version, channel, dimension.", "Суммы по дню, версии, каналу, разрезу."), L("Which report gave which +1.", "Какой отчёт дал какую +1.")],
        dev: [L("Nothing yet: the page shows the totals in the morning.", "Пока ничего: страница покажет итоги утром."), L("—", "—")]
      },
      src: ["s_night", "s_model", "s_code"],
      branches: []
    },
    {
      id: "dev",
      short: L("Viewing", "Просмотр"),
      title: L("Viewing: the developer sees numbers by groups", "Просмотр: разработчик видит числа по группам"),
      lead: L("The developer looks at a password-protected page on the statistics server itself. The page reads only the group totals made by the nightly count: there are no fingerprints or IDs in them. A group with fewer than {{minGroup}} people is not shown; the threshold is applied to each row before any sums are made.",
        "Разработчик смотрит закрытую паролем страницу на самом сервере статистики. Страница читает только общие числа по группам, которые составил ночной подсчёт: отпечатков и ID в них нет. Группа меньше {{minGroup}} человек не показывается; порог применяется к каждой строке до сложения."),
      cardTitle: L("On the developer's page", "На странице разработчика"),
      card: [
        { k: L("people a day / week / month", "людей за день / неделю / месяц"), v: "1 207 / 3 940 / 7 815", st: "ok" },
        { k: L("versions", "версии"), v: "2.28.0 — 81 %, 2.27.4 — 15 %, other — 4 %", st: "ok" },
        { k: L("VLESS in use", "VLESS используют"), v: "52 %", st: "ok" },
        { k: L("start failures per 100 VPN hours", "сбоев запуска на 100 часов с VPN"), v: "0.4", st: "ok" },
        { k: L("region RU / DE / IL", "регион RU / DE / IL"), v: "74 % / 6 % / 3 %", st: "ok" },
        { k: L("region IS", "регион IS"), v: L("3 people — not shown", "3 человека — не показано"), st: "gone", n: L("fewer than {{minGroup}}", "меньше {{minGroup}}") },
        { k: L("last {{prelim}}", "последние {{prelim}}"), v: L("marked preliminary", "помечены «предварительно»"), st: "fade", n: L("reports that arrive late can still change them", "отчёты, пришедшие позже, ещё могут изменить эти цифры") },
        { k: L("your report", "ваш отчёт"), v: L("cannot be found in the totals", "найти его в итогах нельзя"), st: "dead" }
      ],
      sent: {
        items: [
          L("Alerts and a weekly summary first, then {{charts}} charts: audience, stability by version, update speed, features, new installs and retention, protocols, how people use the app, depth of settings, newcomers, devices and regions, automation.", "Сначала оповещения и сводка за неделю, затем {{charts}} графиков: аудитория, стабильность по версиям, скорость обновления, функции, новые установки и удержание, протоколы, как используют приложение, глубина настройки, новички, устройства и регионы, автоматизация."),
          L("Region and language are shown as the phone's settings, not as a place.", "Регион и язык подписаны как настройки телефона, а не как место.")
        ],
        absent: [
          L("The records table: the page does not read it.", "Таблица записей: страница её не читает."),
          L("Groups under {{minGroup}} people, raw reports, IDs, fingerprints.", "Группы меньше {{minGroup}} человек, сырые отчёты, ID, отпечатки.")
        ]
      },
      safe: [
        { m: L("A group under {{minGroup}} people is not shown; the check is made for each row before sums.", "Группа меньше {{minGroup}} человек не показывается; проверка выполняется для каждой строки до сложения."), a: L("Recognising a person in a small group or by subtracting two sums.", "Узнать человека в маленькой группе или вычитанием двух сумм.") },
        { m: L("A long password; a sign-in cookie only for this page, for {{cookie}}.", "Длинный пароль; кука входа только для этой страницы, на {{cookie}}."), a: L("Strangers reading the totals.", "Посторонние читают итоги.") },
        { m: L("The page loads nothing from other sites.", "Страница ничего не грузит с других сайтов."), a: L("The figures reaching third parties.", "Передача цифр третьим лицам.") }
      ],
      server: [
        { k: L("First full view after the night", "Первый полный просмотр после ночи"), v: "{{adminFirst}}" },
        { k: L("Every next full view", "Каждый следующий полный просмотр"), v: "{{adminNext}}" },
        { k: L("How", "Как"), v: L("each chart is computed once after the night and kept ready in the database", "каждый график считается один раз после ночи и хранится готовым в базе") },
        { k: L("Without a cookie", "Без куки"), v: L("one request from the shared limit, no database reads", "один запрос из общего лимита, без чтений базы") }
      ],
      who: {
        isp: [L("Nothing.", "Ничего."), L("—", "—")], vpn: [L("Nothing.", "Ничего."), L("—", "—")],
        cf: [L("Hosts the page and the totals.", "Хранит страницу и итоги."), L("—", "—")],
        srv: [L("Totals.", "Итоги."), L("—", "—")],
        dev: [L("Numbers by groups of {{minGroup}} or more people.", "Числа по группам от {{minGroup}} человек."), L("You: your ID is on your phone only.", "Вас: ваш ID есть только на вашем телефоне.")]
      },
      src: ["s_owner", "s_code"],
      branches: []
    }
  ];

  // ---------- branches ----------
  SM.branches = [
    {
      id: "decline", from: "ask",
      title: L("No, thanks · Back · F-Droid", "No, thanks · Назад · F-Droid"),
      steps: [
        { t: L("The box is ticked: OK", "Галочка стоит: OK"), d: L("In the versions from Google Play and GitHub the box starts ticked, and there is one button, OK: it turns statistics on and makes the ID.", "В версиях из Google Play и GitHub галочка сначала стоит, кнопка одна — OK: она включает статистику и создаёт ID.") },
        { t: L("The box is unticked", "Галочку сняли"), d: L("A red block appears under it, and OK is replaced by two buttons: “No, thanks” on the left and the highlighted “OK, send” on the right. “No, thanks” leaves statistics off; “OK, send” turns them on.", "Под ней появляется красный блок, а вместо OK — две кнопки: «No, thanks» слева и выделенная «OK, send» справа. «No, thanks» оставляет статистику выключенной; «OK, send» включает.") },
        { t: L("Back or a tap outside the window", "Назад или нажатие вне окна"), d: L("Closes the window and leaves statistics off, whatever the box shows. It counts as an answer: the app does not ask the question again.", "Закрывает окно и оставляет статистику выключенной, что бы ни показывала галочка. Это считается ответом: приложение больше не задаёт этот вопрос.") },
        { t: L("F-Droid", "F-Droid"), d: L("The box starts unticked, so the red block is visible from the start, with the text “By ticking the box you help the project grow.”", "Галочка сначала снята, поэтому красный блок виден с самого начала, в нём текст «By ticking the box you help the project grow.»") },
        { t: L("What stays on the phone", "Что остаётся на телефоне"), d: L("The counters keep working, but only the last {{offDays}} days are kept and the app sends nothing. Statistics can be turned on later in App Settings → General.", "Счётчики продолжают работать, но хранятся только последние {{offDays}} суток, и приложение ничего не отправляет. Включить статистику можно позже в App Settings → General.") }
      ],
      src: ["consent", "prompt"]
    },
    {
      id: "refused", from: "door",
      title: L("The server is busy or refuses", "Сервер занят или отказал"),
      steps: [
        { t: "400 / 413", d: L("The report fails the check (invalid structure, impossible dates) or is larger than {{bodyMax}}. The app deletes the data of that period: sending the same report again would be rejected too. The server makes no database calls.", "Отчёт не проходит проверку (неверная структура, недопустимые даты) или он больше {{bodyMax}}. Приложение удаляет данные этого периода: тот же отчёт при повторной отправке тоже был бы отклонён. Обращений к базе сервер не делает.") },
        { t: "429", d: L("More than {{perId}} reports from one ID in a day, or the ID came with another install channel or install month than its record. The server writes nothing; the answer contains “newid”: the app creates a new ID and sends the data of the same period later.", "Больше {{perId}} отчётов с одного ID за сутки или ID пришёл с другим каналом или месяцем установки, чем в его записи. Сервер ничего не записывает; в ответе есть «newid»: приложение создаёт новый ID и отправляет данные того же периода позже.") },
        { t: "503", d: L("Collection is paused, a daily limit on reports or on new IDs is reached, or the database did not answer. The server writes nothing. The app keeps collecting data and tries again in “next” days.", "Сбор приостановлен, достигнут суточный предел отчётов или новых ID, либо база не ответила. Сервер ничего не записывает. Приложение продолжает накапливать данные и повторяет попытку через «next» суток.") },
        { t: L("No answer", "Нет ответа"), d: L("Network error or time-out: the app keeps the data and tries again no earlier than in {{retryNoAnswer}}.", "Сетевая ошибка или истекло время ожидания: приложение хранит данные и повторяет попытку не раньше чем через {{retryNoAnswer}}.") },
        { t: L("“stop”", "«stop»"), d: L("The server stopped collection for this product or version. The app turns statistics off, erases the ID and keeps only the last {{offDays}} days of counters. Only the user can turn statistics on again.", "Сервер остановил сбор для этого продукта или версии. Приложение выключает статистику, стирает ID и оставляет счётчики только за последние {{offDays}} суток. Включить статистику снова может только сам пользователь.") },
        { t: L("What is lost", "Что теряется"), d: L("Nothing, if the server accepts reports again within {{period}} days: the phone keeps up to {{period}} days and sends them in one report. If the server refuses for longer, the oldest days are deleted.", "Ничего, если сервер снова начнёт принимать отчёты в течение {{period}} дней: телефон хранит до {{period}} дней и отправит их одним отчётом. Если отказы длятся дольше, самые старые дни удаляются.") }
      ],
      src: ["report", "sender", "s_addr", "s_flood"]
    },
    {
      id: "delete", from: "db",
      title: L("Delete my data", "Delete my data"),
      steps: [
        { t: L("The button", "Кнопка"), d: L("App Settings → General → Usage statistics → “Delete my data”, then “Delete”. It is there while statistics are on: it needs the ID.", "App Settings → General → Usage statistics → «Delete my data», затем «Delete». Она есть, пока статистика включена: ей нужен ID.") },
        { t: L("The request", "Запрос"), d: L("POST /v1/delete with only the product and the ID, under the same sending rules as a report: with “Send only through the VPN or proxy” on, the VPN must be on, otherwise the app shows “Could not reach the server. Try again with the VPN on.”", "POST /v1/delete только с продуктом и ID, по тем же правилам отправки, что и отчёт: при включённом «Send only through the VPN or proxy» нужен включённый VPN, иначе приложение показывает «Could not reach the server. Try again with the VPN on.»") },
        { t: L("On the server", "На сервере"), d: L("The server computes the fingerprint of the ID and deletes the record with that fingerprint: {{costDelete}}. The answer is the same whether there was a record or not, so the answer does not reveal whether an ID exists.", "Сервер вычисляет отпечаток ID и удаляет запись с этим отпечатком: {{costDelete}}. Ответ одинаковый, была запись или нет, поэтому по ответу нельзя узнать, существует ли ID.") },
        { t: L("On the phone", "На телефоне"), d: L("Only after the server accepted the request: the app erases the ID, turns statistics off and keeps only the last {{offDays}} days of the collected data. If the server refused or did not answer, nothing changes on the phone.", "Только после того, как сервер принял запрос: приложение стирает ID, выключает статистику и оставляет из накопленных данных только последние {{offDays}} суток. Если сервер отказал или не ответил, на телефоне ничего не меняется.") },
        { t: L("What remains", "Что остаётся"), d: L("Totals without ID that the report was already added to: they hold no data about one person. The deleted record can remain in Cloudflare's database history for up to {{backup}}.", "Итоги без ID, к которым отчёт уже прибавлен: в них нет данных об отдельном человеке. Удалённая запись может оставаться в истории базы у Cloudflare до {{backup}}.") },
        { t: L("Order matters", "Порядок важен"), d: L("Delete first, turn off second: turning statistics off erases the ID on the phone; without the ID the server cannot find your record, so it can no longer be deleted on request.", "Сначала удаление, потом выключение: при выключении статистики приложение стирает ID на телефоне; без ID сервер не может найти вашу запись, и удалить её по запросу уже нельзя.") }
      ],
      src: ["consent", "sender", "privacy", "s_addr"]
    },
    {
      id: "off", from: "db",
      title: L("Statistics turned off, or the app removed", "Статистику выключили или приложение удалили"),
      steps: [
        { t: L("Turned off", "Выключили"), d: L("The app sends nothing more. It erases the ID on the phone (“Statistics are off. The ID on this device is erased.”) and keeps only the last {{offDays}} days of counters. The server is not told.", "Приложение больше ничего не отправляет. Оно стирает ID на телефоне («Statistics are off. The ID on this device is erased.») и оставляет счётчики только за последние {{offDays}} суток. Серверу об этом не сообщается.") },
        { t: L("App removed or its data cleared", "Приложение удалено или данные очищены"), d: L("The ID is deleted with the app's data. It is not in Android backups and is not carried over to a new phone or a reinstall.", "ID удаляется вместе с данными приложения. Его нет в бэкапах Android, и он не переносится ни на новый телефон, ни при переустановке.") },
        { t: L("The record left on the server", "Запись, оставшаяся на сервере"), d: L("The record on the server gets no new reports and is not linked to anyone: neither the developer nor you can find it. The server deletes its details within {{pendMax}} and the whole record {{cardKeep}} after the last report.", "Запись на сервере больше не получает отчётов и ни с кем не связана: ни разработчик, ни вы её не найдёте. Подробности сервер удаляет в пределах {{pendMax}}, всю запись — через {{cardKeep}} после последнего отчёта.") },
        { t: L("Turned on again", "Снова включили"), d: L("The app creates a new random ID; for the server it is a different record.", "Приложение создаёт новый случайный ID; для сервера это другая запись.") }
      ],
      src: ["consent", "privacy", "identity"]
    },
    {
      id: "newid", from: "door",
      title: L("The server asks for a new ID", "Сервер запрашивает новый ID"),
      steps: [
        { t: L("When the server asks", "Когда сервер просит"), d: L("Three cases only: the ID came with another channel or install month than its record (one ID on two installs, or a fake); the ID went over {{perId}} reports a day; the owner set a replacement rule (for everyone created before a date, for versions up to one, or for a share of IDs).", "Только три случая: ID пришёл с другим каналом или месяцем установки, чем в записи (один ID на двух установках или подделка); ID превысил {{perId}} отчёта в сутки; владелец задал правило замены (всем, созданным до даты, версиям до такой-то или доле ID).") },
        { t: L("What the app does", "Что делает приложение"), d: L("Any answer may contain “newid”: the app creates a new random ID before the next report; the counters and the period are kept. The first accepted report with the new ID contains “re”: 1.", "В любом ответе может быть «newid»: приложение создаёт новый случайный ID перед следующим отчётом; счётчики и период сохраняются. Первый принятый отчёт с новым ID содержит «re»: 1.") },
        { t: L("What the server does", "Что делает сервер"), d: L("The server does not link the old ID with the new one. When the replacement was requested by the owner's rule, the server marks the old record as ended, so the person is not counted twice in that week and month; by “re” the server does not count the new ID among “new people of the day”.", "Сервер не связывает старый ID с новым. Если замена запрошена по правилу владельца, сервер помечает старую запись как завершённую, чтобы человек не посчитался дважды в эту неделю и месяц; по «re» сервер не учитывает новый ID среди «новых за день».") },
        { t: L("The yearly replacement", "Замена раз в год"), d: L("The app also replaces the ID by itself {{idLife}} after making it, without “re”. The server does not know about this replacement: the old record is deleted {{cardKeep}} after its last report, and in that week and month the person can be counted twice.", "Приложение меняет ID и само — через {{idLife}} после создания, без «re». Сервер об этой замене не знает: старая запись удаляется через {{cardKeep}} после последнего отчёта, и в эту неделю и месяц человек может посчитаться дважды.") }
      ],
      src: ["report", "sender", "s_newid"]
    }
  ];
})();
