import 'package:tuition_mobile_app/features/payments/data/monthly_billing_repository.dart';
import 'package:tuition_mobile_app/features/payments/data/monthly_billing_intent_store.dart';
import 'package:tuition_mobile_app/features/attendance/data/attendance_correction_repository.dart';
import 'package:tuition_mobile_app/features/attendance/data/attendance_correction_intent_store.dart';
import 'package:tuition_mobile_app/features/attendance/data/session_finalization_repository.dart';
import 'package:tuition_mobile_app/features/attendance/data/manual_attendance_repository.dart';
import 'package:tuition_mobile_app/features/attendance/data/session_attendance_register_repository.dart';
import 'package:tuition_mobile_app/features/attendance/data/qr_attendance_repository.dart';
import 'package:tuition_mobile_app/features/cards/data/card_validation_repository.dart';
import 'package:tuition_mobile_app/features/cards/presentation/qr_session_scan_screen.dart';
import 'package:tuition_mobile_app/features/cards/data/card_document_repository.dart';
import 'package:tuition_mobile_app/features/cards/data/class_card_repository.dart';
import 'package:tuition_mobile_app/features/payments/data/payment_history_repository.dart';
import 'package:tuition_mobile_app/features/payments/data/payment_receipt_repository.dart';
import 'package:tuition_mobile_app/features/payments/data/cash_payment_repository.dart';
import 'package:tuition_mobile_app/features/payments/data/cash_intent_store.dart';
import 'package:tuition_mobile_app/features/payments/data/fee_obligation_repository.dart';
import 'package:tuition_mobile_app/features/payments/presentation/fee_obligation_screen.dart';
import 'package:tuition_mobile_app/features/payments/data/monthly_fee_repository.dart';
import 'package:tuition_mobile_app/features/payments/presentation/monthly_fee_policy_section.dart';
import 'package:tuition_mobile_app/features/enrolments/data/class_roster_repository.dart';
import 'package:tuition_mobile_app/features/enrolments/data/enrolment_repository.dart';
import 'package:tuition_mobile_app/features/students/data/recipient_repository.dart';
import 'package:tuition_mobile_app/features/students/data/guardian_repository.dart';
import 'package:tuition_mobile_app/features/students/data/student_repository.dart';
import 'package:tuition_mobile_app/features/students/presentation/student_screen.dart';
import 'package:tuition_mobile_app/features/teachers/data/teacher_assignment_repository.dart';
import 'package:tuition_mobile_app/features/teachers/data/teacher_repository.dart';
import 'package:tuition_mobile_app/features/teachers/presentation/teacher_screen.dart';
import 'package:tuition_mobile_app/features/classes/data/session_repository.dart';
import 'package:tuition_mobile_app/features/classes/data/timetable_repository.dart';
import 'package:tuition_mobile_app/features/classes/data/fee_repository.dart';
import 'package:tuition_mobile_app/features/classes/presentation/class_screen.dart';
import 'package:tuition_mobile_app/features/classes/data/class_repository.dart';
import 'package:flutter/material.dart';
import 'package:tuition_mobile_app/features/home/data/dashboard_repository.dart';
import 'package:tuition_mobile_app/features/home/presentation/widgets/dashboard_summary.dart';
import 'package:tuition_mobile_app/features/institute/data/models/institute_context.dart';
import 'institute_destinations.dart';

class InstituteShell extends StatefulWidget {
  const InstituteShell({
    super.key, required this.institute, required this.email,
    required this.onRefresh, required this.onSignOut, this.onSwitch, this.dashboardSource, this.classSource,
  });
  final InstituteContext institute;
  final String email;
  final DashboardSource? dashboardSource;
  final ClassSource? classSource;
  final VoidCallback onRefresh, onSignOut;
  final VoidCallback? onSwitch;

  @override
  State<InstituteShell> createState() => _InstituteShellState();
}

class _InstituteShellState extends State<InstituteShell> {
  late final FeeSource? _feeSource = widget.classSource is ClassRepository
      ? FeeRepository((widget.classSource as ClassRepository).client) : null;
  late final TimetableSource? _timetableSource = widget.classSource is ClassRepository
      ? TimetableRepository((widget.classSource as ClassRepository).client) : null;
  late final SessionRepository? _sessionSource = widget.classSource is ClassRepository
      ? SessionRepository((widget.classSource as ClassRepository).client) : null;
  late final ClassAssignmentSource? _assignmentSource = widget.classSource is ClassRepository
      ? TeacherAssignmentRepository((widget.classSource as ClassRepository).client) : null;
  late final StudentSource? _studentSource = widget.classSource is ClassRepository
      ? StudentRepository((widget.classSource as ClassRepository).client) : null;
  late final GuardianSource? _guardianSource = widget.classSource is ClassRepository
      ? GuardianRepository((widget.classSource as ClassRepository).client) : null;
  late final RecipientSource? _recipientSource = widget.classSource is ClassRepository
      ? RecipientRepository((widget.classSource as ClassRepository).client) : null;
  late final EnrolmentSource? _enrolmentSource = widget.classSource is ClassRepository
      ? EnrolmentRepository((widget.classSource as ClassRepository).client) : null;
  late final ClassRosterSource? _rosterSource = widget.classSource is ClassRepository
      ? ClassRosterRepository((widget.classSource as ClassRepository).client) : null;
  late final MonthlyFeeSource? _monthlyFeeSource = widget.classSource is ClassRepository
      ? MonthlyFeeRepository((widget.classSource as ClassRepository).client) : null;
  late final FeeObligationSource? _obligationSource = widget.classSource is ClassRepository
      ? FeeObligationRepository((widget.classSource as ClassRepository).client) : null;
  late final CashPaymentSource? _cashSource = widget.classSource is ClassRepository
      ? CashPaymentRepository((widget.classSource as ClassRepository).client) : null;
  final CashIntentStore _cashStore = SecureCashIntentStore();
  final MonthlyBillingIntentStore _billingStore =
      SecureMonthlyBillingIntentStore();
  late final MonthlyBillingSource? _billingSource = widget.classSource is ClassRepository
      ? MonthlyBillingRepository((widget.classSource as ClassRepository).client) : null;
  final AttendanceCorrectionIntentStore _correctionStore =
      SecureAttendanceCorrectionIntentStore();
  late final AttendanceCorrectionSource? _correctionSource = widget.classSource is ClassRepository
      ? AttendanceCorrectionRepository((widget.classSource as ClassRepository).client) : null;
  late final SessionFinalizationSource? _finalizationSource = widget.classSource is ClassRepository
      ? SessionFinalizationRepository((widget.classSource as ClassRepository).client) : null;
  late final ManualAttendanceSource? _manualSource = widget.classSource is ClassRepository
      ? ManualAttendanceRepository((widget.classSource as ClassRepository).client) : null;
  late final SessionAttendanceRegisterSource? _registerSource = widget.classSource is ClassRepository
      ? SessionAttendanceRegisterRepository((widget.classSource as ClassRepository).client) : null;
  late final QrAttendanceSource? _attendanceSource = widget.classSource is ClassRepository
      ? QrAttendanceRepository((widget.classSource as ClassRepository).client) : null;
  late final CardValidationSource? _validationSource = widget.classSource is ClassRepository
      ? CardValidationRepository((widget.classSource as ClassRepository).client) : null;
  late final CardDocumentSource? _cardDocumentSource = widget.classSource is ClassRepository
      ? CardDocumentRepository((widget.classSource as ClassRepository).client) : null;
  late final ClassCardSource? _cardSource = widget.classSource is ClassRepository
      ? ClassCardRepository((widget.classSource as ClassRepository).client) : null;
  late final PaymentHistorySource? _historySource = widget.classSource is ClassRepository
      ? PaymentHistoryRepository((widget.classSource as ClassRepository).client) : null;
  late final PaymentReceiptSource? _receiptSource = widget.classSource is ClassRepository
      ? PaymentReceiptRepository((widget.classSource as ClassRepository).client) : null;
  bool _showTeachers = false;
  late final TeacherSource? _teacherSource = widget.classSource is ClassRepository
      ? TeacherRepository((widget.classSource as ClassRepository).client) : null;
  InstituteDestination _selected = InstituteDestination.home;

  @override
  void didUpdateWidget(covariant InstituteShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.institute.isOwner || oldWidget.institute.id != widget.institute.id) {
      _showTeachers = false;
    }
    if (oldWidget.institute.id != widget.institute.id ||
        !visibleDestinations(widget.institute).contains(_selected)) {
      _selected = InstituteDestination.home;
    }
  }

  void _select(InstituteDestination destination) {
    if (!visibleDestinations(widget.institute).contains(destination)) return;
    setState(() { _selected = destination; _showTeachers = false; });
  }

  @override
  Widget build(BuildContext context) {
    final destinations = visibleDestinations(widget.institute);
    final index = destinations.indexOf(_selected);
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 800;
      return Scaffold(
        appBar: AppBar(
          title: Text(_selected.label),
          actions: [
            IconButton(tooltip: 'Refresh access', onPressed: widget.onRefresh,
              icon: const Icon(Icons.refresh)),
            MenuAnchor(
              builder: (context, controller, child) => IconButton(
                tooltip: 'Account menu',
                icon: const Icon(Icons.account_circle_outlined),
                onPressed: () {
                  if (controller.isOpen) {
                    controller.close();
                  } else {
                    controller.open();
                  }
                },
              ),
              menuChildren: [
                if (widget.onSwitch != null)
                  MenuItemButton(
                    onPressed: widget.onSwitch,
                    child: const Text('Switch institute'),
                  ),
                MenuItemButton(
                  onPressed: widget.onSignOut,
                  child: const Text('Log out'),
                ),
              ],
            ),
          ],
        ),
        body: SafeArea(child: Row(children: [
          if (wide) ...[
            NavigationRail(
              extended: constraints.maxWidth >= 1100,
              selectedIndex: index,
              onDestinationSelected: (i) => _select(destinations[i]),
              destinations: [
                for (final d in destinations)
                  NavigationRailDestination(icon: Icon(d.icon), label: Text(d.label)),
              ],
            ),
            const VerticalDivider(width: 1),
          ],
          Expanded(child: _page(context)),
        ])),
        bottomNavigationBar: wide ? null : NavigationBar(
          selectedIndex: index,
          onDestinationSelected: (i) => _select(destinations[i]),
          destinations: [
            for (final d in destinations)
              NavigationDestination(icon: Icon(d.icon), label: d.label),
          ],
        ),
      );
    });
  }

  Widget _page(BuildContext context) {
    final institute = widget.institute;
    if (_showTeachers && institute.isOwner && _teacherSource != null) {
      return TeacherScreen(key: ValueKey(institute.id), source: _teacherSource,
        instituteId: institute.id, assignmentSource: _assignmentSource,
        classSource: widget.classSource, timezone: institute.timezone, onBack: () => setState(() => _showTeachers = false));
    }
    if (_selected == InstituteDestination.students && _studentSource != null &&
        institute.hasPermission('ENROLMENT_MANAGE')) {
      return StudentScreen(key: ValueKey('students-${institute.id}'), source: _studentSource,
        instituteId: institute.id, isOwner: institute.isOwner, guardianSource: _guardianSource,
        recipientSource: institute.hasPermission('RECIPIENT_MANAGE') ? _recipientSource : null,
        enrolmentSource: _enrolmentSource, classSource: widget.classSource,
        timezone: institute.timezone,
        monthlyFeeSource: institute.hasPermission('PAYMENT_RECORD')?_monthlyFeeSource:null);
    }
    if (_selected == InstituteDestination.scan &&
        institute.hasPermission('ATTENDANCE_RECORD') &&
        widget.classSource != null && _sessionSource != null &&
        _validationSource != null && _attendanceSource != null) {
      return QrSessionScanScreen(
        key:ValueKey('scan-${institute.id}-${widget.email}-${institute.membershipId}'),
        instituteId:institute.id,timezone:institute.timezone,
        classSource:widget.classSource!,sessionSource:_sessionSource,
        validationSource:_validationSource,
        attendanceSource:_attendanceSource,
        registerSource:_registerSource,
        manualSource:_manualSource,
        finalizationSource:_finalizationSource,
        correctionSource:_correctionSource,
        correctionStore:_correctionStore,
        accountId:widget.classSource is ClassRepository
          ? ((widget.classSource as ClassRepository).client.auth.currentUser?.id ?? '')
          : '',
      );
    }
    if (_selected == InstituteDestination.payments && _obligationSource != null &&
        institute.hasPermission('PAYMENT_RECORD')) {
      return FeeObligationScreen(key: ValueKey('payments-${institute.id}'),
        source: _obligationSource,instituteId: institute.id,timezone: institute.timezone,
        billingSource:_billingSource,billingStore:_billingStore,
        classes:widget.classSource,billingStudents:_studentSource,
        isOwner:institute.isOwner,
        cashSource:_cashSource,intentStore:_cashStore,
        historySource:_historySource,receiptSource:_receiptSource,
        cardSource:_cardSource,cardDocumentSource:_cardDocumentSource,
        canNotifyCards:widget.institute.hasPermission('NOTIFICATION_MANAGE'),
        accountId:widget.classSource is ClassRepository
          ? (widget.classSource as ClassRepository).client.auth.currentUser?.id : null,
        collectorId:institute.membershipId);
    }
    if (_selected == InstituteDestination.classes && widget.classSource != null) {
      return ClassScreen(key: ValueKey(institute.id), source: widget.classSource!,
        instituteId: institute.id, canManage: institute.isOwner,
        timezone: institute.timezone, feeSource: _feeSource, timetableSource: _timetableSource, sessionSource: _sessionSource,
        teacherSource: _teacherSource, assignmentSource: _assignmentSource,
        rosterSource: institute.hasPermission('ENROLMENT_MANAGE') ? _rosterSource : null,
        monthlyFeeSource: institute.hasPermission('PAYMENT_RECORD')?_monthlyFeeSource:null,
        isOwner:institute.isOwner);
    }
    final theme = Theme.of(context);
    return Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 900),
      child: ListView(
        key: ValueKey(_selected),
        padding: const EdgeInsets.all(20),
        children: [
          if (_selected == InstituteDestination.home) ...[
            Text('Welcome back', style: theme.textTheme.headlineMedium),
            const SizedBox(height: 12),
            Card(child: ListTile(
              leading: const Icon(Icons.school_outlined),
              title: Text(institute.name),
              subtitle: Text('${institute.roleLabel}\n${institute.timezone}'),
              trailing: widget.onSwitch == null ? null : const Icon(Icons.swap_horiz),
              onTap: widget.onSwitch,
            )),
            const SizedBox(height: 24),
            Text('Workspace', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            for (final d in visibleDestinations(institute))
              if (d != InstituteDestination.home && d != InstituteDestination.more)
                Card(child: ListTile(
                  leading: Icon(d.icon), title: Text(d.label),
                  subtitle: Text(d == InstituteDestination.classes && widget.classSource != null
                      ? 'Manage class catalogue' : d == InstituteDestination.payments && _obligationSource != null
                      ? 'View issued fees and actual balances' : d == InstituteDestination.students && _studentSource != null
                      ? 'Manage students and registration' : 'Module under development'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _select(d),
                )),
            const SizedBox(height: 16),
            DashboardSummary(source: widget.dashboardSource,
              instituteId: institute.id, timezone: institute.timezone),
          ] else if (_selected == InstituteDestination.more) ...[
            Text('Account and institute', style: theme.textTheme.titleLarge),
            ListTile(leading: const Icon(Icons.person_outline),
              title: Text(widget.email), subtitle: Text(institute.roleLabel)),
            ListTile(leading: const Icon(Icons.school_outlined),
              title: Text(institute.name), subtitle: Text(institute.code)),
            if (widget.onSwitch != null)
              ListTile(leading: const Icon(Icons.swap_horiz),
                title: const Text('Switch institute'), onTap: widget.onSwitch),
            ListTile(leading: const Icon(Icons.refresh),
              title: const Text('Refresh access'), onTap: widget.onRefresh),
            const Divider(),
            Text('Available modules', style: theme.textTheme.titleMedium),
            if (institute.isOwner && _teacherSource != null)
              ListTile(leading: const Icon(Icons.people_outline), title: const Text('Teachers'),
                onTap: () => setState(() => _showTeachers = true)),
            if (institute.hasPermission('PAYMENT_RECORD')&&_monthlyFeeSource!=null)
              MonthlyFeePolicySection(key:ValueKey('institute-policy-${institute.id}'),
                source:_monthlyFeeSource,instituteId:institute.id,
                timezone:institute.timezone,isOwner:institute.isOwner),
            if (institute.hasPermission('PAYMENT_RECORD'))
              ListTile(leading:const Icon(Icons.payments_outlined),title:const Text('Fee obligations & balances'),
                onTap:()=>_select(InstituteDestination.payments)),
            if (institute.hasPermission('ATTENDANCE_RECORD')) _planned('Attendance', Icons.fact_check_outlined),
            if (institute.hasPermission('REPORT_VIEW') || institute.hasPermission('REPORT_EXPORT'))
              _planned('Reports', Icons.bar_chart),
            if (institute.hasPermission('RECIPIENT_MANAGE')) _planned('Recipients', Icons.contacts_outlined),
            if (institute.hasPermission('NOTIFICATION_MANAGE')) _planned('Notifications', Icons.notifications_outlined),
            if (institute.hasPermission('STAFF_MANAGE')) _planned('Staff management', Icons.manage_accounts_outlined),
            if (institute.hasPermission('INSTITUTE_SETTINGS')) _planned('Institute settings', Icons.settings_outlined),
            ExpansionTile(
              title: const Text('Access permissions'),
              children: [
                for (final code in InstituteContext.ownerPermissions)
                  ListTile(dense: true,
                    leading: Icon(institute.hasPermission(code) ? Icons.check_circle_outline : Icons.lock_outline),
                    title: Text(code.replaceAll('_', ' '))),
              ],
            ),
            ListTile(leading: const Icon(Icons.logout),
              title: const Text('Log out'), onTap: widget.onSignOut),
          ] else ...[
            const SizedBox(height: 32),
            Icon(_selected.icon, size: 64, color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Text(_selected.label, textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 8),
            const Text('This module is not implemented yet.', textAlign: TextAlign.center),
            if (_selected == InstituteDestination.classes && !institute.isOwner)
              const Text('Class changes are restricted to owner administrators.', textAlign: TextAlign.center),
            const SizedBox(height: 24),
            OutlinedButton(onPressed: () => _select(InstituteDestination.home),
              child: const Text('Back to home')),
          ],
        ],
      ),
    ));
  }

  Widget _planned(String label, IconData icon) => ListTile(
    leading: Icon(icon), title: Text(label),
    subtitle: const Text('Coming later'), enabled: false,
  );
}
