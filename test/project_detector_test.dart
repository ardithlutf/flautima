import 'dart:io';

import 'package:flautima/models/environment_profile.dart';
import 'package:flautima/services/project_detector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temp;

  setUp(() async => temp = await Directory.systemTemp.createTemp('flautima_detect_'));
  tearDown(() async => temp.delete(recursive: true));

  void write(String path, String content) {
    File('${temp.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  EnvironmentProfile env(String id) =>
      EnvironmentProfile.defaults().firstWhere((e) => e.id == id);

  group('parseGradle', () {
    test('Kotlin flavors with override, suffix and release suffix', () {
      final result = ProjectDetector.parseGradle('''
android {
  namespace = "com.acme.code"
  defaultConfig {
    // applicationId = "com.acme.commented"
    applicationId = "com.acme.app"
  }
  flavorDimensions += "env"
  productFlavors {
    create("development") {
      dimension = "env"
      applicationIdSuffix = ".dev"
      resValue("string", "url", "https://dev.acme.com")
    }
    create("staging") { applicationId = "com.acme.stg" }
    val production by creating { dimension = "env" }
  }
}
''');
      expect(result.id, 'com.acme.app');
      expect(result.flavors, {
        'development': 'com.acme.app.dev',
        'staging': 'com.acme.stg',
        'production': 'com.acme.app',
      });
    });

    test('Groovy syntax', () {
      final result = ProjectDetector.parseGradle('''
android {
  defaultConfig { applicationId 'com.acme.app' }
  buildTypes { release { applicationIdSuffix ".store" } }
  productFlavors {
    dev { applicationIdSuffix ".dev" }
  }
}
''');
      expect(result.id, 'com.acme.app.store');
      expect(result.flavors, {'dev': 'com.acme.app.dev.store'});
    });

    test('namespace is used only when there is no applicationId at all', () {
      expect(ProjectDetector.parseGradle('android { namespace = "com.acme.ns" }').id, 'com.acme.ns');
      final variable = ProjectDetector.parseGradle(
          'android { namespace = "com.acme.ns"\n defaultConfig { applicationId = appId } }');
      expect(variable.id, isNull);
    });
  });

  test('reads iOS ids from the app target only, per flavor, through xcconfig', () async {
    String config(String id, String name, String settings, [String base = '']) => '''
		$id /* $name */ = {
			isa = XCBuildConfiguration;
			$base
			buildSettings = {
				$settings
			};
			name = "$name";
		};
''';
    write('ios/Flutter/Staging.xcconfig', 'ID_BASE = com.acme.app // base\n');
    write('ios/Runner.xcodeproj/project.pbxproj', '''
{
	objects = {
		F1 /* Staging.xcconfig */ = {isa = PBXFileReference; path = Flutter/Staging.xcconfig; };
		T1 /* RunnerTests */ = {
			isa = PBXNativeTarget;
			buildConfigurationList = L2;
			name = RunnerTests;
			productType = "com.apple.product-type.bundle.unit-test";
		};
		T2 /* Runner */ = {
			isa = PBXNativeTarget;
			buildConfigurationList = L1;
			name = Runner;
			productType = "com.apple.product-type.application";
		};
${config('C1', 'Release', 'PRODUCT_BUNDLE_IDENTIFIER = com.acme.app;')}
${config('C2', 'Release-staging', r'PRODUCT_BUNDLE_IDENTIFIER = "$(ID_BASE).stg";', 'baseConfigurationReference = F1 /* Staging.xcconfig */;')}
${config('C3', 'Release', 'PRODUCT_BUNDLE_IDENTIFIER = com.acme.app.RunnerTests;')}
		L1 = {
			isa = XCConfigurationList;
			buildConfigurations = (
				C1 /* Release */,
				C2 /* Release-staging */,
			);
		};
		L2 = {
			isa = XCConfigurationList;
			buildConfigurations = (
				C3 /* Release */,
			);
		};
	};
}
''');
    final found = await ProjectDetector.detect(temp.path);
    expect(found.iosId, 'com.acme.app');
    expect(found.iosIdFor('staging'), 'com.acme.app.stg');
    expect(found.iosIdFor('missing'), isNull);
  });

  test('a project without flavors gives every environment the same id', () async {
    write('android/app/build.gradle.kts', 'android { defaultConfig { applicationId = "com.acme.app" } }');
    write('lib/main.dart', '');
    final found = await ProjectDetector.detect(temp.path);
    expect(found.apply(env('staging')).androidPackageName, 'com.acme.app');
    expect(found.apply(env('production')).androidPackageName, 'com.acme.app');
  });

  test('reads compile-time keys from lib and local packages', () async {
    write('lib/main.dart', "const a = String.fromEnvironment(\n  'APP_ENV', defaultValue: 'x');");
    write('packages/core/lib/flags.dart', 'const b = bool.fromEnvironment("FLAG");');
    final found = await ProjectDetector.detect(temp.path);
    expect(found.defineKeys, {'APP_ENV', 'FLAG'});
  });

  group('findDefineFile', () {
    String? find(String id, [Set<String> keys = const {'APP_ENV'}]) =>
        ProjectDetector.findDefineFile(temp.path, env(id), keys);

    test('prefers the environment-named file over a shared one', () {
      write('.env', 'APP_ENV=x\n');
      write('.env.staging', 'APP_ENV=staging\n');
      write('config/prod.json', '{"APP_ENV": "production"}');
      expect(find('staging'), '.env.staging');
      expect(find('production'), 'config/prod.json');
      expect(find('development'), '.env');
    });

    test('ignores tooling secrets, examples and service accounts', () {
      write('.env', 'FIREBASE_SERVICE_ACCOUNT_JSON_PATH=/x.json\n');
      write('.env.example', 'APP_ENV=staging\n');
      write('config/production.json', '{"APP_ENV": "p", "private_key": "k"}');
      expect(find('staging'), isNull);
      expect(find('production'), isNull);
    });

    test('without keys in code only config folders count', () {
      write('.env.staging', 'TOKEN=1\n');
      expect(find('staging', const {}), isNull);
      write('config/staging.json', '{"API": "x"}');
      expect(find('staging', const {}), 'config/staging.json');
    });
  });

  test('apply fits flavor, target and APP_ENV to a project without flavors', () async {
    write('android/app/build.gradle.kts', 'android { defaultConfig { applicationId = "com.acme.app" } }');
    write('lib/main.dart', "const e = String.fromEnvironment('APP_ENV');\n"
        "const f = bool.fromEnvironment('FORCE');");
    write('lib/config.dart', """
void configure(String value) {
  switch (value) {
    case 'staging-local':
    case 'staging':
    case 'production':
      return;
    default:
      throw ArgumentError.value(value, 'APP_ENV');
  }
}
""");
    final found = await ProjectDetector.detect(temp.path);
    expect(found.stringKeys, {'APP_ENV'});

    final staging = found.apply(env('staging'));
    expect(staging.flavor, '');
    expect(staging.target, '');
    expect(staging.dartDefines, {'APP_ENV': 'staging'});
    // The code has no 'development' case, so nothing is invented.
    expect(found.apply(env('development')).dartDefines, isEmpty);
    // A value typed by hand stays.
    final typed = env('development').copyWith(dartDefines: {'APP_ENV': 'staging-local'});
    expect(found.apply(typed).dartDefines, {'APP_ENV': 'staging-local'});

    // Once a define file supplies the key, the automatic value steps aside.
    write('config/staging.json', '{"APP_ENV": "staging-local"}');
    final withFile = found.apply(staging);
    expect(withFile.dartDefineFile, 'config/staging.json');
    expect(withFile.dartDefines, isEmpty);
  });

  test('apply maps to short flavor names and keeps flavors it cannot read', () async {
    write('android/app/build.gradle', 'android { defaultConfig { applicationId "a.b" }\n'
        ' productFlavors { dev { applicationIdSuffix ".dev" } } }');
    write('lib/main_dev.dart', '');
    final found = await ProjectDetector.detect(temp.path);
    final dev = found.apply(env('development'));
    expect(dev.flavor, 'dev');
    expect(dev.target, 'lib/main_dev.dart');
    expect(dev.androidPackageName, 'a.b.dev');
    expect(found.apply(env('staging')).flavor, 'staging');

    write('android/app/build.gradle', 'android { defaultConfig { applicationId "a.b" }\n'
        ' productFlavors.all { } }');
    final unreadable = await ProjectDetector.detect(temp.path);
    expect(unreadable.apply(env('staging')).flavor, 'staging');
  });

  test('apply replaces only an empty or untouched default define path', () {
    write('env/staging.json', '{"APP_ENV": "staging"}');
    final found = ProjectDetection(projectPath: temp.path, defineKeys: const {'APP_ENV'});
    String resolve(String path) =>
        found.apply(env('staging').copyWith(dartDefineFile: path)).dartDefineFile;
    expect(resolve('config/staging.json'), 'env/staging.json');
    expect(resolve(''), 'env/staging.json');
    expect(resolve('secrets/mine.json'), 'secrets/mine.json');
    expect(resolve('config/production.json'), 'config/production.json');
  });
}
