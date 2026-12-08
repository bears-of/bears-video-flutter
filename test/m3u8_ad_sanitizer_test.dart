import 'package:bears_video/core/services/m3u8_ad_sanitizer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('M3u8PlaylistSanitizer', () {
    test('strips mid-roll casino ad discontinuity block and preserves keys', () {
      const playlist = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:10
#EXT-X-KEY:METHOD=AES-128,URI="enc.key"
#EXTINF:10.0,
seg001.ts
#EXTINF:10.0,
seg002.ts
#EXTINF:10.0,
seg003.ts
#EXTINF:10.0,
seg004.ts
#EXTINF:10.0,
seg005.ts
#EXTINF:10.0,
seg006.ts
#EXT-X-DISCONTINUITY
#EXT-X-KEY:METHOD=NONE
#EXTINF:5.0,
https://cdn-ad.example.com/macau/ad1.ts
#EXTINF:5.0,
https://cdn-ad.example.com/macau/ad2.ts
#EXTINF:5.0,
https://cdn-ad.example.com/macau/ad3.ts
#EXT-X-DISCONTINUITY
#EXT-X-KEY:METHOD=AES-128,URI="enc.key"
#EXTINF:10.0,
seg007.ts
#EXTINF:10.0,
seg008.ts
#EXTINF:10.0,
seg009.ts
#EXTINF:10.0,
seg010.ts
#EXT-X-ENDLIST
''';

      final result = M3u8PlaylistSanitizer.sanitizeMediaPlaylist(
        playlist,
        Uri.parse('https://vod.example.com/drama/ep1/index.m3u8'),
      );

      expect(result, isNotNull);
      expect(result!.removedSegments, 3);
      expect(result.removedDurationSeconds, closeTo(15.0, 0.01));
      expect(result.cleanedPlaylist, isNot(contains('cdn-ad.example.com')));
      expect(
        result.cleanedPlaylist,
        contains('https://vod.example.com/drama/ep1/seg001.ts'),
      );
      expect(
        result.cleanedPlaylist,
        contains('https://vod.example.com/drama/ep1/seg007.ts'),
      );
      expect(
        result.cleanedPlaylist,
        contains('URI="https://vod.example.com/drama/ep1/enc.key"'),
      );
    });

    test('strips short pre-roll ad block from different directory', () {
      final buffer = StringBuffer()
        ..writeln('#EXTM3U')
        ..writeln('#EXT-X-VERSION:3')
        ..writeln('#EXT-X-TARGETDURATION:10')
        ..writeln('#EXTINF:6.0,')
        ..writeln('/ads/macau_1.ts')
        ..writeln('#EXTINF:6.0,')
        ..writeln('/ads/macau_2.ts')
        ..writeln('#EXT-X-DISCONTINUITY');
      for (var i = 1; i <= 25; i++) {
        buffer
          ..writeln('#EXTINF:10.0,')
          ..writeln('/main/ep1/part_$i.ts');
      }
      buffer.writeln('#EXT-X-ENDLIST');

      final result = M3u8PlaylistSanitizer.sanitizeMediaPlaylist(
        buffer.toString(),
        Uri.parse('https://vod.example.com/main/ep1/index.m3u8'),
      );

      expect(result, isNotNull);
      expect(result!.removedSegments, 2);
      expect(result.cleanedPlaylist, isNot(contains('macau_1.ts')));
      expect(
        result.cleanedPlaylist,
        contains('https://vod.example.com/main/ep1/part_1.ts'),
      );
    });

    test('returns null for clean playlist without discontinuities', () {
      const playlist = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:10
#EXTINF:10.0,
seg1.ts
#EXTINF:10.0,
seg2.ts
#EXT-X-ENDLIST
''';
      final result = M3u8PlaylistSanitizer.sanitizeMediaPlaylist(
        playlist,
        Uri.parse('https://vod.example.com/clean/index.m3u8'),
      );
      expect(result, isNull);
    });

    test('extracts highest-bandwidth variant from master playlist', () {
      const master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
low/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1920x1080
high/index.m3u8
''';
      final uri = M3u8PlaylistSanitizer.extractBestVariantUri(
        master,
        Uri.parse('https://vod.example.com/ep1/master.m3u8'),
      );
      expect(uri.toString(), 'https://vod.example.com/ep1/high/index.m3u8');
    });

    test(
      'strips mid-roll ad injected from different directory without discontinuity',
      () {
        final buffer = StringBuffer()
          ..writeln('#EXTM3U')
          ..writeln('#EXT-X-VERSION:3')
          ..writeln('#EXT-X-TARGETDURATION:10');
        for (var i = 1; i <= 10; i++) {
          buffer
            ..writeln('#EXTINF:10.0,')
            ..writeln('/vod/ep1/part_$i.ts');
        }
        for (var i = 1; i <= 18; i++) {
          buffer
            ..writeln('#EXTINF:2.0,')
            ..writeln('/promo/macau/clip_$i.ts');
        }
        for (var i = 11; i <= 20; i++) {
          buffer
            ..writeln('#EXTINF:10.0,')
            ..writeln('/vod/ep1/part_$i.ts');
        }
        buffer.writeln('#EXT-X-ENDLIST');

        final result = M3u8PlaylistSanitizer.sanitizeMediaPlaylist(
          buffer.toString(),
          Uri.parse('https://vod.example.com/vod/ep1/index.m3u8'),
        );
        expect(result, isNotNull);
        expect(result!.removedSegments, 18);
        expect(result.cleanedPlaylist, isNot(contains('/promo/macau/')));
        expect(result.cleanedPlaylist, contains('/vod/ep1/part_11.ts'));
      },
    );
  });
}
