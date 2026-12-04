"""Two-host episodes: script parsing, and the two-voice synthesis path."""
import uuid

import pytest

from app.services import ai_platform, dialogue


def test_parses_a_conversation():
    turns = dialogue.parse_turns(
        "Valentina: Rates held at nine and a quarter.\n"
        "Andrés: Closest that board has come all year.\n"
        "Valentina: And the peso barely moved."
    )
    assert [s for s, _ in turns] == ["Valentina", "Andrés", "Valentina"]
    assert turns[0][1] == "Rates held at nine and a quarter."


@pytest.mark.parametrize("script", [
    "",
    "Just one paragraph of ordinary prose with no speakers in it at all.",
    # A colon in prose is not a speaker label, and neither is a clock time.
    "In other news: rates held steady.\nThe decision landed at 9:30 this morning.",
    # One label is not a conversation.
    "Valentina: the whole segment is hers.",
    # Prose before the first label: half a dialogue is worse than none.
    "Here is today's update.\nValentina: rates held.\nAndrés: barely.",
    # One speaker talking to themselves is not two people.
    "Valentina: rates held.\nValentina: and the peso moved.",
])
def test_not_a_dialogue(script):
    assert dialogue.parse_turns(script) == []


def test_first_speaker_gets_the_customers_own_voice():
    turns = dialogue.parse_turns("Ana: one.\nBeto: two.\nAna: three.")
    assert dialogue.assign_voices(turns, "valentina", "andres") == {
        "Ana": "valentina", "Beto": "andres",
    }


def test_timestamps_are_offset_into_the_joined_file():
    words = [{"word": "hola", "start": 0.0, "end": 0.4}]
    assert dialogue.shift_timestamps(words, 2.5) == [
        {"word": "hola", "start": 2.5, "end": 2.9}
    ]
    assert dialogue.shift_timestamps(None, 2.5) == []


@pytest.mark.asyncio
async def test_synthesize_voices_each_turn_with_its_own_voice(monkeypatch):
    """The whole point: two speakers reach ElevenLabs as two different voices,
    and come back as one file whose cost is the sum of the turns."""
    calls: list[tuple[str, str | None]] = []

    async def fake_one(db, text, voice_id, customer_id, request_id=None,
                       episode_id=None, with_timestamps=True):
        calls.append((text, voice_id))
        return (b"\xff\xfbaudio", 0.01, [{"word": text.split()[0], "start": 0.0, "end": 0.5}])

    monkeypatch.setattr(ai_platform, "_synthesize_one", fake_one)
    monkeypatch.setattr(dialogue, "concat_mp3", lambda parts: b"".join(parts))
    monkeypatch.setattr(dialogue, "part_duration_s", lambda audio, words: 1.0)

    audio, cost, words = await ai_platform.synthesize(
        None, "Valentina: uno dos.\nAndrés: tres cuatro.", "valentina",
        customer_id=uuid.uuid4(),
    )

    assert [v for _, v in calls] == ["valentina", "andres"]  # the co-host answers
    assert [t for t, _ in calls] == ["uno dos.", "tres cuatro."]
    assert audio == b"\xff\xfbaudio\xff\xfbaudio"
    assert cost == pytest.approx(0.02)  # billed per character: the sum of the turns
    assert [w["start"] for w in words] == [0.0, 1.0]  # second turn pushed past the first


@pytest.mark.asyncio
async def test_plain_script_still_takes_the_single_voice_path(monkeypatch):
    calls: list = []

    async def fake_one(db, text, voice_id, customer_id, request_id=None,
                       episode_id=None, with_timestamps=True):
        calls.append(text)
        return (b"audio", 0.01, None)

    monkeypatch.setattr(ai_platform, "_synthesize_one", fake_one)

    audio, cost, words = await ai_platform.synthesize(
        None, "An ordinary segment with no speakers.", "valentina",
        customer_id=uuid.uuid4(),
    )
    assert calls == ["An ordinary segment with no speakers."]  # one request, as before
    assert (audio, cost, words) == (b"audio", 0.01, None)
