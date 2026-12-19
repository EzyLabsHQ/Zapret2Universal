"""Prepare the pinned desktop runtime, without executing downloaded programs."""
import argparse
import hashlib
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parent
ENGINE = ('bol-van/zapret2', 'v1.0.9', 'zapret2-v1.0.9.zip',
          'e0c9bcc6044e285717bab15a2d32f9cb2ea1c266f51bcea03277d6509e47789f')
PROFILES = ('Flowseal/zapret-discord-youtube','2.0.0','zapret-discord-youtube-2.0.0.zip',
            'd684dd566ff286a4c4fc5615e06455058859f01e98142e2853468a9509ac3d70')


def archive(source, cache):
    repo, tag, name, digest = source
    path = cache / name
    if not path.exists():
        cache.mkdir(parents=True, exist_ok=True)
        with urllib.request.urlopen(f'https://github.com/{repo}/releases/download/{tag}/{name}',timeout=90) as r:
            data = r.read()
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError('SHA-256 mismatch: '+name)
        path.write_bytes(data)
    if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        raise ValueError('SHA-256 mismatch: '+name)
    return zipfile.ZipFile(path)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--cache',type=Path,default=ROOT/'build/cache')
    parser.add_argument('--target',choices=['macos','linux-x86_64','linux-arm64','windows-x86_64'])
    args=parser.parse_args()
    arch={'amd64':'x86_64','aarch64':'arm64'}.get(platform.machine().lower(),platform.machine().lower())
    target=args.target or ('macos' if sys.platform=='darwin' else ('windows-' if sys.platform=='win32' else 'linux-')+arch)
    if target not in ('macos','linux-x86_64','linux-arm64','windows-x86_64'):
        raise SystemExit('Unsupported architecture: '+target)
    upstream=ROOT/'upstream'
    flow=upstream/'flowseal-win'
    with archive(PROFILES,args.cache) as z:
        for name in z.namelist():
            rel=name.partition('/')[2]
            if rel.endswith(('.bat','.lua','.bin','.txt','.backup')) and not name.endswith('/'):
                out=flow/rel
                out.parent.mkdir(parents=True,exist_ok=True)
                out.write_bytes(z.read(name))
    if target=='macos':
        for name,repo,rev in [('upstream/zapret2','bol-van/zapret2','7ed891086e276c9b749825d4d4b4d4e23180a593'),
                              ('deps/luajit','LuaJIT/LuaJIT','b82d612fe6d4d9901e63cb9fb9d7ddd201b03180')]:
            path=ROOT/name
            if not path.exists():
                subprocess.run(['git','clone','--no-checkout','https://github.com/'+repo+'.git',str(path)],check=True)
                subprocess.run(['git','-C',str(path),'checkout','--detach',rev],check=True)
            if subprocess.check_output(['git','-C',str(path),'rev-parse','HEAD'],text=True).strip()!=rev:
                raise SystemExit(f'Expected {rev} in {path}')
        return
    out=ROOT/'build'/target
    subprocess.run([sys.executable,str(ROOT/'scripts/convert-flowseal.py'),str(flow),str(out)],check=True)
    with archive(ENGINE,args.cache) as z:
        for name in z.namelist():
            rel=name.partition('/')[2]
            if name.endswith('/'):
                continue
            if rel.startswith('binaries/'+target+'/') and Path(name).name in {'nfqws2','winws2.exe','WinDivert.dll','WinDivert64.sys','cygwin1.dll'}:
                dest=out/'bin'/Path(name).name
            elif rel.startswith('lua/') and rel.endswith('.lua'):
                dest=out/'lua'/Path(name).name
            elif rel=='docs/LICENSE.txt':
                dest=out/'LICENSE-engine.txt'
            else:
                continue
            dest.write_bytes(z.read(name))
    if target.startswith('linux'):
        (out/'bin/nfqws2').chmod(0o755)
    for name in ['qt','macos/user-lists','macos/icon/Symbols']:
        shutil.copytree(ROOT/name,out/Path(name).name,dirs_exist_ok=True,ignore=shutil.ignore_patterns('__pycache__'))
    for src in ['macos/icon/icon-1024.png','macos/Payload/ipset-none.txt','LICENSE']:
        shutil.copy(ROOT/src,out)
    print(out)


if __name__=='__main__':
    main()
