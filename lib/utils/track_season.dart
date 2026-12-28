/// 适宜月份解析：支持 `4,5,6`、`4-10`、`4~10`、`4至10` 等常见写法。
/// 返回 null 表示字段为空或无法解析，界面不据此下结论。
bool? suitableMonthsContain(String? raw, int month) {
  final text = (raw ?? '').trim();
  if (text.isEmpty || month < 1 || month > 12) return null;
  final months = <int>{};
  var parsedAny = false;
  for (final token in text.split(RegExp(r'[,，、;；\s]+'))) {
    final t = token.trim().replaceAll('月', '');
    if (t.isEmpty) continue;
    final range = RegExp(r'^(\d{1,2})\s*[-~—–至到]\s*(\d{1,2})$').firstMatch(t);
    if (range != null) {
      final a = int.parse(range.group(1)!);
      final b = int.parse(range.group(2)!);
      if (a < 1 || a > 12 || b < 1 || b > 12) continue;
      parsedAny = true;
      if (a <= b) {
        for (var m = a; m <= b; m++) {
          months.add(m);
        }
      } else {
        // 跨年区间，如 10 至 4 表示 10-12 月与 1-4 月
        for (var m = a; m <= 12; m++) {
          months.add(m);
        }
        for (var m = 1; m <= b; m++) {
          months.add(m);
        }
      }
      continue;
    }
    final value = int.tryParse(t.replaceAll('月', ''));
    if (value != null && value >= 1 && value <= 12) {
      parsedAny = true;
      months.add(value);
    }
  }
  if (!parsedAny || months.isEmpty) return null;
  return months.contains(month);
}