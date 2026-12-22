"""The phone's downloader against forced YouTube refusals. Needs internet.

    python spotvault_mobile/test/phone_downloader_test.py [case ...]

Runs the real python/main.py server code with FFmpeg hidden, like on a phone.
"""
import json
import os
import shutil
import socket
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(HERE, "..", "python"), os.path.join(HERE, "..", "..", "src")]
WORK = tempfile.mkdtemp(prefix="sv_dl_")
os.environ.update(SV_TOKEN="t", SV_MUSIC=os.path.join(WORK, "Music"), SV_ART=os.path.join(WORK, "art"))
os.environ["PATH"] = os.pathsep.join(
    p for p in os.environ["PATH"].split(os.pathsep) if not os.path.exists(os.path.join(p, "ffmpeg.exe")) and not os.path.exists(os.path.join(p, "ffmpeg")))
os.chdir(WORK)

import importlib.util  # noqa: E402

# main.py serves as soon as it runs (that's how the phone starts it), so it runs on a thread.
with socket.socket() as probe:
    probe.bind(("127.0.0.1", 0))
    PORT = probe.getsockname()[1]
os.environ["SV_PORT"] = str(PORT)
spec = importlib.util.spec_from_file_location("main", os.path.join(HERE, "..", "python", "main.py"))
main = importlib.util.module_from_spec(spec)
threading.Thread(target=spec.loader.exec_module, args=(main,), daemon=True).start()
for _ in range(100):
    try:
        urllib.request.urlopen(f"http://127.0.0.1:{PORT}/api/status", timeout=2).close()
        break
    except OSError:
        time.sleep(0.1)
else:
    raise SystemExit("the downloader didn't start")
from mutagen.mp4 import MP4  # noqa: E402

SONG = {"url": "https://music.youtube.com/watch?v=SXWIeMZy2UY", "title": 'Aeroplane (From "Think Indie")',
        "artist": "Paal Dabba", "secs": 169, "thumb": "", "folder": "Test"}
real_grab, tries = main._grab, []


def refuse(rule):
    """rule(url, format) -> error text to fail that try with, or None to let it through."""
    tries.clear()

    def grab(url, fmt, folder):
        why = rule(url, fmt)
        tries.append(("stream" if fmt == main.STREAMED_FORMAT else "direct", "refused" if why else "real", url))
        if why:
            raise RuntimeError(why)
        return real_grab(url, fmt, folder)
    main._grab = grab


def save(**changes):
    job, err = main.start_download(dict(SONG, **changes))
    assert not err, err
    end = time.time() + 50
    while time.time() < end:
        j = main._jobs[job["id"]]
        if j["state"] in ("done", "failed"):
            left = os.path.join(main.MUSIC, j["folder"], ".sv_tmp")
            assert not os.path.exists(left), "leftover temp files"
            return dict(j)
        time.sleep(0.2)
    raise AssertionError("too slow")


def check_song(job, secs=168):
    assert job["state"] == "done", job
    m = MP4(os.path.join(main.MUSIC, *job["path"].split("/")))
    assert abs(m.info.length - secs) < 15 and abs(job["duration"] - m.info.length) < 1, (m.info.length, job["duration"])
    assert m["\xa9nam"] == [SONG["title"]]


def listen(url):
    req = urllib.request.Request(f"http://127.0.0.1:{PORT}/api/preview?pin=t&url={urllib.parse.quote(url, safe='')}",
                                 headers={"Range": "bytes=0-65535"})
    with urllib.request.urlopen(req, timeout=60) as r:
        body = r.read()
    assert r.status == 206 and len(body) == 65536 and body[4:8] == b"ftyp", (r.status, len(body), body[:12])


def case_refused_link():
    """403 on the direct file: the streamed copy is saved instead."""
    refuse(lambda u, f: None if f == main.STREAMED_FORMAT else "HTTP Error 403: Forbidden")
    check_song(save(folder="Link"))
    assert [t[0] for t in tries] == ["direct", "stream"], tries


def case_bot_check():
    """The whole upload is refused: another version is offered, can be heard, then saved."""
    bot = "Sign in to confirm you\u2019re not a bot"
    refuse(lambda u, f: bot if "SXWIeMZy2UY" in u else None)
    job = save(folder="Bot")
    assert job["state"] == "failed" and job["why"] == "bot", job
    alt = job["alt"]
    print("   offered:", ascii({k: alt[k] for k in ("title", "artist", "duration", "url")}) if alt else None)
    assert alt and "SXWIeMZy2UY" not in alt["url"], job
    json.dumps(job)
    listen(alt["url"])
    before = len(tries)
    check_song(save(folder="Bot", url=alt["url"]))
    assert len(tries) == before, "saving after listening downloaded it again"


def case_nothing_found():
    """No other version: fails with no offer, and never offers a different song."""
    refuse(lambda u, f: "Video unavailable")
    job = save(folder="None", title="Qzxv Wplk Nonexistent", artist="Zzqx")
    assert job["state"] == "failed" and job["alt"] is None and len(tries) == 1, (job, tries)


def case_no_internet():
    refuse(lambda u, f: "Failed to resolve host")
    job = save(folder="Net")
    assert job["why"] == "net" and job["alt"] is None and len(tries) == 3, (job, tries)


def case_listen_refused():
    """Listening to a song whose live stream is refused still plays."""
    refuse(lambda u, f: None if f == main.STREAMED_FORMAT else "HTTP Error 403: Forbidden")
    main._streams[SONG["url"]] = (time.time(), (f"http://127.0.0.1:{PORT}/nothing", {}, "audio/mp4"))
    listen(SONG["url"])


assert not shutil.which("ffmpeg")
names = sys.argv[1:] or [n[5:] for n in list(globals()) if n.startswith("case_")]
try:
    for n in names:
        t0 = time.time()
        globals()["case_" + n]()
        print("ok  ", n, f"{time.time() - t0:.1f}s")
finally:
    os.chdir(HERE)
    shutil.rmtree(WORK, ignore_errors=True)
