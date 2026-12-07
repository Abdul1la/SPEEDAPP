import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' as fm;
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart'
    show
        CameraUpdateNewCameraPosition,
        CameraUpdateNewLatLng,
        CameraUpdateNewLatLngBounds,
        CameraUpdateNewLatLngZoom,
        CameraUpdateScrollBy,
        CameraUpdateZoomBy,
        CameraUpdateZoomIn,
        CameraUpdateZoomOut,
        CameraUpdateZoomTo,
        DefaultMarker;
import 'package:latlong2/latlong.dart' as ll;

import '../models/app_settings.dart';
import 'google_tiles.dart';
import 'map_engine.dart';
import 'map_styles.dart';

/// The map the app draws itself, for devices where Google's map component
/// can't run (see [MapEngine]): car screens without Google Play services,
/// such as BYD's. Its pictures ([tiles]) are Google's own ([GoogleTiles],
/// in the same light and dark looks as Google's map on phones), or
/// OpenStreetMap's while Google refuses them (tile.openstreetmap.org: no
/// key needed; its dark look is the same pictures with the colours turned
/// around).
///
/// OpenStreetMap's tile rules (operations.osmfoundation.org/policies/tiles)
/// ask for: the credit line on the map ([attribution]), a user agent naming
/// this app ([userAgent]), keeping pictures in the cache (flutter_map does)
/// and no bulk downloads. Fine for this app; a big public release should
/// move to a paid tile service.
///
/// It takes the same markers, route lines, circles and camera moves as
/// `GoogleMap`, so the map screen works the same with either. Not drawn:
/// tilt (the map stays flat) and info windows.
class OsmMap extends StatefulWidget {
  const OsmMap({
    super.key,
    required this.initialCameraPosition,
    required this.look,
    this.tiles = MapTiles.openStreetMap,
    this.markers = const {},
    this.polylines = const {},
    this.circles = const {},
    this.padding = EdgeInsets.zero,
    this.onMapCreated,
    this.onCameraMove,
    this.onCameraIdle,
    this.onTap,
    this.onLongPress,
  });

  final CameraPosition initialCameraPosition;

  /// The map style from Settings (Automatic follows the app's brightness).
  final MapLook look;

  /// Whose map pictures: Google's (OpenStreetMap's while Google refuses
  /// them) or OpenStreetMap's.
  final MapTiles tiles;
  final Set<Marker> markers;
  final Set<Polyline> polylines;
  final Set<Circle> circles;

  /// Parts of the map covered by panels, as for `GoogleMap`: camera moves
  /// center on (and fit into) the rest.
  final EdgeInsets padding;

  final void Function(MapHandle map)? onMapCreated;
  final void Function(CameraPosition camera)? onCameraMove;
  final VoidCallback? onCameraIdle;
  final void Function(LatLng at)? onTap;
  final void Function(LatLng at)? onLongPress;

  /// Where the map pictures come from (tests use blank ones).
  @visibleForTesting
  static fm.TileProvider? tileProvider;

  /// Shown on the map, as the map pictures' licence asks.
  static const attribution = '© OpenStreetMap contributors';

  /// Shown with Google's pictures, before Google's copyright line.
  static const googleAttribution = 'Google Maps';

  /// Names this app to OpenStreetMap's tile servers, which block requests
  /// that don't say which app they come from.
  static const userAgent = 'abdullah_byd.speed_alert';

  @override
  State<OsmMap> createState() => OsmMapState();
}

/// Where the map looks: the point in the middle of the uncovered part (as
/// Google's camera target), zoom, and bearing (degrees clockwise from north
/// to the top of the screen).
typedef _View = ({LatLng target, double zoom, double bearing});

class OsmMapState extends State<OsmMap>
    with SingleTickerProviderStateMixin
    implements MapHandle {
  static const _minZoom = 3.0;
  static const _maxZoom = 19.0;

  final fm.MapController _map = fm.MapController();
  final GlobalKey _mapKey = GlobalKey();
  final fm.LayerHitNotifier<PolylineId> _lineHits = ValueNotifier(null);
  late final AnimationController _move;
  _View? _from;
  _View? _to;
  bool _ready = false;
  Timer? _idle;

  /// Pins being dragged, where they are now (until the app has moved them).
  final Map<MarkerId, LatLng> _dragged = {};
  Offset _grab = Offset.zero;

  /// Pin pictures, made once per icon.
  final Map<Object, _Icon> _icons = {};

  /// Google's session whose pictures are on screen, and its copyright line
  /// for what is on screen (asked again when the zoom changes, or after a
  /// minute).
  GoogleTileSession? _google;
  String? _copyright;
  ({String token, int zoom, DateTime at})? _copyrightAsked;

  /// Loads the map pictures of the tile layer named [_providerName].
  fm.TileProvider? _provider;
  String? _providerName;

  /// Map pictures kept on the device, shared by every map.
  static fm.MapCachingProvider? _cache;

  @visibleForTesting
  fm.MapCamera get camera => _map.camera;

  @override
  void initState() {
    super.initState();
    _move = AnimationController(vsync: this)..addListener(_step);
    GoogleTiles.status.addListener(_googleChanged);
  }

  @override
  void dispose() {
    GoogleTiles.status.removeListener(_googleChanged);
    _idle?.cancel();
    _move.dispose();
    _lineHits.dispose();
    _map.dispose();
    super.dispose();
  }

  // ---- Camera --------------------------------------------------------------

  /// How far the middle of the uncovered part is from the middle of the map.
  Offset get _shift {
    final p = widget.padding;
    return Offset((p.left - p.right) / 2, (p.top - p.bottom) / 2);
  }

  _View get _now {
    final cam = _map.camera;
    return (
      target: _g(cam.screenOffsetToLatLng(_middle(cam) + _shift)),
      zoom: cam.zoom,
      bearing: _bearing(cam),
    );
  }

  static Offset _middle(fm.MapCamera cam) =>
      cam.nonRotatedSize.center(Offset.zero);

  static double _bearing(fm.MapCamera cam) => (-cam.rotation) % 360;

  /// Puts [v.target] in the middle of the uncovered part.
  void _show(_View v) {
    final rotation = -v.bearing;
    final cam = _map.camera
        .withRotation(rotation)
        .withPosition(center: _ll(v.target), zoom: v.zoom);
    final center = cam.screenOffsetToLatLng(_middle(cam) - _shift);
    _map.moveAndRotate(center, v.zoom, rotation);
  }

  /// Starts the move and returns at once, as Google's map does (it doesn't
  /// wait for the move to end).
  @override
  Future<void> animateCamera(CameraUpdate update, {Duration? duration}) async {
    if (!_ready || !mounted) return;
    final to = _resolve(update);
    _from = _now;
    _to = (
      target: to.target,
      zoom: to.zoom.clamp(_minZoom, _maxZoom),
      bearing: to.bearing,
    );
    _move.duration = duration ?? const Duration(milliseconds: 600);
    _move.forward(from: 0);
  }

  void _step() {
    final from = _from;
    final to = _to;
    if (from == null || to == null || !mounted) return;
    final t = Curves.easeOut.transform(_move.value);
    // The short way round.
    var turn = (to.bearing - from.bearing) % 360;
    if (turn > 180) turn -= 360;
    _show((
      target: LatLng(
        _lerp(from.target.latitude, to.target.latitude, t),
        _lerp(from.target.longitude, to.target.longitude, t),
      ),
      zoom: _lerp(from.zoom, to.zoom, t),
      bearing: from.bearing + turn * t,
    ));
  }

  static double _lerp(double a, double b, double t) => a + (b - a) * t;

  /// Where Google's camera move would leave the map.
  _View _resolve(CameraUpdate update) {
    final now = _now;
    return switch (update) {
      CameraUpdateNewCameraPosition(:final cameraPosition) => (
        target: cameraPosition.target,
        zoom: cameraPosition.zoom,
        bearing: cameraPosition.bearing,
      ),
      CameraUpdateNewLatLng(:final latLng) => (
        target: latLng,
        zoom: now.zoom,
        bearing: now.bearing,
      ),
      CameraUpdateNewLatLngZoom(:final latLng, :final zoom) => (
        target: latLng,
        zoom: zoom,
        bearing: now.bearing,
      ),
      CameraUpdateNewLatLngBounds(:final bounds, :final padding) => _fit(
        bounds,
        padding,
      ),
      CameraUpdateZoomTo(:final zoom) => (
        target: now.target,
        zoom: zoom,
        bearing: now.bearing,
      ),
      CameraUpdateZoomBy(:final amount) => (
        target: now.target,
        zoom: now.zoom + amount,
        bearing: now.bearing,
      ),
      CameraUpdateZoomIn() => (
        target: now.target,
        zoom: now.zoom + 1,
        bearing: now.bearing,
      ),
      CameraUpdateZoomOut() => (
        target: now.target,
        zoom: now.zoom - 1,
        bearing: now.bearing,
      ),
      CameraUpdateScrollBy(:final dx, :final dy) => (
        target: _g(
          _map.camera.screenOffsetToLatLng(
            _middle(_map.camera) + _shift + Offset(dx, dy),
          ),
        ),
        zoom: now.zoom,
        bearing: now.bearing,
      ),
      _ => now,
    };
  }

  /// [bounds] as large as fits in the uncovered part, [padding] in from its
  /// edges, north up (as Google does).
  _View _fit(LatLngBounds bounds, double padding) {
    final fit = fm.CameraFit.bounds(
      bounds: fm.LatLngBounds(_ll(bounds.southwest), _ll(bounds.northeast)),
      padding: widget.padding + EdgeInsets.all(padding),
      maxZoom: _maxZoom,
    ).fit(_map.camera.withRotation(0));
    return (
      target: _g(fit.screenOffsetToLatLng(_middle(fit) + _shift)),
      zoom: fit.zoom,
      bearing: 0,
    );
  }

  @override
  Future<LatLngBounds> getVisibleRegion() async {
    if (!_ready || !mounted) {
      final t = widget.initialCameraPosition.target;
      return LatLngBounds(southwest: t, northeast: t);
    }
    final b = _map.camera.visibleBounds;
    return LatLngBounds(
      southwest: LatLng(b.south, b.west),
      northeast: LatLng(b.north, b.east),
    );
  }

  void _onReady() {
    _ready = true;
    widget.onMapCreated?.call(this);
    _askCopyright();
  }

  // ---- Map pictures --------------------------------------------------------

  void _googleChanged() {
    if (mounted) setState(() {});
  }

  /// Google's session for this look, or null: then OpenStreetMap's
  /// pictures, or none for the moment Google is first asked. Opens one
  /// when needed (Google is asked again only after a pause).
  GoogleTileSession? _googleSession(bool dark) {
    if (widget.tiles != MapTiles.google || !GoogleTiles.hasKey) return null;
    final highDpi = MediaQuery.devicePixelRatioOf(context) >= 1.5;
    final look = widget.look == MapLook.standard
        ? 'google'
        : dark
        ? 'dark'
        : 'light';
    final name = highDpi ? '$look@2x' : look;
    final session = GoogleTiles.sessionFor(name);
    if (session != null) return session;
    final styles = mapStyleFor(
      widget.look,
      dark ? Brightness.dark : Brightness.light,
    );
    GoogleTiles.open(name, styles: styles, highDpi: highDpi).then((opened) {
      if (opened != null && mounted) setState(() {});
    });
    return null;
  }

  /// Asks Google for the copyright line of what is on screen, when its
  /// pictures are shown and the zoom or session changed, or after a minute.
  Future<void> _askCopyright() async {
    final session = _google;
    if (session == null || !_ready || !mounted) return;
    final camera = _map.camera;
    final zoom = camera.zoom.round();
    final last = _copyrightAsked;
    if (last != null &&
        last.token == session.token &&
        last.zoom == zoom &&
        DateTime.now().difference(last.at) < const Duration(minutes: 1)) {
      return;
    }
    _copyrightAsked = (token: session.token, zoom: zoom, at: DateTime.now());
    final b = camera.visibleBounds;
    final text = await GoogleTiles.copyright(
      session,
      zoom: zoom,
      north: b.north,
      south: b.south,
      east: b.east,
      west: b.west,
    );
    if (mounted && text != null && text != _copyright) {
      setState(() => _copyright = text);
    }
  }

  /// The loader for the tile layer [name]. A new layer gets a new loader:
  /// flutter_map closes a layer's loader when the layer goes.
  fm.TileProvider _providerFor(String name, Map<String, String> headers) {
    final test = OsmMap.tileProvider;
    if (test != null) return test;
    if (_provider == null || _providerName != name) {
      _provider = fm.NetworkTileProvider(
        headers: {...headers},
        cachingProvider: _cache ??=
            fm.BuiltInMapCachingProvider.getOrCreateInstance(
              tileKeyGenerator: GoogleTiles.cacheKey,
            ),
      );
      _providerName = name;
    }
    return _provider!;
  }

  Widget? _tileLayer(bool dark) {
    final google = _googleSession(dark);
    if (google != _google) {
      _google = google;
      if (google != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _askCopyright());
      }
    }
    if (google != null) {
      final name = 'google ${google.style} ${google.token}';
      return fm.TileLayer(
        key: ValueKey(name),
        urlTemplate: GoogleTiles.tileUrl(google),
        maxNativeZoom: 21,
        userAgentPackageName: OsmMap.userAgent,
        tileProvider: _providerFor(name, GoogleTiles.headers),
        errorTileCallback: (tile, error, stackTrace) {
          if (error is NetworkImageLoadException) {
            GoogleTiles.pictureFailed(error.statusCode);
          }
        },
      );
    }
    final waitForGoogle =
        widget.tiles == MapTiles.google &&
        GoogleTiles.hasKey &&
        GoogleTiles.status.value != GoogleTilesStatus.refused;
    if (waitForGoogle) return null;
    const name = 'osm';
    final osm = fm.TileLayer(
      key: const ValueKey(name),
      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      // OpenStreetMap draws up to 19; closer than that the pictures are
      // enlarged. No retina pictures: those would ask for four times as many.
      maxNativeZoom: 19,
      userAgentPackageName: OsmMap.userAgent,
      tileProvider: _providerFor(name, const {}),
    );
    return dark ? fm.darkModeTilesContainerBuilder(context, osm) : osm;
  }

  void _onMoved(fm.MapCamera cam, bool byHand) {
    // A finger on the map wins over a camera move under way.
    if (byHand && _move.isAnimating) _move.stop();
    widget.onCameraMove?.call(
      CameraPosition(
        target: _g(cam.screenOffsetToLatLng(_middle(cam) + _shift)),
        zoom: cam.zoom,
        bearing: _bearing(cam),
      ),
    );
    _idle?.cancel();
    _idle = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      widget.onCameraIdle?.call();
      _askCopyright();
    });
  }

  // ---- Pins ----------------------------------------------------------------

  _Icon _icon(BitmapDescriptor d) =>
      _icons[d is DefaultMarker ? 'hue ${d.hue}' : d] ??= _Icon.of(d);

  fm.Marker _marker(Marker m) {
    final icon = _icon(m.icon);
    Widget child = icon.picture;
    if (m.rotation != 0) {
      child = Transform.rotate(angle: m.rotation * math.pi / 180, child: child);
    }
    if (m.alpha < 1) child = Opacity(opacity: m.alpha, child: child);
    if (m.onTap != null || m.draggable) {
      child = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: m.onTap,
        // Hold and drag, as on Google's map.
        onLongPressStart: m.draggable
            ? (d) => _dragStart(m, d.globalPosition)
            : null,
        onLongPressMoveUpdate: m.draggable
            ? (d) => _dragMove(m, d.globalPosition)
            : null,
        onLongPressEnd: m.draggable ? (_) => _dragEnd(m) : null,
        child: child,
      );
    }
    return fm.Marker(
      key: ValueKey(m.markerId),
      point: _ll(_dragged[m.markerId] ?? m.position),
      width: icon.size.width,
      height: icon.size.height,
      // Google's anchor is the point's place in the picture (0..1).
      alignment: Alignment(1 - 2 * m.anchor.dx, 1 - 2 * m.anchor.dy),
      // Flat pins (the car) turn with the map; the others stay upright.
      rotate: !m.flat,
      child: child,
    );
  }

  Offset? _local(Offset global) {
    final box = _mapKey.currentContext?.findRenderObject() as RenderBox?;
    return box?.globalToLocal(global);
  }

  void _dragStart(Marker m, Offset global) {
    final local = _local(global);
    if (local == null) return;
    _grab = _map.camera.latLngToScreenOffset(_ll(m.position)) - local;
    m.onDragStart?.call(m.position);
  }

  void _dragMove(Marker m, Offset global) {
    final local = _local(global);
    if (local == null) return;
    setState(() {
      _dragged[m.markerId] = _g(
        _map.camera.screenOffsetToLatLng(local + _grab),
      );
    });
  }

  void _dragEnd(Marker m) {
    final to = _dragged[m.markerId];
    if (to == null) return;
    m.onDragEnd?.call(to);
    // Then show it where the app keeps it (moved, unless saving failed).
    Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _dragged.remove(m.markerId));
    });
  }

  // ---- Route lines -----------------------------------------------------------

  void _tapLine() {
    final hit = _lineHits.value;
    if (hit == null) return;
    for (final id in hit.hitValues) {
      for (final line in widget.polylines) {
        if (line.polylineId == id && line.onTap != null) {
          line.onTap!();
          return;
        }
      }
    }
  }

  // ---- Build ---------------------------------------------------------------

  static bool _dark(MapLook look, Brightness brightness) => switch (look) {
    MapLook.auto => brightness == Brightness.dark,
    MapLook.dark => true,
    MapLook.light || MapLook.standard => false,
  };

  @override
  Widget build(BuildContext context) {
    final dark = _dark(widget.look, Theme.of(context).brightness);
    final tiles = _tileLayer(dark);
    final google = _google;
    final credit = google == null
        ? OsmMap.attribution
        : [OsmMap.googleAttribution, ?_copyright].join(' · ');
    final lines = [
      for (final l in widget.polylines)
        if (l.visible) l,
    ]..sort((a, b) => a.zIndex.compareTo(b.zIndex));
    final markers = [
      for (final m in widget.markers)
        if (m.visible) m,
    ]..sort((a, b) => a.zIndexInt.compareTo(b.zIndexInt));
    final start = widget.initialCameraPosition;
    final onTap = widget.onTap;
    final onLongPress = widget.onLongPress;
    return Stack(
      children: [
        fm.FlutterMap(
          key: _mapKey,
          mapController: _map,
          options: fm.MapOptions(
            initialCenter: _ll(start.target),
            initialZoom: start.zoom,
            initialRotation: -start.bearing,
            minZoom: _minZoom,
            maxZoom: _maxZoom,
            backgroundColor: dark
                ? const Color(0xFF1B1D21)
                : const Color(0xFFF2F3F5),
            onMapReady: _onReady,
            onPositionChanged: _onMoved,
            onTap: onTap == null ? null : (_, at) => onTap(_g(at)),
            onLongPress: onLongPress == null
                ? null
                : (_, at) => onLongPress(_g(at)),
          ),
          children: [
            ?tiles,
            if (widget.circles.isNotEmpty)
              fm.CircleLayer(
                circles: [
                  for (final c in widget.circles)
                    if (c.visible)
                      fm.CircleMarker(
                        point: _ll(c.center),
                        radius: c.radius,
                        useRadiusInMeter: true,
                        color: c.fillColor,
                        borderColor: c.strokeColor,
                        borderStrokeWidth: c.strokeWidth.toDouble(),
                      ),
                ],
              ),
            if (lines.isNotEmpty)
              GestureDetector(
                onTap: _tapLine,
                child: fm.PolylineLayer<PolylineId>(
                  hitNotifier: _lineHits,
                  polylines: [
                    for (final l in lines)
                      fm.Polyline<PolylineId>(
                        points: [for (final p in l.points) _ll(p)],
                        color: l.color,
                        strokeWidth: l.width.toDouble(),
                        strokeCap: StrokeCap.round,
                        strokeJoin: StrokeJoin.round,
                        hitValue: l.polylineId,
                      ),
                  ],
                ),
              ),
            fm.MarkerLayer(markers: [for (final m in markers) _marker(m)]),
          ],
        ),
        // The map pictures' licence asks for this credit on the map
        // (Google's: "Google Maps" and its copyright line, in full).
        Positioned.fill(
          child: IgnorePointer(
            child: Padding(
              padding: widget.padding,
              child: Align(
                alignment: AlignmentDirectional.bottomEnd,
                child: Container(
                  margin: const EdgeInsets.all(4),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: (dark ? Colors.black : Colors.white).withValues(
                      alpha: 0.6,
                    ),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    credit,
                    style: TextStyle(
                      fontSize: 10,
                      color: dark ? Colors.white70 : Colors.black87,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

ll.LatLng _ll(LatLng p) => ll.LatLng(p.latitude, p.longitude);
LatLng _g(ll.LatLng p) => LatLng(p.latitude, p.longitude);

/// A pin's picture and its size on screen.
class _Icon {
  const _Icon(this.picture, this.size);

  final Widget picture;
  final Size size;

  factory _Icon.of(BitmapDescriptor d) {
    if (d is BytesMapBitmap) {
      final px = _pngSize(d.byteData);
      final w = d.width;
      final h = d.height;
      final size = w != null && h != null
          ? Size(w, h)
          : px == null
          ? const Size(40, 40)
          : Size(px.width / d.imagePixelRatio, px.height / d.imagePixelRatio);
      return _Icon(
        Image.memory(
          d.byteData,
          width: size.width,
          height: size.height,
          fit: BoxFit.fill,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
        ),
        size,
      );
    }
    // Google's plain pin, in its colour (red unless a hue is given).
    final hue = d is DefaultMarker ? (d.hue?.toDouble() ?? 0) : 0.0;
    const size = Size(40, 40);
    return _Icon(
      Icon(
        Icons.location_on_rounded,
        size: size.width,
        color: HSVColor.fromAHSV(1, hue % 360, 0.85, 0.9).toColor(),
      ),
      size,
    );
  }

  /// Width and height from a PNG's header.
  static Size? _pngSize(Uint8List b) {
    if (b.length < 24 || b[0] != 0x89 || b[1] != 0x50) return null;
    int at(int i) =>
        (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];
    return Size(at(16).toDouble(), at(20).toDouble());
  }
}
