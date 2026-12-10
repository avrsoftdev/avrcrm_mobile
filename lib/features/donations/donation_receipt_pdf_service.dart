import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

class DonationReceiptPdfService {
  Future<Uint8List> generate({
    required Map<String, dynamic> receipt,
    required Map<String, dynamic> donation,
    required Map<String, dynamic> donor,
    Map<String, dynamic>? fund,
  }) async {
    final document = pw.Document();
    final receiptNumber = _text(receipt, 'receipt_number', 'Receipt');
    final amount = _text(donation, 'amount', '0.00');
    final currency = _text(donation, 'currency', 'INR');
    final address = [
      donor['address'],
      donor['city'],
      donor['state'],
      donor['country'],
      donor['pin_code'],
    ]
        .map((value) => value?.toString().trim() ?? '')
        .where((value) => value.isNotEmpty)
        .join(', ');

    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        build: (context) => [
          pw.Center(
            child: pw.Text(
              'DONATION RECEIPT',
              style: pw.TextStyle(
                fontSize: 20,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.blue900,
              ),
            ),
          ),
          pw.SizedBox(height: 24),
          _row('Receipt number', receiptNumber),
          _row('Receipt date', _text(receipt, 'receipt_date', '-')),
          _row('Donation number', _text(donation, 'donation_number', '-')),
          pw.Divider(),
          _row('Donor', _text(donor, 'donor_name', '-')),
          if (address.isNotEmpty) _row('Address', address),
          if (_text(donor, 'pan_number').isNotEmpty)
            _row('PAN', _text(donor, 'pan_number')),
          pw.Divider(),
          _row('Amount', '$currency $amount', emphasize: true),
          _row('Donation date', _text(donation, 'donation_date', '-')),
          _row('Payment mode', _text(donation, 'payment_mode', '-')),
          _row(
            'Transaction reference',
            _text(donation, 'transaction_reference', 'Not provided'),
          ),
          _row('Fund', _text(fund ?? const {}, 'fund_name', '-')),
          _row(
            'Purpose',
            _text(donation, 'donation_purpose', 'General donation'),
          ),
          if (_text(donation, 'remarks').isNotEmpty)
            _row('Remarks', _text(donation, 'remarks')),
          pw.SizedBox(height: 28),
          pw.Text(
            'This receipt confirms receipt of the donation from the donor.',
            style: const pw.TextStyle(fontSize: 10),
          ),
          pw.SizedBox(height: 36),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'Authorized signatory',
              style: const pw.TextStyle(fontSize: 10),
            ),
          ),
        ],
      ),
    );
    return document.save();
  }

  Future<void> share({
    required Map<String, dynamic> receipt,
    required Map<String, dynamic> donation,
    required Map<String, dynamic> donor,
    Map<String, dynamic>? fund,
  }) async {
    final bytes = await generate(
      receipt: receipt,
      donation: donation,
      donor: donor,
      fund: fund,
    );
    await Printing.sharePdf(
      bytes: bytes,
      filename: donationReceiptFileName(receipt['receipt_number']?.toString()),
    );
  }
}

pw.Widget _row(String label, String value, {bool emphasize = false}) {
  final style = pw.TextStyle(
    fontSize: 11,
    fontWeight: emphasize ? pw.FontWeight.bold : pw.FontWeight.normal,
  );
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 5),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.SizedBox(width: 150, child: pw.Text(label, style: style)),
        pw.Expanded(child: pw.Text(value, style: style)),
      ],
    ),
  );
}

String donationReceiptFileName(String? value) {
  final number = value?.trim() ?? '';
  final safeNumber = number
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return '${safeNumber.isEmpty ? 'donation-receipt' : safeNumber}.pdf';
}

String _text(Map<String, dynamic> row, String key, [String fallback = '']) {
  final value = row[key];
  if (value == null) return fallback;
  final text = value.toString().trim();
  return text.isEmpty ? fallback : text;
}
