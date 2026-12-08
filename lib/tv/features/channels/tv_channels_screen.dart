import 'dart:async';

import 'package:bears_video/common/widgets/app_vector_icon.dart';
import 'package:bears_video/features/home/home_providers.dart';
import 'package:bears_video/src/rust/models/video_list.dart';
import 'package:bears_video/tv/features/player/tv_video_detail_page.dart';
import 'package:bears_video/tv/features/shell/tv_shell_providers.dart';
import 'package:bears_video/tv/theme/tv_theme.dart';
import 'package:bears_video/tv/widgets/tv_channel_catalog.dart';
import 'package:bears_video/tv/widgets/tv_focusable.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

/// TV channel browser with D-pad category bar, expandable multi-dimensional
/// filters (排序/类型/地区/语言/年份), and paginated 10-foot poster grid.
class TvChannelsScreen extends ConsumerStatefulWidget {
  const TvChannelsScreen({super.key, required this.onRequestRailFocus});

  final VoidCallback onRequestRailFocus;

  @override
  ConsumerState<TvChannelsScreen> createState() => _TvChannelsScreenState();
}

class _TvChannelsScreenState extends ConsumerState<TvChannelsScreen> {
  final Map<int, List<int>> _filtersByTypeId = {};
  bool _filtersExpanded = false;

  List<VodListItem> _extraItems = const [];
  int _nextPage = 2;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  Object? _loadMoreError;
  int _requestGeneration = 0;
  int? _lastLoadedTypeId;
  String? _lastFilterSignature;

  TvChannelConfig _channelFor(int typeId) {
    return tvChannelCatalog.firstWhere(
      (channel) => channel.typeId == typeId,
      orElse: () => tvChannelCatalog.first,
    );
  }

  List<int> _selectedFiltersFor(TvChannelConfig channel) {
    return _filtersByTypeId.putIfAbsent(
      channel.typeId,
      () => List<int>.filled(channel.filterGroups.length, 0),
    );
  }

  String _selectedValue(
    TvChannelConfig channel,
    List<int> selected,
    int groupIndex,
  ) {
    if (groupIndex >= channel.filterGroups.length ||
        groupIndex >= selected.length) {
      return '';
    }
    final options = channel.filterGroups[groupIndex].options;
    final optionIndex = selected[groupIndex];
    if (optionIndex < 0 || optionIndex >= options.length) return '';
    final value = options[optionIndex];
    return value == '全部' ? '' : value;
  }

  VideoListRequest _requestForPage(
    TvChannelConfig channel,
    List<int> selected,
    int page,
  ) {
    return VideoListRequest(
      pg: BigInt.from(page),
      tid: BigInt.from(channel.typeId),
      class_: _selectedValue(channel, selected, 1),
      area: _selectedValue(channel, selected, 2),
      lang: _selectedValue(channel, selected, 3),
      year: _selectedValue(channel, selected, 4),
      order: _selectedValue(channel, selected, 0),
      token: '',
    );
  }

  void _resetPagination() {
    _extraItems = const [];
    _nextPage = 2;
    _isLoadingMore = false;
    _hasMore = true;
    _loadMoreError = null;
    _requestGeneration++;
  }

  Future<void> _loadMore(
    TvChannelConfig channel,
    List<int> selected,
    List<VodListItem> baseItems,
  ) async {
    if (_isLoadingMore || !_hasMore) return;
    final generation = _requestGeneration;
    final page = _nextPage;
    setState(() {
      _isLoadingMore = true;
      _loadMoreError = null;
    });
    try {
      final request = _requestForPage(channel, selected, page);
      final nextItems = await ref.read(homeVideoListProvider(request).future);
      if (!mounted || generation != _requestGeneration) return;
      if (nextItems.isEmpty) {
        setState(() => _hasMore = false);
        return;
      }
      final known = {
        for (final item in baseItems) item.vodId,
        for (final item in _extraItems) item.vodId,
      };
      final unique = nextItems.where((item) => known.add(item.vodId)).toList();
      setState(() {
        _extraItems = [..._extraItems, ...unique];
        _nextPage = page + 1;
        if (unique.isEmpty) _hasMore = false;
      });
    } catch (error) {
      if (mounted && generation == _requestGeneration) {
        setState(() => _loadMoreError = error);
      }
    } finally {
      if (mounted && generation == _requestGeneration) {
        setState(() => _isLoadingMore = false);
      }
    }
  }

  Future<void> _openVideo(int videoId) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TvVideoDetailPage(videoId: videoId),
      ),
    );
    if (!mounted) return;
    ref.read(tvLibraryRefreshTickProvider.notifier).state++;
  }

  @override
  Widget build(BuildContext context) {
    final activeTypeId = ref.watch(tvSelectedChannelTypeIdProvider);
    final channel = _channelFor(activeTypeId);
    final selected = _selectedFiltersFor(channel);
    final signature = '${channel.typeId}:${selected.join(",")}';
    if (_lastLoadedTypeId != channel.typeId ||
        _lastFilterSignature != signature) {
      _lastLoadedTypeId = channel.typeId;
      _lastFilterSignature = signature;
      _resetPagination();
    }

    final firstRequest = _requestForPage(channel, selected, 1);
    final firstPageAsync = ref.watch(homeVideoListProvider(firstRequest));

    final activeFilterLabels = <String>[
      for (var i = 0; i < channel.filterGroups.length; i++)
        if (selected[i] != 0) channel.filterGroups[i].options[selected[i]],
    ];

    final viewportWidth = MediaQuery.sizeOf(context).width;
    final hPad = viewportWidth < 980 ? 20.0 : 36.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 16, hPad, 10),
          child: Row(
            children: [
              Container(
                width: 4,
                height: 20,
                decoration: BoxDecoration(
                  color: TvColors.primary,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                channel.label,
                style: const TextStyle(
                  fontSize: 22,
                  color: TvColors.textPrimary,
                ),
              ),
              if (activeFilterLabels.isNotEmpty) ...[
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    activeFilterLabels.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      color: TvColors.primary,
                    ),
                  ),
                ),
              ] else
                const Spacer(),
              const SizedBox(width: 12),
              TvActionButton(
                label: _filtersExpanded
                    ? '收起筛选'
                    : activeFilterLabels.isEmpty
                    ? '筛选条件'
                    : '筛选 (${activeFilterLabels.length})',
                icon: _filtersExpanded
                    ? AppVectorIcons.x
                    : AppVectorIcons.chevronDown,
                variant: activeFilterLabels.isEmpty
                    ? TvButtonVariant.subtle
                    : TvButtonVariant.secondary,
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                onPressed: () {
                  setState(() => _filtersExpanded = !_filtersExpanded);
                },
              ),
            ],
          ),
        ),
        if (_filtersExpanded)
          Container(
            margin: EdgeInsets.fromLTRB(hPad, 0, hPad, 12),
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
            decoration: BoxDecoration(
              color: TvColors.rail,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: TvColors.borderSubtle),
            ),
            child: Column(
              children: [
                for (var g = 0; g < channel.filterGroups.length; g++) ...[
                  Row(
                    children: [
                      SizedBox(
                        width: 54,
                        child: Text(
                          channel.filterGroups[g].label,
                          style: const TextStyle(
                            fontSize: 14,
                            color: TvColors.textMuted,
                          ),
                        ),
                      ),
                      Expanded(
                        child: SizedBox(
                          height: 40,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: channel.filterGroups[g].options.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 8),
                            itemBuilder: (context, optIndex) {
                              final option =
                                  channel.filterGroups[g].options[optIndex];
                              return TvChoiceChip(
                                label: option,
                                height: 36,
                                selected: selected[g] == optIndex,
                                onPressed: () {
                                  if (selected[g] == optIndex) return;
                                  setState(() {
                                    final next = [...selected];
                                    next[g] = optIndex;
                                    _filtersByTypeId[channel.typeId] = next;
                                  });
                                },
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (g != channel.filterGroups.length - 1)
                    const SizedBox(height: 10),
                ],
              ],
            ),
          ),
        Expanded(
          child: firstPageAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    '频道内容加载失败',
                    style: TextStyle(fontSize: 20, color: TvColors.textPrimary),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '$error',
                    style: const TextStyle(
                      fontSize: 14,
                      color: TvColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 18),
                  TvActionButton(
                    label: '重试',
                    variant: TvButtonVariant.primary,
                    onPressed: () =>
                        ref.invalidate(homeVideoListProvider(firstRequest)),
                  ),
                ],
              ),
            ),
            data: (baseItems) {
              final allItems = [...baseItems, ..._extraItems];
              if (allItems.isEmpty) {
                return const Center(
                  child: Text(
                    '该筛选条件下暂无内容',
                    style: TextStyle(
                      fontSize: 18,
                      color: TvColors.textSecondary,
                    ),
                  ),
                );
              }
              return LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final columns = width >= 1220
                      ? 6
                      : width >= 920
                      ? 5
                      : width >= 620
                      ? 4
                      : 3;
                  return CustomScrollView(
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 20),
                        sliver: SliverGrid(
                          delegate: SliverChildBuilderDelegate((context, idx) {
                            final item = allItems[idx];
                            final nearBottom = idx >= allItems.length - columns;
                            return TvPosterCard(
                              title: item.vodName,
                              posterUrl: item.vodPic,
                              remarks: item.vodRemarks,
                              onFocusChange: (focused) {
                                if (focused && nearBottom && _hasMore) {
                                  unawaited(
                                    _loadMore(channel, selected, baseItems),
                                  );
                                }
                              },
                              onPressed: () =>
                                  _openVideo(item.vodId.toInt()),
                            );
                          }, childCount: allItems.length),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                mainAxisSpacing: 22,
                                crossAxisSpacing: 20,
                                childAspectRatio: 0.62,
                              ),
                        ),
                      ),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 32),
                        sliver: SliverToBoxAdapter(
                          child: Center(
                            child: _isLoadingMore
                                ? const Padding(
                                    padding: EdgeInsets.all(14),
                                    child: CircularProgressIndicator(),
                                  )
                                : _loadMoreError != null
                                ? TvActionButton(
                                    label: '加载更多失败，点击重试',
                                    variant: TvButtonVariant.secondary,
                                    onPressed: () =>
                                        _loadMore(channel, selected, baseItems),
                                  )
                                : _hasMore
                                ? TvActionButton(
                                    label: '加载更多',
                                    variant: TvButtonVariant.subtle,
                                    onPressed: () =>
                                        _loadMore(channel, selected, baseItems),
                                  )
                                : const Text(
                                    '已展示全部内容',
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: TvColors.textMuted,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
