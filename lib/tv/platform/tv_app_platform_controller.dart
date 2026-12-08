import 'package:bears_video/common/platform/app_platform_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Platform controller tailored for 16:9 landscape Android TV hardware.
final class TvAppPlatformController implements AppPlatformController {
  bool _playbackActive = false;
  Future<void> _wakelockUpdate = Future<void>.value();

  @override
  Future<void> initialize() async {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  Future<void> presentFullScreen(
    BuildContext context,
    Route<void> route,
  ) async {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (!context.mounted) return;
    await Navigator.of(context).push(route);
  }

  @override
  Future<void> dismissFullScreen(BuildContext context) async {
    final navigator = Navigator.of(context);
    if (navigator.mounted && navigator.canPop()) {
      navigator.pop();
    }
  }

  @override
  Future<void> setPlaybackActive(bool active) {
    _playbackActive = active;
    _wakelockUpdate = _wakelockUpdate.catchError((Object _) {}).then((_) async {
      try {
        await WakelockPlus.toggle(enable: _playbackActive);
      } catch (error) {
        debugPrint('更新电视端屏幕常亮状态失败: $error');
      }
    });
    return _wakelockUpdate;
  }

  @override
  double episodeDrawerWidth(double viewportWidth) =>
      (viewportWidth * 0.36).clamp(380.0, 520.0).toDouble();

  @override
  Widget wrapFullScreenShortcuts({
    required Widget child,
    required VoidCallback seekBackward,
    required VoidCallback seekForward,
  }) {
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.arrowLeft): seekBackward,
        const SingleActivator(LogicalKeyboardKey.arrowRight): seekForward,
        const SingleActivator(LogicalKeyboardKey.mediaRewind): seekBackward,
        const SingleActivator(LogicalKeyboardKey.mediaFastForward): seekForward,
      },
      child: Focus(autofocus: true, child: child),
    );
  }
}
