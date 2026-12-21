import '../data/attendance_correction_repository.dart';
import '../data/attendance_correction_intent_store.dart';
import 'attendance_correction_screen.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../data/session_attendance_register_repository.dart';
import '../data/manual_attendance_repository.dart';
import '../data/session_finalization_repository.dart';
import 'session_finalization_screen.dart';

/// Read-only current server register. No inferred absences or write actions.
class SessionAttendanceRegisterScreen extends StatefulWidget {
  const SessionAttendanceRegisterScreen({
    super.key, required this.source, required this.instituteId,
    required this.classId, required this.sessionId,
    required this.classLabel, required this.sessionLabel,
    required this.accountId, this.manualSource, this.finalizationSource,
    this.correctionSource, this.correctionStore,
  });

  final SessionAttendanceRegisterSource source;
  final ManualAttendanceSource? manualSource;
  final SessionFinalizationSource? finalizationSource;
  final AttendanceCorrectionSource? correctionSource;
  final AttendanceCorrectionIntentStore? correctionStore;
  final String instituteId, classId, sessionId, classLabel, sessionLabel,
      accountId;

  @override
  State<SessionAttendanceRegisterScreen> createState() =>
      _SessionAttendanceRegisterScreenState();
}

class _SessionAttendanceRegisterScreenState
    extends State<SessionAttendanceRegisterScreen>
    with WidgetsBindingObserver {
  final TextEditingController _searchController = TextEditingController();
  SessionAttendancePage? _page;
  final List<RegisterStudent> _items = [];
  String _search = '';
  String? _error, _notice;
  bool _busy = false, _writing = false;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reload();
  }

  @override
  void didUpdateWidget(covariant SessionAttendanceRegisterScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.instituteId != widget.instituteId ||
        oldWidget.classId != widget.classId ||
        oldWidget.sessionId != widget.sessionId ||
        oldWidget.accountId != widget.accountId ||
        oldWidget.source != widget.source ||
        oldWidget.manualSource != widget.manualSource ||
        oldWidget.finalizationSource != widget.finalizationSource ||
        oldWidget.correctionSource != widget.correctionSource ||
        oldWidget.correctionStore != widget.correctionStore) {
      _notice = null;
      _searchController.clear();
      _search = '';
      _reload();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _epoch++;
      if (mounted) {
        setState(() {
          _page = null;
          _items.clear();
          _busy = false;
          _writing = false;
          _notice = null;
          _error = 'Refresh the register after returning to the app.';
        });
      }
    }
  }

  @override
  void dispose() {
    _epoch++;
    _searchController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _markManual(RegisterStudent student) async {
    final source = widget.manualSource;
    if (source == null || _busy || _writing || _page?.available != true ||
        _page?.windowOpen != true || _page?.finalised == true ||
        student.status != 'NOT_MARKED' || !student.active ||
        !student.dateEligible || student.paymentStatus != 'PAID' ||
        !student.coverageIncludesDate) {
      return;
    }
    final epoch = _epoch;
    final institute = widget.instituteId;
    final classId = widget.classId;
    final sessionId = widget.sessionId;
    final accountId = widget.accountId;
    String? reason;
    final confirmation = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, update) =>
        AlertDialog(
          title: const Text('Confirm manual Present'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${student.code} · ${student.name}'),
              Text('Session: ${widget.sessionLabel}'),
              Text('Payment: ${student.paymentStatus} · '
                'Date eligible: ${student.dateEligible ? 'Yes' : 'No'}'),
              const SizedBox(height: 12),
              const Text('Verify the student is physically present. '
                'Manual attendance does not scan or reactivate a QR card. '
                'The server verifies payment and session eligibility again.'),
              DropdownButton<String>(
                key: const ValueKey('manual-reason'),
                hint: const Text('Required reason'),
                value: reason,
                isExpanded: true,
                items: [
                  for (final entry in manualAttendanceReasons.entries)
                    DropdownMenuItem(value: entry.key, child: Text(entry.value)),
                ],
                onChanged: (value) => update(() => reason = value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
            FilledButton(
              onPressed: reason == null ? null
                : () => Navigator.pop(ctx, reason),
              child: const Text('Record Present')),
          ],
        )),
    );
    if (!mounted || confirmation == null || _busy || _writing ||
        _page?.available != true || epoch != _epoch ||
        widget.instituteId != institute || widget.classId != classId ||
        widget.sessionId != sessionId || widget.accountId != accountId) {
      return;
    }
    setState(() {
      _writing = true;
      _notice = null;
      _error = null;
    });
    try {
      final result = await source.record(institute, classId, sessionId,
        student.id, confirmation);
      if (!mounted || epoch != _epoch || widget.instituteId != institute ||
          widget.classId != classId || widget.sessionId != sessionId ||
          widget.accountId != accountId) {
        return;
      }
      final message = manualAttendanceMessage(result);
      await _reload();
      if (mounted && widget.instituteId == institute &&
          widget.classId == classId && widget.sessionId == sessionId &&
          widget.accountId == accountId) {
        setState(() => _notice = message);
      }
    } catch (error) {
      if (mounted && epoch == _epoch) {
        final message = manualAttendanceFailure(error);
        await _reload();
        if (mounted && widget.instituteId == institute &&
            widget.classId == classId && widget.sessionId == sessionId &&
            widget.accountId == accountId) {
          setState(() => _notice = message);
        }
      }
    } finally {
      if (mounted) {
        setState(() => _writing = false);
      }
    }
  }

  void _searchNow() {
    if (_writing || _busy) {return;}
    final value = _searchController.text.trim();
    if (value.length > 120 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
      setState(() => _error = 'Search must be at most 120 characters.');
      return;
    }
    _search = value;
    _reload();
  }

  Future<void> _reload() async {
    final epoch = ++_epoch;
    setState(() {
      _page = null;
      _items.clear();
      _error = null;
      _busy = true;
    });
    await _fetch(epoch: epoch, cursor: null);
  }

  Future<void> _more() async {
    if (_busy || _writing || _page?.hasMore != true || _page?.cursor == null) {
      return;
    }
    final epoch = _epoch;
    setState(() => _busy = true);
    await _fetch(epoch: epoch, cursor: _page!.cursor);
  }

  Future<void> _fetch({
    required int epoch, required RegisterCursor? cursor,
  }) async {
    final instituteId = widget.instituteId;
    final classId = widget.classId;
    final sessionId = widget.sessionId;
    final accountId = widget.accountId;
    final search = _search;
    try {
      final result = await widget.source.load(
        instituteId, classId, sessionId,
        search: search.isEmpty ? null : search, cursor: cursor,
      );
      if (!mounted || epoch != _epoch ||
          widget.instituteId != instituteId ||
          widget.classId != classId ||
          widget.sessionId != sessionId ||
          widget.accountId != accountId || _search != search) {
        return;
      }
      setState(() {
        if (cursor != null && _page != null &&
            (_page!.sessionDate != result.sessionDate ||
             _page!.sessionStatus != result.sessionStatus)) {
          _page = null;
          _items.clear();
          _error = 'Session changed during pagination. Refresh the register.';
        } else {
          _page = result;
          if (cursor == null) {
            _items.clear();
          }
          final known = _items.map((item) => item.id).toSet();
          for (final item in result.students) {
            if (known.add(item.id)) {
              _items.add(item);
            }
          }
        }
      });
    } catch (error) {
      if (mounted && epoch == _epoch) {
        setState(() => _error = attendanceRegisterFailure(error));
      }
    } finally {
      if (mounted && epoch == _epoch) {
        setState(() => _busy = false);
      }
    }
  }

  String _displayTime(String? raw) {
    if (raw == null) {
      return 'Not recorded';
    }
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) {
      return 'Recorded time unavailable';
    }
    return DateFormat('yyyy-MM-dd HH:mm').format(parsed.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    return Scaffold(
      appBar: AppBar(title: const Text('Session attendance register')),
      body: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 850),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(widget.classLabel,
              style: Theme.of(context).textTheme.titleLarge),
            Text(widget.sessionLabel),
            const SizedBox(height: 8),
            const Text('Attendance and current payment status are separate. '
              'Not marked does not mean Absent. Manual Present requires '
              'student identity confirmation and server approval.'),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(child: TextField(
                controller: _searchController,
                maxLength: 120,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _searchNow(),
                decoration: const InputDecoration(
                  labelText: 'Search student code or name',
                  border: OutlineInputBorder(),
                ),
              )),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Search students',
                onPressed: _busy || _writing ? null : _searchNow,
                icon: const Icon(Icons.search)),
              IconButton(
                tooltip: 'Refresh register',
                onPressed: _busy || _writing ? null : _reload,
                icon: const Icon(Icons.refresh)),
            ]),
            if (_busy || _writing) const LinearProgressIndicator(),
            if (_notice != null) Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_notice!, key: const ValueKey('manual-attendance-status')),
            ),
            if (_error != null) Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, key: const ValueKey('register-error')),
            ),
            if (page != null) ...[
              const SizedBox(height: 8),
              if (!page.available)
                const Text('This session is cancelled or rescheduled. '
                  'No attendance register is available.')
              else ...[
                if (page.finalised)
                  const Text('Finalised session — viewing stored attendance '
                    'and current correction state.'),
                Text('Session date: ${page.sessionDate} · ${page.sessionStatus}'),
                Text('Check-in window: ${page.windowOpen ? 'Open' : 'Closed'} '
                  '(server status; not individual student eligibility)'),
                if (widget.finalizationSource != null &&
                    !page.finalised &&
                    (page.sessionStatus == 'SCHEDULED' ||
                     page.sessionStatus == 'COMPLETED')) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('open-finalization-review'),
                    onPressed: _busy || _writing ? null : () async {
                      final institute = widget.instituteId;
                      final classId = widget.classId;
                      final sessionId = widget.sessionId;
                      final account = widget.accountId;
                      await Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => SessionFinalizationScreen(
                          source: widget.finalizationSource!,
                          instituteId: institute,
                          classId: classId,
                          sessionId: sessionId,
                          classLabel: widget.classLabel,
                          sessionLabel: widget.sessionLabel,
                          accountId: account,
                        )));
                      if (mounted && institute == widget.instituteId &&
                          classId == widget.classId &&
                          sessionId == widget.sessionId &&
                          account == widget.accountId) {
                        await _reload();
                      }
                    },
                    icon: const Icon(Icons.fact_check_outlined),
                    label: const Text('Review session finalization'),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(spacing: 16, runSpacing: 8, children: [
                  Chip(label: Text('Roster: ${page.summary.roster}')),
                  Chip(label: Text('Date eligible: ${page.summary.dateEligible}')),
                  Chip(label: Text('Present: ${page.summary.present}')),
                  Chip(label: Text('Not marked: ${page.summary.notMarked}')),
                  Chip(label: Text('Absent: ${page.summary.absent}')),
                ]),
                Text('Search matches: ${page.matchedCount} · '
                  'Loaded: ${_items.length}'),
                const SizedBox(height: 8),
                if (_items.isEmpty && !_busy)
                  const Text('No students match this register search.'),
                for (final student in _items)
                  Card(key: ValueKey('register-student-${student.id}'),
                    child: ListTile(
                      title: Text('${student.code} · ${student.name}'),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Attendance: ${student.status.replaceAll('_', ' ')}'
                            ' · Payment: ${student.paymentStatus.replaceAll('_', ' ')}'),
                          Text('Date eligible: ${student.dateEligible ? 'Yes' : 'No'}'
                            ' · Paid snapshot includes date: '
                            '${student.coverageIncludesDate ? 'Yes' : 'No'}'),
                          if (!student.active)
                            const Text('Student archived/inactive'),
                          if (student.attendanceId != null)
                            Text('Method: ${student.method ?? 'Unknown'}'
                              ' · At: ${_displayTime(student.recordedAt)}'),
                          if (student.correctionVersion > 0)
                            Text('Corrected · Version ${student.correctionVersion}'
                              ' · Original: ${student.originalStatus ?? 'Unknown'}'),
                        ],
                      ),
                      trailing: page.finalised &&
                          widget.correctionSource != null &&
                          widget.correctionStore != null &&
                          student.attendanceId != null &&
                          (student.status == 'PRESENT' ||
                           student.status == 'ABSENT')
                        ? TextButton(
                            key: ValueKey('correction-open-${student.id}'),
                            onPressed: _busy || _writing ? null : () async {
                              final institute = widget.instituteId;
                              final classId = widget.classId;
                              final sessionId = widget.sessionId;
                              final account = widget.accountId;
                              await Navigator.of(context).push(
                                MaterialPageRoute<bool>(builder: (_) =>
                                  AttendanceCorrectionScreen(
                                    source: widget.correctionSource!,
                                    intentStore: widget.correctionStore!,
                                    instituteId: institute, classId: classId,
                                    sessionId: sessionId, accountId: account,
                                    classLabel: widget.classLabel,
                                    sessionLabel: widget.sessionLabel,
                                    student: student,
                                  )));
                              if (mounted && institute == widget.instituteId &&
                                  classId == widget.classId &&
                                  sessionId == widget.sessionId &&
                                  account == widget.accountId) {
                                await _reload();
                              }
                            },
                            child: const Text('History / Correct'))
                        : widget.manualSource != null &&
                            page.windowOpen && !page.finalised &&
                            student.status == 'NOT_MARKED' &&
                            student.active && student.dateEligible &&
                            student.paymentStatus == 'PAID' &&
                            student.coverageIncludesDate
                          ? TextButton(
                              key: ValueKey('manual-mark-${student.id}'),
                              onPressed: _busy || _writing ? null
                                  : () => _markManual(student),
                              child: const Text('Mark Present'))
                          : null,
                      isThreeLine: true,
                      leading: Icon(student.status == 'PRESENT'
                        ? Icons.check_circle_outline
                        : student.status == 'ABSENT'
                          ? Icons.highlight_off_outlined
                          : Icons.radio_button_unchecked),
                    )),
                if (page.hasMore)
                  OutlinedButton(
                    onPressed: _busy || _writing ? null : _more,
                    child: const Text('Load more students')),
                const SizedBox(height: 12),
                const Text('Manual attendance is confirmed only by a server '
                  'RECORDED or ALREADY_MARKED response. On connection loss, '
                  'refresh the register before retrying.'),
                const Text('Totals cover the entire session register, not '
                  'just the loaded page or current search. Payment is '
                  'the current settlement status, not historic proof of '
                  'eligibility or a fee override.'),
              ],
            ],
          ],
        ),
      )),
    );
  }
}
