import 'dart:convert';
import 'dart:io';

import 'package:flautima/models/project_config.dart';
import 'package:flautima/services/project_icon.dart';
import 'package:flautima/ui/widgets/project_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ui_support.dart';

void main() {
  late Directory temp;

  setUp(() async => temp = await Directory.systemTemp.createTemp('flautima_icon_'));
  tearDown(() async => temp.delete(recursive: true));

  void write(String path, [String content = 'x']) {
    File('${temp.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  String? found([String flavor = '']) =>
      ProjectIcon.find(temp.path, flavor: flavor)?.path.substring(temp.path.length + 1);

  const ios = 'ios/Runner/Assets.xcassets';
  const res = 'android/app/src/main/res';

  void iconSet(String name, List<Map<String, Object>> images) {
    write('$ios/$name/Contents.json', jsonEncode({'images': images}));
    for (final image in images) {
      write('$ios/$name/${image['filename']}');
    }
  }

  Map<String, Object> image(String file, String size, String scale) =>
      {'filename': file, 'size': size, 'scale': scale};

  test('a project without icons has none', () {
    expect(found(), isNull);
    expect(found('dev'), isNull);
  });

  test('takes the largest iOS image, ignoring dark and tinted ones', () {
    iconSet('AppIcon.appiconset', [
      image('small.png', '60x60', '2x'),
      image('store.png', '1024x1024', '1x'),
      {
        ...image('dark.png', '1024x1024', '2x'),
        'appearances': [
          {'appearance': 'luminosity', 'value': 'dark'},
        ],
      },
    ]);
    write('$res/mipmap-xxxhdpi/ic_launcher.png');
    expect(found(), '$ios/AppIcon.appiconset/store.png');
  });

  test('takes the sharpest Android bitmap of the icon the manifest names', () {
    write('android/app/src/main/AndroidManifest.xml',
        '<application android:icon="@mipmap/launcher" />');
    write('$res/mipmap-mdpi/launcher.png');
    write('$res/mipmap-xxhdpi/launcher.webp');
    write('$res/mipmap-xxxhdpi/ic_launcher.png');
    write('$res/mipmap-anydpi-v26/launcher.xml');
    expect(found(), '$res/mipmap-xxhdpi/launcher.webp');
  });

  test("a flavor's own icon wins, else the shared one is used", () {
    iconSet('AppIcon.appiconset', [image('main.png', '1024x1024', '1x')]);
    iconSet('AppIcon-dev.appiconset', [image('dev.png', '1024x1024', '1x')]);
    write('android/app/src/staging/res/mipmap-xxxhdpi/ic_launcher.png');
    expect(found('dev'), '$ios/AppIcon-dev.appiconset/dev.png');
    expect(found('staging'), 'android/app/src/staging/res/mipmap-xxxhdpi/ic_launcher.png');
    expect(found('production'), '$ios/AppIcon.appiconset/main.png');
  });

  test('a broken asset catalog falls through to the next platform', () {
    write('$ios/AppIcon.appiconset/Contents.json', '{"images": 3}');
    write('web/icons/Icon-512.png');
    expect(found(), 'web/icons/Icon-512.png');
  });

  test('knows which changes can change the icon', () {
    expect(ProjectIcon.affects('$ios/AppIcon.appiconset/a.png'), isTrue);
    expect(ProjectIcon.affects('$res/mipmap-hdpi/ic_launcher.png'), isTrue);
    expect(ProjectIcon.affects('lib/main.dart'), isFalse);
  });

  testWidgets('shows the icon in the header, sidebar and project menu', (tester) async {
    File('${temp.path}/web/icons/Icon-512.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(File('assets/icon/logo_mark.png').readAsBytesSync());
    final project = ProjectConfig.create(name: 'demo', path: temp.path);
    await pumpApp(tester, FakeController(stateWith(project)));

    final icons = find.descendant(of: find.byType(ProjectAvatar), matching: find.byType(Image));
    expect(icons, findsNWidgets(2));

    await tester.tap(find.byTooltip('Switch project'));
    await tester.pumpAndSettle();
    expect(icons, findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });
}
