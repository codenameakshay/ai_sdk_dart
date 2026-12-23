import 'package:material_ui/material_ui.dart';

import 'demo.dart';
import 'trips.dart';

/// The saved trips, the model and the theme: a rail on a wide window, a drawer
/// on a phone.
class TripRail extends StatelessWidget {
  const TripRail({
    super.key,
    required this.trips,
    required this.onDelete,
    required this.onToggleTheme,
    this.onDone,
  });

  final Trips trips;
  final ValueChanged<Trip> onDelete;
  final ValueChanged<bool> onToggleTheme;

  /// Closes the drawer.
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    final saved = trips.saved;
    final footer = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Semantics(
                container: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    Text('Model', style: theme.textTheme.labelMedium),
                    SegmentedButton<TripModel>(
                      showSelectedIcon: false,
                      style: SegmentedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                      ),
                      segments: [
                        for (final model in TripModel.values)
                          ButtonSegment(
                            value: model,
                            label: Text(
                              model.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      selected: {trips.current.model},
                      onSelectionChanged: (models) =>
                          trips.useModel(models.single),
                    ),
                  ],
                ),
              ),
              if (trips.current.isRecorded)
                Text(
                  'Changing the model starts a new trip.',
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
              // Not a SwitchListTile: it reports too small a height with large
              // text, and the footer is laid out by that height.
              MergeSemantics(
                child: InkWell(
                  excludeFromSemantics: true,
                  onTap: () =>
                      onToggleTheme(theme.brightness != Brightness.dark),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Dark mode',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                      Switch(
                        value: theme.brightness == Brightness.dark,
                        onChanged: onToggleTheme,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
    return Material(
      color: scheme.surfaceContainerLow,
      child: SafeArea(
        right: false,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 12, 14),
                    child: Semantics(
                      header: true,
                      child: Text(
                        'Weekender',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.4,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        alignment: AlignmentDirectional.centerStart,
                        minimumSize: const Size.fromHeight(44),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        side: BorderSide(color: scheme.outlineVariant),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      icon: const Icon(Icons.add_rounded, size: 20),
                      label: const Text('New trip'),
                      onPressed: () {
                        trips.startNew();
                        onDone?.call();
                      },
                    ),
                  ),
                ],
              ),
            ),
            if (saved.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                  child: Text(
                    trips.storage.keepsTrips
                        ? 'Your trips are saved here, on this device.'
                        : 'Your trips stay here until you close the app.',
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                sliver: SliverList.builder(
                  itemCount: saved.length,
                  itemBuilder: (context, index) {
                    final trip = saved[index];
                    return _TripTile(
                      key: ValueKey(trip.id),
                      trip: trip,
                      selected: trip.id == trips.current.id,
                      onOpen: () {
                        trips.open(trip);
                        onDone?.call();
                      },
                      onDelete: () {
                        onDelete(trip);
                        // Undo shows below the drawer.
                        onDone?.call();
                      },
                    );
                  },
                ),
              ),
            SliverFillRemaining(
              hasScrollBody: false,
              child: Align(alignment: Alignment.bottomCenter, child: footer),
            ),
          ],
        ),
      ),
    );
  }
}

class _TripTile extends StatelessWidget {
  const _TripTile({
    super.key,
    required this.trip,
    required this.selected,
    required this.onOpen,
    required this.onDelete,
  });

  final Trip trip;
  final bool selected;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final local = trip.updatedAt.toLocal();
    final strings = MaterialLocalizations.of(context);
    final when = DateUtils.isSameDay(local, DateTime.now())
        ? TimeOfDay.fromDateTime(local).format(context)
        : strings.formatShortMonthDay(local);
    return ListTile(
      dense: true,
      selected: selected,
      selectedTileColor: scheme.primaryContainer,
      selectedColor: scheme.onPrimaryContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      contentPadding: const EdgeInsetsDirectional.only(start: 12, end: 4),
      title: Text(trip.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text('${trip.model.label} · $when'),
      onTap: onOpen,
      trailing: IconButton(
        tooltip: 'Delete ${trip.title}',
        icon: const Icon(Icons.close_rounded, size: 18),
        onPressed: onDelete,
      ),
    );
  }
}
