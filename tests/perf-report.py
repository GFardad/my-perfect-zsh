#!/usr/bin/env python3
"""Tests for scripts/perf-report."""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPORT = os.path.join(ROOT, "scripts", "perf-report")

SAMPLE_LOG = """\
load: 0.42 (4 cores)
cold: 123 ms (budget 300 ms)
warm p50: 45 ms (budget 60 ms)
warm p95: 55 ms (budget 80 ms)
warm max: 65 ms across 30 samples
"""


def run_report(args: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, REPORT, *args],
        capture_output=True,
        text=True,
        check=False,
    )


def test_parse_and_summary(workdir: str) -> None:
    log = os.path.join(workdir, "benchmark.log")
    out = os.path.join(workdir, "result.json")
    summary = os.path.join(workdir, "summary.md")
    with open(log, "w", encoding="utf-8") as handle:
        handle.write(SAMPLE_LOG)
    proc = run_report(
        [
            "--log",
            log,
            "--status",
            "0",
            "--json",
            out,
            "--summary",
            summary,
            "--run-id",
            "12345",
            "--sha",
            "abc123",
            "--event",
            "schedule",
        ]
    )
    assert proc.returncode == 0, proc.stderr
    with open(out, encoding="utf-8") as handle:
        data = json.load(handle)
    assert data["status"] == 0
    assert data["cold_ms"] == 123
    assert data["p50_ms"] == 45
    assert data["p95_ms"] == 55
    assert data["max_ms"] == 65
    assert data["load"] == "0.42 (4 cores)"
    assert data["run_id"] == "12345"
    assert data["sha"] == "abc123"
    assert data["event"] == "schedule"
    assert data["warnings"] == []
    assert data["previous"] is None
    with open(summary, encoding="utf-8") as handle:
        text = handle.read()
    assert "| Metric | Current |" in text
    assert "Previous" not in text
    assert "| Cold startup | 123 ms |" in text
    assert "| Warm p50 | 45 ms |" in text
    assert "| Warm p95 | 55 ms |" in text
    assert "| Warm max | 65 ms |" in text
    assert "224/50/59/63 ms" in text
    assert "Load caveat" in text
    assert "non-blocking" in text


def test_previous_delta_and_regression(workdir: str) -> None:
    log = os.path.join(workdir, "benchmark.log")
    previous = os.path.join(workdir, "previous.json")
    out = os.path.join(workdir, "result.json")
    summary = os.path.join(workdir, "summary.md")
    with open(log, "w", encoding="utf-8") as handle:
        handle.write(
            "load: 1.10 (2 cores)\n"
            "cold: 110 ms (budget 300 ms)\n"
            "warm p50: 55 ms (budget 60 ms)\n"
            "warm p95: 45 ms (budget 80 ms)\n"
            "warm max: 60 ms across 30 samples\n"
        )
    with open(previous, "w", encoding="utf-8") as handle:
        json.dump(
            {
                "status": 0,
                "cold_ms": 100,
                "p50_ms": 40,
                "p95_ms": 40,
                "max_ms": 50,
                "load": "0.20 (2 cores)",
                "run_id": "111",
                "sha": "oldsha",
                "event": "schedule",
            },
            handle,
        )
    proc = run_report(
        [
            "--log",
            log,
            "--status",
            "0",
            "--json",
            out,
            "--summary",
            summary,
            "--previous",
            previous,
        ]
    )
    assert proc.returncode == 0, proc.stderr
    with open(out, encoding="utf-8") as handle:
        data = json.load(handle)
    assert data["previous"]["p50_ms"] == 40
    assert data["previous"]["p95_ms"] == 40
    assert data["previous"]["deltas"] == {
        "cold_ms": 10,
        "p50_ms": 15,
        "p95_ms": 5,
        "max_ms": 10,
    }
    assert len(data["warnings"]) == 1
    warning = data["warnings"][0]
    assert "Warm p50" in warning
    assert "37.5%" in warning
    assert "Warm p95" not in warning
    assert "Cold" not in warning
    with open(summary, encoding="utf-8") as handle:
        text = handle.read()
    assert "| Metric | Current | Previous | Delta |" in text
    assert "| Cold startup | 110 ms | 100 ms | +10 ms |" in text
    assert "| Warm p50 | 55 ms | 40 ms | +15 ms |" in text
    assert "| Warm p95 | 45 ms | 40 ms | +5 ms |" in text
    assert "224/50/59/63 ms" in text
    assert "**Warning:** Warm p50 regressed 37.5%" in text


def test_regression_threshold_is_strict(workdir: str) -> None:
    log = os.path.join(workdir, "benchmark.log")
    previous = os.path.join(workdir, "previous.json")
    out = os.path.join(workdir, "result.json")
    with open(log, "w", encoding="utf-8") as handle:
        handle.write("warm p50: 50 ms (budget 60 ms)\nwarm p95: 50 ms (budget 80 ms)\n")
    with open(previous, "w", encoding="utf-8") as handle:
        json.dump({"status": 0, "p50_ms": 40, "p95_ms": 40}, handle)
    proc = run_report(
        ["--log", log, "--status", "0", "--json", out, "--previous", previous]
    )
    assert proc.returncode == 0, proc.stderr
    with open(out, encoding="utf-8") as handle:
        data = json.load(handle)
    assert data["warnings"] == []
    assert data["cold_ms"] is None
    assert data["max_ms"] is None
    assert data["previous"]["deltas"]["p50_ms"] == 10


def test_missing_and_malformed_log(workdir: str) -> None:
    missing = os.path.join(workdir, "does-not-exist.log")
    out = os.path.join(workdir, "result.json")
    summary = os.path.join(workdir, "summary.md")
    bad_previous = os.path.join(workdir, "bad-previous.json")
    with open(bad_previous, "w", encoding="utf-8") as handle:
        handle.write("{not json")
    proc = run_report(
        [
            "--log",
            missing,
            "--status",
            "1",
            "--json",
            out,
            "--summary",
            summary,
            "--previous",
            bad_previous,
        ]
    )
    assert proc.returncode == 0, proc.stderr
    with open(out, encoding="utf-8") as handle:
        data = json.load(handle)
    assert data["status"] == 1
    for key in ("cold_ms", "p50_ms", "p95_ms", "max_ms"):
        assert data[key] is None
    assert data["load"] is None
    assert data["previous"] is None
    assert any("status 1" in warning for warning in data["warnings"])
    assert any(
        "missing or contains no parseable" in warning for warning in data["warnings"]
    )
    with open(summary, encoding="utf-8") as handle:
        text = handle.read()
    assert "Benchmark exit status: `1`" in text
    assert "| Cold startup | n/a |" in text
    assert "224/50/59/63 ms" in text

    malformed = os.path.join(workdir, "garbage.log")
    with open(malformed, "w", encoding="utf-8") as handle:
        handle.write("perf: refusing to measure: load 9.99 exceeds 4.0\n")
    proc = run_report(["--log", malformed, "--status", "0", "--json", out])
    assert proc.returncode == 0, proc.stderr
    with open(out, encoding="utf-8") as handle:
        data = json.load(handle)
    assert data["status"] == 0
    assert data["cold_ms"] is None
    assert data["p50_ms"] is None
    assert data["p95_ms"] is None
    assert data["max_ms"] is None
    assert data["load"] is None


def main() -> int:
    tests = (
        test_parse_and_summary,
        test_previous_delta_and_regression,
        test_regression_threshold_is_strict,
        test_missing_and_malformed_log,
    )
    for test in tests:
        with tempfile.TemporaryDirectory(prefix="mpz-perf-report-") as workdir:
            test(workdir)
        print(f"ok - {test.__name__}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
