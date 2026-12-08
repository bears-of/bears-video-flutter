import 'dart:async';
import 'dart:convert';

import 'package:bears_video/common/widgets/app_vector_icon.dart';
import 'package:bears_video/core/services/episode_history_repository.dart';
import 'package:bears_video/features/download/download_manager_provider.dart';
import 'package:bears_video/features/player/video_detail_providers.dart';
import 'package:bears_video/src/rust/models/video_detail.dart';
import 'package:bears_video/tv/features/player/tv_full_screen_player_page.dart';
import 'package:bears_video/tv/features/shell/tv_shell_providers.dart';
import 'package:bears_video/tv/theme/tv_theme.dart';
import 'package:bears_video/tv/widgets/tv_focusable.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

const _tvEpisodesPerPage = 40;

String _stripHtmlTags(String raw) {
  return raw
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// Dedicated 10-foot TV Video Detail page:
/// Atmospheric backdrop + poster + metadata + primary "立即播放 / 继续播放" CTA
/// + favorite/download controls + source chips + paginated episode D-pad grid.
/// Selecting Play or any episode launches directly into TvFullScreenPlayerPage.
class TvVideoDetailPage extends ConsumerStatefulWidget {
  const TvVideoDetailPage({super.key, required this.videoId});

  final int videoId;

  @override
  ConsumerState<TvVideoDetailPage> createState() => _TvVideoDetailPageState();
}

class _TvVideoDetailPageState extends ConsumerState<TvVideoDetailPage> {
  int _episodePageIndex = 0;
  EpisodeHistory? _history;
  bool _synopsisExpanded = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadHistory());
  }

  Future<void> _loadHistory() async {
    try {
      final history = await ref
          .read(episodeHistoryRepositoryProvider)
          .getHistory(widget.videoId);
      if (mounted) setState(() => _history = history);
    } catch (_) {}
  }

  Future<void> _launchPlayer(FrontendVideoDetail detail) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TvFullScreenPlayerPage(
          videoId: widget.videoId,
          initialTitle: detail.videoInfo.vodInfo.vodName,
        ),
      ),
    );
    if (!mounted) return;
    await _loadHistory();
    ref.read(tvLibraryRefreshTickProvider.notifier).state++;
  }

  Future<void> _toggleFavorite(FrontendVideoDetail detail) async {
    try {
      final saved = await ref
          .read(videoFavoriteProvider(widget.videoId).notifier)
          .toggle(detail);
      ref.read(tvLibraryRefreshTickProvider.notifier).state++;
      if (mounted) {
        showTvNotice(context, saved ? '已加入我的收藏' : '已取消收藏');
      }
    } catch (error) {
      if (mounted) showTvNotice(context, '收藏操作失败：$error');
    }
  }

  void _toggleCurrentEpisodeDownload(
    FrontendVideoDetail detail,
    int sourceIndex,
    int episodeIndex,
    DownloadTaskState? activeTask,
    bool isDownloaded,
  ) {
    if (sourceIndex < 0 || sourceIndex >= detail.playSources.length) return;
    final playSource = detail.playSources[sourceIndex];
    if (episodeIndex < 0 || episodeIndex >= playSource.episodes.length) return;
    final key = (
      videoId: widget.videoId,
      sourceName: playSource.name,
      episodeIndex: episodeIndex,
    );

    if (activeTask?.status == DownloadTaskStatus.downloading) {
      ref.read(downloadManagerProvider.notifier).cancelDownload(key);
      showTvNotice(context, '已取消当前剧集下载');
      return;
    }
    if (isDownloaded) {
      showTvNotice(context, '当前剧集已离线缓存，播放时自动优先使用本地文件');
      return;
    }

    final info = detail.videoInfo.vodInfo;
    unawaited(
      ref
          .read(downloadManagerProvider.notifier)
          .startDownload(
            videoId: widget.videoId,
            videoTitle: info.vodName,
            videoPoster: info.vodPicSlide.isNotEmpty
                ? info.vodPicSlide
                : info.vodPic,
            videoDetailJson: jsonEncode(detail.toJson()),
            playSource: playSource,
            episodeIndex: episodeIndex,
          ),
    );
    showTvNotice(
      context,
      '已开始缓存 ${playSource.episodes[episodeIndex].label}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(videoDetailProvider(widget.videoId));
    final selection = ref.watch(episodeSelectionProvider(widget.videoId));
    final favoriteAsync = ref.watch(videoFavoriteProvider(widget.videoId));
    final downloadTasks = ref.watch(downloadManagerProvider);

    return Scaffold(
      backgroundColor: TvColors.canvas,
      body: detailAsync.when(
        loading: () => const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text(
                '正在获取影片信息...',
                style: TextStyle(fontSize: 16, color: TvColors.textSecondary),
              ),
            ],
          ),
        ),
        error: (error, _) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const AppVectorIcon(
                  AppVectorIcons.circleAlert,
                  size: 46,
                  color: TvColors.danger,
                ),
                const SizedBox(height: 16),
                const Text(
                  '影片详情加载失败',
                  style: TextStyle(fontSize: 22, color: TvColors.textPrimary),
                ),
                const SizedBox(height: 8),
                Text(
                  '$error',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 15,
                    color: TvColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    TvActionButton(
                      label: '返回',
                      variant: TvButtonVariant.secondary,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 14),
                    TvActionButton(
                      label: '重新加载',
                      variant: TvButtonVariant.primary,
                      autofocus: true,
                      onPressed: () => ref
                          .read(videoDetailProvider(widget.videoId).notifier)
                          .refresh(widget.videoId),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        data: (detail) {
          final info = detail.videoInfo.vodInfo;
          final sources = detail.playSources;
          final safeSourceIndex = sources.isEmpty
              ? 0
              : selection.sourceIndex.clamp(0, sources.length - 1);
          final currentSource = sources.isEmpty
              ? null
              : sources[safeSourceIndex];
          final episodes = currentSource?.episodes ?? const [];
          final safeEpisodeIndex = episodes.isEmpty
              ? 0
              : selection.episodeIndex.clamp(0, episodes.length - 1);
          final currentEpisodeLabel = episodes.isEmpty
              ? ''
              : episodes[safeEpisodeIndex].label;

          final pageCount = episodes.isEmpty
              ? 1
              : (episodes.length / _tvEpisodesPerPage).ceil();
          final safePageIndex = _episodePageIndex.clamp(0, pageCount - 1);
          final pageStart = safePageIndex * _tvEpisodesPerPage;
          final pageEnd = (pageStart + _tvEpisodesPerPage).clamp(
            0,
            episodes.length,
          );

          final isFavorite = favoriteAsync.valueOrNull ?? false;
          final EpisodeDownloadKey? currentKey = currentSource == null
              ? null
              : (
                  videoId: widget.videoId,
                  sourceName: currentSource.name,
                  episodeIndex: safeEpisodeIndex,
                );
          final activeDownload = currentKey == null
              ? null
              : downloadTasks[currentKey];
          final downloadRecordAsync = currentKey == null
              ? const AsyncValue<dynamic>.data(null)
              : ref.watch(episodeDownloadRecordProvider(currentKey));
          final isDownloaded =
              downloadRecordAsync.valueOrNull != null ||
              activeDownload?.status == DownloadTaskStatus.completed;

          final hasResume =
              _history != null &&
              _history!.watchedPositionMs > 5000 &&
              _history!.sourceIndex == safeSourceIndex &&
              _history!.episodeIndex == safeEpisodeIndex;
          final playLabel = currentEpisodeLabel.isEmpty
              ? '立即播放'
              : hasResume
              ? '继续播放 · $currentEpisodeLabel'
              : '立即播放 · $currentEpisodeLabel';

          final String downloadLabel;
          if (activeDownload?.status == DownloadTaskStatus.downloading) {
            final pct = activeDownload?.progress == null
                ? ''
                : ' ${(activeDownload!.progress! * 100).round()}%';
            downloadLabel = '下载中$pct（取消）';
          } else if (isDownloaded) {
            downloadLabel = '当前集已缓存';
          } else {
            downloadLabel = '缓存当前集';
          }

          final backdropUrl = info.vodPicSlide.isNotEmpty
              ? info.vodPicSlide
              : info.vodPic;
          final posterUrl = info.vodPic.isNotEmpty
              ? info.vodPic
              : info.vodPicSlide;
          final synopsis = _stripHtmlTags(
            info.vodContent.isNotEmpty ? info.vodContent : info.vodBlurb,
          );
          final score = info.vodDoubanScore.isNotEmpty &&
                  info.vodDoubanScore != '0.0'
              ? info.vodDoubanScore
              : (info.vodScore.isNotEmpty && info.vodScore != '0.0'
                    ? info.vodScore
                    : '');
          final metaChips = <String>[
            if (info.vodYear.isNotEmpty) info.vodYear,
            if (info.vodArea.isNotEmpty) info.vodArea,
            if (info.vodClass.isNotEmpty) info.vodClass,
            if (info.vodRemarks.isNotEmpty) info.vodRemarks,
          ];

          final viewport = MediaQuery.sizeOf(context);
          final compact = viewport.height < 520 || viewport.width < 980;
          final hPad = compact ? 24.0 : 48.0;

          return Stack(
            fit: StackFit.expand,
            children: [
              if (backdropUrl.isNotEmpty)
                Positioned.fill(
                  child: Opacity(
                    opacity: 0.24,
                    child: CachedNetworkImage(
                      imageUrl: backdropUrl,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0.0, 0.45, 1.0],
                      colors: [
                        Color(0xBA121318),
                        Color(0xEB121318),
                        Color(0xFF121318),
                      ],
                    ),
                  ),
                ),
              ),
              CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      hPad,
                      compact ? 18 : 28,
                      hPad,
                      compact ? 16 : 24,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              TvActionButton(
                                label: '返回',
                                icon: AppVectorIcons.chevronLeft,
                                variant: TvButtonVariant.subtle,
                                height: 38,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                                onPressed: () => Navigator.of(context).pop(),
                              ),
                              const Spacer(),
                              if (currentSource != null)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: TvColors.surface,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: TvColors.borderSubtle,
                                    ),
                                  ),
                                  child: Text(
                                    '当前线路：${currentSource.name}',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: TvColors.textSecondary,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          SizedBox(height: compact ? 14 : 24),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: compact ? 148 : 206,
                                height: compact ? 206 : 288,
                                decoration: BoxDecoration(
                                  color: TvColors.surface,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: TvColors.border,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: posterUrl.isNotEmpty
                                    ? CachedNetworkImage(
                                        imageUrl: posterUrl,
                                        fit: BoxFit.cover,
                                        errorWidget: (_, _, _) =>
                                            const Center(
                                              child: AppVectorIcon(
                                                AppVectorIcons.film,
                                                size: 38,
                                                color: TvColors.textMuted,
                                              ),
                                            ),
                                      )
                                    : const Center(
                                        child: AppVectorIcon(
                                          AppVectorIcons.film,
                                          size: 38,
                                          color: TvColors.textMuted,
                                        ),
                                      ),
                              ),
                              SizedBox(width: compact ? 20 : 32),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            info.vodName,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: compact ? 24 : 32,
                                              height: 1.2,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                        if (score.isNotEmpty) ...[
                                          const SizedBox(width: 14),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: TvColors.accent.withValues(
                                                alpha: 0.16,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                              border: Border.all(
                                                color: TvColors.accent
                                                    .withValues(alpha: 0.7),
                                              ),
                                            ),
                                            child: Text(
                                              '$score 分',
                                              style: const TextStyle(
                                                fontSize: 15,
                                                color: TvColors.accent,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    if (metaChips.isNotEmpty) ...[
                                      const SizedBox(height: 12),
                                      Wrap(
                                        spacing: 10,
                                        runSpacing: 8,
                                        children: [
                                          for (final meta in metaChips)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 10,
                                                    vertical: 4,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: TvColors.surface,
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                                border: Border.all(
                                                  color: TvColors.borderSubtle,
                                                ),
                                              ),
                                              child: Text(
                                                meta,
                                                style: const TextStyle(
                                                  fontSize: 14,
                                                  color: TvColors.textSecondary,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                    if (info.vodDirector.isNotEmpty ||
                                        info.vodActor.isNotEmpty) ...[
                                      const SizedBox(height: 14),
                                      Text(
                                        [
                                          if (info.vodDirector.isNotEmpty)
                                            '导演：${info.vodDirector}',
                                          if (info.vodActor.isNotEmpty)
                                            '主演：${info.vodActor}',
                                        ].join('   ·   '),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 15,
                                          color: TvColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                    if (synopsis.isNotEmpty) ...[
                                      const SizedBox(height: 12),
                                      Text(
                                        synopsis,
                                        maxLines: _synopsisExpanded ? 12 : 3,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 15,
                                          height: 1.55,
                                          color: TvColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                    const SizedBox(height: 22),
                                    Wrap(
                                      spacing: 14,
                                      runSpacing: 12,
                                      children: [
                                        TvActionButton(
                                          label: playLabel,
                                          icon: AppVectorIcons.play,
                                          variant: TvButtonVariant.primary,
                                          autofocus: true,
                                          height: 52,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 26,
                                          ),
                                          onPressed: episodes.isEmpty
                                              ? null
                                              : () => _launchPlayer(detail),
                                        ),
                                        TvActionButton(
                                          label: isFavorite ? '已收藏' : '收藏',
                                          icon: AppVectorIcons.star,
                                          variant: isFavorite
                                              ? TvButtonVariant.secondary
                                              : TvButtonVariant.subtle,
                                          height: 52,
                                          onPressed: () =>
                                              _toggleFavorite(detail),
                                        ),
                                        TvActionButton(
                                          label: downloadLabel,
                                          icon: isDownloaded
                                              ? AppVectorIcons.circleCheck
                                              : AppVectorIcons.library,
                                          variant: TvButtonVariant.subtle,
                                          height: 52,
                                          onPressed: episodes.isEmpty
                                              ? null
                                              : () =>
                                                    _toggleCurrentEpisodeDownload(
                                                      detail,
                                                      safeSourceIndex,
                                                      safeEpisodeIndex,
                                                      activeDownload,
                                                      isDownloaded,
                                                    ),
                                        ),
                                        if (synopsis.length > 90)
                                          TvActionButton(
                                            label: _synopsisExpanded
                                                ? '收起简介'
                                                : '完整简介',
                                            icon: AppVectorIcons.info,
                                            variant: TvButtonVariant.subtle,
                                            height: 52,
                                            onPressed: () {
                                              setState(
                                                () => _synopsisExpanded =
                                                    !_synopsisExpanded,
                                              );
                                            },
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (sources.isNotEmpty)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 16),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '播放线路',
                              style: TextStyle(
                                fontSize: 19,
                                color: TvColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              height: 44,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: sources.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(width: 10),
                                itemBuilder: (context, idx) {
                                  final source = sources[idx];
                                  return TvChoiceChip(
                                    label: source.name,
                                    trailingBadge: '${source.episodes.length}集',
                                    selected: idx == safeSourceIndex,
                                    onPressed: () {
                                      ref
                                          .read(
                                            episodeSelectionProvider(
                                              widget.videoId,
                                            ).notifier,
                                          )
                                          .selectSource(idx);
                                      setState(() => _episodePageIndex = 0);
                                    },
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (episodes.isNotEmpty)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(hPad, 6, hPad, 14),
                      sliver: SliverToBoxAdapter(
                        child: Row(
                          children: [
                            Text(
                              '选集（共 ${episodes.length} 集）',
                              style: const TextStyle(
                                fontSize: 19,
                                color: TvColors.textPrimary,
                              ),
                            ),
                            const SizedBox(width: 18),
                            if (pageCount > 1)
                              Expanded(
                                child: SizedBox(
                                  height: 38,
                                  child: ListView.separated(
                                    scrollDirection: Axis.horizontal,
                                    itemCount: pageCount,
                                    separatorBuilder: (_, _) =>
                                        const SizedBox(width: 8),
                                    itemBuilder: (context, pIdx) {
                                      final start =
                                          pIdx * _tvEpisodesPerPage + 1;
                                      final end =
                                          ((pIdx + 1) * _tvEpisodesPerPage)
                                              .clamp(1, episodes.length);
                                      return TvChoiceChip(
                                        label: '$start-$end',
                                        height: 36,
                                        selected: pIdx == safePageIndex,
                                        onPressed: () {
                                          setState(
                                            () => _episodePageIndex = pIdx,
                                          );
                                        },
                                      );
                                    },
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (episodes.isNotEmpty)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 40),
                      sliver: SliverGrid(
                        delegate: SliverChildBuilderDelegate((context, idx) {
                          final epIndex = pageStart + idx;
                          final episode = episodes[epIndex];
                          final isSelected = epIndex == safeEpisodeIndex;
                          return TvChoiceChip(
                            label: episode.label,
                            selected: isSelected,
                            leadingIcon: isSelected
                                ? AppVectorIcons.play
                                : null,
                            height: 46,
                            onPressed: () {
                              ref
                                  .read(
                                    episodeSelectionProvider(
                                      widget.videoId,
                                    ).notifier,
                                  )
                                  .select(
                                    sourceIndex: safeSourceIndex,
                                    episodeIndex: epIndex,
                                  );
                              unawaited(_launchPlayer(detail));
                            },
                          );
                        }, childCount: pageEnd - pageStart),
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 168,
                              mainAxisSpacing: 12,
                              crossAxisSpacing: 12,
                              mainAxisExtent: 46,
                            ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
