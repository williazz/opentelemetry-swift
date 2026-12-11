"""Unit tests for the pure scoring pieces. Run with pytest or plain python:

    python3 -m pytest eval
    python3 eval/test_eval.py
"""

from __future__ import annotations

import json
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))

import fidelity as fx  # noqa: E402
import gap_cost  # noqa: E402
import pixel_diff  # noqa: E402
import privacy_check  # noqa: E402

SCREENS: dict = json.loads((Path(__file__).resolve().parent / "screens.json").read_text())["screens"]


def test_iou_of_identical_disjoint_and_half_shifted_boxes():
    assert fx.iou((0, 0, 10, 10), (0, 0, 10, 10)) == 1.0
    assert fx.iou((0, 0, 10, 10), (20, 0, 10, 10)) == 0.0
    assert abs(fx.iou((0, 0, 10, 10), (5, 0, 10, 10)) - 50 / 150) < 1e-12


def test_iou_matrix_agrees_with_pairwise_iou():
    a = [(0, 0, 10, 10), (3, 4, 20, 5)]
    b = [(5, 0, 10, 10), (0, 0, 1, 1), (100, 100, 5, 5)]
    m = fx.iou_matrix(a, b)
    for i, x in enumerate(a):
        for j, y in enumerate(b):
            assert abs(m[i, j] - fx.iou(x, y)) < 1e-12


def test_text_wireframe_scores_against_union_of_ocr_words_inside_it():
    label = fx.ReplayBox("t", visible=(10, 100, 300, 30), text_box=(12, 106, 120, 18))
    words = [(12, 106, 55, 18), (72, 106, 60, 18), (200, 400, 40, 18)]
    score = fx.layout_score([label], detected=[(200, 400, 40, 18)], ocr_words=words)
    assert abs(score.best_ious[0] - 1.0) < 1e-9
    assert score.recall_at_50 == 1.0
    assert score.precision_at_50 == 0.0
    assert abs(score.text_label_frame_iou - (120 * 18) / (300 * 30)) < 1e-9


def test_detected_boxes_inside_an_ocr_line_are_dropped():
    line = (10, 10, 100, 20)
    assert fx.drop_boxes_inside([(12, 12, 20, 15), (5, 5, 200, 100)], [line]) == [(5, 5, 200, 100)]


def test_words_on_one_baseline_group_into_one_line():
    words = [(10, 100, 40, 14), (56, 101, 30, 13), (10, 140, 50, 14)]
    lines = fx.group_words_into_lines(words)
    assert sorted(lines) == [(10, 100, 76, 14), (10, 140, 50, 14)]


def test_tokens_are_lowercase_alphanumeric_runs_of_three_or_more():
    assert fx.tokens("Show HN: A tiny replay — 25 comments, ok?") == ["show", "tiny", "replay", "comments"]


def test_fuzzy_matching_accepts_ocr_slips_and_rejects_different_short_words():
    assert fx.fuzzy_equal("settinqs", "settings")
    assert fx.fuzzy_equal("troubleshootinq", "troubleshooting")
    assert not fx.fuzzy_equal("top", "tap")
    assert not fx.fuzzy_equal("replay", "render")
    assert not fx.fuzzy_equal("settings", "sessions")


def test_text_recall_and_precision_count_distinct_tokens():
    recall, precision = fx.text_recall_precision(["hacker", "news", "news", "settinqs", "clock"],
                                                 ["hacker", "news", "settings", "hidden1", "hidden2"])
    assert recall == 3 / 4
    assert precision == 3 / 5
    assert fx.text_recall_precision([], ["a"]) == (None, 0.0)


def test_median_ci_ranks_match_the_benchmark_report_table():
    table = {6: (1, 6, 96.9), 7: (1, 7, 98.4), 8: (1, 8, 99.2), 9: (2, 8, 96.1), 10: (2, 9, 97.9),
             11: (2, 10, 98.8), 12: (3, 10, 96.1), 15: (4, 12, 96.5), 20: (6, 15, 95.9)}
    for n, (lo, hi, level) in table.items():
        j, k, conf = fx.median_ci_ranks(n)
        assert (j, k) == (lo, hi), n
        assert round(conf * 100, 1) == level, n
    assert fx.median_ci_ranks(5) is None


def test_quantile_matches_numpy_linear_interpolation():
    values = [3.0, 1.0, 4.0, 1.5, 9.0, 2.6, 5.3]
    for q in (0.1, 0.5, 0.9):
        assert abs(fx.quantile(values, q) - float(np.quantile(values, q))) < 1e-12


def test_frame_index_at_returns_last_frame_at_or_before_time():
    times = [100, 200, 200, 350]
    assert fx.frame_index_at(times, 99) is None
    assert fx.frame_index_at(times, 200) == 2
    assert fx.frame_index_at(times, 349) == 2
    assert fx.frame_index_at(times, 10_000) == 3


def test_alignment_recovers_a_known_shift_of_a_synthetic_sequence():
    rng = np.random.default_rng(3)
    replay_times = [0, 1130, 1960, 3415, 4270, 5880, 7040, 8810]
    replay_vectors = rng.random((len(replay_times), 400))
    true_offset, base = 1350, 10_000
    sample_times = list(np.arange(0, 9000, 250))
    video = []
    for t in sample_times:
        j = fx.frame_index_at(replay_times, base + t + true_offset - 10_000)
        frame = replay_vectors[j] if j is not None else np.zeros(400)
        video.append(frame + rng.normal(0, 0.05, 400))
    offsets = list(range(-3000, 3001, 50))
    curve = fx.similarity_curve(np.array(video), sample_times, base, [t + 10_000 for t in replay_times],
                                replay_vectors, offsets)
    alignment = fx.choose_offset(offsets, curve)
    assert abs(alignment.offset_ms - true_offset) <= 100, alignment
    assert alignment.prominence > 0.3


def test_touch_alignment_recovers_video_start_despite_a_missing_touch():
    video_start = 1_796_527_469_650.0
    actions_ms = [5990, 9475, 14060, 17081, 19740, 22950, 57354]
    jitter = [4, -9, 12, 0, -3, 7]
    downs = [video_start + a + j for a, j in zip(actions_ms[:-1], jitter)] + [video_start + 90_000]
    touch = fx.match_touch_offset(downs, actions_ms)
    assert touch is not None
    assert touch.matched == 6
    assert abs(touch.video_start_epoch_ms - video_start) <= 10


def test_video_latency_is_p10_touch_to_change_delay_minus_one_frame():
    frame_ms = 1000 / 60
    touches = [1000.0, 5000.0, 9000.0, 13000.0, 17000.0, 21000.0]
    true_latency = 1050.0
    changes = [t + true_latency + frame_ms * k for k, t in enumerate(touches)]
    changes += [20_900.0]
    latency = fx.estimate_video_latency(touches, changes, frame_ms)
    assert latency.used == 5
    assert abs(latency.latency_ms + frame_ms - fx.quantile(latency.lags_ms, 0.1)) < 1e-9
    assert abs(latency.latency_ms - true_latency) <= frame_ms


def test_video_latency_drops_a_stray_early_change():
    frame_ms = 16.7
    touches = [0.0, 5_000.0, 10_000.0, 15_000.0, 20_000.0, 25_000.0]
    lags = [306.0, 1074.0, 1120.0, 1125.0, 1138.0, 1193.0]
    latency = fx.estimate_video_latency(touches, [t + lag for t, lag in zip(touches, lags)], frame_ms)
    assert latency.stray_lags_ms == [306.0]
    assert latency.used == 5
    assert latency.latency_ms >= lags[1] - frame_ms


def test_video_latency_ignores_out_of_range_delays():
    latency = fx.estimate_video_latency([0.0, 10_000.0], [2_000.0, 13_000.0], 16.7)
    assert latency.latency_ms is None and latency.used == 0


def test_screen_classifier_uses_anchors_priority_and_unknown():
    label = lambda text: fx.classify_screen(fx.tokens(text), SCREENS)[0]
    assert label("Hacker News Top Best New by dang 25 comments") == "home"
    assert label("128 points by dang New Hot load replies") == "comments"
    assert label("Replay Lab Images Web View Animation Sheet Keyboard SwiftUI Shapes") == "lab"
    assert label("Replay Lab Web View") == "webview"
    assert label("Images Web View Animation Sheet Keyboard SwiftUI Shapes Presented over the lab at a medium detent") == "sheet"
    assert label("9:41 nothing recognizable") == fx.UNKNOWN


def test_label_changes_ignore_flicker_and_unknown():
    times = [0, 250, 500, 750, 1000, 1250, 1500]
    labels = ["home", "home", "settings", "unknown", "lab", "lab", "lab"]
    assert fx.stable_label_changes(times, labels) == [(1000, "home", "lab")]


def test_lag_matches_nearest_replay_transition_into_the_same_label():
    lags = fx.match_lags([(1000.0, "home", "lab")], [(400.0, "settings"), (1300.0, "lab"), (9000.0, "lab")])
    assert lags[0]["lag_ms"] == 300.0


def test_missing_events_in_both_directions():
    bursts = [(1000.0, 1200.0), (5000.0, 5100.0)]
    missing_in_replay, missing_in_video = fx.missing_events(bursts, [1500.0, 9000.0])
    assert missing_in_replay == [(5000.0, 5100.0)]
    assert missing_in_video == [9000.0]


def _privacy_run(run_dir: Path, body_text: str, touch_ms: int, click_ms: int) -> Path:
    body = json.dumps({"v": 1, "ts": 1000, "wf": [{"id": 1, "k": "t", "t": {"v": body_text}}], "tch": [[touch_ms, 0, 5, 5]]})
    records = [{"timeUnixNano": "1000000000", "eventName": "session.replay.snapshot", "body": {"stringValue": body}},
               {"timeUnixNano": str(click_ms * 1_000_000), "eventName": "app.screen.click"}]
    (run_dir / "logs.jsonl").write_text(json.dumps({"resourceLogs": [{"scopeLogs": [{"logRecords": records}]}]}) + "\n")
    steps = [{"name": "focus", "action": "tap", "t_epoch_ms": 1000, "done_epoch_ms": 1100},
             {"name": "pin", "action": "tap", "t_epoch_ms": 5000, "done_epoch_ms": 5100}]
    (run_dir / "run.json").write_text(json.dumps({"run_id": "t", "masking": "none", "steps": steps}))
    return run_dir


PRIVACY = {"privacy": {"never_sent": ["hunter2"], "sent_unmasked_when_masking_is_none": ["ada"],
                       "no_touches_during": ["pin"]}}


def test_privacy_check_passes_when_secrets_stay_out_and_quiet_steps_record_no_touch():
    with tempfile.TemporaryDirectory() as directory:
        result = privacy_check.check(_privacy_run(Path(directory), "ada", touch_ms=1050, click_ms=1060), PRIVACY)
    assert result["passed"], result["failures"]
    assert result["touches_during_control_steps"]["focus"] == {"samples": 1, "clicks": 1}


def test_privacy_check_fails_on_a_sent_secret_and_a_touch_in_a_quiet_step():
    with tempfile.TemporaryDirectory() as directory:
        result = privacy_check.check(_privacy_run(Path(directory), "ada hunter2", touch_ms=5050, click_ms=5060), PRIVACY)
    assert result["never_sent_found"] == ["hunter2"]
    assert result["touches_during_quiet_steps"]["pin"] == {"samples": 1, "clicks": 1}
    assert "control step recorded no touch: focus" in result["failures"]

def _replay_line_visible_fractions(wireframes: list[dict]) -> dict[str, float]:
    body = json.dumps({"v": 1, "ts": 1000, "vp": [390, 844, 3], "wf": wireframes})
    record = {"timeUnixNano": "1000000000", "eventName": "session.replay.snapshot", "body": {"stringValue": body},
              "attributes": [{"key": "session.id", "value": {"stringValue": "s"}}]}
    with tempfile.TemporaryDirectory() as directory:
        logs = Path(directory) / "logs.jsonl"
        logs.write_text(json.dumps({"resourceLogs": [{"scopeLogs": [{"logRecords": [record]}]}]}) + "\n")
        result = subprocess.run(["node", str(Path(__file__).resolve().parent / "wireframes.js"), str(logs), "--all"],
                                check=True, capture_output=True, text=True)
    frame = json.loads(result.stdout)["frames"][0]
    return {line["s"]: line["vf"] for wf in frame["wireframes"] for line in wf.get("lines", [])}


def test_text_line_visible_fraction_excludes_later_opaque_wireframes_only():
    text = lambda wid, y, value: {"id": wid, "k": "t", "f": [20, y, 300, 30], "t": {"v": value, "s": 17}}
    cover = lambda wid, y, **extra: dict({"id": wid, "f": [0, y - 10, 390, 50]}, **extra)
    fractions = _replay_line_visible_fractions([
        cover(1, 100, k="s", bg="000000"), text(2, 100, "under an earlier fill"),
        text(3, 200, "under a drawn placeholder"), cover(4, 200, k="i", lb="drawn"),
        text(5, 300, "under a metal placeholder"), cover(6, 300, k="p", lb="metal"),
        text(7, 400, "under an opaque fill"), cover(8, 400, k="s", bg="ffffffff"),
        text(9, 500, "under a translucent fill"), cover(10, 500, k="s", bg="ffffff80"),
        text(11, 600, "under a faded fill"), cover(12, 600, k="s", bg="ffffff", op=0.5),
        text(13, 700, "half under a fill"), {"id": 14, "k": "s", "f": [0, 715, 390, 100], "bg": "ffffff"},
    ])
    assert fractions["under an earlier fill"] == 1
    assert fractions["under a drawn placeholder"] == fractions["under a metal placeholder"] == 0
    assert fractions["under an opaque fill"] == 0
    assert fractions["under a translucent fill"] == fractions["under a faded fill"] == 1
    assert 0.2 < fractions["half under a fill"] < 0.8


def test_text_line_visible_fraction_follows_the_viewers_layout_and_clip():
    fractions = _replay_line_visible_fractions([
        {"id": 1, "k": "t", "f": [20, 100, 200, 17], "t": {"v": "top aligned in a tight frame", "s": 14, "top": 1, "ln": 0}},
        {"id": 2, "k": "t", "f": [20, 200, 60, 17], "t": {"v": "a line far wider than its frame", "s": 14, "ln": 0}},
        {"id": 3, "k": "t", "f": [20, 300, 60, 17], "cl": [20, 300, 60, 17],
         "t": {"v": "a clipped line far wider than its frame", "s": 14, "ln": 0}},
        {"id": 4, "k": "t", "f": [20, 400, 300, 17], "t": {"v": "two colour runs", "s": 14, "sp": [[0, 3, "ff0000"]]}},
        {"id": 5, "k": "t", "f": [20, 500, 200, 17], "t": {"v": "inside a shape mask", "s": 14},
         "cp": {"o": [10, 495], "d": "M 0 0 L 300 0 Q 310 0 310 10 L 310 30 L 0 30 Z"}},
        {"id": 6, "k": "t", "f": [20, 600, 200, 17], "t": {"v": "outside a shape mask", "s": 14},
         "cp": {"o": [10, 700], "d": "M 0 0 L 300 0 L 300 30 L 0 30 Z"}},
    ])
    assert fractions["top aligned in a tight frame"] == 1
    assert fractions["a line far wider than its frame"] == 1
    assert fractions["a clipped line far wider than its frame"] < 0.5
    assert fractions["two colour runs"] == 1
    assert fractions["inside a shape mask"] == 1
    assert fractions["outside a shape mask"] == 0


def test_gap_cost_splits_bytes_by_motion_and_takes_the_walk_tail_per_interval():
    bodies = [{"v": 1, "ts": 1000, "st": [1, 2000, 2000]}, {"v": 1, "ts": 1100, "st": [2, 3000, 1000], "up": []},
              {"v": 1, "ts": 2000, "st": [4, 23000, 17000]}]
    records = [{"eventName": "session.replay.mutation", "body": {"stringValue": json.dumps(b)}} for b in bodies]
    with tempfile.TemporaryDirectory() as directory:
        run_dir = Path(directory)
        (run_dir / "eval").mkdir()
        (run_dir / "logs.jsonl").write_text(json.dumps({"resourceLogs": [{"scopeLogs": [{"logRecords": records}]}]}) + "\n")
        rows = ["pts_ms,app_ms,motion"] + [f"{t},{t},{int(t < 1500)}" for t in range(1000, 2001, 500)]
        (run_dir / "eval" / "motion-step.csv").write_text("\n".join(rows) + "\n")
        (run_dir / "run.json").write_text(json.dumps({"run_id": "g", "arm": "c1"}))
        result = gap_cost.measure(run_dir)
    assert result["walk_ms_interval_p50"] == 10.0
    assert result["walk_ms_interval_p99"] == 10.0
    assert result["walk_ms_max"] == 17.0
    assert result["slow_walk_records"] == 1
    motion_bytes = sum(len(json.dumps(b).encode()) for b in bodies[:2])
    assert result["body_kb_per_min_motion"] == round(motion_bytes / 1024 / (0.5 / 60), 1)
    assert result["arm"] == "c1"


if __name__ == "__main__":
    tests = [(name, fn) for name, fn in sorted(globals().items()) if name.startswith("test_") and callable(fn)]
    failures = 0
    for name, fn in tests:
        try:
            fn()
            print(f"ok   {name}")
        except AssertionError as error:
            failures += 1
            print(f"FAIL {name}: {error!r}")
    print(f"{len(tests) - failures}/{len(tests)} passed")
    sys.exit(1 if failures else 0)



def test_pixel_diff_counts_a_changed_block_and_ignores_an_anti_aliased_edge():
    white = np.full((40, 40, 3), 255, np.uint8)
    block = white.copy()
    block[10:20, 10:20] = 0
    region = np.zeros((40, 40), bool)
    region[10:20, 10:30] = True
    result = pixel_diff.scores(white, block, region)
    assert result["pixel_diff"] == 100 / 1600
    assert result["pixel_diff_boxes"] == 0.5
    assert result["mae_rgb_boxes"] == 127.5
    edge = white.copy()
    edge[:, 20:] = 0
    softened = edge.copy()
    softened[:, 20] = 128
    assert pixel_diff.mismatch(edge, softened).sum() == 0
    assert pixel_diff.scores(white, white)["pixel_diff"] == 0


def _words(texts_at: dict[str, float]) -> list[tuple[str, float, list[float]]]:
    return [(text, 90.0, [10.0, y, 40.0, 10.0]) for text, y in texts_at.items()]


def test_scroll_offset_follows_shared_words_and_resets_on_a_new_visit():
    top = {"alpha": 100.0, "bravo": 200.0, "charlie": 300.0, "delta": 400.0}
    scrolled = {text: y - 150.0 for text, y in top.items()}
    labels = ["list", "list", "detail", "list"]
    words = [_words(top), _words(scrolled), _words({"other": 50.0}), _words({"fresh": 10.0, "words": 20.0, "only": 30.0})]
    assert fx.scroll_offsets(labels, words, 900.0) == [0.0, 150.0, 0.0, 0.0]


def test_scroll_offset_ignores_unknown_frames_and_jumps_a_viewport_when_nothing_is_shared():
    labels = ["list", fx.UNKNOWN, "list"]
    words = [_words({"alpha": 100.0, "bravo": 200.0, "charlie": 300.0}), [],
             _words({"xray": 100.0, "yankee": 200.0, "zulu": 300.0})]
    assert fx.scroll_offsets(labels, words, 900.0) == [0.0, None, 900.0]


def test_matched_recall_weights_each_state_equally_whatever_its_dwell():
    states = ["list@0"] * 9 + ["detail@0"] + [None]
    recalls = [1.0] * 9 + [0.0] + [0.5]
    result = fx.matched_recall(states, recalls)
    assert result["mean"] == 0.5
    assert result["states"] == {"detail@0": {"recall": 0.0, "frames": 1}, "list@0": {"recall": 1.0, "frames": 9}}


def test_web_view_words_drop_parts_covered_by_later_opaque_native_wireframes_and_words_off_the_page():
    wireframes = [{"k": "p", "lb": "web", "vis": [0, 100, 400, 600]},
                  {"k": "s", "vis": [0, 100, 400, 50], "oq": 1},
                  {"k": "s", "vis": [0, 300, 200, 50]}]
    words = [["header", 10, 110, 100, 20, 10, 110, 100, 20],
             ["half", 190, 300, 20, 20, 190, 300, 20, 20],
             ["clipped", 10, 690, 60, 20, 10, 690, 60, 10],
             ["outside", 10, 750, 60, 20, 10, 750, 60, 20]]
    lines = {line["s"]: line["vf"] for line in fx.web_view_words(words, wireframes)}
    assert lines == {"header": 0, "half": 1, "clipped": 0.5}
