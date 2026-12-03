import 'package:flutter/widgets.dart';

/// How the screens adapt to the size of the window: a phone, a tablet up to
/// a 13-inch iPad (portrait or landscape), or a split-screen window.
/// Decided by the window's width, not the device, so an iPad app in a
/// narrow split view gets the phone layout.
abstract final class Layout {
  /// From this width up (tablets, iPad split view at half or more), the
  /// map's panels float in a column on the leading side instead of
  /// spanning the screen. Material's "medium" window class starts here.
  static const wideFrom = 600.0;

  /// Width of that column (search, warnings, drive bar, route panel).
  static double panelWidth(double screenWidth) =>
      screenWidth >= 1000 ? 440 : 400;

  /// Readable width for full pages (search, route details) on big screens.
  static const pageMaxWidth = 640.0;

  /// Side padding for a scrolling page: at least [min], and wide enough to
  /// keep the content at [pageMaxWidth]. (Padding, not a narrower list, so
  /// the page still scrolls when swiped at the sides.)
  static double sideGutter(double screenWidth, {double min = 16}) {
    final gutter = (screenWidth - pageMaxWidth) / 2;
    return gutter > min ? gutter : min;
  }

  /// Phones (shortest side under 600) stay upright; tablets turn freely.
  static bool isTablet(Size logicalScreen) =>
      logicalScreen.shortestSide >= wideFrom;
}

extension LayoutOf on BuildContext {
  /// The window is wide enough for the side-column layout.
  bool get isWide => MediaQuery.sizeOf(this).width >= Layout.wideFrom;

  /// Width of the floating panel column (on wide windows).
  double get panelWidth => Layout.panelWidth(MediaQuery.sizeOf(this).width);
}

/// Keeps a full page's content at a readable width, centred, on big
/// screens; on phones it changes nothing. As tall as its child.
class PageWidth extends StatelessWidget {
  const PageWidth({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: Layout.pageMaxWidth),
      child: child,
    ),
  );
}
