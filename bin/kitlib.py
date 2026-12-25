"""Shared helpers for the Taurus Supervisor Kit tools.

Python 3 standard library only (written for 3.8+, tested on 3.10). Every kit
tool imports this module.

Layout (all paths relative to KIT_HOME):
    config/kit.json          settings and size budgets
    config/go-no-go.json     thresholds for `kit-scorecard --gate`
    state/DECISIONS.md       append-only decision log (newest wins per topic)
    state/HUMAN-INBOX.md     the one to-do list for the human
    state/MISTAKES.md        mistake log with a "seen" count
    state/projects/*.md      one card per project (<= 800 chars)
    state/jobs.jsonl         job queue, append-only event log
    state/events.jsonl       misc events (re-asks blocked, budget runs, ...)
    state/locks/             lock files written by kit-lock

KIT_HOME defaults to the folder above bin/. Set it to point the tools at
another team folder, e.g. KIT_HOME=/shared/myteam.
KIT_NOW (ISO 8601, UTC) overrides the clock. It is meant for tests and demos
only, so it is honoured only when KIT_TEST_MODE=1 is also set, and every
record written under it is marked (the scorecard counts them).
"""

from __future__ import annotations

import datetime as _dt
import json
import os
import re
import sys
import time

# ---------------------------------------------------------------- paths


def kit_home() -> str:
    env = os.environ.get("KIT_HOME")
    if env:
        return os.path.abspath(env)
    return os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))


def path(*parts: str) -> str:
    return os.path.join(kit_home(), *parts)


def state(*parts: str) -> str:
    return path("state", *parts)


# ---------------------------------------------------------------- time

TS_FMT = "%Y-%m-%dT%H:%M:%SZ"


def now() -> _dt.datetime:
    env = os.environ.get("KIT_NOW")
    if env:
        if os.environ.get("KIT_TEST_MODE") != "1":
            die("KIT_NOW is set but KIT_TEST_MODE is not 1. KIT_NOW is a test clock; unset it in real use.")
        return parse_ts(env)
    return _dt.datetime.now(_dt.timezone.utc).replace(microsecond=0)


def now_s() -> str:
    return fmt_ts(now())


def fmt_ts(d: _dt.datetime) -> str:
    return d.astimezone(_dt.timezone.utc).strftime(TS_FMT)


def parse_ts(s: str) -> _dt.datetime:
    s = s.strip()
    if s.endswith("Z"):
        s = s[:-1] + "+00:00"
    d = _dt.datetime.fromisoformat(s)
    if d.tzinfo is None:
        d = d.replace(tzinfo=_dt.timezone.utc)
    return d.astimezone(_dt.timezone.utc)


def hours_between(a: str, b: str) -> float:
    return (parse_ts(b) - parse_ts(a)).total_seconds() / 3600.0


# ---------------------------------------------------------------- config

# Words that suggest a question may be irreversible (keys, money, identity,
# deleting, switching off). kit-ask makes the asker say which it is.
# Single words match as word starts ("delet" matches delete, deleting,
# deletion); phrases match as whole words. "$" and currency codes count too.
RISK_WORDS = ["key", "password", "passwd", "secret", "token", "credential", "login", "payment", "pay",
              "money", "bank", "invoice", "refund", "buy", "purchase", "spend", "price", "usd", "eur",
              "gbp", "inr", "$", "identity", "passport", "delet", "erase", "wipe", "drop", "remov",
              "destroy", "purge", "rm", "revok", "rotat", "grant", "admin", "production", "prod",
              "switch off", "shut down", "turn off", "disabl", "terminat", "transfer", "wallet",
              "publish", "make public", "public", "contract", "sign", "legal"]

DEFAULT_CONFIG = {
    "budget": {
        "prompt_file": "state/SUPERVISOR-PROMPT.md",
        "prompt_max_chars": 4000,
        "autoload_files": ["/workspace/MEMORY.md"],
        "autoload_max_chars": 4000,
        "total_max_chars": 8000,
        "card_max_chars": 800,
        "brief_max_chars": 6000,
    },
    "jobs": {
        "claim_max_age_hours": 4,
        "proof_url_timeout_s": 10,
        "proof_cmd_timeout_s": 120,
        "allow_cmd_proofs": False,
        "file_proof_must_be_new": True,
    },
    "inbox": {
        "default_wait_hours": 24,
        "min_default_wait_hours": 4,
        "risk_words": RISK_WORDS,
    },
    "scorecard": {"human_finders": ["human", "founder", "owner"]},
    "eta": {"min_samples": 3},
    "secrets_scan": {"paths": ["state", "logs"], "allow_file": "config/secrets-allow.txt"},
    "wake_command": "",
}


def _merge(base: dict, over: dict) -> dict:
    out = dict(base)
    for k, v in over.items():
        if isinstance(v, dict) and isinstance(out.get(k), dict):
            out[k] = _merge(out[k], v)
        else:
            out[k] = v
    return out


def load_config() -> dict:
    p = path("config", "kit.json")
    if os.path.exists(p):
        with open(p, encoding="utf-8") as f:
            return _merge(DEFAULT_CONFIG, json.load(f))
    return json.loads(json.dumps(DEFAULT_CONFIG))


# ---------------------------------------------------------------- errors


def die(msg: str, code: int = 2) -> None:
    sys.stderr.write("ERROR: " + msg + "\n")
    sys.exit(code)


def read_text_arg(text: str | None, text_file: str | None, what: str) -> str:
    if text_file:
        if text_file == "-":
            return sys.stdin.read().strip()
        with open(text_file, encoding="utf-8") as f:
            return f.read().strip()
    if text:
        return text.strip()
    die(f"{what} is required (--{what} or --{what}-file)")
    return ""


# ---------------------------------------------------------------- locking


class FileLock:
    """Exclusive lock using O_CREAT|O_EXCL. Works across processes and across
    containers that share a volume (no flock needed). A lock older than `ttl`
    seconds is treated as stale and broken.

    Two races are handled:
      * a lock file that exists but is still empty (its creator has not
        written it yet) is treated as HELD, not as broken, unless the file is
        older than SETTLE_S seconds (then its creator died mid-write);
      * breaking a stale lock happens under a short "break" guard file, and
        only if the lock is still the same stale lock that was read, so two
        breakers cannot remove each other's fresh locks.
    The lock is advisory: a run that does not call it is not stopped."""

    SETTLE_S = 10.0

    def __init__(self, name: str, owner: str = "", ttl: float = 30.0, clock=None):
        safe = safe_name(name)
        self.name = safe
        self.path = state("locks", safe + ".lock")
        self.owner = owner or f"pid-{os.getpid()}"
        self.ttl = ttl
        self.clock = clock or time.time

    def info(self) -> dict | None:
        try:
            with open(self.path, encoding="utf-8") as f:
                d = json.load(f)
            float(d.get("acquired_epoch", 0))
            float(d.get("ttl", self.ttl))
            return d
        except (FileNotFoundError, json.JSONDecodeError, UnicodeDecodeError, AttributeError, TypeError, ValueError):
            return None

    def is_stale(self, info: dict) -> bool:
        age = self.clock() - float(info.get("acquired_epoch", 0))
        ttl = float(info.get("ttl", self.ttl))
        # a lock "taken" more than one TTL in the future (clock skew, test
        # clock) would otherwise never go stale
        return age > ttl or age < -ttl

    def _file_age(self) -> float | None:
        try:
            return time.time() - os.path.getmtime(self.path)
        except FileNotFoundError:
            return None

    def _break(self, seen: dict | None) -> bool:
        """Remove the lock file if it is still the one we judged stale."""
        guard = self.path + ".break"
        try:
            gfd = os.open(guard, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o644)
        except FileExistsError:
            try:  # a breaker that died leaves its guard behind
                if time.time() - os.path.getmtime(guard) > self.SETTLE_S:
                    _remove(guard)
            except FileNotFoundError:
                pass
            return False
        try:
            now_info = self.info()
            if seen is None:
                age = self._file_age()
                same = now_info is None and age is not None and age > self.SETTLE_S
            else:
                same = (now_info is not None and now_info.get("owner") == seen.get("owner")
                        and now_info.get("acquired_epoch") == seen.get("acquired_epoch"))
            if same:
                _remove(self.path)
            return same
        finally:
            os.close(gfd)
            _remove(guard)

    def try_acquire(self) -> tuple[bool, dict | None]:
        os.makedirs(os.path.dirname(self.path), exist_ok=True)
        for _ in range(3):
            try:
                fd = os.open(self.path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o644)
            except FileExistsError:
                info = self.info()
                if info is None:
                    age = self._file_age()
                    if age is None:
                        continue  # vanished meanwhile: try again
                    if age <= self.SETTLE_S:
                        return False, {"owner": "(being written)", "acquired_epoch": self.clock(), "ttl": self.ttl}
                    self._break(None)  # creator died while writing it
                    continue
                if info.get("owner") == self.owner:
                    self.renew(self.ttl)  # re-entrant: same owner, timer restarts
                    return True, self.info() or info
                if self.is_stale(info):
                    self._break(info)
                    continue
                return False, info
            data = {
                "name": self.name,
                "owner": self.owner,
                "acquired_epoch": self.clock(),
                "acquired": fmt_ts(_dt.datetime.fromtimestamp(self.clock(), _dt.timezone.utc)),
                "ttl": self.ttl,
            }
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(data, f)
            return True, data
        return False, self.info()

    def renew(self, ttl: float | None = None) -> bool:
        """Restart the TTL clock of a lock we hold (a heartbeat)."""
        info = self.info()
        if info is None or info.get("owner") != self.owner:
            return False
        info["acquired_epoch"] = self.clock()
        info["acquired"] = fmt_ts(_dt.datetime.fromtimestamp(self.clock(), _dt.timezone.utc))
        if ttl is not None:
            info["ttl"] = ttl
        tmp = f"{self.path}.{os.getpid()}.tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(info, f)
        os.replace(tmp, self.path)
        return True

    def acquire(self, wait: float = 10.0) -> None:
        deadline = time.time() + wait
        while True:
            ok, _ = self.try_acquire()
            if ok:
                return
            if time.time() > deadline:
                die(f"could not get internal lock {self.name} within {wait}s", 75)
            time.sleep(0.02)

    def release(self) -> bool:
        info = self.info()
        if info is None:
            return False
        if info.get("owner") != self.owner:
            return False
        _remove(self.path)
        return True

    def __enter__(self):
        self.acquire()
        return self

    def __exit__(self, *exc):
        self.release()


def safe_name(name: str) -> str:
    """Lock names become file names: keep them to [A-Za-z0-9_.-]."""
    return re.sub(r"[^A-Za-z0-9_.-]", "_", name).lstrip(".") or "_"


def _remove(p: str) -> None:
    try:
        os.remove(p)
    except FileNotFoundError:
        pass


def write_lock(store: str) -> FileLock:
    """Internal short lock that serialises writes to one store."""
    return FileLock("_store_" + store, owner=f"pid-{os.getpid()}-{time.time()}", ttl=30)


# ---------------------------------------------------------------- markdown entries

ENTRY_RE = re.compile(r"^## ([A-Z]+-\d{4,})\s*\|(.*)$")
FIELD_RE = re.compile(r"^([A-Za-z][A-Za-z -]{0,30}):\s?(.*)$")


def parse_entries(file_path: str) -> list[dict]:
    """Parse '## ID | k: v | k: v' entries followed by 'Key: value' lines."""
    if not os.path.exists(file_path):
        return []
    entries: list[dict] = []
    cur: dict | None = None
    in_comment = False
    # newline="\n": only \n ends a line, so a stray \r inside a value
    # cannot start a new entry
    with open(file_path, encoding="utf-8", errors="replace", newline="\n") as f:
        for raw in f:
            line = raw.rstrip("\r\n")
            # HTML comments count only when they start at column 0, so text
            # inside an entry (always indented or prefixed) cannot hide entries.
            if line.startswith("<!--") and "-->" not in line:
                in_comment = True
                continue
            if in_comment:
                if "-->" in line:
                    in_comment = False
                continue
            m = ENTRY_RE.match(line)
            if m:
                cur = {"id": m.group(1), "meta": {}, "fields": {}, "body": [], "header": line}
                for part in m.group(2).split("|"):
                    part = part.strip()
                    if ": " in part:
                        k, v = part.split(": ", 1)
                        cur["meta"][k.strip().lower()] = v.strip()
                entries.append(cur)
                continue
            if line.startswith("## ") or line.startswith("# "):
                cur = None
                continue
            if cur is None:
                continue
            cur["body"].append(line)
            fm = FIELD_RE.match(line)
            if fm:
                cur["fields"][fm.group(1).strip().lower()] = fm.group(2).strip()
    for e in entries:
        while e["body"] and not e["body"][-1].strip():
            e["body"].pop()
    return entries


def next_id(prefix: str, entries: list[dict]) -> str:
    n = 0
    for e in entries:
        if e["id"].startswith(prefix + "-"):
            try:
                n = max(n, int(e["id"].split("-", 1)[1]))
            except ValueError:
                pass
    return f"{prefix}-{n + 1:04d}"


def header(eid: str, meta: dict) -> str:
    parts = [eid] + [f"{k}: {v}" for k, v in meta.items()]
    return "## " + " | ".join(parts)


def append_block(file_path: str, block: str) -> None:
    os.makedirs(os.path.dirname(file_path), exist_ok=True)
    existing = ""
    if os.path.exists(file_path):
        with open(file_path, encoding="utf-8") as f:
            existing = f.read()
    with open(file_path, "a", encoding="utf-8") as f:
        if existing and not existing.endswith("\n"):
            f.write("\n")
        if existing and not existing.endswith("\n\n"):
            f.write("\n")
        f.write(block.rstrip("\n") + "\n")


def replace_header(file_path: str, eid: str, new_header: str) -> bool:
    with open(file_path, encoding="utf-8") as f:
        lines = f.readlines()
    hit = False
    for i, line in enumerate(lines):
        m = ENTRY_RE.match(line.rstrip("\n"))
        if m and m.group(1) == eid:
            lines[i] = new_header + "\n"
            hit = True
            break
    if hit:
        tmp = file_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            f.writelines(lines)
        os.replace(tmp, file_path)
    return hit


def topic_key(text: str) -> str:
    """Normalise a topic the same way everywhere: 'Data Base' -> 'data-base'."""
    return check_name(one_line(text).lower().replace(" ", "-"), "topic")


def one_line(text: str) -> str:
    """Values in headers and fields must stay on one line."""
    return " ".join(text.replace("|", "/").split())


def body_lines(text: str, indent: str = "  ") -> str:
    """Multi-line text for an entry body. Every kind of line break (\\r,
    \\u2028, ...) becomes \\n, and continuation lines are indented, so no
    line of user text can start a new entry, a heading or a comment."""
    lines = [ln.strip() for ln in str(text).splitlines()]
    lines = [ln for ln in lines if ln]
    return ("\n" + indent).join(lines)


def clean_ts(s: str, what: str = "time") -> str:
    """Parse an ISO time given by a user and return it in the kit's format."""
    try:
        return fmt_ts(parse_ts(s))
    except (ValueError, TypeError, OverflowError):
        die(f"{what}: not an ISO time: {s!r} (example 2027-01-05T12:00:00Z)")
        return ""


NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.@-]{0,63}$")


def check_name(value: str, what: str) -> str:
    """Ids, owners, types and topics end up in file names, shell commands and
    the brief: keep them to letters, digits and _ . @ -."""
    if not NAME_RE.match(value or ""):
        die(f"{what} {value!r} must be 1-64 characters: letters, digits, _ . @ - (no spaces)")
    return value


# ---------------------------------------------------------------- jsonl


def append_jsonl(file_path: str, obj: dict) -> None:
    os.makedirs(os.path.dirname(file_path), exist_ok=True)
    with open(file_path, "a", encoding="utf-8") as f:
        f.write(json.dumps(obj, sort_keys=True) + "\n")


def read_jsonl(file_path: str) -> list[dict]:
    if not os.path.exists(file_path):
        return []
    out = []
    with open(file_path, encoding="utf-8") as f:
        for n, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except json.JSONDecodeError:
                obj = None
            if isinstance(obj, dict):
                out.append(obj)
            else:
                sys.stderr.write(f"WARNING: {file_path}:{n} is not a JSON object, skipped\n")
    return out


def seen_count(meta: dict) -> int:
    """The 'seen' count of a mistake entry; a hand-edited bad value counts as 1."""
    try:
        return int(meta.get("seen", "1"))
    except (TypeError, ValueError):
        return 1


def clock_overridden() -> bool:
    return bool(os.environ.get("KIT_NOW"))


def risk_words_in(text: str, words: list) -> list:
    toks = re.findall(r"[a-z0-9]+", text.lower())
    low = " " + " ".join(toks) + " "
    out = []
    for w in words:
        if w == "$":
            hit = "$" in text
        elif " " in w:
            hit = " " + w + " " in low
        elif len(w) <= 3:
            hit = w in toks
        else:
            hit = any(t.startswith(w) for t in toks)
        if hit:
            out.append(w)
    return out


def log_event(kind: str, **data) -> None:
    rec = {"ts": now_s(), "kind": kind}
    if clock_overridden():
        rec["clock_override"] = True
    rec.update(data)
    append_jsonl(state("events.jsonl"), rec)


# ---------------------------------------------------------------- jobs


def load_jobs() -> dict:
    """Replay state/jobs.jsonl into {id: job}. Events: add, claim, reclaim,
    done, release, redate, cancel. A second "add" for an existing id is ignored
    (and reported), so a duplicate can never overwrite a job."""
    jobs: dict = {}
    for ev in read_jsonl(state("jobs.jsonl")):
        op = ev.get("op")
        jid = ev.get("id")
        if op == "add":
            if jid in jobs:
                sys.stderr.write(f"WARNING: duplicate add for {jid} in jobs.jsonl ignored\n")
                continue
            jobs[jid] = {
                "id": jid,
                "title": ev.get("title", ""),
                "owner": ev.get("owner", ""),
                "type": ev.get("type", "general"),
                "deps": ev.get("deps", []),
                "done_test": ev.get("done_test", ""),
                "deadline": ev.get("deadline", ""),
                "first_deadline": ev.get("deadline", ""),
                "redates": 0,
                "check": ev.get("check", ""),
                "created": ev.get("ts"),
                "status": "open",
                "claimed_at": None,
                "claimed_by": None,
                "done_at": None,
                "proof": None,
                "run_id": None,
                "ready_at": None,
                "history": [ev],
            }
            continue
        j = jobs.get(jid)
        if j is None:
            continue
        j["history"].append(ev)
        if op == "claim":
            j["status"] = "claimed"
            j["claimed_at"] = ev.get("ts")
            j["claimed_by"] = ev.get("run_id")
        elif op == "reclaim":
            # same owner, new run (the old run ended): the claim time is kept
            j["claimed_by"] = ev.get("run_id")
        elif op == "release":
            j["status"] = "open"
            j["claimed_at"] = None
            j["claimed_by"] = None
        elif op == "done":
            j["status"] = "done"
            j["done_at"] = ev.get("ts")
            j["proof"] = ev.get("proof")
            j["run_id"] = ev.get("run_id")
        elif op == "redate":
            if not j["first_deadline"]:
                j["first_deadline"] = ev.get("deadline", "")
            elif ev.get("deadline") != j["deadline"]:
                j["redates"] += 1
            j["deadline"] = ev.get("deadline", "")
        elif op == "cancel":
            j["status"] = "cancelled"
            j["cancel"] = {"by": ev.get("by"), "reason": ev.get("reason"), "ts": ev.get("ts")}
    # derive readiness: an open job is "ready" when all deps are done
    for j in jobs.values():
        dep_done = [jobs.get(d, {}).get("done_at") for d in j["deps"]]
        all_done = all(jobs.get(d, {}).get("status") == "done" for d in j["deps"])
        if all_done:
            j["ready_at"] = max([j["created"]] + [t for t in dep_done if t])
        if j["status"] == "open":
            j["status"] = "ready" if all_done else "blocked"
    return jobs


def blocked_by(job: dict, jobs: dict) -> list[str]:
    return [d for d in job["deps"] if jobs.get(d, {}).get("status") != "done"]


def median(xs: list[float]) -> float | None:
    xs = sorted(xs)
    if not xs:
        return None
    n = len(xs)
    return xs[n // 2] if n % 2 else (xs[n // 2 - 1] + xs[n // 2]) / 2


def percentile(xs: list[float], p: float) -> float | None:
    """Nearest-rank percentile (p in 0..100)."""
    xs = sorted(xs)
    if not xs:
        return None
    import math

    k = max(1, math.ceil(p / 100.0 * len(xs)))
    return xs[k - 1]


def fmt_h(h: float | None) -> str:
    if h is None:
        return "n/a"
    if h < 1:
        return f"{h * 60:.0f} min"
    return f"{h:.1f} h"


# ---------------------------------------------------------------- search (re-ask guard)

STOP = set(
    "the a an and or but if of to in on for with by at from is are was were be been "
    "do does did we you he she it they this that these those should shall can could "
    "will would what which who when where how why yes no not any all our your their "
    "about into over than then them there here have has had please ok okay".split()
)


def tokens(text: str) -> set:
    return {w for w in re.findall(r"[a-z0-9]+", text.lower()) if len(w) >= 3 and w not in STOP}


def entry_text(e: dict) -> str:
    return " ".join(line.strip() for line in e["body"] if line.strip())


def search_record(query: str, topic: str | None = None, threshold: float = 0.6) -> list[dict]:
    """Find decisions and inbox items that already answer (or already ask)
    the query. Returns hits sorted by score, best first."""
    q = tokens(query)
    hits = []
    sources = [("decision", parse_entries(state("DECISIONS.md"))),
               ("inbox", parse_entries(state("HUMAN-INBOX.md")))]
    for kind, entries in sources:
        for e in entries:
            etopic = e["meta"].get("topic", "")
            text = entry_text(e)
            score = 0.0
            etoks = tokens(text + " " + etopic)
            if q:
                score = len(q & etoks) / len(q)
            if topic and etopic == one_line(topic).lower().replace(" ", "-"):
                score = max(score, 1.0)
            if score >= threshold:
                hits.append({"kind": kind, "id": e["id"], "score": round(score, 2),
                             "meta": e["meta"], "text": text, "unmatched": sorted(q - etoks)})
    # a later decision replaces an earlier one on the same topic
    latest_by_topic = {}
    for e in sources[0][1]:
        latest_by_topic[e["meta"].get("topic")] = e["id"]
    for h in hits:
        h["current"] = h["kind"] != "decision" or latest_by_topic.get(h["meta"].get("topic")) == h["id"]
    hits.sort(key=lambda h: (not h["current"], -h["score"], h["kind"] != "decision", h["id"]))
    return hits


# ---------------------------------------------------------------- project cards

CARD_FIELDS = ["goal", "done when", "next deadline", "owner", "blocked by", "basis"]


def read_card(file_path: str) -> dict:
    with open(file_path, encoding="utf-8") as f:
        text = f.read()
    fields = {}
    for line in text.splitlines():
        m = FIELD_RE.match(line)
        if m:
            fields[m.group(1).strip().lower()] = m.group(2).strip()
    return {"path": file_path, "slug": os.path.basename(file_path)[:-3], "text": text,
            "chars": len(text), "fields": fields}


def list_cards() -> list[dict]:
    d = state("projects")
    if not os.path.isdir(d):
        return []
    return [read_card(os.path.join(d, f)) for f in sorted(os.listdir(d))
            if f.endswith(".md") and not f.startswith("_")]


def card_problems(card: dict, max_chars: int) -> list[str]:
    out = []
    if card["chars"] > max_chars:
        out.append(f"{card['chars']} chars > {max_chars}")
    for f in CARD_FIELDS:
        v = card["fields"].get(f, "")
        if not v or v.startswith("<"):
            out.append(f"missing '{f}'")
    return out
