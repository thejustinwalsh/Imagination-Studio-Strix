"""Audio-driven FastH3 takes, with the Studio queue and graph checked without a GPU."""
import os
import sys
import tempfile
from pathlib import Path

import pytest
from fastapi import HTTPException

ROOT = Path(__file__).resolve().parent.parent
os.environ.setdefault("STUDIO_HOME", str(Path(tempfile.mkdtemp()) / "TensorFoldStudio"))
sys.path.insert(0, str(ROOT / "app"))
sys.path.insert(0, str(ROOT / "spark"))
import server  # noqa: E402
import spark_generate  # noqa: E402


def test_performance_cue_rounds_up_and_reaches_the_standard_first_frame_runner(tmp_path, monkeypatch):
    monkeypatch.setattr(server, "SPARK", True)
    monkeypatch.setattr(server, "HOME", tmp_path)
    monkeypatch.setenv("STUDIO_STRIX_CONTAINER", "1")
    monkeypatch.setattr(server, "media_tools", lambda: {"ffmpeg": True, "ffprobe": True})
    for name in ("first.png", "voice.wav", "mix.wav"):
        (tmp_path / name).touch()
    monkeypatch.setattr(server, "media_seconds", lambda path: (6.78, True))
    params = {"image": "first.png", "performance_audio": "voice.wav", "performance_mix": "mix.wav",
              "prompt": "a singer in a close-up", "preset": "small", "quality": "fh8", "seed": 42}
    command, env, _ = server.build("video", params, "check", room=False)
    assert command[1].endswith("scripts/studio.sh")
    assert env["FRAMES"] == 175 and env["IMAGE_FILE"] == str(tmp_path / "first.png")
    assert env["SPARK_BASE"] == "fasth3"
    assert env["PERFORMANCE_AUDIO"] == str(tmp_path / "voice.wav")
    assert env["PERFORMANCE_MIX"] == str(tmp_path / "mix.wav")
    assert server.clip_estimate("video", params) is None
    with pytest.raises(HTTPException, match="single local video job"):
        server.queue_job({"kind": "video", "sparks": 2, "params": params})

    monkeypatch.setattr(server, "media_seconds", lambda path: (7.1 if path.endswith("mix.wav") else 6.78, True))
    with pytest.raises(HTTPException, match="same passage and length"):
        server.build("video", params, "check", room=False)
    monkeypatch.delenv("STUDIO_STRIX_CONTAINER")
    with pytest.raises(HTTPException, match="available in the Strix Studio container"):
        server.build("video", params, "check", room=False)


def test_render_conditions_on_the_vocal_and_muxes_the_aligned_mix(tmp_path, monkeypatch):
    cue, mix, target = (tmp_path / name for name in ("voice.wav", "mix.wav", "take.mp4"))
    graph = {"6": {"inputs": {"first_frame": ["20", 0]}},
             "12": {"inputs": {"latent_image": ["6", 1]}},
             "14": {"class_type": "VAEDecodeAudio"},
             "15": {"inputs": {"images": ["13", 0], "audio": ["14", 0], "fps": 24}}}
    removed = []

    def prepare(source, seconds, folder, *, pad):
        assert source == cue and seconds == 175 / 24 and pad
        return folder / "padded-voice.wav"

    def render(workflow, sampler):
        assert sampler == "12" and workflow["6"]["inputs"]["first_frame"] == ["20", 0]
        assert workflow["12"]["inputs"]["latent_image"] == ["28", 0]
        assert workflow["28"]["inputs"] == {"video_latent": ["6", 1], "audio_latent": ["27", 0]}
        assert workflow["27"]["inputs"] == {"samples": ["25", 0], "mask": ["26", 0]}
        assert workflow["26"]["inputs"]["value"] == 0.0
        assert workflow["25"]["inputs"] == {"audio": ["24", 0], "vae": ["5", 0]}
        assert workflow["24"]["inputs"]["audio"] == "padded-voice.wav"
        assert workflow["29"]["inputs"] == {"image": ["13", 0], "batch_index": 0, "length": 163}
        assert workflow["15"]["inputs"]["images"] == ["29", 0]
        assert "14" not in workflow and "audio" not in workflow["15"]["inputs"]
        return {"filename": "picture.mp4"}, 8.1

    def run(command, **_):
        assert command[command.index("-i", command.index("-i") + 1) + 1] == str(mix)
        assert command[command.index("-t") + 1] == "6.780000"
        assert command[command.index("-c:v") + 1] == "copy"
        Path(command[-1]).write_bytes(b"muxed")
        return spark_generate.subprocess.CompletedProcess(command, 0)

    monkeypatch.setattr(spark_generate, "prepared_sound", prepare)
    monkeypatch.setattr(spark_generate, "upload", lambda path: Path(path).name)
    monkeypatch.setattr(spark_generate, "render", render)
    monkeypatch.setattr(spark_generate, "fetch", lambda item, path: path.touch())
    monkeypatch.setattr(spark_generate, "forget_uploads", lambda: removed.append(True))
    monkeypatch.setattr(spark_generate, "_tool", lambda name: name)
    monkeypatch.setattr(spark_generate.subprocess, "run", run)
    elapsed = spark_generate.render_performance(graph, target, cue, mix, 6.78, 175)
    assert elapsed == 8.1 and target.read_bytes() == b"muxed" and removed == [True]
    assert list(tmp_path.iterdir()) == [target]
