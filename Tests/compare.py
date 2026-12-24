"""Run the same scrolling workload with several bounded frame windows. No screen recording."""
import os,subprocess,sys,time,csv,shutil
from pathlib import Path
os.chdir(Path(__file__).resolve().parents[1])
directory = Path(sys.argv[1]).resolve()
directory.mkdir(exist_ok=True,parents=True)
control = Path.home()/'Library/Caches/MiniUSB-test-mode'
def choice(name):
    control.write_text(name)
def fresh_log():
    pids=subprocess.run(['pgrep','-x','MiniUSB'],capture_output=True,text=True).stdout.split()
    for pid in pids:
        f=Path.home()/'Library/Logs'/('MiniUSB-fps-'+pid+'.csv')
        if f.is_file() and time.time()-f.stat().st_mtime<3 and f.stat().st_size>100:
            if len(f.read_text().splitlines()[-1].split(','))==19:
                return f
    return None
def run():
    for _ in range(300):
        log=fresh_log()
        if log: break
        time.sleep(1)
    else: sys.exit('No active /fps page.')
    print("Receiver is returning draw counts",flush=True)
    if subprocess.check_output(['defaults','read','com.lukeliu.MiniUSB','profile']).strip()!=b'0':
        sys.exit('Select motion first')
    phases=['serial','double','triple','small','triple']
    choice(phases[0])
    with (directory/'workload.txt').open('w') as fp:
        proc=subprocess.Popen(['build/LiveMotion','--benchmark'],text=True,stdout=subprocess.PIPE)
        previous=-1
        try:
            for line in proc.stdout:
                fp.write(line); fp.flush()
                if not line[0].isdigit(): continue
                index=min(int(line.split(',')[1])//12,len(phases)-1)
                if index!=previous:
                    choice(phases[index])
                    print('Running',index+1,phases[index],flush=True)
                    previous=index
                if time.time()-log.stat().st_mtime>5: raise RuntimeError('Sampling stopped')
            assert proc.wait()==0
        finally:
            if proc.poll() is None: proc.terminate()
            choice('normal')
            shutil.copyfile(log,directory/'measured.csv')
if '--report' not in sys.argv: run()
rows=[list(map(float,row)) for row in csv.reader((directory/'measured.csv').open()) if len(row)==19]
start=next(float(x.split(',')[0]) for x in (directory/'workload.txt').read_text().splitlines() if x and x[0].isdigit())
print('depth low seconds capture encode send recv decode draw refresh Mbps encode_ms send_ms decode_ms draw_call_ms ready_to_draw_ms skipped')
for i in range(5):
    a=start+i*12
    slab=[r for r in rows if a+2.5<=r[0]<a+11.9 and r[16]==[1,2,3,3,3][i] and r[17]==int(i==3)]
    if len(slab)<5: print('missing stage',i+1); continue
    sec=slab[-1][0]-slab[0][0]
    def d(j): return slab[-1][j]-slab[0][j]
    def total(j): return sum(r[j] for r in slab[1:])
    elapsed=total(7)/1000
    print(*(round(v,2) for v in (slab[-1][16],slab[-1][17],elapsed,d(1)/sec,d(2)/sec,d(4)/sec,total(9)/elapsed,total(10)/elapsed,total(11)/elapsed,total(8)/elapsed,d(5)*8/sec/1e6,d(3)/max(1,d(2))/1000,d(6)/max(1,d(4))/1000,total(13)/max(1,total(10))/1000,total(14)/max(1,total(11))/1000,total(15)/max(1,total(11))/1000,total(12))))
