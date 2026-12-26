import 'package:flautima/app.dart';
import 'package:flautima/core/app_controller.dart';
import 'package:flautima/models/app_state.dart';
import 'package:flautima/services/keychain_service.dart';
import 'package:flautima/services/state_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory state store so widget tests never touch the real filesystem.
class _MemoryStore extends StateStore {
  _MemoryStore() : super(rootPath: '/tmp/flautima_widget_test');

  AppState _state = AppState();

  @override
  Future<AppState> load() async => _state;

  @override
  Future<void> save(AppState state) async {
    _state = state;
  }
}

void main() {
  testWidgets('first launch shows the onboarding wizard and advances to codebase selection',
      (tester) async {
    final controller = AppController(
      store: _MemoryStore(),
      keychain: InMemoryKeychain(),
    );
    await controller.initialize();

    await tester.pumpWidget(FlautimaApp(controller: controller));
    await tester.pump();

    expect(find.text('Welcome to Flautima'), findsOneWidget);
    expect(find.text('Get started'), findsOneWidget);

    // The default test surface is 800x600; scroll the CTA into view first.
    await tester.ensureVisible(find.text('Get started'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Get started'));
    await tester.pump();
    await tester.pump();

    expect(find.text('Choose your codebase'), findsOneWidget);
    expect(controller.state.onboardingStep, 'codebase');
  });
}
