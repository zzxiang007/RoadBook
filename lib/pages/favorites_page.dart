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
import 'track_detail_page.dart';

/// 收藏页：纯本地保存，离线可用；左滑取消收藏。
class FavoritesPage extends StatelessWidget {
  const FavoritesPage({super.key});

  void _openDetail(BuildContext context, TrackSummary item) {
    unawaited(SessionStore.saveDetail(item));
    Navigator.of(context)
        .push(CupertinoPageRoute<void>(builder: (_) => TrackDetailPage(summary: item)))
        .then((_) => SessionStore.clearDetail());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        leading: const IosBackButton(),
        title: const Text('收藏'),
      ),
      body: ValueListenableBuilder<List<TrackSummary>>(
        valueListenable: FavoritesStore.changes,
        builder: (context, items, _) {
          if (items.isEmpty) {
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
          return ListView.separated(
            padding: EdgeInsets.fromLTRB(
              16,
              8,
              16,
              28 + MediaQuery.paddingOf(context).bottom,
            ),
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, i) {
              final item = items[i];
              return Dismissible(
                key: ValueKey(item.href),
                direction: DismissDirection.endToStart,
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
                        style: AppText.headline.copyWith(color: Colors.white),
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
                          style: AppText.bodySmall,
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
                child: TrackCard(item: item, onTap: () => _openDetail(context, item)),
              );
            },
          );
        },
      ),
    );
  }
}
