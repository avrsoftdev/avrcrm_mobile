import 'package:flutter/material.dart';

const moreModuleSections = <String, (IconData, List<String>)>{
  'Finance': (
    Icons.account_balance_wallet_outlined,
    [
      'Accounting',
      'Invoices',
      'Donations',
      'Payment Tracking',
      'Outstanding',
      'Recurring Invoices',
      'Credit / Debit Notes',
      'GST / e-Invoice',
    ]
  ),
  'CRM': (
    Icons.people_alt_outlined,
    [
      'Dashboard',
      'Sales Tracking',
      'Leads',
      'Opportunities',
      'Customers',
      'Contacts',
      'Activities',
    ]
  ),
  'Sales & Invoicing': (
    Icons.receipt_long_outlined,
    [
      'Quotations',
      'Sales Orders',
      'Orders',
    ]
  ),
  'Purchase': (
    Icons.shopping_bag_outlined,
    [
      'Purchase Hub',
      'Vendors',
      'Purchase Orders',
    ]
  ),
  'Inventory & Production': (
    Icons.inventory_2_outlined,
    [
      'Products',
      'Inventory',
      'Production',
    ]
  ),
  'Quality Management': (
    Icons.fact_check_outlined,
    [
      'Quality Management',
    ]
  ),
  'HR & Marketing': (
    Icons.campaign_outlined,
    [
      'HR & Employees',
      'Attendance',
      'Payroll Management',
      'Payslips',
      'Recruitment',
      'Templates',
      'SMS Campaigns',
      'Email Campaigns',
      'Marketing',
      'Communication',
    ]
  ),
  'Insights & Platform': (
    Icons.insights_outlined,
    [
      'Reports',
      'Sales Dashboard',
      'Automation',
      'Integrations',
      'Android App',
      'Support',
      'Services',
    ]
  ),
  'System': (
    Icons.settings_outlined,
    [
      'Notifications',
      'Activity Logs',
      'Approvals',
      'Settings',
    ]
  ),
};
