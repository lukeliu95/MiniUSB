from pathlib import Path
from playwright.sync_api import sync_playwright
import socket, subprocess, os
os.chdir(Path(__file__).resolve().parents[1])

with socket.socket() as sock:
    sock.bind(('127.0.0.1',0))
    port = str(sock.getsockname()[1])
proc = subprocess.Popen(['build/Fixture','0',port,'--marker'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
try:
    assert proc.stdout.readline().startswith('READY')
    with sync_playwright() as p:
        exe = next((Path.home() / "Library/Caches/ms-playwright").glob("chromium_headless_shell-*/chrome-headless-shell-*/chrome-headless-shell"),None)
        browser = p.chromium.launch(executable_path=str(exe) if exe else None,headless=True)
        page = browser.new_page(viewport={'width':1024,'height':768})
        page.on('pageerror',lambda e: print(e))
        page.goto('http://127.0.0.1:'+port+'/fps',wait_until='domcontentloaded')
        page.wait_for_selector('[data-state="live"]',timeout=9000)
        page.wait_for_timeout(3500)
        path = Path.home()/'Library/Logs'/f'MiniUSB-fps-{proc.pid}.csv'
        data = path.read_text()
        print(data)
        assert any(int(row.split(',')[11])>5 for row in data.splitlines())
        assert page.locator('#surface').is_visible()
        for row in data.splitlines():
            fields = list(map(int, row.split(',')[7:]))
            assert fields[4] <= fields[1]+1 and fields[4] <= 125
        page.goto('http://127.0.0.1:'+port+'/classic',wait_until='domcontentloaded')
        page.wait_for_selector('[data-state="live"]',timeout=9000)
        assert page.locator('#screen').is_visible() and not page.locator('#surface').is_visible()
        print("PASS WebSocket draw counts + MJPEG fallback")
        browser.close()
finally:
    proc.communicate('quit\n',timeout=4)
