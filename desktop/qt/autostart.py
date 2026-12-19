"""Start the panel at login. Windows: scheduled task (the panel needs administrator rights, which a
Run-key entry cannot obtain silently). Linux: XDG autostart entry."""
import subprocess
import sys
from pathlib import Path

from engine import WINDOWS, FROZEN, ROOT

TASK = 'Zapret2Universal'
DESKTOP = Path.home() / '.config/autostart/zapret2universal.desktop'


def command(hidden):
    parts = [sys.executable] if FROZEN else [sys.executable, str(ROOT / 'qt/window.py')]
    return parts + (['--hidden'] if hidden else [])


def enabled():
    if WINDOWS:
        return subprocess.run(['schtasks', '/Query', '/TN', TASK], capture_output=True,
                              creationflags=subprocess.CREATE_NO_WINDOW).returncode == 0
    return DESKTOP.exists()


def set_enabled(on, hidden=False):
    """Create/refresh or remove the entry. Raises RuntimeError with a readable reason."""
    if WINDOWS:
        flags = subprocess.CREATE_NO_WINDOW
        if on:
            run = ' '.join('"%s"' % p for p in command(hidden))
            r = subprocess.run(['schtasks', '/Create', '/F', '/TN', TASK, '/SC', 'ONLOGON', '/RL', 'HIGHEST',
                                '/TR', run], capture_output=True, text=True, creationflags=flags)
        else:
            r = subprocess.run(['schtasks', '/Delete', '/F', '/TN', TASK], capture_output=True, text=True,
                               creationflags=flags)
            if r.returncode and not enabled():
                return
        if r.returncode:
            raise RuntimeError((r.stderr or r.stdout).strip()[-200:] or 'schtasks failed')
        return
    if on:
        DESKTOP.parent.mkdir(parents=True, exist_ok=True)
        exec_line = ' '.join('"%s"' % p for p in command(hidden))
        DESKTOP.write_text('[Desktop Entry]\nType=Application\nName=Zapret 2 Universal\n'
                           f'Exec={exec_line}\nIcon={ROOT / "icon-1024.png"}\nTerminal=false\n'
                           'X-GNOME-Autostart-enabled=true\n', encoding='utf-8')
    else:
        DESKTOP.unlink(missing_ok=True)
