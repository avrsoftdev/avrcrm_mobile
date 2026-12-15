import 'package:avrcrm/features/settings/company_profile_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CompanyProfile', () {
    test('maps the CRM profile and quotation rows without losing terms', () {
      final profile = CompanyProfile.fromRows([
        {
          'id': 'company-profile',
          'company_name': 'Example Industries',
          'industry': 'Manufacturing',
          'address': '42 Industrial Road',
          'email': 'office@example.com',
          'phone': '+91 22 1234 5678',
          'website': 'example.com',
          'gst_number': '27AABCA9876M1Z8',
        },
        {
          'id': 'quotation-settings',
          'company_name': 'U29253MH2018PTC312456',
          'pan': 'AABCA9876M',
          'phone': '27 - Maharashtra',
          'website': 'https://storage.example.com/company-logo.png',
          'address': 'Existing quotation terms',
        },
      ]);

      expect(profile.companyName, 'Example Industries');
      expect(profile.industry, 'Manufacturing');
      expect(profile.gstin, '27AABCA9876M1Z8');
      expect(profile.pan, 'AABCA9876M');
      expect(profile.cin, 'U29253MH2018PTC312456');
      expect(profile.stateCode, '27 - Maharashtra');
      expect(profile.logoUrl, 'https://storage.example.com/company-logo.png');
      expect(profile.quotationTerms, 'Existing quotation terms');
      expect(profile.hasSavedProfile, isTrue);
    });

    test('keeps absent profile values empty instead of displaying defaults',
        () {
      final profile = CompanyProfile.fromRows([]);

      expect(profile.companyName, isEmpty);
      expect(profile.logoUrl, isEmpty);
      expect(profile.hasSavedProfile, isFalse);
    });

    test('validates required and statutory profile fields', () {
      expect(const CompanyProfile().validate(), 'Company name is required.');

      const validProfile = CompanyProfile(
        companyName: 'Example Industries',
        pan: 'AABCA9876M',
        gstin: '27AABCA9876M1Z8',
        cin: 'U29253MH2018PTC312456',
        stateCode: '27 - Maharashtra',
      );
      expect(validProfile.validate(), isNull);

      expect(
        const CompanyProfile(
          companyName: 'Example Industries',
          pan: 'invalid',
        ).validate(),
        contains('PAN must be 10 characters'),
      );
      expect(
        const CompanyProfile(
          companyName: 'Example Industries',
          gstin: '27AABCA9876M1Z8',
          stateCode: '29 - Karnataka',
        ).validate(),
        'GSTIN and GST state code must match.',
      );
    });
  });
}
