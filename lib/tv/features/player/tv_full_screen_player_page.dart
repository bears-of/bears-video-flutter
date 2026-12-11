import 'dart:async';
import 'dart:io';

import 'package:bears_video/common/platform/app_platform_controller.dart';
import 'package:bears_video/common/widgets/app_vector_icon.dart';
import 'package:bears_video/core/services/episode_download_repository.dart';
import 'package:bears_video/core/services/episode_history_repository.dart';
import 'package:bears_video/core/services/m3u8_ad_sanitizer.dart';
import 'package:bears_video/features/player/media_kit_player_controller.dart';
import 'package:bears_video/features/player/video_detail_providers.dart';
import 'package:bears_video/features/svg/bears_svg.dart';
import 'package:bears_video/src/rust/models/danmaku_item.dart';
import 'package:bears_video/src/rust/models/video_detail.dart';
import 'package:bears_video/tv/theme/tv_theme.dart';
import 'package:bears_video/tv/widgets/tv_focusable.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';

const _tvSeekStep = Duration(seconds: 10);
const _tvHudAutoHideDuration = Duration(seconds: 6);
const _tvProgressSaveInterval = Duration(seconds: 5);
const _tvSpeedOptions = <double>[0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

enum _TvPlayerDrawerTab { episodes, speed }

String _formatTvClock(Duration duration) {
  final totalSeconds = duration.inSeconds.clamp(0, 86400 * 10);
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  String two(int value) => value.toString().padLeft(2, '0');
  return hours > 0
      ? '${two(hours)}:${two(minutes)}:${two(seconds)}'
      : '${two(minutes)}:${two(seconds)}';
}

/// Full-screen Android TV remote-first video player.
///
/// Remote controls:
/// - Left / Right / Rewind / FastForward: seek -10s / +10s with live preview HUD
/// - Center / Enter / PlayPause / Space: toggle play/pause when HUD is hidden
/// - Up / Down / Menu / Info: reveal interactive HUD (Play, Next/Prev, Episodes, Speed, Danmaku)
/// - Back: close drawer -> hide HUD -> double-back within 2s to exit player
class TvFullScreenPlayerPage extends ConsumerStatefulWidget {
  const TvFullScreenPlayerPage({
    super.key,
    required this.videoId,
    this.initialTitle = '',
    this.overrideLocalRecord,
  });

  final int videoId;
  final String initialTitle;
  final EpisodeDownloadRecord? overrideLocalRecord;

  @override
  ConsumerState<TvFullScreenPlayerPage> createState() =>
      _TvFullScreenPlayerPageState();
}

class _TvFullScreenPlayerPageState
    extends ConsumerState<TvFullScreenPlayerPage> {
  MediaKitPlayerController? _controller;
  EpisodeSelection? _controllerSelection;
  String? _loadedSignature;
  bool _isInitializing = false;
  bool _isBuffering = false;
  bool _rawBuffering = false;
  Duration _bufferingStartPosition = Duration.zero;
  Object? _loadError;
  bool _completedTriggered = false;
  Duration? _pendingResumeTarget;
  DateTime? _resumeWatchdogUntil;
  DateTime? _lastResumeSeekAt;
  bool _resumeToastShown = false;
  Duration _lastStablePosition = Duration.zero;
  DateTime? _lastManualSeekAt;
  DateTime? _lastUnexpectedResetRecoveryAt;
  Duration? _lastResetOriginPosition;
  int _consecutiveSameSpotResets = 0;

  bool _hudVisible = true;
  bool _controlsFocusActive = false;
  bool _drawerOpen = false;
  _TvPlayerDrawerTab _drawerTab = _TvPlayerDrawerTab.episodes;
  int _drawerSourceIndex = 0;

  Duration? _seekPreviewPosition;
  int _seekAccumulatedSeconds = 0;
  Timer? _seekCommitTimer;
  Timer? _hudHideTimer;
  Timer? _progressSaveTimer;
  DateTime? _lastBackPressedAt;
  String? _statusToast;
  Timer? _statusToastTimer;

  final FocusNode _rootKeyFocusNode = FocusNode(debugLabel: 'tv-player-root');
  final FocusNode _playPauseButtonFocusNode = FocusNode(
    debugLabel: 'tv-player-play-pause',
  );
  late final AppPlatformController _platformController;
  late final EpisodeHistoryRepository _historyRepository;
  bool _disposed = false;
  bool? _lastPlaybackActive;

  void _updatePlaybackActive(bool active) {
    if (_lastPlaybackActive == active) return;
    _lastPlaybackActive = active;
    unawaited(_platformController.setPlaybackActive(active));
  }

  @override
  void initState() {
    super.initState();
    _platformController = ref.read(appPlatformControllerProvider);
    _historyRepository = ref.read(episodeHistoryRepositoryProvider);
    _scheduleHudAutoHide();
    _progressSaveTimer = Timer.periodic(_tvProgressSaveInterval, (_) {
      unawaited(_persistProgress());
    });
    if (widget.overrideLocalRecord != null) {
      unawaited(
        _openMedia(
          signature: 'local:${widget.overrideLocalRecord!.localPath}',
          playbackData: VideoPlaybackData(
            url: widget.overrideLocalRecord!.localPath,
            headers: const {},
            isLocal: true,
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _seekCommitTimer?.cancel();
    _hudHideTimer?.cancel();
    _progressSaveTimer?.cancel();
    _statusToastTimer?.cancel();
    final controller = _controller;
    final controllerSelection = _controllerSelection;
    _controller = null;
    _controllerSelection = null;
    if (controller != null) {
      controller.removeListener(_onPlayerValueChanged);
      unawaited(
        _persistProgressForController(
          controller,
          controllerSelection: controllerSelection,
        ),
      );
      unawaited(controller.release());
    }
    _updatePlaybackActive(false);
    _rootKeyFocusNode.dispose();
    _playPauseButtonFocusNode.dispose();
    super.dispose();
  }

  void _showToast(String message) {
    _statusToastTimer?.cancel();
    setState(() => _statusToast = message);
    _statusToastTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _statusToast = null);
    });
  }

  void _scheduleHudAutoHide() {
    _hudHideTimer?.cancel();
    _hudHideTimer = Timer(_tvHudAutoHideDuration, () {
      if (!mounted || _drawerOpen) return;
      final isPlaying = _controller?.value.isPlaying ?? false;
      if (isPlaying) {
        setState(() {
          _hudVisible = false;
          _controlsFocusActive = false;
        });
        _rootKeyFocusNode.requestFocus();
      }
    });
  }

  void _enterControlsFocus() {
    setState(() {
      _hudVisible = true;
      _controlsFocusActive = true;
    });
    _scheduleHudAutoHide();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _controlsFocusActive && !_drawerOpen) {
        _playPauseButtonFocusNode.requestFocus();
      }
    });
  }

  void _exitControlsFocus({bool hideHud = false}) {
    setState(() {
      _controlsFocusActive = false;
      if (hideHud) _hudVisible = false;
    });
    _rootKeyFocusNode.requestFocus();
    if (!hideHud) {
      _scheduleHudAutoHide();
    }
  }

  void _revealHud({bool focusPlayButton = false}) {
    if (focusPlayButton) {
      _enterControlsFocus();
      return;
    }
    if (!_hudVisible || _controlsFocusActive) {
      setState(() {
        _hudVisible = true;
        _controlsFocusActive = false;
      });
    }
    _rootKeyFocusNode.requestFocus();
    _scheduleHudAutoHide();
  }

  void _openDrawer(_TvPlayerDrawerTab tab) {
    final selection = ref.read(episodeSelectionProvider(widget.videoId));
    _hudHideTimer?.cancel();
    setState(() {
      _drawerTab = tab;
      _drawerSourceIndex = selection.sourceIndex;
      _drawerOpen = true;
      _hudVisible = true;
      _controlsFocusActive = false;
    });
  }

  void _closeDrawer() {
    if (!_drawerOpen) return;
    setState(() {
      _drawerOpen = false;
      _controlsFocusActive = false;
    });
    _revealHud();
  }

  Future<void> _openMedia({
    required String signature,
    required VideoPlaybackData playbackData,
    EpisodeSelection? selection,
  }) async {
    if (_loadedSignature == signature && _controller != null) return;
    _loadedSignature = signature;
    _seekCommitTimer?.cancel();
    _seekPreviewPosition = null;
    _seekAccumulatedSeconds = 0;
    _completedTriggered = false;
    _pendingResumeTarget = null;
    _resumeWatchdogUntil = null;
    _lastResumeSeekAt = null;
    _resumeToastShown = false;
    _lastStablePosition = Duration.zero;
    _lastManualSeekAt = null;
    _lastUnexpectedResetRecoveryAt = null;
    _lastResetOriginPosition = null;
    _consecutiveSameSpotResets = 0;

    final previous = _controller;
    final previousSelection = _controllerSelection;
    _controller = null;
    _controllerSelection = null;
    if (previous != null) {
      await _persistProgressForController(
        previous,
        controllerSelection: previousSelection,
      );
      previous.removeListener(_onPlayerValueChanged);
      unawaited(previous.release());
    }

    if (!mounted) return;
    setState(() {
      _isInitializing = true;
      _isBuffering = false;
      _rawBuffering = false;
      _bufferingStartPosition = Duration.zero;
      _loadError = null;
    });

    // Android TV playback pipeline:
    // Use `vo=gpu` for smooth frame pacing (avoids `vo=mediacodec_embed`
    // single-slot SurfaceTexture micro-stutter at 1x) while preferring zero-copy
    // `hwdec=mediacodec` (with automatic fallback to `mediacodec-copy`) and a
    // lightweight OpenGL ES 2.0 shader profile for Mali-450 TV GPUs.
    final tvVideoConfig = Platform.isAndroid
        ? const VideoControllerConfiguration(
            vo: 'gpu',
            hwdec: 'mediacodec,mediacodec-copy',
          )
        : const VideoControllerConfiguration();
    final tvMpvProperties = Platform.isAndroid
        ? const <String, String>{
            'profile': 'fast',
            'video-sync': 'audio',
            'scale': 'bilinear',
            'cscale': 'bilinear',
            'dscale': 'bilinear',
            'dither': 'no',
            'cache': 'yes',
            'cache-secs': '25',
            'demuxer-max-bytes': '12582912',
            'demuxer-max-back-bytes': '4194304',
          }
        : const <String, String>{};

    var effectiveUrl = playbackData.url;
    var removedAdSegments = 0;
    var removedAdSeconds = 0.0;
    if (!playbackData.isLocal) {
      final prepared = await LocalM3u8Proxy.instance.preparePlaybackUrl(
        playbackData.url,
        headers: playbackData.headers,
      );
      if (!mounted || _loadedSignature != signature) return;
      effectiveUrl = prepared.url;
      removedAdSegments = prepared.removedSegments;
      removedAdSeconds = prepared.removedDurationSeconds;
    }

    final nextController = playbackData.isLocal
        ? MediaKitPlayerController.file(
            File(effectiveUrl),
            videoControllerConfiguration: tvVideoConfig,
            mpvProperties: tvMpvProperties,
          )
        : MediaKitPlayerController.network(
            effectiveUrl,
            httpHeaders: playbackData.headers,
            videoControllerConfiguration: tvVideoConfig,
            mpvProperties: tvMpvProperties,
          );

    try {
      await nextController.initialize();
      if (!mounted || _loadedSignature != signature) {
        await nextController.release();
        return;
      }

      final speed = ref.read(playbackSpeedProvider);
      if (speed != 1.0) {
        await nextController.setPlaybackSpeed(speed);
      }

      // Look up saved watch progress BEFORE attaching the controller so we can
      // apply resume after the stream duration & Android video surface are ready
      // (media_kit_video's Android widListener calls seek(Duration.zero) once
      // the surface attaches, which would otherwise wipe an early seek!).
      final EpisodeSelection targetSelection =
          selection ?? ref.read(episodeSelectionProvider(widget.videoId));
      final switchedEpisode =
          previousSelection != null &&
          (previousSelection.sourceIndex != targetSelection.sourceIndex ||
              previousSelection.episodeIndex != targetSelection.episodeIndex);
      if (widget.overrideLocalRecord == null) {
        if (!switchedEpisode) {
          final history = await ref
              .read(episodeHistoryRepositoryProvider)
              .getHistory(widget.videoId);
          if (history != null &&
              history.sourceIndex == targetSelection.sourceIndex &&
              history.episodeIndex == targetSelection.episodeIndex &&
              history.watchedPositionMs > 5000) {
            final savedTotal = history.totalDurationMs;
            final resumeMs = history.watchedPositionMs;
            if (savedTotal <= 0 || resumeMs < savedTotal - 15000) {
              _pendingResumeTarget = Duration(milliseconds: resumeMs);
            }
          }
        }
        final detail = ref
            .read(videoDetailProvider(widget.videoId))
            .valueOrNull;
        if (detail != null) {
          unawaited(
            ref
                .read(episodeHistoryRepositoryProvider)
                .savePlaybackMetadata(
                  videoId: widget.videoId,
                  sourceIndex: targetSelection.sourceIndex,
                  episodeIndex: targetSelection.episodeIndex,
                  videoDetail: detail,
                ),
          );
        }
      }

      if (!mounted || _loadedSignature != signature) {
        await nextController.release();
        return;
      }

      nextController.addListener(_onPlayerValueChanged);
      _controller = nextController;
      _controllerSelection = widget.overrideLocalRecord == null
          ? targetSelection
          : null;
      await nextController.play();
      _updatePlaybackActive(true);
      if (mounted) {
        final buffering = nextController.value.isBuffering;
        setState(() {
          _isInitializing = false;
          _isBuffering = buffering;
          _rawBuffering = buffering;
          _bufferingStartPosition = nextController.value.position;
        });
        _maybeApplyPendingResume(nextController);
        if (removedAdSegments > 0 && !_resumeToastShown) {
          final sec = removedAdSeconds.round();
          _showToast(sec > 0 ? '已自动过滤 ${sec}s 贴片广告' : '已自动过滤贴片广告');
        }
        _scheduleHudAutoHide();
      }
    } catch (error) {
      await nextController.release();
      if (mounted && _loadedSignature == signature) {
        setState(() {
          _isInitializing = false;
          _isBuffering = false;
          _rawBuffering = false;
          _loadError = error;
          _hudVisible = true;
        });
      }
    }
  }

  void _maybeApplyPendingResume(MediaKitPlayerController controller) {
    final target = _pendingResumeTarget;
    if (target == null || !mounted || _disposed || controller != _controller) {
      return;
    }
    final val = controller.value;
    if (!val.isInitialized || val.duration <= Duration.zero) return;

    if (val.duration > const Duration(seconds: 20) &&
        target >= val.duration - const Duration(seconds: 15)) {
      _pendingResumeTarget = null;
      _resumeWatchdogUntil = null;
      return;
    }

    final now = DateTime.now();
    final alreadyAtTarget = val.position >= target - const Duration(seconds: 3);
    if (alreadyAtTarget) {
      if (_resumeWatchdogUntil != null && now.isAfter(_resumeWatchdogUntil!)) {
        _pendingResumeTarget = null;
        _resumeWatchdogUntil = null;
      }
      return;
    }

    if (_lastResumeSeekAt != null &&
        now.difference(_lastResumeSeekAt!) < const Duration(milliseconds: 450)) {
      return;
    }

    _resumeWatchdogUntil ??= now.add(const Duration(seconds: 4));
    if (now.isAfter(_resumeWatchdogUntil!)) {
      _pendingResumeTarget = null;
      _resumeWatchdogUntil = null;
      return;
    }

    _lastResumeSeekAt = now;
    unawaited(controller.seekTo(target));
    if (!_resumeToastShown && mounted) {
      _resumeToastShown = true;
      _showToast('已续播至 ${_formatTvClock(target)}');
    }
  }

  void _onPlayerValueChanged() {
    final controller = _controller;
    if (controller == null || !mounted || _disposed) return;
    final val = controller.value;
    _updatePlaybackActive(val.isPlaying);
    _maybeApplyPendingResume(controller);

    // Guard against mid-playback unexpected reset to 00:00 caused by
    // media_kit_video's Android widListener calling seek(Duration.zero) when
    // an HLS stream changes video resolution mid-episode.
    if (val.isInitialized &&
        _pendingResumeTarget == null &&
        _seekPreviewPosition == null) {
      final now = DateTime.now();
      final recentlyManualSeeked =
          _lastManualSeekAt != null &&
          now.difference(_lastManualSeekAt!) < const Duration(seconds: 2);
      final recentlyRecovered =
          _lastUnexpectedResetRecoveryAt != null &&
          now.difference(_lastUnexpectedResetRecoveryAt!) <
              const Duration(milliseconds: 1500);
      final nearEnd =
          val.duration > const Duration(seconds: 20) &&
          _lastStablePosition >= val.duration - const Duration(seconds: 10);

      if (_lastStablePosition >= const Duration(seconds: 15) &&
          val.position < const Duration(seconds: 3) &&
          !recentlyManualSeeked &&
          !recentlyRecovered &&
          !nearEnd) {
        final sameSpot =
            _lastResetOriginPosition != null &&
            (_lastStablePosition - _lastResetOriginPosition!).abs() <
                const Duration(seconds: 20);
        if (sameSpot) {
          _consecutiveSameSpotResets++;
        } else {
          _lastResetOriginPosition = _lastStablePosition;
          _consecutiveSameSpotResets = 1;
        }

        if (_consecutiveSameSpotResets <= 3) {
          // On repeated reset at the exact same spot (unstripped ad segment
          // causing a resolution switch -> media_kit seek(0)), jump forward
          // past the offending ad block instead of looping back into it!
          final skipForward = _consecutiveSameSpotResets == 1
              ? Duration.zero
              : Duration(seconds: 20 * (_consecutiveSameSpotResets - 1));
          final rawTarget = _lastStablePosition + skipForward;
          final maxTarget = val.duration > const Duration(seconds: 10)
              ? val.duration - const Duration(seconds: 5)
              : val.duration;
          final target = rawTarget > maxTarget ? maxTarget : rawTarget;
          _lastUnexpectedResetRecoveryAt = now;
          _lastStablePosition = target;
          unawaited(controller.seekTo(target));
          if (skipForward > Duration.zero && mounted) {
            _showToast('已跳过异常广告片段');
          }
        }
      } else if (val.isPlaying &&
          !val.isBuffering &&
          val.position >= const Duration(seconds: 12) &&
          !recentlyRecovered) {
        _lastStablePosition = val.position;
        if (_lastResetOriginPosition != null &&
            (val.position - _lastResetOriginPosition!).abs() >=
                const Duration(seconds: 30)) {
          _lastResetOriginPosition = null;
          _consecutiveSameSpotResets = 0;
        }
      }
    }

    var nextBuffering = _isBuffering;
    if (!val.isBuffering) {
      _rawBuffering = false;
      nextBuffering = false;
    } else if (!_rawBuffering) {
      _rawBuffering = true;
      _bufferingStartPosition = val.position;
      nextBuffering = true;
    } else if (_isBuffering &&
        val.isPlaying &&
        val.position >=
            _bufferingStartPosition + const Duration(milliseconds: 400)) {
      // Fallback for streams where mpv delays clearing buffering even though
      // playback position is already advancing smoothly.
      nextBuffering = false;
    }
    if (nextBuffering != _isBuffering) {
      setState(() => _isBuffering = nextBuffering);
    }

    // Auto-advance to the next episode upon completion.
    if (!_completedTriggered &&
        val.isInitialized &&
        !val.isPlaying &&
        val.duration > const Duration(seconds: 5) &&
        val.position >= val.duration - const Duration(milliseconds: 800)) {
      _completedTriggered = true;
      _playNextEpisode(autoAdvance: true);
    }
  }

  Future<void> _persistProgress() async {
    final controller = _controller;
    if (controller == null) return;
    await _persistProgressForController(
      controller,
      controllerSelection: _controllerSelection,
    );
  }

  Future<void> _persistProgressForController(
    MediaKitPlayerController controller, {
    EpisodeSelection? controllerSelection,
  }) async {
    if (widget.overrideLocalRecord != null) return;
    final val = controller.value;
    if (!val.isInitialized || val.duration <= Duration.zero) return;
    final selection = controllerSelection;
    if (selection == null) return;
    if (mounted && !_disposed) {
      final currentSelection = ref.read(
        episodeSelectionProvider(widget.videoId),
      );
      if (currentSelection.sourceIndex != selection.sourceIndex ||
          currentSelection.episodeIndex != selection.episodeIndex) {
        // The user already switched to another source/episode; never save the
        // previous controller's playback position under the new episode.
        return;
      }
    }
    final pendingResume = _pendingResumeTarget;
    if (pendingResume != null &&
        val.position < pendingResume - const Duration(seconds: 3)) {
      // Do not overwrite saved watch progress with 00:00 while resume is settling.
      return;
    }
    if (_lastStablePosition >= const Duration(seconds: 15) &&
        val.position < const Duration(seconds: 3) &&
        (_lastManualSeekAt == null ||
            DateTime.now().difference(_lastManualSeekAt!) >
                const Duration(seconds: 3))) {
      // Do not overwrite saved progress during an unexpected surface-reset glitch.
      return;
    }
    try {
      await _historyRepository.savePlaybackProgress(
        videoId: widget.videoId,
        sourceIndex: selection.sourceIndex,
        episodeIndex: selection.episodeIndex,
        watchedPositionMs: val.position.inMilliseconds,
        totalDurationMs: val.duration.inMilliseconds,
      );
    } catch (_) {}
  }

  void _togglePlayPause() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isPlaying) {
      unawaited(controller.pause());
      setState(() => _hudVisible = true);
      _hudHideTimer?.cancel();
    } else {
      unawaited(controller.play());
      _revealHud();
    }
  }

  void _seekRelative(Duration delta) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final duration = controller.value.duration;
    if (duration <= Duration.zero) return;
    _pendingResumeTarget = null;
    _resumeWatchdogUntil = null;
    _lastManualSeekAt = DateTime.now();
    _lastResetOriginPosition = null;
    _consecutiveSameSpotResets = 0;

    final base = _seekPreviewPosition ?? controller.value.position;
    final targetMs = (base + delta).inMilliseconds.clamp(
      0,
      duration.inMilliseconds,
    );
    final target = Duration(milliseconds: targetMs);
    _lastStablePosition = target;

    setState(() {
      _seekPreviewPosition = target;
      _seekAccumulatedSeconds += delta.inSeconds;
      _hudVisible = true;
      _controlsFocusActive = false;
    });
    if (!_rootKeyFocusNode.hasFocus) {
      _rootKeyFocusNode.requestFocus();
    }
    _scheduleHudAutoHide();

    _seekCommitTimer?.cancel();
    _seekCommitTimer = Timer(const Duration(milliseconds: 420), () {
      final pending = _seekPreviewPosition;
      if (pending == null || !mounted) return;
      setState(() {
        _seekPreviewPosition = null;
        _seekAccumulatedSeconds = 0;
      });
      unawaited(controller.seekTo(pending));
    });
  }

  bool _hasNextEpisode(FrontendVideoDetail? detail, EpisodeSelection sel) {
    if (widget.overrideLocalRecord != null || detail == null) return false;
    if (sel.sourceIndex >= detail.playSources.length) return false;
    return sel.episodeIndex + 1 < detail.playSources[sel.sourceIndex].episodes.length;
  }

  bool _hasPrevEpisode(FrontendVideoDetail? detail, EpisodeSelection sel) {
    if (widget.overrideLocalRecord != null || detail == null) return false;
    return sel.episodeIndex > 0;
  }

  void _playNextEpisode({bool autoAdvance = false}) {
    final detail = ref.read(videoDetailProvider(widget.videoId)).valueOrNull;
    final sel = ref.read(episodeSelectionProvider(widget.videoId));
    if (!_hasNextEpisode(detail, sel)) {
      if (autoAdvance) _showToast('本线路已播放至最后一集');
      return;
    }
    final nextIndex = sel.episodeIndex + 1;
    ref
        .read(episodeSelectionProvider(widget.videoId).notifier)
        .selectEpisode(nextIndex);
    final label = detail!.playSources[sel.sourceIndex].episodes[nextIndex].label;
    _showToast(autoAdvance ? '即将自动播放 $label' : '切换至 $label');
  }

  void _playPrevEpisode() {
    final detail = ref.read(videoDetailProvider(widget.videoId)).valueOrNull;
    final sel = ref.read(episodeSelectionProvider(widget.videoId));
    if (!_hasPrevEpisode(detail, sel)) return;
    final prevIndex = sel.episodeIndex - 1;
    ref
        .read(episodeSelectionProvider(widget.videoId).notifier)
        .selectEpisode(prevIndex);
    final label = detail!.playSources[sel.sourceIndex].episodes[prevIndex].label;
    _showToast('切换至 $label');
  }

  void _setPlaybackSpeed(double speed) {
    ref.read(playbackSpeedProvider.notifier).state = speed;
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      unawaited(controller.setPlaybackSpeed(speed));
    }
    _showToast('倍速已切换为 ${speed}x');
  }

  void _handlePop(bool didPop, Object? result) {
    if (didPop) return;
    if (_drawerOpen) {
      _closeDrawer();
      return;
    }
    if (_controlsFocusActive) {
      _exitControlsFocus(hideHud: _controller?.value.isPlaying ?? false);
      return;
    }
    if (_hudVisible && (_controller?.value.isPlaying ?? false)) {
      setState(() => _hudVisible = false);
      _rootKeyFocusNode.requestFocus();
      return;
    }
    final now = DateTime.now();
    if (_lastBackPressedAt != null &&
        now.difference(_lastBackPressedAt!) < const Duration(seconds: 2)) {
      Navigator.of(context).pop();
      return;
    }
    _lastBackPressedAt = now;
    _showToast('再按一次返回键退出播放');
  }

  KeyEventResult _handleRemoteKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.mediaPlayPause) {
      if (event is KeyDownEvent) _togglePlayPause();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPlay) {
      if (event is KeyDownEvent) unawaited(_controller?.play());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPause) {
      if (event is KeyDownEvent) unawaited(_controller?.pause());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaRewind) {
      _seekRelative(-_tvSeekStep);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaFastForward) {
      _seekRelative(_tvSeekStep);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.contextMenu ||
        key == LogicalKeyboardKey.info) {
      if (event is KeyDownEvent) {
        if (_drawerOpen) {
          _closeDrawer();
        } else {
          _openDrawer(_TvPlayerDrawerTab.episodes);
        }
      }
      return KeyEventResult.handled;
    }

    // When drawer is open, let standard focus traversal navigate inside drawer.
    if (_drawerOpen) {
      return KeyEventResult.ignored;
    }

    // When bottom toolbar buttons are focused, ArrowUp exits back to seek mode,
    // while Left/Right/OK navigate the toolbar buttons and refresh auto-hide.
    if (_controlsFocusActive) {
      _scheduleHudAutoHide();
      if (key == LogicalKeyboardKey.arrowUp) {
        if (event is KeyDownEvent) _exitControlsFocus(hideHud: false);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Default playback & seek mode (works even while the progress HUD is visible!):
    // Left/Right seek continuously without ever getting hijacked by toolbar buttons.
    if (key == LogicalKeyboardKey.arrowLeft) {
      _seekRelative(-_tvSeekStep);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _seekRelative(_tvSeekStep);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.gameButtonA) {
      if (event is KeyDownEvent) _togglePlayPause();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (event is KeyDownEvent) _enterControlsFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (event is KeyDownEvent) {
        final hasDetail =
            widget.overrideLocalRecord == null &&
            ref.read(videoDetailProvider(widget.videoId)).valueOrNull != null;
        if (hasDetail) {
          _openDrawer(_TvPlayerDrawerTab.episodes);
        } else {
          _enterControlsFocus();
        }
      }
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final selection = ref.watch(episodeSelectionProvider(widget.videoId));
    final detailAsync = ref.watch(videoDetailProvider(widget.videoId));
    final detail = detailAsync.valueOrNull;
    final danmakuEnabled = ref.watch(danmakuEnabledProvider);
    final playbackSpeed = ref.watch(playbackSpeedProvider);

    AsyncValue<VideoPlaybackData>? playbackAsync;
    if (widget.overrideLocalRecord == null) {
      if (selection.historyRestored) {
        final resolvedPlayback = ref.watch(
          specifiedVideoUrlProvider(widget.videoId),
        );
        playbackAsync = resolvedPlayback;
        resolvedPlayback.whenData((playbackData) {
          final sig =
              '${widget.videoId}:${selection.sourceIndex}:${selection.episodeIndex}:${playbackData.url}';
          if (_loadedSignature != sig) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                unawaited(
                  _openMedia(
                    signature: sig,
                    playbackData: playbackData,
                    selection: selection,
                  ),
                );
              }
            });
          }
        });
      } else {
        playbackAsync = const AsyncValue.loading();
      }
    }

    final danmakuAsync = widget.overrideLocalRecord != null
        ? const AsyncValue<List<DanmakuItem>>.data([])
        : ref.watch(
            danmakuListProvider((
              videoId: widget.videoId,
              sourceIndex: selection.sourceIndex,
              episodeIndex: selection.episodeIndex,
            )),
          );

    final title = detail?.videoInfo.vodInfo.vodName.isNotEmpty == true
        ? detail!.videoInfo.vodInfo.vodName
        : widget.initialTitle;
    final episodeLabel = widget.overrideLocalRecord != null
        ? widget.overrideLocalRecord!.episodeLabel
        : ref.watch(currentEpisodeLabelProvider(widget.videoId)) ?? '';
    final sourceName = widget.overrideLocalRecord != null
        ? '${widget.overrideLocalRecord!.sourceName}（离线）'
        : (detail != null && selection.sourceIndex < detail.playSources.length
              ? detail.playSources[selection.sourceIndex].name
              : '');

    final controller = _controller;
    final playbackError = _loadError ?? playbackAsync?.error;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _handlePop,
      child: Focus(
        focusNode: _rootKeyFocusNode,
        autofocus: true,
        onKeyEvent: _handleRemoteKey,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () {
              if (_drawerOpen) {
                _closeDrawer();
              } else if (_hudVisible) {
                setState(() => _hudVisible = false);
              } else {
                _revealHud(focusPlayButton: true);
              }
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (controller != null)
                  Center(
                    child: Video(
                      controller: controller.videoController,
                      controls: NoVideoControls,
                      fit: BoxFit.contain,
                    ),
                  ),
                if (controller != null && danmakuEnabled)
                  IgnorePointer(
                    child: _TvDanmakuOverlay(
                      controller: controller,
                      items: danmakuAsync.valueOrNull ?? const [],
                    ),
                  ),
                if (playbackError == null &&
                    (_isInitializing ||
                        (playbackAsync?.isLoading ?? false) ||
                        _isBuffering))
                  const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: TvColors.primary),
                        SizedBox(height: 14),
                        Text(
                          '正在缓冲视频...',
                          style: TextStyle(fontSize: 16, color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                if (playbackError != null)
                  Center(
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 520),
                      padding: const EdgeInsets.all(28),
                      decoration: BoxDecoration(
                        color: TvColors.surface.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: TvColors.border),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const AppVectorIcon(
                            AppVectorIcons.circleAlert,
                            size: 42,
                            color: TvColors.danger,
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            '视频播放失败',
                            style: TextStyle(fontSize: 22, color: Colors.white),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '$playbackError',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 14,
                              color: TvColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 20),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              TvActionButton(
                                label: '退出播放',
                                variant: TvButtonVariant.secondary,
                                onPressed: () => Navigator.of(context).pop(),
                              ),
                              const SizedBox(width: 12),
                              if (detail != null &&
                                  detail.playSources.length > 1)
                                TvActionButton(
                                  label: '切换线路',
                                  variant: TvButtonVariant.secondary,
                                  onPressed: () =>
                                      _openDrawer(_TvPlayerDrawerTab.episodes),
                                ),
                              const SizedBox(width: 12),
                              TvActionButton(
                                label: '重试',
                                variant: TvButtonVariant.primary,
                                autofocus: true,
                                onPressed: () {
                                  _loadedSignature = null;
                                  setState(() => _loadError = null);
                                  ref.invalidate(
                                    specifiedVideoUrlProvider(widget.videoId),
                                  );
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                // Interactive 10-foot HUD overlay (unmounted when hidden so
                // progress ValueListenableBuilder stops rebuilding at 0 alpha).
                if (_hudVisible && !_drawerOpen)
                  ExcludeFocus(
                    excluding: !_controlsFocusActive,
                    child: _TvPlayerHudOverlay(
                      title: title,
                      episodeLabel: episodeLabel,
                      sourceName: sourceName,
                      controller: controller,
                      seekPreviewPosition: _seekPreviewPosition,
                      seekAccumulatedSeconds: _seekAccumulatedSeconds,
                      controlsFocusActive: _controlsFocusActive,
                      danmakuEnabled: danmakuEnabled,
                      playbackSpeed: playbackSpeed,
                      hasPrevEpisode: _hasPrevEpisode(detail, selection),
                      hasNextEpisode: _hasNextEpisode(detail, selection),
                      canSelectEpisodes:
                          widget.overrideLocalRecord == null && detail != null,
                      playPauseFocusNode: _playPauseButtonFocusNode,
                      onExit: () => Navigator.of(context).pop(),
                      onTogglePlayPause: _togglePlayPause,
                      onSeekBackward: () => _seekRelative(-_tvSeekStep),
                      onSeekForward: () => _seekRelative(_tvSeekStep),
                      onPrevEpisode: _playPrevEpisode,
                      onNextEpisode: () => _playNextEpisode(),
                      onOpenEpisodes: () =>
                          _openDrawer(_TvPlayerDrawerTab.episodes),
                      onOpenSpeed: () => _openDrawer(_TvPlayerDrawerTab.speed),
                      onToggleDanmaku: () {
                        final next = !danmakuEnabled;
                        ref.read(danmakuEnabledProvider.notifier).state = next;
                        _showToast(next ? '弹幕已开启' : '弹幕已关闭');
                        _scheduleHudAutoHide();
                      },
                    ),
                  ),
                // Right Slide-in Drawer (Episodes / Sources / Speed)
                if (_drawerOpen)
                  Positioned.fill(
                    child: Container(
                      color: const Color(0x88040810),
                      alignment: Alignment.centerRight,
                      child: _TvPlayerSideDrawer(
                        tab: _drawerTab,
                        detail: detail,
                        activeSourceIndex: selection.sourceIndex,
                        activeEpisodeIndex: selection.episodeIndex,
                        previewSourceIndex: _drawerSourceIndex,
                        playbackSpeed: playbackSpeed,
                        onClose: _closeDrawer,
                        onSelectTab: (tab) => setState(() => _drawerTab = tab),
                        onSelectPreviewSource: (idx) =>
                            setState(() => _drawerSourceIndex = idx),
                        onSelectEpisode: (sourceIdx, epIdx) {
                          ref
                              .read(
                                episodeSelectionProvider(
                                  widget.videoId,
                                ).notifier,
                              )
                              .select(
                                sourceIndex: sourceIdx,
                                episodeIndex: epIdx,
                              );
                          _closeDrawer();
                        },
                        onSelectSpeed: (speed) {
                          _setPlaybackSpeed(speed);
                          _closeDrawer();
                        },
                      ),
                    ),
                  ),
                if (_statusToast != null)
                  Positioned(
                    bottom: _hudVisible ? 156 : 56,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: TvColors.surfaceElevated.withValues(
                              alpha: 0.92,
                            ),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: TvColors.border),
                          ),
                          child: Text(
                            _statusToast!,
                            style: const TextStyle(
                              fontSize: 16,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TvPlayerHudOverlay extends StatelessWidget {
  const _TvPlayerHudOverlay({
    required this.title,
    required this.episodeLabel,
    required this.sourceName,
    required this.controller,
    required this.seekPreviewPosition,
    required this.seekAccumulatedSeconds,
    required this.controlsFocusActive,
    required this.danmakuEnabled,
    required this.playbackSpeed,
    required this.hasPrevEpisode,
    required this.hasNextEpisode,
    required this.canSelectEpisodes,
    required this.playPauseFocusNode,
    required this.onExit,
    required this.onTogglePlayPause,
    required this.onSeekBackward,
    required this.onSeekForward,
    required this.onPrevEpisode,
    required this.onNextEpisode,
    required this.onOpenEpisodes,
    required this.onOpenSpeed,
    required this.onToggleDanmaku,
  });

  final String title;
  final String episodeLabel;
  final String sourceName;
  final MediaKitPlayerController? controller;
  final Duration? seekPreviewPosition;
  final int seekAccumulatedSeconds;
  final bool controlsFocusActive;
  final bool danmakuEnabled;
  final double playbackSpeed;
  final bool hasPrevEpisode;
  final bool hasNextEpisode;
  final bool canSelectEpisodes;
  final FocusNode playPauseFocusNode;
  final VoidCallback onExit;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onSeekBackward;
  final VoidCallback onSeekForward;
  final VoidCallback onPrevEpisode;
  final VoidCallback onNextEpisode;
  final VoidCallback onOpenEpisodes;
  final VoidCallback onOpenSpeed;
  final VoidCallback onToggleDanmaku;

  @override
  Widget build(BuildContext context) {
    final now = TimeOfDay.now();
    final clockText =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    return Column(
      children: [
        // Top Bar
        Container(
          padding: const EdgeInsets.fromLTRB(48, 28, 48, 24),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xD8040810), Color(0x00040810)],
            ),
          ),
          child: Row(
            children: [
              TvActionButton(
                label: '退出',
                icon: AppVectorIcons.chevronLeft,
                variant: TvButtonVariant.subtle,
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                onPressed: onExit,
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      episodeLabel.isNotEmpty
                          ? '$title · $episodeLabel'
                          : title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 22,
                        color: Colors.white,
                      ),
                    ),
                    if (sourceName.isNotEmpty)
                      Text(
                        '线路：$sourceName',
                        style: const TextStyle(
                          fontSize: 13,
                          color: TvColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              Text(
                clockText,
                style: const TextStyle(
                  fontSize: 18,
                  color: TvColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
        const Spacer(),
        // Bottom Controls & Progress Rail
        Container(
          padding: const EdgeInsets.fromLTRB(48, 28, 48, 30),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Color(0xE8040810), Color(0x00040810)],
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (controller != null)
                ValueListenableBuilder<MediaKitPlayerValue>(
                  valueListenable: controller!,
                  builder: (context, value, _) {
                    final position = seekPreviewPosition ?? value.position;
                    final duration = value.duration;
                    final totalMs = duration.inMilliseconds;
                    final playedFraction = totalMs > 0
                        ? (position.inMilliseconds / totalMs).clamp(0.0, 1.0)
                        : 0.0;
                    final bufferedFraction = totalMs > 0
                        ? (value.buffer.inMilliseconds / totalMs).clamp(
                            0.0,
                            1.0,
                          )
                        : 0.0;

                    return Column(
                      children: [
                        if (seekPreviewPosition != null &&
                            seekAccumulatedSeconds != 0) ...[
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: TvColors.primary.withValues(alpha: 0.92),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                seekAccumulatedSeconds > 0
                                    ? '快进 +${seekAccumulatedSeconds}s  ·  ${_formatTvClock(position)} / ${_formatTvClock(duration)}'
                                    : '快退 ${seekAccumulatedSeconds}s  ·  ${_formatTvClock(position)} / ${_formatTvClock(duration)}',
                                style: const TextStyle(
                                  fontSize: 15,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ],
                        Row(
                          children: [
                            Text(
                              _formatTvClock(position),
                              style: TextStyle(
                                fontSize: 15,
                                color: seekPreviewPosition != null
                                    ? TvColors.primary
                                    : Colors.white,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: SizedBox(
                                height: 14,
                                child: LayoutBuilder(
                                  builder: (context, barConstraints) {
                                    final knobLeft =
                                        (barConstraints.maxWidth *
                                                    playedFraction -
                                                7)
                                            .clamp(
                                              0.0,
                                              (barConstraints.maxWidth - 14)
                                                  .clamp(0.0, double.infinity),
                                            );
                                    return Stack(
                                      alignment: Alignment.centerLeft,
                                      children: [
                                        SizedBox(
                                          height: 5,
                                          width: double.infinity,
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              999,
                                            ),
                                            child: Stack(
                                              fit: StackFit.expand,
                                              children: [
                                                const ColoredBox(
                                                  color: Colors.white24,
                                                ),
                                                FractionallySizedBox(
                                                  alignment:
                                                      Alignment.centerLeft,
                                                  widthFactor: bufferedFraction,
                                                  child: const ColoredBox(
                                                    color: Colors.white54,
                                                  ),
                                                ),
                                                FractionallySizedBox(
                                                  alignment:
                                                      Alignment.centerLeft,
                                                  widthFactor: playedFraction,
                                                  child: const ColoredBox(
                                                    color: TvColors.primary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        Positioned(
                                          left: knobLeft,
                                          child: Container(
                                            width: 14,
                                            height: 14,
                                            decoration: BoxDecoration(
                                              color: Colors.white,
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: TvColors.primary,
                                                width: 2.5,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Text(
                              _formatTvClock(duration),
                              style: const TextStyle(
                                fontSize: 15,
                                color: TvColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                TvActionButton(
                                  label: value.isPlaying ? '暂停' : '播放',
                                  focusNode: playPauseFocusNode,
                                  variant: TvButtonVariant.primary,
                                  height: 44,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                  ),
                                  onPressed: onTogglePlayPause,
                                ),
                                const SizedBox(width: 10),
                                TvActionButton(
                                  label: '快退 10s',
                                  variant: TvButtonVariant.subtle,
                                  height: 44,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                  ),
                                  onPressed: onSeekBackward,
                                ),
                                const SizedBox(width: 10),
                                TvActionButton(
                                  label: '快进 10s',
                                  variant: TvButtonVariant.subtle,
                                  height: 44,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                  ),
                                  onPressed: onSeekForward,
                                ),
                                if (hasPrevEpisode) ...[
                                  const SizedBox(width: 10),
                                  TvActionButton(
                                    label: '上一集',
                                    variant: TvButtonVariant.subtle,
                                    height: 44,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                    onPressed: onPrevEpisode,
                                  ),
                                ],
                                if (hasNextEpisode) ...[
                                  const SizedBox(width: 10),
                                  TvActionButton(
                                    label: '下一集',
                                    variant: TvButtonVariant.subtle,
                                    height: 44,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                    onPressed: onNextEpisode,
                                  ),
                                ],
                                const SizedBox(width: 18),
                                TvActionButton(
                                  label: danmakuEnabled ? '弹幕 开' : '弹幕 关',
                                  variant: danmakuEnabled
                                      ? TvButtonVariant.secondary
                                      : TvButtonVariant.subtle,
                                  height: 44,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                  ),
                                  onPressed: onToggleDanmaku,
                                ),
                                const SizedBox(width: 10),
                                TvActionButton(
                                  label: '${playbackSpeed}x 倍速',
                                  variant: TvButtonVariant.subtle,
                                  height: 44,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                  ),
                                  onPressed: onOpenSpeed,
                                ),
                                if (canSelectEpisodes) ...[
                                  const SizedBox(width: 10),
                                  TvActionButton(
                                    label: '选集 / 线路',
                                    variant: TvButtonVariant.secondary,
                                    height: 44,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                    ),
                                    onPressed: onOpenEpisodes,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  controlsFocusActive
                      ? '遥控器提示：左右键切换功能按钮 · 确认键触发 · 上键/返回键回到左右快进'
                      : '遥控器提示：左右键连续快进/快退 · 确认键暂停/播放 · 下键调出功能按钮 · 上键/菜单选集',
                  style: const TextStyle(
                    fontSize: 12,
                    color: TvColors.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TvPlayerSideDrawer extends StatelessWidget {
  const _TvPlayerSideDrawer({
    required this.tab,
    required this.detail,
    required this.activeSourceIndex,
    required this.activeEpisodeIndex,
    required this.previewSourceIndex,
    required this.playbackSpeed,
    required this.onClose,
    required this.onSelectTab,
    required this.onSelectPreviewSource,
    required this.onSelectEpisode,
    required this.onSelectSpeed,
  });

  final _TvPlayerDrawerTab tab;
  final FrontendVideoDetail? detail;
  final int activeSourceIndex;
  final int activeEpisodeIndex;
  final int previewSourceIndex;
  final double playbackSpeed;
  final VoidCallback onClose;
  final ValueChanged<_TvPlayerDrawerTab> onSelectTab;
  final ValueChanged<int> onSelectPreviewSource;
  final void Function(int sourceIndex, int episodeIndex) onSelectEpisode;
  final ValueChanged<double> onSelectSpeed;

  @override
  Widget build(BuildContext context) {
    final sources = detail?.playSources ?? const [];
    final safePreviewSource = sources.isEmpty
        ? 0
        : previewSourceIndex.clamp(0, sources.length - 1);
    final episodes = sources.isEmpty
        ? const []
        : sources[safePreviewSource].episodes;

    final drawerWidth = (MediaQuery.sizeOf(context).width * 0.44)
        .clamp(320.0, 440.0)
        .toDouble();

    return FocusScope(
      autofocus: true,
      child: Container(
        width: drawerWidth,
        height: double.infinity,
        decoration: const BoxDecoration(
          color: TvColors.rail,
          border: Border(left: BorderSide(color: TvColors.border)),
        ),
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (detail != null) ...[
                  TvChoiceChip(
                    label: '选集与线路',
                    height: 38,
                    selected: tab == _TvPlayerDrawerTab.episodes,
                    onPressed: () => onSelectTab(_TvPlayerDrawerTab.episodes),
                  ),
                  const SizedBox(width: 8),
                ],
                TvChoiceChip(
                  label: '倍速',
                  height: 38,
                  selected: tab == _TvPlayerDrawerTab.speed,
                  onPressed: () => onSelectTab(_TvPlayerDrawerTab.speed),
                ),
                const Spacer(),
                TvActionButton(
                  label: '关闭',
                  variant: TvButtonVariant.subtle,
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  onPressed: onClose,
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (tab == _TvPlayerDrawerTab.speed || detail == null) ...[
              const Text(
                '选择播放倍速',
                style: TextStyle(fontSize: 17, color: TvColors.textPrimary),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.separated(
                  itemCount: _tvSpeedOptions.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final speed = _tvSpeedOptions[idx];
                    return SizedBox(
                      width: double.infinity,
                      child: TvChoiceChip(
                        label: speed == 1.0 ? '1.0x（正常）' : '${speed}x',
                        selected: playbackSpeed == speed,
                        autofocus: playbackSpeed == speed,
                        height: 44,
                        onPressed: () => onSelectSpeed(speed),
                      ),
                    );
                  },
                ),
              ),
            ] else ...[
              if (sources.length > 1) ...[
                const Text(
                  '切换线路',
                  style: TextStyle(fontSize: 16, color: TvColors.textSecondary),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 42,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: sources.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, idx) {
                      return TvChoiceChip(
                        label: sources[idx].name,
                        selected: idx == safePreviewSource,
                        height: 38,
                        onPressed: () => onSelectPreviewSource(idx),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 18),
              ],
              Text(
                '剧集列表（共 ${episodes.length} 集）',
                style: const TextStyle(
                  fontSize: 16,
                  color: TvColors.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: GridView.builder(
                  itemCount: episodes.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    mainAxisExtent: 44,
                  ),
                  itemBuilder: (context, epIdx) {
                    final isCurrent =
                        safePreviewSource == activeSourceIndex &&
                        epIdx == activeEpisodeIndex;
                    return TvChoiceChip(
                      label: episodes[epIdx].label,
                      selected: isCurrent,
                      autofocus: isCurrent,
                      height: 44,
                      onPressed: () => onSelectEpisode(safePreviewSource, epIdx),
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                SvgPicture.string(
                  BearsSVG.bearsVideoSVG,
                  width: 24,
                  height: 24,
                  colorFilter: const ColorFilter.mode(
                    TvColors.textMuted,
                    BlendMode.srcIn,
                  ),
                ),
                const SizedBox(width: 8),
                const Text(
                  '按返回键关闭抽屉',
                  style: TextStyle(fontSize: 13, color: TvColors.textMuted),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

const _tvDanmakuDurationSeconds = 16.0;
const _tvDanmakuLaneHeight = 32.0;
const _tvDanmakuGap = 24.0;
const _tvDanmakuMaxLanes = 8;

class _TvScheduledDanmaku {
  const _TvScheduledDanmaku({
    required this.startSeconds,
    required this.width,
    required this.lane,
    required this.content,
    required this.color,
  });

  final double startSeconds;
  final double width;
  final int lane;
  final String content;
  final Color color;
}

class _TvDanmakuLaneTail {
  const _TvDanmakuLaneTail({required this.startSeconds, required this.width});

  final double startSeconds;
  final double width;
}

class _TvDanmakuPainter extends CustomPainter {
  _TvDanmakuPainter({
    required this.positionSeconds,
    required this.isInitialized,
    required Listenable repaint,
  }) : super(repaint: repaint);

  List<_TvScheduledDanmaku> schedule = const [];
  double viewportWidth = 0;
  double topPadding = 0;
  final double Function() positionSeconds;
  final bool Function() isInitialized;

  final Map<int, TextPainter> _activePainters = <int, TextPainter>{};
  int _firstActiveIndex = 0;
  int _lastActiveIndex = 0;
  double _lastPositionSeconds = double.nan;

  static const _baseTextStyle = TextStyle(
    fontFamily: 'MiSans',
    fontSize: 19,
    height: 1.2,
    shadows: [
      Shadow(color: Color(0xCC000000), offset: Offset(1, 1)),
    ],
  );

  void updateConfiguration({
    required List<_TvScheduledDanmaku> schedule,
    required double viewportWidth,
    required double topPadding,
  }) {
    if (identical(this.schedule, schedule) &&
        this.viewportWidth == viewportWidth &&
        this.topPadding == topPadding) {
      return;
    }
    disposePainters();
    this.schedule = schedule;
    this.viewportWidth = viewportWidth;
    this.topPadding = topPadding;
    _firstActiveIndex = 0;
    _lastActiveIndex = 0;
    _lastPositionSeconds = double.nan;
  }

  void disposePainters() {
    for (final painter in _activePainters.values) {
      painter.dispose();
    }
    _activePainters.clear();
  }

  int _upperBound(double value) {
    var low = 0;
    var high = schedule.length;
    while (low < high) {
      final middle = low + ((high - low) >> 1);
      if (schedule[middle].startSeconds <= value) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  void _updateActiveRange(double nowSeconds) {
    final earliestSeconds = nowSeconds - _tvDanmakuDurationSeconds;
    final requiresRelocation =
        !_lastPositionSeconds.isFinite ||
        nowSeconds < _lastPositionSeconds ||
        nowSeconds - _lastPositionSeconds > 0.6;

    if (requiresRelocation) {
      _firstActiveIndex = _upperBound(earliestSeconds);
      _lastActiveIndex = _upperBound(nowSeconds);
    } else {
      while (_firstActiveIndex < schedule.length &&
          schedule[_firstActiveIndex].startSeconds <= earliestSeconds) {
        _firstActiveIndex++;
      }
      if (_lastActiveIndex < _firstActiveIndex) {
        _lastActiveIndex = _firstActiveIndex;
      }
      while (_lastActiveIndex < schedule.length &&
          schedule[_lastActiveIndex].startSeconds <= nowSeconds) {
        _lastActiveIndex++;
      }
    }
    _lastPositionSeconds = nowSeconds;

    if (_activePainters.isNotEmpty) {
      final staleKeys = <int>[];
      for (final key in _activePainters.keys) {
        if (key < _firstActiveIndex || key >= _lastActiveIndex) {
          staleKeys.add(key);
        }
      }
      for (final key in staleKeys) {
        _activePainters.remove(key)?.dispose();
      }
    }
  }

  TextPainter _painterFor(int index, _TvScheduledDanmaku entry) {
    final existing = _activePainters[index];
    if (existing != null) return existing;
    final created = TextPainter(
      text: TextSpan(
        text: entry.content,
        style: _baseTextStyle.copyWith(color: entry.color),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();
    _activePainters[index] = created;
    return created;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (!isInitialized() || schedule.isEmpty || viewportWidth <= 0) return;

    final nowSeconds = positionSeconds();
    if (!nowSeconds.isFinite) return;
    _updateActiveRange(nowSeconds);

    for (var index = _firstActiveIndex; index < _lastActiveIndex; index++) {
      final entry = schedule[index];
      final elapsedSeconds = nowSeconds - entry.startSeconds;
      if (elapsedSeconds < 0 || elapsedSeconds >= _tvDanmakuDurationSeconds) {
        continue;
      }
      final painter = _painterFor(index, entry);
      final actualWidth = painter.width;
      final progress = elapsedSeconds / _tvDanmakuDurationSeconds;
      final left = viewportWidth - progress * (viewportWidth + actualWidth);
      painter.paint(
        canvas,
        Offset(left, topPadding + entry.lane * _tvDanmakuLaneHeight),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TvDanmakuPainter oldDelegate) => false;
}

/// 60fps Stopwatch-interpolated, collision-avoidant CustomPainter danmaku layer
/// tuned for low-CPU Android TV hardware (zero per-frame widget rebuilds).
class _TvDanmakuOverlay extends StatefulWidget {
  const _TvDanmakuOverlay({required this.controller, required this.items});

  final MediaKitPlayerController controller;
  final List<DanmakuItem> items;

  @override
  State<_TvDanmakuOverlay> createState() => _TvDanmakuOverlayState();
}

class _TvDanmakuOverlayState extends State<_TvDanmakuOverlay>
    with SingleTickerProviderStateMixin {
  List<_TvScheduledDanmaku> _schedule = const [];
  List<DanmakuItem>? _scheduledItems;
  double _scheduledWidth = -1;
  int _scheduledLaneCount = -1;

  late final AnimationController _frameClock;
  final ValueNotifier<int> _repaintSignal = ValueNotifier<int>(0);
  late Listenable _repaintListenable;
  late _TvDanmakuPainter _painter;
  bool _hadVisibleDanmaku = false;

  final Stopwatch _stopwatch = Stopwatch();
  double _anchorPositionMs = 0;
  double _anchorClockMs = 0;
  double _lastRawPositionMs = -1;
  double _lastRawClockMs = 0;
  double _lastPlaybackSpeed = 1;
  bool _lastPlaying = false;

  @override
  void initState() {
    super.initState();
    _stopwatch.start();
    _frameClock = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    );
    _repaintListenable = Listenable.merge([_frameClock, _repaintSignal]);
    _painter = _TvDanmakuPainter(
      positionSeconds: _estimatedPositionSeconds,
      isInitialized: () => widget.controller.value.isInitialized,
      repaint: _repaintListenable,
    );
    _resetPositionAnchor();
    widget.controller.addListener(_syncFrameClock);
    _syncFrameClock();
  }

  @override
  void didUpdateWidget(covariant _TvDanmakuOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.items, oldWidget.items)) {
      _scheduledItems = null;
    }
    if (!identical(widget.controller, oldWidget.controller)) {
      oldWidget.controller.removeListener(_syncFrameClock);
      widget.controller.addListener(_syncFrameClock);
      _painter.disposePainters();
      _repaintListenable = Listenable.merge([_frameClock, _repaintSignal]);
      _painter = _TvDanmakuPainter(
        positionSeconds: _estimatedPositionSeconds,
        isInitialized: () => widget.controller.value.isInitialized,
        repaint: _repaintListenable,
      );
      _hadVisibleDanmaku = false;
      _resetPositionAnchor();
      _syncFrameClock();
    }
  }

  @override
  void dispose() {
    _painter.disposePainters();
    widget.controller.removeListener(_syncFrameClock);
    _frameClock.dispose();
    _repaintSignal.dispose();
    _stopwatch.stop();
    super.dispose();
  }

  double get _clockMs => _stopwatch.elapsedMicroseconds / 1000.0;

  bool _hasDanmakuAround(double positionSeconds, double speed) {
    if (_schedule.isEmpty) return false;
    final windowStart = positionSeconds - _tvDanmakuDurationSeconds - 0.5;
    final lookahead = (0.75 * speed.clamp(1.0, 3.0)).toDouble();
    final windowEnd = positionSeconds + lookahead;
    var low = 0;
    var high = _schedule.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (_schedule[mid].startSeconds < windowStart) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low < _schedule.length && _schedule[low].startSeconds <= windowEnd;
  }

  void _syncFrameClock({bool allowRepaintSignal = true}) {
    final value = widget.controller.value;
    final posSec = value.position.inMilliseconds / 1000.0;
    final hasNearby =
        value.isInitialized &&
        _hasDanmakuAround(posSec, value.playbackSpeed);
    final shouldAnimate =
        hasNearby && value.isPlaying && !value.isBuffering;

    if (shouldAnimate) {
      _hadVisibleDanmaku = true;
      if (!_frameClock.isAnimating) {
        _resetPositionAnchor();
        _frameClock.repeat();
      }
    } else {
      if (_frameClock.isAnimating) {
        _frameClock.stop();
      }
      if (hasNearby || _hadVisibleDanmaku) {
        _hadVisibleDanmaku = hasNearby;
        if (allowRepaintSignal) {
          _repaintSignal.value++;
        }
      }
    }
  }

  void _setPositionAnchor(
    double positionMs,
    double speed,
    bool playing, {
    double? rawPositionMs,
  }) {
    _anchorPositionMs = positionMs;
    _anchorClockMs = _clockMs;
    _lastRawPositionMs = rawPositionMs ?? positionMs;
    _lastRawClockMs = _anchorClockMs;
    _lastPlaybackSpeed = speed;
    _lastPlaying = playing;
  }

  void _resetPositionAnchor() {
    final value = widget.controller.value;
    _setPositionAnchor(
      value.position.inMilliseconds.toDouble(),
      value.playbackSpeed,
      value.isPlaying && !value.isBuffering,
    );
  }

  /// Smoothly interpolates between 200ms MediaKit position updates at 60fps
  /// while snapping immediately on seeks or play/pause/rate changes.
  double _estimatedPositionSeconds() {
    final value = widget.controller.value;
    final rawPositionMs = value.position.inMilliseconds.toDouble();
    final speed = value.playbackSpeed;
    final playing = value.isPlaying && !value.isBuffering;
    final nowMs = _clockMs;
    final predictedMs =
        _anchorPositionMs +
        (_lastPlaying ? (nowMs - _anchorClockMs) * _lastPlaybackSpeed : 0);

    if (_lastRawPositionMs < 0 || playing != _lastPlaying) {
      _setPositionAnchor(rawPositionMs, speed, playing);
    } else if (speed != _lastPlaybackSpeed) {
      _setPositionAnchor(
        predictedMs,
        speed,
        playing,
        rawPositionMs: rawPositionMs,
      );
    } else if (!playing) {
      _setPositionAnchor(rawPositionMs, speed, false);
    } else if (rawPositionMs != _lastRawPositionMs) {
      final rawElapsedMs = (nowMs - _lastRawClockMs)
          .clamp(1.0, double.infinity)
          .toDouble();
      final rawDeltaMs = rawPositionMs - _lastRawPositionMs;
      final expectedDeltaMs = rawElapsedMs * speed;
      final errorMs = rawPositionMs - predictedMs;
      final seekThresholdMs = (expectedDeltaMs.abs() * 1.2 + 500)
          .clamp(1200.0, 5000.0)
          .toDouble();
      final seekDetected =
          rawDeltaMs < -250 ||
          (rawDeltaMs - expectedDeltaMs).abs() > seekThresholdMs;
      if (seekDetected) {
        _setPositionAnchor(rawPositionMs, speed, true);
      } else {
        // Only nudge gently forward so scrolling text never steps backward.
        final forwardCorrectionMs = errorMs > 0
            ? (errorMs * 0.12).clamp(0.0, 80.0).toDouble()
            : 0.0;
        _setPositionAnchor(
          predictedMs + forwardCorrectionMs,
          speed,
          true,
          rawPositionMs: rawPositionMs,
        );
      }
    }

    final positionMs =
        _anchorPositionMs +
        (_lastPlaying ? (_clockMs - _anchorClockMs) * _lastPlaybackSpeed : 0);
    return positionMs / 1000.0;
  }

  Color _parseColor(String raw) {
    final rgb = RegExp(
      r'rgb\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)',
      caseSensitive: false,
    ).firstMatch(raw);
    if (rgb != null) {
      return Color.fromARGB(
        235,
        int.parse(rgb.group(1)!).clamp(0, 255).toInt(),
        int.parse(rgb.group(2)!).clamp(0, 255).toInt(),
        int.parse(rgb.group(3)!).clamp(0, 255).toInt(),
      );
    }
    final hex = raw.trim().replaceFirst('#', '');
    final parsed = int.tryParse(hex, radix: 16);
    if (parsed != null && (hex.length == 6 || hex.length == 8)) {
      return Color(hex.length == 6 ? (0xEB000000 | parsed) : parsed);
    }
    return const Color(0xEBFFFFFF);
  }

  /// Fast O(n) width approximation for instant collision scheduling without
  /// stalling low-end TV CPUs on thousands of danmaku items.
  double _estimateTextWidth(String content) {
    var width = 0.0;
    for (final rune in content.runes) {
      width += rune > 0x2E80 ? 19.5 : 11.0;
    }
    return width;
  }

  bool _canFollow({
    required _TvDanmakuLaneTail previous,
    required double startSeconds,
    required double width,
    required double viewportWidth,
  }) {
    final delta = startSeconds - previous.startSeconds;
    if (delta >= _tvDanmakuDurationSeconds) return true;
    if (delta <= 0) return false;

    final previousSpeed =
        (viewportWidth + previous.width) / _tvDanmakuDurationSeconds;
    final nextSpeed = (viewportWidth + width) / _tvDanmakuDurationSeconds;
    final gapAtStart = delta * previousSpeed - previous.width;
    final previousRemaining = _tvDanmakuDurationSeconds - delta;
    final gapWhenPreviousExits = viewportWidth - previousRemaining * nextSpeed;
    return gapAtStart >= _tvDanmakuGap && gapWhenPreviousExits >= _tvDanmakuGap;
  }

  void _ensureSchedule(double viewportWidth, int laneCount) {
    if (identical(_scheduledItems, widget.items) &&
        _scheduledWidth == viewportWidth &&
        _scheduledLaneCount == laneCount) {
      return;
    }

    final parsedItems =
        widget.items
            .map((item) => (item: item, time: double.tryParse(item.vTime)))
            .where(
              (entry) =>
                  entry.time != null &&
                  entry.time! >= 0 &&
                  entry.item.content.trim().isNotEmpty,
            )
            .toList()
          ..sort((left, right) {
            final byTime = left.time!.compareTo(right.time!);
            return byTime != 0 ? byTime : left.item.id.compareTo(right.item.id);
          });

    final laneTails = List<_TvDanmakuLaneTail?>.filled(laneCount, null);
    final schedule = <_TvScheduledDanmaku>[];
    for (final entry in parsedItems) {
      final content = entry.item.content.trim();
      final width = _estimateTextWidth(content);
      final startSeconds = entry.time!;
      int? selectedLane;
      for (var lane = 0; lane < laneCount; lane++) {
        final previous = laneTails[lane];
        if (previous == null ||
            _canFollow(
              previous: previous,
              startSeconds: startSeconds,
              width: width,
              viewportWidth: viewportWidth,
            )) {
          selectedLane = lane;
          break;
        }
      }
      if (selectedLane == null) continue;
      laneTails[selectedLane] = _TvDanmakuLaneTail(
        startSeconds: startSeconds,
        width: width,
      );
      schedule.add(
        _TvScheduledDanmaku(
          startSeconds: startSeconds,
          width: width,
          lane: selectedLane,
          content: content,
          color: _parseColor(entry.item.color),
        ),
      );
    }

    _scheduledItems = widget.items;
    _scheduledWidth = viewportWidth;
    _scheduledLaneCount = laneCount;
    _schedule = schedule;
    _syncFrameClock(allowRepaintSignal: false);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) {
          const topPadding = 32.0;
          final usableHeight = (constraints.maxHeight * 0.52) - topPadding;
          final laneCount = (usableHeight / _tvDanmakuLaneHeight)
              .floor()
              .clamp(3, _tvDanmakuMaxLanes);
          _ensureSchedule(constraints.maxWidth, laneCount);
          _painter.updateConfiguration(
            schedule: _schedule,
            viewportWidth: constraints.maxWidth,
            topPadding: topPadding,
          );
          return CustomPaint(
            painter: _painter,
            size: Size(constraints.maxWidth, constraints.maxHeight),
          );
        },
      ),
    );
  }
}
