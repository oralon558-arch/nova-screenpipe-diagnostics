"""Read only Screenpipe frame IDs and timestamps from existing SQLite segments.

No image blobs, OCR text, filenames within frames, or private content is retrieved.
Does not change Screenpipe, config, or local recording.
"""
from __future__ import annotations

from contextlib import closing
import datetime as dt
import json
import argparse
from pathlib import Path
import sqlite3
import time

def run(root: Path | None = None) -> dict:
    root = root if root is not None else Path.home() / ".screenpipe" / "storage"
    out = {
        "Status": "CHECKING",
        "Source": "PYTHON_SQLITE_READONLY",
        "ReadOnly": True,
        "MetadataOnly": True,
        "DatabaseCount": 0,
        "Scanned": 0,
        "Errors": 0,
        "LastPersistedFrameUtc": None,
        "LastPersistedFrameId": None,
        "QueryMs": None,
        "LastPersistedFrameAgeSeconds": None,
        "PersistedWithin10Minutes": False,
        "PrivacyNote": "Frame IDs and timestamps only; recording scope unchanged",
    }
    if not root.is_dir():
        out["Status"] = "NO_STORAGE"
        return out
    dbs = sorted(
        [p / "index.sqlite" for p in root.iterdir() if p.is_dir() and (p / "index.sqlite").is_file()],
        key=lambda p: p.stat().st_mtime,
        reverse=True,
    )
    out["DatabaseCount"] = len(dbs)
    if not dbs:
        out["Status"] = "NO_DATABASE"
        return out
    best: dt.datetime | None = None
    best_id: int | None = None
    started = time.monotonic()
    deadline = started + 2.0
    for db in dbs[:32]:
        if time.monotonic() > deadline:
            out["TimeBudgetHit"] = True
            break
        out["Scanned"] += 1
        try:
            # Read-only SQLite connection; no writes or file-level mutations.
            uri = db.resolve().as_uri() + "?mode=ro"
            with closing(sqlite3.connect(uri, uri=True, timeout=0.35)) as con:
                con.execute("PRAGMA query_only=ON")
                row = con.execute("SELECT id,timestamp FROM frames ORDER BY id DESC LIMIT 1").fetchone()
            if not row or row[1] is None:
                continue
            raw = str(row[1]).strip().replace("Z", "+00:00")
            try:
                t = dt.datetime.fromisoformat(raw)
            except ValueError:
                t = dt.datetime.fromtimestamp(float(raw), tz=dt.timezone.utc)
            if t.tzinfo is None:
                # The legacy query accepted local timestamps; avoid pretending timezone certainty.
                out["NaiveTimestampSeen"] = True
                out["Errors"] += 1
                continue
            t = t.astimezone(dt.timezone.utc)
            if best is None or t > best:
                best = t
                best_id = int(row[0])
        except (sqlite3.Error, OSError, ValueError, OverflowError):
            out["Errors"] += 1
    out["QueryMs"] = round((time.monotonic() - started) * 1000, 1)
    if best is None:
        out["Status"] = "NO_VALID_FRAME_METADATA" if out["Errors"] == 0 else "UNAVAILABLE"
        return out
    age = round((dt.datetime.now(dt.timezone.utc) - best).total_seconds(), 1)
    out["LastPersistedFrameUtc"] = best.isoformat()
    out["LastPersistedFrameId"] = best_id
    out["LastPersistedFrameAgeSeconds"] = age
    out["PersistedWithin10Minutes"] = -30 <= age <= 600
    out["Status"] = "CHECKED_PARTIAL" if (out["Errors"] or out.get("TimeBudgetHit") or len(dbs) > 32) else "CHECKED"
    return out

if __name__ == "__main__":
    try:
        parser = argparse.ArgumentParser(description="Screenpipe frame metadata probe")
        parser.add_argument("--storage-root", type=Path)
        args = parser.parse_args()
        print(json.dumps(run(args.storage_root), ensure_ascii=True))
    except Exception as exc:
        print(json.dumps({"Status": "UNAVAILABLE", "ErrorType": type(exc).__name__, "ReadOnly": True}))
