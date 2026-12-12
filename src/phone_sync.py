"""Wi-Fi sync server for the SpotVault Android companion app.

The phone finds the PC with a UDP broadcast (or the user types the IP shown
in the "Phone Sync" window), then pulls the library over HTTP:

    GET /api/status                 public: app name, version, pin required
    GET /api/library                playlists + tracks (needs PIN)
    GET /api/file?path=<rel>        audio file, supports Range (needs PIN)
    GET /api/art?path=<rel>         embedded album art of a track (needs PIN)
    GET /api/cover?folder=<name>    playlist cover image (needs PIN)
    GET /api/search?q=<text>        find songs online (needs PIN)
    GET /api/preview?url=<song>     stream a search result for a listen (needs PIN)
    GET /api/preview?q=<title artist>  stream the best match for a song name (needs PIN)
    GET /api/tracks?url=<playlist>  the songs of a playlist, for Play online (needs PIN)
    GET /api/trending?country=IN&chart=apple  top songs charts (needs PIN)
    POST /api/download              {"url", "folder"}: the PC downloads a song into a
                                    playlist folder, returns {"job"} (needs PIN)
    GET /api/job?id=<job>           download state: queued/working/done/failed (needs PIN)

Every protected request carries the PIN in the ``X-SpotVault-Pin`` header.
"""

import loudness
import hashlib
import json
import os
import secrets
import socket
import socketserver
import threading
import time
import urllib.parse
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HTTP_PORT = 50505
DISCOVERY_PORT = 50506
DISCOVERY_MAGIC = b"SPOTVAULT_DISCOVER_V1"
API_VERSION = 1
APP_VERSION = "1.3"

AUDIO_MIME = {
    ".mp3": "audio/mpeg",
    ".m4a": "audio/mp4",
    ".aac": "audio/aac",
    ".flac": "audio/flac",
    ".wav": "audio/wav",
    ".ogg": "audio/ogg",
    ".opus": "audio/ogg",
}

CHUNK = 256 * 1024
MAX_FAILED_PINS = 10
LOCKOUT_SECONDS = 60


def generate_pin():
    return f"{secrets.randbelow(1_000_000):06d}"


def get_lan_ips():
    """Returns IPv4 addresses of this PC, the default-route one first."""
    ips = []
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        # No packet is sent; this only asks the OS which interface it would use.
        s.connect(("10.255.255.255", 1))
        ips.append(s.getsockname()[0])
        s.close()
    except OSError:
        pass
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if ip not in ips and not ip.startswith("127."):
                ips.append(ip)
    except OSError:
        pass
    return [ip for ip in ips if not ip.startswith("127.")]


# -------------------------------------------------------------
# Tag reading (mutagen ships with spotdl)
# -------------------------------------------------------------
_meta_cache = {}
_meta_lock = threading.Lock()


def _first(tags, key):
    try:
        val = tags.get(key)
        if isinstance(val, list):
            val = val[0] if val else None
        return str(val).strip() if val else ""
    except Exception:
        return ""


def read_track_meta(full_path, size, mtime):
    key = (full_path, size, mtime)
    with _meta_lock:
        if key in _meta_cache:
            return _meta_cache[key]

    stem = os.path.splitext(os.path.basename(full_path))[0]
    # spotdl names files "Artist - Title"
    if " - " in stem:
        artist, title = stem.split(" - ", 1)
    else:
        artist, title = "", stem
    meta = {"title": title, "artist": artist, "album": "", "duration": 0.0}

    try:
        import mutagen
        audio = mutagen.File(full_path, easy=True)
        if audio is not None:
            if audio.tags:
                meta["title"] = _first(audio.tags, "title") or meta["title"]
                meta["artist"] = _first(audio.tags, "artist") or meta["artist"]
                meta["album"] = _first(audio.tags, "album")
            if getattr(audio, "info", None) is not None:
                meta["duration"] = round(float(getattr(audio.info, "length", 0) or 0), 2)
    except Exception:
        pass

    with _meta_lock:
        _meta_cache[key] = meta
    return meta


def read_embedded_art(full_path):
    """Returns (bytes, mime) of the embedded cover, or (None, None)."""
    try:
        import mutagen
        audio = mutagen.File(full_path)
        if audio is None or audio.tags is None:
            return None, None
        tags = audio.tags
        # MP4 / M4A
        covr = tags.get("covr") if hasattr(tags, "get") else None
        if covr:
            img = covr[0]
            fmt = getattr(img, "imageformat", 13)
            return bytes(img), "image/png" if fmt == 14 else "image/jpeg"
        # MP3 (ID3 APIC)
        if hasattr(tags, "getall"):
            frames = tags.getall("APIC")
            if frames:
                return frames[0].data, frames[0].mime or "image/jpeg"
        # FLAC / OGG
        pictures = getattr(audio, "pictures", None)
        if pictures:
            return pictures[0].data, pictures[0].mime or "image/jpeg"
    except Exception:
        pass
    return None, None


# -------------------------------------------------------------
# HTTP handler
# -------------------------------------------------------------
class _Handler(BaseHTTPRequestHandler):
    server_version = "SpotVault"
    protocol_version = "HTTP/1.1"

    @property
    def sync(self):
        return self.server.sync

    def log_message(self, format, *args):
        pass

    # --- helpers -------------------------------------------------
    def _send_json(self, code, obj):
        body = json.dumps(obj).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _send_bytes(self, data, mime):
        self.send_response(200)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "max-age=3600")
        self.end_headers()
        self.wfile.write(data)

    def _error(self, code, msg):
        self._send_json(code, {"error": msg})

    def _authorized(self):
        ip = self.client_address[0]
        if self.sync.is_locked_out(ip):
            self._error(429, "Too many wrong PINs. Wait a minute.")
            return False
        given = self.headers.get("X-SpotVault-Pin", "")
        if not given:
            # Audio players can't always send headers, so the preview stream
            # may carry the PIN in the query string instead.
            q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            given = q.get("pin", [""])[0]
        local = os.environ.get("SV_LOCAL_TOKEN", "")
        if local and ip in ("127.0.0.1", "::1") and secrets.compare_digest(given.encode(), local.encode()):
            return True  # the SpotVault 2.0 Windows app on this PC
        if secrets.compare_digest(given.encode(), self.sync.get_pin().encode()):
            self.sync.note_client(ip, self.headers.get("X-SpotVault-Device", "Phone"))
            return True
        self.sync.note_failed_pin(ip)
        self._error(401, "Wrong PIN")
        return False

    # --- routing -------------------------------------------------
    def do_GET(self):
        parsed = urllib.parse.urlparse(self.path)
        query = urllib.parse.parse_qs(parsed.query)
        route = parsed.path.rstrip("/")
        try:
            if route == "/api/status":
                return self._send_json(200, {
                    "app": "SpotVault",
                    "version": getattr(getattr(self.sync, "engine", None), "version", None) or APP_VERSION,
                    "api": API_VERSION,
                    "name": socket.gethostname(),
                    "pin_required": True,
                })
            if not self._authorized():
                return
            if route.startswith("/api/engine"):
                return self._engine("GET", route, query, b"")
            if route == "/api/library":
                return self._send_json(200, self.sync.build_library())
            if route == "/api/file":
                return self._serve_file(query.get("path", [""])[0])
            if route == "/api/art":
                return self._serve_art(query.get("path", [""])[0])
            if route == "/api/cover":
                return self._serve_cover(query.get("folder", [""])[0])
            if route == "/api/search":
                return self._search(query.get("q", [""])[0])
            if route == "/api/suggest":
                return self._suggest(query.get("q", [""])[0])
            if route == "/api/preview":
                url = query.get("url", [""])[0]
                q = query.get("q", [""])[0]
                if not url and q:
                    # Play online: a song known only by name (Spotify) -> its best match.
                    try:
                        url = self.sync.url_for_query(q)
                    except Exception as e:
                        return self._error(502, f"No match: {type(e).__name__}")
                return self._preview(url)
            if route == "/api/tracks":
                import sources
                try:
                    return self._send_json(200, {"tracks": sources.list_tracks(query.get("url", [""])[0])})
                except Exception as e:
                    return self._error(502, f"Couldn't read that playlist ({type(e).__name__})")
            if route == "/api/trending":
                import sources
                country = query.get("country", ["IN"])[0]
                chart = query.get("chart", ["apple"])[0]
                try:
                    return self._send_json(200, {"charts": sources.trending_charts(country),
                                                 "songs": [] if chart == "apple" else sources.trending_songs(country, chart)})
                except Exception as e:
                    return self._error(502, f"Couldn't load the chart ({type(e).__name__})")
            if route == "/api/job":
                job = self.sync.get_job(query.get("id", [""])[0])
                return self._send_json(200, job) if job else self._error(404, "Unknown job")
            self._error(404, "Not found")
        except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
            pass

    def do_POST(self):
        route = urllib.parse.urlparse(self.path).path.rstrip("/")
        try:
            if route == "/api/upload":
                # Two-way sync (2.5.0): a song saved on the phone, streamed to this PC.
                if not self._authorized():
                    return
                q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
                arg = lambda k: (q.get(k) or [""])[0]
                result, err = self.sync.receive_upload(
                    arg("folder"), arg("title"), arg("name"),
                    [f for f in arg("also").split("|") if f][:50],
                    self.rfile, int(self.headers.get("Content-Length") or 0))
                if err:
                    return self._error(400, err)
                return self._send_json(200, result)
            length = int(self.headers.get("Content-Length") or 0)
            body = self.rfile.read(min(length, 64 * 1024)) if length > 0 else b""
            if not self._authorized():
                return
            if route.startswith("/api/engine"):
                return self._engine("POST", route, {}, body)
            if route == "/api/delete":
                try:
                    data = json.loads(body or b"{}")
                except ValueError:
                    return self._error(400, "Bad JSON")
                return self._send_json(200, self.sync.delete_from_phone(
                    [str(x) for x in data.get("paths") or []][:5000],
                    [str(x) for x in data.get("folders") or []][:500]))
            if route == "/api/playlist":
                # AI connector (MCP): a new, empty playlist.
                engine = getattr(self.sync, "engine", None)
                if engine is None:
                    return self._error(400, "Make playlists in the SpotVault app")
                try:
                    data = json.loads(body or b"{}")
                except ValueError:
                    return self._error(400, "Bad JSON")
                item, err = engine.add_local_playlist(str(data.get("name", "")))
                if err:
                    return self._error(400, err)
                return self._send_json(200, {"ok": True, "folder": item["folder"]})
            if route == "/api/download":
                try:
                    data = json.loads(body or b"{}")
                except ValueError:
                    return self._error(400, "Bad JSON")
                job, err = self.sync.start_download(str(data.get("url", "")), str(data.get("folder", "")),
                                                    str(data.get("title", "")),
                                                    [str(x) for x in data.get("also") or []][:50])
                if err:
                    return self._error(400, err)
                return self._send_json(200, job)
            self._error(404, "Not found")
        except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
            pass

    def _engine(self, method, route, query, body):
        """SpotVault 2.0's Windows app controls the engine here, from this PC only."""
        engine = getattr(self.sync, "engine", None)
        if engine is None or self.client_address[0] not in ("127.0.0.1", "::1"):
            return self._error(404, "Not found")
        code, obj = engine.handle(method, route, query, body)
        return self._send_json(code, obj)

    # --- online songs --------------------------------------------
    def _suggest(self, q):
        """Search suggestions while the phone's user types."""
        q = q.strip()[:100]
        out = []
        if q:
            try:
                from ytmusicapi import YTMusic
                out = [x for x in YTMusic().get_search_suggestions(q) if isinstance(x, str)][:8]
            except Exception:
                out = []
        return self._send_json(200, {"suggestions": out})

    def _search(self, q):
        q = q.strip()[:200]
        if not q:
            return self._send_json(200, {"results": []})
        import sources
        try:
            results = sources.search_any(q, 20)
        except Exception as e:
            return self._error(502, f"Search failed: {type(e).__name__}")
        return self._send_json(200, {"results": [
            {k: r.get(k, "") for k in ("title", "artist", "duration", "url", "thumb")} for r in results
        ]})

    def _preview(self, url):
        import requests
        import sources
        source, clean = sources.normalize_url(url)
        if not clean or source == sources.SPOTIFY:
            return self._error(400, "Unsupported link")
        try:
            direct, headers, mime = self.sync.stream_for(clean)
        except Exception as e:
            return self._error(502, f"Preview failed: {type(e).__name__}")
        rng = self.headers.get("Range", "")
        up_headers = dict(headers)
        up_headers["Range"] = rng if rng.startswith("bytes=") else "bytes=0-"
        try:
            up = requests.get(direct, headers=up_headers, stream=True, timeout=20)
        except Exception:
            return self._error(502, "Stream unavailable")
        try:
            if up.status_code not in (200, 206):
                self.sync.forget_stream(clean)
                return self._error(502, f"Stream answered {up.status_code}")
            self.send_response(up.status_code)
            self.send_header("Content-Type", mime)
            self.send_header("Accept-Ranges", "bytes")
            for h in ("Content-Length", "Content-Range"):
                if up.headers.get(h):
                    self.send_header(h, up.headers[h])
            self.end_headers()
            for chunk in up.iter_content(CHUNK):
                if chunk:
                    self.wfile.write(chunk)
        finally:
            up.close()

    def _serve_file(self, rel):
        full = self.sync.resolve_track(rel)
        if not full:
            return self._error(404, "Track not found")
        size = os.path.getsize(full)
        start, end = 0, size - 1
        status = 200

        rng = self.headers.get("Range", "")
        if rng.startswith("bytes="):
            try:
                a, b = rng[6:].split(",")[0].split("-")
                if a:
                    start = int(a)
                    end = int(b) if b else size - 1
                else:  # suffix range: last N bytes
                    start = max(0, size - int(b))
                if start > end or start >= size:
                    self.send_response(416)
                    self.send_header("Content-Range", f"bytes */{size}")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                end = min(end, size - 1)
                status = 206
            except ValueError:
                start, end, status = 0, size - 1, 200

        length = end - start + 1
        ext = os.path.splitext(full)[1].lower()
        self.send_response(status)
        self.send_header("Content-Type", AUDIO_MIME.get(ext, "application/octet-stream"))
        self.send_header("Content-Length", str(length))
        self.send_header("Accept-Ranges", "bytes")
        if status == 206:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()

        with open(full, "rb") as f:
            f.seek(start)
            remaining = length
            while remaining > 0:
                chunk = f.read(min(CHUNK, remaining))
                if not chunk:
                    break
                self.wfile.write(chunk)
                remaining -= len(chunk)
        if start == 0 and remaining == 0:
            self.sync.note_sent(self.client_address[0], rel)

    def _serve_art(self, rel):
        full = self.sync.resolve_track(rel)
        if not full:
            return self._error(404, "Track not found")
        data, mime = read_embedded_art(full)
        if not data:
            return self._error(404, "No artwork")
        self._send_bytes(data, mime)

    def _serve_cover(self, folder):
        img_path = self.sync.cover_path(folder)
        if not img_path:
            return self._error(404, "No cover")
        with open(img_path, "rb") as f:
            data = f.read()
        mime = "image/png" if data[:4] == b"\x89PNG" else "image/jpeg"
        self._send_bytes(data, mime)


class _Server(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = False  # never steal the port from another running copy

    def server_bind(self):
        # HTTPServer.server_bind calls socket.getfqdn(), which can stall for
        # seconds on Windows. The name is unused, so skip it.
        socketserver.TCPServer.server_bind(self)
        host, port = self.server_address[:2]
        self.server_name = host
        self.server_port = port


# -------------------------------------------------------------
# Public controller
# -------------------------------------------------------------
class PhoneSyncServer:
    """
    get_state(): returns (master_folder, playlists) where playlists is the app's
                 list of dicts with "folder", "title", "img_path".
    get_pin():   returns the current 6-digit PIN.
    on_event(text): optional, called from worker threads with activity text.
    """

    def __init__(self, get_state, get_pin, on_event=None):
        self._get_state = get_state
        self.get_pin = get_pin
        self._on_event = on_event or (lambda text: None)
        self._httpd = None
        self._udp = None
        self.running = False
        self.error = ""
        self._failed = {}
        self._clients = {}
        self._lock = threading.Lock()
        self.on_library_changed = None   # set by the app: refresh after phone downloads
        self.on_delete_playlist = None   # set by the app: remove a playlist the phone deleted
        self.engine = None               # SpotVault 2.0: the windowless engine (engine.py)
        self._jobs = {}
        self._job_queue = []
        self._job_cv = threading.Condition()
        self._streams = {}
        threading.Thread(target=self._job_loop, daemon=True).start()

    # --- lifecycle -----------------------------------------------
    def start(self):
        # Measure song loudness in the background for the phone's even volume.
        def _start_loudness():
            try:
                import sources
                loudness.start(sources.ensure_ffmpeg())
            except Exception:
                pass
        threading.Thread(target=_start_loudness, daemon=True).start()
        try:
            self._httpd = _Server(("0.0.0.0", HTTP_PORT), _Handler)
            self._httpd.sync = self
        except OSError as e:
            self.error = f"Port {HTTP_PORT} is busy or blocked ({e.strerror or e})."
            self.running = False
            return False
        threading.Thread(target=self._httpd.serve_forever, daemon=True).start()

        try:
            self._udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            self._udp.bind(("0.0.0.0", DISCOVERY_PORT))
            threading.Thread(target=self._discovery_loop, daemon=True).start()
        except OSError:
            # Discovery is a convenience; manual IP entry still works.
            self._udp = None

        self.running = True
        self.error = ""
        return True

    def stop(self):
        if self._httpd:
            self._httpd.shutdown()
            self._httpd.server_close()
            self._httpd = None
        if self._udp:
            try:
                self._udp.close()
            except OSError:
                pass
            self._udp = None
        self.running = False

    def _discovery_loop(self):
        sock = self._udp
        while sock is not None and self._udp is sock:
            try:
                data, addr = sock.recvfrom(1024)
            except OSError:
                return
            if not data.startswith(DISCOVERY_MAGIC):
                continue
            reply = json.dumps({
                "app": "SpotVault",
                "api": API_VERSION,
                "name": socket.gethostname(),
                "port": HTTP_PORT,
            }).encode("utf-8")
            try:
                sock.sendto(reply, addr)
            except OSError:
                pass

    # --- auth bookkeeping ----------------------------------------
    def is_locked_out(self, ip):
        with self._lock:
            count, since = self._failed.get(ip, (0, 0))
            if count >= MAX_FAILED_PINS and time.time() - since < LOCKOUT_SECONDS:
                return True
            if count >= MAX_FAILED_PINS:
                self._failed.pop(ip, None)
            return False

    def note_failed_pin(self, ip):
        with self._lock:
            count, _ = self._failed.get(ip, (0, 0))
            self._failed[ip] = (count + 1, time.time())
        self._on_event(f"Wrong PIN from {ip}")

    def note_client(self, ip, device):
        with self._lock:
            self._failed.pop(ip, None)
            last = self._clients.get(ip, 0)
            self._clients[ip] = time.time()
        if time.time() - last > 300:
            self._on_event(f"{device} connected ({ip})")

    def note_sent(self, ip, rel):
        self._on_event(f"Sent {os.path.basename(rel)}")

    # --- library -------------------------------------------------
    def _snapshot(self):
        master, playlists = self._get_state()
        return os.path.realpath(master), [dict(p) for p in playlists]

    def build_library(self):
        master, playlists = self._snapshot()
        out = []
        # One copy per song: files linked together (dedupe.py) go to the phone as one
        # track (same id and path), so the phone stores the song once.
        canon = {}
        for pl in playlists:
            folder = pl.get("folder", "")
            try:
                for entry in os.scandir(os.path.join(master, folder)):
                    if folder and entry.is_file() and os.path.splitext(entry.name)[1].lower() in AUDIO_MIME:
                        st = os.stat(entry.path)
                        if st.st_nlink > 1:
                            rel = f"{folder}/{entry.name}"
                            key = (st.st_dev, st.st_ino)
                            canon[key] = min(canon.get(key, rel), rel)
            except OSError:
                pass
        for pl in playlists:
            folder = pl.get("folder", "")
            folder_path = os.path.join(master, folder)
            tracks = []
            if folder and os.path.isdir(folder_path):
                entries = []
                for entry in os.scandir(folder_path):
                    ext = os.path.splitext(entry.name)[1].lower()
                    if entry.is_file() and ext in AUDIO_MIME:
                        entries.append(entry)
                entries.sort(key=lambda e: e.name.casefold())
                for entry in entries:
                    st = os.stat(entry.path)
                    rel = canon.get((st.st_dev, st.st_ino), f"{folder}/{entry.name}") if st.st_nlink > 1 else f"{folder}/{entry.name}"
                    meta = read_track_meta(entry.path, st.st_size, int(st.st_mtime))
                    tracks.append({
                        "id": hashlib.sha1(rel.encode("utf-8")).hexdigest()[:16],
                        "path": rel,
                        "file": entry.name,
                        "size": st.st_size,
                        "mtime": int(st.st_mtime),
                        **meta,
                        # Even volume: dB to turn this song down by (measured in the background).
                        "gain": loudness.gain_for(entry.path, st.st_size, int(st.st_mtime)),
                    })
            img = pl.get("img_path", "")
            out.append({
                "folder": folder,
                "title": pl.get("title", folder) or folder,
                "url": pl.get("url", ""),
                "has_cover": bool(img and os.path.isfile(img)),
                "tracks": tracks,
            })
        return {
            "api": API_VERSION,
            "name": socket.gethostname(),
            "generated": int(time.time()),
            "playlists": out,
        }

    MAX_UPLOAD = 300 * 1024 * 1024

    def receive_upload(self, folder, title, name, also, stream, length):
        """Saves a song from the phone into a playlist folder (made if needed) and
        shows it in the [also] playlists too, stored once. Returns the id and path
        the song has in this PC's library, so the phone keeps its own copy."""
        engine = self.engine
        if engine is None:
            return None, "Update SpotVault on your PC to send songs from the phone."
        name = os.path.basename((name or "").replace("\\", "/"))
        if not name or os.path.splitext(name)[1].lower() not in AUDIO_MIME:
            return None, "Not a song file"
        if length <= 0 or length > self.MAX_UPLOAD:
            return None, "Bad size"

        def ensure(f, t=""):
            master, playlists = self._snapshot()
            for p in playlists:
                if p.get("folder", "").lower() == (f or "").lower():
                    return p.get("folder")
            item, err = engine.add_local_playlist(f)
            if err or not item:
                return None
            if t and t != item.get("title"):
                item["title"] = t[:120]
                engine._save_config()
            return item.get("folder")

        target = ensure(folder, title)
        if not target:
            return None, "Couldn't make that playlist on the PC"
        master, _ = self._snapshot()
        dest = os.path.join(master, target, name)
        if os.path.isfile(dest) and os.path.getsize(dest) == length:
            # Already here (an earlier send that the phone didn't hear back from).
            stream.read(length)
        else:
            base, ext = os.path.splitext(dest)
            n = 2
            while os.path.exists(dest):
                dest = f"{base} ({n}){ext}"
                n += 1
            part = dest + ".part"
            got = 0
            try:
                with open(part, "wb") as f:
                    while got < length:
                        chunk = stream.read(min(1024 * 1024, length - got))
                        if not chunk:
                            break
                        f.write(chunk)
                        got += len(chunk)
                if got != length:
                    os.remove(part)
                    return None, "The upload was cut off"
                os.replace(part, dest)
            except OSError as e:
                try:
                    os.remove(part)
                except OSError:
                    pass
                return None, f"Couldn't save the song: {e}"
        rels = [f"{target}/{os.path.basename(dest)}"]
        extra = []
        for f in also:
            g = ensure(f)
            if g and g != target:
                extra.append(g)
        if extra:
            import dedupe
            dedupe.place(dest, [os.path.join(master, g) for g in extra])
            rels += [f"{g}/{os.path.basename(dest)}" for g in extra if os.path.isfile(os.path.join(master, g, os.path.basename(dest)))]
        rel = min(rels) if len(rels) > 1 else rels[0]  # same id rule as build_library
        self._on_event(f"Phone sent {os.path.basename(dest)}")
        if self.on_library_changed:
            try:
                self.on_library_changed()
            except Exception:
                pass
        return {"id": hashlib.sha1(rel.encode("utf-8")).hexdigest()[:16], "path": rel, "folder": target}, None

    def delete_from_phone(self, paths, folders):
        """The phone chose "Delete from phone and PC". Songs: delete the file and
        leave a .skip marker so the next sync doesn't download it again.
        Playlists: the app removes them (folder goes to the Recycle Bin)."""
        songs = 0
        for rel in paths:
            full = self.resolve_track(rel)
            if not full:
                continue
            try:
                os.remove(full)
                with open(full + ".skip", "w", encoding="utf-8") as f:
                    f.write("Deleted from the SpotVault phone app\n")
                songs += 1
            except OSError:
                pass
        removed = 0
        master, playlists = self._snapshot()
        known = {p.get("folder") for p in playlists}
        for folder in folders:
            if folder in known and self.on_delete_playlist:
                try:
                    self.on_delete_playlist(folder)
                    removed += 1
                except Exception:
                    pass
        if songs or removed:
            self._on_event(f"Phone deleted {songs} song(s) and {removed} playlist(s)")
            if self.on_library_changed:
                try:
                    self.on_library_changed()
                except Exception:
                    pass
        return {"songs": songs, "playlists": removed}

    def resolve_track(self, rel):
        """Maps a relative path to a real file inside a known playlist folder."""
        if not rel or "\x00" in rel:
            return None
        master, playlists = self._snapshot()
        parts = rel.replace("\\", "/").split("/")
        if len(parts) != 2 or parts[1] in ("", ".", ".."):
            return None
        folders = {p.get("folder") for p in playlists}
        if parts[0] not in folders:
            return None
        full = os.path.realpath(os.path.join(master, parts[0], parts[1]))
        if os.path.commonpath([full, master]) != master:
            return None
        if os.path.splitext(full)[1].lower() not in AUDIO_MIME or not os.path.isfile(full):
            return None
        return full

    def cover_path(self, folder):
        _, playlists = self._snapshot()
        for pl in playlists:
            if pl.get("folder") == folder:
                img = pl.get("img_path", "")
                if img and os.path.isfile(img):
                    return img
        return None

    # --- downloads requested by the phone ------------------------
    def start_download(self, url, folder, title="", also=()):
        import sources
        source, clean = sources.normalize_url(url)
        if not clean or source == sources.SPOTIFY:
            return None, "Unsupported link"
        master, playlists = self._snapshot()
        if folder not in {p.get("folder") for p in playlists}:
            return None, "That playlist is not on this PC"
        job = {"id": uuid.uuid4().hex[:12], "state": "queued", "url": clean, "folder": folder,
               "title": title[:200], "path": "", "error": "", "created": int(time.time()),
               # Save to several playlists: downloaded once, then linked into these folders too.
               "also": [f for f in also if f != folder and f in {p.get("folder") for p in playlists}]}
        with self._job_cv:
            # Forget finished jobs older than an hour.
            now = time.time()
            for jid in [j for j, v in self._jobs.items() if v["state"] in ("done", "failed") and now - v["created"] > 3600]:
                self._jobs.pop(jid, None)
            self._jobs[job["id"]] = job
            self._job_queue.append(job["id"])
            self._job_cv.notify()
        self._on_event(f"Phone asked for {title or clean}")
        return dict(job), None

    def get_job(self, job_id):
        with self._job_cv:
            job = self._jobs.get(job_id)
            return dict(job) if job else None

    def _job_loop(self):
        while True:
            with self._job_cv:
                while not self._job_queue:
                    self._job_cv.wait()
                job_id = self._job_queue.pop(0)
                job = self._jobs.get(job_id)
                if not job:
                    continue
                job["state"] = "working"
            self._run_job(job)

    def _run_job(self, job):
        import sources
        master, _ = self._snapshot()
        target = os.path.join(master, job["folder"])
        saved, errors = [], []

        def report(kind, title, detail):
            if kind == "done":
                saved.append(title)
            elif kind == "skip":
                saved.append(None)
            else:
                errors.append(title)

        try:
            ffmpeg = sources.ensure_ffmpeg()
            if not ffmpeg:
                raise RuntimeError("FFmpeg is not available on the PC")
            sources.download([job["url"]], target, report, ffmpeg)
        except Exception as e:
            errors.append(f"{type(e).__name__}: {e}")

        with self._job_cv:
            if saved:
                job["state"] = "done"
                name = saved[0]
                job["path"] = f"{job['folder']}/{name}.m4a" if name else ""
                job["already"] = name is None
                if name and job.get("also"):
                    import dedupe
                    dedupe.place(os.path.join(target, f"{name}.m4a"), [os.path.join(master, f) for f in job["also"]])
            else:
                job["state"] = "failed"
                job["error"] = (errors[0] if errors else "Download failed")[:200]
        if job["state"] == "done":
            what = job["title"] or job["path"] or "song"
            self._on_event(f"Already in {job['folder']}: {what}" if job.get("already") else f"Downloaded for phone: {what}")
            if self.on_library_changed:
                try:
                    self.on_library_changed()
                except Exception:
                    pass
        else:
            self._on_event(f"Phone download failed: {job['error']}")

    # --- preview stream cache ------------------------------------
    def stream_for(self, url):
        """Direct stream URLs expire after a few hours; keep them for 30 minutes."""
        import sources
        with self._lock:
            hit = self._streams.get(url)
            if hit and time.time() - hit[0] < 1800:
                return hit[1]
        resolved = sources.resolve_stream(url)
        with self._lock:
            if len(self._streams) > 50:
                self._streams.clear()
            self._streams[url] = (time.time(), resolved)
        return resolved

    def url_for_query(self, q):
        """Search result cache for Play online, so replaying a song doesn't search again."""
        import sources
        with self._lock:
            cache = self.__dict__.setdefault("_query_urls", {})
            if q in cache:
                return cache[q]
        url = sources.best_url_for(q)
        with self._lock:
            if len(cache) > 500:
                cache.clear()
            cache[q] = url
        return url

    def forget_stream(self, url):
        with self._lock:
            self._streams.pop(url, None)
