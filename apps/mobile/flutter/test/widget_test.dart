import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novyn/services/firebase_configuration.dart';

void main() {
  test('Android uses its registration in the same project as Novyn web', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final options = FirebaseConfiguration.options!;
    expect(options.projectId, FirebaseConfiguration.web.projectId);
    expect(options.messagingSenderId, FirebaseConfiguration.web.messagingSenderId);
    expect(options.storageBucket, FirebaseConfiguration.web.storageBucket);
    expect(options.appId, contains(':android:'));
    expect(options.appId, isNot(FirebaseConfiguration.web.appId));
    expect(options.apiKey, isNotEmpty);
  });

  test('Missing desktop Firebase registration produces an actionable error',
      () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(
      () => FirebaseConfiguration.options,
      throwsStateError,
    );
  });
}
