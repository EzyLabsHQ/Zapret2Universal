"""Simulate the old launchd service. No real service or network commands."""
import subprocess, tempfile
from pathlib import Path
src=(Path(__file__).parent/'macos/Payload/legacy.sh').read_text()
for binary in ('/bin/launchctl','/sbin/pfctl','/usr/bin/pgrep','/usr/sbin/sysctl','/bin/rm'):
    src=src.replace(binary,'mock_'+binary.split('/')[-1])
mock="""
set -eu
mock_launchctl() {
  case "$1" in
    print) [ "$loaded" = yes ] ;;
    disable) echo disable ;;
    bootout) echo bootout; loaded=no ;;
  esac
}
mock_pgrep() { [ "$external" = yes ]; }
mock_pfctl() { echo cleanup; }
mock_rm() { exit 91; }
mock_sysctl() { exit 92; }
"""
with tempfile.TemporaryDirectory() as folder:
    src=src.replace('/var/run/',folder+'/').replace('/var/db/',folder+'/')
    for loaded,external,choice,success,commands in [
        ('yes','no','keep',False,[]),
        ('yes','no','replace-legacy',True,['disable','bootout']),
        ('no','no','keep',True,[]),
        ('no','yes','keep',False,[])]:
        script=mock+src+f'\nloaded={loaded};external={external};check_legacy {choice}\n'
        r=subprocess.run(['/bin/sh','-c',script],capture_output=True,text=True,timeout=2)
        assert (r.returncode==0)==success and r.stdout.splitlines()==commands,(r,commands)
print('Legacy transition scenarios OK')
