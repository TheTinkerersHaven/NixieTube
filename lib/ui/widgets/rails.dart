// Rails: the header, the track grid and `ArtistBrowseRail` — titled
// horizontal carousels with scroll arrows.

import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/a11y.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/cards.dart';
import 'package:silky_scroll/silky_scroll.dart';

/// Phone rail metrics: shared by the home card rails and the artist page
/// rails so every phone rail lines up (one card width, one gap). Cards
/// draw their art at the card's full inner width, so a cover fills its
/// card and two covers sit this gap plus each card's 2dp padding apart.
const double compactRailCardWidth = 160.0;

/// Space between two cards of a rail; cards draw their art inside their
/// own 2dp padding, so two covers end up this gap plus 4dp apart.
const double compactRailGap = 8.0;

/// Height a phone rail reserves for a card plus its two text lines.
const double compactRailHeight = 206.0;

/// Card width of a rail on the desktop layout, where a cover can be large.
const double _desktopRailCardWidth = 208.0;

/// Section header with title plus scroll-left/right buttons, mirroring
/// the rail header. Each press transitions exactly one viewport
/// page ([step] only covers the pre-layout window with no viewport).
///
/// The row is one fixed height — a line of title on a phone, the arrows'
/// own 48dp on a desk — and [trailing] is built for it, so a button can
/// never make this section's heading taller than the one above or below.
class RailHeader extends StatelessWidget {
  /// Creates a rail heading. [step] is the fallback page width used
  /// before the list has a viewport to measure.
  const RailHeader({
    super.key,
    required this.title,
    required this.controller,
    this.step = 4 * 214.0,
    this.trailing,
    this.showArrows = true,
  });

  /// The heading's text.
  final String title;

  /// The list controller the arrows and the title's scroll offset read.
  final ScrollController controller;

  /// Page width used when the list has no viewport to measure yet.
  final double step;

  /// The controls on the right, built for the heading's height: size them
  /// to it instead of letting their own height set the row.
  final Widget Function(double height)? trailing;

  /// Whether the scroll arrows are shown; off where the host scrolls the
  /// list itself.
  final bool showArrows;

  void _scroll(BuildContext context, int direction) {
    if (!controller.hasClients) return;
    final position = controller.position;
    final viewport = position.viewportDimension;
    final stride = viewport > 0 ? viewport : step;
    final target = (controller.offset + direction * stride).clamp(
      0.0,
      position.maxScrollExtent,
    );
    scrollToOffset(
      context,
      controller,
      target,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final compact = isCompactLayout(context);
    // Phones swipe the rail, so the arrows are only drawn where there is
    // room for their 48dp buttons; without them the heading is exactly a
    // line of title, like every other section heading.
    final arrows = showArrows && !compact;
    // A desk keeps the arrows' row height even where the arrows are
    // hidden (a rail whose cards all fit), so those headings are not
    // shorter than the ones beside them.
    final height = compact ? sectionHeadingHeight(theme) : railHeadingHeight;

    return Padding(
      padding: const EdgeInsets.only(bottom: sectionHeaderGap),
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(title, style: theme.textTheme.titleLarge),
              ),
            ),
            if (arrows) ...[
              IconButton(
                icon: const Icon(Icons.chevron_left_rounded),
                tooltip: 'Scroll left',
                onPressed: Haptics.tapThen(() => _scroll(context, -1)),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right_rounded),
                tooltip: 'Scroll right',
                onPressed: Haptics.tapThen(() => _scroll(context, 1)),
              ),
            ],
            if (trailing case final build?) build(height),
          ],
        ),
      ),
    );
  }
}

/// Section header with a title and an optional "See all" action, used
/// above the top-song list on artist pages.
class SectionHeader extends StatelessWidget {
  /// Creates a section heading; [onSeeAll] adds the "See all" button when
  /// it is not null.
  const SectionHeader({
    super.key,
    required this.title,
    this.onSeeAll,
    this.trailing,
  });

  /// The section's text.
  final String title;

  /// Called by the "See all" button; no button is drawn without it.
  final VoidCallback? onSeeAll;

  /// Optional control after [onSeeAll], at the row's right edge (the
  /// artist page's Play all).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final trailing = this.trailing;

    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        if (onSeeAll != null)
          M3ETextButton(
            onPressed: Haptics.tapThen(onSeeAll),
            child: const Text('See all'),
          ),
        if (trailing != null) ...[
          if (onSeeAll != null) const SizedBox(width: spaceSm),
          trailing,
        ],
      ],
    );
  }
}

/// Horizontal rail of browsable items navigating to detail on tap.
/// Artists render as circular cards when [circular] is set.
class BrowseRail extends StatefulWidget {
  /// Creates a rail of [items]; [controller] lets the host drive the
  /// scroll instead of the rail owning one.
  const BrowseRail({
    super.key,
    required this.title,
    required this.items,
    required this.onOpen,
    this.circular = false,
    this.controller,
    this.trailing,
    this.fillWidth = false,
  });

  /// The rail's heading.
  final String title;

  /// What the rail shows, in order.
  final List<BrowseItem> items;

  /// Called with the item a card opens.
  final void Function(BrowseItem item) onOpen;

  /// Draws each card with circular art, for artists.
  final bool circular;

  /// The controller the rail scrolls, when the host owns it.
  final ScrollController? controller;

  /// The controls on the right of the heading, built for its height.
  final Widget Function(double height)? trailing;

  /// When true, card widths scale so a whole number of cards fits
  /// edge to edge, and the scroll arrows hide when everything fits.
  final bool fillWidth;

  @override
  State<BrowseRail> createState() => _BrowseRailState();
}

class _BrowseRailState extends State<BrowseRail> {
  ScrollController? _owned;

  ScrollController get _ctrl =>
      widget.controller ?? (_owned ??= ScrollController());

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    if (!widget.fillWidth) {
      final compact = isCompactLayout(context);

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RailHeader(
            title: widget.title,
            controller: _ctrl,
            trailing: widget.trailing,
          ),
          SizedBox(
            height: compact ? compactRailHeight : (widget.circular ? 210 : 300),
            child: SilkyListView.separated(
              controller: _ctrl,
              scrollSpeed: 1.5,
              silkyScrollDuration: const Duration(milliseconds: 700),
              animationCurve: Curves.easeOutQuart,
              scrollDirection: Axis.horizontal,
              // Same page gutter and cover-to-cover gap as the fill-width
              // rails, so a rail lines up with the section title above it.
              padding: EdgeInsets.zero,
              itemCount: widget.items.length,
              separatorBuilder: (_, _) =>
                  SizedBox(width: compact ? compactRailGap : 0),
              itemBuilder: (context, i) {
                final item = widget.items[i];

                return widget.circular
                    ? SimilarArtistCard(
                        item: item,
                        onTap: () => widget.onOpen(item),
                      )
                    : BrowseCard(
                        item: item,
                        onTap: () => widget.onOpen(item),
                        width: compact ? compactRailCardWidth : null,
                      );
              },
            ),
          ),
          SizedBox(height: compact ? 10 : 16),
        ],
      );
    }

    // Fill-width mode: scale cards so a whole number fits edge to edge,
    // and drop the scroll arrows when everything already fits.
    return LayoutBuilder(
      builder: (context, c) {
        const gap = compactRailGap;
        final compact = isCompactLayout(context);
        final count = (c.maxWidth / 220).round().clamp(3, 10);
        final cardW = compact
            ? compactRailCardWidth
            : (c.maxWidth - gap * (count - 1)) / count;
        final needsScroll = compact
            ? (widget.items.length * (cardW + gap) > c.maxWidth)
            : widget.items.length > count;
        final height = widget.circular
            ? (compact ? compactRailHeight : 210.0)
            : (compact ? compactRailHeight : 300.0);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RailHeader(
              title: widget.title,
              controller: _ctrl,
              trailing: widget.trailing,
              showArrows: !compact && needsScroll,
            ),
            SizedBox(
              height: height,
              child: SilkyListView.separated(
                controller: _ctrl,
                scrollDirection: Axis.horizontal,
                scrollSpeed: 1.5,
                silkyScrollDuration: const Duration(milliseconds: 700),
                animationCurve: Curves.easeOutQuart,
                padding: EdgeInsets.zero,
                itemCount: widget.items.length,
                separatorBuilder: (_, _) => const SizedBox(width: gap),
                itemBuilder: (context, i) {
                  final item = widget.items[i];
                  final card = widget.circular
                      ? SimilarArtistCard(
                          item: item,
                          onTap: () => widget.onOpen(item),
                        )
                      : BrowseCard(
                          item: item,
                          onTap: () => widget.onOpen(item),
                          width: cardW,
                        );

                  return SizedBox(width: cardW, child: card);
                },
              ),
            ),
            SizedBox(height: compact ? 10 : 16),
          ],
        );
      },
    );
  }

  @override
  void dispose() {
    _owned?.dispose();
    super.dispose();
  }
}

/// Stateful horizontal card rail owning its scroll controller (safe
/// under frequent rebuilds): titled header with arrows plus cards.
class CardRail extends StatefulWidget {
  /// Creates a rail of [itemCount] cards built by [itemBuilder].
  const CardRail({
    super.key,
    required this.title,
    this.trailing,
    this.height = 300,
    required this.itemCount,
    required this.itemBuilder,
  });

  /// The rail's heading.
  final String title;

  /// The controls on the right of the heading, built for its height.
  final Widget Function(double height)? trailing;

  /// Height of the card row, the cards themselves included.
  final double height;

  /// How many cards the rail holds.
  final int itemCount;

  /// Builds one card. `width` is the rail's card width for the current
  /// layout; pass it to the card so its artwork scales with it.
  final Widget Function(BuildContext context, int index, double width)
  itemBuilder;

  @override
  State<CardRail> createState() => _CardRailState();
}

class _CardRailState extends State<CardRail> {
  final ScrollController _ctrl = ScrollController();

  @override
  Widget build(BuildContext context) {
    // Phones use the shared compact metrics — one card width, one gap and
    // one rail height — so every home rail reads like the artist page
    // rails. Desktop keeps the large cover cards.
    final compact = isCompactLayout(context);
    final cardW = compact ? compactRailCardWidth : _desktopRailCardWidth;
    final height = compact ? compactRailHeight : widget.height;
    final gap = compact ? compactRailGap : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RailHeader(
          title: widget.title,
          controller: _ctrl,
          trailing: widget.trailing,
          showArrows: !compact,
        ),
        SizedBox(
          height: height,
          child: SilkyListView.separated(
            controller: _ctrl,
            scrollDirection: Axis.horizontal,
            scrollSpeed: 1.5,
            silkyScrollDuration: const Duration(milliseconds: 700),
            animationCurve: Curves.easeOutQuart,
            separatorBuilder: (_, _) => SizedBox(width: gap),
            itemCount: widget.itemCount,
            itemBuilder: (context, i) => SizedBox(
              width: cardW,
              child: widget.itemBuilder(context, i, cardW),
            ),
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }
}

/// Titled section laying its rows out in columns of roughly
/// [rowsPerColumn] rows each that scroll sideways, so the section stays
/// one screen tall however many items it holds. Column width follows the
/// viewport (wider rows, fewer columns per screen) and the header's
/// arrows page one viewport at a time. Renders nothing when [count] is
/// zero, and falls back to a plain vertical list when the incoming
/// width is unbounded.
class TrackColumns extends StatefulWidget {
  /// Creates the grid; [itemBuilder] is called once per row, index by
  /// index, the way a column lays them out.
  const TrackColumns({
    super.key,
    required this.title,
    required this.count,
    required this.itemBuilder,
    this.rowsPerColumn = 5,
    this.minColumnWidth = 460,
  });

  /// The heading above the columns.
  final String title;

  /// How many rows the grid holds.
  final int count;

  /// Builds the row a column index names.
  final Widget Function(BuildContext context, int index) itemBuilder;

  /// Rows stacked in each column before the next column starts.
  final int rowsPerColumn;

  /// Width below which the visible column count drops by one; also sets
  /// how many columns fill one screen (wider rows, fewer columns).
  final double minColumnWidth;

  @override
  State<TrackColumns> createState() => _TrackColumnsState();
}

class _TrackColumnsState extends State<TrackColumns> {
  final ScrollController _ctrl = ScrollController();

  @override
  Widget build(BuildContext context) {
    if (widget.count == 0) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RailHeader(title: widget.title, controller: _ctrl),
        LayoutBuilder(
          builder: (context, constraints) {
            if (!constraints.hasBoundedWidth) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < widget.count; i++)
                    widget.itemBuilder(context, i),
                ],
              );
            }
            final perScreen = (constraints.maxWidth / widget.minColumnWidth)
                .floor()
                .clamp(1, 6);
            const gap = 12.0;
            // Columns fill the viewport, so one arrow press steps a
            // whole screenful however many columns the section holds.
            final colWidth =
                (constraints.maxWidth - gap * (perScreen - 1)) / perScreen;
            final columns = (widget.count / widget.rowsPerColumn).ceil();

            return SilkySingleChildScrollView(
              controller: _ctrl,
              scrollSpeed: 1.5,
              silkyScrollDuration: const Duration(milliseconds: 700),
              animationCurve: Curves.easeOutQuart,
              scrollDirection: Axis.horizontal,
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var c = 0; c < columns; c++) ...[
                      if (c > 0) const SizedBox(width: gap),
                      SizedBox(
                        width: colWidth,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (
                              var i = c * widget.rowsPerColumn;
                              i < (c + 1) * widget.rowsPerColumn &&
                                  i < widget.count;
                              i++
                            )
                              widget.itemBuilder(context, i),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }
}

/// Centered error message with a retry button.
class ErrorBox extends StatelessWidget {
  /// Creates the box; [onRetry] runs when the button is pressed.
  const ErrorBox({super.key, required this.message, required this.onRetry});

  /// What went wrong, in the user's words.
  final String message;

  /// Called by the retry button.
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        // A Column takes the full height it is offered by default, so a
        // centred error in a full-page slot painted its text at the top of
        // the page instead of the middle of it.
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
          const SizedBox(height: 8),
          M3EFilledButton.icon(
            onPressed: Haptics.tapThen(onRetry),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}
