#!/usr/bin/env python3
# /// script
# dependencies = [
#   "pyexiftool",
# ]
# ///

# Download ffmpeg as a static binary from https://johnvansickle.com/ffmpeg/ (since my distro's version is old)
# needs lftp for ftp sync
# Change paths as needed below
# Run as a cronjob every 5min or so, */5 * * * * /$HOME/.local/bin/uv run /$HOME/dev/pictureframe/nextcloud-to-frameo.py
# or for testing `uv run nextcloud-to-frameo.py -v` (or -vv for more ffmpeg debug output)

VERBOSITY = 0

import argparse
import hashlib
import json
import re
import subprocess
from datetime import datetime
from pathlib import Path
import exiftool

NC = Path(r'/var/lib/nextcloud-data/ingolf/files/Picture frame')
DEST = Path('/var/lib/pictureframe')
SCRIPT_DIR = Path(__file__).parent
STATE_FILE = SCRIPT_DIR / '.sync_state.json'
FFMPEG = SCRIPT_DIR / 'ffmpeg'
IMAGE_EXTS = {'.jpg', '.jpeg', '.png', '.bmp', '.gif', '.webp', '.svg', '.heic', '.heif'}
VIDEO_EXTS = {'.mpg', '.mpeg', '.avi', '.mp4', '.3gp', '.mkv', '.ts', '.flv', '.f4v', '.webm', '.wmv', '.m2v', '.m4v', '.mov'}
MEDIA_EXTS = IMAGE_EXTS | VIDEO_EXTS
FTP_HOSTS = ['192.168.32.81', '192.168.32.82', '192.168.32.83']
FTP_USER = 'admin'
FTP_PASS = 'admin' # The default password, which is not what I used. Change as needed.

def log(msg):
    if VERBOSITY >= 1: print(f"[DEBUG] {msg}")

def sha256(filepath):
    h = hashlib.sha256()
    with open(filepath, 'rb') as f:
        for chunk in iter(lambda: f.read(65536), b''):
            h.update(chunk)
    return h.hexdigest()

def dedupe_files(files):
    seen, unique = {}, []
    for f in files:
        h = sha256(f)
        if h not in seen:
            seen[h] = f
            unique.append(f)
        else:
            log(f"Duplicate: {f.name} == {seen[h].name}")
    return unique

def parse_filename_date(filename):
    patterns = [
        (r'PXL_(\d{4})(\d{2})(\d{2})_(\d{2})(\d{2})(\d{2})', '%Y%m%d%H%M%S'),  # PXL_20251124_105318678
        (r'IMG_(\d{4})(\d{2})(\d{2})_(\d{2})(\d{2})(\d{2})', '%Y%m%d%H%M%S'),  # IMG_20251124_105318
        (r'(\d{4})-(\d{2})-(\d{2})[_\s](\d{2})[-.](\d{2})[-.](\d{2})', '%Y%m%d%H%M%S'),  # 2025-11-24_10-53-18
        (r'(\d{4})(\d{2})(\d{2})_(\d{2})(\d{2})(\d{2})', '%Y%m%d%H%M%S'),  # 20251124_105318
    ]
    for pattern, _ in patterns:
        if m := re.search(pattern, filename):
            try:
                return datetime(int(m[1]), int(m[2]), int(m[3]), int(m[4]), int(m[5]), int(m[6]))
            except ValueError:
                continue
    return None

def get_capture_time(metadata, filepath):
    for tag in ('EXIF:DateTimeOriginal', 'QuickTime:CreationDate', 'QuickTime:CreateDate',
                'EXIF:CreateDate', 'H264:DateTimeOriginal', 'Keys:CreationDate'):
        if val := metadata.get(tag):
            for fmt in ('%Y:%m:%d %H:%M:%S', '%Y:%m:%d %H:%M:%S%z', '%Y-%m-%dT%H:%M:%S%z',
                        '%Y-%m-%dT%H:%M:%S', '%Y:%m:%d %H:%M:%S.%f'):
                try:
                    dt = datetime.strptime(val.replace('Z', '+0000'), fmt)
                    log(f"{filepath.name}: using {tag}={val}")
                    return dt.replace(tzinfo=None)
                except ValueError:
                    continue
    if dt := parse_filename_date(filepath.name):
        log(f"{filepath.name}: parsed date from filename")
        return dt
    log(f"{filepath.name}: falling back to mtime")
    return datetime.fromtimestamp(filepath.stat().st_mtime)

def build_mapping(files, et):
    metadata_list = et.get_metadata([str(f) for f in files])
    mapping, seen = {}, {}
    for filepath, metadata in zip(files, metadata_list):
        dt = get_capture_time(metadata, filepath)
        ext = '.mkv' if filepath.suffix.lower() in VIDEO_EXTS else '.jpg'
        base = dt.strftime('%Y-%m-%dT%H-%M-%S')
        newname = f"{base}{ext}"
        if newname in seen:
            seen[newname] += 1
            newname = f"{base}_{seen[newname]}{ext}"
        else:
            seen[newname] = 0
        mapping[filepath] = newname
    return mapping

def process_media(src, dst, is_video):
    dst.parent.mkdir(parents=True, exist_ok=True)
    loglevel = 'debug' if VERBOSITY >= 2 else 'fatal'
    if is_video:
        cmd = [str(FFMPEG), '-y', '-loglevel', loglevel, '-i', str(src), '-vf', 'scale=1920:1200:force_original_aspect_ratio=decrease',
               '-c:v', 'libx264', '-crf', '18', '-preset', 'slow', '-c:a', 'aac', '-b:a', '192k', str(dst)]
    else:
        cmd = [str(FFMPEG), '-y', '-loglevel', loglevel, '-i', str(src), '-vf', 'scale=1920:1200:force_original_aspect_ratio=decrease',
               '-q:v', '2', '-update', '1', str(dst)]
    log(f"Running: {' '.join(cmd)}")
    subprocess.run(cmd, capture_output=True, check=True)

def load_state():
    if STATE_FILE.exists():
        return json.loads(STATE_FILE.read_text())
    return {'last_changed': 1, 'last_sync': {}}

def save_state(state):
    STATE_FILE.write_text(json.dumps(state))

def sync_to_devices(changed):
    state = load_state()
    now = datetime.now().timestamp()
    if changed:
        state['last_changed'] = now
        save_state(state)
    for host in FTP_HOSTS:
        last_sync = state['last_sync'].get(host, 0)
        if last_sync >= state['last_changed']:
            log(f"Skipping {host}: already in sync")
            continue
        verbose = '--verbose ' if VERBOSITY >= 1 else ''
        cmd = f"set net:max-retries 1; set net:reconnect-interval-base 0; mirror --reverse --delete --no-umask {verbose}{DEST} /nextcloud; quit"
        log(f"Syncing to {host}")
        result = subprocess.run(['lftp', '-e', cmd, '-u', f'{FTP_USER},{FTP_PASS}', f'ftp://{host}'],
                                capture_output=True, text=True)
        if result.returncode == 0:
            state['last_sync'][host] = now
            save_state(state)
            log(f"Sync to {host} completed")
        else:
            log(f"FTP to {host} failed (device likely offline): {result.stderr.strip()}")

def main():
    global VERBOSITY
    parser = argparse.ArgumentParser(description='Sync and resize media for picture frame')
    parser.add_argument('-v', '--verbose', action='count', default=0, help='Increase verbosity (-v for log, -vv for ffmpeg debug)')
    args = parser.parse_args()
    VERBOSITY = args.verbose

    DEST.mkdir(parents=True, exist_ok=True)
    files = [f for f in NC.rglob('*') if f.is_file() and f.suffix.lower() in MEDIA_EXTS]
    log(f"Found {len(files)} media files in source")
    files = dedupe_files(files)
    log(f"After dedup: {len(files)} unique files")

    with exiftool.ExifToolHelper() as et:
        mapping = build_mapping(files, et)

    expected = set(mapping.values())
    existing = {f.name for f in DEST.iterdir() if f.is_file()}

    to_delete = existing - expected
    for name in to_delete:
        log(f"Deleting: {name}")
        (DEST / name).unlink()

    to_create = {src: name for src, name in mapping.items() if name not in existing}
    log(f"To process: {len(to_create)} new files, deleted {len(to_delete)} old files")

    for src, name in to_create.items():
        log(f"Processing: {src.name} -> {name}")
        process_media(src, DEST / name, src.suffix.lower() in VIDEO_EXTS)

    sync_to_devices(changed=bool(to_delete or to_create))
    log("Done!")

if __name__ == '__main__':
    main()