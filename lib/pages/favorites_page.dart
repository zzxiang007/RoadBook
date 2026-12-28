import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../models/track_models.dart';
import '../services/favorites_store.dart';
import '../services/session_store.dart';
import '../theme.dart';
import '../widgets/outdoor_icons.dart';
import '../widgets/track_card.dart';
import '../widgets/ui_kit.dart';
import 'track_compare_page.dart';
import 'track_detail_page.dart';

/// 收藏页：纯本地保存，离线可用；左滑取消收藏；可勾两条进入路线对比。
class FavoritesPage extends StatefulWidget {
  const FavoritesPage({super.key});

  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  bool _comparing = false;
  final List<String> _picked = [];

  void _openDetail(TrackSummary item) {
    unawaited(SessionStore.saveDetail(item));
    Navigator.of(context)
        .push(
          CupertinoPageRoute<void>(
            builder: (_) => TrackDetailPage(summary: item),
          ),
        )
        .then((_) => SessionStore.clearDetail());
  }

  void _enterCompare() {
    AppHaptics.selection();
    setState(() {
      _comparing = true;
      _picked.clear();
    });
  }

  void _exitCompare() {
    setState(() {
      _comparing = false;
      _picked.clear();
    });
  }

  void _togglePick(TrackSummary item) {
    final href = item.href;
    if (_picked.contains(href)) {
      AppHaptics.selection();
      setState(() => _picked.remove(href));
      return;
    }
    if (_picked.length >= 2) {
      showIosToast(context, '最多对比两条轨迹');
      return;
    }
    AppHaptics.selection();
    setState(() => _picked.add(href));
  }

  void _startCompare(List<TrackSummary> items) {
    if (_picked.length != 2) return;
    final picked = <TrackSummary>[];
    for (final href in _picked) {
      for (final item in items) {
        if (item.href == href) {
          picked.add(item);
          break;
        }
      }
    }
    if (picked.length != 2) return;
    Navigator.of(context).push(
      CupertinoPageRoute<void>(
        builder: (_) => TrackComparePage(items: picked),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<TrackSummary>>(
      valueListenable: FavoritesStore.changes,
      builder: (context, items, _) {
        return Scaffold(
          backgroundColor: AppColors.paper,
          appBar: AppBar(
            leading: const IosBackButton(),
            title: Text(_comparing ? '选择两条轨迹对比' : '收藏'),
            actions: [
              if (_comparing)
                _appBarAction('取消', _exitCompare)
              else if (items.length >= 2)
                _appBarAction('对比', _enterCompare),
              const SizedBox(width: 4),
            ],
          ),
          body: items.isEmpty ? _emptyState(context) : _list(context, items),
          bottomNavigationBar: _comparing && items.length >= 2
              ? _compareBar(items)
              : null,
        );
      },
    );
  }

  Widget _appBarAction(String label, VoidCallback onTap) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(
        label,
        style: AppText.label.copyWith(color: AppColors.forest),
      ),
    );
  }

  Widget _emptyState(BuildContext context) {
    return IosStateView(
      icon: AppIcons.favorite,
      iconColor: AppColors.sunrise,
      title: '收藏夹还是空的',
      message: '遇到想走的轨迹点个心\n离线也能随时出发',
      scrollable: false,
      actions: [
        AppStateButton(
          label: '去发现轨迹',
          primary: true,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ],
    );
  }

  Widget _list(BuildContext context, List<TrackSummary> items) {
    return ListView.separated(
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        28 + (_comparing ? 0 : MediaQuery.paddingOf(context).bottom),
      ),
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, i) {
        final item = items[i];
        final picked = _picked.contains(item.href);
        Widget card = TrackCard(
          item: item,
          onTap: () => _comparing ? _togglePick(item) : _openDetail(item),
        );
        if (_comparing) {
          card = Row(
            children: [
              AppPressable(
                onTap: () => _togglePick(item),
                borderRadius: BorderRadius.circular(24),
                semanticLabel: picked
                    ? '取消选择 ${item.displayTitle}'
                    : '选择 ${item.displayTitle}',
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: picked ? AppColors.forest : AppColors.surface,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: picked ? AppColors.forest : AppColors.line,
                        width: 1.5,
                      ),
                    ),
                    child: picked
                        ? const Icon(
                            Icons.check_rounded,
                            size: 18,
                            color: AppColors.snow,
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(child: card),
            ],
          );
        }
        return Dismissible(
          key: ValueKey(item.href),
          direction: _comparing
              ? DismissDirection.none
              : DismissDirection.endToStart,
          background: Container(
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 20),
            decoration: BoxDecoration(
              color: AppColors.danger,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '取消收藏',
                  style: AppText.label.copyWith(color: Colors.white),
                ),
                SizedBox(width: 6),
                Icon(AppIcons.favoriteBroken, size: 18, color: Colors.white),
              ],
            ),
          ),
          confirmDismiss: (_) async {
            final ok = await showCupertinoDialog<bool>(
              context: context,
              builder: (ctx) => CupertinoAlertDialog(
                title: const Text('取消收藏'),
                content: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '将《${item.displayTitle}》移出收藏，已下载的离线包会保留。',
                    style: AppText.body.copyWith(color: AppColors.inkSub),
                  ),
                ),
                actions: [
                  CupertinoDialogAction(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('保留'),
                  ),
                  CupertinoDialogAction(
                    isDestructiveAction: true,
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('取消收藏'),
                  ),
                ],
              ),
            );
            return ok == true;
          },
          onDismissed: (_) {
            AppHaptics.light();
            unawaited(FavoritesStore.remove(item.href));
            showIosToast(context, '已取消收藏');
          },
          child: card,
        );
      },
    );
  }

  Widget _compareBar(List<TrackSummary> items) {
    final n = _picked.length;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                n == 2 ? '已选 2 条，可以对比' : '已选 $n/2 条，再选 ${2 - n} 条',
                style: AppText.bodySmall.copyWith(color: AppColors.inkSub),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              height: 44,
              child: AppStateButton(
                label: '开始对比',
                primary: true,
                onPressed: n == 2 ? () => _startCompare(items) : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}