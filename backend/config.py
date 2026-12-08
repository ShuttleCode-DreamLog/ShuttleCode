import os
import time
from pathlib import Path

SCHEMA_VERSION = 16
MAX_VISUAL_BYTES = 10000000
MAX_NOTE_PHOTOS = 5
MAX_PHOTO_BYTES = 5000000
MAX_JSON_BYTES = 262144
CHECKIN_KEEP_DAYS = 14
MAX_FACT_EXAMPLES = 5
LIMITS = dict(zip(("max_dream_chars", "max_title_chars", "max_memory_chars", "max_message_chars", "max_summary_chars", "max_tag_chars", "max_label_chars", "max_pattern_note_chars", "max_adjustment_chars", "max_scene_chars", "max_recording_seconds", "max_audio_bytes", "max_attached_memories"), (20000, 120, 2000, 2000, 600, 60, 60, 300, 300, 4000, 600, 10000000, 3), strict=True))
CAPS = {"text": 200, "image": 10, "video": 2}
CEILINGS = {"text": 2000, "image": 100, "video": 20}
MAX_ATTEMPTS = 3
RETRY_DELAYS = (15, 60)
RATE_LIMIT_DELAYS = (60, 300)
WORKER_MAX_WAIT_SECONDS = 30
START_WORKER = True
PROVIDER_TIMEOUT_SECONDS = 120
MAX_TAGS = 30
AUTO_TAG_LIMIT = 5
TAG_CATEGORIES = ("person", "place", "object", "action", "emotion", "theme")
MAX_RELATED_CANDIDATES = 20
MAX_RELATED_DREAMS = 3
MAX_HISTORY_BYTES = 24000
MAX_ANALYSIS_CONTEXT_BYTES = 64000
MAX_CONTEXT_MEMORIES = 20
# Notes the user adds by hand come on top of the automatic pick, with their own limit (Re-Design list, 6 November 2026).
MAX_ADDED_MEMORIES = 4
MEMORY_WINDOW_DAYS = 30
MAX_THREAD_PAIRS = 10
TURN_MARKER_SECONDS = 300
CONTROL_HOLD_CHARS = 40
EMBEDDING_DIMENSIONS = 768
MAX_EMBED_CHARS = 6000
MAX_CANDIDATE_DISTANCE = 0.40
# A dream whose vector is farther than this from the search wording is left out of a ranked search (cosine distance). With
# gemini-embedding-001 on 21 October 2026, dreams that answered a search sat at 0.29–0.41 and unrelated ones at 0.43–0.55.
SEARCH_MAX_DISTANCE = 0.42
# A note search embeds at most this many notes without a current vector; the provider takes one text per call within one 20 s limit.
MAX_SEARCH_EMBEDS = 10
MAX_CANDIDATES = 10
MAX_MATCH_CANDIDATES = 30
GROUP_EXAMPLES = 3
RECURRING_MIN_DREAMS = 3
RELATED_MIN_DREAMS = 2
# A dream added by hand has no tag, so the start of its text stands in as its evidence.
MAX_HAND_EXCERPT_CHARS = 200
MAX_REFRESH_GROUPS = 10
GROUP_EVIDENCE_LIMIT = 8
PATTERN_PERIOD_DAYS = 30
MAX_EXAMPLES = 20
BACKFILL_SPACING_SECONDS = 20
PORT = int(os.environ.get("PORT", "8443"))
# The certificate scripts/run-local.sh makes; a phone test names one that carries the Mac's LAN address instead.
TLS_CERT = Path(os.environ.get("TLS_CERT", Path(__file__).with_name(".local") / "server.crt"))
TLS_KEY = Path(os.environ.get("TLS_KEY", Path(__file__).with_name(".local") / "server.key"))


def data_directory():
    for key in ("DATA_DIR", "VERTEX_PROJECT", "TEXT_MODEL", "EMBEDDING_MODEL"):
        if not os.environ.get(key):
            raise RuntimeError(f"Missing required configuration: {key}")
    return Path(os.environ["DATA_DIR"])


def now():
    return int(time.time() * 1000)
