import 'package:bears_video/common/widgets/app_vector_icon.dart';
import 'package:bears_video/core/services/episode_download_repository.dart';
import 'package:bears_video/core/services/episode_history_repository.dart';
import 'package:bears_video/core/services/video_favorite_repository.dart';
import 'package:bears_video/features/download/download_formatters.dart';
import 'package:bears_video/features/download/download_manager_provider.dart';
import 'package:bears_video/features/player/video_detail_providers.dart';
import 'package:bears_video/tv/features/player/tv_full_screen_player_page.dart';
import 'package:bears_video/tv/features/player/tv_video_detail_page.dart';
import 'package:bears_video/tv/features/shell/tv_shell_providers.dart';
import 'package:bears_video/tv/theme/tv_theme.dart';
import 'package:bears_video/tv/widgets/tv_focusable.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

String _formatDurationMs(int ms) {
  if (ms <= 0) return '00:00';
  final totalSeconds = ms ~/ 1000;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return hours > 0
      ? '${two(hours)}:${two(minutes)}:${two(seconds)}'
      : '${two(minutes)}:${two(seconds)}';
}

/// TV Watch History screen with resume progress and one-click clear.
class TvHistoryScreen extends ConsumerWidget {
  const TvHistoryScreen({super.key, required this.onRequestRailFocus});

  final VoidCallback onRequestRailFocus;

  Future<void> _openVideo(
    BuildContext context,
    WidgetRef ref,
    EpisodeHistory item,
  ) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TvVideoDetailPage(videoId: item.videoId),
      ),
    );
    ref.read(tvLibraryRefreshTickProvider.notifier).state++;
  }

  Future<void> _clearAll(BuildContext context, WidgetRef ref) async {
    final confirmed = await showTvConfirmDialog(
      context: context,
      title: '清空观看历史',
      message: '清空后将移除所有影片的播放进度记录，确定继续吗？',
      confirmLabel: '确认清空',
      destructive: true,
    );
    if (!confirmed) return;
    await ref.read(episodeHistoryRepositoryProvider).clearAll();
    ref.read(tvLibraryRefreshTickProvider.notifier).state++;
    if (context.mounted) showTvNotice(context, '已清空观看历史');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final historyAsync = ref.watch(tvWatchHistoryListProvider);

    final hPad = MediaQuery.sizeOf(context).width < 980 ? 20.0 : 36.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 18, hPad, 12),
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
              const Text(
                '观看历史',
                style: TextStyle(fontSize: 22, color: TvColors.textPrimary),
              ),
              const Spacer(),
              if ((historyAsync.valueOrNull ?? const []).isNotEmpty)
                TvActionButton(
                  label: '清空历史',
                  icon: AppVectorIcons.trash,
                  variant: TvButtonVariant.subtle,
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  onPressed: () => _clearAll(context, ref),
                ),
            ],
          ),
        ),
        Expanded(
          child: historyAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => Center(
              child: Text(
                '读取观看历史失败：$error',
                style: const TextStyle(
                  fontSize: 16,
                  color: TvColors.textSecondary,
                ),
              ),
            ),
            data: (histories) {
              if (histories.isEmpty) {
                return const _TvLibraryEmptyState(
                  icon: AppVectorIcons.film,
                  title: '暂无观看历史',
                  subtitle: '播放任意影片后会自动记录当前剧集与断点进度',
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
                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(44, 8, 44, 36),
                    itemCount: histories.length,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: 22,
                      crossAxisSpacing: 20,
                      childAspectRatio: 0.60,
                    ),
                    itemBuilder: (context, index) {
                      final item = histories[index];
                      final progress = item.totalDurationMs > 0
                          ? (item.watchedPositionMs / item.totalDurationMs)
                                .clamp(0.0, 1.0)
                          : null;
                      final timeNote = item.watchedPositionMs > 0
                          ? '${item.episodeLabel} · ${_formatDurationMs(item.watchedPositionMs)}'
                          : item.episodeLabel;
                      return TvPosterCard(
                        title: item.videoTitle.isNotEmpty
                            ? item.videoTitle
                            : '视频 #${item.videoId}',
                        posterUrl: item.videoPoster,
                        remarks: item.episodeLabel,
                        subtitle: timeNote,
                        progress: progress,
                        onPressed: () => _openVideo(context, ref, item),
                      );
                    },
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

/// TV Favorites grid screen.
class TvFavoritesScreen extends ConsumerWidget {
  const TvFavoritesScreen({super.key, required this.onRequestRailFocus});

  final VoidCallback onRequestRailFocus;

  Future<void> _openVideo(
    BuildContext context,
    WidgetRef ref,
    VideoFavoriteRecord item,
  ) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TvVideoDetailPage(videoId: item.videoId),
      ),
    );
    ref.read(tvLibraryRefreshTickProvider.notifier).state++;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favoritesAsync = ref.watch(tvFavoriteListProvider);

    final hPad = MediaQuery.sizeOf(context).width < 980 ? 20.0 : 36.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 18, hPad, 12),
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
              const Text(
                '我的收藏',
                style: TextStyle(fontSize: 22, color: TvColors.textPrimary),
              ),
            ],
          ),
        ),
        Expanded(
          child: favoritesAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => Center(
              child: Text(
                '读取收藏失败：$error',
                style: const TextStyle(
                  fontSize: 16,
                  color: TvColors.textSecondary,
                ),
              ),
            ),
            data: (favorites) {
              if (favorites.isEmpty) {
                return const _TvLibraryEmptyState(
                  icon: AppVectorIcons.star,
                  title: '还没有收藏影片',
                  subtitle: '在影片详情页点击「收藏」即可加入此处随时追看',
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
                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(44, 8, 44, 36),
                    itemCount: favorites.length,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: 22,
                      crossAxisSpacing: 20,
                      childAspectRatio: 0.62,
                    ),
                    itemBuilder: (context, index) {
                      final item = favorites[index];
                      return TvPosterCard(
                        title: item.videoTitle.isNotEmpty
                            ? item.videoTitle
                            : '视频 #${item.videoId}',
                        posterUrl: item.videoPoster,
                        onPressed: () => _openVideo(context, ref, item),
                      );
                    },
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

class _TvDownloadedVideoGroup {
  const _TvDownloadedVideoGroup({
    required this.videoId,
    required this.videoTitle,
    required this.videoPoster,
    required this.records,
    required this.totalBytes,
  });

  final int videoId;
  final String videoTitle;
  final String videoPoster;
  final List<EpisodeDownloadRecord> records;
  final int totalBytes;
}

/// TV Offline Downloads screen: shows active download tasks with cancel,
/// and grouped offline-cached videos ready for instant local playback.
class TvDownloadsScreen extends ConsumerWidget {
  const TvDownloadsScreen({super.key, required this.onRequestRailFocus});

  final VoidCallback onRequestRailFocus;

  List<_TvDownloadedVideoGroup> _groupRecords(
    List<EpisodeDownloadRecord> records,
  ) {
    final grouped = <int, List<EpisodeDownloadRecord>>{};
    for (final record in records) {
      grouped.putIfAbsent(record.videoId, () => []).add(record);
    }
    return [
      for (final entry in grouped.entries)
        _TvDownloadedVideoGroup(
          videoId: entry.key,
          videoTitle: entry.value.first.videoTitle,
          videoPoster: entry.value.first.videoPoster,
          records: entry.value
            ..sort((a, b) => a.episodeIndex.compareTo(b.episodeIndex)),
          totalBytes: entry.value.fold(0, (sum, r) => sum + r.fileSizeBytes),
        ),
    ];
  }

  Future<void> _openGroup(
    BuildContext context,
    WidgetRef ref,
    _TvDownloadedVideoGroup group,
  ) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TvDownloadEpisodesPage(
          videoId: group.videoId,
          videoTitle: group.videoTitle,
        ),
      ),
    );
    ref.read(tvLibraryRefreshTickProvider.notifier).state++;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloadsAsync = ref.watch(tvDownloadRecordListProvider);
    final activeTasks = ref
        .watch(downloadManagerProvider)
        .values
        .where((task) => task.status == DownloadTaskStatus.downloading)
        .toList();

    final hPad = MediaQuery.sizeOf(context).width < 980 ? 20.0 : 36.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 18, hPad, 12),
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
              const Text(
                '离线缓存',
                style: TextStyle(fontSize: 22, color: TvColors.textPrimary),
              ),
              const SizedBox(width: 16),
              if (activeTasks.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: TvColors.surfaceSelected,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: TvColors.primary),
                  ),
                  child: Text(
                    '正在下载 ${activeTasks.length} 个任务',
                    style: const TextStyle(
                      fontSize: 13,
                      color: TvColors.textPrimary,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (activeTasks.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(44, 0, 44, 18),
            child: Column(
              children: [
                for (final task in activeTasks) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: TvColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: TvColors.border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${task.key.sourceName} · 第 ${task.key.episodeIndex + 1} 集',
                                style: const TextStyle(
                                  fontSize: 16,
                                  color: TvColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 8),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  value: task.progress,
                                  minHeight: 6,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 18),
                        Text(
                          task.progress == null
                              ? '准备中...'
                              : '${(task.progress! * 100).round()}%',
                          style: const TextStyle(
                            fontSize: 15,
                            color: TvColors.focus,
                          ),
                        ),
                        const SizedBox(width: 14),
                        TvActionButton(
                          label: '取消',
                          variant: TvButtonVariant.danger,
                          height: 38,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          onPressed: () {
                            ref
                                .read(downloadManagerProvider.notifier)
                                .cancelDownload(task.key);
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
              ],
            ),
          ),
        Expanded(
          child: downloadsAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => Center(
              child: Text(
                '读取离线缓存失败：$error',
                style: const TextStyle(
                  fontSize: 16,
                  color: TvColors.textSecondary,
                ),
              ),
            ),
            data: (records) {
              final groups = _groupRecords(records);
              if (groups.isEmpty) {
                return const _TvLibraryEmptyState(
                  icon: AppVectorIcons.library,
                  title: '暂无已缓存剧集',
                  subtitle: '在影片详情页点击「缓存当前集」即可下载剧集供离线播放',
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
                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(44, 8, 44, 36),
                    itemCount: groups.length,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: 22,
                      crossAxisSpacing: 20,
                      childAspectRatio: 0.60,
                    ),
                    itemBuilder: (context, index) {
                      final group = groups[index];
                      return TvPosterCard(
                        title: group.videoTitle.isNotEmpty
                            ? group.videoTitle
                            : '视频 #${group.videoId}',
                        posterUrl: group.videoPoster,
                        remarks: '已缓存 ${group.records.length} 集',
                        subtitle: formatDownloadSize(group.totalBytes),
                        onPressed: () => _openGroup(context, ref, group),
                      );
                    },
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

/// Per-video offline episode management page (play offline or delete cached files).
class TvDownloadEpisodesPage extends ConsumerStatefulWidget {
  const TvDownloadEpisodesPage({
    super.key,
    required this.videoId,
    required this.videoTitle,
  });

  final int videoId;
  final String videoTitle;

  @override
  ConsumerState<TvDownloadEpisodesPage> createState() =>
      _TvDownloadEpisodesPageState();
}

class _TvDownloadEpisodesPageState
    extends ConsumerState<TvDownloadEpisodesPage> {
  List<EpisodeDownloadRecord> _records = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final records = await ref
        .read(episodeDownloadRepositoryProvider)
        .getRecordsForVideo(widget.videoId);
    if (!mounted) return;
    records.sort((a, b) => a.episodeIndex.compareTo(b.episodeIndex));
    setState(() {
      _records = records;
      _loading = false;
    });
  }

  Future<void> _deleteRecord(EpisodeDownloadRecord record) async {
    final confirmed = await showTvConfirmDialog(
      context: context,
      title: '删除离线缓存',
      message: '确定删除「${record.episodeLabel}」的本地缓存文件吗？',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!confirmed) return;
    await ref.read(episodeDownloadRepositoryProvider).deleteRecords([record]);
    ref.read(tvLibraryRefreshTickProvider.notifier).state++;
    if (mounted) {
      showTvNotice(context, '已删除 ${record.episodeLabel}');
      await _load();
    }
  }

  Future<void> _playOffline(EpisodeDownloadRecord record) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TvFullScreenPlayerPage(
          videoId: record.videoId,
          initialTitle: record.videoTitle,
          overrideLocalRecord: record,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: TvColors.canvas,
      body: Padding(
        padding: const EdgeInsets.fromLTRB(48, 32, 48, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                TvActionButton(
                  label: '返回',
                  icon: AppVectorIcons.chevronLeft,
                  variant: TvButtonVariant.subtle,
                  height: 42,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Text(
                    '${widget.videoTitle} · 离线剧集',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 26,
                      color: TvColors.textPrimary,
                    ),
                  ),
                ),
                TvActionButton(
                  label: '影片详情',
                  variant: TvButtonVariant.secondary,
                  height: 42,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            TvVideoDetailPage(videoId: widget.videoId),
                      ),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 24),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _records.isEmpty
                  ? const _TvLibraryEmptyState(
                      icon: AppVectorIcons.library,
                      title: '本地缓存已清空',
                      subtitle: '按返回键回到离线缓存列表',
                    )
                  : ListView.separated(
                      itemCount: _records.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        final record = _records[index];
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 14,
                          ),
                          decoration: BoxDecoration(
                            color: TvColors.surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: TvColors.borderSubtle),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      record.episodeLabel,
                                      style: const TextStyle(
                                        fontSize: 18,
                                        color: TvColors.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '${record.sourceName} · ${formatDownloadSize(record.fileSizeBytes)}',
                                      style: const TextStyle(
                                        fontSize: 14,
                                        color: TvColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              TvActionButton(
                                label: '离线播放',
                                icon: AppVectorIcons.play,
                                variant: TvButtonVariant.primary,
                                autofocus: index == 0,
                                height: 42,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                ),
                                onPressed: () => _playOffline(record),
                              ),
                              const SizedBox(width: 12),
                              TvActionButton(
                                label: '删除',
                                icon: AppVectorIcons.trash,
                                variant: TvButtonVariant.danger,
                                height: 42,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                onPressed: () => _deleteRecord(record),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TvLibraryEmptyState extends StatelessWidget {
  const _TvLibraryEmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final AppVectorIconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppVectorIcon(icon, size: 48, color: TvColors.textMuted),
          const SizedBox(height: 16),
          Text(
            title,
            style: const TextStyle(fontSize: 22, color: TvColors.textPrimary),
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 15, color: TvColors.textSecondary),
          ),
        ],
      ),
    );
  }
}
