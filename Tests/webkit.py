from pathlib import Path
import socket, subprocess, os
os.chdir(Path(__file__).resolve().parents[1])
with socket.socket() as sock:
    sock.bind(('127.0.0.1',0))
    port = str(sock.getsockname()[1])
def start(p):
    proc = subprocess.Popen(['build/Fixture',str(p),port],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
    assert proc.stdout.readline().startswith('READY')
    return proc

fixture = start(0)
view = subprocess.Popen(['build/WebKitCheck',port],stdout=subprocess.PIPE,text=True)
try:
    for line in view.stdout:
        print(line.strip(),flush=True)
        if 'live:1280' in line:
            fixture.communicate('quit\n',timeout=4)
        if 'offline:' in line and fixture.poll() is not None:
            fixture = start(1)
    assert view.wait(timeout=3)==0
finally:
    if fixture.poll() is None:
        fixture.communicate('quit\n',timeout=4)
