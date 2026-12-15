# AVRCRM

AVRCRM is a Flutter + Firebase CRM application for CRM, Sales, Finance, Inventory, Marketing and HR.

## Architecture

Flutter UI -> Services/Repositories -> Tenant-aware Firestore -> Firebase Authentication.

Administrative user management is handled by Firebase Cloud Functions so an administrator can create/disable users without exposing Firebase Admin credentials to the Flutter app.

## Main modules

- Authentication and company onboarding
- Contacts with bulk CSV import
- Leads and deals
- Quotes, orders, invoices and payments
- Inventory
- Marketing campaigns, lists and templates
- HR One / employees
- Dashboard analytics
- Users, roles and permissions
- Audit logging
- Theme/settings

## Firestore tenancy

Every business document is stored with:

- companyId
- createdBy
- createdAt
- updatedBy
- updatedAt
- isDeleted

This prevents one company's records from being queried by another company.

## Firebase setup

1. Install Flutter and Firebase CLI.
2. Run `flutter pub get`.
3. Verify `lib/firebase_options.dart` points to your Firebase project. If you change Firebase projects, run `flutterfire configure`.
4. Deploy rules: `firebase deploy --only firestore:rules,firestore:indexes`.
5. Install and build functions: `cd functions && npm install && npm run build`.
6. Deploy functions: `npm run deploy`.
7. Enable Email/Password authentication in Firebase Authentication.

## Important

The Firebase web/android API key in `firebase_options.dart` is configuration, not a server secret. Never put Firebase Admin SDK service-account JSON or Admin credentials in the Flutter application.

## Production recommendations

- Enable App Check before production launch.
- Keep Firestore rules enabled; do not switch to test mode.
- Use Cloud Functions for administrative user creation and sensitive operations.
- Add Storage only when document/logo uploads are required.
- Enable scheduled backups/export for production data.

## Quality Management

Quality Management uses the app's existing Supabase client, authenticated session,
and tenant assignment from `profiles` (`tenant_id`, with `company_id` as a
compatibility fallback). It does not configure another Supabase project.

Before opening the feature, apply
[`supabase/migrations/202612050001_quality_management.sql`](supabase/migrations/202612050001_quality_management.sql)
to the same Supabase project already configured by the app. Apply it through the
project's Supabase SQL Editor or the existing linked Supabase CLI environment.
The migration creates the quality issue, comment, inspection, CAPA, notification,
and per-tenant workflow status tables; tenant-scoped RLS; indexes; notification
triggers; and a private `quality-inspection-photos` storage bucket with
tenant/user path policies.
Inspection photos are limited to 10 MB per image.

No Supabase project credentials or service-role key are needed in the mobile
client for this feature.

## Company Profile

The mobile Company Profile page uses the existing Supabase `company_settings`
rows and `company-assets` bucket used by the CRM. It is available to tenant
admins and super admins from **More → Company Profile**. Apply
[`supabase/migrations/202612110001_company_profile_admin_write.sql`](supabase/migrations/202612110001_company_profile_admin_write.sql)
to the same Supabase project to restrict profile and logo writes to admins
while retaining tenant-scoped reads. The migration assumes the CRM's existing
`current_tenant_id()`, `current_app_role()`, and `is_super_admin()` helpers and
the `company_settings` schema and `company-assets` bucket/policies are already
installed. Apply the CRM's `company_settings_pan.sql` first if the `pan` column
has not yet been added.

## Payroll Management and Payslips

Payroll Management and Payslips use the configured Supabase project and the
existing `payroll_runs`, `payroll_run_employees`,
`employee_salary_structures`, and `payroll_documents` tables. Apply the CRM's
existing `payroll_management.sql` first, then apply
[`supabase/migrations/202612100001_payroll_mobile_access.sql`](supabase/migrations/202612100001_payroll_mobile_access.sql)
to that same project. The mobile migration tightens payroll table access with
role-aware RLS, restricts employee records to their own payslip data, adds
payroll-run document metadata, and creates a private `payroll-documents`
Storage bucket.

Payroll drafts are built from active employees' saved salary structures;
missing salary structures or unsupported deduction formulas are reported rather
than estimated. Attendance, when available, is recorded in the payroll detail
snapshot and does not change salary without a configured payroll rule. Runs
remain drafts until HR explicitly processes them; marking a run paid requires a
payment date and reference. HR can generate employee-level PDFs from processed
runs. Employees see only payslips issued for their own employee identity, and
PDF access is authorized by the private Storage policies.

## Contributors & Donations

The mobile Donations area uses the app's existing Supabase client, signed-in
session, and tenant assignment from the authenticated CRM profile. Before using
it, ensure the CRM's existing `supabase/donations_module.sql` has been applied
to that same Supabase project. This supplies the donor, fund, campaign,
donation, pledge, recurring-donation, and receipt tables plus the
`create_donation` RPC and tenant-scoped RLS policies. Do not configure another
project or add service-role credentials to the app.

The mobile client calls `create_donation` for donation submissions; the RPC
remains responsible for receipt creation, ledger posting, and fund/pledge
totals. Donors and pledges use the existing tables and are refreshed after
successful saves. A receipt PDF is generated from the saved receipt and
donation records and can be shared from the device; email status is shown only
when the receipt's `emailed_at` field is set.
