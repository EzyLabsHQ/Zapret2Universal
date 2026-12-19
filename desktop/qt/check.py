import os
import subprocess
import sys
import tempfile
from pathlib import Path
os.environ['QT_QPA_PLATFORM']='offscreen'
from window import Window, rank, QApplication, QSettings
from engine import ROOT, arguments, firewall, profiles, MODES
assert len(profiles())==24
assert rank([(2,1,'a'),(3,3,'b'),(3,2,'c')])=='c'
assert rank([(0,2,'x')]) is None
win=(ROOT/'bin/winws2.exe').exists()
exe=ROOT/'bin'/('winws2.exe' if win else 'nfqws2')
assert exe.exists()
for key in profiles():
    assert 'queue num' in firewall(key)
    for mode in MODES:
        args=arguments(key,mode,win)
        assert not any('@BASE@' in a or '@LISTS@' in a for a in args)
        if sys.platform=='darwin':
            exe=ROOT.parent/'Zapret2Universal.app/Contents/Resources/Payload/bin/nfqws2'
            args=['--intercept=1','--port=1']+args[2:]
        p=subprocess.run([str(exe),'--dry-run',*args],cwd=ROOT/'bin',capture_output=True,timeout=12)
        if p.returncode:
            raise RuntimeError((key,mode,p.returncode,p.stdout[-400:],p.stderr[-400:]))
with tempfile.TemporaryDirectory() as d:
    QSettings.setDefaultFormat(QSettings.IniFormat)
    QSettings.setPath(QSettings.IniFormat,QSettings.UserScope,d)
    app=QApplication([])
    w=Window(app)
    w.show()
    app.processEvents()
    assert len(w.visibleKeys)==25
    w.searchText='ALT14'
    app.processEvents()
    assert w.currentKey=='general-alt14'
    w.searchText=''
    app.processEvents()
    w.favorite()
    w.favOnly=True
    app.processEvents()
    assert w.currentKey in w.visibleKeys
    w.favorite()
    w.favOnly=False
    app.processEvents()
    w.stop()
    w.hide()
print('72 configurations + Qt smoke test OK')
