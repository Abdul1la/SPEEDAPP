import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../models/next_turn.dart';
import '../models/route_plan.dart';
import '../theme/app_theme.dart';
import 'route_sheet.dart';
import 'ui.dart';

/// The arrow for a turn-by-turn step (the same here and on the route's
/// details page).
IconData stepIcon(RouteStep s) {
  final m = s.modifier;
  switch (s.type) {
    case 'depart':
      return Icons.navigation_rounded;
    case 'arrive':
      return Icons.sports_score_rounded;
    case 'roundabout':
    case 'rotary':
    case 'roundabout turn':
      return m.contains('left')
          ? Icons.roundabout_left
          : Icons.roundabout_right;
    case 'merge':
      return Icons.merge_rounded;
    case 'fork':
      return m.contains('left')
          ? Icons.fork_left_rounded
          : Icons.fork_right_rounded;
    case 'on ramp':
    case 'off ramp':
      return m.contains('left')
          ? Icons.ramp_left_rounded
          : Icons.ramp_right_rounded;
  }
  return switch (m) {
    'left' => Icons.turn_left_rounded,
    'right' => Icons.turn_right_rounded,
    'slight left' => Icons.turn_slight_left_rounded,
    'slight right' => Icons.turn_slight_right_rounded,
    'sharp left' => Icons.turn_sharp_left_rounded,
    'sharp right' => Icons.turn_sharp_right_rounded,
    'uturn' => Icons.u_turn_left_rounded,
    _ => Icons.straight_rounded,
  };
}

/// While driving a route, at the top: the next turn in big letters (what
/// to do and how far), and under it the trip: time left, distance, arrival
/// time, and End. Off the route it turns orange and offers a new route.
class NavBanner extends StatelessWidget {
  const NavBanner({
    super.key,
    required this.app,
    required this.onEnd,
    required this.onReroute,
    this.radius = 28,
  });

  final AppController app;
  final VoidCallback onEnd;
  final VoidCallback onReroute;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final route = app.route;
    final dest = app.destination;
    if (route == null || dest == null) return const SizedBox.shrink();
    final left = app.remainingM;
    final turn = left == null ? null : nextTurn(route, left);

    // What to do next.
    final Color color;
    final IconData icon;
    final String big;
    final String text;
    if (app.rerouting) {
      (color, icon) = (p.warning, Icons.sync_rounded);
      (big, text) = ('New route', 'Finding a new way to ${dest.name}…');
    } else if (app.offRoute) {
      (color, icon) = (p.warning, Icons.wrong_location_rounded);
      (big, text) = ('Off the route', 'Go back to it, or get a new route');
    } else if (turn != null) {
      (color, icon) = (p.primary, stepIcon(turn.step));
      big = formatTurnDistance(turn.inM);
      text = turn.step.type == 'arrive'
          ? 'Arrive at ${dest.name}'
          : turn.step.instruction;
    } else {
      (color, icon) = (p.primary, Icons.sports_score_rounded);
      big = left == null ? dest.name : formatTurnDistance(left);
      text = left == null ? 'Your destination' : 'To ${dest.name}';
    }
    final then = app.offRoute || app.rerouting ? null : turn?.then;

    return Frosted(
      radius: radius,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            color: color,
            padding: const EdgeInsets.fromLTRB(
              Space.lg,
              Space.md,
              Space.lg,
              Space.md,
            ),
            child: Semantics(
              container: true,
              liveRegion: true,
              label: '$big. $text',
              excludeSemantics: true,
              child: Row(
                children: [
                  Icon(icon, color: Colors.white, size: 46),
                  const SizedBox(width: Space.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          big,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: numberStyle(
                            30,
                            color: Colors.white,
                            weight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (then != null)
            Container(
              color: Color.alphaBlend(
                Colors.black.withValues(alpha: 0.22),
                color,
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: Space.lg,
                vertical: 6,
              ),
              child: Row(
                children: [
                  const Text(
                    'Then',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: Space.sm),
                  Icon(stepIcon(then), color: Colors.white, size: 22),
                ],
              ),
            ),
          _Trip(app: app, onEnd: onEnd, onReroute: onReroute),
        ],
      ),
    );
  }
}

/// The trip under the next turn: "3 min", "2.2 km · 15:59 · Mazi Mall",
/// and End (with New route when off the route).
class _Trip extends StatelessWidget {
  const _Trip({
    required this.app,
    required this.onEnd,
    required this.onReroute,
  });

  final AppController app;
  final VoidCallback onEnd;
  final VoidCallback onReroute;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dest = app.destination!;
    final left = app.remainingM;
    final secs = app.remainingS;
    final String? arrive;
    if (secs == null) {
      arrive = null;
    } else {
      final at = DateTime.now().add(Duration(seconds: secs));
      arrive =
          '${at.hour.toString().padLeft(2, '0')}:'
          '${at.minute.toString().padLeft(2, '0')}';
    }
    final details = [
      if (left != null) formatDistance(left),
      if (arrive != null) 'arrive $arrive',
      dest.name,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        Space.lg,
        Space.sm,
        Space.sm,
        Space.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (secs != null)
                  Text(
                    formatDuration(secs),
                    style: numberStyle(
                      20,
                      color: app.offRoute ? p.warning : p.success,
                      weight: FontWeight.w800,
                    ),
                  ),
                const SizedBox(height: 3),
                Text(
                  details,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: p.textSecondary),
                ),
              ],
            ),
          ),
          if (app.offRoute && !app.rerouting)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: Space.xs),
              child: FilledButton(
                onPressed: onReroute,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  backgroundColor: p.warning,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: Space.lg),
                ),
                child: const Text('New route'),
              ),
            ),
          IconButton(
            tooltip: 'End route',
            onPressed: onEnd,
            style: IconButton.styleFrom(
              backgroundColor: p.danger.withValues(alpha: 0.14),
              fixedSize: const Size(48, 48),
            ),
            icon: Icon(Icons.close_rounded, color: p.danger, size: 24),
          ),
        ],
      ),
    );
  }
}
