import fcntl, os, signal, subprocess, time, sys
from pathlib import Path
os.chdir(Path(__file__).resolve().parent.parent)
lock=open('.build-lock','a')
fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
def pressure():
    return int(subprocess.check_output(['/usr/bin/memory_pressure','-Q'],text=True).split()[-1].strip('%'))
if pressure()<45: sys.exit('Memory pressure too high to start')
# Freeze the script before starting. Editing it mid-run must not skip later checks.
cmd=['bash','-c',Path('tests/check.sh').read_text(),'tests/check.sh']
if '--release' in sys.argv:
    subprocess.run([sys.executable,'-B','scripts/check_release.py'],check=True)
    cmd=['swiftc','-file-prefix-map',str(Path.cwd())+'=.','-module-name','Nixia','-j','1','-disable-batch-mode','-Osize',*map(str,Path('.').glob('*.swift')),'-o','DragonPet.next']
cancelled=False
def cancel_build(signum, frame):
    global cancelled
    cancelled=True
signal.signal(signal.SIGTERM,cancel_build)
process=subprocess.Popen(cmd,env=dict(os.environ,NIXIA_PREVIEW=os.environ.get('NIXIA_PREVIEW','catalog-preview')),start_new_session=True)
peak=0
try:
    while not cancelled and process.poll() is None:
        data=subprocess.check_output(['ps','-Ao','pid=,ppid=,rss='],text=True)
        table=[tuple(map(int,row.split())) for row in data.splitlines()]
        owners={process.pid}
        while True:
            children={pid for pid,parent,_ in table if parent in owners}
            if children<=owners:break
            owners.update(children)
        used=sum(n for pid,_,n in table if pid in owners)//1024
        peak=max(peak,used)
        if used>1000 or pressure()<32:
            for pid in owners-{process.pid}:
                try:os.kill(pid,signal.SIGTERM)
                except ProcessLookupError:pass
            sys.exit('Build stopped by memory guard')
        time.sleep(1)
finally:
    if cancelled or process.poll() is None or process.returncode!=0:
        # The compiler driver may exit before the workers in its session.
        try:
            os.killpg(process.pid,signal.SIGTERM)
            deadline=time.monotonic()+1.5
            while time.monotonic()<deadline:
                process.poll()
                os.killpg(process.pid,0)
                time.sleep(0.05)
            os.killpg(process.pid,signal.SIGKILL)
        except ProcessLookupError:
            pass
        process.wait()
    print('Observed process tree peak RSS:',peak,'MiB')
if cancelled:sys.exit(128+signal.SIGTERM)
if process.returncode==0 and '--release' in sys.argv:os.replace('DragonPet.next','DragonPet')
sys.exit(process.returncode)
