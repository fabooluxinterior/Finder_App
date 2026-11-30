import 'dart:typed_data';

import 'package:finder_app/core/errors.dart';
import 'package:finder_app/core/image_optimizer.dart';
import 'package:finder_app/core/theme.dart';
import 'package:finder_app/core/upload_messages.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/features/profile_builder/photo_grid.dart';
import 'package:finder_app/models/profile.dart';
import 'package:finder_app/data/backend.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _file(List<int> head, [int total = 400]) => Uint8List.fromList([...head, ...List.filled(total - head.length, 7)]);
final _jpg = _file([0xff, 0xd8, 0xff, 0xe0]);
final _png = _file([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);

void main() {
  group('before upload (on the phone)', () {
    test('real JPG, PNG, WebP and iPhone HEIC are allowed (all become WebP)', () {
      expect(ImageOptimizer.checkPick(_jpg), isNull);
      expect(ImageOptimizer.checkPick(_png), isNull);
      expect(ImageOptimizer.checkPick(_file('RIFF\x00\x00\x00\x00WEBP'.codeUnits)), isNull);
      expect(ImageOptimizer.checkPick(_file('\x00\x00\x00\x18ftypheic'.codeUnits)), isNull);
    });

    test('everything else is refused by content, whatever the name', () {
      expect(ImageOptimizer.checkPick(_file('GIF89a'.codeUnits)), UploadRejection.unsupportedFormat);
      expect(ImageOptimizer.checkPick(_file('%PDF-1.7'.codeUnits)), UploadRejection.unsupportedFormat);
      expect(ImageOptimizer.checkPick(_file('<svg xmlns=...>'.codeUnits)), UploadRejection.unsupportedFormat);
      expect(ImageOptimizer.checkPick(_file('MZ\x90\x00'.codeUnits)), UploadRejection.unsupportedFormat);
      expect(ImageOptimizer.checkPick(Uint8List(0)), UploadRejection.invalidImage);
    });

    test('over 5 MB is refused', () {
      expect(ImageOptimizer.checkPick(_file([0xff, 0xd8, 0xff], UploadRules.maxBytes + 1)), UploadRejection.tooLarge);
      expect(ImageOptimizer.checkPick(_file([0xff, 0xd8, 0xff], UploadRules.maxBytes)), isNull);
    });
  });

  group('server answers become the exact sentences', () {
    test('each code maps to its message; unknown codes show nothing internal', () {
      expect(UploadRejection.fromCode('unsupported_format')!.message, contains('Only JPG, PNG and WebP'));
      expect(UploadRejection.fromCode('too_large')!.message, contains('maximum file size'));
      expect(UploadRejection.fromCode('invalid_image')!.message, 'Invalid or corrupted image.');
      expect(UploadRejection.fromCode('security_threat')!.message, 'Potential security threat detected.');
      expect(UploadRejection.fromCode('explicit_content')!.message, contains('community guidelines'));
      expect(UploadRejection.fromCode('explicit_content')!.title, 'Image Not Allowed');
      expect(UploadRejection.manualReview.message, 'Image requires manual review.');
      expect(UploadRejection.fromCode('internal'), isNull);
      expect(UploadRejection.fromCode(null), isNull);
    });
  });

  group('demo backend follows the same rules', () {
    Future<UploadRejection?> why(DemoBackend b, Uint8List bytes, String mime) async {
      try {
        await b.uploadPhoto(bytes, mime: mime);
      } on AppException catch (e) {
        expect(e.code, AppErrorCode.imageRejected);
        return e.reason;
      }
      return null;
    }

    test('JPG, PNG and WebP ok; GIF, oversize and the antivirus test file refused', () async {
      final b = DemoBackend();
      await b.verifyOtp(OtpChannel.phone, '+919876543210', '123456');
      await b.setDob(DateTime(1998, 3, 3));
      await b.createProfile(fullName: 'Asha Menon', city: 'Kochi', details: const ProfilePatch({}));
      expect(await why(b, _jpg, 'image/jpeg'), isNull);
      expect(await why(b, _png, 'image/png'), isNull);
      expect(await why(b, _jpg, 'image/webp'), isNull);
      expect(await why(b, _jpg, 'image/gif'), UploadRejection.unsupportedFormat);
      expect(await why(b, _file([0xff, 0xd8, 0xff], UploadRules.maxBytes + 1), 'image/jpeg'), UploadRejection.tooLarge);
      final eicar = Uint8List.fromList(r'X5O!P%@AP[4\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*'.codeUnits);
      expect(await why(b, eicar, 'image/jpeg'), UploadRejection.securityThreat);
    });
  });

  testWidgets('the requirements are shown above the photo grid in the exact words', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          photoSlotsProvider.overrideWith((ref) async => <PhotoSlot>[]),
          myProfileProvider.overrideWith((ref) async => null),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: const Scaffold(body: SingleChildScrollView(child: PhotoGrid())),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Profile Photo Requirements'), findsOneWidget);
    for (final line in UploadRules.requirements) {
      expect(find.text(line), findsOneWidget);
    }
    expect(find.text('JPG, PNG and WebP images are supported. Photos are converted to WebP.'), findsOneWidget);
    expect(find.text('Maximum file size: 5 MB.'), findsOneWidget);
  });
}
