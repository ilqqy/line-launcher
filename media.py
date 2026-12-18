"""Download a media link from the launcher. Communicate with the QML bar via JSON lines."""
import contextlib
import fcntl
import hashlib
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
from urllib.parse import urlsplit


class UnsupportedMedia(Exception):
    pass


def send(**event):
    print(json.dumps(event), flush=True)


def digest(value):
    return hashlib.sha256(value.encode()).hexdigest()


def read_cached(index, destination):
    try:
        record = json.loads(index.read_text())
        path = destination / record["name"]
        stat = path.stat()
        if (path.parent == destination and not path.is_symlink() and path.is_file()
                and [stat.st_size, stat.st_mtime_ns] == record["stamp"]):
            return path
    except (OSError, ValueError, KeyError, TypeError):
        pass
    return None


def remember(index, path):
    stat = path.stat()
    index.write_text(json.dumps({"name": path.name, "stamp": [stat.st_size, stat.st_mtime_ns]}))


def ready(path, cache):
    thumb = cache / (digest(str(path) + str(path.stat().st_mtime_ns)) + ".jpg")
    if not thumb.is_file():
        with contextlib.suppress(OSError, subprocess.TimeoutExpired):
            subprocess.run(["ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-i", str(path),
                            "-frames:v", "1", "-vf", "scale=144:-2", str(thumb)],
                           stderr=subprocess.DEVNULL, timeout=8)
    send(file=path.as_uri(), title=path.name, thumb=thumb.as_uri() if thumb.is_file() else "")


def fetch(url, temp):
    args = ["yt-dlp", "--ignore-config", "--no-playlist", "--no-simulate",
            "--newline", "--no-color", "--progress", "--no-warnings", "--no-live-from-start",
            "--progress-template", "download:percent=%(progress._percent_str)s",
            "--print", "before_dl:title=%(title)j", "--print", "after_move:file=%(filepath)j",
            "--trim-filenames", "160", "-o", "%(title)s [%(id)s].%(ext)s", "--", url]
    output = None
    unsupported = False
    with subprocess.Popen(args, cwd=temp, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, errors="replace", start_new_session=True) as child:
        try:
            for line in child.stdout:
                if line.startswith("ERROR:") and "Unsupported URL" in line:
                    unsupported = True
                key, _, value = line.strip().partition("=")
                if key == "title":
                    send(title=json.loads(value))
                elif key == "percent" and value.endswith("%"):
                    with contextlib.suppress(ValueError):
                        send(progress=float(value[:-1]))
                elif key == "file":
                    output = Path(json.loads(value)).resolve()
            if unsupported:
                raise UnsupportedMedia
            if child.wait() or not output or output.parent != temp or not output.is_file():
                raise ValueError("No media")
        finally:
            if child.poll() is None:
                with contextlib.suppress(ProcessLookupError):
                    os.killpg(child.pid, signal.SIGTERM)
    return output


def download(url, directory):
    link = urlsplit(url)
    if link.scheme not in ("http", "https") or not link.hostname or link.username:
        raise ValueError("Invalid link")
    destination = Path(directory).expanduser().resolve()
    destination.mkdir(parents=True, exist_ok=True)
    base = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
    cache = base / "line-launcher" / "media" / digest(str(destination))
    cache.mkdir(parents=True, exist_ok=True, mode=0o700)
    by_url = cache / ("url-" + digest(url))
    with (cache / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        known = read_cached(by_url, destination)
        if known:
            ready(known, cache)
            return
        with tempfile.TemporaryDirectory(dir=destination, prefix=".line-") as work:
            media = fetch(url, Path(work))
            if media.suffix.lower() not in {".mp4", ".mkv", ".webm", ".mov", ".avi", ".m4v",
                                           ".mp3", ".ogg", ".opus", ".m4a", ".wav", ".flac"}:
                raise UnsupportedMedia
            with media.open("rb") as stream:
                by_content = cache / ("data-" + hashlib.file_digest(stream, "sha256").hexdigest())
            result = read_cached(by_content, destination)
            if not result:
                result = destination / media.name
                suffix = 1
                while True:
                    try:
                        os.link(media, result)
                        break
                    except FileExistsError:
                        suffix += 1
                        result = destination / f"{media.stem} ({suffix}){media.suffix}"
                remember(by_content, result)
            remember(by_url, result)
            ready(result, cache)


def cancel(*_):
    raise SystemExit(1)


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, cancel)
    try:
        download(*sys.argv[1:])
    except UnsupportedMedia:
        sys.exit(3)
    except (ValueError, OSError, subprocess.SubprocessError):
        send(error=True)
        sys.exit(1)
