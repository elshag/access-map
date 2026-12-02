import 'dart:typed_data';

import 'package:access_map/data/models.dart';
import 'package:access_map/data/photos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// A JPEG like a phone camera makes: GPS position in EXIF and a rotation flag.
Uint8List phoneJpeg({int width = 2000, int height = 1000, int orientation = 6}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(200, 30, 30));
  image.exif.imageIfd.orientation = orientation;
  image.exif.gpsIfd['GPSLatitude'] = img.IfdValueRational.list([
    img.Rational(40, 1), img.Rational(10, 1), img.Rational(5212, 100),
  ]);
  image.exif.gpsIfd['GPSLatitudeRef'] = img.IfdValueAscii('N');
  return img.encodeJpg(image);
}

void main() {
  test('the test photo really carries GPS data', () {
    final decoded = img.decodeJpg(phoneJpeg())!;
    expect(decoded.exif.gpsIfd.isEmpty, isFalse);
  });

  test('cleaning removes GPS and all EXIF', () {
    final out = img.decodeJpg(cleanPhotoSync(phoneJpeg())!)!;
    expect(out.exif.gpsIfd.isEmpty, isTrue);
    expect(out.exif.imageIfd.isEmpty, isTrue);
  });

  test('cleaning applies the rotation and downscales the longest side', () {
    // orientation 6 = rotate 90 degrees: 2000x1000 becomes 1000x2000, then 800x1600
    final out = img.decodeJpg(cleanPhotoSync(phoneJpeg())!)!;
    expect(out.width, 800);
    expect(out.height, maxPhotoSide);
  });

  test('small photos keep their size', () {
    final out = img.decodeJpg(cleanPhotoSync(phoneJpeg(width: 640, height: 480, orientation: 1))!)!;
    expect((out.width, out.height), (640, 480));
  });

  test('non-images are rejected', () async {
    expect(cleanPhotoSync(Uint8List.fromList([1, 2, 3])), isNull);
    expect(cleanPhoto(Uint8List.fromList([1, 2, 3])), throwsA(isA<UnsupportedPhoto>()));
  });

  test('photo paths come from the GeoJSON properties', () {
    final node = MapNode.fromGeoJson({
      'type': 'Feature',
      'id': 'n1',
      'geometry': {'type': 'Point', 'coordinates': [44.5, 40.1]},
      'properties': {'name': 'X', 'source': 'crowd', 'status': 'published', 'photos': ['u/a.jpg']},
    });
    expect(node.photos, ['u/a.jpg']);
    expect(MapNode.fromGeoJson(node.toGeoJson()).photos, ['u/a.jpg']);
  });

  test('the thank-you text says when photos will appear', () {
    final r = SubmitResult(nodeId: 'n', status: 'accepted', photoCount: 2);
    expect(r.explanation, contains('photos will be shown once the place is verified'));
  });
}
