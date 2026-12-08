import 'package:bears_video/core/services/episode_download_repository.dart';
import 'package:bears_video/core/services/episode_history_repository.dart';
import 'package:bears_video/core/services/search_history_repository.dart';
import 'package:bears_video/core/services/video_favorite_repository.dart';
import 'package:bears_video/features/home/home_providers.dart';
import 'package:bears_video/features/player/video_detail_providers.dart';
import 'package:bears_video/features/search/search_providers.dart';
import 'package:bears_video/src/rust/models/recommend_video.dart';
import 'package:bears_video/tv/features/search/tv_search_screen.dart';
import 'package:bears_video/tv/features/shell/tv_root_shell.dart';
import 'package:bears_video/tv/features/shell/tv_shell_providers.dart';
import 'package:bears_video/tv/platform/tv_app_platform_controller.dart';
import 'package:bears_video/tv/theme/tv_theme.dart';
import 'package:bears_video/tv/widgets/tv_focusable.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

class _FakeHomeRecommendNotifier extends HomeRecommendNotifier {
  @override
  Future<HomeRecommendData> build() async => const HomeRecommendData(
    banners: [
      BannerItem(
        id: 1,
        name: '星际穿越',
        content: '',
        reqType: 1,
        reqContent: '101',
        realPackageId: '',
      ),
    ],
    videos: [
      HomeVideoSection(
        id: 1,
        name: '热播电影',
        typeId: 1,
        hasMore: true,
        moreReqType: 1,
        moreText: '更多电影',
        vlist: [
          RecommendVodItem(
            vodId: 101,
            vodName: '星际穿越',
            vodPic: '',
            vodRemarks: 'HD',
            typeId: 1,
          ),
        ],
      ),
    ],
  );
}

class _FakeSearchHistoryRepository extends SearchHistoryRepository {
  final List<String> _items = ['流浪地球'];

  @override
  Future<List<String>> getRecent({int limit = 20}) async => [..._items];

  @override
  Future<void> save(String keyword) async {
    _items.remove(keyword);
    _items.insert(0, keyword);
  }

  @override
  Future<void> clear() async => _items.clear();
}

class _FakeEpisodeHistoryRepository extends EpisodeHistoryRepository {
  @override
  Future<List<EpisodeHistory>> getAllHistories() async => const [];

  @override
  Future<EpisodeHistory?> getHistory(int videoId) async => null;

  @override
  Future<void> clearAll() async {}
}

class _FakeFavoriteRepository extends VideoFavoriteRepository {
  @override
  Future<List<VideoFavoriteRecord>> getAll() async => const [];

  @override
  Future<bool> isFavorite(int videoId) async => false;
}

class _FakeDownloadRepository extends EpisodeDownloadRepository {
  @override
  Future<List<EpisodeDownloadRecord>> getAllRecords() async => const [];

  @override
  Future<List<EpisodeDownloadRecord>> getRecordsForVideo(int videoId) async =>
      const [];
}

void main() {
  test('TvAppPlatformController computes clamped episode drawer width', () {
    final controller = TvAppPlatformController();
    expect(controller.episodeDrawerWidth(1280), closeTo(460.8, 0.1));
    expect(controller.episodeDrawerWidth(900), 380.0);
    expect(controller.episodeDrawerWidth(2000), 520.0);
  });

  testWidgets('TvActionButton activates on Android TV remote select & enter keys', (
    tester,
  ) async {
    var count = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTvTheme(),
        shortcuts: {...WidgetsApp.defaultShortcuts, ...tvGlobalShortcuts},
        home: Scaffold(
          body: Center(
            child: TvActionButton(
              label: '立即播放',
              autofocus: true,
              variant: TvButtonVariant.primary,
              onPressed: () => count++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(count, 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(count, 2);

    await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonA);
    await tester.pump();
    expect(count, 3);
  });

  testWidgets('TvRootShell switches channels via D-pad arrow right on top bar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer(
      overrides: [
        homeRecommendProvider.overrideWith(_FakeHomeRecommendNotifier.new),
        searchHistoryRepositoryProvider.overrideWithValue(
          _FakeSearchHistoryRepository(),
        ),
        episodeHistoryRepositoryProvider.overrideWithValue(
          _FakeEpisodeHistoryRepository(),
        ),
        videoFavoriteRepositoryProvider.overrideWithValue(
          _FakeFavoriteRepository(),
        ),
        episodeDownloadRepositoryProvider.overrideWithValue(
          _FakeDownloadRepository(),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildTvTheme(),
          shortcuts: {...WidgetsApp.defaultShortcuts, ...tvGlobalShortcuts},
          home: const TvRootShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(container.read(tvDestinationProvider), TvDestination.home);
    expect(find.text('精选热播'), findsOneWidget);
    expect(find.text('热播电影'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(container.read(tvDestinationProvider), TvDestination.channels);
    expect(container.read(tvSelectedChannelTypeIdProvider), 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(container.read(tvDestinationProvider), TvDestination.channels);
    expect(container.read(tvSelectedChannelTypeIdProvider), 2);
  });

  testWidgets('TvSearchScreen D-pad virtual keyboard inputs and clears text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchHistoryRepositoryProvider.overrideWithValue(
            _FakeSearchHistoryRepository(),
          ),
        ],
        child: MaterialApp(
          theme: buildTvTheme(),
          home: Scaffold(
            body: TvSearchScreen(onRequestRailFocus: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('A'));
    await tester.pump();
    await tester.tap(find.text('1'));
    await tester.pump();
    expect(find.text('A1'), findsOneWidget);

    await tester.tap(find.text('退格'));
    await tester.pump();
    expect(find.text('A1'), findsNothing);
    expect(find.text('A'), findsWidgets);

    await tester.tap(find.text('清空'));
    await tester.pump();
    final textField = tester.widget<TextField>(find.byType(TextField));
    expect(textField.controller?.text, isEmpty);
  });

  testWidgets('TvRootShell renders cleanly on compact 800x360 landscape screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          homeRecommendProvider.overrideWith(_FakeHomeRecommendNotifier.new),
          searchHistoryRepositoryProvider.overrideWithValue(
            _FakeSearchHistoryRepository(),
          ),
          episodeHistoryRepositoryProvider.overrideWithValue(
            _FakeEpisodeHistoryRepository(),
          ),
          videoFavoriteRepositoryProvider.overrideWithValue(
            _FakeFavoriteRepository(),
          ),
          episodeDownloadRepositoryProvider.overrideWithValue(
            _FakeDownloadRepository(),
          ),
        ],
        child: MaterialApp(
          theme: buildTvTheme(),
          shortcuts: {...WidgetsApp.defaultShortcuts, ...tvGlobalShortcuts},
          home: const TvRootShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('推荐'), findsOneWidget);
    expect(find.text('精选热播'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'TvRootShell excludes offstage pages from focus and focuses Home on ArrowDown',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            homeRecommendProvider.overrideWith(_FakeHomeRecommendNotifier.new),
            searchHistoryRepositoryProvider.overrideWithValue(
              _FakeSearchHistoryRepository(),
            ),
            episodeHistoryRepositoryProvider.overrideWithValue(
              _FakeEpisodeHistoryRepository(),
            ),
            videoFavoriteRepositoryProvider.overrideWithValue(
              _FakeFavoriteRepository(),
            ),
            episodeDownloadRepositoryProvider.overrideWithValue(
              _FakeDownloadRepository(),
            ),
          ],
          child: MaterialApp(
            theme: buildTvTheme(),
            shortcuts: {...WidgetsApp.defaultShortcuts, ...tvGlobalShortcuts},
            home: const TvRootShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Move down from top bar ("推荐") into Home content.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();

      final primaryFocus = FocusManager.instance.primaryFocus;
      expect(primaryFocus, isNotNull);
      // Focused node must belong to the active Home scope, never a hidden tab.
      expect(
        primaryFocus!.ancestors.any(
          (node) => node.debugLabel == 'tv-content-home',
        ),
        isTrue,
      );
      expect(
        primaryFocus.ancestors.any(
          (node) =>
              node.debugLabel == 'tv-content-channels' ||
              node.debugLabel == 'tv-content-search' ||
              node.debugLabel == 'tv-content-history',
        ),
        isFalse,
      );
    },
  );

  testWidgets(
    'Switching to Search and pressing ArrowDown focuses input then virtual keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final container = ProviderContainer(
        overrides: [
          homeRecommendProvider.overrideWith(_FakeHomeRecommendNotifier.new),
          searchHistoryRepositoryProvider.overrideWithValue(
            _FakeSearchHistoryRepository(),
          ),
          episodeHistoryRepositoryProvider.overrideWithValue(
            _FakeEpisodeHistoryRepository(),
          ),
          videoFavoriteRepositoryProvider.overrideWithValue(
            _FakeFavoriteRepository(),
          ),
          episodeDownloadRepositoryProvider.overrideWithValue(
            _FakeDownloadRepository(),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildTvTheme(),
            shortcuts: {...WidgetsApp.defaultShortcuts, ...tvGlobalShortcuts},
            home: const TvRootShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to 电影 channel via 1 ArrowRight step, press ArrowDown -> must focus
      // a descendant inside tv-content-channels (never stuck on scope itself).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(container.read(tvDestinationProvider), TvDestination.channels);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final channelFocus = FocusManager.instance.primaryFocus;
      expect(channelFocus, isNotNull);
      expect(channelFocus, isNot(isA<FocusScopeNode>()));
      expect(
        channelFocus!.ancestors.any(
          (node) => node.debugLabel == 'tv-content-channels',
        ),
        isTrue,
      );

      // Press ArrowUp from top of Channels -> returns to active top bar tab (电影).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv-tab-channel_1');

      // Continue to Search utility pill via 6 more ArrowRight steps.
      for (var i = 0; i < 6; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
      }
      expect(container.read(tvDestinationProvider), TvDestination.search);

      // Press ArrowDown -> must focus the search TextField and show focused hint.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv-search-ime');
      expect(find.text('按确认键呼出输入法，按下键使用字母键盘'), findsOneWidget);

      // Press ArrowDown again -> must escape TextField to virtual keyboard 'A'.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv-search-key-A');

      // Press ArrowUp -> returns to TextField, then ArrowUp -> returns to top bar.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv-search-ime');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv-util-search');

      // Navigate back to Home (7 ArrowLeft steps) and verify Home is still focusable.
      for (var i = 0; i < 7; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
      }
      expect(container.read(tvDestinationProvider), TvDestination.home);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.ancestors.any(
          (node) => node.debugLabel == 'tv-content-home',
        ),
        isTrue,
      );
    },
  );
}
