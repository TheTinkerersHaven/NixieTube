// What the Discord row says when the link is down.
//
// The client reports failures as exceptions, and a socket exception's own
// text is a wall of errno, addresses and paths — Discord being closed is
// the ordinary case, not a fault. So the row shows a sentence and the
// exception stays out of the UI.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/sys/discord.dart';

const _playing = PlayerState(playing: true);

/// The text the real client throws when no Discord client is running: the
/// IPC client wraps the socket error in a StateError.
String get _closedClientError =>
    'Bad state: no Discord IPC socket reachable: '
    '${const SocketException('Connection refused', osError: OSError('Connection refused', 111))}';

class _FailingRpc implements DiscordRpc {
  _FailingRpc(this.connectError);

  final Object connectError;

  @override
  bool get isConnected => false;

  @override
  Future<void> initialize(String appId) async {}

  @override
  Future<void> connect() async => throw connectError;

  @override
  Future<void> setActivity(DiscordActivity activity) async {}

  @override
  Future<void> clearActivity() async {}

  @override
  Future<void> disconnect() async {}
}

void main() {
  group('discordFailureStatus', () {
    test('a closed client reads as waiting, with no exception text', () {
      final status = discordFailureStatus(StateError(_closedClientError));

      expect(status, discordNotRunningStatus);
      for (final noise in ['exception', 'errno', 'bad state', '/run/']) {
        expect(status.toLowerCase(), isNot(contains(noise)), reason: noise);
      }
    });

    test('the other shapes of "no client there" read the same', () {
      // Socket.connect on a missing path, and the windows named pipe.
      expect(
        discordFailureStatus(
          const SocketException('No such file or directory'),
        ),
        discordNotRunningStatus,
      );
      expect(
        discordFailureStatus(Exception('Discord is not running')),
        discordNotRunningStatus,
      );
      expect(
        discordFailureStatus(
          const SocketException(
            'Connection refused',
            osError: OSError('Connection refused', 111),
          ),
        ),
        discordNotRunningStatus,
      );
    });

    test('a silent client is told apart from an absent one', () {
      expect(
        discordFailureStatus(TimeoutException('no READY from Discord')),
        'Discord app not answering',
      );
    });

    test('a refused application id says so, without the frame', () {
      expect(
        discordFailureStatus(StateError('Invalid Client ID')),
        'Discord refused the app id',
      );
    });

    test('anything else is a plain not-connected', () {
      expect(
        discordFailureStatus(StateError('discord-ipc-0: handshake rejected')),
        'Not connected',
      );
    });
  });

  group('DiscordPresence status', () {
    test('Discord being closed never shows the exception', () async {
      // The whole user-facing bug: the row read
      // "Status: idle: Bad state: no Discord IPC socket reachable:
      // SocketException: Connection refused (OS Error: ... errno = 111)".
      final discord = DiscordPresence(
        enabled: true,
        rpc: _FailingRpc(StateError(_closedClientError)),
        retryInterval: const Duration(milliseconds: 20),
        reconnectInterval: const Duration(milliseconds: 20),
      );
      addTearDown(discord.dispose);

      await discord.update(_playing);
      expect(discord.status, discordNotRunningStatus);

      // A later attempt says the same thing, not a new wall of text.
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(discord.status, discordNotRunningStatus);
    });
  });
}
