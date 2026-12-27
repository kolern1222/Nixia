"""Exercise the real bundle layout and deployment with stand-in Apple tools."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import plistlib

with tempfile.TemporaryDirectory(prefix='Nixia staging ') as tmp:
    root=Path(tmp)
    for folder in ['scripts','assets','licenses','launcher']:
        shutil.copytree(folder,root/folder)
    for file in [*Path('.').glob('*.mjs'),*map(Path,['VERSION','RELEASE','BUILD','night.png','poses.png'])]:
        shutil.copy2(file,root)
    (root/'tests').mkdir()
    (root/'tests/serial.py').write_text("from pathlib import Path\nPath('DragonPet').write_text('new')\n")
    (root/'build.sh').write_text(Path('build.sh').read_text().replace('/opt/homebrew/bin:/usr/local/bin:', ''))
    tools=root/'stub'
    tools.mkdir()
    for name,body in {
        'swift':'exit 0',
        'iconutil':'touch "$5"',
        'codesign':'if [ "$FAIL" = interrupt ] && [[ "${!#}" == dist/Nixia.app ]]; then kill -TERM "$PPID"; exit 0; fi; if [ "$FAIL" = verify ] && [[ "${!#}" == dist/Nixia.app ]]; then exit 9; fi',
        'ditto':'mkdir -p "$2"; if [ "$FAIL" = copy ]; then exit 8; fi; cp -R "$1/." "$2/"'
    }.items():
        tool=tools/name
        tool.write_text('#!/bin/bash\nset -e\n'+body+'\n')
        tool.chmod(0o755)
    installed=root/'dist/Nixia.app/Contents'
    binary=installed/'MacOS/Nixia'
    binary.parent.mkdir(parents=True)
    binary.write_text('previous')
    env=dict(os.environ,HOME=tmp,PATH=str(tools)+os.pathsep+os.environ['PATH'])
    for failure in ['copy','verify','interrupt','']:
        run=subprocess.run(['bash','build.sh'],cwd=root,env=dict(env,FAIL=failure),capture_output=True,text=True)
        assert run.returncode=={'copy':8,'verify':9,'interrupt':143,'':0}[failure],run
        assert binary.exists() and binary.read_text()==('previous' if failure else 'new'),failure
        assert not list((root/'dist').glob('.nixia.*'))
    assert plistlib.loads((installed/'Info.plist').read_bytes())['CFBundleExecutable']=='Nixia'
    resources=installed/'Resources'
    subprocess.run(['node','monitor.mjs','--once'],cwd=resources,env=env,check=True,stdout=subprocess.PIPE)
    print('Staged monitor, plist, copy, interruption and verification rollback OK')
