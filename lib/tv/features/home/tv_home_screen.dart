import 'dart:async';

import 'package:bears_video/common/widgets/app_vector_icon.dart';
import 'package:bears_video/core/services/episode_history_repository.dart';
import 'package:bears_video/features/home/home_providers.dart';
import 'package:bears_video/src/rust/models/recommend_video.dart';
import 'package:bears_video/tv/features/player/tv_video_detail_page.dart';
import 'package:bears_video/tv/features/shell/tv_shell_providers.dart';
import 'package:bears_video/tv/theme/tv_theme.dart';
import 'package:bears_video/tv/widgets/tv_channel_catalog.dart';
import 'package:bears_video/tv/widgets/tv_focusable.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

class _TvSpotlightTileData {
  const _TvSpotlightTileData({
    required this.videoId,
    required this.title,
    required this.imageUrl,
    required this.badge,
    this.badgeIsPink = false,
    this.progress,
  });

  final int videoId;
  final String title;
  final String imageUrl;
  final String badge;
  final bool badgeIsPink;
  final double? progress;
}

/// Bilibili TV (云视听小电视) style Home screen:
/// - Signature split hero row: Left featured carousel + Right 2x2 quick picks /
///   continue-watching grid
/// - Category shelves with pink accent markers & crisp poster cards
class TvHomeScreen extends ConsumerStatefulWidget {
  const TvHomeScreen({super.key, required this.onRequestRailFocus});

  final VoidCallback onRequestRailFocus;

  @override
  ConsumerState<TvHomeScreen> createState() => _TvHomeScreenState();
}

class _TvHomeScreenState extends ConsumerState<TvHomeScreen> {
  int _activeBannerIndex = 0;
  Timer? _bannerAutoTimer;

  @override
  void initState() {
    super.initState();
    _bannerAutoTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (!mounted) return;
      final banners = ref.read(homeRecommendProvider).valueOrNull?.banners;
      if (banners == null || banners.length <= 1) return;
      setState(() {
        _activeBannerIndex = (_activeBannerIndex + 1) % banners.length;
      });
    });
  }

  @override
  void dispose() {
    _bannerAutoTimer?.cancel();
    super.dispose();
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

  void _openChannel(int typeId) {
    final exists = tvChannelCatalog.any((channel) => channel.typeId == typeId);
    if (exists) {
      ref.read(tvSelectedChannelTypeIdProvider.notifier).state = typeId;
    }
    ref.read(tvDestinationProvider.notifier).state = TvDestination.channels;
  }

  List<_TvSpotlightTileData> _buildSpotlightTiles(
    HomeRecommendData data,
    List<EpisodeHistory> histories,
  ) {
    final tiles = <_TvSpotlightTileData>[];
    final usedIds = <int>{};

    for (final h in histories.take(2)) {
      if (usedIds.add(h.videoId)) {
        final progress = h.totalDurationMs > 0
            ? (h.watchedPositionMs / h.totalDurationMs).clamp(0.0, 1.0)
            : null;
        tiles.add(
          _TvSpotlightTileData(
            videoId: h.videoId,
            title: h.videoTitle.isNotEmpty ? h.videoTitle : '继续观看',
            imageUrl: h.videoPoster,
            badge: h.episodeLabel.isNotEmpty ? '续看 ${h.episodeLabel}' : '继续观看',
            badgeIsPink: true,
            progress: progress,
          ),
        );
      }
    }

    for (final section in data.videos) {
      for (final item in section.vlist) {
        if (tiles.length >= 4) break;
        if (usedIds.add(item.vodId)) {
          tiles.add(
            _TvSpotlightTileData(
              videoId: item.vodId,
              title: item.vodName,
              imageUrl: item.vodPic,
              badge: item.vodRemarks.isNotEmpty
                  ? item.vodRemarks
                  : section.name,
            ),
          );
        }
      }
      if (tiles.length >= 4) break;
    }
    return tiles;
  }

  @override
  Widget build(BuildContext context) {
    final recommendAsync = ref.watch(homeRecommendProvider);
    final historyAsync = ref.watch(tvWatchHistoryListProvider);
    final viewport = MediaQuery.sizeOf(context);
    final compact = viewport.width < 980 || viewport.height < 520;
    final hPad = compact ? 20.0 : 36.0;

    return recommendAsync.when(
      loading: () => const _TvHomeLoadingState(),
      error: (error, _) => _TvHomeErrorState(
        error: error,
        onRetry: () => ref.read(homeRecommendProvider.notifier).refresh(),
      ),
      data: (data) {
        final banners = data.banners;
        final safeBannerIndex = banners.isEmpty
            ? 0
            : _activeBannerIndex.clamp(0, banners.length - 1);
        final histories = historyAsync.valueOrNull ?? const <EpisodeHistory>[];
        final spotlightTiles = _buildSpotlightTiles(data, histories);

        return CustomScrollView(
          slivers: [
            if (banners.isNotEmpty)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(hPad, compact ? 14 : 22, hPad, 22),
                sliver: SliverToBoxAdapter(
                  child: _BiliSplitHeroRow(
                    banners: banners,
                    activeIndex: safeBannerIndex,
                    tiles: spotlightTiles,
                    height: compact ? 210 : 292,
                    onSelectBanner: (idx) {
                      if (_activeBannerIndex != idx) {
                        setState(() => _activeBannerIndex = idx);
                      }
                    },
                    onOpenBanner: (banner) {
                      final videoId = int.tryParse(banner.reqContent);
                      if (videoId != null) _openVideo(videoId);
                    },
                    onOpenVideo: _openVideo,
                  ),
                ),
              ),
            if (histories.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.only(bottom: 24),
                sliver: SliverToBoxAdapter(
                  child: _TvContinueWatchingShelf(
                    histories: histories.take(12).toList(),
                    horizontalPadding: hPad,
                    compact: compact,
                    onOpenHistory: (history) => _openVideo(history.videoId),
                    onViewAll: () {
                      ref.read(tvDestinationProvider.notifier).state =
                          TvDestination.history;
                    },
                  ),
                ),
              ),
            for (final section in data.videos)
              if (section.vlist.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.only(bottom: 26),
                  sliver: SliverToBoxAdapter(
                    child: _TvRecommendShelf(
                      section: section,
                      horizontalPadding: hPad,
                      compact: compact,
                      onOpenVideo: _openVideo,
                      onOpenMore: section.hasMore
                          ? () => _openChannel(section.typeId)
                          : null,
                    ),
                  ),
                ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 32),
              sliver: SliverToBoxAdapter(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TvActionButton(
                    label: '换一批 / 刷新推荐',
                    icon: AppVectorIcons.zap,
                    variant: TvButtonVariant.subtle,
                    height: 40,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    onPressed: () {
                      ref.read(homeRecommendProvider.notifier).refresh();
                      ref.read(tvLibraryRefreshTickProvider.notifier).state++;
                    },
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _BiliSplitHeroRow extends StatelessWidget {
  const _BiliSplitHeroRow({
    required this.banners,
    required this.activeIndex,
    required this.tiles,
    required this.height,
    required this.onSelectBanner,
    required this.onOpenBanner,
    required this.onOpenVideo,
  });

  final List<BannerItem> banners;
  final int activeIndex;
  final List<_TvSpotlightTileData> tiles;
  final double height;
  final ValueChanged<int> onSelectBanner;
  final ValueChanged<BannerItem> onOpenBanner;
  final ValueChanged<int> onOpenVideo;

  @override
  Widget build(BuildContext context) {
    final activeBanner = banners[activeIndex];
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 11,
            child: TvFocusable(
              semanticLabel: '主推 ${activeBanner.name}',
              scaleOnFocus: 1.025,
              borderRadius: BorderRadius.circular(14),
              onPressed: () => onOpenBanner(activeBanner),
              builder: (context, focused) {
                return Container(
                  decoration: BoxDecoration(
                    color: TvColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: focused ? TvColors.focus : TvColors.borderSubtle,
                      width: focused ? 2.5 : 1,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedSwitcher(
                        duration: disableAnimations
                            ? Duration.zero
                            : const Duration(milliseconds: 280),
                        child: activeBanner.content.isNotEmpty
                            ? CachedNetworkImage(
                                key: ValueKey(activeBanner.content),
                                imageUrl: activeBanner.content,
                                fit: BoxFit.cover,
                                width: double.infinity,
                                height: double.infinity,
                                errorWidget: (_, _, _) =>
                                    const ColoredBox(color: TvColors.surface),
                              )
                            : const ColoredBox(color: TvColors.surface),
                      ),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            stops: [0.0, 0.52, 1.0],
                            colors: [
                              Color(0xE8101116),
                              Color(0x52101116),
                              Color(0x00101116),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        top: 14,
                        left: 16,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: TvColors.primary,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            '精选热播',
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.15,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 20,
                        right: 20,
                        bottom: 16,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    activeBanner.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: height < 240 ? 20 : 25,
                                      height: 1.2,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      const AppVectorIcon(
                                        AppVectorIcons.play,
                                        size: 14,
                                        color: TvColors.primary,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        focused ? '按确认键立即观看' : '点击或聚焦查看详情',
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: focused
                                              ? TvColors.primary
                                              : TvColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            if (banners.length > 1) ...[
                              const SizedBox(width: 12),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (var i = 0; i < banners.length; i++)
                                    GestureDetector(
                                      onTap: () => onSelectBanner(i),
                                      child: AnimatedContainer(
                                        duration: disableAnimations
                                            ? Duration.zero
                                            : const Duration(milliseconds: 200),
                                        margin: const EdgeInsets.only(left: 5),
                                        width: i == activeIndex ? 18 : 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: i == activeIndex
                                              ? TvColors.primary
                                              : Colors.white38,
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          if (tiles.isNotEmpty) ...[
            const SizedBox(width: 14),
            Expanded(
              flex: 9,
              child: Column(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(
                          child: _BiliHeroMiniCard(
                            tile: tiles[0],
                            onPressed: () => onOpenVideo(tiles[0].videoId),
                          ),
                        ),
                        if (tiles.length > 1) ...[
                          const SizedBox(width: 12),
                          Expanded(
                            child: _BiliHeroMiniCard(
                              tile: tiles[1],
                              onPressed: () => onOpenVideo(tiles[1].videoId),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (tiles.length > 2) ...[
                    const SizedBox(height: 12),
                    Expanded(
                      child: Row(
                        children: [
                          Expanded(
                            child: _BiliHeroMiniCard(
                              tile: tiles[2],
                              onPressed: () => onOpenVideo(tiles[2].videoId),
                            ),
                          ),
                          if (tiles.length > 3) ...[
                            const SizedBox(width: 12),
                            Expanded(
                              child: _BiliHeroMiniCard(
                                tile: tiles[3],
                                onPressed: () => onOpenVideo(tiles[3].videoId),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BiliHeroMiniCard extends StatelessWidget {
  const _BiliHeroMiniCard({required this.tile, required this.onPressed});

  final _TvSpotlightTileData tile;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      semanticLabel: tile.title,
      scaleOnFocus: 1.04,
      borderRadius: BorderRadius.circular(10),
      onPressed: onPressed,
      builder: (context, focused) {
        return Container(
          decoration: BoxDecoration(
            color: TvColors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: focused ? TvColors.focus : TvColors.borderSubtle,
              width: focused ? 2.5 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (tile.imageUrl.isNotEmpty)
                CachedNetworkImage(
                  imageUrl: tile.imageUrl,
                  fit: BoxFit.cover,
                  errorWidget: (_, _, _) =>
                      const ColoredBox(color: TvColors.surface),
                )
              else
                const ColoredBox(color: TvColors.surface),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    stops: [0.0, 0.65, 1.0],
                    colors: [
                      Color(0xEA0E0F14),
                      Color(0x450E0F14),
                      Color(0x000E0F14),
                    ],
                  ),
                ),
              ),
              if (tile.badge.isNotEmpty)
                Positioned(
                  top: 7,
                  left: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: tile.badgeIsPink
                          ? TvColors.primary
                          : const Color(0xB3121318),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      tile.badge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        height: 1.15,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 9,
                right: 9,
                bottom: 8,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tile.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.2,
                        color: Colors.white,
                      ),
                    ),
                    if (tile.progress != null) ...[
                      const SizedBox(height: 5),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: tile.progress!.clamp(0.0, 1.0),
                          minHeight: 3,
                          backgroundColor: Colors.white24,
                          color: TvColors.primary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _BiliSectionHeader extends StatelessWidget {
  const _BiliSectionHeader({
    required this.title,
    required this.horizontalPadding,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final double horizontalPadding;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 18,
            decoration: BoxDecoration(
              color: TvColors.primary,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            title,
            style: const TextStyle(fontSize: 20, color: TvColors.textPrimary),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 14),
            TvActionButton(
              label: actionLabel!,
              icon: AppVectorIcons.chevronRight,
              variant: TvButtonVariant.subtle,
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              onPressed: onAction,
            ),
          ],
        ],
      ),
    );
  }
}

class _TvContinueWatchingShelf extends StatelessWidget {
  const _TvContinueWatchingShelf({
    required this.histories,
    required this.horizontalPadding,
    required this.compact,
    required this.onOpenHistory,
    required this.onViewAll,
  });

  final List<EpisodeHistory> histories;
  final double horizontalPadding;
  final bool compact;
  final ValueChanged<EpisodeHistory> onOpenHistory;
  final VoidCallback onViewAll;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _BiliSectionHeader(
          title: '继续观看',
          horizontalPadding: horizontalPadding,
          actionLabel: '全部历史',
          onAction: onViewAll,
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: compact ? 236 : 276,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(
              horizontal: horizontalPadding,
              vertical: 8,
            ),
            itemCount: histories.length,
            separatorBuilder: (_, _) => const SizedBox(width: 16),
            itemBuilder: (context, index) {
              final item = histories[index];
              final progress = item.totalDurationMs > 0
                  ? (item.watchedPositionMs / item.totalDurationMs).clamp(
                      0.0,
                      1.0,
                    )
                  : null;
              final subtitle = item.episodeLabel.isNotEmpty
                  ? '观看到 ${item.episodeLabel}'
                  : item.sourceName;
              return TvPosterCard(
                width: compact ? 132 : 156,
                title: item.videoTitle.isNotEmpty
                    ? item.videoTitle
                    : '视频 #${item.videoId}',
                posterUrl: item.videoPoster,
                remarks: item.episodeLabel,
                subtitle: subtitle,
                progress: progress,
                onPressed: () => onOpenHistory(item),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _TvRecommendShelf extends StatelessWidget {
  const _TvRecommendShelf({
    required this.section,
    required this.horizontalPadding,
    required this.compact,
    required this.onOpenVideo,
    this.onOpenMore,
  });

  final HomeVideoSection section;
  final double horizontalPadding;
  final bool compact;
  final ValueChanged<int> onOpenVideo;
  final VoidCallback? onOpenMore;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _BiliSectionHeader(
          title: section.name,
          horizontalPadding: horizontalPadding,
          actionLabel: onOpenMore == null
              ? null
              : (section.moreText.isNotEmpty ? section.moreText : '查看更多'),
          onAction: onOpenMore,
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: compact ? 228 : 268,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(
              horizontal: horizontalPadding,
              vertical: 8,
            ),
            itemCount: section.vlist.length,
            separatorBuilder: (_, _) => const SizedBox(width: 16),
            itemBuilder: (context, index) {
              final item = section.vlist[index];
              return TvPosterCard(
                width: compact ? 132 : 156,
                title: item.vodName,
                posterUrl: item.vodPic,
                remarks: item.vodRemarks,
                onPressed: () => onOpenVideo(item.vodId),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _TvHomeLoadingState extends StatelessWidget {
  const _TvHomeLoadingState();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(),
          SizedBox(height: 16),
          Text(
            '正在加载推荐片库...',
            style: TextStyle(fontSize: 16, color: TvColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _TvHomeErrorState extends StatelessWidget {
  const _TvHomeErrorState({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppVectorIcon(
              AppVectorIcons.wifiOff,
              size: 46,
              color: TvColors.textMuted,
            ),
            const SizedBox(height: 16),
            const Text(
              '首页推荐加载失败',
              style: TextStyle(fontSize: 22, color: TvColors.textPrimary),
            ),
            const SizedBox(height: 8),
            Text(
              '$error',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                color: TvColors.textSecondary,
              ),
            ),
            const SizedBox(height: 22),
            TvActionButton(
              label: '重新加载',
              variant: TvButtonVariant.primary,
              autofocus: true,
              onPressed: onRetry,
            ),
          ],
        ),
      ),
    );
  }
}
