import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../../classes/data/class_repository.dart';
import '../data/teacher_assignment_repository.dart';
import '../data/teacher_repository.dart';

class TeacherAssignmentSection extends StatefulWidget {
  const TeacherAssignmentSection({super.key, required this.source, required ClassSource this.classes,
    required this.instituteId, required String this.teacherId, required this.timezone,
    required this.canManage}) : teachers = null, classId = null;
  const TeacherAssignmentSection.forClass({super.key, required ClassAssignmentSource source,
    required TeacherSource this.teachers, required this.instituteId, required String this.classId,
    required this.timezone, required this.canManage}) : source = source, classes = null, teacherId = null;
  final TeacherAssignmentSource source;
  final ClassSource? classes;
  final TeacherSource? teachers;
  final String? teacherId, classId;
  final String instituteId, timezone;
  final bool canManage;

  @override
  State<TeacherAssignmentSection> createState() => _TeacherAssignmentSectionState();
}

class _AssignmentChoice {
  const _AssignmentChoice(this.id, this.code, this.name, this.active);
  final String id, code, name;
  final bool active;
}

class _AssignmentData {
  const _AssignmentData(this.assignments, this.classes);
  final List<TeacherAssignment> assignments;
  final List<_AssignmentChoice> classes;
}

class _TeacherAssignmentSectionState extends State<TeacherAssignmentSection> {
  late Future<_AssignmentData> _future;
  bool _busy = false;
  String _message = '';
  String get _today => DateFormat('yyyy-MM-dd').format(tz.TZDateTime.now(tz.getLocation(widget.timezone)));

  @override
  void initState() {
    super.initState();
    tzdata.initializeTimeZones();
    _future = _load();
  }

  Future<_AssignmentData> _load() async {
    if (widget.classId != null) {
      final assignments = await (widget.source as ClassAssignmentSource).loadForClass(widget.instituteId, widget.classId!);
      final teachers = await widget.teachers!.load(widget.instituteId);
      return _AssignmentData(assignments, teachers.map((t) => _AssignmentChoice(t.id, t.details.code, t.details.name, t.active)).toList());
    }
    final assignments = await widget.source.load(widget.instituteId, widget.teacherId!);
    final classes = await widget.classes!.load(widget.instituteId);
    return _AssignmentData(assignments, classes.map((c) => _AssignmentChoice(c.id, c.details.code, c.details.name, !c.archived)).toList());
  }

  void _refresh() => setState(() => _future = _load());

  Future<void> _write(Future<void> Function() action) async {
    if (_busy || !widget.canManage) return;
    setState(() { _busy = true; _message = ''; });
    String message;
    try {
      await action();
      message = 'Assignments updated.';
    } catch (error) {
      message = assignmentError(error);
    }
    if (!mounted) return;
    setState(() { _busy = false; _message = message; _future = _load(); });
  }

  Future<void> _assign(List<_AssignmentChoice> classes) async {
    final input = await showDialog<_AssignmentInput>(context: context,
      builder: (_) => _AssignmentForm(classes: classes, today: _today, forClass: widget.classId != null));
    if (!mounted || input == null) return;
    await _write(() => widget.source.assign(widget.instituteId, widget.teacherId ?? input.classId,
      widget.classId ?? input.classId, input.from, input.to));
  }

  Future<void> _end(TeacherAssignment assignment) async {
    final today = _today;
    final earliest = assignment.from.compareTo(today) > 0 ? assignment.from : today;
    final latest = assignment.to ?? '9999-12-31';
    if (earliest.compareTo(latest) >= 0) return;
    final date = await showDatePicker(context: context, initialDate: DateTime.parse(earliest),
      firstDate: DateTime.parse(earliest), lastDate: DateTime.parse(latest).subtract(const Duration(days: 1)),
      helpText: 'Select exclusive end date');
    if (!mounted || date == null || !widget.canManage) return;
    final end = DateFormat('yyyy-MM-dd').format(date);
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(end == assignment.from ? 'Cancel assignment?' : 'End assignment?'),
      content: Text('Effective end: $end (exclusive). History will be retained.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Back')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Confirm')),
      ],
    ));
    if (!mounted || confirmed != true) return;
    await _write(() => widget.source.end(widget.instituteId, assignment.id, end));
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    const Divider(),
    Row(children: [
      Expanded(child: Text(widget.classId == null ? 'Assigned classes' : 'Assigned teachers', style: Theme.of(context).textTheme.titleLarge)),
      IconButton(tooltip: 'Refresh assignments', onPressed: _busy ? null : _refresh, icon: const Icon(Icons.refresh)),
    ]),
    const Text('Dates use the institute timezone. End dates are exclusive.'),
    if (_message.isNotEmpty) Text(_message),
    if (_busy) const LinearProgressIndicator(),
    FutureBuilder<_AssignmentData>(future: _future, builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      if (snapshot.hasError || !snapshot.hasData) {
        return Column(children: [const Text('Unable to load assignments or related records.'),
          TextButton(onPressed: _refresh, child: const Text('Retry assignments'))]);
      }
      final data = snapshot.requireData;
      final active = data.classes.where((c) => c.active).toList();
      final byId = {for (final c in data.classes) c.id: c};
      final today = _today;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (widget.canManage)
          FilledButton.icon(onPressed: _busy || active.isEmpty ? null : () => _assign(active),
            icon: const Icon(Icons.add), label: Text(widget.classId == null ? 'Assign class' : 'Assign teacher')),
        if (widget.canManage && active.isEmpty) Text(widget.classId == null ? 'Create an active class before assigning.' : 'Register an active teacher before assigning.'),
        if (data.assignments.isEmpty) const Text('No assignments.'),
        for (final status in ['Current', 'Upcoming', 'Historical', 'Cancelled / zero-day'])
          if (data.assignments.any((a) => a.status(today) == status)) ...[
            Padding(padding: const EdgeInsets.only(top: 12), child: Text(status, style: Theme.of(context).textTheme.titleMedium)),
            for (final a in data.assignments.where((a) => a.status(today) == status))
              Card(child: ListTile(
                title: Text(byId[widget.classId == null ? a.classId : a.teacherId]?.name ?? 'Record unavailable'),
                subtitle: Text('${byId[widget.classId == null ? a.classId : a.teacherId]?.code ?? 'Unknown code'}\n${a.from} → ${a.to ?? 'Open-ended'}'),
                trailing: widget.canManage && a.canEnd(today)
                  ? TextButton(onPressed: _busy ? null : () => _end(a), child: const Text('End'))
                  : null,
              )),
          ],
      ]);
    }),
  ]);
}

class _AssignmentInput {
  const _AssignmentInput(this.classId, this.from, this.to);
  final String classId, from;
  final String? to;
}

class _AssignmentForm extends StatefulWidget {
  const _AssignmentForm({required this.classes, required this.today, required this.forClass});
  final bool forClass;
  final List<_AssignmentChoice> classes;
  final String today;
  @override
  State<_AssignmentForm> createState() => _AssignmentFormState();
}

class _AssignmentFormState extends State<_AssignmentForm> {
  String? _classId, _to;
  late String _from = widget.today;
  String _error = '';

  Future<void> _pick(bool end) async {
    final first = DateTime.parse(end ? _from : widget.today);
    final min = end ? DateTime(first.year, first.month, first.day + 1) : first;
    final max = DateTime(9999, 12, 31);
    if (min.isAfter(max)) return;
    final old = DateTime.parse(end ? _to ?? DateFormat('yyyy-MM-dd').format(min) : _from);
    final date = await showDatePicker(context: context, initialDate: old.isBefore(min) ? min : old,
      firstDate: min, lastDate: max);
    if (!mounted || date == null) return;
    final value = DateFormat('yyyy-MM-dd').format(date);
    setState(() {
      if (end) {
        _to = value;
      } else {
        _from = value;
        if (_to != null && _to!.compareTo(_from) <= 0) _to = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.forClass ? 'Assign teacher' : 'Assign class'),
    content: SizedBox(width: 420, child: SingleChildScrollView(child: Column(
      mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InputDecorator(decoration: InputDecoration(labelText: widget.forClass ? 'Teacher' : 'Class'),
          child: DropdownButtonHideUnderline(child: DropdownButton<String>(
            isExpanded: true, value: _classId, hint: Text(widget.forClass ? 'Select active teacher' : 'Select active class'),
            items: [for (final c in widget.classes) DropdownMenuItem(value: c.id,
              child: Text('${c.code} · ${c.name}', overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() => _classId = v),
          ))),
        ListTile(title: const Text('Effective from'), subtitle: Text(_from),
          trailing: const Icon(Icons.calendar_today), onTap: () => _pick(false)),
        ListTile(title: const Text('Effective to (exclusive)'), subtitle: Text(_to ?? 'Open-ended'),
          trailing: const Icon(Icons.calendar_today), onTap: () => _pick(true)),
        if (_to != null) TextButton(onPressed: () => setState(() => _to = null), child: const Text('Clear end date')),
        if (_error.isNotEmpty) Text(_error),
      ],
    ))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () {
        final id = _classId;
        if (id == null || !validAssignmentDates(_from, _to, widget.today)) {
          setState(() => _error = 'Select a record and valid effective dates.');
          return;
        }
        Navigator.pop(context, _AssignmentInput(id, _from, _to));
      }, child: const Text('Save assignment')),
    ],
  );
}
