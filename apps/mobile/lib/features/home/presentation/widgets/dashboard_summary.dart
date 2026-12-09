import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../data/dashboard_repository.dart';

class DashboardSummary extends StatefulWidget {
  const DashboardSummary({super.key, required this.source, required this.instituteId,
    required this.timezone});
  final DashboardSource? source;
  final String instituteId, timezone;
  @override
  State<DashboardSummary> createState() => _DashboardSummaryState();
}

class _DashboardSummaryState extends State<DashboardSummary> {
  Future<DashboardData>? _future;
  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _future = widget.source?.load(widget.instituteId, widget.timezone);
  }

  @override
  void didUpdateWidget(covariant DashboardSummary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.instituteId != widget.instituteId ||
        oldWidget.timezone != widget.timezone || oldWidget.source != widget.source) {
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_future == null) {
      return const Text('Dashboard data source unavailable.');
    }
    return FutureBuilder<DashboardData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: Padding(padding: EdgeInsets.all(24),
            child: CircularProgressIndicator()));
        }
        if (snapshot.hasError || !snapshot.hasData) {
          return Column(children: [
            const Text('Unable to load dashboard data.'),
            OutlinedButton(onPressed: () => setState(_load), child: const Text('Retry dashboard')),
          ]);
        }
        final data = snapshot.data!;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: _metric('Active classes', data.activeClasses, Icons.menu_book_outlined)),
            Expanded(child: _metric("Today's sessions", data.todayCount, Icons.calendar_today)),
          ]),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(
            onPressed: () => setState(_load), icon: const Icon(Icons.refresh),
            label: const Text('Refresh dashboard'))),
          _section(context, "Today's sessions", data.today, 'No sessions today.'),
          if (data.todayCount > data.today.length)
            Text('Showing ${data.today.length} of ${data.todayCount} sessions.'),
          const SizedBox(height: 16),
          _section(context, 'Upcoming sessions', data.upcoming, 'No upcoming sessions.'),
          const SizedBox(height: 8),
          const Text('Student, payment and attendance statistics are not available yet.'),
        ]);
      },
    );
  }

  Widget _metric(String label, int count, IconData icon) => Card(child: Padding(
    padding: const EdgeInsets.all(12), child: Column(children: [
      Icon(icon), Text('$count', style: Theme.of(context).textTheme.headlineMedium),
      Text(label, textAlign: TextAlign.center),
    ])));

  Widget _section(BuildContext context, String title, List<DashboardSession> sessions,
      String empty) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(title, style: Theme.of(context).textTheme.titleLarge),
    if (sessions.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(empty)),
    for (final session in sessions) Card(child: ListTile(
      title: Text(session.name),
      subtitle: Text('${DateFormat('EEE, d MMM · HH:mm').format(session.start)} – ${DateFormat('HH:mm').format(session.end)}\n${session.venue} · ${session.status}'),
    )),
  ]);
}
