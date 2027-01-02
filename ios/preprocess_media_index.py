#!/usr/bin/env python3
"""
Preprocess foxmemory.db + resource-report.jsonl into foxmemory_indexed.db
without modifying the original archive files.
Adds:
  - media_index(message_id, kind, rel_path, role, status, name)
  - session_meta(username, chat_name_id, table_name, msg_count, last_local_type, last_preview, last_ts)
"""
import hashlib
import json
import os
import shutil
import sqlite3
import sys

def main():
    archive_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    src_db = os.path.join(archive_dir, "foxmemory.db")
    rr_path = os.path.join(archive_dir, "resource-report.jsonl")
    dst_db = os.path.join(archive_dir, "foxmemory_indexed.db")

    if not os.path.exists(src_db):
        raise FileNotFoundError(f"Missing {src_db}")
    if not os.path.exists(rr_path):
        raise FileNotFoundError(f"Missing {rr_path}")

    print(f"Copying {src_db} -> {dst_db}")
    shutil.copy2(src_db, dst_db)

    con = sqlite3.connect(dst_db)
    cur = con.cursor()
    cur.execute("PRAGMA journal_mode=OFF")
    cur.execute("PRAGMA synchronous=OFF")

    cur.execute("DROP TABLE IF EXISTS media_index")
    cur.execute("""
        CREATE TABLE media_index (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            message_id TEXT NOT NULL,
            kind TEXT,
            rel_path TEXT,
            role TEXT,
            status TEXT,
            name TEXT
        )
    """)

    inserted = 0
    batch = []
    with open(rr_path, "r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            obj = json.loads(line)
            mid = str(obj.get("message_id", "")).strip()
            if not mid:
                continue
            top_kind = str(obj.get("kind", ""))
            top_status = str(obj.get("status", ""))
            resources = obj.get("resources") or []
            if not resources:
                continue
            for r in resources:
                rel_path = str(r.get("path", "")).strip()
                if not rel_path:
                    continue
                r_status = str(r.get("status", top_status))
                if r_status != "available":
                    continue
                r_kind = str(r.get("kind", top_kind))
                r_role = str(r.get("role", ""))
                r_name = str(r.get("name", ""))
                batch.append((mid, r_kind, rel_path, r_role, r_status, r_name))
                if len(batch) >= 2000:
                    cur.executemany(
                        "INSERT INTO media_index (message_id, kind, rel_path, role, status, name) VALUES (?, ?, ?, ?, ?, ?)",
                        batch,
                    )
                    inserted += len(batch)
                    batch.clear()
    if batch:
        cur.executemany(
            "INSERT INTO media_index (message_id, kind, rel_path, role, status, name) VALUES (?, ?, ?, ?, ?, ?)",
            batch,
        )
        inserted += len(batch)

    cur.execute("CREATE INDEX idx_media_message_id ON media_index(message_id)")
    print(f"Inserted {inserted} available media rows into media_index.")

    cur.execute("DROP TABLE IF EXISTS session_meta")
    cur.execute("""
        CREATE TABLE session_meta (
            username TEXT PRIMARY KEY,
            chat_name_id INTEGER,
            table_name TEXT,
            msg_count INTEGER,
            last_local_type INTEGER,
            last_preview TEXT,
            last_ts INTEGER
        )
    """)

    name_to_id = dict(cur.execute("SELECT user_name, rowid FROM Name2Id").fetchall())
    tables = {r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table' AND name LIKE 'Msg_%'").fetchall()}
    sessions = cur.execute("SELECT username, session_title, last_timestamp FROM SessionTable").fetchall()

    meta_rows = []
    for username, title, last_ts in sessions:
        tname = "Msg_" + hashlib.md5(username.encode("utf-8")).hexdigest()
        cid = name_to_id.get(username)
        if tname not in tables:
            continue
        cnt = cur.execute(f'SELECT COUNT(*) FROM "{tname}"').fetchone()[0]
        last_row = cur.execute(
            f'SELECT local_type, message_content, create_time FROM "{tname}" ORDER BY create_time DESC, sort_seq DESC, local_id DESC LIMIT 1'
        ).fetchone()
        if last_row:
            ltype, content, lts = last_row
            if ltype == 3:
                preview = "[图片]"
            elif ltype == 34:
                preview = "[语音]"
            elif ltype == 43:
                preview = "[视频]"
            elif ltype == 10000:
                preview = "[系统消息]"
            else:
                text = (content or "").replace("\n", " ").strip()
                preview = text[:80] if text else "[消息]"
            ts = int(lts or last_ts or 0)
        else:
            ltype, preview, ts = 0, "", int(last_ts or 0)
        meta_rows.append((username, cid, tname, cnt, ltype, preview, ts))

    cur.executemany(
        "INSERT OR REPLACE INTO session_meta (username, chat_name_id, table_name, msg_count, last_local_type, last_preview, last_ts) VALUES (?, ?, ?, ?, ?, ?, ?)",
        meta_rows,
    )
    con.commit()
    con.execute("PRAGMA journal_mode=DELETE")
    con.execute("VACUUM")
    con.close()

    size_mb = os.path.getsize(dst_db) / 1024 / 1024
    print(f"Done! Created {dst_db} ({size_mb:.2f} MB) with {len(meta_rows)} session_meta rows.")

if __name__ == "__main__":
    main()
