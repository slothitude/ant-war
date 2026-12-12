"""Scratch verifier for the ANT WAR web export (lane WEB, run per boot).

Usage: python web_verify.py <tag>
Start tools/serve_web.py separately. Headless chromium, 120s boot budget,
screenshots at +20s/+40s/final, pixel-level black-screen + motion checks.
"""
import io
import json
import sys
import time
from pathlib import Path

from PIL import Image
from playwright.sync_api import sync_playwright

TAG = sys.argv[1] if len(sys.argv) > 1 else "boot"
OUT = Path(__file__).resolve().parent
URL = "http://127.0.0.1:8210/"

console: list[str] = []
errors: list[str] = []
shots: dict[str, Path] = {}


def ts() -> str:
    return f"{time.time() - T0:6.1f}s"


T0 = time.time()


def save_png(tag: str, data: bytes) -> Path:
    p = OUT / f"web_boot_{TAG}_{tag}.png"
    p.write_bytes(data)
    shots[tag] = p
    print(f"{ts()} shot {tag} saved ({len(data)} bytes)")
    return p


def try_shot(tag: str, page) -> None:
    try:
        save_png(tag, page.screenshot(timeout=60000))
    except Exception as e:
        print(f"{ts()} shot {tag} FAILED: {str(e)[:200]}")


def stats(path: Path) -> dict:
    im = Image.open(path).convert("RGB").resize((160, 90))
    px = list(im.getdata())
    lum = [0.2126 * r + 0.7152 * g + 0.0722 * b for r, g, b in px]
    mean = sum(lum) / len(lum)
    dark = sum(1 for v in lum if v < 8) / len(lum)
    uniq = len(set(px))
    return {"mean_luma": round(mean, 2), "dark_frac": round(dark, 4), "unique_colors": uniq}


def main() -> int:
    with sync_playwright() as pw:
        browser = pw.chromium.launch(
            headless=True,
            executable_path=r"C:\Users\aaron\AppData\Local\ms-playwright\chromium-1254\chrome-win64\chrome.exe",
            args=["--enable-unsafe-swiftshader"],
        )
        page = browser.new_page(viewport={"width": 1280, "height": 720})
        page.on("console", lambda m: (console.append(f"[{m.type}] {m.text[:400]}"),
                                      print(f"{ts()} console[{m.type}]: {m.text[:200]}")))
        page.on("pageerror", lambda e: (errors.append(str(e)[:400]),
                                        print(f"{ts()} PAGEERROR: {str(e)[:200]}")))
        page.on("crash", lambda c: print(f"{ts()} RENDERER CRASHED"))

        print(f"== boot {TAG}: goto {URL}")
        page.goto(URL, wait_until="domcontentloaded", timeout=30000)
        print(f"{ts()} canvas: {page.wait_for_selector('canvas', timeout=30000) is not None}")

        # poll the Godot shell's loading UI until the engine claims the canvas
        last = ""
        deadline = T0 + 120
        while time.time() < deadline:
            try:
                st = page.evaluate(
                    "() => {const t=document.querySelector('#status-text');"
                    "const p=document.querySelector('#status-progress-inner');"
                    "return t ? t.textContent : (p ? 'prog:' + p.style.width : 'no-shell')}"
                )
                if st != last:
                    print(f"{ts()} shell status: {st}")
                    last = st
                if st == "no-shell":  # engine replaced the boot DOM
                    print(f"{ts()} shell overlay gone — engine owns the canvas")
                    break
            except Exception:
                break
            time.sleep(1.0)

        try_shot("20s", page)
        page.wait_for_timeout(20000)
        try_shot("40s", page)

        # title gate says "click to take command" — click canvas center, expect live sim
        try:
            page.mouse.click(640, 360)
            print(f"{ts()} clicked canvas center (title gate)")
        except Exception as e:
            print(f"{ts()} click failed: {str(e)[:150]}")
        page.wait_for_timeout(12000)
        try_shot("postclick", page)

        try:
            canvases = page.evaluate(
                "() => Array.from(document.querySelectorAll('canvas')).map(c => ({w: c.width, h: c.height}))"
            )
            body_classes = page.evaluate("() => document.body.className")
            print(f"{ts()} canvases: {canvases} body_class='{body_classes}'")
        except Exception as e:
            print(f"{ts()} page eval failed: {str(e)[:200]}")
        try:
            browser.close()
        except Exception:
            pass

    rep = {}
    for tag, p in sorted(shots.items()):
        s = stats(p)
        rep[tag] = s
        print(f"shot {tag}: {p.name} {s}")

    fatal = [e for e in errors if any(k in e for k in ("SharedArrayBuffer", "abort", "memory", "uncaught"))]
    print("fatal errors:", fatal or "none")
    print("pageerrors (all):", errors or "none")
    err_console = [c for c in console if "[error]" in c]
    print("console errors:", err_console[:8] or "none")

    vals = list(rep.values())
    all_black = bool(vals) and all(v["dark_frac"] > 0.99 and v["unique_colors"] < 20 for v in vals)
    motion = len(vals) >= 2 and any(
        abs(vals[i]["mean_luma"] - vals[i - 1]["mean_luma"]) > 0.5
        or abs(vals[i]["unique_colors"] - vals[i - 1]["unique_colors"]) > 8
        for i in range(1, len(vals))
    )
    gate_cleared = "postclick" in rep and "40s" in rep and (
        abs(rep["postclick"]["mean_luma"] - rep["40s"]["mean_luma"]) > 0.5
        or abs(rep["postclick"]["unique_colors"] - rep["40s"]["unique_colors"]) > 8
    )
    verdict = "BOOTED" if (vals and not all_black and not fatal and (motion or gate_cleared)) else "BLACK SCREEN"
    extra = " (with motion)" if motion else " (static frames)"
    if gate_cleared:
        extra += " — title gate click resumed live sim"
    print(json.dumps({"verdict": verdict + extra, "tag": TAG, "console_lines": len(console)}, indent=1))
    return 0 if verdict == "BOOTED" else 1


if __name__ == "__main__":
    sys.exit(main())
