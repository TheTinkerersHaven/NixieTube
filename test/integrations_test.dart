// Tests for the MPRIS + Discord pure builders: loop mapping, track
// paths, metadata shape, artwork rules, and presence fields.

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/mpris.dart';

const _track = Track(
  videoId: 'dQw4w9WgXcQ',
  title: 'Song Title That Is Not Too Long',
  artists: [ArtistRef('Some Artist')],
  album: AlbumRef('Some Album'),
  durationSec: 200,
  thumbnails: [Thumbnail('https://lh3.googleusercontent.com/x=w60-h60-l90-rj')],
);

/// The track's length, as the seconds a `Track` carries, the milliseconds a
/// `PlayerState` carries and the microseconds MPRIS wants.
const _trackDurationSec = 200;
const _durationMs = 200000;
const _lengthUs = 200000000;

/// How far into the track the fixture's playhead sits.
const _positionMs = 30000;

/// A string well past the Discord field cap, so the builder has to cut it.
const _overlongChars = 200;

/// Discord's cap on a presence field, in characters.
const _discordFieldCap = 128;

PlayerState _state({bool playing = true}) => PlayerState(
  current: _track,
  playing: playing,
  positionMs: _positionMs,
  durationMs: _durationMs,
  queue: const [_track],
  index: 0,
);

void main() {
  group('loop status', () {
    test('round-trips repeat modes', () {
      expect(loopStatusOf(RepeatMode.off), 'None');
      expect(loopStatusOf(RepeatMode.one), 'Track');
      expect(loopStatusOf(RepeatMode.all), 'Playlist');
      expect(repeatOfLoopStatus('Track'), RepeatMode.one);
      expect(repeatOfLoopStatus('Playlist'), RepeatMode.all);
      expect(repeatOfLoopStatus('None'), RepeatMode.off);
      expect(repeatOfLoopStatus('bogus'), RepeatMode.off);
    });
  });

  group('track paths', () {
    test('hex-encodes the video id', () {
      final path = trackObjectPath('AB');
      expect(path, '/nixietube/track/4142');
      expect(path.startsWith('/nixietube/track/'), isTrue);
    });
  });

  group('metadata', () {
    test('shapes the MPRIS dict', () {
      final meta = mprisMetadata(_track, _lengthUs, 'file:///x.png');
      T typed<T extends DBusValue>(String key) {
        final value = meta[key] ?? fail('$key should be in the dict');

        return value as T;
      }

      expect(
        typed<DBusObjectPath>('mpris:trackid').value,
        trackObjectPath('dQw4w9WgXcQ'),
      );
      expect(typed<DBusInt64>('mpris:length').value, _lengthUs);
      expect(
        typed<DBusString>('xesam:title').value,
        'Song Title That Is Not Too Long',
      );
      expect(typed<DBusArray>('xesam:artist').children.length, 1);
      expect(typed<DBusString>('xesam:album').value, 'Some Album');
      expect(typed<DBusString>('mpris:artUrl').value, 'file:///x.png');
      expect(
        typed<DBusString>('xesam:url').value,
        'https://music.youtube.com/watch?v=dQw4w9WgXcQ',
      );
    });

    test('playback status mapping', () {
      expect(playbackStatusOf(_state()), 'Playing');
      expect(playbackStatusOf(_state(playing: false)), 'Paused');
      expect(playbackStatusOf(const PlayerState(stopped: true)), 'Stopped');
      expect(playbackStatusOf(const PlayerState()), 'Stopped');
    });
  });

  group('discord artwork', () {
    test('any googleusercontent artwork is squared up', () {
      expect(
        discordArtwork('https://lh3.googleusercontent.com/a=w60-h60-l90-rj'),
        'https://lh3.googleusercontent.com/a=w540-h540-l90-rj',
      );
      // Non-square (4:3 / 16:9) video thumbnails are center-cropped to square
      expect(
        discordArtwork('https://lh3.googleusercontent.com/a=w480-h360'),
        'https://lh3.googleusercontent.com/a=w540-h540-l90-rj',
      );
      expect(
        discordArtwork('https://i.ytimg.com/vi/x/hqdefault.jpg'),
        'https://i.ytimg.com/vi/x/hqdefault.jpg',
      );
      expect(discordArtwork(null), isNull);
    });
  });

  group('presence activity', () {
    test('playing presence fields', () {
      final activity =
          presenceActivity(_state(), DiscordStatusText.song) ??
          fail('expected an activity');
      expect(activity.name, 'Song Title That Is Not Too Long');
      expect(activity.details, 'Song Title That Is Not Too Long');
      expect(activity.state, 'Some Artist');
      expect(activity.type, DiscordActivityType.listening);
      final timestamps = activity.timestamps ?? fail('expected timestamps');
      final start = timestamps.start ?? fail('expected a start');
      final end = timestamps.end ?? fail('expected an end');
      expect(end - start, _trackDurationSec);
      expect(activity.assets?.largeText, 'Some Album');
      expect(
        activity.assets?.largeImage,
        'https://lh3.googleusercontent.com/x=w540-h540-l90-rj',
      );
      expect(activity.buttons.single.label, 'Listen on YouTube Music');
      expect(
        activity.buttons.single.url,
        'https://music.youtube.com/watch?v=dQw4w9WgXcQ',
      );
    });

    test('paused state prefixes the secondary credit', () {
      final activity =
          presenceActivity(_state(playing: false), DiscordStatusText.song) ??
          fail('expected an activity');
      expect(activity.state, '⏸ Some Artist');
      final timestamps = activity.timestamps ?? fail('expected timestamps');
      expect(timestamps.end, isNull);
    });

    test('no track yields no activity', () {
      expect(presenceActivity(const PlayerState()), isNull);
    });

    test('details truncate at 128 chars', () {
      final long = Track(
        videoId: 'v',
        title: 'x' * _overlongChars,
        artists: const [ArtistRef('A')],
      );
      final activity =
          presenceActivity(
            PlayerState(current: long, playing: true),
            DiscordStatusText.song,
          ) ??
          fail('expected an activity');
      expect(activity.name?.length, _discordFieldCap);
      expect(activity.details?.length, _discordFieldCap);
    });

    test('the picked mode becomes the status line', () {
      // The status line is the activity's `name`. Left unset, Discord
      // substitutes the application name, which is why omitting it made
      // every mode read as "NixieTube" (verified on the live client).
      final app = presenceActivity(_state()) ?? fail('expected an activity');
      expect(app.name, 'NixieTube');
      expect(app.details, 'Song Title That Is Not Too Long');
      expect(app.state, 'Some Artist');

      final song =
          presenceActivity(_state(), DiscordStatusText.song) ??
          fail('expected an activity');
      expect(song.name, 'Song Title That Is Not Too Long');
      expect(song.state, 'Some Artist');

      final artist =
          presenceActivity(_state(), DiscordStatusText.artists) ??
          fail('expected an activity');
      expect(artist.name, 'Some Artist');

      final album =
          presenceActivity(_state(), DiscordStatusText.album) ??
          fail('expected an activity');
      expect(album.name, 'Some Album');

      // Every mode keeps the song and artist underneath, so the card is
      // useful whatever the user picks.
      for (final mode in DiscordStatusText.values) {
        final activity =
            presenceActivity(_state(), mode) ?? fail('expected an activity');
        expect(activity.details, 'Song Title That Is Not Too Long');
        expect(activity.state, 'Some Artist');
        expect(activity.name, isNotNull, reason: mode.name);
      }
    });

    test('every status line stays under the 128-char cap', () {
      final long = Track(
        videoId: 'v',
        title: 't' * _overlongChars,
        artists: [ArtistRef('a' * _overlongChars)],
        album: AlbumRef('b' * _overlongChars),
      );
      final s = PlayerState(current: long, playing: true);
      for (final mode in DiscordStatusText.values) {
        final activity =
            presenceActivity(s, mode) ?? fail('expected an activity');
        expect(activity.name?.length, lessThanOrEqualTo(_discordFieldCap));
        expect(activity.details?.length, lessThanOrEqualTo(_discordFieldCap));
        expect(activity.state?.length, lessThanOrEqualTo(_discordFieldCap));
      }
    });

    test('app mode is the default when no mode is given', () {
      final activity =
          presenceActivity(_state()) ?? fail('expected an activity');
      expect(activity.name, 'NixieTube');
    });
  });

  group('status text keys', () {
    test('round-trips', () {
      expect(discordStatusTextFromKey('song'), DiscordStatusText.song);
      expect(discordStatusTextFromKey('artists'), DiscordStatusText.artists);
      expect(discordStatusTextFromKey('album'), DiscordStatusText.album);
      expect(discordStatusTextFromKey('app'), DiscordStatusText.app);
      expect(discordStatusTextFromKey('bogus'), DiscordStatusText.app);
      for (final mode in DiscordStatusText.values) {
        expect(discordStatusTextFromKey(discordStatusTextKey(mode)), mode);
      }
    });

    test('every mode has a settings label', () {
      expect(DiscordStatusText.values.map(discordStatusTextLabel), [
        'App Name',
        'Song Title',
        'Song Artist',
        'Song Album',
      ]);
    });
  });
}
