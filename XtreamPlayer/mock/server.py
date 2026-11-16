#!/usr/bin/env python3
"""Local Xtream Codes mock server for developing/testing XtreamPlayer.

Serves a realistic `player_api.php` panel, generated artwork, and a real HLS
stream (generated with ffmpeg on first run) so the app can be exercised
end-to-end without a provider.

    python3 mock/server.py            # http://127.0.0.1:8099
    login: test / test                # any other credentials are rejected
"""
import json
import os
import struct
import subprocess
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

ROOT = os.path.dirname(os.path.abspath(__file__))
MEDIA = os.path.join(ROOT, "media")
ART = os.path.join(ROOT, "art")
HOST, PORT = "127.0.0.1", 8099

USERNAME, PASSWORD = "test", "test"

LIVE_CATEGORIES = [
    ("1", "News"), ("2", "Sports"), ("3", "Entertainment"),
    ("4", "Movies"), ("5", "Documentary"), ("6", "Regional"),
]
MOVIE_CATEGORIES = [
    ("10", "Action"), ("11", "Comedy"), ("12", "Drama"), ("13", "Sci-Fi"),
    ("14", "Foreign"),
]
SERIES_CATEGORIES = [
    ("20", "Crime"), ("21", "Fantasy"), ("22", "Sitcom"), ("23", "Kids"),
]

LIVE_NAMES = [
    "BBC One", "Sky Sports Main Event", "CNN International", "Discovery",
    "National Geographic", "HBO", "Cartoon Network", "MTV", "Eurosport 1",
    "Bloomberg TV", "Al Jazeera", "France 24", "DW English", "ESPN",
    "Nickelodeon", "Comedy Central", "AMC", "History", "Animal Planet",
    "Travel Channel", "Food Network", "Sci-Fi Channel", "Syfy", "TNT",
]

MOVIES = [
    ("The Long Road", "13", "7.4"), ("Nightfall", "10", "6.9"),
    ("Paper Moon", "12", "8.1"), ("Cold Harbour", "12", "7.7"),
    ("Laugh Track", "11", "6.2"), ("Orbit 9", "13", "8.4"),
    ("The Heist", "10", "7.1"), ("Quiet Water", "12", "7.9"),
    ("Half Past Nine", "11", "6.5"), ("Iron Coast", "10", "7.3"),
    ("Signal Lost", "13", "8.0"), ("The Neighbours", "11", "6.8"),
    ("Red Horizon", "10", "7.6"), ("Winter Light", "12", "8.2"),
    ("Static", "13", "6.6"), ("Family Business", "11", "7.0"),
    ("The Crossing", "10", "7.8"), ("Last Bus Home", "12", "7.2"),
]

SERIES = [
    ("Harbour Lights", "20", "Crime · 2019", 3),
    ("The Ninth Gate", "21", "Fantasy · 2021", 2),
    ("Flatmates", "22", "Sitcom · 2018", 4),
    ("Borderline", "20", "Crime · 2020", 2),
    ("Emberfall", "21", "Fantasy · 2022", 1),
    ("Office Hours", "22", "Sitcom · 2023", 3),
    ("Cold Case Files", "20", "Crime · 2017", 2),
    ("Moonwell", "21", "Fantasy · 2024", 1),
    ("The Break Room", "22", "Sitcom · 2016", 5),
    ("Night Shift", "20", "Crime · 2025", 1),
]

PALETTE = [
    (233, 69, 56), (52, 106, 214), (32, 160, 120), (168, 74, 210),
    (226, 140, 44), (58, 148, 190), (196, 62, 120), (86, 96, 220),
    (44, 168, 92), (208, 90, 40), (120, 88, 200), (30, 130, 170),
]


def gradient_png(path, width, height, c1, c2):
    raw = bytearray()
    for y in range(height):
        raw.append(0)
        t = y / max(height - 1, 1)
        for x in range(width):
            u = (x / max(width - 1, 1)) * 0.4 + t * 0.6
            r = int(c1[0] + (c2[0] - c1[0]) * u)
            g = int(c1[1] + (c2[1] - c1[1]) * u)
            b = int(c1[2] + (c2[2] - c1[2]) * u)
            raw += bytes((r, g, b))

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 6))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as fh:
        fh.write(png)


def build_art():
    os.makedirs(ART, exist_ok=True)
    for index, name in enumerate(LIVE_NAMES):
        path = os.path.join(ART, f"live{index + 1}.png")
        if not os.path.exists(path):
            c1 = PALETTE[index % len(PALETTE)]
            c2 = PALETTE[(index + 5) % len(PALETTE)]
            gradient_png(path, 320, 180, c1, c2)
    for index, movie in enumerate(MOVIES):
        path = os.path.join(ART, f"movie{index + 1}.png")
        if not os.path.exists(path):
            c1 = PALETTE[(index + 3) % len(PALETTE)]
            c2 = PALETTE[(index + 8) % len(PALETTE)]
            gradient_png(path, 300, 450, c1, c2)
    for index, series in enumerate(SERIES):
        path = os.path.join(ART, f"series{index + 1}.png")
        if not os.path.exists(path):
            c1 = PALETTE[(index + 6) % len(PALETTE)]
            c2 = PALETTE[(index + 1) % len(PALETTE)]
            gradient_png(path, 300, 450, c1, c2)


def ffmpeg(*args):
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", *args], check=True)


def build_media():
    os.makedirs(MEDIA, exist_ok=True)
    playlist = os.path.join(MEDIA, "live.m3u8")
    if not os.path.exists(playlist):
        ffmpeg(
            "-f", "lavfi", "-i", "testsrc2=size=960x540:rate=25",
            "-f", "lavfi", "-i", "sine=frequency=420:sample_rate=48000",
            "-t", "24",
            "-c:v", "libx264", "-preset", "veryfast", "-pix_fmt", "yuv420p",
            "-c:a", "aac", "-b:a", "96k", "-ac", "2",
            "-f", "hls", "-hls_time", "4", "-hls_playlist_type", "vod",
            "-hls_segment_filename", os.path.join(MEDIA, "live%d.ts"),
            playlist,
        )
    movie = os.path.join(MEDIA, "movie.mp4")
    if not os.path.exists(movie):
        ffmpeg(
            "-f", "lavfi", "-i", "testsrc2=size=960x540:rate=25",
            "-f", "lavfi", "-i", "sine=frequency=300:sample_rate=48000",
            "-t", "90",
            "-c:v", "libx264", "-preset", "veryfast", "-pix_fmt", "yuv420p",
            "-c:a", "aac", "-b:a", "96k", "-ac", "2",
            "-movflags", "+faststart", movie,
        )


def account_payload():
    return {
        "user_info": {
            "username": USERNAME,
            "password": PASSWORD,
            "message": "Welcome to the mock panel",
            "auth": 1,
            "status": "Active",
            "exp_date": "1893456000",
            "is_trial": "0",
            "active_cons": "1",
            "created_at": "1700000000",
            "max_connections": "2",
            "allowed_output_formats": ["m3u8", "ts"],
        },
        "server_info": {
            "url": HOST,
            "port": str(PORT),
            "https_port": "",
            "server_protocol": "http",
            "rtmp_port": "",
            "timezone": "Europe/London",
            "timestamp_now": 1763000000,
            "time_now": "2026-11-16 03:00:00",
        },
    }


def live_streams():
    rows = []
    for index, name in enumerate(LIVE_NAMES):
        stream_id = 101 + index
        category = LIVE_CATEGORIES[index % len(LIVE_CATEGORIES)][0]
        rows.append({
            "num": index + 1,
            "name": name,
            "stream_type": "live",
            "stream_id": stream_id,
            "stream_icon": f"http://{HOST}:{PORT}/art/live{index + 1}.png",
            "epg_channel_id": f"{name.lower().replace(' ', '.')}.uk",
            "added": "1700000000",
            "category_id": category,
            "custom_sid": "",
            "tv_archive": 0,
            "direct_source": "",
            "tv_archive_duration": 0,
        })
    # A stream the panel didn't put in any folder.
    rows.append({
        "num": len(rows) + 1,
        "name": "Local Access",
        "stream_type": "live",
        "stream_id": 199,
        "stream_icon": f"http://{HOST}:{PORT}/art/live1.png",
        "epg_channel_id": "",
        "added": "1700000000",
        "category_id": None,
        "custom_sid": "",
        "tv_archive": 0,
        "direct_source": "",
        "tv_archive_duration": 0,
    })
    return rows


def vod_streams():
    rows = []
    for index, (name, category, rating) in enumerate(MOVIES):
        rows.append({
            "num": index + 1,
            "name": name,
            "stream_type": "movie",
            "stream_id": 201 + index,
            "stream_icon": f"http://{HOST}:{PORT}/art/movie{index + 1}.png",
            "rating": rating,
            "rating_5based": round(float(rating) / 2, 1),
            "added": "1700000000",
            "category_id": category,
            "container_extension": "mp4",
            "custom_sid": "",
            "direct_source": "",
        })
    return rows


def series_list():
    rows = []
    for index, (name, category, genre, seasons) in enumerate(SERIES):
        rows.append({
            "num": index + 1,
            "name": name,
            "series_id": 301 + index,
            "cover": f"http://{HOST}:{PORT}/art/series{index + 1}.png",
            "plot": f"{name} follows a group of people whose lives intersect in "
                    "unexpected ways. A slow-burn story about loyalty, secrets and "
                    "the cost of keeping them.",
            "cast": "A. Actor, B. Actor, C. Actor",
            "director": "D. Director",
            "genre": genre.split(" · ")[0],
            "releaseDate": genre.split(" · ")[1],
            "last_modified": "1700000000",
            "rating": "8.2",
            "rating_5based": 4.1,
            "backdrop_path": [f"http://{HOST}:{PORT}/art/series{index + 1}.png"],
            "youtube_trailer": "",
            "episode_run_time": "48",
            "category_id": category,
        })
    return rows


def series_info(series_id):
    entry = next(
        ((index, series) for index, series in enumerate(SERIES) if str(301 + index) == str(series_id)),
        None,
    )
    if entry is None:
        return {}
    index, (name, category, genre, seasons) = entry
    episodes = {}
    for season in range(1, seasons + 1):
        rows = []
        for number in range(1, 7):
            rows.append({
                "id": f"{series_id}{season}{number:02d}",
                "episode_num": number,
                "title": f"{name} — S{season}E{number:02d}",
                "container_extension": "mp4",
                "info": {
                    "duration": "00:48:00",
                    "plot": f"Season {season}, episode {number} of {name}.",
                    "movie_image": f"http://{HOST}:{PORT}/art/series{index + 1}.png",
                },
                "season": season,
            })
        episodes[str(season)] = rows
    return {
        "seasons": [{"season_number": s, "name": f"Season {s}"} for s in range(1, seasons + 1)],
        "info": {
            "name": name,
            "cover": f"http://{HOST}:{PORT}/art/series{index + 1}.png",
            "plot": f"{name} follows a group of people whose lives intersect in unexpected ways.",
            "cast": "A. Actor, B. Actor, C. Actor",
            "director": "D. Director",
            "genre": genre.split(" · ")[0],
            "releaseDate": genre.split(" · ")[1],
            "last_modified": "1700000000",
            "rating": "8.2",
            "rating_5based": 4.1,
            "backdrop_path": [f"http://{HOST}:{PORT}/art/series{index + 1}.png"],
            "episode_run_time": "48",
        },
        "episodes": episodes,
    }


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        print("  %s" % (fmt % args))

    # -- helpers ---------------------------------------------------------
    def send_json(self, payload, status=200):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(body)

    def send_file(self, path, content_type):
        with open(path, "rb") as fh:
            body = fh.read()
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(body)

    def send_media(self, path, content_type):
        """Serve a file with byte-range support (AVPlayer requires it for MP4)."""
        with open(path, "rb") as fh:
            data = fh.read()
        total = len(data)
        header = self.headers.get("Range", "")
        if header.startswith("bytes="):
            start_raw, _, end_raw = header[6:].partition("-")
            try:
                start = int(start_raw) if start_raw else 0
                end = int(end_raw) if end_raw else total - 1
            except ValueError:
                start, end = 0, total - 1
            start = max(0, min(start, total - 1))
            end = max(start, min(end, total - 1))
            chunk = data[start:end + 1]
            self.send_response(206)
            self.send_header("Content-Range", f"bytes {start}-{end}/{total}")
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(chunk)))
            self.end_headers()
            self.wfile.write(chunk)
        else:
            self.send_response(200)
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(total))
            self.end_headers()
            self.wfile.write(data)

    def send_hls(self):
        """Playlist with segment URIs rewritten to /media/ so it streams in place."""
        with open(os.path.join(MEDIA, "live.m3u8"), "r") as fh:
            lines = fh.read().splitlines()
        rewritten = []
        for line in lines:
            if line.startswith("#") or not line.strip():
                rewritten.append(line)
            else:
                rewritten.append("/media/" + line)
        body = ("\n".join(rewritten) + "\n").encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/vnd.apple.mpegurl")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    # -- routing ---------------------------------------------------------
    def do_GET(self):
        parsed = urlparse(self.path)
        path = parsed.path
        query = {key: values[0] for key, values in parse_qs(parsed.query).items()}

        if path == "/player_api.php":
            return self.player_api(query)
        if path.startswith("/art/"):
            name = os.path.basename(path)
            target = os.path.join(ART, name)
            if os.path.exists(target):
                return self.send_file(target, "image/png")
            return self.send_json({"error": "not found"}, 404)
        if path.startswith("/media/"):
            name = os.path.basename(path)
            target = os.path.join(MEDIA, name)
            if not os.path.exists(target):
                return self.send_json({"error": "not found"}, 404)
            content_type = "application/vnd.apple.mpegurl" if name.endswith(".m3u8") else \
                "video/mp2t" if name.endswith(".ts") else "video/mp4"
            return self.send_media(target, content_type)
        if path.startswith("/live/"):
            return self.send_hls()
        if path.startswith("/movie/"):
            return self.send_media(os.path.join(MEDIA, "movie.mp4"), "video/mp4")
        if path.startswith("/series/"):
            return self.send_media(os.path.join(MEDIA, "movie.mp4"), "video/mp4")
        return self.send_json({"error": "not found"}, 404)

    def player_api(self, query):
        username = query.get("username")
        password = query.get("password")
        if username != USERNAME or password != PASSWORD:
            return self.send_json({
                "user_info": {
                    "username": username or "",
                    "auth": 0,
                    "status": "Invalid username or password",
                    "exp_date": None,
                    "is_trial": "1",
                    "active_cons": "0",
                    "max_connections": "1",
                }
            })

        action = query.get("action")
        if action is None:
            return self.send_json(account_payload())
        if action == "get_live_categories":
            return self.send_json([{"category_id": cid, "category_name": name,
                                    "parent_id": 0} for cid, name in LIVE_CATEGORIES])
        if action == "get_live_streams":
            return self.send_json(live_streams())
        if action == "get_vod_categories":
            return self.send_json([{"category_id": cid, "category_name": name,
                                    "parent_id": 0} for cid, name in MOVIE_CATEGORIES])
        if action == "get_vod_streams":
            return self.send_json(vod_streams())
        if action == "get_series_categories":
            return self.send_json([{"category_id": cid, "category_name": name,
                                    "parent_id": 0} for cid, name in SERIES_CATEGORIES])
        if action == "get_series":
            return self.send_json(series_list())
        if action == "get_series_info":
            return self.send_json(series_info(query.get("series_id", "")))
        if action == "get_vod_info":
            return self.send_json({})
        return self.send_json([])


class Server(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def handle_error(self, request, client_address):
        # Players cancel range requests constantly; that isn't a server fault.
        import sys
        exc = sys.exc_info()[1]
        if isinstance(exc, (ConnectionResetError, BrokenPipeError, ConnectionAbortedError)):
            return
        super().handle_error(request, client_address)


def main():
    build_art()
    build_media()
    server = Server((HOST, PORT), Handler)
    print(f"Mock Xtream panel on http://{HOST}:{PORT}  (login {USERNAME} / {PASSWORD})")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nstopped")


if __name__ == "__main__":
    main()
