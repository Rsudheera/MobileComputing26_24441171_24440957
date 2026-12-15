import 'package:flutter/material.dart';
import 'package:tuition_mobile_app/features/institute/data/models/institute_context.dart';

enum InstituteDestination {
  home('Home', Icons.home_outlined),
  classes('Classes', Icons.menu_book_outlined),
  students('Students', Icons.people_outline),
  payments('Payments', Icons.payments_outlined),
  scan('Scan', Icons.qr_code_scanner),
  more('More', Icons.menu);

  const InstituteDestination(this.label, this.icon);
  final String label;
  final IconData icon;
}

List<InstituteDestination> visibleDestinations(InstituteContext institute) => [
  InstituteDestination.home,
  InstituteDestination.classes,
  if (institute.hasPermission('ENROLMENT_MANAGE')) InstituteDestination.students,
  if (institute.hasPermission('PAYMENT_RECORD')) InstituteDestination.payments,
  if (institute.hasPermission('ATTENDANCE_RECORD') ||
      institute.hasPermission('PAYMENT_RECORD')) InstituteDestination.scan,
  InstituteDestination.more,
];
