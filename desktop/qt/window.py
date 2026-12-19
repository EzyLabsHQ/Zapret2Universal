import json
import sys
from pathlib import Path
from time import monotonic

from PySide6.QtCore import QProcess, QSettings, QTimer, QUrl, Qt, QSize
from PySide6.QtGui import QIcon
from PySide6.QtNetwork import QNetworkAccessManager, QNetworkRequest, QNetworkReply
from PySide6.QtWidgets import (QApplication,QWidget,QLabel,QPushButton,QLineEdit,QComboBox,
    QListWidget,QListWidgetItem,QVBoxLayout,QHBoxLayout,QMenu,QSystemTrayIcon,QMessageBox,QCheckBox)
import updater
from engine import ROOT, WINDOWS, FROZEN, MODES, profiles

AUTO = 'auto'
TITLE = 'Zapret 2 Universal'


def rank(results):
    valid=[r for r in results if r[0]>0]
    return min(valid,key=lambda r:(-r[0],r[1],r[2]))[2] if valid else None


class Window(QWidget):
    def __init__(self):
        super().__init__()
        self.setWindowTitle(TITLE)
        self.setWindowIcon(QIcon(str(ROOT/'icon-1024.png')))
        self.resize(820,590)
        self.settings=QSettings('EzyLabsHQ','Zapret2Universal')
        self.rows=profiles()
        self.names={AUTO:'Авто',**{k:v[0] for k,v in self.rows.items()}}
        self.proc=None
        self.pending=None
        self.scanning=False
        self.replies=set()
        self.network=QNetworkAccessManager(self)
        self.urls=[line.split('=',1)[1].strip().strip('"') for line in
                   (ROOT/'targets.txt').read_text(encoding='utf-8-sig').splitlines()
                   if '=' in line and not line.startswith('#') and 'https://' in line]
        self.setStyleSheet("""
            QWidget {background:#121924;color:#eff5ff;font-size:14px;}
            QListWidget,QLineEdit,QComboBox,QPushButton {background:#202c3c;border:0;border-radius:9px;padding:10px;}
            QListWidget::item {padding:8px;border-radius:6px;}
            QListWidget::item:selected {background:#1c494a;color:#76efcd;}
            QPushButton:hover {background:#304458;}
            QPushButton:disabled {color:#738094;}
            QPushButton#main {background:#64e5bd;color:#102129;font-weight:bold;padding:16px;}
            QLabel#heading {font-size:25px;font-weight:bold;}
            QLabel#state {color:#78ebcb;font-size:17px;}
        """)
        root=QHBoxLayout(self)
        root.setContentsMargins(20,20,20,20)
        left,right=QVBoxLayout(),QVBoxLayout()
        root.addLayout(left,5)
        root.addSpacing(15)
        root.addLayout(right,6)
        self.search=QLineEdit(placeholderText='Поиск стратегий')
        self.fav=QPushButton('★ Только избранное',checkable=True)
        self.list=QListWidget()
        self.list.setIconSize(QSize(22,22))
        for w in [QLabel('Стратегии'),self.search,self.fav,self.list]:
            left.addWidget(w)
        for key,title in self.names.items():
            item=QListWidgetItem(QIcon(str(ROOT/'Symbols'/(key+'.svg'))),title)
            item.setData(Qt.UserRole,key)
            self.list.addItem(item)
        saved=self.settings.value('selected',AUTO)
        self.list.setCurrentRow(list(self.names).index(saved) if saved in self.names else 0)
        self.search.textChanged.connect(self.filter)
        self.fav.toggled.connect(self.filter)
        self.choice=QLabel()
        self.star=QPushButton()
        self.star.clicked.connect(self.favorite)
        self.state=QLabel('Остановлено',objectName='state',wordWrap=True)
        self.ip=QComboBox()
        self.ip.addItems(['IPSet · выключен','IPSet · из списка','IPSet · все IP'])
        self.ip.setCurrentIndex(int(self.settings.value('ip',0)))
        self.action=QPushButton('Запустить',objectName='main')
        self.action.clicked.connect(self.toggle)
        self.list.currentItemChanged.connect(self.selected)
        self.selected()
        right.addWidget(QLabel(TITLE,objectName='heading'))
        right.addStretch()
        for w in [self.state,self.choice,self.star,self.ip,self.action]:
            right.addWidget(w)
        right.addStretch()
        right.addWidget(QLabel('Авто проверит 24 стратегии. Сначала учитывается число успешных ответов, затем скорость. Для смены режима остановите движок.',wordWrap=True))
        self.version=updater.current()
        self.release=None
        self.updating=False
        self.checker=None
        self.installer=None
        self.update_btn=QPushButton(objectName='main',visible=False)
        self.update_btn.clicked.connect(self.install_update)
        self.auto=QCheckBox('Устанавливать обновления автоматически')
        self.auto.setChecked(self.settings.value('autoupdate',False,type=bool))
        self.auto.toggled.connect(lambda v:self.settings.setValue('autoupdate',v))
        right.addWidget(self.update_btn)
        if self.version:
            right.addWidget(QLabel('Версия '+self.version))
            right.addWidget(self.auto)
        self.tray=QSystemTrayIcon(self.windowIcon(),self)
        self.menu=QMenu()
        self.menu.addAction('Открыть',self.showNormal)
        self.switch=self.menu.addAction('Запустить',self.toggle)
        self.menu.addAction('Выйти',self.quit)
        self.tray.setContextMenu(self.menu)
        if QSystemTrayIcon.isSystemTrayAvailable():
            self.tray.show()
        self.timer=QTimer(self)
        self.timer.timeout.connect(self.health)
        self.timer.start(2500)
        self.updates=QTimer(self)
        self.updates.timeout.connect(self.check_update)
        if self.version:
            self.updates.start(6*3600*1000)
            QTimer.singleShot(4000,self.check_update)

    def key(self):
        return self.list.currentItem().data(Qt.UserRole)

    def check_update(self):
        if self.updating or (self.checker and self.checker.isRunning()):
            return
        self.checker=updater.Checker(self)
        self.checker.found.connect(self.update_found)
        self.checker.start()

    def update_found(self,version,url,sha):
        self.release=(url,sha)
        self.update_btn.setText('Обновить до '+version)
        self.update_btn.setVisible(True)
        self.tray.setToolTip('Доступна версия '+version)
        if self.auto.isChecked() and not self.proc:
            self.install_update()

    def install_update(self):
        if self.updating or not self.release:
            return
        if self.proc and QMessageBox.question(self,TITLE,'Для обновления движок будет остановлен. Продолжить?')!=QMessageBox.Yes:
            return
        self.stop()
        self.updating=True
        self.update_btn.setEnabled(False)
        self.update_btn.setText('Загрузка…')
        self.action.setEnabled(False)
        self.installer=updater.Installer(*self.release,parent=self)
        self.installer.progress.connect(lambda n:self.update_btn.setText(f'Загрузка… {n}%'))
        self.installer.failed.connect(self.update_failed)
        self.installer.ready.connect(self.update_ready)
        self.installer.start()

    def update_failed(self,reason):
        self.updating=False
        self.update_btn.setEnabled(True)
        self.update_btn.setText('Повторить обновление')
        self.action.setEnabled(True)
        self.state.setText('Обновление не установлено: '+reason)

    def update_ready(self,command):
        self.update_btn.setText('Установка…')
        updater.launch(command)
        self.quit()

    def selected(self):
        k=self.key()
        self.choice.setText(self.names[k])
        self.star.setText('★ Убрать из избранного' if self.liked(k) else '☆ В избранное')

    def liked(self,k):
        return self.settings.value('favorites/'+k,False,type=bool)

    def favorite(self):
        self.settings.setValue('favorites/'+self.key(),not self.liked(self.key()))
        self.filter()
        self.selected()

    def filter(self):
        for i,k in enumerate(self.names):
            hidden=self.search.text().lower() not in self.names[k].lower() or (self.fav.isChecked() and not self.liked(k))
            self.list.item(i).setHidden(hidden)
        visible=[i for i in range(self.list.count()) if not self.list.item(i).isHidden()]
        if visible and self.list.currentItem().isHidden():
            self.list.setCurrentRow(visible[0])
        self.action.setEnabled(bool(visible) or bool(self.proc))
        self.switch.setEnabled(self.action.isEnabled())

    def toggle(self):
        if self.proc:
            self.stop()
            return
        if self.key()==AUTO:
            if not self.urls:
                self.state.setText('Нет адресов для теста')
                return
            if QMessageBox.question(self,TITLE,'Проверить все стратегии и применить лучшую? Возможны краткие разрывы соединения.')!=QMessageBox.Yes:
                return
        self.settings.setValue('selected',self.key())
        self.settings.setValue('ip',self.ip.currentIndex())
        self.results=[]
        self.scanning=self.key()==AUTO
        self.queue=list(self.rows) if self.scanning else [self.key()]
        p=QProcess(self)
        self.proc=p
        p.started.connect(self.next_profile)
        p.readyReadStandardOutput.connect(self.response)
        p.finished.connect(lambda *_: self.failed(p))
        p.errorOccurred.connect(lambda *_: self.failed(p))
        for w in [self.search,self.fav,self.list,self.star,self.ip]:
            w.setEnabled(False)
        self.state.setText('Запуск…')
        self.action.setText('Остановить')
        self.switch.setText('Остановить')
        if WINDOWS:
            p.start(sys.executable,['--engine'] if FROZEN else ['-I',str(ROOT/'qt/engine.py')])
        else:
            p.start('pkexec',['/usr/bin/python3','-I','/opt/Zapret2Universal/qt/engine.py'])

    def failed(self,p):
        if self.proc is p:
            reason=bytes(p.readAllStandardError()).decode(errors='replace')[-280:]
            self.stop(reason or 'Не удалось запустить движок. Проверьте права и установку.')

    def send(self,key):
        self.pending=key
        self.proc.write((json.dumps([key,MODES[self.ip.currentIndex()]])+'\n').encode())

    def next_profile(self):
        if not self.proc:
            return
        if not self.queue:
            best=rank(self.results)
            if not best:
                self.stop('Нет успешных ответов. Движок остановлен.')
                return
            self.scanning=False
            self.queue=[best]
        key=self.queue.pop(0)
        self.state.setText(f'{len(self.results)+1}/{len(self.rows)} · {self.names[key]}' if self.scanning else 'Подключение…')
        self.send(key)

    def response(self):
        p=self.proc
        if not p or not p.canReadLine():
            return
        msg=bytes(p.readLine()).decode(errors='replace').strip()
        key=self.pending
        self.pending=None
        if msg!='ok':
            self.stop(msg[-400:])
        elif key=='status' or key is None:
            return
        elif self.scanning:
            self.pending='probes'
            self.success=0
            self.elapsed=0
            for url in self.urls:
                request=QNetworkRequest(QUrl(url))
                request.setTransferTimeout(6000)
                request.setRawHeader(b'Connection',b'close')
                reply=self.network.head(request)
                self.replies.add(reply)
                reply.finished.connect(lambda r=reply,t=monotonic(): self.checked(r,t,key))
        else:
            self.state.setText('Работает · '+self.names[key])
            self.tray.setToolTip(self.state.text())

    def checked(self,r,t,key):
        if r not in self.replies:
            return
        self.replies.remove(r)
        status=r.attribute(QNetworkRequest.HttpStatusCodeAttribute) or 0
        if r.error()==QNetworkReply.NoError and 200<=status<400:
            self.success+=1
            self.elapsed+=monotonic()-t
        r.deleteLater()
        if not self.replies:
            self.results.append((self.success,self.elapsed,key))
            self.next_profile()

    def health(self):
        if self.proc and self.proc.state()==QProcess.Running and self.pending is None:
            self.send('status')

    def stop(self,reason='Остановлено'):
        p,self.proc=self.proc,None
        self.pending=None
        while self.replies:
            r=self.replies.pop()
            r.abort()
            r.deleteLater()
        if p:
            p.closeWriteChannel()
            if not p.waitForFinished(14000) and p.state()!=QProcess.NotRunning:
                reason='Остановка ещё выполняется. Проверьте процесс движка.'
            else:
                p.deleteLater()
        for w in [self.search,self.fav,self.list,self.star,self.ip]:
            w.setEnabled(True)
        self.state.setText(reason)
        self.tray.setToolTip(reason)
        self.action.setText('Запустить')
        self.switch.setText('Запустить')

    def quit(self):
        self.stop()
        QApplication.quit()

    def closeEvent(self,event):
        if self.tray.isVisible():
            event.ignore()
            self.hide()
        else:
            self.stop()
            event.accept()


if __name__=='__main__':
    if '--engine' in sys.argv:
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
    app=QApplication(sys.argv)
    win=Window()
    app.aboutToQuit.connect(win.stop)
    win.show()
    sys.exit(app.exec())
