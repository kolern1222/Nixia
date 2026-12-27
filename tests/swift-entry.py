"""Exercise both Swift entry scripts without invoking a compiler or launching Nixia."""
from pathlib import Path
import json
import os
import shutil
import subprocess
import sys
import tempfile

with tempfile.TemporaryDirectory(prefix='Nixia Swift entry ') as tmp:
    root=Path(tmp)
    shutil.copytree('tests',root/'tests')
    shutil.copytree('scripts',root/'scripts')
    for f in [*Path('.').glob('*.swift'),*Path('.').glob('*.mjs'),*map(Path,['VERSION','BUILD','RELEASE'])]:
        shutil.copyfile(f,root/f.name)
    # Only the Apple pressure probe is unavailable on Linux.
    serial=root/'tests/serial.py'
    source=serial.read_text()
    serial.write_text(source[:source.index('def pressure():')]+'def pressure(): return 90\n'+source[source.index('if pressure()'):])
    tools=root/'tools'
    tools.mkdir()
    (tools/'defaults').write_text('#!/bin/sh\nexit 0\n')
    (tools/'swiftc').write_text('''#!/bin/sh
exec "$NX_PYTHON" "$HOME/record.py" "$@"
''')
    for tool in tools.iterdir():
        tool.chmod(0o755)
    (root/'record.py').write_text(r'''
from pathlib import Path
import sys,json
args=sys.argv[1:]
files=[Path(f) for f in args if f.endswith('.swift')]
main=[f for f in files if f.name=='main.swift']
assert len(main)==1
output=Path(args[args.index('-o')+1])
if output.name=='check':
    assert (output.parent/'agent-host.mjs').read_bytes()==Path('tests/mock-host.mjs').read_bytes()
    Path('assembled.txt').write_bytes(main[0].read_bytes())
else:
    assert main[0]==Path('main.swift') and output.name=='DragonPet.next'
Path(output.name+'.json').write_text(json.dumps([p.name for p in files]))
output.write_text('#!/bin/sh\nexit 0\n')
output.chmod(0o755)
''')
    env=dict(HOME=tmp,TMPDIR=tmp,PATH=str(tools)+os.pathsep+os.environ['PATH'],NX_PYTHON=sys.executable)
    for cmd in [[sys.executable,'-B','tests/serial.py','--release'],['bash','tests/workspace-check.sh']]:
        subprocess.run(cmd,cwd=root,env=env,check=True,timeout=30)
    expected=sorted(f.name for f in Path('.').glob('*.swift'))
    for key in ['check','DragonPet.next']:
        assert sorted(json.loads((root/(key+'.json')).read_text()))==expected,key
    assembled=(root/'assembled.txt').read_text()
    assert assembled.count('let pet=Pet()')==1
    assert 'let defaults=UserDefaults.standard' not in assembled
    assert 'let resources=Bundle.main.resourceURL!' not in assembled
    assert 'resources.appendingPathComponent(script+".mjs")' not in assembled
    assert 'appendingPathComponent("agent-host.mjs").path' in assembled
    for test in Path('tests').glob('*.swift'):
        if test.name!='HandoffCheck.swift':
            assert assembled.count(test.read_text())==1,test
    print(f'Swift release and mock entry scripts agree on {len(expected)} inputs (compiler simulated)')
