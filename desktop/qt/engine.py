"""Private, line-oriented engine supervisor. No shell or user-supplied paths."""
import json
import os
from pathlib import Path
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time

FROZEN = getattr(sys, 'frozen', False)   # PyInstaller build: runtime files sit next to the executable
ROOT = Path(sys.executable).resolve().parent if FROZEN else Path(__file__).resolve().parents[1]
WINDOWS = sys.platform == 'win32'
QUEUE = 27851
TABLE = 'zapret2universal'
MODES = ('none','loaded','any')


def profiles():
    rows = (ROOT / 'strategies.tsv').read_text(encoding='utf-8').splitlines()
    return {key:(title,tcp,udp) for key,title,tcp,udp in (line.split('\t') for line in rows)}


def arguments(key, mode, windows=WINDOWS):
    _, tcp, udp = profiles()[key]
    if mode not in MODES:
        raise ValueError('IPSet')
    args = ([f'--wf-tcp-out={tcp}',f'--wf-udp-out={udp}'] if windows else
            [f'--qnum={QUEUE}','--fwmark=0x40000000'])
    # Resolve each filename after parsing quotes. WinDivert builds need native Windows paths.
    for line in (ROOT / 'strategies' / (key+'.conf')).read_text(encoding='utf-8').splitlines():
        if line == '--ipset=@LISTS@/ipset-all.txt':
            if mode == 'any':
                continue
            if mode == 'none':
                line = '--ipset=../ipset-none.txt'
        line, = shlex.split(line)
        line = line.replace('@BASE@','..').replace('@LISTS@','../default-lists')
        if '-user.txt' in line:
            line = line.replace('../default-lists/', '../user-lists/')
        if '../' in line:
            prefix, relative = line.split('../', 1)
            line = prefix + str(ROOT / relative)
        args.append(line)
    return args


def firewall(key):
    _, tcp, udp = profiles()[key]
    return f"""create table inet {TABLE}
add chain inet {TABLE} outbound {{ type filter hook output priority -150; policy accept; }}
add rule inet {TABLE} outbound oifname != "lo" meta mark & 0x40000000 == 0 tcp dport {{ {tcp} }} queue num {QUEUE} bypass
add rule inet {TABLE} outbound oifname != "lo" meta mark & 0x40000000 == 0 udp dport {{ {udp} }} queue num {QUEUE} bypass
"""


def nft(text):
    subprocess.run(['nft','-f','-'],input=text,text=True,check=True,timeout=8)


class Engine:
    def __init__(self):
        self.proc = None
        self.rules = False
        self.log = tempfile.TemporaryFile()
        self.exe = ROOT/'bin'/('winws2.exe' if WINDOWS else 'nfqws2')

    def start(self,key,mode):
        args = arguments(key, mode)
        self.stop()
        self.log.seek(0)
        self.log.truncate()
        self.proc = subprocess.Popen([str(self.exe),*args],cwd=ROOT/'bin',
                                    stdin=subprocess.DEVNULL,stdout=self.log,stderr=self.log,
                                    creationflags=subprocess.CREATE_NO_WINDOW if WINDOWS else 0)
        time.sleep(0.85)
        if self.proc.poll() is not None:
            self.log.seek(0)
            raise RuntimeError(self.log.read().decode(errors='replace')[-600:] or 'Engine exited')
        if not WINDOWS:
            nft(firewall(key))
            self.rules = True

    def stop(self):
        try:
            if self.rules:
                nft(f'delete table inet {TABLE}\n')
                self.rules = False
        finally:
            if self.proc and self.proc.poll() is None:
                self.proc.terminate()
                try:
                    self.proc.wait(timeout=4)
                except subprocess.TimeoutExpired:
                    self.proc.kill()
                    self.proc.wait()
            self.proc = None


def main():
    if not WINDOWS:
        if sys.platform!='linux' or os.geteuid()!=0 or ROOT != Path('/opt/Zapret2Universal'):
            raise SystemExit('Install the Linux runtime in /opt/Zapret2Universal first.')
        os.environ['PATH']='/usr/sbin:/usr/bin:/sbin:/bin'
        if not shutil.which('nft'):
            raise SystemExit('nftables is missing')
        signal.signal(signal.SIGTERM,lambda *_:sys.exit(0))
    engine=Engine()
    try:
        for msg in sys.stdin:
            try:
                key, mode = json.loads(msg)
                if key == 'status':
                    if not engine.proc or engine.proc.poll() is not None:
                        raise RuntimeError('Engine stopped')
                else:
                    engine.start(key,mode)
                print('ok',flush=True)
            except Exception as exc:
                print(json.dumps(str(exc)),flush=True)
                break
    finally:
        engine.stop()
        engine.log.close()


if __name__=='__main__':
    main()
