import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

class DeviceFix {
  DeviceFix(this.position, this.accuracyMeters);
  final LatLng position;
  final double accuracyMeters;
}

/// One location reading at the moment of use. The app never tracks location
/// in the background; the server keeps this reading only until verification.
Future<DeviceFix?> currentFix() async {
  if (!await Geolocator.isLocationServiceEnabled()) return null;
  var permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) {
    permission = await Geolocator.requestPermission();
  }
  if (permission == LocationPermission.denied ||
      permission == LocationPermission.deniedForever) {
    return null;
  }
  try {
    final p = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 15),
      ),
    );
    return DeviceFix(LatLng(p.latitude, p.longitude), p.accuracy);
  } catch (_) {
    return null;
  }
}
