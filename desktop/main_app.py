import os
import platform
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent

runtime_name = ('windows-x86_64' if platform.system() == 'Windows'
                else 'linux-' + ('arm64' if platform.machine().lower() in ('aarch64', 'arm64') else 'x86_64'))
runtime = HERE / 'build' / runtime_name

if not (runtime / 'qt' / 'window.py').exists():
    subprocess.run([sys.executable, str(HERE / 'prepare.py')], check=True, cwd=HERE)

os.execv(sys.executable, [sys.executable, str(runtime / 'qt' / 'window.py')])
