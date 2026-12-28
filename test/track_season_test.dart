import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/utils/track_season.dart';

void main() {
  test('适宜月份解析：列表与区间', () {
    expect(suitableMonthsContain('4,5,6,7', 5), isTrue);
    expect(suitableMonthsContain('4,5,6,7', 12), isFalse);
    expect(suitableMonthsContain('4-10', 4), isTrue);
    expect(suitableMonthsContain('4-10', 10), isTrue);
    expect(suitableMonthsContain('4-10', 11), isFalse);
    expect(suitableMonthsContain('4~10月', 6), isTrue);
    expect(suitableMonthsContain('10至4', 12), isTrue);
    expect(suitableMonthsContain('10至4', 2), isTrue);
    expect(suitableMonthsContain('10至4', 6), isFalse);
    expect(suitableMonthsContain('1,2,3,4,5,6,7,8,9,10,11,12', 8), isTrue);
  });

  test('空值或无法解析时不下结论', () {
    expect(suitableMonthsContain(null, 5), isNull);
    expect(suitableMonthsContain('', 5), isNull);
    expect(suitableMonthsContain('全年适合徒步', 5), isNull);
    expect(suitableMonthsContain('4,13', 4), isTrue);
    expect(suitableMonthsContain('13,14', 5), isNull);
    expect(suitableMonthsContain('4-10', 0), isNull);
  });
}