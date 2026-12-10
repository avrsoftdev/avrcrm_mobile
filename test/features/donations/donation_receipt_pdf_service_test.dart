import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:avrcrm/features/donations/donation_receipt_pdf_service.dart';

void main() {
  test('generates a receipt PDF from the saved receipt and donation data',
      () async {
    final service = DonationReceiptPdfService();

    final bytes = await service.generate(
      receipt: {
        'receipt_number': 'RCT/2026/42',
        'receipt_date': '2026-03-08',
      },
      donation: {
        'donation_number': 'DON-42',
        'donation_date': '2026-03-08',
        'amount': 1500,
        'currency': 'INR',
        'payment_mode': 'UPI',
        'transaction_reference': 'UPI-123',
        'donation_purpose': 'School supplies',
      },
      donor: {
        'donor_name': 'A. Donor',
        'address': '42 Main Road',
        'city': 'Pune',
      },
      fund: {'fund_name': 'Education Fund'},
    );

    expect(utf8.decode(bytes.take(5).toList()), '%PDF-');
    expect(bytes, isNotEmpty);
    expect(donationReceiptFileName('RCT/2026:42'), 'RCT-2026-42.pdf');
    expect(donationReceiptFileName(''), 'donation-receipt.pdf');
  });
}
