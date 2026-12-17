import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/core/navigation/institute_destinations.dart';
import 'package:tuition_mobile_app/core/navigation/institute_shell.dart';
import 'package:tuition_mobile_app/features/institute/data/models/institute_context.dart';

InstituteContext member({bool owner = false, Set<String> grants = const {}}) =>
  InstituteContext(id: 'i', code: 'I', name: 'Test institute',
    timezone: 'Asia/Colombo', membershipId: 'm',
    role: owner ? InstituteRole.ownerAdmin : InstituteRole.adminStaff, grants: grants);

void main() {
  test('owner and staff navigation follows permissions', () {
    expect(visibleDestinations(member(owner: true)), InstituteDestination.values);
    expect(visibleDestinations(member()), [
      InstituteDestination.home, InstituteDestination.classes, InstituteDestination.more,
    ]);
    // QR session validation requires ATTENDANCE_RECORD, not payment access.
    expect(visibleDestinations(member(grants: {'PAYMENT_RECORD'})),
      contains(InstituteDestination.payments));
    expect(visibleDestinations(member(grants: {'PAYMENT_RECORD'})),
      isNot(contains(InstituteDestination.scan)));
    expect(visibleDestinations(member(grants: {'ATTENDANCE_RECORD'})),
      contains(InstituteDestination.scan));
    expect(visibleDestinations(member(grants: {'ATTENDANCE_RECORD'})),
      isNot(contains(InstituteDestination.payments)));
    expect(visibleDestinations(member(grants: {
      'PAYMENT_RECORD', 'ATTENDANCE_RECORD',
    })), containsAll([InstituteDestination.payments, InstituteDestination.scan]));
    expect(visibleDestinations(member(grants: {'ENROLMENT_MANAGE'})),
      contains(InstituteDestination.students));
  });

  testWidgets('mobile navigation and wide layout', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: InstituteShell(
      institute: member(owner: true), email: 'test@example.com',
      onRefresh: () {}, onSignOut: () {},
    )));
    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Classes'));
    await tester.pumpAndSettle();
    expect(find.text('This module is not implemented yet.'), findsOneWidget);
    tester.view.physicalSize = const Size(1200, 800);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });
}
