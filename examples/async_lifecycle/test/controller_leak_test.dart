import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leak_tracker_flutter_testing/leak_tracker_flutter_testing.dart';

class _ProperlyDisposed extends StatefulWidget {
  const _ProperlyDisposed();

  @override
  State<_ProperlyDisposed> createState() => _ProperlyDisposedState();
}

class _ProperlyDisposedState extends State<_ProperlyDisposed> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<TextEditingValue>(
    valueListenable: _controller,
    builder: (context, value, _) => const SizedBox(),
  );
}

class _LeakyController extends StatefulWidget {
  const _LeakyController();

  @override
  State<_LeakyController> createState() => _LeakyControllerState();
}

class _LeakyControllerState extends State<_LeakyController> {
  final _controller = TextEditingController();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<TextEditingValue>(
    valueListenable: _controller,
    builder: (context, value, _) => const SizedBox(),
  );
}

void main() {
  LeakTesting.enable();
  LeakTesting.settings = LeakTesting.settings.withIgnoredAll();

  testWidgets(
    'properly disposed TextEditingController passes leak_tracker cleanly',
    experimentalLeakTesting: LeakTesting.settings.withTrackedAll(),
    (tester) async {
      await tester.pumpWidget(const _ProperlyDisposed());
      await tester.pumpWidget(const SizedBox.shrink());
      LeakTracking.declareNotDisposedObjectsAsLeaks();
      final leaks = await LeakTracking.collectLeaks();
      expect(
        leaks.notDisposed.where(
          (report) => report.type == 'TextEditingController',
        ),
        isEmpty,
      );
    },
  );

  testWidgets(
    'undisposed TextEditingController is caught at runtime by leak_tracker',
    experimentalLeakTesting: LeakTesting.settings.withTrackedAll(),
    (tester) async {
      await tester.pumpWidget(const _LeakyController());
      await tester.pumpWidget(const SizedBox.shrink());
      LeakTracking.declareNotDisposedObjectsAsLeaks();
      final leaks = await LeakTracking.collectLeaks();
      expect(
        leaks.notDisposed.any((report) => report.type == 'TextEditingController'),
        isTrue,
        reason: 'expected leak_tracker to detect the undisposed controller',
      );
    },
  );
}
