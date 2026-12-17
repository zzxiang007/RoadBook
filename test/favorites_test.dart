import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/models/track_models.dart';
import 'package:roadbook/services/favorites_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FavoritesStore.resetForTest();
  });

  const track = TrackSummary(
    href: '/track/t-123.htm',
    title: '【步行】清凉寨徒步',
    typeLabel: '步行',
    cleanTitle: '清凉寨徒步',
    distanceKm: 8.8,
  );

  test('收藏：切换、持久化、重启后恢复', () async {
    await FavoritesStore.load();
    expect(FavoritesStore.contains(track.href), isFalse);

    final added = await FavoritesStore.toggle(track);
    expect(added, isTrue);
    expect(FavoritesStore.contains(track.href), isTrue);
    expect(FavoritesStore.items.length, 1);

    // 模拟冷启动：重置内存状态后从 SharedPreferences 恢复
    FavoritesStore.resetForTest();
    await FavoritesStore.load();
    expect(FavoritesStore.contains(track.href), isTrue);
    expect(FavoritesStore.items.first.cleanTitle, '清凉寨徒步');
    expect(FavoritesStore.items.first.distanceKm, 8.8);

    final removed = await FavoritesStore.toggle(track);
    expect(removed, isFalse);
    expect(FavoritesStore.items, isEmpty);
  });
}
