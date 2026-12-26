import 'package:flautima/services/error_mapper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ErrorMapper App Store Connect rules', () {
    test('maps the 401 an expired or revoked key produces', () {
      final error = ErrorMapper.analyze(
        '[!] The request could not be completed because:\n'
        '\tAuthentication credentials are missing or invalid. - Provide a properly configured and signed bearer token\n'
        '\t"code": "NOT_AUTHORIZED"',
      );
      expect(error?.headline, 'App Store Connect rejected the API key');
      expect(error?.suggestion, contains('Issuer ID'));
    });

    test('maps a missing app record to a bundle identifier hint', () {
      final error = ErrorMapper.analyze(
        "Could not find an app on App Store Connect with bundle identifier 'com.wcs.kankeiESS'\n"
        'No suitable application records were found.',
      );
      expect(error?.headline, 'No App Store Connect app record found');
      expect(error?.suggestion, contains('bundle identifier'));
    });

    test('keeps the Firebase 403 rule ahead of the App Store rule', () {
      final error = ErrorMapper.analyze('appdistribution: HTTP Error: 403 permission denied');
      expect(error?.headline, 'No permission to distribute');
    });

    test('leaves unrelated failures unmapped', () {
      expect(ErrorMapper.analyze('flutter: command not found'), isNull);
    });
  });
}
