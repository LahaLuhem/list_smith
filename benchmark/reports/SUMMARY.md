# Benchmark results

Captured **2026-11-05** against `2.2.0, 2.0.1` at `7c8093b, 9f468de, 0205ecc` on Dart SDK 3.14.0, 3.13.7, UI scenarios on Android, iOS. N=10 iterations.

> Per-device measurements, reflecting each device's CPU, GPU, GC, OS scheduler and thermal state. Yours WILL differ, so capture your own baseline before measuring a delta.

## Observer on the critical path: a slow observer blocks rendering

The headline finding. list_smith invokes your observer *synchronously* on the page-load path, so a slow callback lands almost fully on the critical path. `slow_observer` blocks for a set delay on each callback and measures render latency across a sweep of delays: latency tracks the delay ~1:1 on top of a fixed baseline render, so a 50 ms observer pushes ~20 ms to ~70 ms on Android and ~17 ms to ~67 ms on iOS. Keep observer callbacks cheap and do heavy work elsewhere.

| Platform | Observer delay (ms) | Median render latency (ms) | Render minus observer (ms) | N |
|---|---:|---:|---:|---:|
| Android | 0 | 18.2 | 18.2 | 10 |
| Android | 25 | 54.1 | 29.1 | 10 |
| Android | 50 | 70.4 | 20.4 | 10 |
| Android | 100 | 127.9 | 27.9 | 10 |
| iOS | 0 | 17.9 | 17.9 | 10 |
| iOS | 25 | 50.7 | 25.7 | 10 |
| iOS | 50 | 67.0 | 17.0 | 10 |
| iOS | 100 | 117.7 | 17.7 | 10 |


![Render latency vs observer delay](observer_latency.png)

## Sync-search filter cost vs list size

From the `sync_search_scaling` micro (AOT, `benchmark_harness`). `SyncListView` re-runs `resolveSyncSearch` synchronously on every committed query, so this is that cost as the in-memory list grows, under a naive case-insensitive `contains`. Where the median crosses the frame budget is the practical ceiling for that predicate.

| List size | N | Median (us) | IQR (us) | Median (ms) |
|---:|---:|---:|---:|---:|
| 1,000 | 10 | 401.23 | 0.773 | 0.40 |
| 10,000 | 10 | 4,251 | 5.92 | 4.25 |
| 100,000 | 10 | 44,944 | 165.31 | 44.94 |


![Sync-search scaling](sync_search_scaling.png)

## Sync grouping (bucketing) cost vs list size

From the `bucket_by_group_scaling` micro (AOT, `benchmark_harness`). Sync grouping reorders the filtered items into contiguous sections on every committed query, so this is that cost as the list grows, over fully interleaved input for worst-case reordering. It stacks on the search-filter cost above when a list does both.

| List size | N | Median (us) | IQR (us) | Median (ms) |
|---:|---:|---:|---:|---:|
| 1,000 | 10 | 241.52 | 1.57 | 0.24 |
| 10,000 | 10 | 2,459 | 8.19 | 2.46 |
| 100,000 | 10 | 26,579 | 77.08 | 26.58 |


![Sync grouping scaling](bucket_by_group_scaling.png)

## Overlap de-dup cost vs loaded list size

From the `dedup_scaling` micro (AOT, `benchmark_harness`). The async list de-dups overlapping pages by id as a computed view over the paging state, re-walking every loaded item on each change so the stored pages stay raw and the end policy can't read an all-duplicate page as the end. Measured at its worst case: no actual overlap, so nothing collapses and every item is retained. Off the scroll path, since it runs per page-load rather than per frame. Sub-millisecond for a few thousand loaded items and climbing from there, past the frame budget at tens of thousands in one live list.

| Loaded items | N | Median (us) | IQR (us) | Median (ms) |
|---:|---:|---:|---:|---:|
| 1,000 | 10 | 307.74 | 11.90 | 0.31 |
| 10,000 | 10 | 3,485 | 376.22 | 3.49 |
| 100,000 | 10 | 41,467 | 4,815 | 41.47 |


![De-dup scaling](dedup_scaling.png)

## Per-page bookkeeping

Confirms the bookkeeping costs ~nothing. `observer_dispatch` is one no-op observer callback, the null-check plus virtual call made on each page fetch. `wrapping_overhead` is the end-policy check before each page, rebuilding the page-item-counts as loaded pages grow. Any real fetch dwarfs both.

| Micro | Metric | Median (us) |
|---|---|---:|
| `observer_dispatch` | us / dispatch | 0.011 |
| `wrapping_overhead` (1 page) | us / key | 0.167 |
| `wrapping_overhead` (10 pages) | us / key | 0.166 |
| `wrapping_overhead` (100 pages) | us / key | 0.166 |

## UI scenarios: per-frame build cost

From the profile-mode `integration_test` scenarios, real frames on one device per platform. `avg`, `worst` and `p99 build` are the UI-thread build cost per frame, which is where list_smith's code runs, and `missed` counts frames over the 16.67ms budget. `isp_scroll` against `bare_listview` (same items and scroll, no list_smith) is the attribution: that small delta is what list_smith adds to a plain list. `sync_scroll` is the same scroll over a `ListSmith.sync` list with ids. `edit_transitions_none` makes the same edits as `_size`, `_fade` and `_slide` with no transition, so the gap is what animating them adds. `_size_scrolled` makes `_size`'s edits just above the screen, where the rows on it are held still.

| Scenario | Platform | Frames | Avg build (ms) | Worst build (ms) | p99 build (ms) | Missed |
|---|---|---:|---:|---:|---:|---:|
| `async_search` | iOS | 1820 | 0.62 | 5.77 | 3.74 | 0 |
| `bare_listview` | Android | 610 | 1.23 | 5.14 | 2.88 | 0 |
| `bare_listview` | iOS | 610 | 0.71 | 1.43 | 1.33 | 0 |
| `cri_refresh` | Android | 849 | 0.89 | 6.73 | 2.79 | 0 |
| `cri_refresh` | iOS | 849 | 0.34 | 2.11 | 1.42 | 0 |
| `edit_transitions_fade` | Android | 500 | 1.17 | 9.52 | 9.05 | 0 |
| `edit_transitions_fade` | iOS | 500 | 0.29 | 1.86 | 1.67 | 0 |
| `edit_transitions_none` | Android | 500 | 1.06 | 11.90 | 9.32 | 0 |
| `edit_transitions_none` | iOS | 500 | 0.26 | 3.50 | 1.86 | 0 |
| `edit_transitions_size` | Android | 500 | 1.16 | 8.86 | 8.49 | 0 |
| `edit_transitions_size` | iOS | 500 | 0.39 | 1.69 | 1.57 | 0 |
| `edit_transitions_size_scrolled` | Android | 500 | 1.04 | 9.12 | 7.34 | 0 |
| `edit_transitions_size_scrolled` | iOS | 500 | 0.34 | 1.73 | 1.65 | 0 |
| `edit_transitions_slide` | Android | 500 | 1.19 | 9.83 | 8.07 | 0 |
| `edit_transitions_slide` | iOS | 500 | 0.32 | 1.93 | 1.74 | 0 |
| `isp_scroll` | Android | 609 | 1.32 | 6.61 | 3.99 | 0 |
| `isp_scroll` | iOS | 610 | 0.74 | 2.16 | 1.80 | 0 |
| `sync_scroll` | Android | 609 | 1.30 | 4.93 | 3.20 | 0 |
| `sync_scroll` | iOS | 610 | 0.71 | 1.54 | 1.36 | 0 |


![Per-frame build cost](frame_costs.png)

## UI scenarios: per-frame raster cost

The same frames on the raster thread, which draws what the build produced. `missed` counts frames over the same budget. `worst` is usually the 1st captured frame, so it swings between runs.

| Scenario | Platform | Frames | Avg raster (ms) | Worst raster (ms) | p99 raster (ms) | Missed |
|---|---|---:|---:|---:|---:|---:|
| `async_search` | iOS | 1820 | 0.59 | 2.33 | 0.97 | 0 |
| `bare_listview` | Android | 610 | 2.37 | 6.22 | 3.23 | 0 |
| `bare_listview` | iOS | 610 | 0.62 | 1.48 | 1.14 | 0 |
| `cri_refresh` | Android | 849 | 2.43 | 8.73 | 4.20 | 0 |
| `cri_refresh` | iOS | 849 | 0.62 | 56.91 | 0.72 | 1 |
| `edit_transitions_fade` | Android | 500 | 2.71 | 7.09 | 4.43 | 0 |
| `edit_transitions_fade` | iOS | 500 | 0.69 | 28.28 | 0.92 | 1 |
| `edit_transitions_none` | Android | 500 | 2.53 | 5.14 | 3.69 | 0 |
| `edit_transitions_none` | iOS | 500 | 0.61 | 11.32 | 1.08 | 0 |
| `edit_transitions_size` | Android | 500 | 2.67 | 6.30 | 4.47 | 0 |
| `edit_transitions_size` | iOS | 500 | 0.58 | 0.96 | 0.74 | 0 |
| `edit_transitions_size_scrolled` | Android | 500 | 2.48 | 6.77 | 3.62 | 0 |
| `edit_transitions_size_scrolled` | iOS | 500 | 0.59 | 1.03 | 0.76 | 0 |
| `edit_transitions_slide` | Android | 500 | 2.47 | 6.97 | 3.83 | 0 |
| `edit_transitions_slide` | iOS | 500 | 0.60 | 1.76 | 1.15 | 0 |
| `isp_scroll` | Android | 609 | 2.61 | 6.52 | 4.02 | 0 |
| `isp_scroll` | iOS | 610 | 0.60 | 1.48 | 1.12 | 0 |
| `sync_scroll` | Android | 609 | 2.45 | 5.76 | 3.95 | 0 |
| `sync_scroll` | iOS | 610 | 0.61 | 1.25 | 1.06 | 0 |


![Per-frame raster cost](frame_raster_costs.png)
