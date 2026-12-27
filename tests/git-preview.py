from pathlib import Path
import os
import subprocess
import tempfile

with tempfile.TemporaryDirectory() as root:
    def git(*args):
        return subprocess.run(['git',*args], cwd=root, env={'HOME':root,'PATH':os.environ['PATH'],'GIT_CONFIG_NOSYSTEM':'1'},capture_output=True)
    assert git('init','-q').returncode==0
    name='首个 [ab] 文件.txt'
    Path(root,name).write_text('first staged line\n')
    assert git('--literal-pathspecs','add','--',name).returncode==0
    def diff(*source):
        return git('--literal-pathspecs','diff','-M',*source,'--',name)
    assert diff('HEAD').returncode!=0 and not diff().stdout
    preview=diff('--cached')
    assert preview.returncode==0 and b'+first staged line' in preview.stdout
    assert git('diff','--cached','--name-only','-z').stdout==name.encode()+b'\0'
    print('Unborn HEAD preview and literal path OK')

    assert git('-c','user.name=Nixia','-c','user.email=test@localhost','commit','-qm','initial').returncode==0
    Path(root,'HEAD').write_text('not a revision\n')
    Path(root,name).write_text('tracked change\n')
    import json
    import re
    source=Path('Coordinator+Git.swift').read_text()
    for pattern in [r'args:(\["diff","--name-only","-z",diffBase.*?\])',
                    r'sensitiveTracked.isEmpty \? (\["diff","--binary",diffBase.*?\])']:
        args=json.loads(re.search(pattern,source).group(1).replace('diffBase','"HEAD"'))
        result=git(*args)
        assert result.returncode==0,result.stderr
        if '--binary' in args:
            assert b'+tracked change' in result.stdout
        else:
            assert result.stdout==name.encode()+b'\0'
    print('Git worktree diff with HEAD filename OK')

    tree=git('rev-parse','HEAD^{tree}').stdout.strip().decode()
    assert git('--literal-pathspecs','add','--',name).returncode==0
    assert diff(tree).stdout
    Path(root,name).write_text('first staged line\n')
    assert diff(tree).returncode==0 and not diff(tree).stdout
    assert b'-tracked change' in diff().stdout
    print('Pinned empty diff differs from index comparison OK')

with tempfile.TemporaryDirectory() as root:
    assert git('init','-q').returncode==0
    assert git('status','--porcelain=v1','-z','-uall').stdout==b''
    for name in ('\ufffd-valid.txt','\u0301-leading.txt'):
        Path(root,name).write_text('sample')
    status=git('status','--porcelain=v1','-z','-uall')
    assert status.returncode==0
    assert {entry[3:].decode() for entry in status.stdout.split(b'\0') if entry}=={'\ufffd-valid.txt','\u0301-leading.txt'}
    assert git('rev-parse','--verify','--end-of-options','missing^{tree}').returncode!=0
    print('Git UTF-8 paths and failed base lookup distinguished from empty status')
