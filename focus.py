# focus.py — страж фокуса для macOS.
#
# Задача одна: знать, какое окно сейчас впереди, и совпадает ли оно с тем,
# куда пользователь разрешил печатать. Клавиатурные события в macOS всегда
# уходят в активное окно — выбрать адресата нельзя. Значит единственная
# честная защита — не печатать, когда впереди не то окно.
#
# Два источника данных:
#   NSWorkspace — активное приложение. Работает всегда, разрешений не просит.
#   Quartz CGWindowList — список окон и их заголовки. Заголовки ЧУЖИХ окон
#   система отдаёт только при выданном разрешении «Запись экрана»; без него
#   kCGWindowName приходит пустым, и мы честно откатываемся на уровень
#   приложения вместо того, чтобы притворяться, что следим за вкладкой.

from typing import Optional, Dict, List, Any

_IMPORT_ERROR: Optional[str] = None

try:
    from AppKit import NSWorkspace  # type: ignore
    import Quartz  # type: ignore
except Exception as e:  # pragma: no cover - зависит от платформы
    NSWorkspace = None  # type: ignore
    Quartz = None  # type: ignore
    _IMPORT_ERROR = str(e)


def available() -> bool:
    """Доступен ли страж вообще (macOS + поставленный pyobjc)."""
    return NSWorkspace is not None and Quartz is not None


def import_error() -> Optional[str]:
    return _IMPORT_ERROR


# ---------------------------------------------------------------- разрешения

_screen_cache: Dict[str, Any] = {"at": 0.0, "value": None}
_SCREEN_CACHE_TTL = 5.0


def screen_recording_ok() -> bool:
    """Выдано ли «Запись экрана».

    Нужно исключительно ради заголовков чужих окон — ничего не снимается
    и никуда не отправляется. Без него страж работает, но различает только
    приложения: уход из Chrome в Word поймает, переключение вкладки внутри
    Chrome — нет.

    Ответ кэшируем: статус спрашивается на каждом обновлении панели, то есть
    после каждого напечатанного слова, а системный вызов бесплатным не бывает.
    """
    import time as _t

    if not available():
        return False

    now = _t.time()
    if _screen_cache["value"] is not None and (now - _screen_cache["at"]) < _SCREEN_CACHE_TTL:
        return bool(_screen_cache["value"])

    preflight = getattr(Quartz, "CGPreflightScreenCaptureAccess", None)
    if preflight is None:
        # До macOS 10.15 разрешение не требовалось вовсе.
        value = True
    else:
        try:
            value = bool(preflight())
        except Exception:
            value = False

    _screen_cache["at"] = now
    _screen_cache["value"] = value
    return value


def request_screen_recording() -> bool:
    """Показать системный запрос «Запись экрана».

    macOS показывает диалог один раз за жизнь бинарника; дальше он молча
    возвращает False, и пользователю нужно идти в Системные настройки руками.
    """
    if not available():
        return False
    req = getattr(Quartz, "CGRequestScreenCaptureAccess", None)
    if req is None:
        return True
    try:
        return bool(req())
    except Exception:
        return False


# ---------------------------------------------------------------- текущее состояние

def frontmost_app() -> Optional[Dict[str, Any]]:
    """Приложение, которое сейчас впереди."""
    if not available():
        return None
    try:
        app = NSWorkspace.sharedWorkspace().frontmostApplication()
        if app is None:
            return None
        return {
            "pid": int(app.processIdentifier()),
            "app": str(app.localizedName() or ""),
            "bundle": str(app.bundleIdentifier() or ""),
        }
    except Exception:
        return None


def _raw_windows() -> List[Any]:
    if not available():
        return []
    try:
        opts = (
            Quartz.kCGWindowListOptionOnScreenOnly
            | Quartz.kCGWindowListExcludeDesktopElements
        )
        return list(Quartz.CGWindowListCopyWindowInfo(opts, Quartz.kCGNullWindowID) or [])
    except Exception:
        return []


def list_windows() -> List[Dict[str, Any]]:
    """Окна, в которые осмысленно печатать, в порядке от переднего к заднему.

    Отсекаем слой != 0 (меню, док, оверлеи, тени), окна без размера и
    служебную мелочь — иначе список превращается в свалку из полусотни
    невидимых элементов, и выбрать в нём нечего.
    """
    out: List[Dict[str, Any]] = []
    seen = set()
    for w in _raw_windows():
        try:
            if int(w.get("kCGWindowLayer", 0) or 0) != 0:
                continue
            bounds = w.get("kCGWindowBounds") or {}
            width = float(bounds.get("Width", 0) or 0)
            height = float(bounds.get("Height", 0) or 0)
            if width < 120 or height < 80:
                continue

            number = int(w.get("kCGWindowNumber", 0) or 0)
            if number in seen:
                continue
            seen.add(number)

            out.append(
                {
                    "number": number,
                    "pid": int(w.get("kCGWindowOwnerPID", 0) or 0),
                    "app": str(w.get("kCGWindowOwnerName") or ""),
                    "title": str(w.get("kCGWindowName") or ""),
                }
            )
        except Exception:
            continue
    return out


def frontmost_window() -> Optional[Dict[str, Any]]:
    """Активное окно: активное приложение плюс его самое переднее окно.

    Собирается из двух источников намеренно. NSWorkspace про приложение не
    врёт никогда, а CGWindowList без «Записи экрана» отдаст пустой заголовок —
    в этом случае вернём запись с пустым title, и матчинг сам поймёт, что
    сверять заголовки нечем.
    """
    app = frontmost_app()
    if app is None:
        return None

    for w in list_windows():
        if w["pid"] == app["pid"]:
            return {
                "number": w["number"],
                "pid": app["pid"],
                "app": app["app"] or w["app"],
                "bundle": app["bundle"],
                "title": w["title"],
            }

    # Приложение впереди, но подходящего окна не нашлось: полноэкранный режим,
    # окно на другом рабочем столе, свёрнуто. Это всё ещё валидное состояние.
    return {
        "number": 0,
        "pid": app["pid"],
        "app": app["app"],
        "bundle": app["bundle"],
        "title": "",
    }


# ---------------------------------------------------------------- сравнение с целью

def _titles_match(target: str, current: str) -> bool:
    """Мягкое сравнение заголовков.

    Строгое равенство здесь вредит: у безымянного документа Google Docs
    заголовок меняется от первых же напечатанных слов, у Word к имени файла
    добавляются пометки о несохранённых правках. Поэтому совпадением считаем
    и случай, когда один заголовок начинается с другого.
    """
    t = (target or "").strip()
    c = (current or "").strip()
    if not t or not c:
        # Сверять нечем — заголовок не участвует в решении.
        return True
    if t == c:
        return True
    return c.startswith(t) or t.startswith(c)


def matches(target: Optional[Dict[str, Any]], current: Optional[Dict[str, Any]]) -> bool:
    """Можно ли сейчас печатать.

    Порядок проверок от надёжного к хрупкому: приложение, номер окна,
    заголовок. Номер окна живёт столько же, сколько само окно, и переживает
    переименование документа — поэтому он важнее заголовка.
    """
    if not target:
        # Цель не назначена — стража нет, поведение как в оригинале.
        return True
    if not current:
        return False

    t_bundle = (target.get("bundle") or "").strip()
    c_bundle = (current.get("bundle") or "").strip()
    if t_bundle and c_bundle and t_bundle != c_bundle:
        return False
    if not t_bundle or not c_bundle:
        if (target.get("app") or "") != (current.get("app") or ""):
            return False

    t_number = int(target.get("number", 0) or 0)
    c_number = int(current.get("number", 0) or 0)
    if t_number and c_number and t_number != c_number:
        return False

    if target.get("watch_title", True):
        if not _titles_match(target.get("title", ""), current.get("title", "")):
            return False

    return True


def describe(w: Optional[Dict[str, Any]]) -> str:
    """Человеческое имя окна для панели и сообщений."""
    if not w:
        return "неизвестно"
    title = (w.get("title") or "").strip()
    app = (w.get("app") or "").strip() or "приложение"
    if title:
        return "%s — %s" % (title, app)
    return app
