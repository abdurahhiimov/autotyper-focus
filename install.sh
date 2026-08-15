#!/bin/bash
# Установщик AutoTyper для macOS.
#
#   bash install.sh              — из скачанной папки
#
# Ничего не требует заранее: если питона на маке нет, ставит свой, в свою папку,
# без brew и без пароля администратора. Повторный запуск безопасен.
#
# ВНИМАНИЕ, ЗАПОЛНИТЬ ПЕРЕД ПУБЛИКАЦИЕЙ: когда выложишь папку на GitHub,
# подставь свой адрес в REPO_TAR ниже — тогда заработает установка одной
# строкой через curl. Пока адрес пустой, установщик работает только из
# скачанной папки, и это нормально.
REPO_TAR=""

set -uo pipefail

APP_HOME="$HOME/.autotyper"
VISIBLE="$HOME/Documents/AutoTyper"
APPDIR="$HOME/Applications/AutoTyper.app"
EXE="$APPDIR/Contents/MacOS/AutoTyper"

say()  { printf "\n\033[1m%s\033[0m\n" "$*"; }
ok()   { printf "  \033[32m✓\033[0m %s\n" "$*"; }
warn() { printf "  \033[33m•\033[0m %s\n" "$*"; }
die()  { printf "\n\033[31m✗ %s\033[0m\n\n" "$*"; exit 1; }

[ "$(uname)" = "Darwin" ] || die "Скрипт для macOS. AutoTyper печатает через системный ввод — на Windows и Linux эта часть работает иначе."

printf "\n\033[1mAutoTyper\033[0m — установка\n"
printf "Займёт минуту-две. Пароль администратора не понадобится.\n"

# ------------------------------------------------------------------ 0. откуда файлы

KIT=""
SELF="${BASH_SOURCE[0]:-}"
if [ -n "$SELF" ] && [ -f "$SELF" ]; then
  D="$(cd "$(dirname "$SELF")" && pwd)"
  [ -f "$D/autotyper.py" ] && KIT="$D"
fi

CLEANUP=""
if [ -z "$KIT" ] && [ -n "$REPO_TAR" ]; then
  say "0. Качаю файлы"
  TMP="$(mktemp -d)" || die "Не смог создать временную папку."
  CLEANUP="$TMP"
  if curl -fsSL "$REPO_TAR" | tar xz -C "$TMP" 2>/dev/null; then
    KIT="$(find "$TMP" -maxdepth 2 -name autotyper.py -print -quit)"
    [ -n "$KIT" ] && KIT="$(dirname "$KIT")"
  fi
  [ -n "$KIT" ] && [ -f "$KIT/autotyper.py" ] || die "Не смог скачать файлы. Проверь интернет и попробуй ещё раз."
  ok "Скачано"
fi

[ -n "$KIT" ] || die "Не нашёл autotyper.py.

Запускай установщик из той же папки, куда скачал файлы:
    cd <папка с файлами>
    bash install.sh"

cleanup() { [ -n "$CLEANUP" ] && rm -rf "$CLEANUP"; }
trap cleanup EXIT

for f in autotyper.py focus.py panel.html; do
  [ -f "$KIT/$f" ] || die "В папке нет файла $f — скачай комплект целиком."
done

mkdir -p "$APP_HOME"

# ------------------------------------------------------------------ 1. python

say "1. Python"

py_ok() { [ -x "$1" ] && "$1" -c 'import sys;sys.exit(0 if sys.version_info>=(3,10) else 1)' >/dev/null 2>&1; }

PY=""
# Системный python3 трогаем, только если инструменты разработчика уже стоят:
# иначе /usr/bin/python3 — заглушка, которая молча откроет окно установки Xcode.
if xcode-select -p >/dev/null 2>&1; then
  SYS="$(command -v python3 2>/dev/null || true)"
  py_ok "$SYS" && PY="$SYS"
fi
if [ -z "$PY" ]; then
  for c in /opt/homebrew/bin/python3 /usr/local/bin/python3 "$APP_HOME/python/bin/python3"; do
    if py_ok "$c"; then PY="$c"; break; fi
  done
fi

if [ -n "$PY" ]; then
  ok "Нашёл питон: $("$PY" -c 'import sys;print("%d.%d"%sys.version_info[:2])') ($PY)"
else
  warn "Питона нет — ставлю свой, в $APP_HOME, ни на что в системе не влияет"
  UV="$APP_HOME/bin/uv"
  if [ ! -x "$UV" ]; then
    curl -LsSf https://astral.sh/uv/install.sh \
      | env UV_INSTALL_DIR="$APP_HOME/bin" UV_NO_MODIFY_PATH=1 sh >/dev/null 2>&1
  fi
  [ -x "$UV" ] || die "Не смог скачать установщик питона.

Проверь интернет и запусти ещё раз. Если не помогает, поставь питон вручную
с python.org (кнопка «Download for macOS»), потом запусти установку заново."

  export UV_PYTHON_INSTALL_DIR="$APP_HOME/python"
  "$UV" python install 3.12 >/dev/null 2>&1
  PY="$("$UV" python find 3.12 2>/dev/null || true)"
  if ! py_ok "$PY"; then
    for c in "$APP_HOME"/python/*/bin/python3; do py_ok "$c" && PY="$c" && break; done
  fi
  py_ok "$PY" || die "Питон скачался, но не запускается. Покажи мне вывод этой команды:
    $UV python install 3.12"
  ok "Питон 3.12 поставлен (только для AutoTyper, системный не тронут)"
fi

# ------------------------------------------------------------------ 2. окружение

say "2. Рабочее окружение"

cp "$KIT/autotyper.py" "$APP_HOME/" || die "Не смог скопировать autotyper.py"
cp "$KIT/focus.py"     "$APP_HOME/"
cp "$KIT/panel.html"   "$APP_HOME/"

VPY="$APP_HOME/venv/bin/python"
if [ ! -x "$VPY" ]; then
  "$PY" -m venv "$APP_HOME/venv" >/dev/null 2>&1 || die "Не смог создать окружение в $APP_HOME/venv"
fi
"$APP_HOME/venv/bin/pip" install --quiet --upgrade pip >/dev/null 2>&1

# Версии не прибиваем гвоздями намеренно. Оригинальный requirements.txt был
# заморожен на pydantic, который не собирается под свежим питоном: он тянет
# Rust-код, а тот отставал от новых версий. Диапазоны решают это раз и навсегда.
DEPS="fastapi>=0.118 uvicorn[standard]>=0.37 pyautogui>=0.9.54 pyperclip>=1.11"
GUARD_DEPS="pyobjc-framework-Cocoa>=10.3 pyobjc-framework-Quartz>=10.3"

# shellcheck disable=SC2086
if "$APP_HOME/venv/bin/pip" install --quiet $DEPS >/dev/null 2>&1; then
  ok "Основные библиотеки поставлены"
else
  die "Библиотеки не поставились. Покажи мне вывод этой команды:
    $APP_HOME/venv/bin/pip install $DEPS"
fi

# shellcheck disable=SC2086
if "$APP_HOME/venv/bin/pip" install --quiet $GUARD_DEPS >/dev/null 2>&1; then
  ok "Страж фокуса поставлен"
else
  warn "Страж фокуса не поставился — печать будет уходить в активное окно, как в оригинале."
  warn "Руками: $APP_HOME/venv/bin/pip install $GUARD_DEPS"
fi

# ------------------------------------------------------------------ 3. запускалка

say "3. Приложение-запускалка"

# Отдельное приложение нужно не ради красоты. Право «Универсальный доступ»
# (эмуляция клавиатуры) macOS выдаёт конкретной программе. Запускай мы сервер
# из Терминала — право получил бы Терминал целиком, а с ним и любой скрипт на
# машине. Так право получает только эта запускалка.

mkdir -p "$APPDIR/Contents/MacOS"

cat > "$APPDIR/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>AutoTyper</string>
    <key>CFBundleIdentifier</key><string>com.autotyper.panel</string>
    <key>CFBundleName</key><string>AutoTyper</string>
    <key>CFBundleDisplayName</key><string>AutoTyper</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
</dict>
</plist>
EOF

TMPBASE="$(mktemp -t autotyper)"
SRC="$TMPBASE.c"
cat > "$SRC" <<'EOF'
/* Запускает панель AutoTyper и ждёт её завершения.

   Смысл отдельного бинарника — в том, как macOS раздаёт права. «Универсальный
   доступ» выдаётся программе, и дочерний процесс наследует ответственность
   родителя. Значит право получает это приложение, а не Терминал и не питон
   вообще. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <spawn.h>
#include <sys/wait.h>

extern char **environ;

int main(void) {
    const char *home = getenv("HOME");
    if (home == NULL) return 2;

    char py[1024], script[1024];
    snprintf(py,     sizeof py,     "%s/.autotyper/venv/bin/python", home);
    snprintf(script, sizeof script, "%s/.autotyper/autotyper.py",    home);

    if (access(py, X_OK) != 0) {
        fprintf(stderr, "Не найдено окружение %s — запусти install.sh заново\n", py);
        return 3;
    }

    char *args[] = { py, script, NULL };
    pid_t pid;
    if (posix_spawn(&pid, args[0], NULL, NULL, args, environ) != 0) {
        perror("posix_spawn");
        return 4;
    }
    int status = 0;
    if (waitpid(pid, &status, 0) < 0) return 5;
    return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
}
EOF

COMPILED=0
if command -v clang >/dev/null 2>&1 && clang -O2 -o "$EXE" "$SRC" 2>/dev/null; then
  COMPILED=1
  ok "Запускалка собрана"
else
  warn "clang недоступен — делаю запускалку скриптом (право получит она же)"
  cat > "$EXE" <<'EOF'
#!/bin/bash
exec "$HOME/.autotyper/venv/bin/python" "$HOME/.autotyper/autotyper.py"
EOF
fi
chmod +x "$EXE"
rm -f "$SRC" "$TMPBASE" 2>/dev/null

# Локальная подпись: без неё система считает приложение новым после каждой
# пересборки и забывает выданное право.
if codesign --force --sign - "$APPDIR" >/dev/null 2>&1; then
  ok "Подписано локально — выданное право переживёт обновление"
else
  warn "Подписать не вышло: после обновления право, возможно, придётся выдать заново"
fi

# ------------------------------------------------------------------ 4. видимая папка

say "4. Папка «AutoTyper» в Документах"

mkdir -p "$VISIBLE"
rm -f "$VISIBLE/Запустить AutoTyper" 2>/dev/null
ln -s "$APPDIR" "$VISIBLE/Запустить AutoTyper" 2>/dev/null

cat > "$VISIBLE/Прочти меня.txt" <<EOF
AutoTyper
=========

Запустить AutoTyper
    Двойной клик. Откроется страница управления в браузере.
    Окно терминала не появится — так и должно быть.

Как пользоваться
    1. Открой документ, куда нужно печатать (Word, Google Docs, что угодно),
       и поставь курсор в нужное место.
    2. На странице управления выбери это окно в списке «Печатать в».
       Если в списке непонятные названия — нажми «Выбрать кликом»,
       у тебя будет 4 секунды, чтобы переключиться на нужное окно.
    3. Вставь текст, нажми Run и переключись на документ.
       Пока ты не переключился, печать ждёт — это нормально.
    4. Ушёл из окна — печать встала. Вернулся — продолжила сама.

Выключить
    Кнопка «Выключить» внизу страницы управления.

Служебная папка: $APP_HOME
Обновить: bash $APP_HOME/update.sh
Удалить:  bash $APP_HOME/uninstall.sh
EOF
ok "$VISIBLE"

# ------------------------------------------------------------------ 5. обновление и удаление

cat > "$APP_HOME/uninstall.sh" <<'EOF'
#!/bin/bash
# Удаляет AutoTyper целиком. Системного не трогает ничего.
set -uo pipefail
rm -rf "$HOME/.autotyper"
rm -rf "$HOME/Applications/AutoTyper.app"
rm -rf "$HOME/Documents/AutoTyper"
printf "\nAutoTyper удалён.\n"
printf "Право «Универсальный доступ» снимается отдельно:\n"
printf "  Системные настройки → Конфиденциальность и безопасность →\n"
printf "  Универсальный доступ → найди AutoTyper → минус.\n\n"
EOF

cat > "$APP_HOME/update.sh" <<EOF
#!/bin/bash
# Обновляет AutoTyper из папки, откуда он ставился.
KIT="$KIT"
if [ -f "\$KIT/install.sh" ]; then
  bash "\$KIT/install.sh"
else
  printf "\nНе нашёл папку с файлами (%s).\n" "\$KIT"
  printf "Скачай свежий комплект и запусти в нём: bash install.sh\n\n"
fi
EOF
chmod +x "$APP_HOME/uninstall.sh" "$APP_HOME/update.sh" 2>/dev/null

# ------------------------------------------------------------------ итог

cat <<EOF

────────────────────────────────────────────────────────────
Готово. Осталось выдать два разрешения — это руками, за минуту.
Оба выдаются один раз.

1. Открой папку «AutoTyper» в Документах и кликни два раза
   по «Запустить AutoTyper».

   Первый раз система скажет, что приложение из непроверенного
   источника. Тогда: правый клик по нему → «Открыть» → «Открыть».

2. Право печатать (обязательно):
   Системные настройки → Конфиденциальность и безопасность →
   Универсальный доступ → «+» → Cmd+Shift+G → ~/Applications
   → выбери AutoTyper → включи переключатель.

   Без него печать просто не пойдёт, и система об этом не скажет.

3. Право видеть названия окон (желательно):
   Системные настройки → Конфиденциальность и безопасность →
   Запись экрана → «+» → тот же AutoTyper.

   Ничего не записывается. Без него в списке окон будут названия
   программ вместо названий документов, и переключение вкладки
   внутри браузера AutoTyper не заметит.

После выдачи прав закрой AutoTyper и открой заново — иначе система
отдаст ему старые права.

Твоя папка: $VISIBLE
────────────────────────────────────────────────────────────

EOF

open "$VISIBLE" 2>/dev/null
exit 0
