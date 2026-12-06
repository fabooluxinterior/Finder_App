import 'package:finder_app/core/errors.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('app messages pass through, anything else becomes a plain sentence', () {
    expect(friendlyError(const AppException(AppErrorCode.network, 'No signal')), 'No signal');
    final text = friendlyError(Exception('ClientException: Failed host lookup: https://x.supabase.co/rest/v1'));
    expect(text.contains('supabase'), isFalse);
    expect(text.contains('Exception'), isFalse);
  });
}
