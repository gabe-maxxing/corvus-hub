#!/usr/bin/env python3
"""Import local conversation exports into Corvus Hub without uploading their contents."""
import argparse
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import time
import zipfile


def stamp(value, default):
    if isinstance(value, (int, float)):
        return value / 1000 if value > 10**11 else value
    try:
        return dt.datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
    except (ValueError, AttributeError):
        return default


def text(value):
    if isinstance(value, str):
        return value
    if isinstance(value, list):
        return "\n".join(filter(None, (text(item) for item in value)))
    if isinstance(value, dict):
        return text(value.get("text", value.get("parts", "")))
    return ""


def feed(path):
    with path.open(encoding="utf-8", errors="replace") as source:
        for line in source:
            try:
                row = json.loads(line)
            except ValueError:
                continue
            if isinstance(row, dict):
                yield row


class Importer:
    def __init__(self, path):
        path.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
        self.db = sqlite3.connect(path, timeout=15)
        os.chmod(path, 0o600)
        schema = Path(__file__).resolve().parents[1] / "Sources/CorvusHub/Resources/schema.sql"
        self.db.executescript(schema.read_text())
        self.count = 0

    def node(self, identity, kind, agent, raw, created, project="", token_in=0, token_out=0):
        self.db.execute("""INSERT OR IGNORE INTO nodes
            (id,type,agent,raw_text,created_at,status,project,tokens_in,tokens_out)
            VALUES(?,?,?,?,?,'imported',?,?,?)""",
            (identity, kind, agent, raw, created, project, max(0, token_in), max(0, token_out)))
        self.count += int(self.db.execute("SELECT changes()").fetchone()[0])
        return identity

    def link(self, source, target, kind="parent_of"):
        self.db.execute("INSERT OR IGNORE INTO edges VALUES(?,?,?)", (source, target, kind))

    def chat(self, provider, identity, title, created, project=""):
        agent = self.node("agent:" + provider, "agent", provider, provider, created)
        node = self.node(provider + ":chat:" + str(identity), "chat", provider, title, created, project)
        self.link(agent, node)
        return node

    def message(self, chat, identity, provider, role, content, created, project="", usage=None):
        if not content:
            return
        usage = usage or {}
        agent = provider if role == "assistant" else ("you" if role in {"user", "human"} else role or provider)
        input_tokens = sum(int(usage.get(key) or 0) for key in ("input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"))
        output_tokens = int(usage.get("output_tokens") or 0)
        node = self.node(chat + ":" + str(identity), "message", agent, content, created, project, input_tokens, output_tokens)
        self.link(chat, node)
        return node

    def local(self, provider, root):
        for path in sorted(root.rglob("*.jsonl")):
            if not path.is_file() or path.is_symlink():
                continue
            modified = path.stat().st_mtime
            rows = iter(feed(path))
            first = next(rows, {})
            if provider == "codex" and first.get("type") == "session_meta":
                meta = first.get("payload") or {}
                identity = meta.get("id") or path.stem
                project = Path(meta.get("cwd") or "").name
            else:
                identity = first.get("sessionId") or path.stem
                project = Path(first.get("cwd") or path.parent.name).name
            chat = self.chat(provider, identity, path.stem, stamp(first.get("timestamp"), modified), project)
            from itertools import chain
            previous = None
            for index, row in enumerate(chain((first,), rows)):
                at = stamp(row.get("timestamp"), modified)
                if provider == "claude":
                    event = row.get("message") or {}
                    role = event.get("role") or row.get("type")
                    if role not in {"assistant", "user"}:
                        continue
                    item = self.message(chat, row.get("uuid") or index, provider, role, text(event.get("content")),
                                        at, project, event.get("usage"))
                else:
                    event = row.get("payload") or {}
                    if row.get("type") == "event_msg" and event.get("type") == "token_count":
                        stats = (event.get("info") or {}).get("last_token_usage")
                        if stats and previous:
                            self.db.execute("UPDATE nodes SET tokens_in=?, tokens_out=? WHERE id=?",
                                            (int(stats.get("input_tokens") or 0), int(stats.get("output_tokens") or 0), previous))
                    if row.get("type") != "response_item" or event.get("type") != "message":
                        continue
                    role = event.get("role")
                    if role not in {"assistant", "user"}:
                        continue
                    item = self.message(chat, index, provider, role, text(event.get("content")), at, project)
                if item and previous and role == "assistant":
                    self.link(previous, item, "replied_to")
                if item:
                    previous = item
            self.db.commit()

    def archive(self, provider, path):
        with zipfile.ZipFile(path) as archive:
            members = [item for item in archive.infolist()
                       if Path(item.filename).name.startswith("conversations") and item.filename.endswith(".json")]
            if not members:
                raise ValueError("No conversations JSON found in the ZIP")
            for item in members:
                if item.file_size > 200 * 1024 * 1024:
                    raise ValueError("Conversation JSON exceeds 200 MiB")
                conversations = json.loads(archive.read(item))
                for chat in conversations:
                    key = chat.get("uuid") or chat.get("id") or chat.get("conversation_id")
                    if not key:
                        continue
                    when = stamp(chat.get("created_at", chat.get("create_time")), path.stat().st_mtime)
                    title = chat.get("title") or chat.get("name") or "Imported conversation"
                    parent = self.chat(provider, key, title, when)
                    if provider == "claude-web":
                        rows = ((msg.get("uuid"), msg.get("sender"), text(msg.get("text") or msg.get("content")), msg.get("created_at"), None)
                                for msg in chat.get("chat_messages", []))
                    else:
                        rows = ((mid, (msg.get("author") or {}).get("role"), text(msg.get("content")), msg.get("create_time"), branch.get("parent"))
                                for mid, branch in chat.get("mapping", {}).items()
                                if (msg := branch.get("message")))
                    rendered = {}
                    edges = []
                    for index, (mid, role, content, created, replied_to) in enumerate(rows):
                        node = self.message(parent, mid or index, provider, role, content, stamp(created, when))
                        if node and mid:
                            rendered[mid] = node
                            if replied_to:
                                edges.append((replied_to,node))
                    for source,target in edges:
                        if source in rendered:
                            self.link(rendered[source],target,"replied_to")
                self.db.commit()

    def github(self, repo, author):
        for command, kind in (("issue", "task"), ("pr", "task")):
            args = ["gh", command, "list", "--repo", repo, "--state", "all", "--author", author,
                    "--limit", "100", "--json", "number,title,body,url,state,createdAt"]
            items = json.loads(subprocess.check_output(args, timeout=45))
            for item in items:
                created = stamp(item["createdAt"], time.time())
                parent = self.node("github:repo:"+repo, "file", author, repo, created, repo)
                node = self.node(f"github:{repo}:{command}:{item['number']}", kind, author,
                                 f"{item['title']}\n{item['url']}\n\n{item['body']}", created, repo)
                self.db.execute("UPDATE nodes SET status=? WHERE id=?", (item["state"].lower(),node))
                self.link(parent, node)
            self.db.commit()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", type=Path, default=Path(os.environ.get("CORVUS_HUB_HOME", str(Path.home()/".corvus")))/"brain.db")
    sub = parser.add_subparsers(dest="source", required=True)
    for name in ("claude", "codex", "claude-web", "chatgpt"):
        item = sub.add_parser(name)
        item.add_argument("path", type=Path, nargs="?" if name in {"claude","codex"} else None)
    gh = sub.add_parser("github")
    gh.add_argument("repo")
    gh.add_argument("--author", required=True)
    args = parser.parse_args()
    importer = Importer(args.db.expanduser())
    if args.source in {"claude","codex"}:
        default = Path.home() / (".claude/projects" if args.source == "claude" else ".codex/sessions")
        importer.local(args.source, (args.path or default).expanduser())
    elif args.source == "github":
        importer.github(args.repo,args.author)
    else:
        importer.archive(args.source,args.path.expanduser())
    print(f"Imported {importer.count} new nodes")


if __name__ == "__main__":
    main()
