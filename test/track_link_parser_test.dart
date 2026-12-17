import 'package:flutter_test/flutter_test.dart';
import 'package:roadbook/services/track_link_parser.dart';

void main() {
  test('解析浏览器打开的轨迹链接（含多层编码编号）', () {
    final single = parseBuluTrackLink(
      'https://www.2bulu.com/track/t-0U8bGJLJtHLp%2FR2KBg5Tzw%3D%3D.htm',
    );
    expect(single, isNotNull);
    expect(single!.summary.href, '/track/t-0U8bGJLJtHLp%2FR2KBg5Tzw%3D%3D.htm');
    expect(single.summary.cleanTitle, '分享的轨迹');

    final doubleEncoded = parseBuluTrackLink(
      'https://www.2bulu.com/track/t-0U8bGJLJtHLp%252FR2KBg5Tzw%253D%253D.htm',
    );
    expect(doubleEncoded, isNotNull);
    expect(
      doubleEncoded!.summary.href,
      '/track/t-0U8bGJLJtHLp%2FR2KBg5Tzw%3D%3D.htm',
    );
  });

  test('解析 share_track.htm?trackId= 链接', () {
    final r = parseBuluTrackLink(
      'https://www.2bulu.com/share/share_track.htm?trackId=abc123',
    );
    expect(r, isNotNull);
    expect(r!.summary.href, '/track/t-abc123.htm');
  });

  test('从分享文字中提取标题与链接', () {
    final r = parseBuluTrackLink(
      '清凉寨徒步\nhttps://www.2bulu.com/track/t-abc123.htm 来自两步路户外助手，复制链接打开APP',
    );
    expect(r, isNotNull);
    expect(r!.summary.href, '/track/t-abc123.htm');
    expect(r.summary.cleanTitle, '清凉寨徒步');
  });

  test('非两步路内容返回 null', () {
    expect(parseBuluTrackLink(''), isNull);
    expect(parseBuluTrackLink('武汉徒步'), isNull);
    expect(parseBuluTrackLink('https://example.com/track/t-123.htm'), isNull);
  });
}
