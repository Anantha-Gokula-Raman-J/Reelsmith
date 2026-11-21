import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/ffmpeg/progress_parser.dart';
import 'package:reelsmith/core/ffmpeg/toolchain.dart';
import 'package:reelsmith/core/models/media_info.dart';

import '../support/fakes.dart';

void main() {
  group('MediaInfo.parse', () {
    test('standard mp4', () {
      final m = MediaInfo.parse(r'C:\v\a.mp4', Fixtures.mp4H264());
      expect(m.duration, const Duration(seconds: 120, milliseconds: 500));
      expect(m.sizeBytes, 52428800);
      expect(m.video!.codec, 'h264');
      expect(m.video!.fps, closeTo(29.97, 0.01));
      expect(m.video!.interlaced, isFalse);
      expect(m.audioStreams.single.codec, 'aac');
      expect(m.displaySize, (1920, 1080));
    });

    test('interlaced TS with subtitles and 5.1 audio', () {
      final m = MediaInfo.parse('x.ts', Fixtures.tsInterlaced);
      expect(m.video!.interlaced, isTrue);
      expect(m.subtitleCount, 1);
      expect(m.audioStreams.single.channels, 6);
      expect(m.duration.inSeconds, 3600);
      expect(m.sizeBytes, 4294967296, reason: 'sizes above 2^31 must not overflow');
    });

    test('ignores cover art and applies display-matrix rotation', () {
      final m = MediaInfo.parse('p.mov', Fixtures.phoneRotated);
      expect(m.video!.codec, 'hevc', reason: 'attached_pic mjpeg must be skipped');
      expect(m.video!.rotation, 90);
      expect(m.video!.bitDepth, 10);
      expect(m.displaySize, (2160, 3840));
    });

    test('N/A duration and 0/0 frame rate fall back safely', () {
      final m = MediaInfo.parse('n.webm', Fixtures.noAudio);
      expect(m.duration, Duration.zero);
      expect(m.video!.fps, 24);
      expect(m.hasAudio, isFalse);
    });

    test('audio-only file has no displaySize', () {
      final m = MediaInfo.parse('a.wav', Fixtures.audioOnly);
      expect(m.hasVideo, isFalse);
      expect(m.displaySize, isNull);
    });

    test('malformed JSON throws FormatException', () {
      expect(() => MediaInfo.parse('x', 'not json'), throwsFormatException);
      expect(() => MediaInfo.parse('x', '[1,2]'), throwsFormatException);
    });

    test('parseFrameRate', () {
      expect(parseFrameRate('25/1'), 25);
      expect(parseFrameRate('0/0'), isNull);
      expect(parseFrameRate('30/0'), isNull);
      expect(parseFrameRate('23.976'), closeTo(23.976, 1e-9));
      expect(parseFrameRate('x'), isNull);
      expect(parseFrameRate(null), isNull);
    });
  });

  test('shortVersion trims build strings', () {
    expect(shortVersion('ffmpeg version 2023-07-13-git-9a2335444b-full_build-www.gyan.dev Copyright (c)'), '2023-07-13');
    expect(shortVersion('ffmpeg version 7.1.1-essentials_build-www.gyan.dev'), '7.1.1');
    expect(shortVersion('ffmpeg version n6.0 Copyright'), '6.0');
  });

  group('ProgressParser', () {
    test('emits one sample per block using out_time_us', () {
      final p = ProgressParser();
      final lines = [
        'frame=10',
        'fps=29.9',
        'out_time_us=2500000',
        'out_time_ms=2500000',
        'out_time=00:00:02.500000',
        'total_size=2048',
        'speed=1.5x',
        'progress=continue',
      ];
      ProgressSample? s;
      for (final l in lines) {
        s = p.addLine(l) ?? s;
      }
      expect(s!.outTime, const Duration(milliseconds: 2500));
      expect(s.speed, 1.5);
      expect(s.totalSize, 2048);
      expect(s.frame, 10);
      expect(s.done, isFalse);
    });

    test('handles N/A values and falls back to out_time clock', () {
      final p = ProgressParser();
      p.addLine('out_time_us=N/A');
      p.addLine('out_time=00:01:02.250000');
      p.addLine('speed=N/A');
      final s = p.addLine('progress=end')!;
      expect(s.outTime, const Duration(minutes: 1, seconds: 2, milliseconds: 250));
      expect(s.speed, isNull);
      expect(s.done, isTrue);
    });

    test('negative start times clamp to zero; garbage lines ignored', () {
      final p = ProgressParser();
      expect(p.addLine('garbage without equals'), isNull);
      p.addLine('out_time=-00:00:00.040000');
      expect(p.addLine('progress=continue')!.outTime, Duration.zero);
    });

    test('blocks do not leak values into the next block', () {
      final p = ProgressParser();
      p.addLine('speed=2x');
      p.addLine('progress=continue');
      p.addLine('out_time_us=1');
      expect(p.addLine('progress=continue')!.speed, isNull);
    });

    test('progressFraction holds below 100% until exit and guards zero', () {
      expect(progressFraction(const Duration(seconds: 5), const Duration(seconds: 10)), 0.5);
      expect(progressFraction(const Duration(seconds: 20), const Duration(seconds: 10)), 0.995);
      expect(progressFraction(const Duration(seconds: 5), Duration.zero), 0);
      expect(progressFraction(null, const Duration(seconds: 1)), 0);
    });
  });
}
