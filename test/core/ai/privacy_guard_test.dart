import 'package:flutter_test/flutter_test.dart';
import 'package:reelsmith/core/ai/privacy_guard.dart';

void main() {
  void blocked(Object? payload, {bool typed = false}) =>
      expect(() => PrivacyGuard.assertTextOnly(payload, typedBlocks: typed), throwsA(isA<PrivacyViolation>()), reason: '$payload');
  void allowed(Object? payload, {bool typed = false}) => PrivacyGuard.assertTextOnly(payload, typedBlocks: typed);

  test('allows normal text, numbers, bools, nulls and bare file names', () {
    allowed(null);
    allowed({
      'role': 'user',
      'content': 'Trim from 0:05 to 0:20 and export as mp4, 1080p at 30 fps (16:9).',
      'n': 3,
      'b': true,
      'x': null,
      'list': ['a', 1, false],
    });
    allowed({'content': 'Saved as clip_edit.mp4 and Holiday.gif'});
    allowed({'content': 'Ratio 1/2 and a/b testing; http://example.com/page'});
    expect(PrivacyGuard.isClean('hello'), isTrue);
    PrivacyGuard.inspectString('');
  });

  test('blocks data URIs and base64 media', () {
    blocked({'content': 'see data:image/png;base64,AAAA'});
    blocked({'content': 'data:video/mp4;base64,AAA'});
    blocked({'content': 'iVBORw0KGgoAAAANSUhEUg'});
    blocked({'content': '/9j/4AAQSkZJRg'});
    blocked({'content': 'AAAAIGZ0eXBpc29t'});
    blocked({'content': 'GkXfo59ChoEBQveBAULygQRC84EIQoKEd2VibUKHgQRChYEC'});
    final run = List.generate(120, (i) => 'aB3'[i % 3]).join();
    blocked({'content': 'payload $run end'});
    // Long ids with underscores or a single case are not base64-like.
    allowed({'content': List.filled(120, 'a_b').join()});
    allowed({'content': List.filled(120, 'a').join()});
  });

  test('blocks raw media bytes', () {
    for (final s in ['\u0089PNG', 'xx JFIF', 'Exif\u0000', 'RIFF....WEBP', 'GIF89a', '....ftypisom', 'a\u0000b']) {
      blocked({'content': s});
    }
  });

  test('blocks Windows, UNC, Android and POSIX paths and local URIs', () {
    for (final s in [
      r'C:\Users\me\Videos\a.mp4',
      'D:/Clips/a.mov',
      r'\\server\share\a.mp4',
      '/storage/emulated/0/DCIM/Camera/a.mp4',
      '/sdcard/Movies/a.mp4',
      '/data/user/0/com.reelsmith/cache/x',
      '/home/me/a.mkv',
      '/Users/me/a.mkv',
      'content://media/external/video/media/42',
      'file:///C:/a.mp4',
      'see Clips/holiday.mp4',
      r'see clips\holiday.mp4',
    ]) {
      blocked({'content': s});
    }
    expect(PrivacyGuard.isClean(r'C:\a.mp4'), isFalse);
  });

  test('blocks media keys and multi-part content', () {
    blocked({'image_url': 'x'});
    blocked({'Video': 'x'});
    blocked({'file': 'x'});
    blocked({'audio': 'x'});
    blocked({
      'content': [
        {'type': 'text', 'text': 'hi'},
      ],
    });
    blocked({'type': 'image_url'});
    blocked({
      'nested': [
        {'type': 'input_audio'},
      ],
    });
    blocked({'C:\\x\\a.mp4': 1});
  });

  test('typed blocks allow text/tool blocks but not media or sources', () {
    allowed({
      'content': [
        {'type': 'text', 'text': 'hi'},
        {'type': 'tool_use', 'id': 'a', 'name': 'trim', 'input': <String, Object?>{}},
        {'type': 'tool_result', 'tool_use_id': 'a', 'content': 'ok'},
      ],
    }, typed: true);
    blocked({
      'content': [
        {'type': 'image', 'source': 'x'},
      ],
    }, typed: true);
    blocked({
      'content': ['plain'],
    }, typed: true);
    blocked({'source': 'x'}, typed: true);
  });

  test('opaque thinking blocks are skipped by identity only', () {
    final secretLooking = List.generate(120, (i) => 'aB3'[i % 3]).join();
    final thinking = <String, Object?>{'type': 'thinking', 'signature': secretLooking};
    final payload = {
      'content': [thinking],
    };
    PrivacyGuard.assertTextOnly(payload, typedBlocks: true, opaque: Set<Object>.identity()..add(thinking));
    final copy = Map<String, Object?>.of(thinking);
    expect(
      () => PrivacyGuard.assertTextOnly(
        {
          'content': [copy],
        },
        typedBlocks: true,
        opaque: Set<Object>.identity()..add(thinking),
      ),
      throwsA(isA<PrivacyViolation>()),
    );
    expect(const PrivacyViolation('x').toString(), 'x');
  });
}
