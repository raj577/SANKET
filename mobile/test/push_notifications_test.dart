import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sanket_mobile/core/push_notifications.dart';

void main() {
  test('a publication alert opens its signal and shows the symbol', () {
    final notice = PushNotice.fromMessage(
      const RemoteMessage(
        data: {
          'event': 'signal_published',
          'signal_id': 'cba1ca84-5b14-4ab1-aaaa-be4c1cb8f0ea',
          'symbol': 'DIVISLAB',
        },
      ),
    );

    expect(notice?.isScan, false);
    expect(notice?.body, 'DIVISLAB');
    expect(notice?.id, 'cba1ca84-5b14-4ab1-aaaa-be4c1cb8f0ea');
  });

  test('a scan alert is marked administrative and uses its scan ID', () {
    final notice = PushNotice.fromMessage(
      const RemoteMessage(
        data: {
          'event': 'scan_completed',
          'scan_id': 'cba1ca84-5b14-4ab1-aaaa-be4c1cb8f0ea',
        },
      ),
    );

    expect(notice?.isScan, true);
    expect(notice?.title, 'Scan completed');
  });

  test('unrecognized or malformed routes are ignored', () {
    expect(
      PushNotice.fromMessage(
        const RemoteMessage(
          data: {'event': 'target_hit', 'signal_id': '../admin/users'},
        ),
      ),
      isNull,
    );
    expect(
      PushNotice.fromMessage(
        const RemoteMessage(
          data: {
            'event': 'other',
            'signal_id': 'cba1ca84-5b14-4ab1-aaaa-be4c1cb8f0ea',
          },
        ),
      ),
      isNull,
    );
  });
}
