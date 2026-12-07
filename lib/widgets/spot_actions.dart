import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../models/route_plan.dart';
import '../models/speed_point.dart';
import '../screens/search_screen.dart';
import '../theme/app_theme.dart';
import '../utils/geo.dart';
import 'ui.dart';

/// What to do at a spot tapped on the map.
enum SpotAction {
  /// Directions from here to the spot.
  goHere,
  addCamera,
  addBump,
}

/// Menu for a spot tapped (or held) on the map: drive there, or add a
/// speed camera or a speed bump there. [place] is the spot as a place
/// (see [AppController.placeAt]); its name shows as soon as it is known.
Future<SpotAction?> showSpotActions(
  BuildContext context,
  AppController app, {
  required double lat,
  required double lng,
  required Future<Place> place,
}) => showAppSheet<SpotAction>(
  context: context,
  builder: (_) => SpotActionsSheet(app: app, lat: lat, lng: lng, place: place),
);

class SpotActionsSheet extends StatelessWidget {
  const SpotActionsSheet({
    super.key,
    required this.app,
    required this.lat,
    required this.lng,
    required this.place,
  });

  final AppController app;
  final double lat;
  final double lng;
  final Future<Place> place;

  @override
  Widget build(BuildContext context) {
    void pick(SpotAction a) => Navigator.pop(context, a);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(Space.xl, 0, Space.xl, Space.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          FutureBuilder<Place>(
            future: place,
            builder: (context, snap) => SheetHeader(
              title: snap.data?.name ?? AppController.droppedPinName,
              subtitle: _about(
                snap.data,
                loading: snap.connectionState != ConnectionState.done,
              ),
              onClose: () => Navigator.pop(context),
            ),
          ),
          const SizedBox(height: Space.xl),
          FilledButton.icon(
            onPressed: () => pick(SpotAction.goHere),
            icon: const Icon(Icons.directions_rounded),
            label: const Text('Go here'),
          ),
          const SizedBox(height: Space.md),
          Row(
            children: [
              Expanded(
                child: _AddButton(
                  type: PointType.camera,
                  label: 'Add camera',
                  onPressed: () => pick(SpotAction.addCamera),
                ),
              ),
              const SizedBox(width: Space.md),
              Expanded(
                child: _AddButton(
                  type: PointType.bump,
                  label: 'Add bump',
                  onPressed: () => pick(SpotAction.addBump),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// "Mall · Duhok, Iraq · 2.3 km away".
  String _about(Place? place, {required bool loading}) {
    final pos = app.position;
    return [
      if (loading)
        'Finding what is here…'
      else if (place != null) ...[
        if (place.kind != 'pin') placeKindLabel(place.kind),
        if (place.address.isNotEmpty) place.address,
      ],
      if (pos != null)
        '${formatDistance(distanceMeters(pos.lat, pos.lng, lat, lng))} away',
    ].join(' · ');
  }
}

class _AddButton extends StatelessWidget {
  const _AddButton({
    required this.type,
    required this.label,
    required this.onPressed,
  });

  final PointType type;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return OutlinedButton.icon(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: p.text,
        backgroundColor: p.softFor(type),
        padding: const EdgeInsets.symmetric(horizontal: Space.md),
      ),
      icon: PointGlyph(type: type, size: 20, color: p.colorFor(type)),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}
