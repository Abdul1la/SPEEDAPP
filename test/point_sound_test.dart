import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:new_project/app_controller.dart';
import 'package:new_project/models/app_settings.dart';
import 'package:new_project/models/speed_point.dart';
import 'package:new_project/models/warning_tone.dart';
import 'package:new_project/screens/settings_screen.dart';
import 'package:new_project/services/storage.dart';
import 'package:new_project/theme/app_theme.dart';
import 'package:new_project/widgets/point_editor.dart';

/// Keeps everything in memory instead of on the phone.
class _MemoryStorage extends Storage {
  List<SpeedPoint> saved = [];
  List<SpeedPoint> community = [];
  @override
  Future<void> savePoints(List<SpeedPoint> points) async => saved = points;
  @override
  Future<void> saveCommunity(List<SpeedPoint> points) async =>
      community = points;
  @override
  Future<void> saveSettings(AppSettings s) async {}
}

const _mine = SpeedPoint(
  id: 'm1',
  type: PointType.camera,
  lat: 36.86,
  lng: 42.95,
  speedLimit: 60,
);

const _theirs = SpeedPoint(
  id: 'c7',
  type: PointType.camera,
  lat: 36.87,
  lng: 42.96,
  speedLimit: 80,
  remoteId: '7',
  community: true,
);

void _phone(WidgetTester tester, [Size size = const Size(390, 844)]) {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  test('a point\'s own built-in sound is saved on the phone only', () {
    final p = _mine.copyWith(tone: () => 'alert');
    final back = SpeedPoint.fromJson(p.toJson());
    expect(back.tone, 'alert');
    expect(p.toServerJson().containsKey('tone'), isFalse);
    // An unknown value is dropped (e.g. a sound from a newer version).
    expect(SpeedPoint.fromJson({...p.toJson(), 'tone': 'nope'}).tone, isNull);
    // A download from the server keeps this phone's choice.
    final fromServer = SpeedPoint.fromServer({
      'id': '7',
      'type': 'camera',
      'lat': 36.87,
      'lng': 42.96,
    }, local: _theirs.copyWith(tone: () => phoneVoiceTone));
    expect(fromServer.tone, phoneVoiceTone);
  });

  test('set, list and reset own sounds (mine and other drivers\')', () async {
    final storage = _MemoryStorage();
    final app = AppController(storage: storage);
    await app.addPoint(_mine);
    await app.setCommunity([_theirs]);
    expect(app.pointsWithOwnSound, isEmpty);

    await app.setPointSound('m1', tone: 'radar');
    await app.setPointSound('c7', tone: phoneVoiceTone);
    expect([for (final p in app.pointsWithOwnSound) p.id], ['m1', 'c7']);
    expect(storage.saved.single.tone, 'radar');
    expect(storage.community.single.tone, phoneVoiceTone);
    // The map (and so the warnings) use it.
    expect(app.mapPoints.firstWhere((p) => p.id == 'm1').tone, 'radar');

    await app.setPointSound('m1'); // back to the default
    expect([for (final p in app.pointsWithOwnSound) p.id], ['c7']);

    await app.resetAllPointSounds();
    expect(app.pointsWithOwnSound, isEmpty);
    expect(storage.community.single.tone, isNull);
  });

  testWidgets('camera sheet: pick a built-in sound for this camera only', (
    tester,
  ) async {
    _phone(tester);
    final storage = _MemoryStorage();
    final app = AppController(storage: storage);
    await app.addPoint(_mine);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showPointEditor(context, app, existing: _mine),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final same = find.text('Same as all speed cameras');
    await tester.ensureVisible(same);
    await tester.pumpAndSettle();
    await tester.tap(same);
    await tester.pumpAndSettle();

    // The built-in sounds are offered here too.
    expect(find.text('Built-in sounds'), findsOneWidget);
    expect(find.textContaining('· default'), findsNothing);
    await tester.tap(find.text('Alert'));
    await tester.pumpAndSettle();
    expect(find.text('Own sound'), findsOneWidget);
    expect(find.text('Alert + voice'), findsOneWidget);

    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(storage.saved.single.tone, 'alert');
    expect(storage.saved.single.sound, isNull);
    // Settings are unchanged: other cameras keep the default.
    expect(app.settings.toneFor(PointType.camera), WarningTone.chime);
  });

  testWidgets('Settings: default for all, list of own sounds, reset', (
    tester,
  ) async {
    _phone(tester);
    final storage = _MemoryStorage();
    final app = AppController(storage: storage);
    await app.setCommunity([_theirs]);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: SettingsScreen(app: app),
      ),
    );
    await tester.scrollUntilVisible(find.text('Warning sounds'), 300);
    await tester.tap(find.text('Warning sounds'));
    await tester.pumpAndSettle();
    expect(find.text('Default sound for all points'), findsOneWidget);
    expect(find.text('Speed cameras'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('All points play the default sound'),
      300,
    );
    expect(find.text('Own sound for one point'), findsOneWidget);

    // One camera gets its own sound (as from its sheet on the map).
    await app.setPointSound('c7', tone: 'ding');
    await tester.pumpAndSettle();
    final row = find.text('Speed camera · 80 km/h');
    await tester.scrollUntilVisible(row, 300);
    await tester.pumpAndSettle();
    expect(find.textContaining('Ding + voice'), findsOneWidget);

    // Change it from Settings.
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Double beep'));
    await tester.pumpAndSettle();
    expect(app.pointsWithOwnSound.single.tone, 'double_beep');

    // Back to the default for all.
    final reset = find.text('Use the default sound');
    await tester.scrollUntilVisible(reset, 300);
    await tester.pumpAndSettle();
    await tester.tap(reset);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use default'));
    await tester.pumpAndSettle();
    expect(app.pointsWithOwnSound, isEmpty);
    expect(storage.community.single.tone, isNull);
    expect(find.text('All points play the default sound'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
