import Foundation

// MARK: - Language of the interface
//
// The texts are written in Russian where they are used; `tr` gives the English one when the app is in
// English. "%@" stands for a value. A text without a translation shows up in Russian (tools/check-language.py
// finds those).

enum Language: Int, CaseIterable {
    case system, russian, english

    static var chosen = Language(rawValue: UserDefaults.standard.integer(forKey: "appLanguage")) ?? .system {
        didSet { UserDefaults.standard.set(chosen.rawValue, forKey: "appLanguage") }
    }

    /// Languages of the system for which Russian serves better than English
    private static let russianSpeaking = ["ru", "kk", "be", "ky", "uz", "tg", "tk", "tt", "ba"]

    static var isEnglish: Bool {
        switch chosen {
        case .russian: return false
        case .english: return true
        case .system:
            let first = Locale.preferredLanguages.first?.split(separator: "-").first.map(String.init) ?? "en"
            return !russianSpeaking.contains(first)
        }
    }

    static var locale: Locale { Locale(identifier: isEnglish ? "en_US" : "ru_RU") }

    var title: String {
        switch self {
        case .system: return tr("Как в системе")
        case .russian: return "Русский"
        case .english: return "English"
        }
    }
}

func tr(_ russian: String, _ values: String...) -> String {
    var s = Language.isEnglish ? english[russian] ?? russian : russian
    for v in values { if let r = s.range(of: "%@") { s.replaceSubrange(r, with: v) } }
    return s
}

private let english: [String: String] = [
    // Language
    "Как в системе": "Same as the system",
    "Язык приложения": "App language",
    "Голосовые команды тоже распознаются на выбранном языке.": "Voice commands are recognized in the chosen language too.",
    "Версия %@": "Version %@",

    // Sections
    "Aitore — Настройки": "Aitore — Settings",
    "Вибрация": "Haptics", "Enter и пробел": "Enter and Space", "Клавиши": "Keys", "Трекпад": "Trackpad", "Свайп": "Swipe",
    "Музыка": "Music", "Островок": "Island", "Текст песни": "Lyrics", "Темы караоке": "Lyrics themes",
    "Экран блокировки": "Lock screen", "Голос": "Voice", "Поддержать": "Support",

    // Haptics
    "Нет": "None", "Одиночный клик": "Single click", "Серия быстрых": "Quick series", "Длинная затухающая": "Long, fading",
    "Проверить": "Test", "Эффект": "Effect", "Сила": "Strength",
    "Подсветка: гаснет и плавно загорается": "Backlight: goes off, then fades back in",
    "Серия: число вибраций": "Series: pulses", "Серия: пауза": "Series: pause", "Затухающая: длительность": "Fading: length", " мс": " ms",
    "Пробел": "Space", "Подсветка": "Backlight", "Остальные клавиши": "Other keys", "Время плавного возврата": "Fade-in time",
    "Не вибрировать во время печати (ладони)": "Not while typing (resting palms)",
    "Касание трекпада": "Trackpad touch", "Вибрация в момент, когда палец касается трекпада": "A click the moment a finger touches the trackpad",
    "Зум": "Zoom", "Щелчки при увеличении щипком (и двойном касании двумя пальцами)": "Clicks while pinching (and on a two-finger double tap)",
    "Щелчок каждые": "A click every", "3 пальца": "3 fingers", "4 пальца": "4 fingers", "3 или 4 пальца": "3 or 4 fingers",
    "Свайп несколькими пальцами": "Multi-finger swipe", "Вибрация, когда вы проводите пальцами по трекпаду": "Haptics when you swipe across the trackpad",
    "Сколько пальцев": "Fingers", "Порог движения": "Distance needed",

    // Island
    "Показывать островок у выреза экрана": "Show the island around the notch", "Вернуть как было": "Reset",
    "Показывает, что сейчас играет. Наведите мышь — откроется плеер.": "Shows what is playing. Point at it to open the player.",
    "Эквалайзер": "Equalizer", "Плавность": "Smoothness",
    "По звуку (захват звука, ~1–2 % CPU)": "Real sound (audio capture, ~1–2% CPU)", "Анимация (экономно, без захвата звука)": "Animation (saves power, no capture)", "Выключен": "Off",
    "Слушает только плеер, а не все звуки Mac. На паузе захват полностью выключен.\n«По звуку» попросит доступ «Запись звука системы».":
        "Listens to the player only, not to every sound. On pause the capture is fully off.\n“Real sound” asks for “System Audio Recording” access.",
    "Откуда брать музыку": "Where the music comes from", "Другие плееры: Яндекс Музыка, Tidal, Deezer…": "Other players: Yandex Music, Tidal, Deezer…", "Музыка в браузере": "Music in the browser",
    "Если играет несколько, показывается тот, что включили последним. Видео, звонки\nи подкасты не показываются. В браузере музыка узнаётся по артисту и альбому.":
        "If several play, the one started last is shown. Videos, calls and podcasts are not.\nIn a browser, music is recognized by its artist and album.",
    "Цвета из обложки": "Colors from the cover", "Полоски эквалайзера": "Equalizer bars", "Один цвет": "One color", "Свой у каждой полоски": "One for each bar", "Градиент": "Gradient",
    "Цвета полосок переливаются": "Bar colors flow", "Градиент на кнопках и ползунке": "Gradient on buttons and slider",
    "Туман с точками": "Mist with dots", "Переливы": "Flowing colors", "Точки": "Dots", "Скорость тумана": "Mist speed", "Количество тумана": "Amount of mist",
    "Открывать при входе": "Open at Login", "Обновления": "Updates", "Состояние": "Status", "Дать доступ к клавишам…": "Allow access to the keyboard…", "Запущено из «Загрузок» — перенесите в «Программы»": "Running from Downloads: move it to Applications",
    "Открывать при входе в систему": "Open at login", "Открывать Aitore при входе в систему?": "Open Aitore at login?", "Тогда после перезагрузки Mac её не придётся запускать вручную. Изменить это можно в настройках.": "Then you won't have to start it by hand after restarting the Mac. You can change this in the settings.", "Открывать": "Open at Login", "Не нужно": "No Thanks",
    "Фон под музыку": "Background to the music", "Как фон слушает музыку": "How the background listens to the music", "Отметьте один фон или несколько: они рисуются вместе.": "Tick one background or several: they are drawn together.", "Если ничего не отмечено": "If none is ticked", "Горы": "Mountains", "Кольцо": "Ring", "Водопад": "Waterfall", "Зеркальная волна": "Mirrored wave", "Туман слушает музыку": "The mist listens to the music", "Общая сила": "Overall strength", "Басы": "Bass", "Барабаны": "Drums", "Подстраивать строки под голос (пробно)": "Move the lines to the voice (experimental)", "Голос и мелодия": "Voice and melody", "Шум": "Noise",
    "Главное — голос, без него мелодия: светлая лента идёт вверх и вниз за нотами.\nНа шуме частицы опускаются сверху. Нужен доступ «Запись звука системы».": "The voice comes first, without it the melody: a bright ribbon rises and falls with\nthe notes. On noise specks sink from above. Needs “System Audio Recording” access.", "Движение точек": "Movement of the dots", "Волны по точкам": "Waves in the dots", "Сила волн": "Wave strength", "Пульсация точек": "Pulsing dots", "Сила пульсации": "Pulse strength", "Смена цвета": "Color change",
    "Всё это — для фонов из точек. Цвета берутся с обложки и меняются\nне спеша, 0 % — не меняются. На паузе всё замирает.": "All of this is for the backgrounds made of dots. The colors come from the cover\nand change slowly; 0% keeps them. On pause everything stands still.", "Скорость перелива": "Flow speed",
    "Если на обложке один цвет, берутся его оттенки. На паузе ничего не движется.": "If the cover has one color, its shades are used. Nothing moves on pause.",
    "Свёрнутый": "Collapsed", "Раскрытый": "Expanded", "Ширина по бокам выреза": "Width beside the notch", "Высота ниже выреза": "Height below the notch", "Ширина": "Width", "Высота": "Height",
    "Пример наверху меняется сразу. Если кнопки не помещаются, островок сам станет шире.": "The example above changes at once. If the buttons don't fit, the island gets wider.",
    "Строка песни": "Song line", "Показывать строку под кнопками": "Show the line below the buttons", "Размер строки": "Line size", "Цвет строки": "Line color",
    "Белый": "White", "Цвет обложки": "Cover color", "Перелив из обложки": "Flowing cover colors",
    "Видна на раскрытом островке, если у текста песни есть тайм-коды.": "Shown on the expanded island when the lyrics have line times.",
    "Какую включить?": "Which one?", "Какую включить? Скажите или нажмите": "Which one? Say it or click", "Хорошо, не включаю": "OK, never mind",
    "Переспрашивать, если не ясно, какой трек нужен": "Ask when it isn't clear which song you mean",
    "На островке появятся варианты, и сразу включится микрофон: скажите «вторую»,\nназовите исполнителя или нажмите. Без ответа включится первый.": "The island shows the options and the microphone turns on at once: say “the second one”,\nname the artist or click. Without an answer the first one plays.",
    "Громкость": "Volume",
    "Кнопки": "Buttons", "Размер кнопок": "Button size", "Слева": "Left", "Справа": "Right", "Скрыта": "Hidden",
    "Лайк": "Like", "Текст песни (TT)": "Lyrics (TT)", "Микрофон": "Microphone", "Перемешать": "Shuffle", "Повтор": "Repeat",
    "Слушаю…": "Listening…", "Название песни": "Song title", "Исполнитель": "Artist", "Голосовая команда: «включи альбом …»": "Voice command: “play the album …”", "Открыть в %@": "Open in %@",

    // Lyrics
    "По левому краю": "Left", "По центру": "Centered", "Показать / скрыть окно": "Show / hide the window", "Окно с текстом песни": "Lyrics window",
    "Открывается кнопкой TT в островке. Тяните за край или угол, чтобы изменить\nразмер окна, и за текст, чтобы его передвинуть. Щипок на трекпаде меняет размер букв.":
        "Opens with the TT button in the island. Drag an edge or a corner to resize the window,\ndrag the text to move it. Pinch on the trackpad to change the text size.",
    "Размер текста": "Text size", "Непрозрачность фона": "Background opacity",
    "0 % — фона нет, виден только светящийся текст. Наведите мышь на текст,\nчтобы появились рамка и кнопки.": "0% means no background, only the glowing text. Point at the text\nto see the frame and the buttons.",
    "Свечение строки": "Line glow", "Скругление углов": "Corner radius", "Выравнивание": "Alignment", "Текущая строка в цвет обложки": "Current line in the cover color",
    "Разноцветные строки, если обложка разноцветная": "Multicolored lines for multicolored covers", "Держать поверх всех окон": "Keep above other windows",
    "Караоке": "Karaoke", "Сдвиг строк": "Line offset",
    "Если строки загораются поздно, двигайте вправо, если рано — влево.\nНажмите на строку, чтобы перемотать песню к ней.": "If lines light up late, move it right; if early, left.\nClick a line to jump to it in the song.",
    "Так выглядят прошлые строки": "Past lines look like this", "Эту строку сейчас поют": "This line is being sung", "Эта будет следующей": "This one comes next", "И ещё одна за ней": "And one more after it",
    "Закрыть": "Close", "Ищу текст…": "Looking for lyrics…", "Текст этой песни не найден": "No lyrics found for this song", "Нет связи с LRCLIB": "Can't reach LRCLIB", "Ничего не играет": "Nothing is playing",

    // Themes
    "Падают": "Fall", "Поднимаются": "Rise", "Парят": "Drift", "Над текстом": "Above the text", "Под текстом": "Behind the text",
    "На буквах": "On the letters", "Под строкой": "Below the line", "И там и там": "Both", "Новая тема": "New theme", "Новый год": "New Year",
    "Нужен API-ключ: раздел «Голос» → «Умный помощник».": "An API key is needed: Voice → Smart assistant.", "Придумываю тему…": "Creating the theme…", "Меняю тему…": "Changing the theme…",
    "Не получилось: %@": "That didn't work: %@", "нет ответа": "no answer", "Готово, тема изменена.": "Done, the theme has changed.", "Готово. Допишите слова, по которым узнавать песни.": "Done. Now add words that tell its songs.", "Готово.": "Done.",
    "Темы украшают окно с текстом для подходящих песен. Опишите тему словами, ИИ её соберёт.": "Themes decorate the lyrics of matching songs. Describe one in words and the AI builds it.",
    "Например: для грустных песен дождь под текстом и синее свечение": "For example: rain behind the text and a blue glow for sad songs",
    "Создать тему": "Create a theme", "Изменить «%@»": "Change “%@”", "Отменить": "Undo", "для всех песен": "for every song", "слов: %@": "words: %@", "Удалить тему": "Delete the theme", "Вернуть новогоднюю тему": "Bring back the New Year theme",
    "Сохранить": "Save", "Сохранено ✓": "Saved ✓", "Изменения сохраняются и сами": "Changes are also saved by themselves", "Название": "Name", "Что летает": "What flies",
    "Эмодзи через пробел, * — мягкая снежинка. Пусто — ничего не летает.": "Emoji with spaces between; * is a soft snowflake. Empty: nothing flies.",
    "Движение": "Motion", "Количество": "Amount", "Скорость": "Speed", "Размер": "Size", "Снег на тексте": "Snow on the text", "Сугроб внизу": "Snowdrift below", "Шапки на буквах": "Hats on letters", "Шапка и снег в островке": "Hat and snow in the island",
    "Новогодние": "Santa hats", "Свой эмодзи": "Your own emoji", "Сколько букв": "How many letters", "По углам": "In the corners", "ничего": "nothing", "Убрать": "Remove", "Для всех песен": "For every song", "Слова песен": "Song words",
    "Тема включится, если слово есть в названии, альбоме или имени артиста либо часто встречается в тексте.": "The theme shows when a word is in the title, album or artist, or comes up often in the lyrics.",

    // Lock screen
    "Размытая обложка": "Blurred cover", "Сплошной цвет": "Solid color", "Градиент из цветов обложки": "Gradient of the cover colors", "Караоке на экране блокировки": "Lyrics on the lock screen",
    "Появляется сам, когда Mac заблокирован (⌃⌘Q) и играет музыка. Пароль вводится как обычно.": "Appears by itself when the Mac is locked (⌃⌘Q) and music plays. Your password is typed as usual.",
    "Показывать на экране блокировки": "Show on the lock screen", "Показать на весь экран на 6 секунд": "Show full screen for 6 seconds", "Фон": "Background", "Затемнение фона": "Background dimming",
    "Текст песни справа": "Lyrics on the right", "Часы и дата": "Clock and date",
    "Управлять музыкой мышью": "Control the music with the mouse",
    "Кнопки под обложкой, перемотка, нажатие на строку. Нажатие на обложку убирает и возвращает текст. Нажимать сможет любой, кто подойдёт к Mac.": "Buttons under the cover, seeking, clicks on a line. A click on the cover hides the lyrics and brings them back. Anyone at the Mac can use them.",
    "Соседние обложки каруселью": "Neighbouring covers as a carousel",
    "Видны уже сыгравшие песни. Чтобы видеть и следующую, выйдите из Spotify в разделе «Голос» и войдите снова.": "Songs already played are shown. To see the next one too, log out of Spotify in the “Voice” section and log in again.",
    "Скрывать, когда музыка на паузе": "Hide when the music is paused",
    "Показывать место пароля, только когда тронешь мышь или клавиатуру": "Show the password area only when you touch the mouse or keyboard",
    "Не гасить экран, пока играет музыка (сильнее расходует батарею)": "Keep the display on while music plays (uses more battery)", "Введите пароль": "Enter Password",

    // Voice
    "Client ID из Spotify Developer": "Client ID from Spotify Developer", "Spotify: вход выполнен ✓": "Spotify: logged in ✓", "Выйти": "Quit", "Выйти из Spotify": "Log out", "Spotify: не подключён": "Spotify: not connected", "Войти в Spotify…": "Log in to Spotify…",
    "Умный помощник (по желанию)": "Smart assistant (optional)", "ключ сохранён — вставьте новый, чтобы заменить": "key saved; paste a new one to replace it", "sk-or-… или sk-ant-…": "sk-or-… or sk-ant-…",
    "%@: включён ✓": "%@: on ✓", "Выключен (работает простой разбор фраз)": "Off (simple commands still work)",
    "Это не ключ: он начинается с sk-or- или sk-ant-. Скопируйте его целиком": "Not a key: it starts with sk-or- or sk-ant-. Copy all of it", "Вставить": "Paste", "Удалить ключ": "Remove the key", "API-ключ": "API key",
    "Кнопка с микрофоном в островке. Скажите: «включи альбом Master of Puppets»,\n«поставь плейлист для учёбы», «включи артиста Metric», «пауза», «дальше».":
        "The microphone button in the island. Say “play the album Master of Puppets”,\n“play a playlist for studying”, “play the artist Metric”, “pause”, “next”.",
    "Речь распознаёт macOS. Spotify нужен только для поиска — один раз:": "macOS recognizes the speech. Spotify is needed for searching; set it up once:",
    "1. Откройте developer.spotify.com → Dashboard → Create app.\n2. В Redirect URIs добавьте адрес ниже, отметьте Web API, сохраните.\n3. Скопируйте Client ID сюда и нажмите «Войти в Spotify».":
        "1. Open developer.spotify.com → Dashboard → Create app.\n2. Add the address below to Redirect URIs, tick Web API, save.\n3. Copy the Client ID here and click “Log in to Spotify”.",
    "С ключом Anthropic понимает свободные просьбы («поставь что-нибудь бодрое»,\n«что сейчас играет?»), помнит последние команды и отвечает текстом.\nБесплатно: ключ OpenRouter (openrouter.ai → Keys), бесплатные модели с лимитами.\nПлатно: ключ Anthropic (platform.claude.com) — Claude Haiku 5.5.\nКлюч хранится в связке ключей macOS.":
        "With an AI key it understands free requests (“play something upbeat”,\n“what is this song?”), remembers recent commands and answers in text.\nFree: an OpenRouter key (openrouter.ai → Keys), free models with limits.\nPaid: an Anthropic key (platform.claude.com), Claude Haiku 5.5.\nThe key is kept in the macOS keychain.",
    "сначала вставьте Client ID": "paste the Client ID first", "порт %@ занят": "port %@ is in use", "Aitore: вход в Spotify выполнен. Окно можно закрыть.": "Aitore: logged in to Spotify. You can close this window.",
    "Aitore: не удалось войти в Spotify. Попробуйте ещё раз из настроек.": "Aitore: could not log in to Spotify. Try again from the settings.", "вход отменён": "login cancelled", "нет связи со Spotify": "can't reach Spotify",
    "Любимые треки": "Liked Songs", "OpenRouter (бесплатная модель)": "OpenRouter (free model)", "непонятный ответ ИИ": "unclear answer from the AI", "Не могу с этим помочь": "I can't help with that", "нет API-ключа": "no API key",
    "нет связи с %@": "can't reach %@", "%@ ответил %@": "%@ answered %@", "неверный API-ключ": "wrong API key", "лимит бесплатных запросов, попробуйте позже": "free request limit reached, try later", "непонятный ответ %@": "unclear answer from %@",
    "Нет доступа к распознаванию речи": "No access to speech recognition", "Нет доступа к микрофону": "No access to the microphone", "Распознавание речи недоступно": "Speech recognition is unavailable",
    "Микрофон не найден": "No microphone found", "Микрофон не запускается": "The microphone doesn't start", "Ничего не услышал": "I didn't hear anything", "Думаю…": "Thinking…", "Не понял: %@": "I didn't get: %@",
    "Пауза": "Paused", "Играю": "Playing", "Следующий трек": "Next track", "Предыдущий трек": "Previous track", "Войдите в Spotify: Настройки → Голос": "Log in to Spotify: Settings → Voice",
    "Это пока работает только со Spotify": "This works only with Spotify for now", "Сначала включите какой-нибудь трек": "Play a track first", "Ищу другой трек из альбома…": "Looking for another track from the album…", "Ищу другой трек…": "Looking for another track…",
    "Не нашёл другого трека": "No other track found", "Включаю ": "Playing ", "другой трек": "another track", "Ищу: %@…": "Searching: %@…", "Не нашёл: %@": "Not found: %@", "Других вариантов не нашёл": "No other matches found", "альбом": "the album", "плейлист": "the playlist", "артиста": "the artist",

    // Welcome
    "Показать знакомство": "Show the welcome",
    "Пропустить всё": "Skip all", "Пропустить": "Skip", "Дальше": "Next", "Продолжить": "Continue", "Начать": "Start",
    "Здравствуйте, *это Aitore*": "Hello, *this is Aitore*", "Назад": "Back", "%@ из %@": "%@ of %@", "Музыка у выреза вашего Mac": "Music at the notch of your Mac",
    "«Включи\nдругой трек»": "“Play\nanother song”", "Перемешать, повтор": "Shuffle, repeat",
    "Наведите мышь на вырез, *и откроется плеер*": "Point at the notch *to open the player*",
    "Караоке *в вашем стиле*": "Lyrics *in your style*", "Без темы": "No theme", "Дождь": "Rain",
    "Откройте текст": "Open the lyrics", "Кнопка TT на островке": "The TT button on the island",
    "Тема включится сама": "A theme comes by itself", "Новогодняя ждёт песен про Новый год": "New Year waits for songs of the season",
    "Придумайте свою": "Make your own", "Опишите её словами, нужен ключ ИИ": "Describe it in words, needs an AI key",
    "Меняйте вручную": "Change it by hand", "Снег, шапки, цвета и количество": "Snow, hats, falling things, amount",
    "Всё это в настройках: «Темы караоке» и «Текст песни»": "All of this is in the settings: Lyrics themes and Lyrics",
    "Что умеет *Aitore*": "What Aitore *can do*", "Плеер у выреза: пауза, перемотка, лайк": "A player at the notch: pause, seek, like", "Текст песни строка за строкой, с темами": "Lyrics line by line, with themes",
    "Обложка и караоке на закрытом Mac": "The cover and the lyrics on a locked Mac", "Двигается под настоящий звук песни": "Moves with the real sound of the song", "Скажите «Включи…», найдёт в Spotify": "Say “Play…”, it finds it in Spotify",
    "Умный помощник": "Smart assistant", "Понимает просьбы своими словами": "Understands requests in your words", "Трекпад отвечает на Enter и пробел": "The trackpad answers Return and Space",
    "Клавиши гаснут и плавно загораются": "Keys go dark and softly light up", "Работает со Spotify, Apple Music, Яндекс Музыкой и музыкой в браузере": "Works with Spotify, Apple Music, Yandex Music and music in the browser",
    "Что *разрешить*": "What *to allow*", "Решать вам. Это можно сделать и позже": "It's up to you. You can do it later too",
    "Клавиатура": "Keyboard", "Вибрация при нажатии клавиш": "Haptics when you press keys", "Вибрация при нажатии клавиш. Aitore перезапустится": "Haptics when you press keys. Aitore will restart",
    "Микрофон и речь": "Microphone and speech", "Голосовые команды, только по кнопке": "Voice commands, only when you press the button",
    "Звук плеера": "Sound of the player", "Эквалайзер в такт музыке": "An equalizer that moves with the music", "Откройте Spotify или Музыку и нажмите ещё раз": "Open Spotify or Music and click again",
    "Spotify и Музыка": "Spotify and Music", "Управление песнями с островка": "Control songs from the island", "macOS спросит сама": "macOS will ask",
    "Разрешить": "Allow", "Разрешено": "Allowed",
    "Ваш пропуск *в Spotify*": "Your pass *to Spotify*",
    "Spotify просит об этом небольшие приложения.\nС Client ID Aitore найдёт музыку по вашему голосу.": "Spotify asks small apps for this.\nWith a Client ID, Aitore finds music by your voice.",
    "Один раз": "Only once", "Пара минут": "A few minutes", "Видите только вы": "Only you see it", "Вход выполнен": "Logged in",
    "Островок и караоке работают и без него": "The island and the lyrics work without it",
    "Как получить *Client ID*": "How to get *a Client ID*", "Войдите на сайт Spotify": "Log in on Spotify's site", "Открыть сайт": "Open the site",
    "Нажмите Create app. Имя и описание любые": "Click Create app. Any name and description will do", "Добавьте в Redirect URIs": "Add to Redirect URIs",
    "Отметьте Web API и нажмите Save": "Tick Web API and click Save", "Вставьте Client ID": "Paste the Client ID", "Войти": "Log in",
    "Подтвердите вход в браузере": "Confirm the login in your browser", "Spotify требует, чтобы у владельца приложения был Premium": "Spotify requires the owner of the app to have Premium",
    "Умный *помощник*": "Smart *assistant*", "Поставь что-нибудь бодрое": "Play something upbeat", "Включаю!": "Here it comes!",
    "С ключом Aitore понимает просьбы своими словами.\nКлюч OpenRouter бесплатный, и он не обязателен.": "With a key, Aitore understands requests in your own words.\nAn OpenRouter key is free, and it is optional.",
    "Ключ сохранён": "Key saved", "Получить ключ": "Get a key", "Помощник включён": "The assistant is on", "Ключ хранится в связке ключей macOS": "The key is kept in the macOS Keychain",
    "*Готово*": "*All set*", "Попробуйте сами: наведите мышь на вырез": "Try it: point at the notch", "Островок появляется, когда играет музыка": "The island appears while music is playing",

    // Font of the song
    "Шрифт текста": "Font of the lyrics", "Обычный": "Usual", "Под жанр песни": "To fit the genre",
    "Один для караоке, экрана блокировки и строки в островке. «Под жанр песни» сам\nвыбирает шрифт по жанру артиста. Если в шрифте нет нужной буквы, строка пишется обычным.": "The same in the lyrics window, on the lock screen and in the island. \"To fit the genre\"\npicks a font by the artist's genre. A line with a letter the font lacks uses the usual one.",

    // Counter
    "%@ сейчас": "%@ now", "%@ всего": "%@ in all",
    "Сколько людей пользуются Aitore сейчас и сколько всего. Каждый считается один раз, обновления не прибавляются.": "How many people use Aitore now and how many in all. Everybody counts once, updates add nothing.",
    "Считать меня среди тех, кто пользуется Aitore": "Count me among those who use Aitore",
    "Раз в 10 минут отправляется случайный номер, придуманный на этом Mac.\nНи имени, ни музыки, ни чего-либо ещё.": "Every 10 minutes a random number made up on this Mac is sent.\nNo name, no music, nothing else.",

    // Support
    "QR-код: ": "QR code: ", "Скопировано ✓": "Copied ✓", "Скопировать": "Copy", "Открыть": "Open",
    "Aitore бесплатный, и все функции открыты сразу. Если он вам нравится, можно поддержать его развитие. Спасибо!": "Aitore is free, with every feature included. If you like it, you can support its development. Thank you!",
    "Банковской картой.\nСумма любая.": "By bank card.\nAny amount.", "TON или USDT, только в сети TON.\nПеревод из другой сети потеряется.": "TON or USDT, on the TON network only.\nTransfers from other networks are lost.",

    // Menus
    "Правка": "Edit", "Вырезать": "Cut", "Выбрать всё": "Select All", "Окно": "Window", "Настройки…": "Settings…",
    
    "Вибрация: прямой доступ к трекпаду": "Haptics: direct trackpad access", "Вибрация: fallback (только при касании трекпада)": "Haptics: fallback (only while touching the trackpad)",
    "Касание трекпада: определяется": "Trackpad touch: detected", "Касание трекпада: недоступно": "Trackpad touch: unavailable", "Обновлять автоматически": "Update automatically", "Уведомлять об обновлениях": "Notify about updates",
    "Aitore обновилась до %@": "Aitore was updated to %@", "Нажмите, чтобы посмотреть, что нового.": "Click to see what's new.",
    "Aitore не смогла обновиться до %@": "Aitore couldn't update to %@", "Причина: %@. Нажмите, чтобы скачать вручную.": "Reason: %@. Click to download it by hand.",
    "новая версия не заменила старую": "the new version did not replace the old one",
    "Новогодние шапка и снег в островке и туман с точками в караоке.": "A Santa hat and snow in the island, mist with dots behind the lyrics.",
    "Клавиши: слежение работает": "Keys: working", "Клавиши: нет доступа Input Monitoring": "Keys: no Input Monitoring access",
    "Подсветка: недоступна": "Backlight: unavailable", "Подсветка: выключена — включите её, чтобы был эффект": "Backlight: off. Turn it on to see the effect", "Подсветка: работает": "Backlight: working",
    "Проверить обновления…": "Check for updates…", "Версия %@ — проверить обновления…": "Version %@: check for updates…", "Проверяю обновления…": "Checking for updates…", "Версия %@ — обновлений нет": "Version %@: up to date",
    "Установить обновление %@…": "Install update %@…", "Устанавливаю обновление %@…": "Installing update %@…", "Обновление: %@ — повторить": "Update: %@. Try again", "Обновления отключены: %@": "Updates are off: %@",

    // Updater
    "нет связи с GitHub": "can't reach GitHub", "GitHub ответил %@": "GitHub answered %@", "не удалось установить %@ автоматически": "%@ could not be installed automatically", "не удалось скачать обновление": "the update could not be downloaded",
    "не удалось сохранить обновление": "the update could not be saved", "архив не распаковывается": "the archive can't be unpacked", "в архиве нет приложения": "there is no app in the archive", "в архиве другое приложение": "the archive holds another app",
    "версия в архиве (%@) не новее текущей": "the version in the archive (%@) is not newer", "подпись обновления не совпадает с подписью приложения": "the update is signed by someone else", "не удалось запустить установку": "the installation could not be started",
    "приложение запущено не из .app": "not running from an .app", "перенесите приложение в «Программы» и откройте заново": "move the app to Applications and open it again", "нет прав на запись в %@": "no permission to write to %@", "сборка без постоянной подписи": "a build without a permanent signature",
]
