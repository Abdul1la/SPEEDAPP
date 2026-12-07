import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../models/route_plan.dart';
import '../models/route_rank.dart';
import '../models/speed_point.dart';
import '../screens/route_details_screen.dart';
import '../screens/search_screen.dart';
import '../theme/app_theme.dart';
import '../utils/geo.dart';
import 'ui.dart';

/// "47 min", "2 h 17 min".
String formatDuration(int seconds) {
  final minutes = (seconds / 60).round();
  if (minutes < 60) return '${minutes < 1 ? 1 : minutes} min';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '$h h' : '$h h $m min';
}

/// Part of the screen the route panel can cover (the map keeps the rest).
const routeSheetHeight = 0.52;

/// The ways to drive to [AppController.destination], as a panel at the
/// bottom of the map screen. Not a modal sheet: the map above it still
/// pans and zooms. (A modal sheet's barrier caught those touches, closed
/// the sheet and so ended the route.) [onStart] when the driver taps Start
/// (here or on a route's details page), [onClose] for the close button.
///
/// On tablets it is a [floating] card in the side column instead: rounded
/// all round, as tall as [maxHeight] allows. [embedded] in a panel that
/// draws its own background (the tablet sidebar), it is just the content.
class RoutePanel extends StatelessWidget {
  const RoutePanel({
    super.key,
    required this.app,
    required this.onStart,
    required this.onClose,
    this.floating = false,
    this.embedded = false,
    this.maxHeight,
  });

  final AppController app;
  final VoidCallback onStart;
  final VoidCallback onClose;

  /// A card floating over the map (tablets), not a panel along the bottom.
  final bool floating;

  /// Only the content, for a panel with its own background.
  final bool embedded;

  /// The most it may grow to; by default [routeSheetHeight] of the screen.
  final double? maxHeight;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final maxHeight =
        this.maxHeight ?? MediaQuery.sizeOf(context).height * routeSheetHeight;
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final dest = app.destination;
        final options = app.routeOptions;
        if (dest == null || options.isEmpty) return const SizedBox.shrink();
        final pos = app.position;
        final about = [
          placeKindLabel(dest.kind),
          if (dest.address.isNotEmpty) dest.address,
          if (pos != null)
            '${formatDistance(distanceMeters(pos.lat, pos.lng, dest.lat, dest.lng))} away',
        ].join(' · ');
        if (embedded) return _options(context, dest, options, about);
        return Container(
          constraints: BoxConstraints(maxHeight: maxHeight),
          clipBehavior: floating ? Clip.antiAlias : Clip.none,
          decoration: BoxDecoration(
            color: p.bg,
            borderRadius: floating
                ? BorderRadius.circular(Radii.xl)
                : const BorderRadius.vertical(top: Radius.circular(Radii.xl)),
            // No dimmed barrier any more: a shadow sets it off the map.
            boxShadow: [
              BoxShadow(
                color: const Color(0x29000000),
                blurRadius: 24,
                offset: Offset(0, floating ? 4 : -2),
              ),
            ],
          ),
          // A floating card keeps clear of the home bar itself (see the map
          // screen); along the bottom the panel reaches under it.
          child: SafeArea(
            top: false,
            bottom: !floating,
            child: _options(context, dest, options, about),
          ),
        );
      },
    );
  }

  Widget _options(
    BuildContext context,
    Place dest,
    List<RouteOption> options,
    String about,
  ) {
    // Embedded: in line with the cards above it in the sidebar.
    final side = embedded ? 0.0 : Space.xl;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: embedded
              ? const EdgeInsets.fromLTRB(
                  Space.md,
                  Space.lg,
                  Space.xs,
                  Space.md,
                )
              : const EdgeInsets.fromLTRB(
                  Space.xl,
                  Space.lg,
                  Space.xl,
                  Space.md,
                ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(title: 'To ${dest.name}', onClose: onClose),
              const SizedBox(height: 3),
              // One line, so the ways below keep their room.
              Text(
                options.length == 1 ? about : '$about · ${options.length} ways',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  color: context.palette.textSecondary,
                ),
              ),
            ],
          ),
        ),
        Flexible(
          child: ListView.separated(
            shrinkWrap: true,
            padding: EdgeInsets.symmetric(horizontal: side),
            itemCount: options.length,
            separatorBuilder: (_, _) => const SizedBox(height: Space.sm),
            itemBuilder: (context, i) => _RouteCard(
              option: options[i],
              best: i == 0 && options.length > 1,
              tags: routeTags(options, i),
              showTurns: options.every((o) => o.steps.isNotEmpty),
              selected: i == app.selectedRoute,
              onTap: () => app.selectRoute(i),
              onDetails: () async {
                app.selectRoute(i);
                final start = await showRouteDetails(context, app, i);
                if (start && context.mounted) onStart();
              },
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            side,
            Space.md,
            side,
            embedded ? Space.sm : Space.lg,
          ),
          child: FilledButton.icon(
            onPressed: onStart,
            icon: const Icon(Icons.navigation_rounded),
            label: const Text('Start'),
          ),
        ),
      ],
    );
  }
}

class _RouteCard extends StatelessWidget {
  const _RouteCard({
    required this.option,
    required this.best,
    required this.tags,
    required this.showTurns,
    required this.selected,
    required this.onTap,
    required this.onDetails,
  });

  final RouteOption option;

  /// The way the app suggests (fast, few turns and short together).
  final bool best;

  /// What this way is best at among the ways.
  final Set<RouteTag> tags;

  /// Every way has its steps, so the turns are known.
  final bool showTurns;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onDetails;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final none =
        option.cameras == 0 && option.bumps == 0 && option.mobiles == 0;
    // "via Zakho Road · 12 turns": the turns show how easy the way is.
    final via = [
      if (option.summary.isNotEmpty) 'via ${option.summary}',
      if (showTurns) turnsLabel(option.turns),
    ].join(' · ');
    return Semantics(
      selected: selected,
      button: true,
      child: AppCard(
        onTap: onTap,
        color: selected ? p.primarySoft : null,
        borderColor: selected ? p.primary : null,
        padding: const EdgeInsets.all(Space.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                // Time and distance shorten (…) before the badge is squeezed.
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: formatDuration(option.durationS),
                          style: numberStyle(
                            24,
                            color: selected ? p.primary : p.text,
                          ),
                        ),
                        TextSpan(
                          text:
                              '  ${formatDistance(option.distanceM.toDouble())}',
                          style: TextStyle(
                            fontSize: 15,
                            color: p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (best)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: p.success.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      'Best',
                      style: TextStyle(
                        color: p.success,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
              ],
            ),
            if (tags.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                tags.map((t) => t.label).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: p.success,
                ),
              ),
            ],
            if (via.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                via,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: p.textSecondary),
              ),
            ],
            const SizedBox(height: Space.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: none
                      ? Text(
                          'No speed cameras or bumps known on this way',
                          style: TextStyle(fontSize: 13, color: p.textTertiary),
                        )
                      : Wrap(
                          spacing: Space.md,
                          runSpacing: Space.xs,
                          children: [
                            _Count(
                              type: PointType.camera,
                              count: option.cameras,
                              label: 'camera',
                            ),
                            _Count(
                              type: PointType.bump,
                              count: option.bumps,
                              label: 'speed bump',
                            ),
                            if (option.mobiles > 0)
                              _Count(
                                count: option.mobiles,
                                label: 'police radar',
                                icon: Icons.local_police_rounded,
                              ),
                          ],
                        ),
                ),
                TextButton.icon(
                  onPressed: onDetails,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                  ),
                  icon: const Icon(Icons.info_outline_rounded, size: 18),
                  label: const Text('Details'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({
    this.type,
    required this.count,
    required this.label,
    this.icon,
  });
  final PointType? type;
  final int count;
  final String label;

  /// Used when there is no [type] (police radars).
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (type case final t?)
          PointGlyph(
            type: t,
            size: 16,
            color: count == 0 ? p.textTertiary : p.colorFor(t),
          )
        else
          Icon(icon, size: 16, color: count == 0 ? p.textTertiary : p.danger),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            '$count $label${count == 1 ? '' : 's'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              color: count == 0 ? p.textTertiary : p.text,
            ),
          ),
        ),
      ],
    );
  }
}
