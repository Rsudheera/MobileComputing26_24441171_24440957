import 'package:flutter/material.dart';
import '../data/teacher_repository.dart';
import '../data/teacher_assignment_repository.dart';
import '../../classes/data/class_repository.dart';
import 'teacher_assignment_section.dart';

class TeacherScreen extends StatefulWidget {
  const TeacherScreen({super.key, required this.source, required this.instituteId,
    required this.onBack, this.assignmentSource, this.classSource, this.timezone = 'Asia/Colombo'});
  final TeacherAssignmentSource? assignmentSource;
  final ClassSource? classSource;
  final String timezone;
  final TeacherSource source;
  final String instituteId;
  final VoidCallback onBack;

  @override
  State<TeacherScreen> createState() => _TeacherScreenState();
}

class _TeacherScreenState extends State<TeacherScreen> {
  late Future<List<TeacherRecord>> _future;
  String _search = '', _status = 'Active', _message = '';
  bool _busy = false;
  TeacherRecord? _selected;
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _future = widget.source.load(widget.instituteId);
  }

  void _refresh() {
    setState(() {
      _selected = null;
      _editing = false;
      _future = widget.source.load(widget.instituteId);
    });
  }

  Future<void> _mutate(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = ''; });
    String message;
    try {
      await action();
      message = 'Teacher directory updated.';
    } catch (error) {
      message = teacherError(error);
    }
    if (!mounted) return;
    setState(() { _busy = false; _message = message; });
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    return Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 900),
      child: ListView(padding: const EdgeInsets.all(20), children: [
        Row(children: [
          IconButton(tooltip: 'Back', onPressed: _busy ? null : () {
            if (_editing || selected != null) {
              setState(() { _editing = false; _selected = null; });
            } else {
              widget.onBack();
            }
          }, icon: const Icon(Icons.arrow_back)),
          Expanded(child: Text(_editing ? (selected == null ? 'Add teacher' : 'Edit teacher')
            : selected == null ? 'Teachers' : 'Teacher details',
            style: Theme.of(context).textTheme.headlineSmall)),
          IconButton(tooltip: 'Refresh teachers', onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh)),
        ]),
        if (_message.isNotEmpty) Padding(padding: const EdgeInsets.all(8), child: Text(_message)),
        if (_busy) const LinearProgressIndicator(),
        if (_editing)
          TeacherForm(key: ValueKey(selected?.id ?? 'new'), initial: selected?.details,
            busy: _busy, onSave: (details) => _mutate(() => widget.source.save(
              widget.instituteId, details, teacherId: selected?.id)))
        else if (selected != null) ...[
          ListTile(title: Text(selected.details.name), subtitle: Text(selected.details.code)),
          ListTile(title: const Text('Phone'), subtitle: Text(selected.details.phone.isEmpty ? 'Not provided' : selected.details.phone)),
          ListTile(title: const Text('Email'), subtitle: Text(selected.details.email.isEmpty ? 'Not provided' : selected.details.email)),
          ListTile(title: const Text('Subjects'), subtitle: Text(selected.details.subjects.isEmpty ? 'Not provided' : selected.details.subjects.join(', '))),
          ListTile(title: const Text('Status'), subtitle: Text(selected.active ? 'Active' : 'Archived')),
          if (selected.active) ...[
            FilledButton(onPressed: _busy ? null : () => setState(() => _editing = true), child: const Text('Edit teacher')),
            OutlinedButton(onPressed: _busy ? null : () async {
              final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
                title: const Text('Archive teacher?'),
                content: const Text('The record and code will be retained. Current and future assignments must be ended first.'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                  TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Archive')),
                ],
              ));
              if (!mounted || confirmed != true) return;
              await _mutate(() => widget.source.archive(widget.instituteId, selected.id));
            }, child: const Text('Archive teacher')),
          ],
          if (widget.assignmentSource != null && widget.classSource != null)
            TeacherAssignmentSection(key: ValueKey('assignments-${selected.id}'),
              source: widget.assignmentSource!, classes: widget.classSource!,
              instituteId: widget.instituteId, teacherId: selected.id,
              timezone: widget.timezone, canManage: selected.active && !_busy),
        ] else ...[
          FilledButton.icon(onPressed: _busy ? null : () => setState(() { _selected = null; _editing = true; }),
            icon: const Icon(Icons.add), label: const Text('Add teacher')),
          const SizedBox(height: 12),
          TextField(decoration: const InputDecoration(labelText: 'Search teachers', prefixIcon: Icon(Icons.search)),
            onChanged: (value) => setState(() => _search = value)),
          Wrap(spacing: 8, children: [
            for (final status in ['Active', 'Archived', 'All'])
              ChoiceChip(label: Text(status), selected: _status == status,
                onSelected: (_) => setState(() => _status = status)),
          ]),
          FutureBuilder<List<TeacherRecord>>(future: _future, builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Column(children: [const Text('Unable to load teachers. Check your access and connection.'),
                TextButton(onPressed: _refresh, child: const Text('Retry'))]);
            }
            final records = (snapshot.data ?? []).where((r) => teacherMatches(r, _search, _status)).toList();
            if (records.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('No matching teachers.'));
            return Column(children: [
              for (final record in records)
                Card(child: ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text(record.details.name),
                  subtitle: Text('${record.details.code} · ${record.active ? 'Active' : 'Archived'}\n${record.details.subjects.join(', ')}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => setState(() { _selected = record; _message = ''; }),
                )),
            ]);
          }),
        ],
      ]),
    ));
  }
}

class TeacherForm extends StatefulWidget {
  const TeacherForm({super.key, this.initial, required this.busy, required this.onSave});
  final TeacherDetails? initial;
  final bool busy;
  final ValueChanged<TeacherDetails> onSave;
  @override
  State<TeacherForm> createState() => _TeacherFormState();
}

class _TeacherFormState extends State<TeacherForm> {
  final _key = GlobalKey<FormState>();
  late final _code = TextEditingController(text: widget.initial?.code);
  late final _name = TextEditingController(text: widget.initial?.name);
  late final _phone = TextEditingController(text: widget.initial?.phone);
  late final _email = TextEditingController(text: widget.initial?.email);
  late final _subjects = TextEditingController(text: widget.initial?.subjects.join('\n'));
  List<String> get _subjectList => _subjects.text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

  @override
  void dispose() {
    for (final controller in [_code, _name, _phone, _email, _subjects]) {
      controller.dispose();
    }
    super.dispose();
  }

  Widget _field(TextEditingController controller, String label, String? Function(String?) validator,
    {TextInputType? keyboard, int lines = 1}) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(controller: controller, enabled: !widget.busy,
        decoration: InputDecoration(labelText: label), validator: validator,
        keyboardType: keyboard, maxLines: lines),
    );

  String? _required(String? value, int max) {
    final length = (value ?? '').trim().runes.length;
    return length == 0 || length > max ? 'Enter 1–$max characters.' : null;
  }

  @override
  Widget build(BuildContext context) => Form(key: _key, child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _field(_code, 'Teacher code *', (v) => _required(v, 50)),
      _field(_name, 'Full name *', (v) => _required(v, 200)),
      _field(_phone, 'Phone (optional)', (v) => validTeacherPhone(v ?? '') ? null : 'Enter a valid local or international phone.', keyboard: TextInputType.phone),
      _field(_email, 'Email (optional)', (v) {
        final value = (v ?? '').trim();
        return value.isEmpty || (value.length <= 254 && RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value))
          ? null : 'Enter a valid email.';
      }, keyboard: TextInputType.emailAddress),
      _field(_subjects, 'Subjects (one per line, optional)', (_) =>
        _subjectList.length > 30 || _subjectList.any((s) => s.runes.length > 120)
          ? 'Maximum 30 subjects, 120 characters each.' : null, lines: 4),
      FilledButton(onPressed: widget.busy ? null : () {
        if (!_key.currentState!.validate()) return;
        widget.onSave(TeacherDetails(code: _code.text, name: _name.text,
          phone: _phone.text, email: _email.text, subjects: _subjectList));
      }, child: const Text('Save teacher')),
    ],
  ));
}
