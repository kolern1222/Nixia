"""Exercise the serial build supervisor without requiring Apple's compiler."""
from pathlib import Path
import subprocess
import sys
import tempfile

with tempfile.TemporaryDirectory() as tmp:
    folder = Path(tmp, 'tests')
    folder.mkdir()
    source = Path('tests/serial.py').read_text()
    start = source.index('def pressure():')
    end = source.index('if pressure()', start)
    simulated = '''def pressure():
    if "process" not in globals():
        return 90
    deadline = time.monotonic() + 3
    while not Path("ready").exists():
        if time.monotonic() > deadline:
            raise RuntimeError("fixture did not start")
        time.sleep(0.01)
    return 20
'''
    (folder / 'serial.py').write_text(source[:start] + simulated + source[end:])
    (folder / 'check.sh').write_text("trap '' TERM\ntouch ready\nsleep 4\ntouch escaped\n")
    result = subprocess.run([sys.executable, '-B', str(folder / 'serial.py')],
                            text=True, capture_output=True, timeout=10)
    assert result.returncode != 0 and 'Build stopped by memory guard' in result.stderr, result
    assert Path(tmp, 'ready').exists()
    assert not Path(tmp, 'escaped').exists(), 'build continued after memory guard'
    print('Build supervisor stops TERM-resistant fixture')

    # A caller cancelling serial.py must also stop its separate build session.
    import time
    (folder / 'serial.py').write_text(source[:start] + 'def pressure(): return 90\n' + source[end:])
    (folder / 'check.sh').write_text("trap '' TERM\ntouch started\nsleep 3\ntouch escaped\n")
    runner = subprocess.Popen([sys.executable, '-B', str(folder / 'serial.py')],
                              text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
    try:
        deadline=time.monotonic()+4
        while not Path(tmp,'started').exists() and time.monotonic()<deadline:
            time.sleep(.02)
        assert Path(tmp,'started').exists()
        runner.terminate()
        output=runner.communicate(timeout=8)
        assert runner.returncode!=0,output
        assert not Path(tmp,'escaped').exists(),'build survived supervisor cancellation'
    finally:
        if runner.poll() is None:
            runner.kill()
            runner.wait()
    print('External build cancellation stops the independent session')
