import 'package:flutter_test/flutter_test.dart';
import 'package:new_project/models/app_settings.dart';
import 'package:new_project/models/speed_point.dart';
import 'package:new_project/services/alert_engine.dart';
import 'package:new_project/utils/geo.dart';

const settings = AppSettings(
  cameraDistances: [500, 300, 200, 100],
  bumpDistances: [300, 100],
  overSpeedTolerance: 5,
);

const camera = SpeedPoint(
  id: 'cam',
  type: PointType.camera,
  lat: 33.3,
  lng: 44.4,
  speedLimit: 80,
);

/// Drives in a straight line along [bearing], starting [startBefore] meters
/// before [target] and ending [endAfter] meters past it, one sample per
/// second. Returns every event, in order.
List<AlertEvent> drive(
  AlertEngine engine,
  List<SpeedPoint> points, {
  SpeedPoint target = camera,
  double bearing = 0,
  double kmh = 60,
  double startBefore = 800,
  double endAfter = 300,
  DateTime? start,
  bool gpsHeading = true,
}) {
  final (sLat, sLng) = destinationPoint(
    target.lat,
    target.lng,
    bearing + 180,
    startBefore,
  );
  final step = kmh / 3.6;
  var t = start ?? DateTime(2026, 1, 1);
  final events = <AlertEvent>[];
  for (double m = 0; m <= startBefore + endAfter; m += step) {
    final (lat, lng) = destinationPoint(sLat, sLng, bearing, m);
    final r = engine.update(
      DriveSample(
        lat: lat,
        lng: lng,
        speedMps: step,
        heading: gpsHeading ? bearing : null,
        time: t,
      ),
      points,
      settings,
    );
    events.addAll(r.events);
    t = t.add(const Duration(seconds: 1));
  }
  return events;
}

List<int> approachDistances(List<AlertEvent> events) => events
    .where((e) => e.kind == AlertEventKind.approach)
    .map((e) => e.distance)
    .toList();

void main() {
  test('announces every warning distance once, far to near', () {
    final events = drive(AlertEngine(), [camera]);
    expect(approachDistances(events), [500, 300, 200, 100]);
    expect(events.where((e) => e.kind == AlertEventKind.overSpeed), isEmpty);
  });

  test('bump uses its own distances', () {
    const bump = SpeedPoint(
      id: 'b',
      type: PointType.bump,
      lat: 33.3,
      lng: 44.4,
    );
    final events = drive(AlertEngine(), [bump], target: bump);
    expect(approachDistances(events), [300, 100]);
  });

  test('no warning for a camera behind us', () {
    // Start right at the camera and drive away from it.
    final events = drive(
      AlertEngine(),
      [camera],
      startBefore: 0,
      endAfter: 700,
    );
    // Only the very first sample (on top of it) may count; nothing after.
    expect(approachDistances(events).length, lessThanOrEqualTo(1));
  });

  test('no warning when the camera is for the other direction', () {
    final southbound = camera.copyWith(direction: () => 180);
    final events = drive(AlertEngine(), [southbound], target: southbound);
    expect(events, isEmpty);
  });

  test('warns when the camera direction matches ours', () {
    final northbound = camera.copyWith(direction: () => 5);
    final events = drive(AlertEngine(), [northbound], target: northbound);
    expect(approachDistances(events), [500, 300, 200, 100]);
  });

  test('starting inside the zone announces only the nearest distance', () {
    final events = drive(AlertEngine(), [camera], startBefore: 250);
    expect(approachDistances(events), [300, 200, 100]);
  });

  test('over speed warning repeats at most every 10 seconds', () {
    final events = drive(AlertEngine(), [camera], kmh: 100);
    final over = events.where((e) => e.kind == AlertEventKind.overSpeed);
    // ~500 m at 27.8 m/s = 18 s in the zone -> 2 warnings.
    expect(over.length, inInclusiveRange(1, 2));
  });

  test('warns again on the next approach after leaving', () {
    final engine = AlertEngine();
    final first = drive(engine, [camera], endAfter: 900);
    final second = drive(engine, [camera], start: DateTime(2026, 1, 2));
    expect(approachDistances(first), [500, 300, 200, 100]);
    expect(approachDistances(second), [500, 300, 200, 100]);
  });

  test('GPS jitter around a distance does not repeat the warning', () {
    final engine = AlertEngine();
    var t = DateTime(2026, 1, 1);
    final events = <AlertEvent>[];
    // Hover around 300 m south of the camera, heading north.
    for (final m in <double>[310, 298, 305, 296, 303, 299, 301, 295]) {
      final (lat, lng) = destinationPoint(camera.lat, camera.lng, 180, m);
      events.addAll(
        engine.update(
          DriveSample(lat: lat, lng: lng, speedMps: 5, heading: 0, time: t),
          [camera],
          settings,
        ).events,
      );
      t = t.add(const Duration(seconds: 1));
    }
    // 310 m is inside the 500 m zone, then 300 m is crossed once only.
    expect(approachDistances(events), [500, 300]);
  });

  test('works without GPS heading (course from movement)', () {
    final engine = AlertEngine();
    final (sLat, sLng) = destinationPoint(camera.lat, camera.lng, 180, 800);
    var t = DateTime(2026, 1, 1);
    final events = <AlertEvent>[];
    for (double m = 0; m <= 1100; m += 16) {
      final (lat, lng) = destinationPoint(sLat, sLng, 0, m);
      // Speed (from how far we moved) but no heading.
      events.addAll(
        engine.update(DriveSample(lat: lat, lng: lng, speedMps: 16, time: t), [
          camera,
        ], settings).events,
      );
      t = t.add(const Duration(seconds: 1));
    }
    expect(approachDistances(events), [500, 300, 200, 100]);
  });

  test('banner shows the nearest point ahead', () {
    const far = SpeedPoint(id: 'far', type: PointType.camera, lat: 0, lng: 0);
    final (nLat, nLng) = destinationPoint(0, 0, 180, 200);
    final near = SpeedPoint(
      id: 'near',
      type: PointType.bump,
      lat: nLat,
      lng: nLng,
    );
    final (lat, lng) = destinationPoint(0, 0, 180, 450);
    final r = AlertEngine().update(
      DriveSample(
        lat: lat,
        lng: lng,
        speedMps: 10,
        heading: 0,
        time: DateTime(2026),
      ),
      [far, near],
      settings,
    );
    expect(r.active?.point.id, 'near');
    expect(r.active!.distance, closeTo(250, 2));
  });

  test('next ahead finds the point up the road, not behind', () {
    final engine = AlertEngine();
    final (aLat, aLng) = destinationPoint(0, 0, 0, 2000); // 2 km north
    final (bLat, bLng) = destinationPoint(0, 0, 180, 1000); // 1 km south
    final ahead = SpeedPoint(
      id: 'ahead',
      type: PointType.camera,
      lat: aLat,
      lng: aLng,
    );
    final behind = SpeedPoint(
      id: 'behind',
      type: PointType.camera,
      lat: bLat,
      lng: bLng,
    );
    final s = DriveSample(
      lat: 0,
      lng: 0,
      speedMps: 15,
      heading: 0,
      time: DateTime(2026),
    );
    engine.update(s, [ahead, behind], settings);
    final next = engine.nextAhead(s, [ahead, behind]);
    expect(next?.point.id, 'ahead');
    expect(next!.distance, closeTo(2000, 5));
  });

  group('geo', () {
    test('distance is about right', () {
      // 1 degree of latitude ~ 111.2 km
      expect(distanceMeters(0, 0, 1, 0), closeTo(111195, 50));
    });
    test('bearing east', () {
      expect(bearingDegrees(0, 0, 0, 1), closeTo(90, 0.01));
    });
    test('angle difference wraps around north', () {
      expect(angleDifference(350, 10), 20);
    });
    test('destinationPoint round trip', () {
      final (lat, lng) = destinationPoint(33.3, 44.4, 45, 1000);
      expect(distanceMeters(33.3, 44.4, lat, lng), closeTo(1000, 0.5));
      expect(bearingDegrees(33.3, 44.4, lat, lng), closeTo(45, 0.1));
    });
  });

  test('a U-turn back to a two-way point warns again', () {
    const bump = SpeedPoint(
      id: 'b',
      type: PointType.bump,
      lat: 33.3,
      lng: 44.4,
    );
    final engine = AlertEngine();
    final there = drive(
      engine,
      [bump],
      target: bump,
      startBefore: 400,
      endAfter: 250,
    );
    expect(approachDistances(there), [300, 100]);
    final back = drive(
      engine,
      [bump],
      target: bump,
      bearing: 180,
      startBefore: 250,
      endAfter: 100,
      start: DateTime(2026, 1, 1, 0, 5),
    );
    // Back inside the 300 m zone: warned again, then at 100 m.
    expect(approachDistances(back), [300, 100]);
  });

  test('a U-turn back to a one-way point stays quiet (wrong direction)', () {
    const camNorth = SpeedPoint(
      id: 'n',
      type: PointType.camera,
      lat: 33.3,
      lng: 44.4,
      direction: 0,
    );
    final engine = AlertEngine();
    drive(
      engine,
      [camNorth],
      target: camNorth,
      startBefore: 600,
      endAfter: 300,
    );
    final back = drive(
      engine,
      [camNorth],
      target: camNorth,
      bearing: 180,
      startBefore: 300,
      endAfter: 100,
      start: DateTime(2026, 1, 1, 0, 5),
    );
    expect(approachDistances(back), isEmpty);
  });

  group('no sound below 10 km/h', () {
    /// One reading [m] meters south of the camera, heading north.
    AlertResult at(AlertEngine engine, double m, double kmh, DateTime t) {
      final (lat, lng) = destinationPoint(camera.lat, camera.lng, 180, m);
      return engine.update(
        DriveSample(
          lat: lat,
          lng: lng,
          speedMps: kmh / 3.6,
          heading: kmh > 0 ? 0 : null,
          time: t,
          stationary: kmh == 0,
        ),
        [camera],
        settings,
      );
    }

    test('standing still near a camera says nothing, the banner stays', () {
      final engine = AlertEngine();
      var t = DateTime(2026, 1, 1);
      final events = <AlertEvent>[];
      AlertResult? last;
      for (var i = 0; i < 30; i++) {
        last = at(engine, 60, 0, t);
        events.addAll(last.events);
        t = t.add(const Duration(seconds: 1));
      }
      expect(events, isEmpty);
      expect(last!.active?.point.id, 'cam');
    });

    test('crawling at 8 km/h says nothing; driving off warns', () {
      final engine = AlertEngine();
      var t = DateTime(2026, 1, 1);
      final slow = <AlertEvent>[];
      var m = 600.0;
      for (; m > 150; m -= 8 / 3.6) {
        slow.addAll(at(engine, m, 8, t).events);
        t = t.add(const Duration(seconds: 1));
      }
      expect(slow, isEmpty);
      // Traffic clears at 150 m: the 200 m warning (where we are now),
      // then 100 m. Nothing missed, nothing repeated.
      final fast = <AlertEvent>[];
      for (; m > 50; m -= 40 / 3.6) {
        fast.addAll(at(engine, m, 40, t).events);
        t = t.add(const Duration(seconds: 1));
      }
      expect(approachDistances(fast), [200, 100]);
    });

    test('exactly 10 km/h warns', () {
      final engine = AlertEngine();
      final r = at(engine, 250, 10, DateTime(2026, 1, 1));
      expect(approachDistances(r.events), [300]);
    });
  });

  group('two points at one place warn once', () {
    // A divided road going north: a camera for each side, 15 m apart.
    const north = SpeedPoint(
      id: 'n',
      type: PointType.camera,
      lat: 33.3,
      lng: 44.4,
      speedLimit: 60,
      direction: 0,
    );
    final (eLat, eLng) = destinationPoint(33.3, 44.4, 90, 15);
    final south = SpeedPoint(
      id: 's',
      type: PointType.camera,
      lat: eLat,
      lng: eLng,
      speedLimit: 60,
      direction: 180,
    );

    test('a camera for each side: only ours warns', () {
      final events = drive(AlertEngine(), [north, south], target: north);
      expect(approachDistances(events), [500, 300, 200, 100]);
      expect(events.map((e) => e.point.id).toSet(), {'n'});
    });

    test('a camera for each side, before our direction is known: once', () {
      // First fix 450 m before them, no GPS heading yet.
      final events = drive(
        AlertEngine(),
        [north, south],
        target: north,
        startBefore: 450,
        gpsHeading: false,
      );
      expect(approachDistances(events), [500, 300, 200, 100]);
      // Once we are moving, the one for our side.
      expect(events.skip(1).map((e) => e.point.id).toSet(), {'n'});
    });

    // The same two cameras saved without a direction.
    const west = SpeedPoint(
      id: 'w',
      type: PointType.camera,
      lat: 33.3,
      lng: 44.4,
      speedLimit: 60,
    );
    final east = SpeedPoint(
      id: 'e',
      type: PointType.camera,
      lat: eLat,
      lng: eLng,
      speedLimit: 60,
    );

    test('a camera for each side without a direction: once', () {
      final events = drive(AlertEngine(), [west, east], target: west);
      expect(approachDistances(events), [500, 300, 200, 100]);
    });

    test('the same camera added twice: once', () {
      final (lat, lng) = destinationPoint(33.3, 44.4, 0, 5);
      final twice = SpeedPoint(
        id: 'twice',
        type: PointType.camera,
        lat: lat,
        lng: lng,
        speedLimit: 60,
      );
      final events = drive(AlertEngine(), [west, twice], target: west);
      expect(approachDistances(events), [500, 300, 200, 100]);
    });

    test('speed bumps one after the other along the road: each warns', () {
      const first = SpeedPoint(
        id: 'b1',
        type: PointType.bump,
        lat: 33.3,
        lng: 44.4,
      );
      final (lat, lng) = destinationPoint(33.3, 44.4, 0, 60);
      final second = SpeedPoint(
        id: 'b2',
        type: PointType.bump,
        lat: lat,
        lng: lng,
      );
      final events = drive(AlertEngine(), [first, second], target: first);
      expect(
        [for (final e in events) '${e.point.id} ${e.distance}'],
        ['b1 300', 'b2 300', 'b1 100', 'b2 100'],
      );
    });

    test('"slow down" there: at most every 10 s, even if GPS wobbles', () {
      final engine = AlertEngine();
      var t = DateTime(2026, 1, 1);
      final slowDown = <DateTime>[];
      final approach = <int>[];
      // 100 km/h north between the two, the GPS wobbling 3 m left and
      // right, so the nearer camera keeps changing.
      final (mLat, mLng) = destinationPoint(33.3, 44.4, 90, 7.5);
      final (sLat, sLng) = destinationPoint(mLat, mLng, 180, 600);
      const step = 100 / 3.6;
      var i = 0;
      for (double m = 0; m <= 700; m += step, i++) {
        final (aLat, aLng) = destinationPoint(sLat, sLng, 0, m);
        final (lat, lng) = destinationPoint(aLat, aLng, 90, i.isEven ? -3 : 3);
        final r = engine.update(
          DriveSample(lat: lat, lng: lng, speedMps: step, heading: 0, time: t),
          [west, east],
          settings,
        );
        for (final e in r.events) {
          if (e.kind == AlertEventKind.overSpeed) slowDown.add(t);
          if (e.kind == AlertEventKind.approach) approach.add(e.distance);
        }
        t = t.add(const Duration(seconds: 1));
      }
      expect(approach, [500, 300, 200, 100]);
      expect(slowDown, isNotEmpty);
      for (var k = 1; k < slowDown.length; k++) {
        expect(
          slowDown[k].difference(slowDown[k - 1]),
          greaterThanOrEqualTo(AlertEngine.overSpeedRepeat),
        );
      }
    });

    test('a U-turn after one side: the other side warns', () {
      final engine = AlertEngine();
      // North past them, then back south.
      final there = drive(engine, [north, south], target: north, endAfter: 300);
      expect(approachDistances(there), [500, 300, 200, 100]);
      final back = drive(
        engine,
        [north, south],
        target: south,
        bearing: 180,
        startBefore: 300,
        start: DateTime(2026, 1, 1, 1),
      );
      expect(back.map((e) => e.point.id).toSet(), {'s'});
      expect(approachDistances(back), [300, 200, 100]);
    });
  });
}
