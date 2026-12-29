// YouTube / YouTube Music links for Android app links.
//
// A tapped https link to a video or a playlist is handed to the app by
// MainActivity. This turns that URI into the ID the player or the playlist
// page needs and decides what the link asks for. It is pure and testable:
// the platform only delivers strings, and the app decides what to do.

/// What a supported YouTube link asks for.
class YouTubeLink {
  /// Creates a link naming [videoId] and/or [playlistId].
  const YouTubeLink({this.videoId, this.playlistId});

  /// The video to play, when the link names one.
  final String? videoId;

  /// The playlist or album to open, when the link names one.
  final String? playlistId;
}

/// The hosts that carry YouTube and YouTube Music links.
const _youtubeHosts = <String>{
  'youtube.com',
  'www.youtube.com',
  'm.youtube.com',
  'music.youtube.com',
  'youtu.be',
  'www.youtu.be',
};

/// Parses a link the app might have been launched with.
///
/// Returns null for anything that is not a supported YouTube/YouTube Music
/// watch or playlist link, so an unsupported URL is ignored rather than
/// claimed by the app.
YouTubeLink? parseYouTubeLink(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null) return null;

  return parseYouTubeUri(uri);
}

/// [parseYouTubeLink] for an already-parsed [uri].
YouTubeLink? parseYouTubeUri(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'https' && scheme != 'http') return null;
  if (!_youtubeHosts.contains(uri.host.toLowerCase())) return null;

  // youtu.be/<id>, with an optional playlist.
  if (uri.host == 'youtu.be' || uri.host == 'www.youtu.be') {
    final segments = uri.pathSegments;
    if (segments.isEmpty) return null;
    final videoId = _cleanId(segments.first);
    if (videoId == null) return null;

    return YouTubeLink(
      videoId: videoId,
      playlistId: _cleanId(uri.queryParameters['list']),
    );
  }

  final query = uri.queryParameters;
  switch (uri.path) {
    case '/watch':
      final videoId = _cleanId(query['v']);
      final playlistId = _cleanId(query['list']);
      if (videoId == null && playlistId == null) return null;
      // A watch link without a video is a playlist in disguise.
      return YouTubeLink(videoId: videoId, playlistId: playlistId);
    case '/playlist':
      final playlistId = _cleanId(query['list']);
      if (playlistId == null) return null;

      return YouTubeLink(playlistId: playlistId);
    default:
      return null;
  }
}

/// Trims a URL parameter and rejects empty values. Ids are opaque; their
/// form is left to the response rather than guessed here.
String? _cleanId(String? value) {
  final id = value?.trim();
  if (id == null || id.isEmpty) return null;

  return id;
}

/// Turns a raw link into an action.
///
/// The callbacks are injected so the routing is testable without the
/// app state or a player. A link that names a video plays it; a
/// playlist-only link opens its page. A watch link that carries both
/// plays the video — the explicit [YouTubeLink.videoId] — and ignores the
/// list, which is the usual reading of a shared watch URL.
class YouTubeLinkHandler {
  /// Creates a handler that routes [onVideo] and [onPlaylist].
  YouTubeLinkHandler({required this.onVideo, required this.onPlaylist});

  /// Plays the video a link names.
  final Future<void> Function(String videoId) onVideo;

  /// Opens the playlist/album a link names.
  final void Function(String playlistId) onPlaylist;

  /// Handles [raw], returning once the action has been dispatched.
  ///
  /// Links that are not supported YouTube watch/playlist links are
  /// ignored; the caller keeps whatever it had.
  Future<void> handle(String raw) async {
    final link = parseYouTubeLink(raw);
    if (link == null) return;
    final videoId = link.videoId;
    if (videoId != null) {
      await onVideo(videoId);

      return;
    }
    final playlistId = link.playlistId;
    if (playlistId != null) onPlaylist(playlistId);
  }
}
