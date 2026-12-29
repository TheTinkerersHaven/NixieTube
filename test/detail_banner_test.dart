// Tests for the artist hero banner loading state: while the banner
// bytes resolve, a shimmer bone fills the hero box (mirroring
// ArtworkImage) instead of a flat box, so the image never pops in.

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/screens/artist_playlist_detail_screen.dart';
import 'package:nixietube/ui/state/artist_playlist_providers.dart';
import 'package:skeletonizer/skeletonizer.dart';

import 'fakes.dart';

const _item = BrowseItem(
  title: 'Test Artist',
  subtitle: 'Artist',
  browseId: 'UCtest',
  thumbnails: [],
);

void main() {
  testWidgets('hero banner bones while loading', (tester) async {
    final tube = InnerTube();
    final state = await bootAppState(tube: tube);
    // Unreachable host: the download refuses fast, so the bone is
    // observable on the first pump and the settle completes.
    const artist = ArtistDetail(
      name: 'Test Artist',
      description: '',
      thumbnails: [Thumbnail('http://127.0.0.1:9/banner.jpg')],
      topSongs: [],
      albums: [],
    );
    final repository = ArtistDetailRepository(
      tube: tube,
      loader: (_, _) async => artist,
    );
    await tester.pumpWidget(
      detailPageHost(
        state: state,
        tube: tube,
        artistRepository: repository,
        child: const ArtistPlaylistDetailScreen(item: _item),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byWidgetPredicate((w) => w is Bone), findsOneWidget);
    // No settle: the assertion targets the loading state itself, and
    // the refused download resolves on real (not fake) time.
  });
}
