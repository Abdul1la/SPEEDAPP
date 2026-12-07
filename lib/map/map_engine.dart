import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/app_settings.dart';
import 'google_tiles.dart';

/// Map pictures for the map the app draws itself (`OsmMap`).
enum MapTiles {
  /// Google's (see [GoogleTiles]); OpenStreetMap's while Google says no.
  google,

  /// OpenStreetMap's.
  openStreetMap,
}

/// Which map this device can show. Google's map component on Android needs
/// Google Play services; car screens such as BYD's (DiLink) often have
/// none, and it then stays empty while everything over it still works. The
/// app then draws the map itself (`OsmMap`), from Google's map pictures
/// ([GoogleTiles]) or, while Google refuses them, OpenStreetMap's.
abstract final class MapEngine {
  static const _channel = MethodChannel('speed_alert/maps');
  static bool _googleWorks = true;

  /// Whether Google's map can be drawn here (checked by [check]).
  static bool get googleWorks => _googleWorks;

  @visibleForTesting
  static set googleWorks(bool value) => _googleWorks = value;

  /// Asks Android once, at start: whether Play services work, and the
  /// Google key for [GoogleTiles]. Other systems always have Google's map.
  static Future<void> check() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      _googleWorks =
          await _channel.invokeMethod<bool>('hasGooglePlayServices') ?? true;
      final key = await _channel.invokeMapMethod<String, String>('googleKey');
      if (key != null && (key['key'] ?? '').isNotEmpty) {
        GoogleTiles.configure(
          key: key['key']!,
          package: key['package'],
          cert: key['cert'],
        );
      }
    } on PlatformException {
      // Can't tell: keep Google (the user can switch in Settings).
    } on MissingPluginException {
      // The same.
    }
  }

  /// Whether the app draws the map itself (`OsmMap`) instead of Google's
  /// map component, for [source] chosen in Settings:
  /// - Automatic: only where Google's component can't run;
  /// - Google: always where Google's pictures can be asked for (Android
  ///   with a key), for screens where Google's component stays empty even
  ///   with Play services; elsewhere Google's component;
  /// - OpenStreetMap: always.
  static bool drawsMapItself(MapSource source) => switch (source) {
    MapSource.auto => !_googleWorks,
    MapSource.google => GoogleTiles.hasKey || !_googleWorks,
    MapSource.openStreetMap => true,
  };

  /// The pictures for the map the app draws itself.
  static MapTiles tilesFor(MapSource source) =>
      source == MapSource.openStreetMap
      ? MapTiles.openStreetMap
      : MapTiles.google;
}

/// What the map screen asks of the map on screen, whichever draws it.
abstract interface class MapHandle {
  Future<void> animateCamera(CameraUpdate update, {Duration? duration});
  Future<LatLngBounds> getVisibleRegion();
}

/// Google's map, as a [MapHandle].
class GoogleMapHandle implements MapHandle {
  GoogleMapHandle(this._map);
  final GoogleMapController _map;

  @override
  Future<void> animateCamera(CameraUpdate update, {Duration? duration}) =>
      _map.animateCamera(update, duration: duration);

  @override
  Future<LatLngBounds> getVisibleRegion() => _map.getVisibleRegion();
}
