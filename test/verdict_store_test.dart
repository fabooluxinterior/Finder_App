import 'package:finder_app/core/sensitive_scan.dart';
import 'package:finder_app/core/verdict_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    VerdictStore.resetMemory();
  });

  test('a photo check result survives an app restart; "could not check" does not', () async {
    await VerdictStore.ensureLoaded();
    await VerdictStore.put('m1', SensitiveVerdict.clear);
    await VerdictStore.put('m2', SensitiveVerdict.flagged);
    await VerdictStore.put('m3', SensitiveVerdict.unknown);

    VerdictStore.resetMemory(); // the app is closed and opened again; only the phone's storage is left
    expect(VerdictStore.get('m1'), isNull);
    await VerdictStore.ensureLoaded();
    expect(VerdictStore.get('m1'), SensitiveVerdict.clear);
    expect(VerdictStore.get('m2'), SensitiveVerdict.flagged);
    expect(VerdictStore.get('m3'), isNull, reason: 'an unfinished check is retried next time');
  });

  test('sign out forgets the results', () async {
    await VerdictStore.ensureLoaded();
    await VerdictStore.put('m1', SensitiveVerdict.clear);
    await VerdictStore.clear();
    VerdictStore.resetMemory();
    await VerdictStore.ensureLoaded();
    expect(VerdictStore.get('m1'), isNull);
  });
}
