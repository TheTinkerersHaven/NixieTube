// The listener that hands platform links to the router after a frame.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/sys/youtube_link.dart';
import 'package:nixietube/ui/deep_link_listener.dart';

void main() {
  testWidgets('delivers video and playlist links in order', (tester) async {
    final controller = StreamController<String>();
    addTearDown(controller.close);
    final calls = <String>[];
    final handler = YouTubeLinkHandler(
      onVideo: (id) async => calls.add('video:$id'),
      onPlaylist: (id) {
        calls.add('playlist:$id');
      },
    );

    await tester.pumpWidget(
      DeepLinkListener(
        links: controller.stream,
        handler: handler,
        child: const SizedBox.shrink(),
      ),
    );
    await tester.pump();

    controller.add('https://music.youtube.com/watch?v=dQw4w9WgXcQ');
    controller.add('https://music.youtube.com/playlist?list=PL1');
    await tester.pumpAndSettle();

    expect(calls, ['video:dQw4w9WgXcQ', 'playlist:PL1']);
  });

  testWidgets('ignores a non-YouTube link and keeps going', (tester) async {
    final controller = StreamController<String>();
    addTearDown(controller.close);
    final calls = <String>[];
    final handler = YouTubeLinkHandler(
      onVideo: (id) async => calls.add('video:$id'),
      onPlaylist: (id) => calls.add('playlist:$id'),
    );

    await tester.pumpWidget(
      DeepLinkListener(
        links: controller.stream,
        handler: handler,
        child: const SizedBox.shrink(),
      ),
    );
    await tester.pump();

    controller.add('https://example.com/watch?v=dQw4w9WgXcQ');
    controller.add('https://music.youtube.com/watch?v=dQw4w9WgXcQ');
    await tester.pumpAndSettle();

    expect(calls, ['video:dQw4w9WgXcQ']);
  });
}
