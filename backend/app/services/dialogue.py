"""
Two-person episodes: turning a script with speaker labels into one audio file
spoken by two voices.

A dialogue script looks like this, one turn per paragraph:

    Valentina: Rates held at nine and a quarter. Two of seven wanted a cut.
    Andrés: Which is the closest that board has come all year.

Nothing downstream knows about any of this. `parse_turns` finds the labels,
ai_platform.synthesize voices each turn with that speaker's voice and
concatenates the result, and what comes back is the same
(audio, cost, word_timestamps) tuple a one-voice script produces. A script
with no labels has no turns and takes the single-voice path unchanged, so
this is inert for every existing episode.

Timestamps are stitched the same way: each turn's words are offset by the
total duration of the turns before it, so the Player's word highlighting
stays correct across speaker changes.
"""
from __future__ import annotations

import logging
import re

logger = logging.getLogger(__name__)

# A speaker label: at the start of a line, a short name, then a colon.
#
# Deliberately narrow. "Valentina:" is a label; "In other news:" is not, and
# neither is a time ("9:30") or a URL. The limits that do that work are: at
# most three words, each starting with a letter, no sentence-ending
# punctuation inside, and a cap on length.
_LABEL = re.compile(
    r"^[ \t]*([^\W\d_][\w'À-ɏ-]{0,19}(?:[ \t][^\W\d_][\w'À-ɏ-]{0,19}){0,2}):[ \t]+",
    re.MULTILINE,
)

MAX_SPEAKERS = 2


def parse_turns(script: str) -> list[tuple[str, str]]:
    """[(speaker, text)] in order, or [] when this is not a dialogue.

    Returns [] unless the script is laid out as a conversation throughout:
    at least two turns, at least two distinct speakers, no more than
    MAX_SPEAKERS of them, and no prose before the first label. A script that
    only looks like a dialogue in one paragraph is treated as ordinary prose,
    because voicing half of it as a conversation would be worse than voicing
    none of it.
    """
    matches = list(_LABEL.finditer(script or ""))
    if len(matches) < 2:
        return []
    if (script[: matches[0].start()] or "").strip():
        return []  # prose before the first speaker: not a dialogue script

    turns: list[tuple[str, str]] = []
    for i, match in enumerate(matches):
        end = matches[i + 1].start() if i + 1 < len(matches) else len(script)
        text = script[match.end():end].strip()
        if text:
            turns.append((match.group(1).strip(), text))

    speakers = {speaker for speaker, _ in turns}
    if not 2 <= len(speakers) <= MAX_SPEAKERS:
        return []
    return turns


def assign_voices(turns: list[tuple[str, str]], host: str | None, co_host: str | None) -> dict[str, str | None]:
    """{speaker name: voice} — the speaker who talks first gets the host voice.

    The writer chooses the names, so they are matched by order of appearance
    rather than by looking for a particular name.
    """
    order: list[str] = []
    for speaker, _ in turns:
        if speaker not in order:
            order.append(speaker)
    voices = [host, co_host]
    return {speaker: voices[i % len(voices)] for i, speaker in enumerate(order)}


def concat_mp3(parts: list[bytes]) -> bytes:
    """Join MP3 turns into one stream.

    Every part comes from the same provider, model and settings, so the frames
    are compatible and the only thing that must go is each later part's
    container metadata (ID3/Xing), which would otherwise be decoded as noise
    between turns. That stripping already exists for the episode file.
    """
    from app.services.capsules import strip_mp3_container  # local: capsules imports ai_platform

    if not parts:
        return b""
    return parts[0] + b"".join(strip_mp3_container(part) for part in parts[1:])


def shift_timestamps(words: list[dict] | None, offset_s: float) -> list[dict]:
    """A turn's word timings moved to where that turn sits in the joined file."""
    if not words:
        return []
    shifted = []
    for word in words:
        moved = dict(word)
        for key in ("start", "end", "start_s", "end_s"):
            if isinstance(moved.get(key), (int, float)):
                moved[key] = moved[key] + offset_s
        shifted.append(moved)
    return shifted


def part_duration_s(audio: bytes, words: list[dict] | None) -> float:
    """How long one turn runs, for offsetting the turns after it.

    The decoded frame count is authoritative; the last word's end time is the
    fallback for a part we cannot probe. Getting this wrong only desynchronises
    the transcript highlight, never the audio itself, which is already joined.
    """
    from app.services.capsules import probe_mp3_duration  # local: see concat_mp3

    probed = probe_mp3_duration(audio)
    if probed:
        return probed
    for key in ("end", "end_s"):
        ends = [w[key] for w in (words or []) if isinstance(w.get(key), (int, float))]
        if ends:
            return max(ends)
    logger.warning("dialogue: could not measure a turn's duration; transcript timings may drift")
    return 0.0
