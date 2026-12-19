"""Update check and installation from GitHub Releases (Windows and Linux).

The release asset is verified against the SHA-256 file published next to it
before anything is executed. Only https://github.com URLs are accepted.
"""
import hashlib
import json
import platform
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from pathlib import Path

from PySide6.QtCore import QObject, QThread, Signal

from engine import ROOT, WINDOWS, FROZEN

REPO = 'EzyLabsHQ/Zapret2Universal'
API = f'https://api.github.com/repos/{REPO}/releases/latest'
ARCH = {'amd64': 'x86_64', 'x86_64': 'x86_64', 'aarch64': 'arm64', 'arm64': 'arm64'}.get(
    platform.machine().lower(), platform.machine().lower())
ASSET = (f'Zapret2Universal-Setup-windows-{ARCH}.exe' if WINDOWS
         else f'Zapret2Universal-linux-{ARCH}.tar.gz')
ALLOWED = ('https://github.com/' + REPO + '/', 'https://objects.githubusercontent.com/',
           'https://release-assets.githubusercontent.com/')


def current():
    """Installed version written by the packager; None for source checkouts."""
    try:
        return (ROOT / 'VERSION').read_text(encoding='utf-8').strip().lstrip('vV') or None
    except OSError:
        return None


def parse(version):
    return tuple(int(x) for x in re.findall(r'\d+', version.split('-')[0])[:4])


def newer(candidate, installed):
    return parse(candidate) > parse(installed)


def _open(url, timeout=30):
    if not url.startswith('https://'):
        raise ValueError('Only HTTPS is allowed')
    req = urllib.request.Request(url, headers={'User-Agent': 'Zapret2Universal-updater',
                                               'Accept': 'application/vnd.github+json'})
    return urllib.request.urlopen(req, timeout=timeout)


def find(release, installed):
    """Return (version, asset_url, sha_url) if the release is newer and has our asset."""
    version = release['tag_name'].lstrip('vV')
    assets = {a['name']: a['browser_download_url'] for a in release.get('assets', [])}
    if release.get('draft') or not newer(version, installed):
        return None
    if ASSET not in assets or ASSET + '.sha256' not in assets:
        return None
    if not all(assets[n].startswith(ALLOWED[0]) for n in (ASSET, ASSET + '.sha256')):
        return None
    return version, assets[ASSET], assets[ASSET + '.sha256']


class Checker(QThread):
    found = Signal(str, str, str)   # version, asset url, sha256 url
    none = Signal()

    def run(self):
        installed = current()
        try:
            if not installed:
                return
            with _open(API) as r:
                hit = find(json.load(r), installed)
        except Exception:
            return
        if hit:
            self.found.emit(*hit)
        else:
            self.none.emit()


class Installer(QThread):
    progress = Signal(int)
    failed = Signal(str)
    ready = Signal(list)            # command to launch once the app has stopped

    def __init__(self, url, sha_url, parent=None):
        super().__init__(parent)
        self.url, self.sha_url = url, sha_url

    def run(self):
        try:
            self.ready.emit(self.prepare())
        except Exception as exc:
            self.failed.emit(str(exc)[-300:] or exc.__class__.__name__)

    def prepare(self):
        for u in (self.url, self.sha_url):
            if not u.startswith(ALLOWED[0]):
                raise ValueError('Unexpected download address')
        work = Path(tempfile.mkdtemp(prefix='Zapret2Universal-Update-'))
        with _open(self.sha_url) as r:
            want = r.read(4096).decode().split()[0].lower()
        if not re.fullmatch(r'[0-9a-f]{64}', want):
            raise ValueError('Invalid checksum file')
        path = work / ASSET
        digest = hashlib.sha256()
        with _open(self.url, 120) as r, open(path, 'wb') as f:
            total = int(r.headers.get('Content-Length') or 0)
            done = 0
            while chunk := r.read(1 << 16):
                f.write(chunk)
                digest.update(chunk)
                done += len(chunk)
                if total:
                    self.progress.emit(done * 100 // total)
        if digest.hexdigest() != want:
            shutil.rmtree(work, ignore_errors=True)
            raise ValueError('SHA-256 mismatch, update cancelled')
        if WINDOWS:
            return [str(path), '/SILENT', '/SUPPRESSMSGBOXES', '/CLOSEAPPLICATIONS', '/RELAUNCH=1']
        out = work / 'pkg'
        with tarfile.open(path) as t:
            t.extractall(out, filter='data')
        script = next(out.glob('*/install.sh'))
        # root part runs under pkexec; the new version is started again as the current user
        return ['/bin/sh', '-c', 'pkexec /bin/sh "$1" --upgrade && exec "$2"', 'sh', str(script), sys.executable]


def launch(command):
    """Start the installer detached; the caller then quits the application."""
    if WINDOWS:
        subprocess.Popen(command, creationflags=0x00000008 | 0x00000200, close_fds=True)   # DETACHED | NEW_GROUP
    else:
        subprocess.Popen(command, start_new_session=True, close_fds=True)
