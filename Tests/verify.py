"""Test bundled receiver and production HTTP + JPEG implementation with fake pixels on localhost."""
import io, subprocess, os, socket, time, http.client
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[1]
os.chdir(ROOT)
out = ROOT / ".impeccable/review"
out.mkdir(exist_ok=True, parents=True)
with socket.socket() as sock:
    sock.bind(("127.0.0.1", 0))
    port = sock.getsockname()[1]
assert port > 10000
url = f"http://127.0.0.1:{port}/"
proc = None

def run(profile=0):
    global proc
    proc = subprocess.Popen(["build/Fixture", str(profile), str(port)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    assert proc.stdout.readline().strip() == f"READY {port}"

def cmd(s):
    proc.stdin.write(s+"\n")
    proc.stdin.flush()

def stop():
    global proc
    if proc and proc.poll() is None:
        cmd("quit")
        assert proc.wait(timeout=4) == 0
    proc = None

def request(path):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=4)
    c.request("GET", path)
    r = c.getresponse()
    c.close()
    return r

def read_frame(r):
    assert r.readline().strip() == b"--miniFrame"
    assert r.readline().strip() == b"Content-Type: image/jpeg"
    size = int(r.readline().split(b":")[1])
    assert r.readline() == b"\r\n"
    frame = r.read(size)
    assert r.readline() == b"\r\n" and frame[:2]==b"\xff\xd8" and frame[-2:]==b"\xff\xd9"
    return frame

def measure(profile, width, target):
    run(profile)
    assert request("/").read() == Path("Resources/index.html").read_bytes()
    assert request("/other").status == 404
    assert request("/health?id=a").read() == b"waiting"
    with request("/stream?id=a") as r:
        assert r.status == 200 and "multipart/x-mixed-replace" in r.headers["Content-Type"]
        for _ in range(4):
            first = read_frame(r)
        assert request("/health?id=a").read() == b"live"
        assert request("/health?id=b").read() == b"waiting"
        total = 0
        start = time.monotonic()
        for _ in range(target*2):
            data = read_frame(r)
            total += len(data)
        elapsed = time.monotonic()-start
        for b in [first, data]:
            im = Image.open(io.BytesIO(b))
            im.load()
            assert im.size == (width, width*3//4)
        assert data != first
        actual = 2*target/elapsed
        print(f"{width}x{width*3//4} target={target} received={actual:.1f} fps {total*8/elapsed/1e6:.1f} Mbit/s")
        assert actual > target*0.65
        if profile == 0:
            cmd("pause")
            start = time.monotonic()
            while time.monotonic()-start < 0.18:
                still = read_frame(r)
            assert len(still) > len(data)
            print(f"idle refinement after {time.monotonic()-start:.2f}s, moving={len(data)} B idle={len(still)} B")
            cmd("resume")
        with request("/stream?id=b") as r2:
            read_frame(r2)
            assert request("/health?id=b").read() == b"live"
            assert request("/health?id=a").read() == b"waiting"
    stop()

def browser_test():
    run()
    with sync_playwright() as p:
        exe = next((Path.home() / "Library/Caches/ms-playwright").glob("chromium_headless_shell-*/chrome-headless-shell-*/chrome-headless-shell"), None)
        browser = p.chromium.launch(executable_path=str(exe) if exe else None, headless=True, args=["--disable-background-networking"])
        page = browser.new_page(viewport={"width":1024,"height":768})
        page.set_default_timeout(16000)
        errors = []
        page.on("pageerror", lambda e: errors.append(str(e)))
        page.route("**/*", lambda route: route.continue_() if route.request.url.startswith(url) else route.abort())
        page.goto(url,wait_until="domcontentloaded")
        def ready(width=1280):
            page.wait_for_function("w => document.body.dataset.state === 'live' && (document.getElementById('surface').width===w || document.images[0].naturalWidth===w)",arg=width)
            assert not page.locator("#notice").is_visible()
        ready()
        print("receiver renders moving text")
        if not (out/"tablet.png").exists(): page.screenshot(path=out/"tablet.png",timeout=5000)
        cmd("pause")
        page.wait_for_timeout(4700)
        ready()
        cmd("resume")
        print("static hold passed")
        page.reload(wait_until="domcontentloaded")
        ready()
        print("reload passed")
        start = time.monotonic()
        cmd("cut")
        page.wait_for_selector('[data-state="offline"]')
        ready()
        print(f"stream-only disconnection recovered in {time.monotonic()-start:.2f}s without reloading page")
        for n in range(3):
            stop()
            page.wait_for_selector('[data-state="offline"]')
            if n == 0 and not (out/"offline.png").exists():
                page.screenshot(path=out/"offline.png")
                page.set_viewport_size({"width":768,"height":1024})
                page.screenshot(path=out/"portrait.png")
            start = time.monotonic()
            run((n+1)%3)
            ready([1536,2048,1280][n])
            print(f"restart #{n+1} to live in {time.monotonic()-start:.2f}s")
        page.evaluate("window.dispatchEvent(new Event('pagehide'))")
        page.wait_for_timeout(700)
        page.evaluate("window.dispatchEvent(new Event('pageshow'))")
        ready()
        print("page hide/show passed")
        assert not errors,errors
        browser.close()
    stop()

try:
    for i, (w, f) in enumerate([(1280,60),(1536,40),(2048,30)]):
        measure(i,w,f)
    browser_test()
    print("PASS synthetic only, no real display or attached device used")
finally:
    stop()
