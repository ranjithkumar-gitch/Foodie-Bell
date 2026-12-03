/// Whether a shop in [category] (an id or a display name) takes photo orders:
/// Pharmacy, Kirana/Grocery and Vegetables & Fruits. Never Food (2026-12-03).
/// `firestore.rules` (`takesPhotoOrders`) enforces the same list.
bool takesPhotoOrders(String? category) =>
    RegExp('pharmacy|kirana|grocery|vegetable|fruit').hasMatch((category ?? '').toLowerCase());

/// Status machine for an "Order via Photo" request (Pharmacy/Kirana/
/// Vegetables vendors only): a User photographs the items they want, the
/// vendor quotes a price, the User pays in-app, and the vendor confirms
/// with a photo of the receipt — at which point a real `Order` is created
/// (`firestore_list_order_requests_provider.dart`'s
/// `acceptListOrderRequestAndCreateOrder`) so delivery/driver-assignment
/// reuses the platform's normal order pipeline instead of a second one.
enum ListOrderStatus { pending, quoted, paid, accepted, rejected, cancelled }

extension ListOrderStatusX on ListOrderStatus {
  String get label => switch (this) {
    ListOrderStatus.pending => 'Awaiting quote',
    ListOrderStatus.quoted => 'Quoted',
    ListOrderStatus.paid => 'Paid',
    ListOrderStatus.accepted => 'Confirmed',
    ListOrderStatus.rejected => 'Declined',
    ListOrderStatus.cancelled => 'Cancelled',
  };
}

/// A "Order via Photo" request. Deliberately starts unpriced — the User
/// just submits photo(s) of what they want plus a delivery address; the
/// vendor looks at the photos and sets [quotedAmount] themselves since
/// there's no catalogue match/pricing step for a handwritten/loose order.
/// Once the User pays and the vendor confirms with [receiptImageUrl], this
/// becomes a real `Order` ([orderId]) and further tracking (driver
/// assignment, delivery OTP, etc.) happens there instead of here.
class ListOrderRequest {
  const ListOrderRequest({
    required this.id,
    required this.vendorId,
    required this.vendorName,
    required this.userId,
    required this.userName,
    required this.userPhone,
    required this.imageUrls,
    required this.deliveryAddressLabel,
    required this.status,
    required this.createdAt,
    this.deliveryLatitude,
    this.deliveryLongitude,
    this.quotedAmount,
    this.quote,
    this.receiptImageUrl,
    this.orderId,
  });

  final String id;
  final String vendorId;
  final String vendorName;
  final String userId;
  final String userName;
  final String userPhone;
  final List<String> imageUrls;
  final String deliveryAddressLabel;

  /// The chosen address's pinned position, carried onto the `Order` this
  /// becomes — null when that address has none.
  final double? deliveryLatitude;
  final double? deliveryLongitude;
  final ListOrderStatus status;
  final DateTime createdAt;

  /// Set by the vendor once they've looked at the photos (`pending -> quoted`).
  final double? quotedAmount;

  /// What [quotedAmount] is made of, from the server's quote
  /// (`quoteListOrder`). Null until quoted.
  final ListOrderQuote? quote;

  /// The vendor's photo of the receipt, set when they confirm
  /// (`paid -> accepted`) — the same moment [orderId] is stamped.
  final String? receiptImageUrl;

  /// The real `Order` created at `paid -> accepted`, once it exists. Null
  /// until then.
  final String? orderId;

  ListOrderRequest copyWith({
    ListOrderStatus? status,
    double? quotedAmount,
    String? receiptImageUrl,
    String? orderId,
  }) => ListOrderRequest(
    id: id,
    vendorId: vendorId,
    vendorName: vendorName,
    userId: userId,
    userName: userName,
    userPhone: userPhone,
    imageUrls: imageUrls,
    deliveryAddressLabel: deliveryAddressLabel,
    deliveryLatitude: deliveryLatitude,
    deliveryLongitude: deliveryLongitude,
    status: status ?? this.status,
    createdAt: createdAt,
    quotedAmount: quotedAmount ?? this.quotedAmount,
    quote: quote,
    receiptImageUrl: receiptImageUrl ?? this.receiptImageUrl,
    orderId: orderId ?? this.orderId,
  );
}

/// The breakdown of a photo order's quote (`list_order_requests/{id}.quote`,
/// written only by the server's `quoteListOrder`), in paise.
class ListOrderQuote {
  const ListOrderQuote({
    required this.itemsPaise,
    required this.deliveryFeePaise,
    required this.platformFeePaise,
    required this.totalPaise,
    this.vendorUpiId,
  });

  final int itemsPaise;
  final int deliveryFeePaise;
  final int platformFeePaise;
  final int totalPaise;

  /// The shop's UPI ID to pay, when the quote carries one. Customers can't
  /// read a shop's UPI IDs themselves (only the server can), so without it
  /// the Customer pays the shop's QR code or the ID the shop gives them.
  final String? vendorUpiId;
}
