import 'dart:typed_data';

import 'package:finder_app/core/mirror_image.dart';
import 'package:finder_app/data/delivery_receipt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('mirrorPhoto swaps left and right', () {
    final im = img.Image(width: 8, height: 4);
    for (var y = 0; y < 4; y++) {
      for (var x = 0; x < 8; x++) {
        im.setPixelRgb(x, y, x < 4 ? 255 : 0, 0, x < 4 ? 0 : 255); // left half red, right half blue
      }
    }
    final out = img.decodeImage(mirrorPhoto(Uint8List.fromList(img.encodePng(im))))!;
    final left = out.getPixel(0, 2), right = out.getPixel(7, 2);
    expect(left.b > 200 && left.r < 60, isTrue, reason: 'the left side is now blue');
    expect(right.r > 200 && right.b < 60, isTrue, reason: 'the right side is now red');
    expect(out.width, 8);
    expect(out.height, 4);
  });

  test('mirrorPhoto leaves unreadable bytes alone', () {
    final junk = Uint8List.fromList([1, 2, 3]);
    expect(mirrorPhoto(junk), junk);
  });

  group('silent delivery push', () {
    const id = '11111111-1111-4111-8111-111111111111';

    test('only a delivery push with a real message id counts', () {
      expect(deliveryMessageId({'kind': 'delivery', 'message_id': id}), id);
      expect(deliveryMessageId({'kind': 'message', 'message_id': id}), isNull);
      expect(deliveryMessageId({'kind': 'delivery', 'message_id': 'x; drop table'}), isNull);
      expect(deliveryMessageId({'kind': 'delivery'}), isNull);
    });

    test('it sends one receipt for that message, and never throws', () async {
      final sent = <List<String>>[];
      expect(await sendDeliveryReceipt({'kind': 'delivery', 'message_id': id}, (ids) async => sent.add(ids)), isTrue);
      expect(sent, [
        [id],
      ]);
      expect(await sendDeliveryReceipt({'kind': 'other'}, (ids) async => sent.add(ids)), isFalse);
      expect(sent.length, 1);
      expect(await sendDeliveryReceipt({'kind': 'delivery', 'message_id': id}, (_) async => throw Exception('offline')), isFalse);
    });
  });
}
