<p align="center"><img src="desktop/macos/icon/icon-1024.png" width="116" alt="Z₂"></p>
<h1 align="center">Zapret2Universal</h1>
<p align="center">Панель управления Zapret 2 для macOS, Windows и Linux</p>

Выберите одну из 24 стратегий Flowseal или включите **Авто**. Программа проверяет адреса из списка, выбирает стратегию с наибольшим числом успешных ответов и при равном результате сравнивает время отклика. Во время подбора соединение может кратковременно прерываться. Проверка HTTP не гарантирует работу голосового чата или потокового видео.

| Система | Интерфейс и движок | Состояние |
| --- | --- | --- |
| macOS 14+, Intel и Apple Silicon | SwiftUI, nfqws2 через utun и BPF | Универсальная сборка для Mac |
| Windows x64 | Qt, winws2 и WinDivert | Экспериментальный порт |
| Linux x86_64 и arm64 | Qt, nfqws2 и nftables | Экспериментальный порт |

Во всех панелях есть поиск, избранное, IPSet и управление из системного меню при его наличии. Запускайте только одну версию одновременно. Для изменения сетевых правил нужны права администратора. Программа не предоставляет VPN и не скрывает ваш IP.

## Установка

Скачайте репозиторий и перейдите в каталог приложения.

```sh
git clone https://github.com/EzyLabsHQ/Zapret2Universal.git
cd Zapret2Universal/desktop
```

Сценарий подготовки скачивает [Flowseal 2.0.0](https://github.com/Flowseal/zapret-discord-youtube/releases/tag/2.0.0). Для Windows и Linux он также скачивает [zapret2 v1.0.9](https://github.com/bol-van/zapret2/releases/tag/v1.0.9). Перед распаковкой проверяется SHA-256. Для воспроизводимости используются закреплённые версии зависимостей.

### macOS

Понадобятся Xcode 26, Git и Python 3. Сборка использует исходники zapret2 и LuaJIT на фиксированных коммитах.

```sh
python3 prepare.py
sh scripts/build-app.sh
python3 check.py
open build/Zapret2Universal.app
```

В меню нажмите **Открыть Zapret 2 Universal**. Если найдена служба ZapretMac 1, панель предложит остановить её и отключить её автозапуск. Старые списки и приложение останутся на диске. При ошибке перехода старая служба останется отключённой.

При первом запуске движка macOS запросит пароль. Служба launchd меняет правила PF и временно добавляет записи для миниатюр YouTube в hosts. Она продолжает работу после выхода из панели и загружается при включении Mac. Для отключения нажмите **Остановить**. При активном VPN служба ждёт прямого подключения. До окончания автоподбора оставьте панель открытой или скройте в меню.

Настройки хранятся в `~/Library/Application Support/Zapret2Mac`. Внутренние имена сохранены для совместимости. Архив сборки появится в `dist/`.

### Windows

Установите Python 3.12 x64. В PowerShell из каталога desktop выполните команды ниже. Последняя команда запрашивает повышение прав через UAC для WinDivert. Запускайте из доверенной папки.

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r qt\requirements.txt
.\.venv\Scripts\python.exe prepare.py
.\.venv\Scripts\python.exe build\windows-x86_64\qt\check.py
.\build\windows-x86_64\qt\start.cmd
```

### Linux

Нужны Python 3.10–3.13 с venv, nftables, поддержка NFQUEUE в ядре, pkexec и графический агент polkit. Для Debian/Ubuntu дополнительно могут понадобиться `libegl1`, `libxcb-cursor0` и `libxkbcommon-x11-0`.

```sh
python3 -m venv .venv
.venv/bin/python -m pip install -r qt/requirements.txt
.venv/bin/python prepare.py
runtime="build/linux-$(uname -m | sed s/aarch64/arm64/)"
.venv/bin/python "$runtime/qt/check.py"
sudo sh "$runtime/qt/install-linux.sh"
.venv/bin/python "$runtime/qt/window.py"
```

Установщик копирует отдельный обработчик и профили в `/opt/Zapret2Universal` без перезаписи прежней установки. Интерфейс запускайте обычным пользователем. При старте движка pkexec запросит разрешение. Обработчик использует очередь 27851 и собственную таблицу `inet zapret2universal`. При штатной остановке таблица удаляется. Не запускайте одновременно другие службы на той же очереди.

### Управление и проверка

- **Авто** выбирает стратегию при запуске. Ручной выбор доступен через список слева.
- **IPSet** добавляет правила по IP из списка или для всех адресов с учётом исключений. Начните с выключенного IPSet.
- На Windows и Linux закрытие окна скрывает его при доступном трее. Команда **Выйти** останавливает дочерний движок. Автозапуска службы на этих платформах нет.
- GameFilter и YouTube WS отключены в конвертере. Пользовательские списки для Qt находятся в `user-lists` подготовленной сборки, для Linux используется копия в `/opt/Zapret2Universal`.
- [Проверки Windows и Linux](https://github.com/EzyLabsHQ/Zapret2Universal/actions/workflows/desktop.yml) проверяют параметры движка и окно без изменения сетевых настроек. Реальную доступность сайтов нужно оценивать в конкретной сети.

## Сборка пакетов и обновления

Из каталога `desktop`, после `python prepare.py` для нужной платформы:

| Платформа | Команда | Результат в `dist/` |
|---|---|---|
| macOS | `sh scripts/build-app.sh && sh scripts/build-dmg.sh` | `Zapret2Universal-macOS.dmg` и `.zip` |
| Windows | `python scripts/package.py --target windows-x86_64 --version 1.0.0` | установщик `Zapret2Universal-Setup-windows-x86_64.exe` (нужен Inno Setup) и portable-архив |
| Linux | `python scripts/package.py --target linux-x86_64 --version 1.0.0` | `Zapret2Universal-linux-x86_64.tar.gz`, внутри `sudo ./install.sh` |

Для Windows и Linux нужны `pip install -r qt/requirements.txt pyinstaller pillow`.

Релиз собирает GitHub Actions: отправьте тег вида `v2.0.0`, и [Release](.github/workflows/release.yml) опубликует пакеты всех платформ с файлами `.sha256`. Теги `v1.0.x` заняты исходным zapret2.

Все панели сами проверяют последний релиз на GitHub при запуске и раз в несколько часов. Windows и Linux скачивают пакет, сверяют SHA-256 и ставят обновление по кнопке или автоматически, если включён соответствующий флажок. На Linux установка запросит пароль через pkexec. Версию задаёт файл `VERSION` в каталоге установки, из исходников обновления отключены.

## Исходники и лицензии

Приложение находится в [desktop](desktop), исходная документация движка в [docs/readme.md](docs/readme.md). Использованы [bol-van/zapret2](https://github.com/bol-van/zapret2), [Flowseal](https://github.com/Flowseal/zapret-discord-youtube), [macOS-порт ProxedService](https://github.com/ProxedService/zapret2-mac/tree/5175e24b57a6c9c74ed187c07844f8c40b810f14) и [LuaJIT](https://luajit.org/). См. [лицензию приложения](desktop/LICENSE) и [лицензию движка](docs/LICENSE.txt). Qt for Python, WinDivert и остальные зависимости распространяются на условиях их авторов.
