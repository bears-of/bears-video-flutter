import 'dart:async';
import 'dart:io';

import 'package:bears_video/common/widgets/app_vector_icon.dart';
import 'package:bears_video/features/home/home_channel_navigation.dart';
import 'package:bears_video/features/search/search_providers.dart';
import 'package:bears_video/src/rust/models/search_result.dart';
import 'package:bears_video/tv/features/player/tv_video_detail_page.dart';
import 'package:bears_video/tv/features/shell/tv_shell_providers.dart';
import 'package:bears_video/tv/theme/tv_theme.dart';
import 'package:bears_video/tv/widgets/tv_focusable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

const _tvImeChannel = MethodChannel('com.bearsof.bears_video/tv_ime');

const _tvKeyboardKeys = <String>[
  'A', 'B', 'C', 'D', 'E', 'F',
  'G', 'H', 'I', 'J', 'K', 'L',
  'M', 'N', 'O', 'P', 'Q', 'R',
  'S', 'T', 'U', 'V', 'W', 'X',
  'Y', 'Z', '0', '1', '2', '3',
  '4', '5', '6', '7', '8', '9',
];

/// Two-pane Android TV Search screen:
/// Left pane: Query display, system keyboard / voice IME input, built-in
/// D-pad A-Z/0-9 keyboard, and search history.
/// Right pane: Category tabs + multi-column paginated search result grid.
class TvSearchScreen extends ConsumerStatefulWidget {
  const TvSearchScreen({super.key, required this.onRequestRailFocus});

  final VoidCallback onRequestRailFocus;

  @override
  ConsumerState<TvSearchScreen> createState() => _TvSearchScreenState();
}

class _TvSearchScreenState extends ConsumerState<TvSearchScreen> {
  final TextEditingController _inputController = TextEditingController();
  late final FocusNode _textFieldFocusNode;
  final FocusNode _searchButtonFocusNode = FocusNode(
    debugLabel: 'tv-search-submit',
  );
  final FocusNode _firstKeyFocusNode = FocusNode(debugLabel: 'tv-search-key-A');
  Timer? _imeAutoShowTimer;

  List<String> _history = const [];
  List<SearchVodItem> _results = const [];
  String? _submittedQuery;
  Object? _error;
  int _selectedTypeIndex = 0;
  int _nextPage = 1;
  int _requestGeneration = 0;
  bool _isLoading = false;
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _textFieldFocusNode = FocusNode(
      debugLabel: 'tv-search-ime',
      onKeyEvent: _handleInputKeyEvent,
    )..addListener(_onInputFocusChanged);
    unawaited(_loadHistory());
  }

  @override
  void dispose() {
    _imeAutoShowTimer?.cancel();
    unawaited(_requestTvImeHide());
    _textFieldFocusNode
      ..removeListener(_onInputFocusChanged)
      ..dispose();
    _searchButtonFocusNode.dispose();
    _firstKeyFocusNode.dispose();
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _requestTvImeShow({bool forceWarmup = false}) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _tvImeChannel.invokeMethod<bool>('showIme', <String, Object>{
        'forceWarmup': forceWarmup,
      });
    } on MissingPluginException {
      // Ignore in widget tests or non-Android hosts.
    } catch (error) {
      debugPrint('唤起电视系统输入法失败: $error');
    }
  }

  Future<void> _requestTvImeHide() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _tvImeChannel.invokeMethod<bool>('hideIme');
    } on MissingPluginException {
      // Ignore in widget tests or non-Android hosts.
    } catch (_) {}
  }

  void _onInputFocusChanged() {
    _imeAutoShowTimer?.cancel();
    if (_textFieldFocusNode.hasFocus) {
      // Brief settle delay so quickly pressing ArrowDown past the search box
      // to reach the built-in A-Z keyboard does not needlessly summon the IME.
      _imeAutoShowTimer = Timer(const Duration(milliseconds: 140), () {
        if (mounted && _textFieldFocusNode.hasFocus) {
          unawaited(_requestTvImeShow());
        }
      });
    } else {
      unawaited(_requestTvImeHide());
    }
    if (mounted) setState(() {});
  }

  KeyEventResult _handleInputKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _imeAutoShowTimer?.cancel();
      unawaited(_requestTvImeHide());
      if (_searchButtonFocusNode.canRequestFocus) {
        _searchButtonFocusNode.requestFocus();
      } else {
        _firstKeyFocusNode.requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _imeAutoShowTimer?.cancel();
      unawaited(_requestTvImeHide());
      widget.onRequestRailFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA) {
      if (_inputController.text.trim().isNotEmpty) {
        _submitSearch();
      } else {
        _imeAutoShowTimer?.cancel();
        unawaited(
          SystemChannels.textInput.invokeMethod<void>('TextInput.show'),
        );
        unawaited(_requestTvImeShow());
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _loadHistory() async {
    try {
      final history = await ref
          .read(searchHistoryRepositoryProvider)
          .getRecent(limit: 12);
      if (mounted) setState(() => _history = history);
    } catch (error) {
      debugPrint('读取电视端搜索历史失败: $error');
    }
  }

  Future<void> _clearHistory() async {
    final confirmed = await showTvConfirmDialog(
      context: context,
      title: '清空搜索历史',
      message: '确定清除所有历史搜索词吗？',
      confirmLabel: '清空',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await ref.read(searchHistoryRepositoryProvider).clear();
    if (mounted) setState(() => _history = const []);
  }

  void _appendCharacter(String char) {
    final next = '${_inputController.text}$char';
    _inputController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    setState(() {});
  }

  void _backspace() {
    final current = _inputController.text;
    if (current.isEmpty) return;
    final next = current.substring(0, current.length - 1);
    _inputController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    setState(() {});
  }

  void _clearInput() {
    _inputController.clear();
    setState(() {
      _submittedQuery = null;
      _results = const [];
      _error = null;
      _selectedTypeIndex = 0;
    });
  }

  void _submitSearch([String? keyword]) {
    final query = (keyword ?? _inputController.text).trim();
    if (query.isEmpty) return;
    if (_inputController.text != query) {
      _inputController.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
    }
    _textFieldFocusNode.unfocus();
    setState(() {
      _submittedQuery = query;
      _selectedTypeIndex = 0;
    });
    unawaited(() async {
      try {
        await ref.read(searchHistoryRepositoryProvider).save(query);
        await _loadHistory();
      } catch (error) {
        debugPrint('保存电视端搜索历史失败: $error');
      }
    }());
    _restartSearch(refresh: true);
  }

  void _selectType(int index) {
    if (_selectedTypeIndex == index) return;
    setState(() => _selectedTypeIndex = index);
    _restartSearch();
  }

  void _restartSearch({bool refresh = false}) {
    _requestGeneration++;
    setState(() {
      _results = const [];
      _error = null;
      _nextPage = 1;
      _hasMore = true;
      _isLoading = false;
    });
    unawaited(_loadNextPage(refresh: refresh));
  }

  Future<void> _loadNextPage({bool refresh = false}) async {
    final query = _submittedQuery;
    if (query == null || _isLoading || !_hasMore) return;
    final generation = _requestGeneration;
    final page = _nextPage;
    final typeId = homeChannelTypes[_selectedTypeIndex].typeId;
    final request = SearchRequest(
      pg: BigInt.from(page),
      tid: typeId == null ? null : BigInt.from(typeId),
      text: query,
      token: '',
    );

    setState(() {
      _isLoading = true;
      _error = null;
    });
    if (refresh) ref.invalidate(searchVodListProvider(request));

    try {
      final nextItems = await ref.read(searchVodListProvider(request).future);
      if (!mounted || generation != _requestGeneration) return;
      if (nextItems.isEmpty) {
        setState(() => _hasMore = false);
        return;
      }
      final known = _results.map((item) => item.vodId).toSet();
      final unique = nextItems.where((item) => known.add(item.vodId)).toList();
      setState(() {
        _results = [..._results, ...unique];
        _nextPage = page + 1;
        if (unique.isEmpty) _hasMore = false;
      });
    } catch (error) {
      if (mounted && generation == _requestGeneration) {
        setState(() => _error = error);
      }
    } finally {
      if (mounted && generation == _requestGeneration) {
        setState(() => _isLoading = false);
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(36, 24, 36, 20),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final leftWidth = (constraints.maxWidth * 0.38).clamp(264.0, 368.0);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: leftWidth,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '搜索片库',
                    style: TextStyle(fontSize: 28, color: TvColors.textPrimary),
                  ),
                  const SizedBox(height: 16),
                  AnimatedContainer(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 150),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: _textFieldFocusNode.hasFocus
                          ? TvColors.surfaceElevated
                          : TvColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _textFieldFocusNode.hasFocus
                            ? TvColors.focus
                            : TvColors.border,
                        width: _textFieldFocusNode.hasFocus ? 2.5 : 1,
                      ),
                      boxShadow: _textFieldFocusNode.hasFocus
                          ? const [
                              BoxShadow(
                                color: Color(0x6605060A),
                                blurRadius: 18,
                                offset: Offset(0, 8),
                              ),
                            ]
                          : null,
                    ),
                    child: TextField(
                      controller: _inputController,
                      focusNode: _textFieldFocusNode,
                      textInputAction: TextInputAction.search,
                      style: const TextStyle(
                        fontSize: 17,
                        color: TvColors.textPrimary,
                      ),
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        hintText: _textFieldFocusNode.hasFocus
                            ? '按确认键呼出输入法，按下键使用字母键盘'
                            : '输入拼音首字母、片名或遥控语音输入',
                        hintStyle: TextStyle(
                          fontSize: 14,
                          color: _textFieldFocusNode.hasFocus
                              ? TvColors.textSecondary
                              : TvColors.textMuted,
                        ),
                        prefixIcon: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: AppVectorIcon(
                            AppVectorIcons.search,
                            size: 20,
                            color: _textFieldFocusNode.hasFocus
                                ? TvColors.primary
                                : TvColors.textSecondary,
                          ),
                        ),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                      ),
                      onChanged: (_) => setState(() {}),
                      onSubmitted: _submitSearch,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TvActionButton(
                          focusNode: _searchButtonFocusNode,
                          label: '搜索',
                          icon: AppVectorIcons.search,
                          variant: TvButtonVariant.primary,
                          height: 44,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          onPressed: _inputController.text.trim().isEmpty
                              ? null
                              : () => _submitSearch(),
                        ),
                      ),
                      const SizedBox(width: 10),
                      TvActionButton(
                        label: '退格',
                        variant: TvButtonVariant.secondary,
                        height: 44,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        onPressed: _inputController.text.isEmpty
                            ? null
                            : _backspace,
                      ),
                      const SizedBox(width: 10),
                      TvActionButton(
                        label: '清空',
                        variant: TvButtonVariant.subtle,
                        height: 44,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        onPressed:
                            _inputController.text.isEmpty &&
                                _submittedQuery == null
                            ? null
                            : _clearInput,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _tvKeyboardKeys.length,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 6,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          childAspectRatio: 1.15,
                        ),
                    itemBuilder: (context, index) {
                      final keyLabel = _tvKeyboardKeys[index];
                      return TvFocusable(
                        focusNode: index == 0 ? _firstKeyFocusNode : null,
                        semanticLabel: '输入 $keyLabel',
                        scaleOnFocus: 1.08,
                        borderRadius: BorderRadius.circular(8),
                        onPressed: () => _appendCharacter(keyLabel),
                        builder: (context, focused) {
                          return Container(
                            decoration: BoxDecoration(
                              color: focused
                                  ? TvColors.primary
                                  : TvColors.surface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: focused
                                    ? Colors.white
                                    : TvColors.borderSubtle,
                                width: focused ? 2 : 1,
                              ),
                            ),
                            child: Center(
                              child: Text(
                                keyLabel,
                                style: TextStyle(
                                  fontSize: 17,
                                  color: focused
                                      ? Colors.white
                                      : TvColors.textPrimary,
                                ),
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                  if (_history.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        const Text(
                          '搜索历史',
                          style: TextStyle(
                            fontSize: 16,
                            color: TvColors.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        TvActionButton(
                          label: '清空历史',
                          icon: AppVectorIcons.trash,
                          variant: TvButtonVariant.subtle,
                          height: 34,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          onPressed: _clearHistory,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final keyword in _history)
                          TvChoiceChip(
                            label: keyword,
                            height: 36,
                            selected: _submittedQuery == keyword,
                            onPressed: () => _submitSearch(keyword),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 32),
          Expanded(
            child: _submittedQuery == null
                ? _TvSearchIdlePlaceholder(
                    hasHistory: _history.isNotEmpty,
                    recentKeywords: _history.take(6).toList(),
                    onSelectKeyword: _submitSearch,
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            '“$_submittedQuery” 的搜索结果',
                            style: const TextStyle(
                              fontSize: 22,
                              color: TvColors.textPrimary,
                            ),
                          ),
                          const Spacer(),
                          if (_results.isNotEmpty)
                            Text(
                              '已加载 ${_results.length} 部',
                              style: const TextStyle(
                                fontSize: 14,
                                color: TvColors.textMuted,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 42,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: homeChannelTypes.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(width: 8),
                          itemBuilder: (context, index) {
                            final channel = homeChannelTypes[index];
                            final label = index == 0 ? '全部' : channel.label;
                            return TvChoiceChip(
                              label: label,
                              height: 38,
                              selected: _selectedTypeIndex == index,
                              onPressed: () => _selectType(index),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 16),
                      Expanded(child: _buildSearchResults()),
                    ],
                  ),
          ),
        ],
      );
        },
      ),
    );
  }

  Widget _buildSearchResults() {
    if (_isLoading && _results.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _results.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '搜索请求失败',
              style: TextStyle(fontSize: 20, color: TvColors.textPrimary),
            ),
            const SizedBox(height: 8),
            Text(
              '$_error',
              style: const TextStyle(
                fontSize: 14,
                color: TvColors.textSecondary,
              ),
            ),
            const SizedBox(height: 18),
            TvActionButton(
              label: '重试',
              variant: TvButtonVariant.primary,
              onPressed: () => _restartSearch(refresh: true),
            ),
          ],
        ),
      );
    }
    if (_results.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppVectorIcon(
              AppVectorIcons.searchX,
              size: 46,
              color: TvColors.textMuted,
            ),
            SizedBox(height: 14),
            Text(
              '未找到相关影片',
              style: TextStyle(fontSize: 20, color: TvColors.textPrimary),
            ),
            SizedBox(height: 6),
            Text(
              '试试更短的关键词或切换分类标签',
              style: TextStyle(fontSize: 14, color: TvColors.textSecondary),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 820
            ? 4
            : constraints.maxWidth >= 500
            ? 3
            : 2;
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.only(top: 6, bottom: 18),
              sliver: SliverGrid(
                delegate: SliverChildBuilderDelegate((context, idx) {
                  final item = _results[idx];
                  final subtitleParts = [
                    if (item.vodYear.isNotEmpty) item.vodYear,
                    if (item.vodArea.isNotEmpty) item.vodArea,
                  ];
                  final nearBottom = idx >= _results.length - columns;
                  return TvPosterCard(
                    title: item.vodName,
                    posterUrl: item.vodPic,
                    remarks: item.vodRemarks,
                    subtitle: subtitleParts.join(' · '),
                    onFocusChange: (focused) {
                      if (focused && nearBottom && _hasMore) {
                        unawaited(_loadNextPage());
                      }
                    },
                    onPressed: () => _openVideo(item.vodId.toInt()),
                  );
                }, childCount: _results.length),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: 20,
                  crossAxisSpacing: 18,
                  childAspectRatio: 0.60,
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 24),
                child: Center(
                  child: _isLoading
                      ? const CircularProgressIndicator()
                      : _hasMore
                      ? TvActionButton(
                          label: '加载更多结果',
                          variant: TvButtonVariant.subtle,
                          onPressed: () => _loadNextPage(),
                        )
                      : const Text(
                          '已展示全部搜索结果',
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
  }
}

class _TvSearchIdlePlaceholder extends StatelessWidget {
  const _TvSearchIdlePlaceholder({
    required this.hasHistory,
    required this.recentKeywords,
    required this.onSelectKeyword,
  });

  final bool hasHistory;
  final List<String> recentKeywords;
  final ValueChanged<String> onSelectKeyword;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: TvColors.rail,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: TvColors.borderSubtle),
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const AppVectorIcon(
              AppVectorIcons.search,
              size: 40,
              color: TvColors.focus,
            ),
            const SizedBox(height: 14),
            const Text(
              '用遥控器快速搜片',
              style: TextStyle(fontSize: 24, color: TvColors.textPrimary),
            ),
            const SizedBox(height: 8),
            const Text(
              '可使用左侧字母数字键盘输入片名或首字母，也可点击输入框调用电视系统输入法/语音输入。',
              style: TextStyle(
                fontSize: 15,
                height: 1.5,
                color: TvColors.textSecondary,
              ),
            ),
            if (hasHistory) ...[
              const SizedBox(height: 20),
              const Text(
                '最近搜过',
                style: TextStyle(fontSize: 15, color: TvColors.textMuted),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final word in recentKeywords)
                    TvChoiceChip(
                      label: word,
                      selected: false,
                      onPressed: () => onSelectKeyword(word),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
