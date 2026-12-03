import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:new_project/app_controller.dart';
import 'package:new_project/models/app_settings.dart';
import 'package:new_project/models/speed_point.dart';
import 'package:new_project/services/alert_engine.dart';
import 'package:new_project/services/storage.dart';
import 'package:new_project/services/voice_player.dart';
import 'package:new_project/theme/app_theme.dart';
import 'package:new_project/utils/geo.dart';
import 'package:new_project/widgets/point_editor.dart';

/// Keeps everything in memory instead of on the phone.
class _MemoryStorage extends Storage {
  Set<String> hidden = {};
  @override
  Future<void> savePoints(List<SpeedPoint> points) async {}
  @override
  Future<void> saveSettings(AppSettings s) async {}
  @override
  Future<void> saveCommunity(List<SpeedPoint> points) async {}
  @override
  Future<Set<String>> loadHidden() async => hidden;
  @override
  Future<void> saveHidden(Set<String> ids) async => hidden = {...ids};
}

/// Plays nothing (unit tests have no audio).
class _SilentVoice extends VoicePlayer {
  @override
  void announce(AlertEvent e) {}
  @override
  Future<void> stopAll() async {}
}

/// A camera another driver added (downloaded from the server).
const _camera = SpeedPoint(
  id: 'c7',
  type: PointType.camera,
  lat: 36.86,
  lng: 42.95,
  speedLimit: 60,
  remoteId: '7',
  community: true,
);

const _bump = SpeedPoint(
  id: 'c8',
  type: PointType.bump,
  lat: 36.87,
  lng: 42.96,
  remoteId: '8',
  community: true,
);

List<String> _ids(AppController app) => [for (final p in app.mapPoints) p.id];

void main() {
  test('another driver\'s camera is removed from my map, with undo', () async {
    final storage = _MemoryStorage();
    final app = AppController(storage: storage, voice: _SilentVoice());
    await app.setCommunity([_camera, _bump]);
    expect(_ids(app), ['c7', 'c8']);

    await app.hidePoint(_camera);
    expect(_ids(app), ['c8']);
    expect(app.hiddenCount, 1);
    expect(storage.hidden, {'7'}); // saved on the phone

    // The next download from the server doesn't bring it back.
    await app.setCommunity([_camera, _bump]);
    expect(_ids(app), ['c8']);

    await app.unhidePoint(_camera);
    expect(_ids(app), ['c7', 'c8']);
    expect(storage.hidden, isEmpty);

    await app.hidePoint(_camera);
    await app.hidePoint(_bump);
    expect(app.mapPoints, isEmpty);
    await app.showHiddenPoints();
    expect(_ids(app), ['c7', 'c8']);
    expect(app.hiddenCount, 0);
  });

  test('a removed camera no longer warns', () async {
    final app = AppController(storage: _MemoryStorage(), voice: _SilentVoice());
    await app.setCommunity([_camera]);
    var t = DateTime(2026, 1, 1);
    void driveAt(double metersBefore) {
      final (lat, lng) = destinationPoint(
        _camera.lat,
        _camera.lng,
        180,
        metersBefore,
      );
      app.debugGpsFix(
        DriveSample(lat: lat, lng: lng, speedMps: 15, heading: 0, time: t),
      );
      t = t.add(const Duration(seconds: 1));
    }

    // Drive north towards it.
    for (var m = 600.0; m >= 300; m -= 15) {
      driveAt(m);
    }
    expect(app.next?.point.id, 'c7');

    await app.hidePoint(_camera);
    expect(app.next, isNull);
    expect(app.active, isNull);
    for (var m = 285.0; m >= 50; m -= 15) {
      driveAt(m);
    }
    expect(app.next, isNull);
    expect(app.active, isNull);
  });

  test('my own points are deleted, not hidden', () async {
    final storage = _MemoryStorage();
    final app = AppController(storage: storage, voice: _SilentVoice());
    const mine = SpeedPoint(id: 'm1', type: PointType.camera, lat: 1, lng: 2);
    await app.addPoint(mine);
    await app.hidePoint(mine);
    expect(_ids(app), ['m1']);
    expect(storage.hidden, isEmpty);
  });

  testWidgets('the bin button removes another driver\'s camera from my map', (
    tester,
  ) async {
    final storage = _MemoryStorage();
    final app = AppController(storage: storage, voice: _SilentVoice());
    await app.setCommunity([_camera]);
    PointSheetResult? result;

    tester.view.physicalSize = const Size(360, 740) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => result = await showPointEditor(
                context,
                app,
                existing: _camera,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('From other drivers'), findsOneWidget);
    expect(find.byTooltip('Delete'), findsNothing);

    await tester.ensureVisible(find.byTooltip('Remove from my map'));
    await tester.tap(find.byTooltip('Remove from my map'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('From other drivers'), findsNothing); // sheet closed
    expect(result?.action, PointSheetAction.hidden);
    expect(result?.point.id, 'c7');
    expect(app.mapPoints, isEmpty);
    expect(storage.hidden, {'7'});
  });
}
