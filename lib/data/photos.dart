import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Longest side of an uploaded photo, in pixels.
const maxPhotoSide = 1600;

/// Max photos per report (server: am_setting max_photos_per_report).
const maxPhotosPerReport = 3;

/// A photo attached to a report, already cleaned on the device.
class ReportPhoto {
  ReportPhoto(this.jpeg);

  /// JPEG bytes with no EXIF (no GPS, no camera serial).
  final Uint8List jpeg;
}

class UnsupportedPhoto implements Exception {
  @override
  String toString() => 'This photo format is not supported. Try another photo.';
}

/// Decodes any common image, applies its EXIF rotation to the pixels,
/// drops all metadata (EXIF holds the GPS position where it was taken) and
/// re-encodes a downscaled JPEG. Runs off the UI thread.
Future<ReportPhoto> cleanPhoto(Uint8List raw) async {
  final bytes = await Isolate.run(() => cleanPhotoSync(raw));
  if (bytes == null) throw UnsupportedPhoto();
  return ReportPhoto(bytes);
}

Uint8List? cleanPhotoSync(Uint8List raw) {
  final decoded = img.decodeImage(raw);
  if (decoded == null) return null;
  var image = img.bakeOrientation(decoded);
  if (image.width > maxPhotoSide || image.height > maxPhotoSide) {
    image = image.width >= image.height
        ? img.copyResize(image, width: maxPhotoSide)
        : img.copyResize(image, height: maxPhotoSide);
  }
  image.exif = img.ExifData();
  image.iccProfile = null; // can name the device model and a date
  image.textData = null; // PNG text chunks can carry metadata too
  return img.encodeJpg(image, quality: 82);
}
