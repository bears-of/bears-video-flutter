import 'package:bears_video/core/services/episode_download_repository.dart';
import 'package:bears_video/core/services/episode_history_repository.dart';
import 'package:bears_video/core/services/video_favorite_repository.dart';
import 'package:bears_video/features/player/video_detail_providers.dart';
import 'package:bears_video/tv/widgets/tv_channel_catalog.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

enum TvDestination { home, channels, search, history, favorites, downloads }

final tvDestinationProvider = StateProvider<TvDestination>(
  (ref) => TvDestination.home,
);

final tvSelectedChannelTypeIdProvider = StateProvider<int>(
  (ref) => tvChannelCatalog.first.typeId,
);

final tvLibraryRefreshTickProvider = StateProvider<int>((ref) => 0);

final tvWatchHistoryListProvider = FutureProvider<List<EpisodeHistory>>((ref) {
  ref.watch(tvLibraryRefreshTickProvider);
  return ref.watch(episodeHistoryRepositoryProvider).getAllHistories();
});

final tvFavoriteListProvider = FutureProvider<List<VideoFavoriteRecord>>((ref) {
  ref.watch(tvLibraryRefreshTickProvider);
  return ref.watch(videoFavoriteRepositoryProvider).getAll();
});

final tvDownloadRecordListProvider =
    FutureProvider<List<EpisodeDownloadRecord>>((ref) {
      ref.watch(tvLibraryRefreshTickProvider);
      return ref.watch(episodeDownloadRepositoryProvider).getAllRecords();
    });
