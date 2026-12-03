import 'package:flutter_test/flutter_test.dart';
import 'package:foodiebell/core/notifications/notification_routes.dart';
import 'package:foodiebell/data/models/account.dart';
import 'package:foodiebell/data/models/list_order_request.dart';

void main() {
  test('only pharmacy, kirana and vegetable shops take photo orders', () {
    for (final c in ['kirana', 'Kirana & Grocery', 'pharmacy', 'Vegetables & Fruits']) {
      expect(takesPhotoOrders(c), isTrue, reason: c);
    }
    for (final c in ['food', 'Food', '', null]) {
      expect(takesPhotoOrders(c), isFalse, reason: '$c');
    }
  });

  test('a photo-order alert opens the shop\'s Photo orders tab', () {
    expect(notificationRoute(AppRole.vendor, type: 'photoRequest'), '/vendor/orders?tab=photo');
    expect(notificationRoute(AppRole.vendor, type: 'photoPaid'), '/vendor/orders?tab=photo');
    expect(notificationRoute(AppRole.user, type: 'photoQuote', requestId: 'r1'), '/user/list-order/r1');
    expect(notificationRoute(AppRole.vendor, orderId: 'o1', type: 'placed'), '/vendor/order/o1');
  });
}
