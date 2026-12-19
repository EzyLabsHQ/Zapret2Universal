import json
import sys
from pathlib import Path
from time import monotonic

from PySide6.QtCore import (QObject, Property, Signal, Slot, QProcess, QSettings,
                            QTimer, QUrl, Qt, QSize)
from PySide6.QtGui import QDesktopServices, QIcon
from PySide6.QtNetwork import QNetworkAccessManager, QNetworkRequest, QNetworkReply
from PySide6.QtQml import QQmlApplicationEngine
from PySide6.QtWidgets import QApplication, QMessageBox, QSystemTrayIcon, QMenu
import autostart
import updater
from engine import ROOT, WINDOWS, FROZEN, MODES, profiles

AUTO = 'auto'
TITLE = 'Zapret 2 Universal'


def rank(results):
    valid = [r for r in results if r[0] > 0]
    return min(valid, key=lambda r: (-r[0], r[1], r[2]))[2] if valid else None


class Window(QObject):
    # signals
    stateTextChanged = Signal()
    choiceTextChanged = Signal()
    starTextChanged = Signal()
    actionTextChanged = Signal()
    runningChanged = Signal()
    searchTextchanged = Signal()
    favOnlyChanged = Signal()
    ipIndexChanged = Signal()
    currentKeyChanged = Signal()
    visibleKeysChanged = Signal()
    updateTextChanged = Signal()
    updateVisibleChanged = Signal()
    versionChanged = Signal()
    autoUpdateChanged = Signal()
    updatingChanged = Signal()
    autorunChanged = Signal()
    hiddenStartChanged = Signal()
    noteChanged = Signal()

    def __init__(self, app=None):
        super().__init__()
        self.app = app if app is not None else (QApplication.instance() or QApplication(sys.argv))
        self.settings = QSettings('EzyLabsHQ', 'Zapret2Universal')
        self.rows = profiles()
        self._names = {AUTO: 'Авто', **{k: v[0] for k, v in self.rows.items()}}
        self.proc = None
        self.pending = None
        self.scanning = False
        self.replies = set()
        self.network = QNetworkAccessManager(self)
        self.urls = [line.split('=', 1)[1].strip().strip('"') for line in
                     (ROOT / 'targets.txt').read_text(encoding='utf-8-sig').splitlines()
                     if '=' in line and not line.startswith('#') and 'https://' in line]
        saved = self.settings.value('selected', AUTO)
        self._currentKey = saved if saved in self._names else AUTO
        self._searchText = ''
        self._favOnly = False
        self._ipIndex = int(self.settings.value('ip', 0))
        self._running = False
        self._stateText = 'Остановлено'
        self._actionText = 'Запустить'
        self._visibleKeys = []
        self.results = []
        self.queue = []
        self.success = 0
        self.elapsed = 0

        # updater state
        self.version = updater.current()
        self.release = None
        self._updating = False
        self.checker = None
        self.installer = None
        self._updateText = ''
        self._updateVisible = False
        self._autoUpdate = bool(self.settings.value('autoupdate', False, type=bool))
        self._hiddenStart = self.settings.value('hidden', True, type=bool)
        self._note = ''

        self._rebuildVisible()

        # tray
        self.tray = QSystemTrayIcon(QIcon(str(ROOT / 'icon-1024.png')), None)
        self.menu = QMenu()
        self.menu.addAction('Открыть', self.show)
        self.switch = self.menu.addAction('Запустить', self.toggle)
        self.menu.addAction('Выйти', self.quit)
        self.tray.setContextMenu(self.menu)
        if QSystemTrayIcon.isSystemTrayAvailable():
            self.tray.show()

        self.timer = QTimer(self)
        self.timer.timeout.connect(self.health)
        self.timer.start(2500)

        self.updates = QTimer(self)
        self.updates.timeout.connect(self.check_update)
        if self.version:
            self.updates.start(6 * 3600 * 1000)
            QTimer.singleShot(4000, self.check_update)

        # qml engine
        self.engine = QQmlApplicationEngine()
        ctx = self.engine.rootContext()
        ctx.setContextProperty('backend', self)
        ctx.setContextProperty('rootPath', str(ROOT))
        qml = ROOT / 'qt' / 'Main.qml' if FROZEN else Path(__file__).with_name('Main.qml')
        self.engine.load(QUrl.fromLocalFile(str(qml)))
        self.root = self.engine.rootObjects()[0] if self.engine.rootObjects() else None

    # ---------- properties ----------
    @Property(str, notify=stateTextChanged)
    def stateText(self):
        return self._stateText

    @stateText.setter
    def stateText(self, v):
        self._stateText = v
        self.stateTextChanged.emit()
        if self.tray is not None:
            self.tray.setToolTip(v)

    @Property(str, notify=choiceTextChanged)
    def choiceText(self):
        return self._names.get(self._currentKey, self._currentKey)

    @Property(str, notify=starTextChanged)
    def starText(self):
        return '★ Убрать из избранного' if self.liked(self._currentKey) else '☆ В избранное'

    @Property(str, notify=actionTextChanged)
    def actionText(self):
        return self._actionText

    @actionText.setter
    def actionText(self, v):
        self._actionText = v
        self.actionTextChanged.emit()
        if self.switch is not None:
            self.switch.setText(v)

    @Property(bool, notify=runningChanged)
    def running(self):
        return self._running

    @running.setter
    def running(self, v):
        self._running = v
        self.runningChanged.emit()

    @Property(str, notify=searchTextchanged)
    def searchText(self):
        return self._searchText

    @searchText.setter
    def searchText(self, v):
        if v == self._searchText:
            return
        self._searchText = v
        self.searchTextchanged.emit()
        self._rebuildVisible()

    @Property(bool, notify=favOnlyChanged)
    def favOnly(self):
        return self._favOnly

    @favOnly.setter
    def favOnly(self, v):
        v = bool(v)
        if v == self._favOnly:
            return
        self._favOnly = v
        self.favOnlyChanged.emit()
        self._rebuildVisible()

    @Property(int, notify=ipIndexChanged)
    def ipIndex(self):
        return self._ipIndex

    @ipIndex.setter
    def ipIndex(self, v):
        self._ipIndex = int(v)
        self.ipIndexChanged.emit()

    @Property(str, notify=currentKeyChanged)
    def currentKey(self):
        return self._currentKey

    @currentKey.setter
    def currentKey(self, v):
        if v not in self._names:
            return
        if v == self._currentKey:
            return
        self._currentKey = v
        self.currentKeyChanged.emit()
        self.choiceTextChanged.emit()
        self.starTextChanged.emit()

    @Property('QVariantList', notify=visibleKeysChanged)
    def visibleKeys(self):
        return self._visibleKeys

    @Property(str, constant=True)
    def rootPath(self):
        return str(ROOT)

    @Property('QVariantMap', constant=True)
    def names(self):
        return self._names

    @Property(str, notify=versionChanged)
    def versionText(self):
        return self.version or ''

    @Property(str, notify=updateTextChanged)
    def updateText(self):
        return self._updateText

    @Property(bool, notify=updateVisibleChanged)
    def updateVisible(self):
        return self._updateVisible

    @Property(bool, notify=autoUpdateChanged)
    def autoUpdate(self):
        return self._autoUpdate

    @autoUpdate.setter
    def autoUpdate(self, v):
        v = bool(v)
        if v == self._autoUpdate:
            return
        self._autoUpdate = v
        self.settings.setValue('autoupdate', v)
        self.autoUpdateChanged.emit()

    @Property(bool, notify=updatingChanged)
    def updating(self):
        return self._updating

    @Property(bool, notify=autorunChanged)
    def autorun(self):
        return autostart.enabled()

    @autorun.setter
    def autorun(self, v):
        v = bool(v)
        if v != autostart.enabled():
            try:
                autostart.set_enabled(v, self._hiddenStart)
                self._note = ''
            except Exception as exc:
                self._note = 'Автозапуск не изменён: ' + str(exc)
            self.noteChanged.emit()
        self.autorunChanged.emit()

    @Property(bool, notify=hiddenStartChanged)
    def hiddenStart(self):
        return self._hiddenStart

    @hiddenStart.setter
    def hiddenStart(self, v):
        v = bool(v)
        if v == self._hiddenStart:
            return
        self._hiddenStart = v
        self.settings.setValue('hidden', v)
        self.hiddenStartChanged.emit()
        if autostart.enabled():   # refresh the entry so it carries (or drops) --hidden
            self.autorun = True

    @Property(str, notify=noteChanged)
    def note(self):
        return self._note

    @Slot()
    def openLists(self):
        QDesktopServices.openUrl(QUrl.fromLocalFile(str(ROOT / 'user-lists')))

    # ---------- helpers ----------
    def liked(self, k):
        return self.settings.value('favorites/' + k, False, type=bool)

    def _rebuildVisible(self):
        vis = []
        for key in self._names:
            title = self._names[key]
            if self._searchText.lower() not in title.lower():
                continue
            if self._favOnly and not self.liked(key):
                continue
            vis.append(key)
        self._visibleKeys = vis
        if vis and self._currentKey not in vis:
            self._currentKey = vis[0]
        self.visibleKeysChanged.emit()
        self.currentKeyChanged.emit()
        self.choiceTextChanged.emit()
        self.starTextChanged.emit()

    def filter(self):
        self._rebuildVisible()

    @Slot()
    def favorite(self):
        k = self._currentKey
        self.settings.setValue('favorites/' + k, not self.liked(k))
        self._rebuildVisible()

    @Slot()
    def toggle(self):
        if self.proc:
            self.stop()
            return
        if self._currentKey == AUTO:
            if not self.urls:
                self.stateText = 'Нет адресов для теста'
                return
            if QMessageBox.question(None, TITLE,
                                   'Проверить все стратегии и применить лучшую? Возможны краткие разрывы соединения.') != QMessageBox.Yes:
                return
        self.settings.setValue('selected', self._currentKey)
        self.settings.setValue('ip', self._ipIndex)
        self.results = []
        self.scanning = self._currentKey == AUTO
        self.queue = list(self.rows) if self.scanning else [self._currentKey]
        p = QProcess(self)
        self.proc = p
        p.started.connect(self.next_profile)
        p.readyReadStandardOutput.connect(self.response)
        p.finished.connect(lambda *_: self.failed(p))
        p.errorOccurred.connect(lambda *_: self.failed(p))
        self.running = True
        self.stateText = 'Запуск…'
        self.actionText = 'Остановить'
        if WINDOWS:
            p.start(sys.executable, ['--engine'] if FROZEN else ['-I', str(ROOT / 'qt' / 'engine.py')])
        else:
            p.start('pkexec', ['/usr/bin/python3', '-I', '/opt/Zapret2Universal/qt/engine.py'])

    def key(self):
        return self._currentKey

    def send(self, key):
        self.pending = key
        self.proc.write((json.dumps([key, MODES[self._ipIndex]]) + '\n').encode())

    def next_profile(self):
        if not self.proc:
            return
        if not self.queue:
            best = rank(self.results)
            if not best:
                self.stop('Нет успешных ответов. Движок остановлен.')
                return
            self.scanning = False
            self.queue = [best]
        key = self.queue.pop(0)
        self.stateText = (f'{len(self.results) + 1}/{len(self.rows)} · {self._names[key]}'
                          if self.scanning else 'Подключение…')
        self.send(key)

    def response(self):
        p = self.proc
        if not p or not p.canReadLine():
            return
        msg = bytes(p.readLine()).decode(errors='replace').strip()
        key = self.pending
        self.pending = None
        if msg != 'ok':
            self.stop(msg[-400:])
        elif key == 'status' or key is None:
            return
        elif self.scanning:
            self.pending = 'probes'
            self.success = 0
            self.elapsed = 0
            for url in self.urls:
                request = QNetworkRequest(QUrl(url))
                request.setTransferTimeout(6000)
                request.setRawHeader(b'Connection', b'close')
                reply = self.network.head(request)
                self.replies.add(reply)
                reply.finished.connect(lambda r=reply, t=monotonic(): self.checked(r, t, key))
        else:
            self.stateText = 'Работает · ' + self._names[key]
            if self.tray is not None:
                self.tray.setToolTip(self.stateText)

    def checked(self, r, t, key):
        if r not in self.replies:
            return
        self.replies.remove(r)
        status = r.attribute(QNetworkRequest.HttpStatusCodeAttribute) or 0
        if r.error() == QNetworkReply.NoError and 200 <= status < 400:
            self.success += 1
            self.elapsed += monotonic() - t
        r.deleteLater()
        if not self.replies:
            self.results.append((self.success, self.elapsed, key))
            self.next_profile()

    def health(self):
        if self.proc and self.proc.state() == QProcess.Running and self.pending is None:
            self.send('status')

    def failed(self, p):
        if self.proc is p:
            reason = bytes(p.readAllStandardError()).decode(errors='replace')[-280:]
            self.stop(reason or 'Не удалось запустить движок. Проверьте права и установку.')

    def stop(self, reason='Остановлено'):
        p, self.proc = self.proc, None
        self.pending = None
        while self.replies:
            r = self.replies.pop()
            r.abort()
            r.deleteLater()
        if p:
            p.closeWriteChannel()
            if not p.waitForFinished(14000) and p.state() != QProcess.NotRunning:
                reason = 'Остановка ещё выполняется. Проверьте процесс движка.'
            else:
                p.deleteLater()
        self.running = False
        self.stateText = reason
        self.actionText = 'Запустить'

    # ---------- updater ----------
    @Slot()
    def check_update(self):
        if self._updating or (self.checker is not None and self.checker.isRunning()):
            return
        self.checker = updater.Checker(self)
        self.checker.found.connect(self.update_found)
        self.checker.start()

    @Slot(str, str, str)
    def update_found(self, version, url, sha):
        self.release = (url, sha)
        self._updateText = 'Обновить до ' + version
        self._updateVisible = True
        self.updateTextChanged.emit()
        self.updateVisibleChanged.emit()
        if self.tray is not None:
            self.tray.setToolTip('Доступна версия ' + version)
        if self._autoUpdate and not self.proc:
            self.install_update()

    @Slot()
    def install_update(self):
        if self._updating or not self.release:
            return
        if self.proc and QMessageBox.question(None, TITLE,
                'Для обновления движок будет остановлен. Продолжить?') != QMessageBox.Yes:
            return
        self.stop()
        self._updating = True
        self.updatingChanged.emit()
        self._updateText = 'Загрузка…'
        self.updateTextChanged.emit()
        self.actionText = 'Запустить'
        self.installer = updater.Installer(*self.release, parent=self)
        self.installer.progress.connect(self._on_progress)
        self.installer.failed.connect(self.update_failed)
        self.installer.ready.connect(self.update_ready)
        self.installer.start()

    def _on_progress(self, n):
        self._updateText = f'Загрузка… {n}%'
        self.updateTextChanged.emit()

    @Slot(str)
    def update_failed(self, reason):
        self._updating = False
        self.updatingChanged.emit()
        self._updateText = 'Повторить обновление'
        self.updateTextChanged.emit()
        self.stateText = 'Обновление не установлено: ' + reason

    @Slot(list)
    def update_ready(self, command):
        self._updateText = 'Установка…'
        self.updateTextChanged.emit()
        updater.launch(command)
        self.quit()

    def quit(self):
        self.stop()
        if self.app is not None:
            self.app.quit()

    def show(self):
        if self.root is not None:
            self.root.show()

    def hide(self):
        if self.root is not None:
            self.root.hide()

    def closeEvent(self, event):
        if self.tray is not None and self.tray.isVisible():
            event.ignore()
            self.hide()
        else:
            self.stop()
            event.accept()


if __name__ == "__main__":
    if '--engine' in sys.argv:   # frozen Windows build: the engine runs as a child of the panel
        import engine
        if sys.stdin is None:   # windowed PyInstaller build: attach the pipes inherited from the panel
            import ctypes, msvcrt, os
            ctypes.windll.kernel32.GetStdHandle.restype = ctypes.c_void_p
            def std(n, mode):
                h = ctypes.windll.kernel32.GetStdHandle(ctypes.c_ulong(-n & 0xFFFFFFFF))
                return os.fdopen(msvcrt.open_osfhandle(h, 0), mode, encoding='utf-8', errors='replace')
            sys.stdin, sys.stdout, sys.stderr = std(10, 'r'), std(11, 'w'), std(12, 'w')
        engine.main()
        sys.exit(0)
    app = QApplication(sys.argv)
    win = Window(app)
    app.aboutToQuit.connect(win.stop)
    if '--hidden' not in sys.argv or not win.tray.isVisible():
        win.show()
    sys.exit(app.exec())
