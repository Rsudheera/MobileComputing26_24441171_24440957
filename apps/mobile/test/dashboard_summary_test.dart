import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tuition_mobile_app/features/home/data/dashboard_repository.dart';
import 'package:tuition_mobile_app/features/home/presentation/widgets/dashboard_summary.dart';

class FakeDashboard implements DashboardSource {
  bool fail = false;
  String? requested;
  @override
  Future<DashboardData> load(String instituteId, String timezone) async {
    requested = instituteId;
    if (fail) {
      throw StateError('offline');
    }
    return const DashboardData(3, 0, [], []);
  }
}

void main() {
  testWidgets('dashboard shows real source values and retry', (tester) async {
    final source = FakeDashboard()..fail = true;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DashboardSummary(
      source: source, instituteId: 'tenant-a', timezone: 'Asia/Colombo',
    ))));
    await tester.pumpAndSettle();
    expect(find.text('Unable to load dashboard data.'), findsOneWidget);
    source.fail = false;
    await tester.tap(find.text('Retry dashboard'));
    await tester.pumpAndSettle();
    expect(source.requested, 'tenant-a');
    expect(find.text('3'), findsOneWidget);
    expect(find.text('No sessions today.'), findsOneWidget);
    expect(find.text('No upcoming sessions.'), findsOneWidget);
  });
}
