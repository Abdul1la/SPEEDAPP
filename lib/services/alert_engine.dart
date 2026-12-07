import 'dart:math' as math;

import '../models/app_settings.dart';
import '../models/speed_point.dart';
import '../utils/geo.dart';

/// One GPS reading (real or simulated).
class DriveSample {
  const DriveSample({
    required this.lat,
    required this.lng,
    required this.speedMps,
    required this.time,
    this.heading,
    this.stationary = false,
  });

  final double lat;
  final double lng;

  /// The phone is standing still (see SpeedFilter): its position is only
  /// GPS wobble, so it must not change the driving direction.
  final bool stationary;

  /// Speed in meters per second (0 if unknown).
  final double speedMps;

  /// Direction of travel reported by the GPS (0..360), if valid.
  final double? heading;
  final DateTime time;

  double get speedKmh => math.max(0, speedMps) * 3.6;
}

enum AlertEventKind { approach, overSpeed }

/// Something that should be spoken right now.
class AlertEvent {
  const AlertEvent(this.kind, this.point, {this.distance = 0});

  final AlertEventKind kind;
  final SpeedPoint point;

  /// For [AlertEventKind.approach]: the warning distance that was reached
  /// (e.g. 300), not the exact distance.
  final int distance;

  @override
  String toString() => '${kind.name}(${point.id}, $distance)';
}

/// The point currently shown in the warning banner.
class ActiveAlert {
  const ActiveAlert({
    required this.point,
    required this.distance,
    required this.overLimit,
  });

  final SpeedPoint point;
  final double distance;
  final bool overLimit;
}

/// A point further up the road (not warning yet).
class Upcoming {
  const Upcoming(this.point, this.distance);
  final SpeedPoint point;
  final double distance;
}

class AlertResult {
  const AlertResult(this.events, this.active);
  final List<AlertEvent> events;
  final ActiveAlert? active;
}

class _PointState {
  /// The point this is about (to find others at the same place).
  SpeedPoint? point;
  final Set<int> announced = {};
  double minDistance = double.infinity;
  bool passed = false;

  /// Farthest we got after passing it (to notice a U-turn back to it).
  double maxAfterPass = 0;
  DateTime? lastOverSpeed;
}

/// Decides when to warn. Pure logic, no Flutter, so it is easy to test.
///
/// For every point near the driver it checks:
///  * is it in front of us (not behind, not off to the side)?
///  * does it apply to our travel direction (if the point has one)?
///  * which warning distance (500/300/200/100 m...) did we just cross?
/// Each distance is announced only once per approach. After the driver
/// passes the point and moves away, it is reset so the next approach
/// warns again. Points at one place (see [_samePlace]) warn once together.
class AlertEngine {
  /// A point counts as "ahead" if it is within this angle of our course.
  static const double aheadAngle = 60;

  /// A point is clearly behind us beyond this angle.
  static const double behindAngle = 100;

  /// How close our course must be to a point's direction to match it.
  static const double directionAngle = 50;

  /// Extra distance past the farthest warning before a point is reset.
  static const double resetMargin = 150;

  /// Distance must grow this much past the closest approach to count as
  /// passed (keeps GPS jitter from triggering it).
  static const double passedMargin = 30;

  /// Inside this range the bearing to the point is too noisy to trust.
  static const double closeRange = 40;

  /// Points of one type this close together are always one place (the same
  /// camera added twice, or one for each side of the road).
  static const double samePlaceM = 25;

  /// Up to this far apart, points side by side across our road are one
  /// place too (the two sides of a divided road).
  static const double acrossRoadM = 80;

  /// Slower than this (km/h: standing still, parked, crawling in traffic)
  /// no warning is spoken. The warning isn't lost: once faster, the one
  /// for where we are now plays.
  static const double minWarnSpeedKmh = 10;

  static const Duration overSpeedRepeat = Duration(seconds: 10);
  static const double _minSpeedForGpsHeading = 1.5; // m/s
  static const double _courseFixDistance = 15; // m

  // ---- Points beside our road -------------------------------------------
  // A camera on a main road next to the side road we drive on is almost
  // straight ahead too, but it isn't on our road. When the last stretch
  // we drove was straight, the road goes on that way: a point too far to
  // the side of that line is on another road and doesn't warn. On a bend
  // (or just after a turn) we can't tell, and every point ahead warns.

  /// How much straight driving shows the line of our road.
  static const double straightTrailM = 150;

  /// The most that straight driving may wobble off a straight line (GPS
  /// noise, changing lanes). More, and we are on a bend.
  static const double straightWobbleM = 5;

  /// Turned more than this away from the straight line (degrees): the
  /// road bends here, so where it goes next is unknown.
  static const double straightTurnDeg = 6;

  /// Farther than this to the side of our road's line: another road. The
  /// server counts a point as on a route up to 35 m from its line; this is
  /// measured from the car's own line, so a little less.
  static const double sideM = 30;

  /// More room to the side for points far ahead (the road may bend a
  /// little, and the line's direction is only so exact): per meter ahead.
  /// (A road 50 m beside ours is told apart up to 500 m ahead.)
  static const double sideSlope = 0.04;

  /// Only points up to this far ahead are judged this way.
  static const double besideRange = 600;

  static const double _trailStepM = 10;

  /// Moving farther than this between two readings is a GPS jump (or a
  /// test drive starting somewhere else): the trail starts again.
  static const double _jumpM = 100;

  final Map<String, _PointState> _states = {};
  double? _course;
  double? _anchorLat;
  double? _anchorLng;
  final List<({double lat, double lng})> _trail = [];
  double? _roadBearing;

  /// Our current direction of travel, if known.
  double? get course => _course;

  /// The direction of the straight road we are on, or null (on a bend,
  /// after a turn, or before [straightTrailM] of driving).
  double? get roadBearing => _roadBearing;

  void reset() {
    _states.clear();
    _course = null;
    _anchorLat = null;
    _anchorLng = null;
    _trail.clear();
    _roadBearing = null;
  }

  /// Checks every point against a new GPS reading.
  ///
  /// [onRoute]: while driving a route (and on its line), says whether a
  /// point is on the route. Points that aren't don't warn: they are on
  /// another road (a main road beside the side road the route takes).
  /// Without it, points beside a straight road are left out (see
  /// [sideM]).
  AlertResult update(
    DriveSample s,
    Iterable<SpeedPoint> points,
    AppSettings settings, {
    bool Function(SpeedPoint p)? onRoute,
  }) {
    _updateCourse(s);
    _updateTrail(s);

    final events = <AlertEvent>[];
    final moving = s.speedKmh >= minWarnSpeedKmh;
    final inRange = <String>{};
    SpeedPoint? bestPoint;
    double bestDistance = double.infinity;

    for (final p in points) {
      final thresholds = settings.distancesFor(p.type);
      if (thresholds.isEmpty) continue;
      final farthest = thresholds.first.toDouble();
      final range = farthest + resetMargin;

      // Cheap rejection before the real distance math.
      if ((p.lat - s.lat).abs() * 111000 > range) continue;
      final d = distanceMeters(s.lat, s.lng, p.lat, p.lng);
      if (d > range) continue;

      inRange.add(p.id);
      var st = _states.putIfAbsent(p.id, _PointState.new)..point = p;
      if (st.passed) {
        // Turned around and coming back to it (a point for both ways, or
        // for this direction): that's a new approach, warn again.
        st.maxAfterPass = math.max(st.maxAfterPass, d);
        final off = _offAngle(s, p, d);
        final comingBack =
            off != null &&
            off <= aheadAngle &&
            d < st.maxAfterPass - 2 * passedMargin &&
            _directionMatches(p);
        if (!comingBack) continue;
        st = _states[p.id] = _PointState()..point = p;
      }

      final engaged = st.announced.isNotEmpty;
      final offAngle = _offAngle(s, p, d);

      if (engaged) {
        final movingAway = d > st.minDistance + passedMargin;
        final behind = offAngle != null && offAngle > behindAngle;
        if (movingAway || behind) {
          st.passed = true;
          continue;
        }
        st.minDistance = math.min(st.minDistance, d);
      } else {
        st.minDistance = d;
      }

      final ahead = offAngle == null || offAngle <= aheadAngle;
      if (!ahead || !_directionMatches(p)) continue;
      if (!_onMyRoad(s, p, d, onRoute)) continue;

      final crossed = thresholds.where((t) => d <= t).toList();
      if (crossed.isEmpty) continue;

      // Too slow: say nothing and don't mark it said, so it still plays
      // when we drive off.
      if (moving) {
        final nearest = crossed.last; // thresholds are sorted far -> near
        // Another point at this place already said it (e.g. the camera for
        // the other side of the road, before our direction is known).
        if (!st.announced.contains(nearest) && !_saidHere(p, nearest)) {
          events.add(AlertEvent(AlertEventKind.approach, p, distance: nearest));
        }
        st.announced.addAll(crossed);
      }

      if (d < bestDistance) {
        bestDistance = d;
        bestPoint = p;
      }
    }

    // Forget points we have left behind, so they warn again next time.
    _states.removeWhere((id, _) => !inRange.contains(id));

    ActiveAlert? active;
    if (bestPoint != null) {
      final limit = bestPoint.speedLimit;
      final over =
          limit != null && s.speedKmh > limit + settings.overSpeedTolerance;
      if (over) {
        final st = _states[bestPoint.id]!;
        final last = _lastOverSpeedHere(bestPoint);
        if (last == null || s.time.difference(last) >= overSpeedRepeat) {
          st.lastOverSpeed = s.time;
          events.add(AlertEvent(AlertEventKind.overSpeed, bestPoint));
        }
      }
      active = ActiveAlert(
        point: bestPoint,
        distance: bestDistance,
        overLimit: over,
      );
    }

    return AlertResult(events, active);
  }

  /// The closest point in front of us on our direction, up to
  /// [maxDistance] meters away (for the "next on your road" display).
  /// Call after [update] so the course is current.
  Upcoming? nextAhead(
    DriveSample s,
    Iterable<SpeedPoint> points, {
    double maxDistance = 10000,
    bool Function(SpeedPoint p)? onRoute,
  }) {
    final c = _course;
    SpeedPoint? best;
    var bestD = maxDistance;
    for (final p in points) {
      if ((p.lat - s.lat).abs() * 111000 > bestD) continue;
      final d = distanceMeters(s.lat, s.lng, p.lat, p.lng);
      if (d > bestD) continue;
      if (c != null && d >= closeRange) {
        final off = angleDifference(
          c,
          bearingDegrees(s.lat, s.lng, p.lat, p.lng),
        );
        if (off > 45) continue;
      }
      if (_states[p.id]?.passed ?? false) continue;
      if (!_directionMatches(p)) continue;
      if (!_onMyRoad(s, p, d, onRoute)) continue;
      best = p;
      bestD = d;
    }
    return best == null ? null : Upcoming(best, bestD);
  }

  /// One place on the road for warnings: the same camera added twice, or
  /// one point for each side of a divided road. It warns once, not once
  /// per point. Points one after the other along our road (a row of speed
  /// bumps) stay separate.
  bool _samePlace(SpeedPoint a, SpeedPoint b) {
    if (a.type != b.type) return false;
    final d = distanceMeters(a.lat, a.lng, b.lat, b.lng);
    if (d <= samePlaceM) return true;
    if (d > acrossRoadM) return false;
    final c = _course;
    if (c == null) return true; // can't tell along from across yet
    final line = angleDifference(c, bearingDegrees(a.lat, a.lng, b.lat, b.lng));
    return line > 45 && line < 135; // across the road, not along it
  }

  /// True if another point at [p]'s place already warned at [distance]
  /// on this approach.
  bool _saidHere(SpeedPoint p, int distance) {
    for (final st in _states.values) {
      final q = st.point;
      if (q == null || q.id == p.id || st.passed) continue;
      if (st.announced.contains(distance) && _samePlace(p, q)) return true;
    }
    return false;
  }

  /// When "slow down" was last said for [p] or a point at its place.
  DateTime? _lastOverSpeedHere(SpeedPoint p) {
    DateTime? last;
    for (final st in _states.values) {
      final q = st.point;
      final t = st.lastOverSpeed;
      if (q == null || t == null) continue;
      if (q.id != p.id && !_samePlace(p, q)) continue;
      if (last == null || t.isAfter(last)) last = t;
    }
    return last;
  }

  /// Angle between our course and the direction to the point, or null when
  /// we can't tell (no course yet, or we are right on top of it).
  double? _offAngle(DriveSample s, SpeedPoint p, double d) {
    final c = _course;
    if (c == null || d < closeRange) return null;
    return angleDifference(c, bearingDegrees(s.lat, s.lng, p.lat, p.lng));
  }

  /// Is [p] ([d] meters away) on the road we drive on? With a route: what
  /// [onRoute] says. Without: yes, unless it is beside our straight road.
  bool _onMyRoad(
    DriveSample s,
    SpeedPoint p,
    double d,
    bool Function(SpeedPoint p)? onRoute,
  ) => onRoute != null ? onRoute(p) : !_besideMyRoad(s, p, d);

  /// True if [p] is ahead of us but too far to the side of our straight
  /// road to be on it (a main road or a street beside ours).
  bool _besideMyRoad(DriveSample s, SpeedPoint p, double d) {
    final road = _roadBearing;
    if (road == null) return false;
    final off =
        angleDifference(road, bearingDegrees(s.lat, s.lng, p.lat, p.lng)) *
        math.pi /
        180;
    final along = d * math.cos(off);
    if (along <= 0 || along > besideRange) return false;
    final across = d * math.sin(off);
    return across > sideM + along * sideSlope;
  }

  /// Remembers our last [straightTrailM] of driving (a spot every 10 m)
  /// and works out whether it was a straight line.
  void _updateTrail(DriveSample s) {
    if (s.stationary) return;
    if (_trail.isNotEmpty) {
      final last = _trail.last;
      final moved = distanceMeters(last.lat, last.lng, s.lat, s.lng);
      if (moved > _jumpM) {
        _trail.clear();
      } else if (moved < _trailStepM) {
        return;
      }
    }
    _trail.add((lat: s.lat, lng: s.lng));
    final now = _trail.last;
    while (_trail.length > 2 &&
        distanceMeters(_trail[1].lat, _trail[1].lng, now.lat, now.lng) >=
            straightTrailM) {
      _trail.removeAt(0);
    }
    _roadBearing = _straightBearing();
  }

  /// The direction of the trail if it is one straight line, else null.
  double? _straightBearing() {
    if (_trail.length < 3) return null;
    final a = _trail.first;
    final b = _trail.last;
    final chord = distanceMeters(a.lat, a.lng, b.lat, b.lng);
    if (chord < straightTrailM * 0.8) return null;
    // Every spot near the line from the first to the last (in meters, on
    // a flat map around the first: fine for a few hundred meters).
    final k = math.cos(a.lat * math.pi / 180);
    const m = 111320.0;
    final ex = (b.lng - a.lng) * m * k;
    final ey = (b.lat - a.lat) * m;
    for (final q in _trail) {
      final vx = (q.lng - a.lng) * m * k;
      final vy = (q.lat - a.lat) * m;
      if ((vx * ey - vy * ex).abs() / chord > straightWobbleM) return null;
    }
    final bearing = bearingDegrees(a.lat, a.lng, b.lat, b.lng);
    // Starting to turn (into a bend, or at a junction).
    final c = _course;
    if (c != null && angleDifference(c, bearing) > straightTurnDeg) {
      return null;
    }
    return bearing;
  }

  bool _directionMatches(SpeedPoint p) {
    final dir = p.direction;
    final c = _course;
    if (dir == null || c == null) return true;
    return angleDifference(c, dir) <= directionAngle;
  }

  void _updateCourse(DriveSample s) {
    // Standing still: keep the direction we were driving in.
    if (s.stationary) return;
    final h = s.heading;
    if (h != null && h >= 0 && s.speedMps >= _minSpeedForGpsHeading) {
      _course = normalizeDegrees(h);
      _anchorLat = s.lat;
      _anchorLng = s.lng;
      return;
    }
    // GPS heading not usable: work it out from how we moved.
    if (_anchorLat == null || _anchorLng == null) {
      _anchorLat = s.lat;
      _anchorLng = s.lng;
      return;
    }
    final moved = distanceMeters(_anchorLat!, _anchorLng!, s.lat, s.lng);
    if (moved >= _courseFixDistance) {
      _course = bearingDegrees(_anchorLat!, _anchorLng!, s.lat, s.lng);
      _anchorLat = s.lat;
      _anchorLng = s.lng;
    }
  }
}
