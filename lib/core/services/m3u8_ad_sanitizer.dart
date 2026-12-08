import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

class M3u8SanitizeResult {
  const M3u8SanitizeResult({
    required this.cleanedPlaylist,
    required this.removedSegments,
    required this.removedDurationSeconds,
  });

  final String cleanedPlaylist;
  final int removedSegments;
  final double removedDurationSeconds;
}

class _M3u8Segment {
  const _M3u8Segment({
    required this.headerLines,
    required this.durationSeconds,
    required this.resolvedUri,
    required this.keyLine,
    required this.mapLine,
  });

  final List<String> headerLines;
  final double durationSeconds;
  final Uri resolvedUri;
  final String? keyLine;
  final String? mapLine;
}

class _M3u8Run {
  _M3u8Run({required this.segments});

  final List<_M3u8Segment> segments;

  double get totalDuration =>
      segments.fold(0.0, (sum, seg) => sum + seg.durationSeconds);

  String get originSignature {
    if (segments.isEmpty) return '';
    return originSignatureFor(segments.first.resolvedUri);
  }

  static String originSignatureFor(Uri uri) {
    final pathSegments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final dirCount = pathSegments.length > 1 ? pathSegments.length - 1 : 0;
    final dir = dirCount > 0 ? pathSegments.take(dirCount).join('/') : '';
    return '${uri.host.toLowerCase()}/$dir';
  }

  /// Coarse filename pattern (e.g. `seg_DDD.ts` or `hex32.ts`) so spliced ads
  /// placed in the same directory with a different naming pattern are detected.
  String get filenamePattern {
    if (segments.isEmpty) return '';
    return filenamePatternFor(segments.first.resolvedUri);
  }

  static String filenamePatternFor(Uri uri) {
    final pathSegments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (pathSegments.isEmpty) return '';
    final name = pathSegments.last.toLowerCase();
    // Collapse digits to 'D' and long hex strings to 'H' to compare naming shape.
    final dotIdx = name.lastIndexOf('.');
    final stem = dotIdx > 0 ? name.substring(0, dotIdx) : name;
    final ext = dotIdx > 0 ? name.substring(dotIdx) : '';
    if (RegExp(r'^[0-9a-f]{16,}$').hasMatch(stem)) {
      return 'HEX_${stem.length}$ext';
    }
    final collapsed = stem.replaceAll(RegExp(r'\d+'), '#');
    return '$collapsed$ext';
  }

  String? get primaryKey => segments.isEmpty ? null : segments.first.keyLine;

  bool get hasExplicitAdMarker {
    for (final seg in segments) {
      final path = seg.resolvedUri.path.toLowerCase();
      if (path.contains('/ad/') ||
          path.contains('/ads/') ||
          path.contains('adjump') ||
          path.contains('/advert') ||
          path.contains('guanggao')) {
        return true;
      }
    }
    return false;
  }
}

/// Pure-Dart parser and sanitizer that removes spliced `#EXT-X-DISCONTINUITY`
/// ad blocks (pre-roll / mid-roll / post-roll) from HLS `.m3u8` playlists while
/// resolving all remaining segment, key, and init-map URIs to absolute URLs.
class M3u8PlaylistSanitizer {
  const M3u8PlaylistSanitizer._();

  static final RegExp _uriAttrPattern = RegExp(r'URI="([^"]+)"');

  static String _resolveTagUri(String line, Uri baseUri) {
    return line.replaceFirstMapped(_uriAttrPattern, (match) {
      final raw = match.group(1)!;
      final resolved = baseUri.resolve(raw).toString();
      return 'URI="$resolved"';
    });
  }

  /// Extracts the best variant media playlist URI from an HLS Master Playlist,
  /// or returns `null` if [content] is not a master playlist.
  static Uri? extractBestVariantUri(String content, Uri baseUri) {
    final lines = const LineSplitter().convert(content);
    Uri? bestUri;
    int bestBandwidth = -1;
    final bandwidthRe = RegExp(r'BANDWIDTH=(\d+)');

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
      final bwMatch = bandwidthRe.firstMatch(line);
      final bw = bwMatch != null ? int.tryParse(bwMatch.group(1)!) ?? 0 : 0;

      // Find the next non-empty, non-comment URI line.
      for (var j = i + 1; j < lines.length; j++) {
        final next = lines[j].trim();
        if (next.isEmpty) continue;
        if (next.startsWith('#')) break;
        if (bw > bestBandwidth || bestUri == null) {
          bestBandwidth = bw;
          bestUri = baseUri.resolve(next);
        }
        i = j;
        break;
      }
    }
    return bestUri;
  }

  /// Parses an HLS Media Playlist and strips spliced `#EXT-X-DISCONTINUITY`
  /// ad segments. Returns `null` if the playlist is not a valid VOD media
  /// playlist or no ad segments were detected.
  static M3u8SanitizeResult? sanitizeMediaPlaylist(
    String content,
    Uri baseUri,
  ) {
    final lines = const LineSplitter().convert(content);
    if (lines.isEmpty || !lines.first.trim().startsWith('#EXTM3U')) {
      return null;
    }
    // Master playlist should be resolved via extractBestVariantUri first.
    if (lines.any((line) => line.trim().startsWith('#EXT-X-STREAM-INF'))) {
      return null;
    }

    final globalHeaderLines = <String>[];
    final runs = <_M3u8Run>[];
    var currentRunSegments = <_M3u8Segment>[];
    var pendingSegmentHeaders = <String>[];
    double? pendingDuration;
    String? currentKeyLine;
    String? currentMapLine;
    var seenFirstSegment = false;
    var hasEndList = false;

    void flushRun() {
      if (currentRunSegments.isNotEmpty) {
        runs.add(_M3u8Run(segments: currentRunSegments));
        currentRunSegments = <_M3u8Segment>[];
      }
    }

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (line == '#EXT-X-ENDLIST') {
        hasEndList = true;
        continue;
      }

      if (line == '#EXT-X-DISCONTINUITY') {
        flushRun();
        pendingSegmentHeaders = <String>[];
        pendingDuration = null;
        continue;
      }

      if (line.startsWith('#EXT-X-KEY:')) {
        currentKeyLine = _resolveTagUri(line, baseUri);
        continue;
      }

      if (line.startsWith('#EXT-X-MAP:')) {
        currentMapLine = _resolveTagUri(line, baseUri);
        continue;
      }

      if (line.startsWith('#EXTINF:')) {
        seenFirstSegment = true;
        final rawDuration = line.substring('#EXTINF:'.length).split(',').first;
        pendingDuration = double.tryParse(rawDuration.trim()) ?? 0.0;
        pendingSegmentHeaders.add(line);
        continue;
      }

      if (line.startsWith('#')) {
        if (!seenFirstSegment) {
          // Skip discontinuity-sequence when we may remove discontinuity blocks.
          if (!line.startsWith('#EXT-X-DISCONTINUITY-SEQUENCE')) {
            globalHeaderLines.add(line);
          }
        } else {
          pendingSegmentHeaders.add(line);
        }
        continue;
      }

      // Segment URI line.
      seenFirstSegment = true;
      final resolvedUri = baseUri.resolve(line);
      // Also split runs when segment origin (host+dir) or encryption key
      // changes mid-playlist, catching ads injected without #EXT-X-DISCONTINUITY.
      if (currentRunSegments.isNotEmpty) {
        final prev = currentRunSegments.last;
        final originChanged =
            _M3u8Run.originSignatureFor(prev.resolvedUri) !=
            _M3u8Run.originSignatureFor(resolvedUri);
        final keyChanged = prev.keyLine != currentKeyLine;
        if (originChanged || keyChanged) {
          flushRun();
        }
      }
      currentRunSegments.add(
        _M3u8Segment(
          headerLines: pendingSegmentHeaders,
          durationSeconds: pendingDuration ?? 0.0,
          resolvedUri: resolvedUri,
          keyLine: currentKeyLine,
          mapLine: currentMapLine,
        ),
      );
      pendingSegmentHeaders = <String>[];
      pendingDuration = null;
    }
    flushRun();

    // No discontinuity splits -> nothing to strip.
    if (runs.length <= 1) return null;

    final totalSegments = runs.fold<int>(0, (s, r) => s + r.segments.length);
    final totalDuration = runs.fold<double>(0, (s, r) => s + r.totalDuration);
    if (totalSegments < 10 || totalDuration <= 0) return null;

    // Identify the dominant (main program) origin, filename pattern, and key.
    final durationByOrigin = <String, double>{};
    final durationByPattern = <String, double>{};
    final durationByKey = <String?, double>{};
    for (final run in runs) {
      durationByOrigin.update(
        run.originSignature,
        (value) => value + run.totalDuration,
        ifAbsent: () => run.totalDuration,
      );
      durationByPattern.update(
        run.filenamePattern,
        (value) => value + run.totalDuration,
        ifAbsent: () => run.totalDuration,
      );
      durationByKey.update(
        run.primaryKey,
        (value) => value + run.totalDuration,
        ifAbsent: () => run.totalDuration,
      );
    }

    String dominantOrigin = '';
    double dominantOriginDuration = -1;
    for (final entry in durationByOrigin.entries) {
      if (entry.value > dominantOriginDuration) {
        dominantOrigin = entry.key;
        dominantOriginDuration = entry.value;
      }
    }

    String dominantPattern = '';
    double dominantPatternDuration = -1;
    for (final entry in durationByPattern.entries) {
      if (entry.value > dominantPatternDuration) {
        dominantPattern = entry.key;
        dominantPatternDuration = entry.value;
      }
    }

    String? dominantKey;
    double dominantKeyDuration = -1;
    for (final entry in durationByKey.entries) {
      if (entry.value > dominantKeyDuration) {
        dominantKey = entry.key;
        dominantKeyDuration = entry.value;
      }
    }

    var longestRunIndex = 0;
    for (var i = 1; i < runs.length; i++) {
      if (runs[i].totalDuration > runs[longestRunIndex].totalDuration) {
        longestRunIndex = i;
      }
    }

    final keptRuns = <_M3u8Run>[];
    var removedSegments = 0;
    var removedDuration = 0.0;

    for (var i = 0; i < runs.length; i++) {
      final run = runs[i];
      final isLongest = i == longestRunIndex;
      final isMiddle = i > 0 && i < runs.length - 1;
      final isPreRoll = i == 0;
      final isPostRoll = i == runs.length - 1;
      final originDiffers =
          dominantOrigin.isNotEmpty && run.originSignature != dominantOrigin;
      final patternDiffers =
          dominantPattern.isNotEmpty && run.filenamePattern != dominantPattern;
      final keyDiffers = dominantKey != null && run.primaryKey != dominantKey;

      var isAd = false;
      if (!isLongest) {
        if (run.hasExplicitAdMarker && run.totalDuration <= 120.0) {
          isAd = true;
        } else if (isMiddle &&
            run.totalDuration <= 90.0 &&
            (originDiffers ||
                patternDiffers ||
                keyDiffers ||
                totalDuration >= 300.0 ||
                run.segments.length <= 25)) {
          // Spliced short mid-roll discontinuity/origin block (classic casino
          // ad injection: 5–60s sandwiched inside a longer VOD episode).
          isAd = true;
        } else if ((isPreRoll || isPostRoll) &&
            run.totalDuration <= 60.0 &&
            (originDiffers ||
                patternDiffers ||
                keyDiffers ||
                (run.segments.length <= 20 && totalDuration >= 180.0))) {
          isAd = true;
        }
      }

      if (isAd) {
        removedSegments += run.segments.length;
        removedDuration += run.totalDuration;
      } else {
        keptRuns.add(run);
      }
    }

    if (removedSegments == 0 || keptRuns.isEmpty) return null;

    final keptSegments = keptRuns.fold<int>(0, (s, r) => s + r.segments.length);
    final keptDuration = keptRuns.fold<double>(
      0,
      (s, r) => s + r.totalDuration,
    );
    // Safety valve: never return a playlist if we accidentally stripped >50%.
    if (keptSegments < 6 || keptDuration < totalDuration * 0.5) {
      return null;
    }

    final buffer = StringBuffer();
    if (globalHeaderLines.isEmpty) {
      buffer.writeln('#EXTM3U');
    } else {
      for (final header in globalHeaderLines) {
        buffer.writeln(header);
      }
    }

    String? emittedKey;
    String? emittedMap;
    for (var r = 0; r < keptRuns.length; r++) {
      final run = keptRuns[r];
      if (r > 0) {
        buffer.writeln('#EXT-X-DISCONTINUITY');
      }
      for (final seg in run.segments) {
        if (seg.keyLine != emittedKey) {
          if (seg.keyLine != null) {
            buffer.writeln(seg.keyLine);
          } else {
            buffer.writeln('#EXT-X-KEY:METHOD=NONE');
          }
          emittedKey = seg.keyLine;
        }
        if (seg.mapLine != null && seg.mapLine != emittedMap) {
          buffer.writeln(seg.mapLine);
          emittedMap = seg.mapLine;
        }
        for (final h in seg.headerLines) {
          buffer.writeln(h);
        }
        buffer.writeln(seg.resolvedUri.toString());
      }
    }
    if (hasEndList) {
      buffer.writeln('#EXT-X-ENDLIST');
    }

    return M3u8SanitizeResult(
      cleanedPlaylist: buffer.toString(),
      removedSegments: removedSegments,
      removedDurationSeconds: removedDuration,
    );
  }
}

/// Lightweight local loopback HTTP server that serves sanitized `.m3u8`
/// playlists to `mpv` over `http://127.0.0.1:<port>/...` so FFmpeg/mpv never
/// hits local-file-to-https protocol whitelist rejections.
class LocalM3u8Proxy {
  LocalM3u8Proxy._();

  static final LocalM3u8Proxy instance = LocalM3u8Proxy._();

  HttpServer? _server;
  int _nextId = 1;
  final Map<String, String> _playlists = <String, String>{};

  Future<HttpServer> _ensureServer() async {
    final existing = _server;
    if (existing != null) return existing;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      final key = request.uri.path;
      final playlist = _playlists[key];
      if (playlist == null) {
        request.response
          ..statusCode = HttpStatus.notFound
          ..close();
        return;
      }
      final bytes = utf8.encode(playlist);
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.set(
          HttpHeaders.contentTypeHeader,
          'application/vnd.apple.mpegurl; charset=utf-8',
        )
        ..headers.set(HttpHeaders.contentLengthHeader, bytes.length.toString())
        ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
        ..add(bytes)
        ..close();
    });
    _server = server;
    return server;
  }

  /// Fetches [url] if it looks like an HLS `.m3u8` stream, strips any spliced
  /// `#EXT-X-DISCONTINUITY` ad blocks, and returns a local loopback URL serving
  /// the cleaned manifest. Returns the original [url] unchanged if not an HLS
  /// playlist, no ads were found, or any network/parse error occurs.
  Future<({String url, int removedSegments, double removedDurationSeconds})>
  preparePlaybackUrl(
    String url, {
    Map<String, String> headers = const {},
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return (url: url, removedSegments: 0, removedDurationSeconds: 0.0);
    }

    // Skip obvious direct binary video containers so we never download large
    // MP4/MKV files; otherwise probe response headers & leading bytes for #EXTM3U.
    final pathLower = uri.path.toLowerCase();
    const binaryExtensions = <String>[
      '.mp4',
      '.mkv',
      '.flv',
      '.avi',
      '.mov',
      '.webm',
      '.ts',
      '.m4s',
    ];
    if (binaryExtensions.any(pathLower.endsWith)) {
      return (url: url, removedSegments: 0, removedDurationSeconds: 0.0);
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..idleTimeout = const Duration(seconds: 6)
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final fetched = await _fetchText(client, uri, headers);
      if (fetched == null) {
        return (url: url, removedSegments: 0, removedDurationSeconds: 0.0);
      }

      var mediaUri = fetched.finalUri;
      var mediaText = fetched.body;

      final variantUri = M3u8PlaylistSanitizer.extractBestVariantUri(
        mediaText,
        mediaUri,
      );
      if (variantUri != null) {
        final variantFetched = await _fetchText(client, variantUri, headers);
        if (variantFetched == null) {
          return (url: url, removedSegments: 0, removedDurationSeconds: 0.0);
        }
        mediaUri = variantFetched.finalUri;
        mediaText = variantFetched.body;
      }

      final sanitized = M3u8PlaylistSanitizer.sanitizeMediaPlaylist(
        mediaText,
        mediaUri,
      );
      if (sanitized == null) {
        debugPrint('M3U8 检查完成(未发现可剔除广告): ${mediaUri.host}${mediaUri.path}');
        return (url: url, removedSegments: 0, removedDurationSeconds: 0.0);
      }

      final server = await _ensureServer();
      if (_playlists.length >= 12) {
        _playlists.remove(_playlists.keys.first);
      }
      final path = '/clean_${_nextId++}.m3u8';
      _playlists[path] = sanitized.cleanedPlaylist;
      final localUrl = 'http://127.0.0.1:${server.port}$path';
      debugPrint(
        'M3U8 去广告完成: 移除 ${sanitized.removedSegments} 个切片 '
        '(${sanitized.removedDurationSeconds.toStringAsFixed(1)}s) -> $localUrl',
      );
      return (
        url: localUrl,
        removedSegments: sanitized.removedSegments,
        removedDurationSeconds: sanitized.removedDurationSeconds,
      );
    } catch (error) {
      debugPrint('M3U8 预处理回退原地址: $error');
      return (url: url, removedSegments: 0, removedDurationSeconds: 0.0);
    } finally {
      client.close(force: true);
    }
  }

  Future<({String body, Uri finalUri})?> _fetchText(
    HttpClient client,
    Uri uri,
    Map<String, String> headers,
  ) async {
    final request = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 6));
    var hasUserAgent = false;
    headers.forEach((key, value) {
      if (key.trim().isNotEmpty && value.trim().isNotEmpty) {
        if (key.toLowerCase() == 'user-agent') hasUserAgent = true;
        request.headers.set(key, value);
      }
    });
    if (!hasUserAgent) {
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
      );
    }
    final response = await request.close().timeout(const Duration(seconds: 6));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.drain<void>();
      return null;
    }
    final mime = response.headers.contentType?.mimeType.toLowerCase() ?? '';
    if (mime.startsWith('video/') || mime.startsWith('audio/')) {
      return null;
    }
    // Guard against unexpectedly large non-manifest responses (> 2 MB).
    if (response.contentLength > 2 * 1024 * 1024) {
      return null;
    }
    final chunks = <int>[];
    var checkedHeader = false;
    await for (final chunk in response.timeout(const Duration(seconds: 6))) {
      chunks.addAll(chunk);
      if (!checkedHeader && chunks.length >= 16) {
        checkedHeader = true;
        final prefix = utf8.decode(chunks.take(32).toList(), allowMalformed: true);
        if (!prefix.trimLeft().startsWith('#EXTM3U')) {
          return null;
        }
      }
      if (chunks.length > 2 * 1024 * 1024) return null;
    }
    final body = utf8.decode(chunks, allowMalformed: true);
    if (!body.trimLeft().startsWith('#EXTM3U')) return null;
    var finalUri = uri;
    for (final redirect in response.redirects) {
      finalUri = finalUri.resolveUri(redirect.location);
    }
    return (body: body, finalUri: finalUri);
  }
}
