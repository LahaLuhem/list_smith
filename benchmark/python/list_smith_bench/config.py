"""Package-wide constants and the fvm-aware `dart` and `flutter` invocations.

Imports nothing from the rest of `list_smith_bench`, which would make a cycle.
"""

from __future__ import annotations

import shutil
from pathlib import Path
from typing import Final

# ---- paths ----------------------------------------------------------------

THIS_FILE: Final[Path] = Path(__file__).resolve()
PYTHON_DIR: Final[Path] = THIS_FILE.parent.parent
BENCHMARK_DIR: Final[Path] = PYTHON_DIR.parent
PROJECT_ROOT: Final[Path] = BENCHMARK_DIR.parent
LIB_DIR: Final[Path] = PROJECT_ROOT / "lib"
MICRO_DIR: Final[Path] = BENCHMARK_DIR / "micro"
HARNESS_DIR: Final[Path] = BENCHMARK_DIR / "harness"
BUILD_DIR: Final[Path] = BENCHMARK_DIR / "build"
RESULTS_DIR: Final[Path] = BENCHMARK_DIR / "results-local"
# Committed, and the package README embeds its PNGs, so only overwrite it when refreshing the
# maintainer baseline. `report` writes here unless `--out` says otherwise.
REPORTS_DIR: Final[Path] = BENCHMARK_DIR / "reports"

# ---- UI scenarios ---------------------------------------------------------

APP_DIR: Final[Path] = BENCHMARK_DIR / "app"
SCENARIOS_DIR: Final[Path] = APP_DIR / "integration_test"
# Driver passed to `flutter drive`, relative to APP_DIR.
PERF_DRIVER_TARGET: Final[str] = "test_driver/perf_driver.dart"
# Needs nothing attached. The committed report comes from phones instead, see benchmark/README.md.
DEFAULT_SCENARIO_DEVICE: Final[str] = "macos"
# What a UI record's `platform` (Dart's `Platform.operatingSystem`) shows as in charts and tables.
PLATFORM_LABELS: Final[dict[str, str]] = {"android": "Android", "ios": "iOS", "macos": "macOS"}

# ---- run defaults ---------------------------------------------------------

DEFAULT_ITERATIONS: Final[int] = 10
# Window every `measure` call times for, replacing benchmark_harness's hardcoded 2000ms. Report runs
# keep the long one, since those numbers get published.
MEASURE_WINDOW_MILLIS: Final[int] = 2000
# The gate only separates 2 sides measured back to back, so it buys its wall clock back here.
# benchmark/README.md#ci-regression-gate has the evidence.
GATE_MEASURE_WINDOW_MILLIS: Final[int] = 500

# Entrypoints emitting more than one record per run, one per pivot value. Used when picking the
# "iterations per scenario" figure for report headers, so the fan-out doesn't inflate it.
MULTI_RECORD_SCENARIOS: Final[frozenset[str]] = frozenset(
    {
        "sync_search_scaling",
        "bucket_by_group_scaling",
        "first_of_each_id_scaling",
        "group_headers_scaling",
        "dedup_scaling",
        "local_filter_scaling",
        "edit_layer_scaling",
        "row_lookup_scaling",
        "wrapping_overhead",
        "slow_observer",
    }
)

# ---- chart style ----------------------------------------------------------

# 150 DPI is sharp on retina without bloating the committed PNGs.
CHART_DPI: Final[int] = 150
CHART_PALETTE: Final[str] = "Set2"
# The reference line on UI-cost charts.
FRAME_BUDGET_MICROS_60HZ: Final[int] = 16667
SIGNIFICANCE_THRESHOLD: Final[float] = 0.05
# `compare --fail-on-regression` trips only when a metric is significant and slower by more than
# this percent, so a merely noise-significant sub-threshold shift doesn't fail CI.
REGRESSION_THRESHOLD_PCT: Final[float] = 10.0
FOREST_COLOUR_REGRESSION: Final[str] = "#c0392b"  # red: current significantly slower/higher
FOREST_COLOUR_IMPROVEMENT: Final[str] = "#27ae60"  # green: current significantly faster/lower
FOREST_COLOUR_NOT_SIG: Final[str] = "#bdc3c7"  # gray: no significant difference


def dart_command() -> list[str]:
    """The `dart` invocation, honouring the project's `.fvmrc` pin when fvm is available."""
    fvmrc = PROJECT_ROOT / ".fvmrc"
    if fvmrc.exists() and shutil.which("fvm"):
        return ["fvm", "dart"]
    return ["dart"]


def flutter_command() -> list[str]:
    """The `flutter` invocation, honouring the `.fvmrc` pin when fvm is available."""
    fvmrc = PROJECT_ROOT / ".fvmrc"
    if fvmrc.exists() and shutil.which("fvm"):
        return ["fvm", "flutter"]
    return ["flutter"]
