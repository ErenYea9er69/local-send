import 'package:flutter_test/flutter_test.dart';
import 'package:lanbridge_mobile/main.dart';

void main() {
  test('uses the beacon sender IP for discovered devices', () {
    final device = LanDevice.fromJson(
      {
        'id': 'pc-1',
        'name': 'Windows PC',
        'platform': 'windows',
        'address': '192.168.1.10',
        'port': 45874,
      },
      sourceAddress: '192.168.10.24',
    );

    expect(device.address, '192.168.10.24');
  });

  test('keeps the advertised IP as a fallback', () {
    final device = LanDevice.fromJson({
      'id': 'pc-2',
      'name': 'Windows PC',
      'platform': 'windows',
      'address': '192.168.1.10',
      'port': 45874,
    });

    expect(device.address, '192.168.1.10');
  });

  testWidgets('shows the LanBridge home screen', (tester) async {
    await tester.pumpWidget(const LanBridgeApp());
    expect(find.text('LanBridge'), findsOneWidget);
    expect(find.text('Your devices'), findsOneWidget);
  });
}
