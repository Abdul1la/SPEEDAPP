import 'custom_sound.dart';
import 'speed_point.dart';
import 'warning_tone.dart';

enum MapLook {
  /// Light by day, dark by night (follows the phone's appearance).
  auto('Automatic'),
  dark('Dark'),
  light('Light'),
  standard('Google standard');

  const MapLook(this.label);
  final String label;
}

/// Who draws the map. Google's map on Android needs Google Play services;
/// car screens such as BYD's often have none, and Google's map then stays
/// empty, so the app draws the map itself from OpenStreetMap there.
enum MapSource {
  /// Google where it works, OpenStreetMap where Google Play services are
  /// missing (see `MapEngine`).
  auto('Automatic'),
  google('Google'),
  openStreetMap('OpenStreetMap');

  const MapSource(this.label);
  final String label;
}

class AppSettings {
  const AppSettings({
    this.cameraDistances = const [500, 300, 200, 100],
    this.bumpDistances = const [300, 100],
    this.mobileDistances = const [500, 200],
    this.overSpeedTolerance = 5,
    this.muted = false,
    this.keepScreenOn = true,
    this.mapLook = MapLook.auto,
    this.mapSource = MapSource.auto,
    this.sounds = const {},
    this.repeats = const {},
    this.sharePoints = true,
    this.tones = const {},
    this.speakDistance = true,
    this.findRadar = true,
  });

  /// Distances in meters at which a warning is spoken, for each type.
  final List<int> cameraDistances;
  final List<int> bumpDistances;

  /// Police radar (see `PointType.mobile`).
  final List<int> mobileDistances;

  /// How many km/h over the limit before the "slow down" warning plays.
  final int overSpeedTolerance;

  final bool muted;
  final bool keepScreenOn;
  final MapLook mapLook;

  /// Kept on this device only (not in the backup): a phone's choice must
  /// not give the car screen a map it can't show.
  final MapSource mapSource;

  /// Sounds you picked, by slot name: "camera" (every camera distance),
  /// "camera_300" (one distance), "bump", "bump_100", "over_speed".
  /// See `SoundSlot`.
  final Map<String, CustomSound> sounds;

  /// How many times in a row each warning plays: "camera", "bump",
  /// "over_speed". Missing means once.
  final Map<String, int> repeats;

  /// New points are shared with other drivers (each point can still be
  /// made private in its editor).
  final bool sharePoints;

  /// Built-in sound for each warning type ("camera", "bump"): a
  /// [WarningTone] key, or [phoneVoiceTone] for the phone voice only.
  /// Missing means the type's default ([WarningTone.defaultFor]).
  final Map<String, String> tones;

  /// After a built-in sound, the phone voice says the distance (and the
  /// speed limit), e.g. "Speed camera in 300 meters. Limit 80."
  final bool speakDistance;

  /// Help find police radar automatically: when this driver suddenly slows
  /// down on a fast road (without stopping), that spot is sent to the
  /// server. Several drivers at the same new spot = a likely police radar.
  final bool findRadar;

  int repeatFor(String group) => (repeats[group] ?? 1).clamp(1, maxRepeat);

  /// The built-in sound for [type], or null for the phone voice only.
  WarningTone? toneFor(PointType type) {
    final key = tones[type.key];
    if (key == phoneVoiceTone) return null;
    return WarningTone.fromKey(key) ?? WarningTone.defaultFor(type);
  }

  /// Sets the built-in sound for [type] (null: the phone voice only).
  AppSettings withTone(PointType type, WarningTone? tone) =>
      copyWith(tones: {...tones, type.key: tone?.key ?? phoneVoiceTone});

  /// Sets (or with null, removes) your sound for one slot.
  AppSettings withSound(String slot, CustomSound? sound) {
    final next = {...sounds};
    if (sound == null) {
      next.remove(slot);
    } else {
      next[slot] = sound;
    }
    return copyWith(sounds: next);
  }

  AppSettings withRepeat(String group, int times) =>
      copyWith(repeats: {...repeats, group: times.clamp(1, maxRepeat)});

  /// Sorted from far to near, e.g. [500, 300, 200, 100].
  List<int> distancesFor(PointType type) {
    final list = switch (type) {
      PointType.camera => cameraDistances,
      PointType.bump => bumpDistances,
      PointType.mobile => mobileDistances,
    };
    return [...list]..sort((a, b) => b.compareTo(a));
  }

  AppSettings copyWith({
    List<int>? cameraDistances,
    List<int>? bumpDistances,
    List<int>? mobileDistances,
    int? overSpeedTolerance,
    bool? muted,
    bool? keepScreenOn,
    MapLook? mapLook,
    MapSource? mapSource,
    Map<String, CustomSound>? sounds,
    Map<String, int>? repeats,
    bool? sharePoints,
    Map<String, String>? tones,
    bool? speakDistance,
    bool? findRadar,
  }) {
    return AppSettings(
      cameraDistances: cameraDistances ?? this.cameraDistances,
      bumpDistances: bumpDistances ?? this.bumpDistances,
      mobileDistances: mobileDistances ?? this.mobileDistances,
      overSpeedTolerance: overSpeedTolerance ?? this.overSpeedTolerance,
      muted: muted ?? this.muted,
      keepScreenOn: keepScreenOn ?? this.keepScreenOn,
      mapLook: mapLook ?? this.mapLook,
      mapSource: mapSource ?? this.mapSource,
      sounds: sounds ?? this.sounds,
      repeats: repeats ?? this.repeats,
      sharePoints: sharePoints ?? this.sharePoints,
      tones: tones ?? this.tones,
      speakDistance: speakDistance ?? this.speakDistance,
      findRadar: findRadar ?? this.findRadar,
    );
  }

  Map<String, dynamic> toJson() => {
    ...toBackupJson(),
    'muted': muted,
    'mapSource': mapSource.name,
    'sounds': {for (final e in sounds.entries) e.key: e.value.toJson()},
  };

  /// What is backed up to the account. Sound files stay on the phone, so
  /// their settings aren't included, and neither is mute (a new phone
  /// should never start silent) or the map source (see [mapSource]).
  Map<String, dynamic> toBackupJson() => {
    'cameraDistances': cameraDistances,
    'bumpDistances': bumpDistances,
    'mobileDistances': mobileDistances,
    'overSpeedTolerance': overSpeedTolerance,
    'keepScreenOn': keepScreenOn,
    'mapLook': mapLook.name,
    'repeats': repeats,
    'sharePoints': sharePoints,
    // Built-in sounds come with every copy of the app, so they are backed up.
    'tones': tones,
    'speakDistance': speakDistance,
    'findRadar': findRadar,
  };

  /// Settings restored from a backup, keeping this phone's own sounds.
  AppSettings restoredFrom(Map<String, dynamic> backup) =>
      AppSettings.fromJson({
        ...backup,
        'muted': muted,
        'sounds': toJson()['sounds'],
        'mapSource': mapSource.name,
      });

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    const d = AppSettings();
    List<int> ints(Object? v, List<int> fallback) {
      if (v is! List) return fallback;
      final out = v.whereType<num>().map((n) => n.round()).where((n) => n > 0);
      return out.isEmpty ? fallback : out.toList();
    }

    final sounds = <String, CustomSound>{};
    if (json['sounds'] case final Map<dynamic, dynamic> m) {
      for (final e in m.entries) {
        final s = CustomSound.fromJson(e.value);
        if (e.key is String && s != null) sounds[e.key as String] = s;
      }
    }
    final repeats = <String, int>{};
    if (json['repeats'] case final Map<dynamic, dynamic> m) {
      for (final e in m.entries) {
        if (e.key is String && e.value is num) {
          repeats[e.key as String] = (e.value as num).round().clamp(
            1,
            maxRepeat,
          );
        }
      }
    }

    final tones = <String, String>{};
    if (json['tones'] case final Map<dynamic, dynamic> m) {
      for (final e in m.entries) {
        final v = e.value;
        if (e.key is String &&
            v is String &&
            (v == phoneVoiceTone || WarningTone.fromKey(v) != null)) {
          tones[e.key as String] = v;
        }
      }
    }

    return AppSettings(
      sounds: sounds,
      repeats: repeats,
      tones: tones,
      speakDistance: switch (json['speakDistance']) {
        final bool v => v,
        _ => d.speakDistance,
      },
      findRadar: switch (json['findRadar']) {
        final bool v => v,
        _ => d.findRadar,
      },
      cameraDistances: ints(json['cameraDistances'], d.cameraDistances),
      bumpDistances: ints(json['bumpDistances'], d.bumpDistances),
      mobileDistances: ints(json['mobileDistances'], d.mobileDistances),
      overSpeedTolerance:
          (json['overSpeedTolerance'] as num?)?.round() ?? d.overSpeedTolerance,
      muted: json['muted'] as bool? ?? d.muted,
      keepScreenOn: json['keepScreenOn'] as bool? ?? d.keepScreenOn,
      sharePoints: json['sharePoints'] as bool? ?? d.sharePoints,
      mapLook: MapLook.values.firstWhere(
        (m) => m.name == json['mapLook'],
        orElse: () => d.mapLook,
      ),
      mapSource: MapSource.values.firstWhere(
        (m) => m.name == json['mapSource'],
        orElse: () => d.mapSource,
      ),
    );
  }
}
