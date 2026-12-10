import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../data/timetable_repository.dart';

class TimetableScreen extends StatefulWidget {
  const TimetableScreen({super.key, required this.source, required this.instituteId,
    required this.classId, required this.timezone, required this.canManage});
  final TimetableSource source;
  final String instituteId, classId, timezone;
  final bool canManage;
  @override
  State<TimetableScreen> createState() => _TimetableScreenState();
}
class _TimetableScreenState extends State<TimetableScreen> {
  late Future<List<ScheduleRule>> _future;
  bool _busy = false;
  String? _message;
  String get _today => DateFormat('yyyy-MM-dd').format(tz.TZDateTime.now(tz.getLocation(widget.timezone)));
  @override
  void initState() {
    super.initState();
    tzdata.initializeTimeZones();
    _reload();
  }
  void _reload() {
    _future = widget.source.load(widget.instituteId, widget.classId);
  }
  Future<void> _configure([ScheduleRule? old]) async {
    if (_busy || !widget.canManage) {
      return;
    }
    final today = DateTime.parse(_today);
    final previous = old == null ? null : DateTime.parse(old.from);
    final minimum = previous != null && !previous.isBefore(today)
      ? DateTime(previous.year, previous.month, previous.day + 1) : today;
    final rule = await showDialog<ScheduleRule>(context: context,
      builder: (_) => ScheduleForm(minimum: minimum, previous: old));
    if (!mounted || rule == null || !widget.canManage || _busy) {
      return;
    }
    setState(() { _busy = true; _message = null; });
    String message;
    try {
      await widget.source.save(widget.instituteId, widget.classId, rule, replaceId: old?.id);
      message = 'Timetable saved.';
    } catch (error) {
      message = timetableError(error);
    }
    if (!mounted) {
      return;
    }
    setState(() { _busy = false; _message = message; _reload(); });
  }
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Row(children: [
      Expanded(child: Text('Weekly timetable', style: Theme.of(context).textTheme.titleLarge)),
      IconButton(tooltip: 'Refresh timetable', onPressed: _busy ? null : () => setState(_reload),
        icon: const Icon(Icons.refresh)),
    ]),
    if (!widget.canManage) const Text('Read-only timetable.'),
    if (_busy) const LinearProgressIndicator(),
    if (_message != null) Text(_message!),
    FutureBuilder<List<ScheduleRule>>(future: _future, builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError || !snapshot.hasData) {
        return Column(children: [
          const Text('Unable to load timetable.'),
          TextButton(onPressed: () => setState(_reload), child: const Text('Retry timetable')),
        ]);
      }
      final rules = snapshot.data!;
      final today = _today;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (widget.canManage) FilledButton.icon(onPressed: _busy ? null : () => _configure(),
          icon: const Icon(Icons.add), label: const Text('Add weekly schedule')),
        if (rules.isEmpty) const Text('No timetable rules configured.'),
        for (final status in ['Current', 'Upcoming', 'Historical', 'Inactive'])
          if (rules.any((r) => r.status(today) == status)) ...[
            Padding(padding: const EdgeInsets.only(top: 12), child: Text('$status schedules')),
            for (final r in rules.where((r) => r.status(today) == status))
              Card(child: ListTile(
                title: Text('${weekdays[r.weekday - 1]} · ${r.start} – ${r.end}'),
                subtitle: Text('${r.venue}\nFrom ${r.from}${r.to == null ? " · Open ended" : " · Until ${r.to} (exclusive)"}'),
                trailing: widget.canManage && r.canReplace ? IconButton(
                  tooltip: 'Replace schedule', onPressed: _busy ? null : () => _configure(r),
                  icon: const Icon(Icons.edit_outlined)) : null,
              )),
          ],
        const Text('Weekly rules do not automatically change existing dated sessions.'),
      ]);
    }),
  ]);
}

class ScheduleForm extends StatefulWidget {
  const ScheduleForm({super.key, required this.minimum, this.previous});
  final DateTime minimum;
  final ScheduleRule? previous;
  @override
  State<ScheduleForm> createState() => _ScheduleFormState();
}
class _ScheduleFormState extends State<ScheduleForm> {
  final _key = GlobalKey<FormState>();
  late final _venue = TextEditingController(text: widget.previous?.venue ?? '');
  late final _start = TextEditingController(text: widget.previous?.start ?? '09:00');
  late final _end = TextEditingController(text: widget.previous?.end ?? '11:00');
  late int _day = widget.previous?.weekday ?? 1;
  late DateTime _date = widget.minimum;
  String? _error;
  @override
  void dispose() {
    _venue.dispose();
    _start.dispose();
    _end.dispose();
    super.dispose();
  }
  Future<void> _pickTime(TextEditingController controller) async {
    final parts = controller.text.split(':');
    final h = int.tryParse(parts.first) ?? 9;
    final m = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
    final picked = await showTimePicker(context: context,
      initialTime: TimeOfDay(hour: h.clamp(0,23).toInt(), minute: m.clamp(0,59).toInt()));
    if (mounted && picked != null) {
      controller.text = '${picked.hour.toString().padLeft(2,"0")}:${picked.minute.toString().padLeft(2,"0")}';
    }
  }
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.previous == null ? 'Add weekly schedule' : 'Replace schedule'),
    content: SizedBox(width: 420, child: SingleChildScrollView(child: Form(key: _key,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        InputDecorator(decoration: const InputDecoration(labelText: 'Weekday'),
          child: DropdownButtonHideUnderline(child: DropdownButton<int>(
            value: _day, isExpanded: true,
            items: [for (var i = 1; i <= 7; i++) DropdownMenuItem(value: i, child: Text(weekdays[i-1]))],
            onChanged: (v) => setState(() => _day = v ?? 1),
          ))),
        for (final entry in {'Start time': _start, 'End time': _end}.entries)
          TextFormField(controller: entry.value, readOnly: true,
            decoration: InputDecoration(labelText: entry.key, suffixIcon: const Icon(Icons.access_time)),
            onTap: () => _pickTime(entry.value)),
        TextFormField(controller: _venue, decoration: const InputDecoration(labelText: 'Venue'),
          validator: (v) => (v ?? '').trim().isEmpty || (v ?? '').trim().runes.length > 200
            ? 'Enter a venue of 1–200 characters' : null),
        ListTile(title: const Text('Effective from'),
          subtitle: Text(DateFormat('yyyy-MM-dd').format(_date)),
          trailing: const Icon(Icons.calendar_today),
          onTap: () async {
            final picked = await showDatePicker(context: context, initialDate: _date,
              firstDate: widget.minimum, lastDate: DateTime(9999,12,31));
            if (mounted && picked != null) {
              setState(() => _date = picked);
            }
          }),
        if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        const Text('Existing dated sessions are not changed. Replacing a rule retains its history.'),
      ])))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () {
        final error = validateSchedule(_start.text, _end.text, _venue.text);
        setState(() => _error = error);
        if (_key.currentState!.validate() && error == null) {
          Navigator.pop(context, ScheduleRule(id: '', weekday: _day, start: _start.text,
            end: _end.text, venue: _venue.text.trim(), from: DateFormat('yyyy-MM-dd').format(_date)));
        }
      }, child: const Text('Save schedule')),
    ],
  );
}
