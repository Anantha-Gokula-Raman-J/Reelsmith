/// The privacy boundary. Every outbound AI payload is inspected right before
/// the network call: only text about the clip may leave the device, never
/// media bytes, base64 blobs, data/content URIs or local paths.
library;

class PrivacyViolation implements Exception {
  const PrivacyViolation(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract final class PrivacyGuard {
  static const _forbiddenKeys = {
    'image',
    'images',
    'image_url',
    'input_image',
    'image_base64',
    'b64_json',
    'file',
    'file_data',
    'file_id',
    'pixels',
    'thumbnail',
    'mask',
    'attachment',
    'attachments',
    'audio',
    'input_audio',
    'video',
    'video_url',
    'input_video',
    'frames',
  };

  /// Content block types a typed-block payload (Anthropic Messages) may carry.
  static const textBlockTypes = {'text', 'tool_use', 'tool_result', 'thinking', 'redacted_thinking'};

  static const _mediaTypes = {'image_url', 'input_image', 'image', 'document', 'input_audio', 'input_file', 'file', 'video_url'};

  static final _base64Run = RegExp(r'[A-Za-z0-9+/_-]{100,}={0,2}');
  // Base64 headers of PNG, JPEG, WebP/RIFF, GIF, MP4/HEIF (ftyp) and Matroska/WebM (EBML).
  static final _base64Signature = RegExp(
    r'iVBORw0KGgo|/9j/[0-9A-Za-z+/]{4}|UklGR|R0lGOD|AAAA[A-Za-z0-9+/]{2}ZnR5c|AAAA[A-Za-z0-9+/]{2}Z0eX[A-Za-z0-9+/]|GkXfo',
  );
  static final _localUri = RegExp(r'\b(file|content|blob|ms-appdata|ms-appx|android\.resource)://', caseSensitive: false);
  static final _dataUri = RegExp(r'data:[a-z]+/[a-z0-9.+-]+;base64,', caseSensitive: false);
  static final _localPath = RegExp(
    r'''((?<![A-Za-z0-9])[A-Za-z]:[\\/]|\\\\[^\\\s]+\\|/storage/|/sdcard/|/mnt/|/data/(user|data|media)/|/DCIM/|/Movies/|/Download/|\\Users\\|/Users/|/home/|/tmp/|/var/)[^\s"']*''',
    caseSensitive: false,
  );
  static final _mediaExtension = RegExp(
    r'\.(mp4|m4v|mkv|mov|webm|avi|wmv|flv|ts|mts|m2ts|3gp|mpg|mpeg|gif|jpe?g|png|webp|heic|bmp|tiff?|mp3|m4a|aac|wav|flac|opus|ogg|mka)\b',
    caseSensitive: false,
  );

  static bool _looksLikeBase64(String run) =>
      run.contains(RegExp('[A-Z]')) && run.contains(RegExp('[a-z]')) && run.contains(RegExp('[0-9]')) && !run.contains('_');

  /// Throws [PrivacyViolation] when [payload] (decoded JSON) is not plain text.
  /// [typedBlocks] allows `content` arrays of text/tool blocks (Anthropic
  /// Messages); off for every OpenAI-format payload. [opaque] holds thinking
  /// blocks the provider sent and that go back unchanged (matched by identity).
  static void assertTextOnly(Object? payload, {bool typedBlocks = false, Set<Object>? opaque}) {
    switch (payload) {
      case null:
        return;
      case Map():
        if (opaque != null && opaque.contains(payload) && (payload['type'] == 'thinking' || payload['type'] == 'redacted_thinking')) return;
        for (final e in payload.entries) {
          final key = e.key.toString();
          final value = e.value;
          if (_forbiddenKeys.contains(key.toLowerCase())) throw PrivacyViolation("Blocked: field '$key' could carry media data.");
          if (key == 'content' && value is List) {
            if (!typedBlocks) throw const PrivacyViolation('Blocked: multi-part message content is not allowed (text only).');
            for (final part in value) {
              if (part is! Map || !textBlockTypes.contains(part['type'])) throw const PrivacyViolation('Blocked: only text and tool blocks may be sent.');
            }
          }
          if (key == 'type' && _mediaTypes.contains(value)) throw const PrivacyViolation('Blocked: media content part.');
          if (typedBlocks && key == 'source') throw const PrivacyViolation("Blocked: field 'source' could carry media data.");
          if (key.isNotEmpty) inspectString(key);
          assertTextOnly(value, typedBlocks: typedBlocks, opaque: opaque);
        }
        return;
      case List():
        for (final item in payload) {
          assertTextOnly(item, typedBlocks: typedBlocks, opaque: opaque);
        }
        return;
      case String():
        inspectString(payload);
        return;
      default:
        return; // numbers, booleans
    }
  }

  /// Throws [PrivacyViolation] when [s] carries media bytes, a local URI or a path.
  static void inspectString(String s) {
    if (s.isEmpty) return;
    if (_dataUri.hasMatch(s)) throw const PrivacyViolation('Blocked: data URI.');
    if (_base64Signature.hasMatch(s)) throw const PrivacyViolation('Blocked: base64-encoded media data.');
    for (final m in _base64Run.allMatches(s)) {
      if (_looksLikeBase64(m.group(0)!)) throw const PrivacyViolation('Blocked: long base64/binary-like run.');
    }
    if (_localUri.hasMatch(s)) throw const PrivacyViolation('Blocked: local file/content URI.');
    if (s.contains('\u0089PNG') ||
        s.contains('JFIF') ||
        s.contains('Exif\u0000') ||
        (s.contains('RIFF') && s.contains('WEBP')) ||
        s.startsWith('GIF8') ||
        s.contains('ftypisom') ||
        s.contains('\u0000')) {
      throw const PrivacyViolation('Blocked: media file bytes.');
    }
    if (_localPath.hasMatch(s)) throw const PrivacyViolation('Blocked: local file path.');
    // A bare media file name is allowed only without directories.
    for (final m in _mediaExtension.allMatches(s)) {
      final start = m.start - 64 < 0 ? 0 : m.start - 64;
      final before = s.substring(start, m.start);
      var cut = -1;
      for (final ch in const [' ', '"', "'", '\n', '\t', '(']) {
        final i = before.lastIndexOf(ch);
        if (i > cut) cut = i;
      }
      final token = before.substring(cut + 1);
      if (token.contains('/') || token.contains(r'\')) throw const PrivacyViolation('Blocked: media file path.');
    }
  }

  /// True when [s] passes [inspectString].
  static bool isClean(String s) {
    try {
      inspectString(s);
      return true;
    } on PrivacyViolation {
      return false;
    }
  }
}
