// Adapted from TriTrack (github not public)
// lib/core/providers/gps_provider.dart at commit 90967b6 on 2026-12-18. Kept
// as TriTrack has them: the position stream's permission check and settings
// (high accuracy, 5 m between fixes), LocationFault, LocationProblem,
// locationProblemFor and describeLocationProblem. Changes: no Riverpod (the
// stream is a plain notifier, DeviceLocation), started on the first press of
// the My Location button rather than when the map opens, so the app asks for
// the location only when somebody wants it; TriTrack's retry policy is left
// out; the messages name this app instead of TriTrack.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

/// The device's latest position, once asked for, and why there is none.
class DeviceLocation extends ChangeNotifier {
  DeviceLocation({LocationSource? source})
      : _source = source ?? const GeolocatorSource();

  /// The one the map uses. Replaced only by tests.
  static DeviceLocation instance = DeviceLocation();

  final LocationSource _source;
  StreamSubscription<Position>? _sub;

  /// The latest fix, or null before the first.
  Position? position;

  /// Why there is no position, when asking failed.
  LocationProblem? problem;

  bool get started => _sub != null;

  /// Starts following the device's position, asking for permission if it
  /// has not been given (TriTrack's gpsPosition). Returns the problem if
  /// the location cannot be had; null when the stream is running.
  Future<LocationProblem?> start() async {
    if (_sub != null) return null;
    try {
      var permission = await _source.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await _source.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return _fail(await _source.describe());
      }
      _sub = _source.positions().listen(
        (p) {
          position = p;
          problem = null;
          notifyListeners();
        },
        onError: (Object _) async {
          await _sub?.cancel();
          _sub = null;
          _fail(await _source.describe() ?? unknownLocationProblem);
        },
      );
      return null;
    } catch (_) {
      return _fail(await _source.describe() ?? unknownLocationProblem);
    }
  }

  LocationProblem? _fail(LocationProblem? p) {
    problem = p ?? unknownLocationProblem;
    notifyListeners();
    return problem;
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

/// Where positions come from: Geolocator, or a stand-in in a test.
abstract class LocationSource {
  const LocationSource();
  Future<LocationPermission> checkPermission();
  Future<LocationPermission> requestPermission();
  Stream<Position> positions();
  Future<LocationProblem?> describe();
}

class GeolocatorSource extends LocationSource {
  const GeolocatorSource();

  @override
  Future<LocationPermission> checkPermission() => Geolocator.checkPermission();

  @override
  Future<LocationPermission> requestPermission() =>
      Geolocator.requestPermission();

  @override
  Stream<Position> positions() => Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 5,
        ),
      );

  @override
  Future<LocationProblem?> describe() => describeLocationProblem();
}

/// What is wrong with the device's location.
enum LocationFault {
  /// Location is off for the whole device.
  serviceDisabled,

  /// This app has been refused, but asking again is still allowed.
  permissionDenied,

  /// This app has been refused permanently; only the system settings can
  /// change it.
  permissionDeniedForever,

  /// The device could not say.
  unknown,
}

/// A refused location, and the sentence to show a person.
class LocationProblem {
  const LocationProblem(this.fault, this.message);

  final LocationFault fault;

  /// Always ends with something to try.
  final String message;

  @override
  String toString() => 'LocationProblem(${fault.name}): $message';
}

const LocationProblem unknownLocationProblem = LocationProblem(
  LocationFault.unknown,
  'The app could not check this device\'s location settings. Check that '
  'Location is on for the device and allowed for this app, then try again.',
);

/// What is wrong with this device's location, given what the system says,
/// or null if nothing is.
LocationProblem? locationProblemFor({
  required bool serviceEnabled,
  required LocationPermission permission,
}) {
  if (!serviceEnabled) {
    return const LocationProblem(
      LocationFault.serviceDisabled,
      'Location is switched off for this device. Turn it on in the system '
      'settings, then try again.',
    );
  }
  return switch (permission) {
    LocationPermission.denied => const LocationProblem(
      LocationFault.permissionDenied,
      'This app has not been allowed to use your location. Try again and '
      'choose Allow when asked.',
    ),
    LocationPermission.deniedForever => const LocationProblem(
      LocationFault.permissionDeniedForever,
      'This app has been permanently denied your location. Turn Location on '
      'for it in the system settings, then try again.',
    ),
    LocationPermission.unableToDetermine => unknownLocationProblem,
    LocationPermission.whileInUse || LocationPermission.always => null,
  };
}

/// What is wrong with this device's location, or null if nothing is. Never
/// throws.
Future<LocationProblem?> describeLocationProblem() async {
  try {
    return locationProblemFor(
      serviceEnabled: await Geolocator.isLocationServiceEnabled(),
      permission: await Geolocator.checkPermission(),
    );
  } catch (_) {
    return unknownLocationProblem;
  }
}
