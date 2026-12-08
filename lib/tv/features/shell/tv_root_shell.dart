import 'dart:async';

import 'package:bears_video/common/widgets/app_vector_icon.dart';
import 'package:bears_video/features/svg/bears_svg.dart';
import 'package:bears_video/tv/features/channels/tv_channels_screen.dart';
import 'package:bears_video/tv/features/home/tv_home_screen.dart';
import 'package:bears_video/tv/features/library/tv_library_screens.dart';
import 'package:bears_video/tv/features/search/tv_search_screen.dart';
import 'package:bears_video/tv/features/shell/tv_shell_providers.dart';
import 'package:bears_video/tv/theme/tv_theme.dart';
import 'package:bears_video/tv/widgets/tv_channel_catalog.dart';
import 'package:bears_video/tv/widgets/tv_focusable.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

class _TvTopTabEntry {
  const _TvTopTabEntry({
    required this.id,
    required this.label,
    required this.destination,
    this.channelTypeId,
  });

  final String id;
  final String label;
  final TvDestination destination;
  final int? channelTypeId;
}

class _TvUtilityEntry {
  const _TvUtilityEntry({
    required this.destination,
    required this.label,
    this.icon,
    this.svg,
  });

  final TvDestination destination;
  final String label;
  final AppVectorIconData? icon;
  final String? svg;
}

final List<_TvTopTabEntry> _tvTopTabs = [
  const _TvTopTabEntry(
    id: 'home',
    label: '推荐',
    destination: TvDestination.home,
  ),
  for (final channel in tvChannelCatalog)
    _TvTopTabEntry(
      id: 'channel_${channel.typeId}',
      label: channel.label,
      destination: TvDestination.channels,
      channelTypeId: channel.typeId,
    ),
];

final List<_TvUtilityEntry> _tvUtilityEntries = [
  const _TvUtilityEntry(
    destination: TvDestination.search,
    label: '搜索',
    icon: AppVectorIcons.search,
  ),
  _TvUtilityEntry(
    destination: TvDestination.history,
    label: '历史',
    svg: BearsSVG.historySVG,
  ),
  const _TvUtilityEntry(
    destination: TvDestination.favorites,
    label: '收藏',
    icon: AppVectorIcons.star,
  ),
  _TvUtilityEntry(
    destination: TvDestination.downloads,
    label: '离线',
    svg: BearsSVG.fileDownloadSVG,
  ),
];

/// Bilibili TV (云视听小电视) style root shell with a sleek unified top
/// navigation bar:
/// - Left: Bears pink TV emblem
/// - Center: Horizontal channel tabs (推荐 / 电影 / 电视剧 / 综艺 / 动漫 / 纪录片 / 少儿)
/// - Right: Quick utility pills (搜索 / 历史 / 收藏 / 离线) + live clock
///
/// Pressing Back from content jumps focus back to the active top bar item;
/// pressing Back twice on the top bar exits cleanly.
class TvRootShell extends ConsumerStatefulWidget {
  const TvRootShell({super.key});

  @override
  ConsumerState<TvRootShell> createState() => _TvRootShellState();
}

class _TvRootShellState extends ConsumerState<TvRootShell> {
  final FocusScopeNode _topBarScopeNode = FocusScopeNode(
    debugLabel: 'tv-topbar',
  );
  late final Map<TvDestination, FocusScopeNode> _destinationScopeNodes;
  late final Map<String, FocusNode> _tabFocusNodes;
  late final Map<TvDestination, FocusNode> _utilityFocusNodes;
  bool _topBarFocused = false;
  DateTime? _lastBackPressedAt;
  DateTime _now = DateTime.now();
  Timer? _clockTimer;

  @override
  void initState() {
    super.initState();
    _destinationScopeNodes = {
      for (final destination in TvDestination.values)
        destination: FocusScopeNode(
          debugLabel: 'tv-content-${destination.name}',
          onKeyEvent: _handleContentScopeKeyEvent,
        ),
    };
    _tabFocusNodes = {
      for (final tab in _tvTopTabs)
        tab.id: FocusNode(debugLabel: 'tv-tab-${tab.id}'),
    };
    _utilityFocusNodes = {
      for (final util in _tvUtilityEntries)
        util.destination: FocusNode(
          debugLabel: 'tv-util-${util.destination.name}',
        ),
    };
    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    for (final node in _destinationScopeNodes.values) {
      node.dispose();
    }
    for (final node in _tabFocusNodes.values) {
      node.dispose();
    }
    for (final node in _utilityFocusNodes.values) {
      node.dispose();
    }
    _topBarScopeNode.dispose();
    super.dispose();
  }

  void _focusTopBar() {
    final destination = ref.read(tvDestinationProvider);
    final activeTypeId = ref.read(tvSelectedChannelTypeIdProvider);
    FocusNode? target;
    if (destination == TvDestination.home) {
      target = _tabFocusNodes['home'];
    } else if (destination == TvDestination.channels) {
      target = _tabFocusNodes['channel_$activeTypeId'];
    } else {
      target = _utilityFocusNodes[destination];
    }
    if (target != null && target.canRequestFocus) {
      target.requestFocus();
    } else {
      _topBarScopeNode.requestFocus();
    }
  }

  FocusNode? _findFirstFocusable(FocusScopeNode scope) {
    for (final node in scope.traversalDescendants) {
      if (node is! FocusScopeNode &&
          node.canRequestFocus &&
          !node.skipTraversal) {
        return node;
      }
    }
    return null;
  }

  KeyEventResult _handleContentScopeKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final primary = FocusManager.instance.primaryFocus;
    if (key == LogicalKeyboardKey.arrowUp) {
      if (primary == null || primary == node) {
        _focusTopBar();
        return KeyEventResult.handled;
      }
      if (primary.focusInDirection(TraversalDirection.up)) {
        return KeyEventResult.handled;
      }
      _focusTopBar();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown &&
        primary == node &&
        node is FocusScopeNode) {
      final first = _findFirstFocusable(node);
      if (first != null) {
        first.requestFocus();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _focusContent() {
    final destination = ref.read(tvDestinationProvider);
    final scope = _destinationScopeNodes[destination];
    if (scope == null) return;

    final immediate = _findFirstFocusable(scope);
    if (immediate != null) {
      immediate.requestFocus();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ref.read(tvDestinationProvider) != destination) return;
      _findFirstFocusable(scope)?.requestFocus();
    });
  }

  void _selectTopTab(_TvTopTabEntry tab) {
    if (tab.channelTypeId != null) {
      ref.read(tvSelectedChannelTypeIdProvider.notifier).state =
          tab.channelTypeId!;
    }
    ref.read(tvDestinationProvider.notifier).state = tab.destination;
  }

  void _selectUtility(TvDestination destination) {
    ref.read(tvDestinationProvider.notifier).state = destination;
    if (destination == TvDestination.history ||
        destination == TvDestination.favorites ||
        destination == TvDestination.downloads) {
      ref.read(tvLibraryRefreshTickProvider.notifier).state++;
    }
  }

  void _handleRootPop(bool didPop, Object? result) {
    if (didPop) return;
    if (!_topBarFocused) {
      _focusTopBar();
      return;
    }
    final now = DateTime.now();
    if (_lastBackPressedAt != null &&
        now.difference(_lastBackPressedAt!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBackPressedAt = now;
    showTvNotice(context, '再按一次返回键退出 Bears');
  }

  @override
  Widget build(BuildContext context) {
    final currentDestination = ref.watch(tvDestinationProvider);
    final selectedChannelTypeId = ref.watch(tvSelectedChannelTypeIdProvider);
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final compact = viewportWidth < 980;
    final clockText =
        '${_now.hour.toString().padLeft(2, '0')}:${_now.minute.toString().padLeft(2, '0')}';

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _handleRootPop,
      child: Scaffold(
        backgroundColor: TvColors.canvas,
        body: Column(
          children: [
            FocusScope(
              node: _topBarScopeNode,
              onFocusChange: (focused) {
                if (_topBarFocused != focused) {
                  setState(() => _topBarFocused = focused);
                }
              },
              child: Container(
                height: compact ? 58 : 68,
                padding: EdgeInsets.symmetric(horizontal: compact ? 20 : 36),
                decoration: const BoxDecoration(
                  color: TvColors.rail,
                  border: Border(
                    bottom: BorderSide(color: TvColors.borderSubtle),
                  ),
                ),
                child: Row(
                  children: [
                    _BiliBrandBadge(compact: compact),
                    SizedBox(width: compact ? 12 : 24),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (var i = 0; i < _tvTopTabs.length; i++) ...[
                              _BiliTopNavTab(
                                entry: _tvTopTabs[i],
                                focusNode: _tabFocusNodes[_tvTopTabs[i].id]!,
                                autofocus: _tvTopTabs[i].id == 'home',
                                compact: compact,
                                selected: _isTabSelected(
                                  _tvTopTabs[i],
                                  currentDestination,
                                  selectedChannelTypeId,
                                ),
                                onFocusSelected: () =>
                                    _selectTopTab(_tvTopTabs[i]),
                                onPressed: () {
                                  _selectTopTab(_tvTopTabs[i]);
                                  _focusContent();
                                },
                                onMoveDown: _focusContent,
                              ),
                              if (i != _tvTopTabs.length - 1)
                                SizedBox(width: compact ? 4 : 8),
                            ],
                          ],
                        ),
                      ),
                    ),
                    SizedBox(width: compact ? 8 : 18),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < _tvUtilityEntries.length; i++) ...[
                          _BiliUtilityPill(
                            entry: _tvUtilityEntries[i],
                            focusNode:
                                _utilityFocusNodes[_tvUtilityEntries[i]
                                    .destination]!,
                            selected:
                                currentDestination ==
                                _tvUtilityEntries[i].destination,
                            compact: compact,
                            onFocusSelected: () =>
                                _selectUtility(_tvUtilityEntries[i].destination),
                            onPressed: () {
                              _selectUtility(_tvUtilityEntries[i].destination);
                              _focusContent();
                            },
                            onMoveDown: _focusContent,
                          ),
                          if (i != _tvUtilityEntries.length - 1)
                            SizedBox(width: compact ? 6 : 8),
                        ],
                        if (!compact) ...[
                          const SizedBox(width: 16),
                          Text(
                            clockText,
                            style: const TextStyle(
                              fontSize: 15,
                              color: TvColors.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: _TvDestinationContent(
                destination: currentDestination,
                destinationScopeNodes: _destinationScopeNodes,
                onRequestTopBarFocus: _focusTopBar,
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _isTabSelected(
    _TvTopTabEntry tab,
    TvDestination currentDestination,
    int selectedChannelTypeId,
  ) {
    if (tab.destination == TvDestination.home) {
      return currentDestination == TvDestination.home;
    }
    return currentDestination == TvDestination.channels &&
        tab.channelTypeId == selectedChannelTypeId;
  }
}

class _BiliBrandBadge extends StatelessWidget {
  const _BiliBrandBadge({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: compact ? 32 : 36,
          height: compact ? 32 : 36,
          decoration: BoxDecoration(
            color: TvColors.primary,
            borderRadius: BorderRadius.circular(10),
          ),
          child: const AppVectorIcon(
            AppVectorIcons.play,
            color: Colors.white,
            size: 18,
          ),
        ),
        if (!compact) ...[
          const SizedBox(width: 10),
          const Text(
            'Bears',
            style: TextStyle(fontSize: 20, color: TvColors.textPrimary),
          ),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: TvColors.primarySoft,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: TvColors.primary.withValues(alpha: 0.5),
              ),
            ),
            child: const Text(
              'TV',
              style: TextStyle(
                fontSize: 11,
                height: 1.1,
                color: TvColors.primary,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _BiliTopNavTab extends StatelessWidget {
  const _BiliTopNavTab({
    required this.entry,
    required this.focusNode,
    required this.autofocus,
    required this.compact,
    required this.selected,
    required this.onFocusSelected,
    required this.onPressed,
    required this.onMoveDown,
  });

  final _TvTopTabEntry entry;
  final FocusNode focusNode;
  final bool autofocus;
  final bool compact;
  final bool selected;
  final VoidCallback onFocusSelected;
  final VoidCallback onPressed;
  final VoidCallback onMoveDown;

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      selected: selected,
      semanticLabel: entry.label,
      scaleOnFocus: 1.05,
      ensureVisible: true,
      borderRadius: BorderRadius.circular(999),
      onPressed: onPressed,
      onFocusChange: (focused) {
        if (focused) onFocusSelected();
      },
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.arrowDown) {
          onMoveDown();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      builder: (context, focused) {
        final bg = focused
            ? TvColors.primary
            : selected
            ? TvColors.surfaceSelected
            : Colors.transparent;
        final textColor = focused
            ? Colors.white
            : selected
            ? TvColors.primary
            : TvColors.textSecondary;

        return Container(
          height: compact ? 38 : 42,
          padding: EdgeInsets.symmetric(horizontal: compact ? 13 : 16),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: focused ? TvColors.focus : Colors.transparent,
              width: focused ? 2 : 1,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                entry.label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: compact ? 15 : 16,
                  height: 1.15,
                  color: textColor,
                ),
              ),
              if (selected && !focused) ...[
                const SizedBox(height: 3),
                Container(
                  width: 16,
                  height: 2.5,
                  decoration: BoxDecoration(
                    color: TvColors.primary,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _BiliUtilityPill extends StatelessWidget {
  const _BiliUtilityPill({
    required this.entry,
    required this.focusNode,
    required this.selected,
    required this.compact,
    required this.onFocusSelected,
    required this.onPressed,
    required this.onMoveDown,
  });

  final _TvUtilityEntry entry;
  final FocusNode focusNode;
  final bool selected;
  final bool compact;
  final VoidCallback onFocusSelected;
  final VoidCallback onPressed;
  final VoidCallback onMoveDown;

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      focusNode: focusNode,
      selected: selected,
      semanticLabel: entry.label,
      scaleOnFocus: 1.06,
      ensureVisible: false,
      borderRadius: BorderRadius.circular(999),
      onPressed: onPressed,
      onFocusChange: (focused) {
        if (focused) onFocusSelected();
      },
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.arrowDown) {
          onMoveDown();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      builder: (context, focused) {
        final bg = focused
            ? TvColors.primary
            : selected
            ? TvColors.surfaceSelected
            : TvColors.surface;
        final fg = focused
            ? Colors.white
            : selected
            ? TvColors.primary
            : TvColors.textSecondary;

        return Container(
          height: compact ? 36 : 40,
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 13),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: focused
                  ? TvColors.focus
                  : selected
                  ? TvColors.primary
                  : TvColors.borderSubtle,
              width: focused ? 2 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (entry.icon != null)
                AppVectorIcon(entry.icon!, size: 17, color: fg)
              else if (entry.svg != null)
                SvgPicture.string(
                  entry.svg!,
                  width: 17,
                  height: 17,
                  colorFilter: ColorFilter.mode(fg, BlendMode.srcIn),
                ),
              if (!compact) ...[
                const SizedBox(width: 6),
                Text(
                  entry.label,
                  style: TextStyle(fontSize: 14, color: fg),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _TvDestinationContent extends StatelessWidget {
  const _TvDestinationContent({
    required this.destination,
    required this.destinationScopeNodes,
    required this.onRequestTopBarFocus,
  });

  final TvDestination destination;
  final Map<TvDestination, FocusScopeNode> destinationScopeNodes;
  final VoidCallback onRequestTopBarFocus;

  Widget _wrapPage(TvDestination pageDestination, Widget child) {
    final active = destination == pageDestination;
    return ExcludeFocus(
      excluding: !active,
      child: IgnorePointer(
        ignoring: !active,
        child: FocusScope(
          node: destinationScopeNodes[pageDestination],
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return IndexedStack(
      index: destination.index,
      children: [
        _wrapPage(
          TvDestination.home,
          TvHomeScreen(onRequestRailFocus: onRequestTopBarFocus),
        ),
        _wrapPage(
          TvDestination.channels,
          TvChannelsScreen(onRequestRailFocus: onRequestTopBarFocus),
        ),
        _wrapPage(
          TvDestination.search,
          TvSearchScreen(onRequestRailFocus: onRequestTopBarFocus),
        ),
        _wrapPage(
          TvDestination.history,
          TvHistoryScreen(onRequestRailFocus: onRequestTopBarFocus),
        ),
        _wrapPage(
          TvDestination.favorites,
          TvFavoritesScreen(onRequestRailFocus: onRequestTopBarFocus),
        ),
        _wrapPage(
          TvDestination.downloads,
          TvDownloadsScreen(onRequestRailFocus: onRequestTopBarFocus),
        ),
      ],
    );
  }
}
