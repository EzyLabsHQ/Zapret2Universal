from pathlib import Path
import tempfile,subprocess
from xml.etree import ElementTree as XML
root=Path(__file__).resolve().parent
src=(root/'macos/App/Zapret2MacApp.swift').read_text()
fragment=src[src.index('    private struct TestResult'):src.index('    private func loadTargets')]
test='''
    static func check() {
        func sample(_ id:String,_ ok:Int,_ time:Double) -> TestResult {
            TestResult(id:id,name:id,ok:ok,total:12,time:time,failed:[])
        }
        let cases = [sample("a",10,8),sample("b",11,15),sample("c",11,13)]
        precondition(winner(cases,cancelled:false,failed:false)?.id == "c")
        precondition(winner(cases,cancelled:true,failed:false) == nil)
        precondition(winner(cases,cancelled:false,failed:true) == nil)
        precondition(winner([sample("bad",0,2)],cancelled:false,failed:false) == nil)
        precondition(winner([],cancelled:false,failed:false) == nil)
        precondition(winner([sample("b",5,2),sample("a",5,2)],cancelled:false,failed:false)?.id == "a")
    }
}
Runner.check()
'''
with tempfile.TemporaryDirectory() as d:
    code=Path(d)/'main.swift'
    code.write_text('enum Runner {\n'+fragment+test)
    subprocess.run(['swift','-module-cache-path',d+'/cache',str(code)],check=True)
resources=root/'build/Zapret2Universal.app/Contents/Resources'
ids=[line.split('\t')[0] for line in (resources/'Payload/strategies.tsv').read_text().splitlines()]
assert len(ids)==len(set(ids))==24
for key in ids+['auto','app','active','idle','scan']:
    XML.parse(resources/'Symbols'/(key+'.svg'))
print("6 ranking checks, 29 SVG files OK")
