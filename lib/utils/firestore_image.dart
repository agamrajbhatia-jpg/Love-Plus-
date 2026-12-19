import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

/// Photos are saved straight into Firestore as small JPEG data URLs
/// ("data:image/jpeg;base64,...") because Cloud Storage is not available
/// on the free Spark plan. Old photos that are https links keep working.

/// Largest data URL we write. Firestore documents can be at most 1 MiB.
const int kMaxPhotoChars = 700 * 1024;
const int kMaxAvatarChars = 120 * 1024;

bool isDataImageUrl(String? url) => url != null && url.startsWith('data:image');

bool isUsableImageUrl(String? url) =>
    url != null && (url.startsWith('http') || isDataImageUrl(url));

/// Shrinks [bytes] (any common format) to a JPEG whose longest side is at most
/// [maxSide] and whose data URL fits in [maxChars]. Runs off the UI thread.
Future<String> encodeImageDataUrl(
  Uint8List bytes, {
  int maxSide = 1080,
  int maxChars = kMaxPhotoChars,
}) async {
  final String? result = await compute(_encodeJob, _EncodeArgs(bytes, maxSide, maxChars));
  if (result == null) {
    throw Exception('Could not read this photo. Please try another one.');
  }
  return result;
}

/// Profile pictures and map pins: small square-ish avatar.
Future<String> encodeAvatarDataUrl(Uint8List bytes) =>
    encodeImageDataUrl(bytes, maxSide: 320, maxChars: kMaxAvatarChars);

class _EncodeArgs {
  final Uint8List bytes;
  final int maxSide;
  final int maxChars;
  const _EncodeArgs(this.bytes, this.maxSide, this.maxChars);
}

String? _encodeJob(_EncodeArgs a) {
  img.Image? decoded = img.decodeImage(a.bytes);
  if (decoded == null) return null;
  decoded = img.bakeOrientation(decoded);

  int side = a.maxSide;
  while (true) {
    img.Image frame = decoded;
    final longest = frame.width > frame.height ? frame.width : frame.height;
    if (longest > side) {
      frame = frame.width >= frame.height
          ? img.copyResize(frame, width: side, interpolation: img.Interpolation.average)
          : img.copyResize(frame, height: side, interpolation: img.Interpolation.average);
    }
    for (final q in const [86, 78, 70, 62, 54]) {
      final jpg = img.encodeJpg(frame, quality: q);
      // base64 is 4/3 of the byte size, plus the short prefix.
      if ((jpg.length * 4 / 3) + 32 <= a.maxChars) {
        return 'data:image/jpeg;base64,${base64Encode(jpg)}';
      }
    }
    if (side <= 240) return null;
    side = (side * 0.8).round();
  }
}

// Decoded bytes for data URLs, so a rebuild doesn't decode base64 again.
final LinkedHashMap<int, Uint8List> _bytesCache = LinkedHashMap<int, Uint8List>();

Uint8List? dataUrlBytes(String url) {
  final key = url.hashCode ^ url.length;
  final hit = _bytesCache.remove(key);
  if (hit != null) {
    _bytesCache[key] = hit; // most recently used
    return hit;
  }
  try {
    final comma = url.indexOf(',');
    if (comma < 0) return null;
    final bytes = base64Decode(url.substring(comma + 1));
    _bytesCache[key] = bytes;
    while (_bytesCache.length > 24) {
      _bytesCache.remove(_bytesCache.keys.first);
    }
    return bytes;
  } catch (_) {
    return null;
  }
}

/// ImageProvider for either an https link or a data URL.
ImageProvider appImageProvider(String url) {
  if (isDataImageUrl(url)) {
    final bytes = dataUrlBytes(url);
    if (bytes != null) return MemoryImage(bytes);
  }
  return CachedNetworkImageProvider(url);
}

/// Drop-in for CachedNetworkImage that also shows data URL photos.
class AppImage extends StatelessWidget {
  const AppImage({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.fit,
    this.alignment = Alignment.center,
    this.placeholder,
    this.errorWidget,
    this.fadeInDuration = const Duration(milliseconds: 500),
  });

  final String imageUrl;
  final double? width;
  final double? height;
  final BoxFit? fit;
  final Alignment alignment;
  final PlaceholderWidgetBuilder? placeholder;
  final LoadingErrorWidgetBuilder? errorWidget;
  final Duration fadeInDuration;

  @override
  Widget build(BuildContext context) {
    if (isDataImageUrl(imageUrl)) {
      final bytes = dataUrlBytes(imageUrl);
      Widget error(Object e) => errorWidget != null
          ? errorWidget!(context, imageUrl, e)
          : SizedBox(width: width, height: height);
      if (bytes == null) return error('Invalid image data');
      return Image.memory(
        bytes,
        width: width,
        height: height,
        fit: fit,
        alignment: alignment,
        gaplessPlayback: true,
        errorBuilder: (context, e, _) => error(e),
      );
    }
    return CachedNetworkImage(
      imageUrl: imageUrl,
      width: width,
      height: height,
      fit: fit,
      alignment: alignment,
      placeholder: placeholder,
      errorWidget: errorWidget,
      fadeInDuration: fadeInDuration,
    );
  }
}
