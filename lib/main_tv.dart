import 'package:bears_video/common/app/app_bootstrap.dart';
import 'package:bears_video/tv/features/shell/tv_root_shell.dart';
import 'package:bears_video/tv/platform/tv_app_platform_controller.dart';
import 'package:bears_video/tv/theme/tv_theme.dart';

Future<void> main() => bootstrapApplication(
  platformController: TvAppPlatformController(),
  rootShell: const TvRootShell(),
  theme: buildTvTheme(),
  shortcuts: tvGlobalShortcuts,
);
