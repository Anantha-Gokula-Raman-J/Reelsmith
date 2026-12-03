import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/ffmpeg/command_builder.dart';
import 'package:reelsmith/core/models/edit_spec.dart';
import 'package:reelsmith/core/models/media_info.dart';
import 'package:reelsmith/core/models/options.dart';

import '../support/fakes.dart';

/// Value following [flag] in an argument list (null when absent).
String? argAfter(List<String> args, String flag) {
  final i = args.indexOf(flag);
  return i < 0 || i + 1 >= args.length ? null : args[i + 1];
}

void main() {
  const b = CommandBuilder();
  final mp4 = Fixtures.media(r'C:\in\movie.mp4');
  const out = r'C:\out\movie.mp4';

  group('common invariants', () {
    test('every command is non-interactive, reports progress to stdout and ends with the output path', () {
      final cmds = [
        b.convert(media: mp4, options: const ConvertOptions(), output: out),
        b.animated(media: mp4, gif: const GifOptions(), output: r'C:\o\a.gif'),
        b.snapshot(input: mp4.path, at: const Duration(seconds: 3), format: SnapshotFormat.png, output: r'C:\o\a.png'),
        b.extractAudio(media: mp4, format: AudioExportFormat.mp3, output: r'C:\o\a.mp3'),
      ];
      for (final c in cmds) {
        expect(c.args, containsAllInOrder(['-nostdin', '-y']));
        expect(argAfter(c.args, '-progress'), 'pipe:1');
        expect(c.args.last, isNot(startsWith('-')));
      }
    });

    test('paths with shell metacharacters are passed verbatim as single args', () {
      final weird = Fixtures.media(r'C:\in\Tom & Jerry ^ 100% (final) ünï.mp4');
      final c = b.convert(media: weird, options: const ConvertOptions(), output: r'C:\out\Tom & Jerry ^ 100%.mp4');
      expect(argAfter(c.args, '-i'), weird.path);
      expect(c.args.last, r'C:\out\Tom & Jerry ^ 100%.mp4');
    });
  });

  group('convert: quality presets', () {
    test('visually lossless HEVC on CPU uses x265 CRF 20, hvc1 tag and faststart', () {
      final c = b.convert(
        media: mp4,
        options: const ConvertOptions(codec: VideoCodec.hevc, backend: EncoderBackend.cpu),
        output: out,
      );
      expect(argAfter(c.args, '-c:v'), 'libx265');
      expect(argAfter(c.args, '-crf'), '20');
      expect(argAfter(c.args, '-tag:v'), 'hvc1');
      expect(argAfter(c.args, '-movflags'), '+faststart');
      expect(argAfter(c.args, '-pix_fmt'), 'yuv420p');
    });

    test('legacy encoder choices are all reachable', () {
      expect(CommandBuilder.encoderName(VideoCodec.h264, EncoderBackend.nvenc), 'h264_nvenc');
      expect(CommandBuilder.encoderName(VideoCodec.hevc, EncoderBackend.nvenc), 'hevc_nvenc');
      expect(CommandBuilder.encoderName(VideoCodec.hevc, EncoderBackend.cpu), 'libx265');
      expect(CommandBuilder.encoderName(VideoCodec.h264, EncoderBackend.cpu), 'libx264');
      expect(CommandBuilder.encoderName(VideoCodec.vp9, EncoderBackend.nvenc), isNull);
    });

    test('NVENC uses constant-quality VBR with b:v 0', () {
      final c = b.convert(
        media: mp4,
        options: const ConvertOptions(codec: VideoCodec.h264, backend: EncoderBackend.nvenc, quality: QualityMode.high),
        output: out,
      );
      expect(argAfter(c.args, '-c:v'), 'h264_nvenc');
      expect(argAfter(c.args, '-rc'), 'vbr');
      expect(argAfter(c.args, '-cq'), '22');
      expect(argAfter(c.args, '-b:v'), '0');
    });

    test('backend without the codec falls back to CPU with a warning', () {
      final c = b.convert(
        media: mp4,
        options: const ConvertOptions(container: OutputContainer.webm, codec: VideoCodec.vp9, backend: EncoderBackend.nvenc),
        output: r'C:\o\a.webm',
      );
      expect(argAfter(c.args, '-c:v'), 'libvpx-vp9');
      expect(c.warnings.join(), contains('using CPU'));
    });

    test('quality ladder is monotonic (smaller preset => higher CRF)', () {
      for (final codec in VideoCodec.values) {
        for (final be in EncoderBackend.values) {
          final values = [
            QualityMode.visuallyLossless,
            QualityMode.high,
            QualityMode.balanced,
            QualityMode.small,
          ].map((m) => CommandBuilder.qualityValue(codec, be, m)).toList();
          for (var i = 1; i < values.length; i++) {
            expect(values[i], greaterThan(values[i - 1]), reason: '$codec $be');
          }
        }
      }
    });

    test('custom CRF is clamped per codec scale', () {
      expect(CommandBuilder.qualityValue(VideoCodec.h264, EncoderBackend.cpu, QualityMode.custom, custom: 70), 51);
      expect(CommandBuilder.qualityValue(VideoCodec.av1, EncoderBackend.cpu, QualityMode.custom, custom: 70), 63);
      expect(CommandBuilder.qualityValue(VideoCodec.h264, EncoderBackend.cpu, QualityMode.custom, custom: -3), 0);
    });

    test('10-bit is honoured for HEVC but not H.264', () {
      final h = b.convert(
        media: mp4,
        options: const ConvertOptions(codec: VideoCodec.hevc, tenBit: true),
        output: out,
      );
      expect(argAfter(h.args, '-pix_fmt'), 'yuv420p10le');
      final a = b.convert(
        media: mp4,
        options: const ConvertOptions(codec: VideoCodec.h264, tenBit: true),
        output: out,
      );
      expect(argAfter(a.args, '-pix_fmt'), 'yuv420p');
      expect(a.warnings, isNotEmpty);
    });

    test('target size computes a bitrate from duration and audio', () {
      // 120.5 s, 25 MB, 192 kbps audio -> (25*8*1048576/1000*0.97)/120.5 - 192 ≈ 1496 kbps
      final c = b.convert(
        media: mp4,
        options: const ConvertOptions(quality: QualityMode.targetSize, targetSizeMb: 25, codec: VideoCodec.h264),
        output: out,
      );
      final kbps = int.parse(argAfter(c.args, '-b:v')!.replaceAll('k', ''));
      expect(kbps, inInclusiveRange(1450, 1550));
      expect(argAfter(c.args, '-crf'), isNull);
    });

    test('target size too small clamps to 100 kbps and warns', () {
      final c = b.convert(
        media: mp4,
        options: const ConvertOptions(quality: QualityMode.targetSize, targetSizeMb: 1),
        output: out,
      );
      expect(argAfter(c.args, '-b:v'), '100k');
      expect(c.warnings.join(), contains('very small'));
    });

    test('target size with unknown duration is rejected', () {
      final m = MediaInfo.parse('x.webm', Fixtures.noAudio);
      expect(
        () => b.convert(
          media: m,
          options: const ConvertOptions(quality: QualityMode.targetSize, container: OutputContainer.mkv),
          output: 'o.mkv',
        ),
        throwsA(isA<CommandException>()),
      );
    });
  });

  group('convert: lossless stream copy', () {
    test('copies video and compatible audio', () {
      final c = b.convert(
        media: mp4,
        options: const ConvertOptions(quality: QualityMode.lossless, container: OutputContainer.mkv),
        output: r'C:\o\a.mkv',
      );
      expect(argAfter(c.args, '-c:v'), 'copy');
      expect(argAfter(c.args, '-c:a'), 'copy');
      expect(argAfter(c.args, '-crf'), isNull);
    });

    test('rejects codec/container mismatch with a helpful message', () {
      final ts = MediaInfo.parse(r'C:\in\rec.ts', Fixtures.tsInterlaced);
      expect(
        () => b.convert(
          media: ts,
          options: const ConvertOptions(quality: QualityMode.lossless, container: OutputContainer.webm, codec: VideoCodec.vp9),
          output: 'o.webm',
        ),
        throwsA(isA<CommandException>().having((e) => e.message, 'message', contains('MKV'))),
      );
    });

    test('rejects video filters', () {
      expect(
        () => b.convert(
          media: mp4,
          options: const ConvertOptions(quality: QualityMode.lossless),
          output: out,
          edit: const EditSpec(rotation: 90),
        ),
        throwsA(isA<CommandException>()),
      );
    });

    test('trimmed stream copy warns about keyframes and normalizes timestamps', () {
      final c = b.convert(
        media: mp4,
        options: const ConvertOptions(quality: QualityMode.lossless),
        output: out,
        edit: const EditSpec(trim: TrimRange(Duration(seconds: 10), Duration(seconds: 20))),
      );
      expect(argAfter(c.args, '-avoid_negative_ts'), 'make_zero');
      expect(c.warnings.join(), contains('keyframes'));
      expect(c.args.indexOf('-ss'), lessThan(c.args.indexOf('-i')), reason: 'input seeking');
    });

    test('incompatible audio is re-encoded automatically (AC3 -> WebM)', () {
      final ts = MediaInfo.parse(r'C:\in\rec.ts', Fixtures.tsInterlaced);
      final c = b.convert(
        media: ts,
        options: const ConvertOptions(container: OutputContainer.webm, codec: VideoCodec.vp9),
        output: 'o.webm',
      );
      expect(argAfter(c.args, '-c:a'), 'libopus');
    });
  });

  group('convert: streams, subtitles, metadata', () {
    test('subtitles preserved in MKV only', () {
      final ts = MediaInfo.parse(r'C:\in\rec.ts', Fixtures.tsInterlaced);
      final mkv = b.convert(
        media: ts,
        options: const ConvertOptions(container: OutputContainer.mkv),
        output: 'o.mkv',
      );
      expect(mkv.args, containsAllInOrder(['-map', '0:s?', '-c:s', 'copy']));
      final mp4out = b.convert(
        media: ts,
        options: const ConvertOptions(container: OutputContainer.mp4),
        output: 'o.mp4',
      );
      expect(mp4out.args, isNot(contains('0:s?')));
      expect(mp4out.warnings.join(), contains('Subtitles'));
    });

    test('remove audio / mute produces -an and no audio map', () {
      for (final c in [
        b.convert(
          media: mp4,
          options: const ConvertOptions(audio: AudioMode.none),
          output: out,
        ),
        b.convert(media: mp4, options: const ConvertOptions(), output: out, edit: const EditSpec(mute: true)),
      ]) {
        expect(c.args, contains('-an'));
        expect(c.args, isNot(contains('0:a?')));
      }
    });

    test('metadata toggle', () {
      expect(argAfter(b.convert(media: mp4, options: const ConvertOptions(), output: out).args, '-map_metadata'), '0');
      expect(argAfter(b.convert(media: mp4, options: const ConvertOptions(keepMetadata: false), output: out).args, '-map_metadata'), '-1');
    });

    test('AVI uses MP3 audio when re-encoding', () {
      final c = b.convert(
        media: mp4,
        options: const ConvertOptions(container: OutputContainer.avi, codec: VideoCodec.h264, audio: AudioMode.aac),
        output: 'o.avi',
      );
      expect(argAfter(c.args, '-c:a'), 'libmp3lame');
    });

    test('normalized() fixes illegal codec/container combos', () {
      expect(const ConvertOptions(container: OutputContainer.webm, codec: VideoCodec.h264).normalized().codec, isIn([VideoCodec.vp9, VideoCodec.av1]));
      expect(const ConvertOptions(container: OutputContainer.avi, codec: VideoCodec.hevc).normalized().codec, VideoCodec.h264);
    });

    test('no streams -> CommandException', () {
      final empty = MediaInfo.parse('e', '{"streams":[],"format":{"duration":"1"}}');
      expect(() => b.convert(media: empty, options: const ConvertOptions(), output: out), throwsA(isA<CommandException>()));
    });
  });

  group('edits -> filters', () {
    test('filter order: deinterlace, crop, flip, rotate, scale, fps, speed (matches preview + Android)', () {
      final f = CommandBuilder.videoFilters(
        const EditSpec(
          deinterlace: true,
          crop: CropRect(x: 11, y: 21, width: 641, height: 361),
          rotation: 90,
          flipH: true,
          scaleHeight: 720,
          fps: 30,
          speed: 2,
        ),
      );
      // Flip first, then rotate: the editor preview is RotatedBox(Transform.flip(video))
      // and Android applies postScale before postRotate. (hflip,transpose=clock is
      // NOT the same image as transpose=clock,hflip.)
      expect(f, ['yadif=deint=interlaced', 'crop=640:360:10:20', 'hflip', 'transpose=clock', 'scale=-2:720:flags=lanczos', 'fps=30', 'setpts=PTS/2']);
    });

    test('rotate 90/270 with both flips keeps flips before the transpose', () {
      expect(CommandBuilder.videoFilters(const EditSpec(rotation: 270, flipV: true)), ['vflip', 'transpose=cclock']);
      expect(CommandBuilder.videoFilters(const EditSpec(rotation: 90, flipH: true, flipV: true)), ['hflip', 'vflip', 'transpose=clock']);
    });

    test('rotation 180 and 270', () {
      expect(CommandBuilder.videoFilters(const EditSpec(rotation: 180)), ['hflip', 'vflip']);
      expect(CommandBuilder.videoFilters(const EditSpec(rotation: 270)), ['transpose=cclock']);
    });

    test('atempo chain stays within 0.5..2 per stage', () {
      expect(CommandBuilder.atempoChain(1), isEmpty);
      expect(CommandBuilder.atempoChain(4), ['atempo=2.0', 'atempo=2']);
      expect(CommandBuilder.atempoChain(0.25), ['atempo=0.5', 'atempo=0.5']);
      expect(CommandBuilder.atempoChain(3), ['atempo=2.0', 'atempo=1.5']);
    });

    test('speed changes expected duration and forces audio re-encode', () {
      final c = b.convert(
        media: mp4,
        options: const ConvertOptions(audio: AudioMode.copy),
        output: out,
        edit: const EditSpec(speed: 2, trim: TrimRange(Duration.zero, Duration(seconds: 60))),
      );
      expect(c.expectedDuration, const Duration(seconds: 30));
      expect(argAfter(c.args, '-af'), 'atempo=2');
      expect(argAfter(c.args, '-c:a'), 'aac');
    });

    test('trim covering the whole file emits no -ss/-t', () {
      final c = b.convert(
        media: mp4,
        options: const ConvertOptions(),
        output: out,
        edit: EditSpec(trim: TrimRange(Duration.zero, mp4.duration)),
      );
      expect(c.args, isNot(contains('-ss')));
    });

    test('invalid edits are rejected before running ffmpeg', () {
      expect(
        () => b.convert(
          media: mp4,
          options: const ConvertOptions(),
          output: out,
          edit: const EditSpec(trim: TrimRange(Duration(seconds: 50), Duration(seconds: 10))),
        ),
        throwsA(isA<CommandException>()),
      );
      expect(
        () => b.convert(
          media: mp4,
          options: const ConvertOptions(),
          output: out,
          edit: const EditSpec(crop: CropRect(x: 1900, y: 0, width: 200, height: 100)),
        ),
        throwsA(isA<CommandException>()),
      );
    });
  });

  group('GIF / WebP', () {
    test('two-pass palette in a single filter graph, infinite loop by default', () {
      final c = b.animated(
        media: mp4,
        gif: const GifOptions(fps: 12, width: 480, maxColors: 128),
        output: 'a.gif',
        edit: const EditSpec(trim: TrimRange(Duration(seconds: 5), Duration(seconds: 8))),
      );
      final graph = argAfter(c.args, '-filter_complex')!;
      expect(graph, contains('fps=12'));
      expect(graph, contains("scale=w='min(480,iw)'"));
      expect(graph, contains('palettegen=max_colors=128:stats_mode=diff'));
      expect(graph, contains('paletteuse=dither=sierra2_4a'));
      expect(argAfter(c.args, '-loop'), '0');
      expect(c.expectedDuration, const Duration(seconds: 3));
      expect(argAfter(c.args, '-f'), 'gif');
    });

    test('no-loop and source width', () {
      final c = b.animated(media: mp4, gif: const GifOptions(loop: false, width: -1), output: 'a.gif');
      expect(argAfter(c.args, '-loop'), '-1');
      expect(argAfter(c.args, '-filter_complex'), isNot(contains('scale=')));
    });

    test('animated WebP uses libwebp', () {
      final c = b.animated(
        media: mp4,
        gif: const GifOptions(format: AnimatedFormat.webp),
        output: 'a.webp',
      );
      expect(argAfter(c.args, '-c:v'), 'libwebp');
      expect(argAfter(c.args, '-f'), 'webp');
    });

    test('long clip warns; audio-only rejected', () {
      expect(b.animated(media: mp4, gif: const GifOptions(), output: 'a.gif').warnings, isNotEmpty);
      final a = MediaInfo.parse('a.wav', Fixtures.audioOnly);
      expect(() => b.animated(media: a, gif: const GifOptions(), output: 'a.gif'), throwsA(isA<CommandException>()));
    });
  });

  group('snapshots, frames, audio, merge', () {
    test('snapshot seeks accurately and grabs one full-quality frame', () {
      final c = b.snapshot(input: mp4.path, at: const Duration(seconds: 12, milliseconds: 345), format: SnapshotFormat.jpg, output: 'a.jpg');
      expect(argAfter(c.args, '-ss'), '12.345');
      expect(c.args.indexOf('-ss'), lessThan(c.args.indexOf('-i')));
      expect(argAfter(c.args, '-frames:v'), '1');
      expect(argAfter(c.args, '-q:v'), '1');
    });

    test('snapshot applies geometry edits only', () {
      final c = b.snapshot(
        input: mp4.path,
        at: Duration.zero,
        format: SnapshotFormat.png,
        output: 'a.png',
        edit: const EditSpec(rotation: 90, speed: 2, fps: 10),
      );
      expect(argAfter(c.args, '-vf'), 'transpose=clock');
    });

    test('frame sequence uses fps=1/N and a numbered pattern', () {
      final c = b.frameSequence(media: mp4, every: const Duration(milliseconds: 2500), format: SnapshotFormat.png, outputPattern: r'C:\o\f_%05d.png');
      expect(argAfter(c.args, '-vf'), 'fps=1/2.5');
      expect(c.args.last, r'C:\o\f_%05d.png');
      expect(() => b.frameSequence(media: mp4, every: Duration.zero, format: SnapshotFormat.png, outputPattern: 'x'), throwsA(isA<CommandException>()));
    });

    test('image sequence pattern escapes % in folder names (image2 muxer)', () {
      expect(CommandBuilder.imageSequencePattern(r'C:\100% done\clip_frames', 'png'), r'C:\100%% done\clip_frames\frame_%05d.png');
    });

    test('extract audio formats', () {
      expect(argAfter(b.extractAudio(media: mp4, format: AudioExportFormat.flac, output: 'a.flac').args, '-c:a'), 'flac');
      expect(argAfter(b.extractAudio(media: mp4, format: AudioExportFormat.copy, output: 'a.mka').args, '-c:a'), 'copy');
      expect(argAfter(b.extractAudio(media: mp4, format: AudioExportFormat.wav, output: 'a.wav').args, '-c:a'), 'pcm_s16le');
      final silent = MediaInfo.parse('n.webm', Fixtures.noAudio);
      expect(() => b.extractAudio(media: silent, format: AudioExportFormat.mp3, output: 'a.mp3'), throwsA(isA<CommandException>()));
    });

    test('concat list escapes single quotes', () {
      expect(CommandBuilder.concatListEntry(r"C:\it's\a.mp4"), r"file 'C:\it'\''s\a.mp4'");
    });

    test('fast merge requires identical streams', () {
      final a = Fixtures.media(r'C:\a.mp4');
      final bb = Fixtures.media(r'C:\b.mp4');
      final c = b.mergeCopy(inputs: [a, bb], listFile: r'C:\t\l.txt', output: r'C:\o\m.mp4');
      expect(c.tempFiles[r'C:\t\l.txt'], contains("file 'C:\\b.mp4'"));
      expect(c.expectedDuration, a.duration + bb.duration);
      final other = MediaInfo.parse(r'C:\c.mp4', Fixtures.mp4H264(width: 1280, height: 720));
      expect(() => b.mergeCopy(inputs: [a, other], listFile: 'l', output: 'o'), throwsA(isA<CommandException>()));
      expect(() => b.mergeCopy(inputs: [a], listFile: 'l', output: 'o'), throwsA(isA<CommandException>()));
    });

    test('re-encode merge normalizes and synthesizes silence for silent inputs', () {
      final a = Fixtures.media(r'C:\a.mp4');
      final silent = MediaInfo.parse(r'C:\s.mkv', Fixtures.mp4H264().replaceAll(RegExp(r',\s*\{"index":1,[^}]*\{[^}]*\}\}'), ''));
      expect(silent.hasAudio, isFalse);
      final c = b.mergeReencode(inputs: [a, silent], options: const ConvertOptions(), output: 'o.mp4');
      expect(c.args, contains('anullsrc=r=48000:cl=stereo'));
      final graph = argAfter(c.args, '-filter_complex')!;
      expect(graph, contains('concat=n=2:v=1:a=1'));
      expect(graph, contains('[2:a:0]'), reason: 'silent source maps to generated input #2');
    });
  });

  group('audit 02 regressions', () {
    // A 5.1(side) AC3 movie rip in MKV (the layout libopus rejects).
    final ac3Mkv = MediaInfo.parse(r'C:\in\rip.mkv', '''
{"streams":[
 {"index":0,"codec_name":"h264","codec_type":"video","width":1920,"height":1080,"pix_fmt":"yuv420p","avg_frame_rate":"24/1","disposition":{}},
 {"index":1,"codec_name":"ac3","codec_type":"audio","channels":6,"channel_layout":"5.1(side)","sample_rate":"48000","disposition":{}}
],"format":{"format_name":"matroska,webm","duration":"60","size":"1000000"}}''');

    test('#2 Opus is never written into MOV (AAC) or AVI (MP3), with a warning', () {
      for (final (container, codec) in [(OutputContainer.mov, 'aac'), (OutputContainer.avi, 'libmp3lame')]) {
        final c = b.convert(
          media: mp4,
          options: ConvertOptions(container: container, codec: VideoCodec.h264, audio: AudioMode.opus),
          output: 'o.${container.extension}',
        );
        expect(argAfter(c.args, '-c:a'), codec, reason: container.label);
        expect(c.args, isNot(contains('libopus')));
        expect(c.warnings.join(), contains('cannot hold Opus'));
      }
      // MKV / MP4 / WebM still honour Opus.
      for (final container in [OutputContainer.mkv, OutputContainer.mp4, OutputContainer.webm]) {
        final c = b.convert(
          media: mp4,
          options: ConvertOptions(container: container, audio: AudioMode.opus),
          output: 'o.${container.extension}',
        );
        expect(argAfter(c.args, '-c:a'), 'libopus', reason: container.label);
      }
    });

    test('#3 every Opus encode ends its audio chain with a libopus-legal aformat', () {
      final webm = b.convert(
        media: ac3Mkv,
        options: const ConvertOptions(container: OutputContainer.webm),
        output: 'o.webm',
      );
      expect(argAfter(webm.args, '-c:a'), 'libopus');
      expect(argAfter(webm.args, '-af'), CommandBuilder.opusChannelLayouts);
      expect(CommandBuilder.opusChannelLayouts, isNot(contains('5.1(side)')));
      // Speed edits keep atempo first, aformat last.
      final fast = b.convert(
        media: ac3Mkv,
        options: const ConvertOptions(container: OutputContainer.mkv, audio: AudioMode.opus),
        output: 'o.mkv',
        edit: const EditSpec(speed: 2),
      );
      expect(argAfter(fast.args, '-af'), 'atempo=2,${CommandBuilder.opusChannelLayouts}');
      final opus = b.extractAudio(media: ac3Mkv, format: AudioExportFormat.opus, output: 'a.opus');
      expect(argAfter(opus.args, '-af'), CommandBuilder.opusChannelLayouts);
      // Not added for other encoders.
      final aac = b.convert(
        media: ac3Mkv,
        options: const ConvertOptions(audio: AudioMode.aac),
        output: 'o.mp4',
      );
      expect(aac.args, isNot(contains('-af')));
      expect(b.extractAudio(media: ac3Mkv, format: AudioExportFormat.mp3, output: 'a.mp3').args, isNot(contains('-af')));
    });

    test('#4 MediaInfo keeps subtitle codecs; mov_text becomes SRT in MKV, others copy', () {
      final phone = MediaInfo.parse(r'C:\in\itunes.mp4', '''
{"streams":[
 {"index":0,"codec_name":"h264","codec_type":"video","width":1280,"height":720,"avg_frame_rate":"25/1","disposition":{}},
 {"index":1,"codec_name":"aac","codec_type":"audio","channels":2,"disposition":{}},
 {"index":2,"codec_name":"subrip","codec_type":"subtitle","disposition":{}},
 {"index":3,"codec_name":"mov_text","codec_type":"subtitle","disposition":{}}
],"format":{"format_name":"mov,mp4","duration":"10","size":"1000"}}''');
      expect(phone.subtitleCount, 2);
      expect(phone.subtitleCodecs, ['subrip', 'mov_text']);
      final c = b.convert(
        media: phone,
        options: const ConvertOptions(container: OutputContainer.mkv, quality: QualityMode.lossless),
        output: 'o.mkv',
      );
      expect(c.args, containsAllInOrder(['-map', '0:s?', '-c:s:0', 'copy', '-c:s:1', 'srt']));
      expect(c.args, isNot(contains('-c:s')), reason: 'no conflicting global -c:s');
      // Backward compatible: a MediaInfo built without codecs still copies.
      const legacy = MediaInfo(path: 'x.mkv', duration: Duration(seconds: 5), sizeBytes: 1, formatName: 'matroska', subtitleCount: 1);
      expect(legacy.subtitleCodecs, isEmpty);
    });

    test('#10 fast merge refuses audio mismatches (missing track, codec, channels, rate)', () {
      final a = Fixtures.media(r'C:\a.mp4');
      final videoOnly = MediaInfo.parse(r'C:\v.mp4', Fixtures.mp4H264().replaceAll(RegExp(r',\s*\{"index":1,[^}]*\{[^}]*\}\}'), ''));
      expect(videoOnly.hasAudio, isFalse);
      final opus = MediaInfo.parse(r'C:\o.mp4', Fixtures.mp4H264().replaceFirst('"codec_name":"aac"', '"codec_name":"opus"'));
      final mono = MediaInfo.parse(r'C:\m.mp4', Fixtures.mp4H264().replaceFirst('"channels":2', '"channels":1'));
      final rate = MediaInfo.parse(r'C:\r.mp4', Fixtures.mp4H264().replaceFirst('"48000"', '"44100"'));
      for (final other in [videoOnly, opus, mono, rate]) {
        expect(
          () => b.mergeCopy(inputs: [a, other], listFile: 'l', output: 'o'),
          throwsA(isA<CommandException>().having((e) => e.message, 'message', contains('Re-encode'))),
          reason: other.path,
        );
        expect(() => b.mergeCopy(inputs: [other, a], listFile: 'l', output: 'o'), throwsA(isA<CommandException>()));
      }
      // Two silent clips are fine.
      expect(b.mergeCopy(inputs: [videoOnly, videoOnly], listFile: 'l', output: 'o').isRunnable, isTrue);
    });

    test('#13 custom quality survives a settings round trip up to 63 (AV1/VP9)', () {
      const o = ConvertOptions(container: OutputContainer.mkv, codec: VideoCodec.av1, quality: QualityMode.custom, customQuality: 55);
      final back = ConvertOptions.fromJson(o.toJson());
      expect(back.customQuality, 55);
      expect(CommandBuilder.qualityValue(VideoCodec.av1, EncoderBackend.cpu, QualityMode.custom, custom: back.customQuality), 55);
      // H.264 still clamps to 51 in the builder; hostile values clamp to 63.
      expect(CommandBuilder.qualityValue(VideoCodec.h264, EncoderBackend.cpu, QualityMode.custom, custom: 55), 51);
      expect(ConvertOptions.fromJson({'customQuality': 99}).customQuality, 63);
    });
  });
}
