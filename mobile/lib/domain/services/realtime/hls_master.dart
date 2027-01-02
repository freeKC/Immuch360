// The playlists of the stream an Immich server converts while the video plays (HLS, Immich 3.0 and later), read
// strictly: the main playlist, which names the session the server just made and the sizes it offers, and the playlist
// of one size, which gives the segments and their durations. A line that is not what Immich writes is an error that
// names it, never a guess; a tag this file does not know is kept.
//
// Only the session id, the numbers of the sizes and of the segments, and the durations are taken from the server's
// text. Its addresses are not: the stream builds each address from the server as the user typed it
// (immich_realtime_stream.dart), and [HlsMedia.write] names the files of the app's local bridge. Pure Dart.

import 'dart:convert';

import 'package:flutter/foundation.dart';

/// A playlist that is not one Immich writes: what is wrong, and at which line (1 for the first)
class HlsFormatException implements Exception {
  const HlsFormatException(this.line, this.message);

  final int line;
  final String message;

  @override
  String toString() => 'HlsFormatException: line $line: $message';
}

/// A tag of a playlist that the reader does not use: "#EXT-X-DISCONTINUITY", "#EXT-X-SESSION-DATA:..."
@immutable
class HlsTag {
  const HlsTag(this.text, this.line, {this.segment = 0});

  /// The whole line
  final String text;

  /// Its number in the playlist
  final int line;

  /// In the playlist of a size, the place in [HlsMedia.durations] of the segment it comes before
  final int segment;
}

/// One size of the main playlist, its #EXT-X-STREAM-INF line
@immutable
class HlsVariant {
  const HlsVariant({
    required this.index,
    required this.bandwidth,
    this.width,
    this.height,
    this.codecs = const [],
    this.frameRate,
    this.videoRange,
  });

  /// The number the server gives it, the same in every session (5 is 720p in H.264)
  final int index;

  /// Bits per second at most
  final int bandwidth;
  final int? width;
  final int? height;

  /// "avc1.640028", "hvc1.1.6.L120.B0", "av01...", "mp4a.40.2"
  final List<String> codecs;
  final double? frameRate;

  /// "SDR"
  final String? videoRange;

  /// The shorter side of the frame, what the server calls the resolution
  int? get shortSide => switch ((width, height)) {
    (final int width, final int height) => width < height ? width : height,
    _ => null,
  };
}

/// The main playlist: a session, and the sizes it can be converted to
@immutable
class HlsMaster {
  const HlsMaster({required this.sessionId, required this.variants, this.otherTags = const []});

  final String sessionId;

  /// In the order of the server, never empty
  final List<HlsVariant> variants;
  final List<HlsTag> otherTags;

  HlsVariant? variantOf(int index) {
    for (final variant in variants) {
      if (variant.index == index) {
        return variant;
      }
    }
    return null;
  }

  static const _uuid = '[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}';

  /// The address of a size, relative or whole: only its two last folders are read
  static final _variantAddress = RegExp('(?:^|/)($_uuid)/(0|[1-9][0-9]{0,3})/playlist\\.m3u8\$');

  /// Throws an [HlsFormatException]
  static HlsMaster parse(String text) {
    final reader = _HlsReader(text);
    String? sessionId;
    final variants = <HlsVariant>[];
    final otherTags = <HlsTag>[];
    ({Map<String, String> attributes, int line})? pending;
    for (final (:line, :content) in reader.lines) {
      if (content.startsWith('#')) {
        if (content.startsWith('#EXT-X-STREAM-INF:')) {
          if (pending != null) {
            throw HlsFormatException(pending.line, 'a size without its address');
          }
          pending = (attributes: reader.attributes(content, line), line: line);
        } else if (content.startsWith('#EXTINF') || content.startsWith('#EXT-X-TARGETDURATION')) {
          throw HlsFormatException(line, 'the playlist of a size where the main one was asked');
        } else if (content.startsWith('#EXT')) {
          otherTags.add(HlsTag(content, line));
        }
        continue;
      }
      if (pending == null) {
        throw HlsFormatException(line, 'an address without its size');
      }
      final address = _variantAddress.firstMatch(content);
      if (address == null) {
        throw HlsFormatException(line, 'not the address of a size');
      }
      final session = address.group(1)!;
      if (sessionId != null && sessionId != session) {
        throw HlsFormatException(line, 'a second session');
      }
      sessionId = session;
      final index = int.parse(address.group(2)!);
      if (variants.any((variant) => variant.index == index)) {
        throw HlsFormatException(line, 'the size $index twice');
      }
      variants.add(_variant(index, pending.attributes, pending.line));
      pending = null;
    }
    if (pending != null) {
      throw HlsFormatException(pending.line, 'a size without its address');
    }
    if (sessionId == null) {
      throw HlsFormatException(reader.lastLine, 'no size at all');
    }
    return HlsMaster(sessionId: sessionId, variants: variants, otherTags: otherTags);
  }

  /// The session a playlist that [parse] refused names, to end it all the same; null when it names none
  static String? sessionIn(String text) =>
      RegExp('(?:^|/)($_uuid)/[0-9]+/playlist\\.m3u8', multiLine: true).firstMatch(text)?.group(1);

  static HlsVariant _variant(int index, Map<String, String> attributes, int line) {
    final bandwidth = int.tryParse(attributes['BANDWIDTH'] ?? '');
    if (bandwidth == null || bandwidth <= 0) {
      throw HlsFormatException(line, 'a size without its BANDWIDTH');
    }
    int? width;
    int? height;
    final resolution = attributes['RESOLUTION'];
    if (resolution != null) {
      final sides = RegExp(r'^([1-9][0-9]{0,5})x([1-9][0-9]{0,5})$').firstMatch(resolution);
      if (sides == null) {
        throw HlsFormatException(line, 'a RESOLUTION that is not one');
      }
      width = int.parse(sides.group(1)!);
      height = int.parse(sides.group(2)!);
    }
    return HlsVariant(
      index: index,
      bandwidth: bandwidth,
      width: width,
      height: height,
      codecs: [
        for (final codec in (attributes['CODECS'] ?? '').split(','))
          if (codec.trim().isNotEmpty) codec.trim(),
      ],
      frameRate: double.tryParse(attributes['FRAME-RATE'] ?? ''),
      videoRange: attributes['VIDEO-RANGE'],
    );
  }
}

/// The playlist of one size: the whole video from its first line on, as Immich knows each duration beforehand
@immutable
class HlsMedia {
  const HlsMedia({required this.durations, required this.targetSeconds, this.version = 7, this.otherTags = const []});

  /// The duration of each segment, from number 0 on, never empty
  final List<Duration> durations;

  /// #EXT-X-TARGETDURATION as the server wrote it
  final int targetSeconds;
  final int version;
  final List<HlsTag> otherTags;

  Duration get duration => durations.fold(Duration.zero, (sum, duration) => sum + duration);

  /// Where the segment [index] starts
  Duration startOf(int index) => durations.take(index).fold(Duration.zero, (sum, duration) => sum + duration);

  /// The segment that holds [position]: the first one before the start, the last one past the end
  int indexAt(Duration position) {
    var start = Duration.zero;
    for (var index = 0; index < durations.length; index++) {
      start += durations[index];
      if (position < start) {
        return index;
      }
    }
    return durations.length - 1;
  }

  /// Whether a player that holds this playlist can go on with the files of [other]
  bool sameSegments(HlsMedia other) => listEquals(durations, other.durations);

  static final _segmentAddress = RegExp(r'(?:^|/)seg_(0|[1-9][0-9]{0,8})\.m4s$');
  static final _initAddress = RegExp(r'(?:^|/)init\.mp4$');

  /// Tags that change what a segment is: the stream serves each file whole and as it came, so such a playlist is
  /// refused rather than played wrong
  static const _unsupported = ['#EXT-X-KEY', '#EXT-X-BYTERANGE', '#EXT-X-PART', '#EXT-X-SKIP', '#EXT-X-I-FRAMES-ONLY'];

  /// Throws an [HlsFormatException]
  static HlsMedia parse(String text) {
    final reader = _HlsReader(text);
    final durations = <Duration>[];
    final otherTags = <HlsTag>[];
    int? version;
    int? target;
    var hasInit = false;
    ({Duration duration, int line})? pending;
    int? endedAt;
    for (final (:line, :content) in reader.lines) {
      if (endedAt != null && !(content.startsWith('#') && !content.startsWith('#EXT'))) {
        throw HlsFormatException(line, 'something after #EXT-X-ENDLIST');
      }
      if (!content.startsWith('#')) {
        final number = _segmentAddress.firstMatch(content)?.group(1);
        if (number == null) {
          throw HlsFormatException(line, 'not the address of a segment');
        }
        if (pending == null) {
          throw HlsFormatException(line, 'a segment without its duration');
        }
        if (!hasInit) {
          throw HlsFormatException(line, 'a segment before #EXT-X-MAP');
        }
        if (int.parse(number) != durations.length) {
          throw HlsFormatException(line, 'segment $number where ${durations.length} was expected');
        }
        durations.add(pending.duration);
        pending = null;
        continue;
      }
      if (!content.startsWith('#EXT')) {
        continue;
      }
      final colon = content.indexOf(':');
      final name = colon < 0 ? content : content.substring(0, colon);
      final value = colon < 0 ? '' : content.substring(colon + 1);
      switch (name) {
        case '#EXTINF':
          if (pending != null) {
            throw HlsFormatException(line, 'two durations for one segment');
          }
          final seconds = RegExp(r'^([0-9]{1,6}(?:\.[0-9]+)?)(?:,.*)?$').firstMatch(value)?.group(1);
          final micros = seconds == null ? 0 : (double.parse(seconds) * Duration.microsecondsPerSecond).round();
          if (micros <= 0) {
            throw HlsFormatException(line, 'a duration that is not one');
          }
          pending = (duration: Duration(microseconds: micros), line: line);
        case '#EXT-X-MAP':
          final attributes = reader.attributes(content, line);
          if (hasInit || durations.isNotEmpty || attributes.containsKey('BYTERANGE')) {
            throw HlsFormatException(line, 'more than one init file');
          }
          if (!_initAddress.hasMatch(attributes['URI'] ?? '')) {
            throw HlsFormatException(line, 'not the address of the init file');
          }
          hasInit = true;
        case '#EXT-X-TARGETDURATION':
          final seconds = int.tryParse(value);
          if (target != null || seconds == null || seconds <= 0) {
            throw HlsFormatException(line, 'a target duration that is not one');
          }
          target = seconds;
        case '#EXT-X-VERSION':
          version = int.tryParse(value);
          if (version == null) {
            throw HlsFormatException(line, 'a version that is not one');
          }
        case '#EXT-X-MEDIA-SEQUENCE':
          if (value != '0') {
            throw HlsFormatException(line, 'a playlist that does not start with segment 0');
          }
        case '#EXT-X-PLAYLIST-TYPE':
          if (value != 'VOD') {
            throw HlsFormatException(line, 'a playlist that may still change');
          }
        case '#EXT-X-INDEPENDENT-SEGMENTS':
          break;
        case '#EXT-X-ENDLIST':
          endedAt = line;
        case '#EXT-X-STREAM-INF':
          throw HlsFormatException(line, 'the main playlist where the one of a size was asked');
        default:
          if (_unsupported.any(name.startsWith)) {
            throw HlsFormatException(line, '$name cannot be served');
          }
          otherTags.add(HlsTag(content, line, segment: durations.length));
      }
    }
    if (pending != null) {
      throw HlsFormatException(pending.line, 'a duration without its segment');
    }
    if (endedAt == null) {
      throw HlsFormatException(reader.lastLine, 'the playlist is cut: no #EXT-X-ENDLIST');
    }
    if (target == null) {
      throw HlsFormatException(reader.lastLine, 'no #EXT-X-TARGETDURATION');
    }
    if (durations.isEmpty) {
      throw HlsFormatException(reader.lastLine, 'no segment at all');
    }
    return HlsMedia(durations: durations, targetSeconds: target, version: version ?? 7, otherTags: otherTags);
  }

  /// The playlist a player gets: the same durations, the init file and the segments under the names of the local
  /// bridge, and no address of the server. The target duration is raised when a segment is longer, as the HLS rules
  /// ask (Immich always writes 2, and a segment of a video under 1 frame per second lasts longer). The tags of
  /// [otherTags] that name no address keep their place.
  String write({required String init, required String Function(int index) segment}) {
    final longest = durations.fold(0, (longest, duration) {
      final seconds = (duration.inMicroseconds / Duration.microsecondsPerSecond).round();
      return seconds > longest ? seconds : longest;
    });
    final written = StringBuffer()
      ..writeln('#EXTM3U')
      ..writeln('#EXT-X-VERSION:$version')
      ..writeln('#EXT-X-INDEPENDENT-SEGMENTS')
      ..writeln('#EXT-X-TARGETDURATION:${longest > targetSeconds ? longest : targetSeconds}')
      ..writeln('#EXT-X-MEDIA-SEQUENCE:0')
      ..writeln('#EXT-X-PLAYLIST-TYPE:VOD')
      ..writeln('#EXT-X-MAP:URI="$init"');
    void writeTags(int index) {
      for (final tag in otherTags) {
        if (tag.segment == index && !tag.text.contains('URI') && !tag.text.contains('//')) {
          written.writeln(tag.text);
        }
      }
    }

    for (var index = 0; index < durations.length; index++) {
      writeTags(index);
      final seconds = durations[index].inMicroseconds / Duration.microsecondsPerSecond;
      written
        ..writeln('#EXTINF:${seconds.toStringAsFixed(6)},')
        ..writeln(segment(index));
    }
    writeTags(durations.length);
    written.writeln('#EXT-X-ENDLIST');
    return written.toString();
  }
}

/// The lines of a playlist, numbered, without the empty ones; the first must be #EXTM3U
class _HlsReader {
  _HlsReader(String text) {
    var number = 0;
    for (final raw in const LineSplitter().convert(text)) {
      number++;
      final content = raw.trimRight();
      if (number == 1) {
        if (content != '#EXTM3U') {
          break;
        }
        _isPlaylist = true;
        continue;
      }
      if (content.isNotEmpty) {
        lines.add((line: number, content: content));
      }
    }
    lastLine = number == 0 ? 1 : number;
    if (!_isPlaylist) {
      // A sign in page of a proxy, an error in JSON, nothing
      throw const HlsFormatException(1, 'not a playlist: no #EXTM3U');
    }
  }

  var _isPlaylist = false;
  final List<({int line, String content})> lines = [];
  late final int lastLine;

  static final _attribute = RegExp(r'([A-Z0-9-]+)=("[^"]*"|[^",\s]*)(,|$)');

  /// The attributes of the tag [content], `NAME=value` or `NAME="value"`, separated by commas
  Map<String, String> attributes(String content, int line) {
    final text = content.substring(content.indexOf(':') + 1);
    final read = <String, String>{};
    var at = 0;
    while (at < text.length) {
      final match = _attribute.matchAsPrefix(text, at);
      if (match == null || (match.group(3) == ',' && match.end == text.length)) {
        throw HlsFormatException(line, 'attributes that cannot be read');
      }
      final value = match.group(2)!;
      final quoted = value.startsWith('"');
      if (read.containsKey(match.group(1)) || (value.isEmpty && !quoted)) {
        throw HlsFormatException(line, 'attributes that cannot be read');
      }
      read[match.group(1)!] = quoted ? value.substring(1, value.length - 1) : value;
      at = match.end;
    }
    return read;
  }
}
