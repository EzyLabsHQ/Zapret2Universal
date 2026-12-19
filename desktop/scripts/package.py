"""Package the Windows installer or the Linux archive.

    python scripts/package.py --target windows-x86_64 --version 1.2.3
    python scripts/package.py --target linux-x86_64   --version 1.2.3

Needs: python prepare.py (same target), pip install -r qt/requirements.txt pyinstaller pillow.
Windows installer also needs Inno Setup (iscc); without it a portable zip is produced.
Results land in dist/ together with *.sha256 files used by the in-app updater.
"""
import argparse
import hashlib
import shutil
import subprocess
import sys
import tarfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RUNTIME = ['bin', 'lua', 'strategies', 'default-lists', 'user-lists', 'Symbols', 'strategies.tsv',
           'targets.txt', 'ipset-none.txt', 'icon-1024.png', 'LICENSE', 'LICENSE-engine.txt']


def sha(path):
    path = Path(path)
    (path.parent / (path.name + '.sha256')).write_text(
        hashlib.sha256(path.read_bytes()).hexdigest() + '  ' + path.name + '\n')


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--target', required=True, choices=['windows-x86_64', 'linux-x86_64', 'linux-arm64'])
    ap.add_argument('--version', required=True)
    a = ap.parse_args()
    version = a.version.lstrip('vV')
    windows = a.target.startswith('windows')
    src, work, dist = ROOT / 'build' / a.target, ROOT / 'build' / ('pkg-' + a.target), ROOT / 'dist'
    if not (src / 'bin').exists():
        sys.exit(f'{src} is missing: run "python prepare.py --target {a.target}" first')
    shutil.rmtree(work, ignore_errors=True)
    dist.mkdir(exist_ok=True)
    work.mkdir(parents=True)

    icon = src / 'icon-1024.png'
    if windows:
        from PIL import Image
        icon = work / 'app.ico'
        Image.open(src / 'icon-1024.png').save(icon, sizes=[(s, s) for s in (16, 32, 48, 64, 128, 256)])
    cmd = [sys.executable, '-m', 'PyInstaller', '--noconfirm', '--clean', '--onedir', '--windowed',
           '--name', 'Zapret2Universal', '--icon', str(icon), '--paths', str(ROOT / 'qt'),
           '--distpath', str(work / 'dist'), '--workpath', str(work / 'tmp'), '--specpath', str(work),
           '--exclude-module', 'tkinter', '--hidden-import', 'PySide6.QtQml',
           '--hidden-import', 'PySide6.QtQuick', '--hidden-import', 'PySide6.QtQuickControls2']
    if windows:
        cmd.append('--uac-admin')   # WinDivert needs administrator rights
    subprocess.run(cmd + [str(ROOT / 'qt' / 'window.py')], check=True)

    app = work / 'dist' / 'Zapret2Universal'
    for name in RUNTIME:
        s = src / name
        if s.is_dir():
            shutil.copytree(s, app / name)
        elif s.exists():
            shutil.copy2(s, app / name)
    (app / 'qt').mkdir()
    shutil.copy2(ROOT / 'qt' / 'engine.py', app / 'qt' / 'engine.py')   # Linux engine runs under system python3
    shutil.copy2(ROOT / 'qt' / 'Main.qml', app / 'qt' / 'Main.qml')
    (app / 'VERSION').write_text(version + '\n')

    if windows:
        iscc = shutil.which('iscc') or next((p for p in [
            r'C:\Program Files (x86)\Inno Setup 6\ISCC.exe', r'C:\Program Files\Inno Setup 6\ISCC.exe']
            if Path(p).exists()), None)
        if iscc:
            subprocess.run([iscc, '/Q', f'/DAppVersion={version}', f'/DSourceDir={app}', f'/DOutputDir={dist}',
                            f'/DIconFile={icon}', str(ROOT / 'packaging' / 'windows.iss')], check=True)
            out = dist / 'Zapret2Universal-Setup-windows-x86_64.exe'
        else:
            print('Inno Setup (iscc) not found: building the portable zip only')
            out = None
        zip_path = dist / 'Zapret2Universal-portable-windows-x86_64.zip'
        with zipfile.ZipFile(zip_path, 'w', zipfile.ZIP_DEFLATED) as z:
            for f in app.rglob('*'):
                z.write(f, Path('Zapret2Universal') / f.relative_to(app))
        sha(zip_path)
        if out:
            sha(out)
    else:
        top = f'Zapret2Universal-{a.target}'
        stage = work / top
        stage.mkdir()
        shutil.move(str(app), stage / 'app')
        shutil.copy2(ROOT / 'packaging' / 'linux-install.sh', stage / 'install.sh')
        (stage / 'install.sh').chmod(0o755)
        out = dist / f'Zapret2Universal-{a.target}.tar.gz'
        with tarfile.open(out, 'w:gz') as t:
            t.add(stage, arcname=top)
        sha(out)
    print('done:', out or zip_path)


if __name__ == '__main__':
    main()
