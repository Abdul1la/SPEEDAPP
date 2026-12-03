import 'custom_sound.dart';
import 'warning_tone.dart';

/// A place on the road the driver should be warned about.
enum PointType {
  camera('camera', 'Speed camera'),
  bump('bump', 'Speed bump'),

  /// A mobile speed camera or a police car with one. It moves from day to
  /// day, so it leaves the map by itself ([SpeedPoint.expiresAt]) unless
  /// drivers confirm it. Found automatically (drivers suddenly slowed down
  /// there) or reported by a driver.
  mobile('mobile', 'Police radar');

  const PointType(this.key, this.label);

  /// Leaves the map by itself after a while.
  bool get temporary => this == mobile;

  /// Short stable id, used in saved data and in sound file names
  /// (e.g. `assets/sounds/camera_300.mp3`).
  final String key;
  final String label;

  static PointType fromKey(String? key) => PointType.values.firstWhere(
    (t) => t.key == key,
    orElse: () => PointType.camera,
  );
}

class SpeedPoint {
  const SpeedPoint({
    required this.id,
    required this.type,
    required this.lat,
    required this.lng,
    this.speedLimit,
    this.direction,
    this.note,
    this.sound,
    this.tone,
    this.repeat,
    this.remoteId,
    this.shared = true,
    this.community = false,
    this.confirms = 0,
    this.gones = 0,
    this.myVote,
    this.dirty = false,
    this.expiresAt,
    this.auto = false,
    this.slowdowns = 0,
    this.createdAt,
    this.lastConfirmedAt,
  });

  /// Builds a point from the server's JSON. [local] is this phone's copy, whose
  /// phone-only fields (id, sound, tone, repeat) are kept.
  factory SpeedPoint.fromServer(
    Map<String, dynamic> json, {
    SpeedPoint? local,
  }) {
    final remoteId = json['id'] as String;
    final mine = json['mine'] == true;
    return SpeedPoint(
      id: local?.id ?? (json['clientId'] as String?) ?? 'c$remoteId',
      type: PointType.fromKey(json['type'] as String?),
      lat: (json['lat'] as num).toDouble(),
      lng: (json['lng'] as num).toDouble(),
      speedLimit: (json['speedLimit'] as num?)?.round(),
      direction: (json['direction'] as num?)?.toDouble(),
      note: json['note'] as String?,
      sound: local?.sound,
      tone: local?.tone,
      repeat: local?.repeat,
      remoteId: remoteId,
      shared: json['visibility'] != 'private',
      community: !mine,
      confirms: (json['confirmCount'] as num?)?.round() ?? 0,
      gones: (json['goneCount'] as num?)?.round() ?? 0,
      myVote: json['myVote'] as String?,
      expiresAt: _date(json['expiresAt']),
      auto: json['auto'] == true,
      slowdowns: (json['slowdownCount'] as num?)?.round() ?? 0,
      createdAt: _date(json['createdAt']),
      lastConfirmedAt: _date(json['lastConfirmedAt']),
    );
  }

  final String id;
  final PointType type;
  final double lat;
  final double lng;

  /// Speed limit in km/h, or null if unknown / not relevant.
  final int? speedLimit;

  /// Travel direction (compass degrees, 0 = north) this point applies to.
  /// Null means it applies to both directions.
  final double? direction;

  final String? note;

  /// This point's own warning sound. Null uses the sound from Settings.
  final CustomSound? sound;

  /// This point's own built-in sound: a [WarningTone] key, or
  /// [phoneVoiceTone] for the phone voice only. Null uses Settings. Used
  /// when [sound] is not set. Like [sound], only on this phone.
  final String? tone;

  /// How many times this point's warning plays. Null uses Settings.
  final int? repeat;

  // ---- Online (see SyncService) ----

  /// The point's id on the server, once uploaded / downloaded.
  final String? remoteId;

  /// Shown to other drivers (public). False = private, only synced to your
  /// own phones.
  final bool shared;

  /// Added by another driver (downloaded from the community map). Only its
  /// sound and repeat can be changed on this phone.
  final bool community;

  /// How many drivers said "still there" / "gone".
  final int confirms;
  final int gones;

  /// Your vote on a community point: "confirm", "gone" or null.
  final String? myVote;

  /// Changed on this phone and not uploaded yet.
  final bool dirty;

  // ---- Police radar (see [PointType.mobile]) ----

  /// When it leaves the map unless confirmed again. Null: never.
  final DateTime? expiresAt;

  /// Found automatically (several drivers suddenly slowed down here), not
  /// reported by a driver.
  final bool auto;

  /// Different drivers who suddenly slowed down here.
  final int slowdowns;

  /// When it was added, and last confirmed "still there".
  final DateTime? createdAt;
  final DateTime? lastConfirmedAt;

  /// Past [expiresAt]: no longer shown or warned about.
  bool isExpired([DateTime? now]) {
    final end = expiresAt;
    return end != null && !end.isAfter(now ?? DateTime.now());
  }

  SpeedPoint copyWith({
    PointType? type,
    double? lat,
    double? lng,
    int? Function()? speedLimit,
    double? Function()? direction,
    String? Function()? note,
    CustomSound? Function()? sound,
    String? Function()? tone,
    int? Function()? repeat,
    String? Function()? remoteId,
    bool? shared,
    bool? community,
    int? confirms,
    int? gones,
    String? Function()? myVote,
    bool? dirty,
    DateTime? Function()? expiresAt,
  }) {
    return SpeedPoint(
      id: id,
      type: type ?? this.type,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      speedLimit: speedLimit != null ? speedLimit() : this.speedLimit,
      direction: direction != null ? direction() : this.direction,
      note: note != null ? note() : this.note,
      sound: sound != null ? sound() : this.sound,
      tone: tone != null ? tone() : this.tone,
      repeat: repeat != null ? repeat() : this.repeat,
      remoteId: remoteId != null ? remoteId() : this.remoteId,
      shared: shared ?? this.shared,
      community: community ?? this.community,
      confirms: confirms ?? this.confirms,
      gones: gones ?? this.gones,
      myVote: myVote != null ? myVote() : this.myVote,
      dirty: dirty ?? this.dirty,
      expiresAt: expiresAt != null ? expiresAt() : this.expiresAt,
      auto: auto,
      slowdowns: slowdowns,
      createdAt: createdAt,
      lastConfirmedAt: lastConfirmedAt,
    );
  }

  SpeedPoint withId(String newId) => SpeedPoint(
    id: newId,
    type: type,
    lat: lat,
    lng: lng,
    speedLimit: speedLimit,
    direction: direction,
    note: note,
    sound: sound,
    tone: tone,
    repeat: repeat,
    remoteId: remoteId,
    shared: shared,
    community: community,
    confirms: confirms,
    gones: gones,
    myVote: myVote,
    dirty: dirty,
    expiresAt: expiresAt,
    auto: auto,
    slowdowns: slowdowns,
    createdAt: createdAt,
    lastConfirmedAt: lastConfirmedAt,
  );

  /// A copy that belongs to this phone only (for imported lists): no server
  /// id, and marked for upload.
  SpeedPoint asNewLocal(String newId) => SpeedPoint(
    id: newId,
    type: type,
    lat: lat,
    lng: lng,
    speedLimit: speedLimit,
    direction: direction,
    note: note,
    sound: sound,
    tone: tone,
    repeat: repeat,
    shared: shared,
    dirty: true,
    expiresAt: expiresAt,
  );

  /// The fields the server stores (for uploading).
  /// The fields the server stores, in the form it stores them (whole
  /// degrees, a valid limit, a note of at most 200 characters), so the
  /// server never refuses a point and copies compare equal.
  Map<String, dynamic> toServerJson() {
    final limit = speedLimit;
    final dir = direction;
    final text = note?.trim();
    return {
      'type': type.key,
      'lat': double.parse(lat.clamp(-90.0, 90.0).toStringAsFixed(6)),
      'lng': double.parse(lng.clamp(-180.0, 180.0).toStringAsFixed(6)),
      'speedLimit': limit != null && limit >= 5 && limit <= 300 ? limit : null,
      'direction': dir == null || !dir.isFinite ? null : dir.round() % 360,
      'note': text == null || text.isEmpty
          ? null
          : text.length > maxNoteLength
          ? text.substring(0, maxNoteLength)
          : text,
      'visibility': shared ? 'public' : 'private',
    };
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.key,
    'lat': lat,
    'lng': lng,
    if (speedLimit != null) 'limit': speedLimit,
    if (direction != null) 'dir': direction,
    if (note != null && note!.isNotEmpty) 'note': note,
    if (sound != null) 'sound': sound!.toJson(),
    if (tone != null) 'tone': tone,
    if (repeat != null) 'repeat': repeat,
    if (remoteId != null) 'rid': remoteId,
    if (!shared) 'shared': false,
    if (community) 'community': true,
    if (confirms > 0) 'ok': confirms,
    if (gones > 0) 'gone': gones,
    if (myVote != null) 'vote': myVote,
    if (dirty) 'dirty': true,
    if (expiresAt != null) 'expires': expiresAt!.toUtc().toIso8601String(),
    if (auto) 'auto': true,
    if (slowdowns > 0) 'slow': slowdowns,
    if (createdAt != null) 'at': createdAt!.toUtc().toIso8601String(),
    if (lastConfirmedAt != null)
      'okAt': lastConfirmedAt!.toUtc().toIso8601String(),
  };

  factory SpeedPoint.fromJson(Map<String, dynamic> json, {String? fallbackId}) {
    final lat = (json['lat'] as num?)?.toDouble();
    final lng = (json['lng'] ?? json['lon'] ?? json['long']) as num?;
    if (lat == null || lng == null) {
      throw const FormatException('Point is missing lat/lng');
    }
    return SpeedPoint(
      id: (json['id'] as String?) ?? fallbackId ?? newPointId(),
      type: PointType.fromKey(json['type'] as String?),
      lat: lat,
      lng: lng.toDouble(),
      speedLimit: (json['limit'] as num?)?.round(),
      direction: (json['dir'] as num?)?.toDouble(),
      note: json['note'] as String?,
      sound: CustomSound.fromJson(json['sound']),
      tone: switch (json['tone']) {
        final String t
            when t == phoneVoiceTone || WarningTone.fromKey(t) != null =>
          t,
        _ => null,
      },
      repeat: (json['repeat'] as num?)?.round().clamp(1, maxRepeat),
      remoteId: json['rid'] as String?,
      shared: json['shared'] != false,
      community: json['community'] == true,
      confirms: (json['ok'] as num?)?.round() ?? 0,
      gones: (json['gone'] as num?)?.round() ?? 0,
      myVote: json['vote'] as String?,
      dirty: json['dirty'] == true,
      expiresAt: _date(json['expires']),
      auto: json['auto'] == true,
      slowdowns: (json['slow'] as num?)?.round() ?? 0,
      createdAt: _date(json['at']),
      lastConfirmedAt: _date(json['okAt']),
    );
  }
}

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v) : null;

/// Longest note the server keeps.
const int maxNoteLength = 200;

/// How long a police radar stays on the map after the last report or
/// confirmation (the server's `RULES.mobileLifetimeMin`).
const Duration policeRadarLifetime = Duration(hours: 2);

int _idCounter = 0;

String newPointId() {
  _idCounter++;
  return '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
      '${_idCounter.toRadixString(36)}';
}
