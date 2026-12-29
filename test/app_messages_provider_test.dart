// The message controller as a notifier: a new message and a dismissal are
// state changes a watcher sees, and the controller needs an override like
// any other app provider.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/ui/state/app_messages.dart';

ProviderContainer _container({bool override = true}) {
  final container = ProviderContainer(
    overrides: [
      if (override) appMessagesProvider.overrideWith(AppMessages.new),
    ],
  );
  addTearDown(container.dispose);

  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('show puts the message on screen and up', () {
    final container = _container();
    final controller = container.read(appMessagesProvider.notifier);

    controller.show(const AppMessage('first'));

    final state = container.read(appMessagesProvider);
    expect(state.message?.text, 'first');
    expect(state.visible, isTrue);
  });

  test('a second message replaces the first and brings the bar back up', () {
    final container = _container();
    final controller = container.read(appMessagesProvider.notifier);

    controller.show(const AppMessage('first'));
    controller.show(const AppMessage('second'));

    final state = container.read(appMessagesProvider);
    expect(state.message?.text, 'second');
    expect(state.visible, isTrue);
  });

  test('dismiss starts the way out but keeps the message until it lands', () {
    final container = _container();
    final controller = container.read(appMessagesProvider.notifier);
    controller.show(const AppMessage('first'));

    controller.dismiss();

    final state = container.read(appMessagesProvider);
    // The spring is playing: the bar is down but the message is still the
    // one the host animates out with.
    expect(state.visible, isFalse);
    expect(state.message?.text, 'first');
  });

  test('runAction runs the action and starts the way out', () {
    final container = _container();
    final controller = container.read(appMessagesProvider.notifier);
    var ran = false;
    controller.show(
      AppMessage('retry', actionLabel: 'Retry', onAction: () => ran = true),
    );

    controller.runAction();

    expect(ran, isTrue);
    expect(container.read(appMessagesProvider).visible, isFalse);
  });

  test('the bar is down with no message', () {
    final container = _container();

    final state = container.read(appMessagesProvider);

    expect(state.message, isNull);
    expect(state.visible, isFalse);
  });

  test('reading it without an override fails loudly', () {
    final container = _container(override: false);
    addTearDown(container.dispose);

    expect(
      () => container.read(appMessagesProvider),
      throwsA(
        predicate(
          (error) => error.toString().contains('must be overridden'),
        ),
      ),
    );
  });
}
