import 'dart:convert';
import 'dart:io';

import 'package:flutter_rails_audit/src/audit_file.dart';
import 'package:flutter_rails_audit/src/cli.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('action readability rules', () {
    test('action-error-ladder flags repeated typed catch ladders and ignores single mapper', () {
      const bad = '''
class OrdersViewModel extends ChangeNotifier {
  Future<void> create() async {
    try {
      await api.create();
    } on DioException catch (_) {
      error = 'net';
    } on FormatException catch (_) {
      error = 'fmt';
    }
  }
  Future<void> remove() async {
    try {
      await api.remove();
    } on DioException catch (_) {
      error = 'net';
    } on FormatException catch (_) {
      error = 'fmt';
    }
  }
}
''';
      final badAudit = auditSource('lib/orders_vm.dart', bad);
      expect(
        badAudit.findings.where((f) => f.rule == 'action-error-ladder'),
        hasLength(1),
      );

      const good = '''
class OrdersViewModel extends ChangeNotifier {
  Future<void> _guard(Future<void> Function() run) async {
    try {
      await run();
    } on DioException catch (_) {
      error = 'net';
    } on FormatException catch (_) {
      error = 'fmt';
    }
  }
  Future<void> create() => _guard(() => api.create());
}
''';
      final goodAudit = auditSource('lib/orders_vm.dart', good);
      expect(
        goodAudit.findings.where((f) => f.rule == 'action-error-ladder'),
        isEmpty,
      );
    });

    test('action-multiple-try flags multiple try blocks in one action and ignores single try', () {
      const src = '''
class ProfileController extends ChangeNotifier {
  Future<void> save() async {
    try {
      await stepOne();
    } catch (_) {}
    try {
      await stepTwo();
    } catch (_) {}
  }
  Future<void> load() async {
    try {
      await fetch();
    } catch (_) {}
  }
}
''';
      final audit = auditSource('lib/profile_controller.dart', src);
      final hits = audit.findings
          .where((f) => f.rule == 'action-multiple-try')
          .toList();
      expect(hits, hasLength(1));
      expect(hits.single.priority, 'P3');
    });

    test('compound-guard flags 5+ || checks across multiple fields and ignores small or single-field checks', () {
      const src = '''
class FormViewModel extends ChangeNotifier {
  String? submit(String name, String email, String phone, String city, String zip) {
    if (name.isEmpty || email.isEmpty || phone.isEmpty || city.isEmpty || zip.isEmpty) {
      return 'invalid';
    }
    if (name.isEmpty || name.length < 2 || name.length > 50 || name == 'a' || name == 'b') {
      return 'bad name';
    }
    if (name.isEmpty || email.isEmpty) {
      return 'missing';
    }
    return null;
  }
}
''';
      final audit = auditSource('lib/form_vm.dart', src);
      final hits = audit.findings
          .where((f) => f.rule == 'compound-guard')
          .toList();
      expect(hits, hasLength(1));
      expect(hits.single.priority, 'P3');
    });
  });

  group('trace command', () {
    test(
      'flags PINBALL_INDIRECTION across 4 files and accepts flat 2-file flow',
      () async {
        final root = await Directory.systemTemp.createTemp('rails_trace_');
        addTearDown(() => root.delete(recursive: true));

        Future<void> put(String rel, String body) async {
          final f = File(p.join(root.path, rel));
          await f.create(recursive: true);
          await f.writeAsString(body);
        }

        await put('lib/tasks_screen.dart', '''
class TasksScreen extends StatelessWidget {
  void onSave() => saveTask();
}
void saveTask() {}
''');
        await put('lib/orders_screen.dart', '''
class OrdersScreen extends StatelessWidget {
  void onSubmit() => vm.submitOrder();
}
''');
        await put('lib/orders_vm.dart', '''
class OrdersViewModel {
  void submitOrder() => useCase.executeOrder();
}
''');
        await put('lib/orders_usecase.dart', '''
class SubmitOrderUseCase {
  void executeOrder() => repo.persistOrder();
}
''');
        await put('lib/orders_repo.dart', '''
class OrdersRepository {
  void persistOrder() {}
}
''');

        final out = StringBuffer();
        final err = StringBuffer();
        final code = await runCli(
          ['trace', '--root', root.path, '--max-hops', '2', '--format', 'json'],
          out: out,
          err: err,
        );
        expect(code, 0, reason: err.toString());
        final doc = jsonDecode(out.toString()) as Map<String, Object?>;
        expect(doc['pinballCount'], 1);
        final entries = (doc['entries'] as List<Object?>)
            .cast<Map<String, Object?>>();
        final pinball = entries.singleWhere(
          (e) => (e['flags'] as List<Object?>).contains('PINBALL_INDIRECTION'),
        );
        expect(pinball['label'], 'OrdersScreen.onSubmit');
        expect((pinball['filesTouched'] as List<Object?>).length, 4);
      },
    );
  });
}
