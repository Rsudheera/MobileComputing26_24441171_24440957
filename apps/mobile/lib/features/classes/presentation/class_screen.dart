import '../../payments/data/monthly_fee_repository.dart';
import '../../payments/presentation/monthly_fee_policy_section.dart';
import '../../enrolments/data/class_roster_repository.dart';
import '../../enrolments/presentation/class_roster_section.dart';
import '../../teachers/data/teacher_repository.dart';
import '../../teachers/data/teacher_assignment_repository.dart';
import '../../teachers/presentation/teacher_assignment_section.dart';
import '../data/session_repository.dart';
import 'session_screen.dart';
import '../data/timetable_repository.dart';
import 'timetable_screen.dart';
import '../data/fee_repository.dart';
import 'fee_screen.dart';
import 'package:flutter/material.dart';
import '../data/class_repository.dart';

class ClassScreen extends StatefulWidget {
  const ClassScreen({super.key, required this.source, required this.instituteId,
    required this.canManage, this.feeSource, this.timetableSource, this.sessionSource, this.teacherSource, this.assignmentSource, this.rosterSource, this.monthlyFeeSource, this.isOwner = false,
    this.timezone = 'Asia/Colombo'});
  final ClassSource source;
  final MonthlyFeeSource? monthlyFeeSource;
  final bool isOwner;
  final ClassRosterSource? rosterSource;
  final TeacherSource? teacherSource;
  final ClassAssignmentSource? assignmentSource;
  final String instituteId;
  final bool canManage;
  final FeeSource? feeSource;
  final TimetableSource? timetableSource;
  final SessionRepository? sessionSource;
  final String timezone;
  @override
  State<ClassScreen> createState() => _ClassScreenState();
}

class _ClassScreenState extends State<ClassScreen> {
  late Future<List<ClassRecord>> _future;
  String _search = '';
  String? _selectedClassId;
  bool _archived = false, _busy = false;
  String? _message;
  @override
  void initState() {
    super.initState();
    _reload();
  }
  void _reload() {
    _future = widget.source.load(widget.instituteId);
  }

  Future<void> _edit([ClassRecord? record]) async {
    if (!widget.canManage || _busy) { return; }
    final details = await showDialog<ClassDetails>(context: context,
      builder: (_) => ClassForm(record: record));
    if (!mounted || details == null || !widget.canManage || _busy) { return; }
    await _write(() => widget.source.save(widget.instituteId, details, classId: record?.id));
  }

  Future<void> _archive(ClassRecord record) async {
    if (!widget.canManage || _busy) { return; }
    final confirmed = await showDialog<bool>(context: context, builder: (context) =>
      AlertDialog(title: const Text('Archive class?'),
        content: Text('Archive ${record.details.name}? History is retained. Scheduled sessions and current or future teacher assignments must be resolved first.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Archive')),
        ]));
    if (!mounted || confirmed != true || !widget.canManage || _busy) { return; }
    await _write(() => widget.source.archive(widget.instituteId, record.id));
  }

  Future<void> _write(Future<void> Function() action) async {
    setState(() { _busy = true; _message = null; });
    String message;
    try {
      await action();
      message = 'Class change saved.';
    } catch (error) {
      message = classError(error);
    }
    if (!mounted) { return; }
    setState(() { _busy = false; _message = message; _reload(); });
  }

  @override
  Widget build(BuildContext context) => Center(child: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 900),
    child: Column(children: [
      Padding(padding: const EdgeInsets.all(16), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('Class catalogue', style: Theme.of(context).textTheme.titleLarge)),
            IconButton(tooltip: 'Refresh classes', onPressed: _busy ? null : () => setState(_reload),
              icon: const Icon(Icons.refresh)),
          ]),
          if (!widget.canManage) const Text('Read-only access. Only owner administrators can manage classes.'),
          if (widget.canManage) FilledButton.icon(onPressed: _busy ? null : () => _edit(),
            icon: const Icon(Icons.add), label: const Text('Create class')),
          const SizedBox(height: 12),
          TextField(decoration: const InputDecoration(labelText: 'Search classes', prefixIcon: Icon(Icons.search)),
            onChanged: (value) => setState(() => _search = value.trim().toLowerCase())),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Show archived classes'),
            value: _archived, onChanged: (value) => setState(() => _archived = value)),
          if (_busy) const LinearProgressIndicator(),
          if (_message != null) Text(_message!),
        ],
      )),
      Expanded(child: FutureBuilder<List<ClassRecord>>(future: _future, builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError || !snapshot.hasData) {
          return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('Unable to load classes.'),
            TextButton(onPressed: () => setState(_reload), child: const Text('Retry')),
          ]));
        }
        final rows = snapshot.data!.where((r) => r.archived == _archived &&
          [r.details.name, r.details.code, r.details.subject, r.details.grade, r.details.batch]
            .any((s) => s.toLowerCase().contains(_search))).toList();
        final selected = snapshot.data!.where((r) => r.id == _selectedClassId);
        if (selected.isNotEmpty) {
          final record = selected.first;
          final d = record.details;
          return ListView(padding: const EdgeInsets.all(16), children: [
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(
              onPressed: () => setState(() => _selectedClassId = null),
              icon: const Icon(Icons.arrow_back), label: const Text('Back to catalogue'))),
            Text(d.name, style: Theme.of(context).textTheme.headlineSmall),
            Text(record.archived ? 'Archived' : 'Active class'),
            const SizedBox(height: 12),
            for (final entry in <String, String>{
              'Class code': d.code, 'Subject': d.subject,
              'Grade / level': d.grade, 'Batch': d.batch,
              'Capacity': d.capacity?.toString() ?? '',
            }.entries) ListTile(title: Text(entry.key),
              subtitle: Text(entry.value.isEmpty ? 'Not specified' : entry.value)),
            if (widget.canManage && !record.archived) ...[
              OutlinedButton(onPressed: _busy ? null : () => _edit(record),
                child: const Text('Edit class details')),
              OutlinedButton(onPressed: _busy ? null : () => _archive(record),
                child: const Text('Archive class')),
            ],
            const Divider(),
            if(widget.rosterSource!=null)
              ClassRosterSection(key:ValueKey('roster-${record.id}'),
                source:widget.rosterSource!,instituteId:widget.instituteId,
                classId:record.id,timezone:widget.timezone),
            if (widget.canManage && widget.teacherSource != null && widget.assignmentSource != null)
              TeacherAssignmentSection.forClass(key: ValueKey('teachers-${record.id}'),
                source: widget.assignmentSource!, teachers: widget.teacherSource!,
                instituteId: widget.instituteId, classId: record.id, timezone: widget.timezone,
                canManage: !record.archived && !_busy),
            if(widget.monthlyFeeSource!=null)
              MonthlyFeePolicySection(key:ValueKey('policy-${record.id}'),
                source:widget.monthlyFeeSource!,instituteId:widget.instituteId,
                classId:record.id,timezone:widget.timezone,
                isOwner:widget.isOwner&&!record.archived),
            if (widget.feeSource != null)
              FeeScreen(key: ValueKey('fees-${record.id}'), source: widget.feeSource!,
                instituteId: widget.instituteId, classId: record.id,
                timezone: widget.timezone, canManage: widget.canManage && !record.archived && !_busy),
            if (widget.timetableSource != null)
              TimetableScreen(key: ValueKey('timetable-${record.id}'), source: widget.timetableSource!,
                instituteId: widget.instituteId, classId: record.id,
                timezone: widget.timezone, canManage: widget.canManage && !record.archived && !_busy),
            if (widget.sessionSource != null)
              SessionScreen(key: ValueKey('sessions-${record.id}'), source: widget.sessionSource!,
                instituteId: widget.instituteId, classId: record.id, timezone: widget.timezone,
                isOwner: widget.canManage, canManage: widget.canManage && !record.archived && !_busy),
          ]);
        }
        if (rows.isEmpty) {
          return const Center(child: Text('No matching classes.'));
        }
        return ListView.builder(padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: rows.length, itemBuilder: (context, index) {
            final row = rows[index], d = row.details;
            return Card(child: ListTile(
              title: Text(d.name),
              onTap: () => setState(() => _selectedClassId = row.id),
              subtitle: Text([d.code, d.subject, d.grade, d.batch,
                if (d.capacity != null) 'Capacity: ${d.capacity}',
                if (row.archived) 'Archived'].where((s) => s.isNotEmpty).join(' · ')),
              trailing: widget.canManage && !row.archived ? Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(tooltip: 'Edit class', onPressed: _busy ? null : () => _edit(row), icon: const Icon(Icons.edit_outlined)),
                IconButton(tooltip: 'Archive class', onPressed: _busy ? null : () => _archive(row), icon: const Icon(Icons.archive_outlined)),
              ]) : null,
            ));
          });
      })),
    ]),
  ));
}

class ClassForm extends StatefulWidget {
  const ClassForm({super.key, this.record});
  final ClassRecord? record;
  @override
  State<ClassForm> createState() => _ClassFormState();
}

class _ClassFormState extends State<ClassForm> {
  final _key = GlobalKey<FormState>();
  late final List<TextEditingController> _fields;
  @override
  void initState() {
    super.initState();
    final d = widget.record?.details;
    _fields = [d?.name, d?.code, d?.subject, d?.grade, d?.batch, d?.capacity?.toString()]
      .map((v) => TextEditingController(text: v ?? '')).toList();
  }
  @override
  void dispose() {
    for (final c in _fields) {
      c.dispose();
    }
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.record == null ? 'Create class' : 'Edit class'),
    content: SizedBox(width: 440, child: SingleChildScrollView(child: Form(key: _key,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < 6; i++) Padding(padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(controller: _fields[i],
            decoration: InputDecoration(labelText: ['Class name', 'Class code', 'Subject', 'Grade / level', 'Batch', 'Capacity'][i]),
            keyboardType: i == 5 ? TextInputType.number : TextInputType.text,
            validator: (value) {
              final v = value?.trim() ?? '';
              if (i < 3 && v.isEmpty) { return 'Required'; }
              if (i < 5 && v.runes.length > [200,50,120,100,100][i]) { return 'Too long'; }
              if (i == 5 && v.isNotEmpty) {
                final n = int.tryParse(v);
                if (n == null || n <= 0 || n > 2147483647) { return 'Enter a positive whole number'; }
              }
              return null;
            })),
        const Text('Configure fees, timetable and teachers from class details after saving.'),
      ])))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      TextButton(onPressed: () {
        if (!_key.currentState!.validate()) { return; }
        Navigator.pop(context, ClassDetails(name: _fields[0].text, code: _fields[1].text,
          subject: _fields[2].text, grade: _fields[3].text, batch: _fields[4].text,
          capacity: int.tryParse(_fields[5].text.trim())));
      }, child: const Text('Save')),
    ],
  );
}
