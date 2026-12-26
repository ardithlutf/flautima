import 'dart:io';

import 'package:flautima/app.dart';
import 'package:flautima/core/app_controller.dart';
import 'package:flautima/core/app_paths.dart';
import 'package:flautima/models/app_state.dart';
import 'package:flautima/models/environment_profile.dart';
import 'package:flautima/services/keychain_service.dart';
import 'package:flautima/services/project_detector.dart';
import 'package:flautima/services/skill_export_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('flautima_skill_');
    AppPaths.homeOverride = temp.path;
  });

  tearDown(() {
    AppPaths.homeOverride = null;
    temp.deleteSync(recursive: true);
  });

  testWidgets('the intro downloads the skill without overwriting a file', (tester) async {
    final downloads = '${temp.path}/Downloads';
    Directory(downloads).createSync();
    File('$downloads/${SkillExportService.fileName}').writeAsStringSync('my own notes');

    final controller = AppController(keychain: InMemoryKeychain())
      ..state = AppState()
      ..ready = true;
    addTearDown(controller.dispose);
    await tester.pumpWidget(FlautimaApp(controller: controller));

    final button = find.text('Download setup skill (.md)');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(button);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    expect(find.textContaining('Saved to ~/Downloads/flautima-project-setup-2.md'), findsOneWidget);
    expect(File('$downloads/${SkillExportService.fileName}').readAsStringSync(), 'my own notes');
    expect(
      File('$downloads/flautima-project-setup-2.md').readAsStringSync(),
      File(SkillExportService.assetPath).readAsStringSync(),
    );
  });

  // The skill tells agents how to write a project; detection must read exactly that.
  test('the examples in the skill are detected', () async {
    final skill = File(SkillExportService.assetPath).readAsStringSync();
    List<String> blocks(String language) => RegExp('```$language\\n(.*?)```', dotAll: true)
        .allMatches(skill)
        .map((m) => m.group(1)!)
        .toList();
    void write(String path, String content) => File('${temp.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(content);

    write('android/app/build.gradle.kts', blocks('kotlin').join('\n'));
    write('lib/main.dart', blocks('dart').single);
    write('config/staging.json', blocks('json').single);
    final found = await ProjectDetector.detect(temp.path);

    expect(found.androidFlavors, {
      'development': 'com.company.app.dev',
      'staging': 'com.company.app.staging',
      'production': 'com.company.app',
    });
    expect(found.selectorValues['APP_ENV'], {'development', 'staging', 'production'});
    final staging = found.apply(
      EnvironmentProfile.defaults().firstWhere((e) => e.id == 'staging'),
    );
    expect(staging.flavor, 'staging');
    expect(staging.dartDefineFile, 'config/staging.json');
  });
}
