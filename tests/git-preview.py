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
