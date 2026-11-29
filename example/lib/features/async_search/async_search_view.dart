import 'package:flutter/widgets.dart';
import 'package:list_smith/list_smith.dart';
import 'package:material_ui/material_ui.dart' show Divider;
import 'package:platform_adaptive_widgets/platform_adaptive_widgets.dart' show PlatformButton;
import 'package:pmvvm/mvvm_builder.widget.dart';

import '/features/core/data/constants/const_theme.dart';
import '/features/core/data/models/demo_item.dart';
import '/features/core/widgets/bool_knob.dart';
import '/features/core/widgets/demo_item_tile.dart';
import '/features/core/widgets/demo_scaffold.dart';
import '/features/core/widgets/demo_search_bar.dart';
import '/features/core/widgets/event_log_panel.dart';
import 'async_search_view_model.dart';

/// `ListSmith.async` with an `AsyncSearch`, its `SearchCachePolicy` switching between Keep and
/// Replace, or a `LocalSearch`. A `ListSmithObserver` streams its events into an `EventLogPanel`, and
/// `ListSmithController.search` and `endSearch` search from code.
class const AsyncSearchView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => MVVM.builder(
    viewModel: AsyncSearchViewModel(),
    viewBuilder: (context, viewModel) => DemoScaffold(
      title: 'Async search',
      hint: 'Scroll, pull or search, and watch the log.',
      controls: [
        ValueListenableBuilder(
          valueListenable: viewModel.shouldFilterLoadedListenable,
          builder: (_, shouldFilterLoaded, _) => Column(
            crossAxisAlignment: .stretch,
            spacing: 8,
            children: [
              BoolKnob(
                label: "Filter what's loaded",
                subtitle: 'Matches the rows already here, with no search request',
                value: shouldFilterLoaded,
                onChanged: (value) => viewModel.onFilterLoadedToggled(value: value),
              ),
              // A filter keeps the list, so this one would do nothing.
              if (!shouldFilterLoaded)
                ValueListenableBuilder(
                  valueListenable: viewModel.shouldKeepCacheListenable,
                  builder: (_, shouldKeepCache, _) => BoolKnob(
                    label: 'Keep list across search',
                    subtitle: 'Clearing a search lands back where you were',
                    value: shouldKeepCache,
                    // Wiring only.
                    // coverage:ignore-start
                    onChanged: (value) => viewModel.onKeepCacheToggled(value: value),
                    // coverage:ignore-end
                  ),
                ),
            ],
          ),
        ),
        ValueListenableBuilder(
          valueListenable: viewModel.shouldInjectFailuresListenable,
          builder: (_, shouldInjectFailures, _) => BoolKnob(
            label: 'Inject failures',
            subtitle: 'Every fetch fails',
            value: shouldInjectFailures,
            onChanged: (value) => viewModel.onInjectFailuresToggled(value: value),
          ),
        ),
        DemoSearchBar(onChanged: viewModel.onQueryChanged),
        Row(
          spacing: 8,
          children: [
            PlatformButton(
              onPressed: viewModel.onLookUpPressed,
              emphasis: .medium,
              child: const Text('Look up ${AsyncSearchViewModel.scannedCode} from code'),
            ),
            PlatformButton(
              onPressed: viewModel.onEndSearchPressed,
              emphasis: .medium,
              child: const Text('End search'),
            ),
          ],
        ),
      ],
      list: ValueListenableBuilder(
        valueListenable: viewModel.shouldFilterLoadedListenable,
        builder: (_, shouldFilterLoaded, _) => ValueListenableBuilder(
          valueListenable: viewModel.shouldKeepCacheListenable,
          builder: (_, shouldKeepCache, _) => ValueListenableBuilder(
            valueListenable: viewModel.queryListenable,
            builder: (_, query, _) => ListSmith.async(
              fetchPage: PageFetcher(viewModel.fetchPage),
              itemIdGetter: (item) => item.id,
              search: shouldFilterLoaded
                  ? LocalSearch<DemoItem>(searchBy: (item, query) => item.matches(query))
                  : AsyncSearch(
                      fetchPage: SearchPageFetcher(viewModel.searchFetchPage),
                      cachePolicy: shouldKeepCache
                          ? const KeepCachePolicy()
                          : const ReplaceCachePolicy(),
                    ),
              observer: viewModel.observer,
              controller: viewModel.controller,
              query: query,
              refresh: const PullToRefresh(indicatorBuilder: ConstTheme.platformRefreshIndicator),
              surfaces: ConstTheme.platformSurfaces,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, item, _) => DemoItemTile(item: item),
            ),
          ),
        ),
      ),
      footer: [EventLogPanel(events: viewModel.eventsListenable, onClear: viewModel.clearLog)],
    ),
  );
}
