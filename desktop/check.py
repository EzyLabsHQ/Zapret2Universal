from pathlib import Path
import tempfile,subprocess,shutil
root=Path(__file__).resolve().parent
payload=root/'build/Zapret2Universal.app/Contents/Resources/Payload'
exe=payload/'bin/nfqws2'
rows=(payload/'strategies.tsv').read_text().splitlines()
assert {r.split('\t')[1] for r in rows}=={p.stem for p in (root/'upstream/flowseal-win').glob('general*.bat')}
with tempfile.TemporaryDirectory() as d:
    config=Path(d)/'profile.conf'
    lists=Path(d)/'lists'
    shutil.copytree(payload/'default-lists',lists)
    for row in rows:
        key,name,tcp,udp=row.split('\t')
        template=(payload/'strategies'/(key+'.conf')).read_text()
        assert tcp and udp
        for ip in ['none','any','loaded']:
            content=b'' if ip=='any' else (payload/('ipset-none.txt' if ip=='none' else 'default-lists/ipset-all.txt')).read_bytes()
            (lists/'ipset-all.txt').write_bytes(content)
            config.write_text('--dry-run\n--intercept=1\n--port=1\n'+template.replace('@BASE@',str(payload)).replace('@LISTS@',str(lists)))
            proc=subprocess.run([exe,'@'+str(config)],cwd=exe.parent,capture_output=True,timeout=10)
            log=proc.stdout+proc.stderr
            if proc.returncode or b'parameters verified' not in log:
                raise RuntimeError((name,ip,log[-600:]))
        print('OK',name)
