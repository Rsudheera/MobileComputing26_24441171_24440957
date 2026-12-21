import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../data/attendance_correction_repository.dart';
import '../data/attendance_correction_intent_store.dart';
import '../data/session_attendance_register_repository.dart';

/// Only finalized sessions have audited correction support. All versions and
/// authorization are validated again by the server at write time.
class AttendanceCorrectionScreen extends StatefulWidget {
  const AttendanceCorrectionScreen({
    super.key, required this.source, required this.intentStore,
    required this.instituteId, required this.classId,
    required this.sessionId, required this.accountId,
    required this.classLabel, required this.sessionLabel,
    required this.student,
  });

  final AttendanceCorrectionSource source;
  final AttendanceCorrectionIntentStore intentStore;
  final String instituteId, classId, sessionId, accountId;
  final String classLabel, sessionLabel;
  final RegisterStudent student;

  @override
  State<AttendanceCorrectionScreen> createState() =>
      _AttendanceCorrectionScreenState();
}

class _AttendanceCorrectionScreenState
    extends State<AttendanceCorrectionScreen> with WidgetsBindingObserver {
  final _reason = TextEditingController();
  final _history = <AttendanceCorrection>[];
  AttendanceCorrectionHistory? _lastPage;
  CorrectionIntent? _pending;
  String? _message;
  bool _loading = true, _writing = false, _reviewed = false,
      _stale = false, _changed = false;
  int _epoch = 0;
  String get _opposite =>
      widget.student.status == 'PRESENT' ? 'ABSENT' : 'PRESENT';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initialize();
  }

  @override
  void didUpdateWidget(covariant AttendanceCorrectionScreen old) {
    super.didUpdateWidget(old);
    if (old.accountId != widget.accountId ||
        old.instituteId != widget.instituteId ||
        old.classId != widget.classId ||
        old.sessionId != widget.sessionId ||
        old.student.attendanceId != widget.student.attendanceId ||
        old.student.correctionVersion != widget.student.correctionVersion ||
        old.student.status != widget.student.status ||
        old.source != widget.source || old.intentStore != widget.intentStore) {
      _reason.clear();
      _reviewed = false;
      _stale = false;
      _initialize();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _epoch++;
      if (mounted) {
        setState(() {
          _loading = false;
          _writing = false;
          _pending = null;
          _history.clear();
          _lastPage = null;
          _reviewed = false;
          _stale = true;
          _message = 'Attendance context expired. Reopen this screen and '
              'reconcile the correction before continuing.';
        });
      }
    }
  }

  @override
  void dispose() {
    _epoch++;
    _reason.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool _current(int epoch, String account, String attendanceId) =>
      mounted && epoch == _epoch && widget.accountId == account &&
      widget.student.attendanceId == attendanceId;

  Future<void> _initialize() async {
    final epoch = ++_epoch;
    final account = widget.accountId;
    final attendance = widget.student.attendanceId!;
    setState(() {
      _loading = true;
      _pending = null;
      _history.clear();
      _lastPage = null;
      _message = null;
    });
    try {
      final pending = await widget.intentStore.read(
        account, widget.instituteId, widget.classId,
        widget.sessionId, attendance);
      if (!_current(epoch, account, attendance)) return;
      setState(() => _pending = pending);
      await _loadHistory(epoch: epoch, before: null);
    } catch (_) {
      if (_current(epoch, account, attendance)) {
        setState(() {
          _stale = true;
          _message = 'Could not safely load pending corrections or history. '
              'Do not submit a new correction.';
        });
      }
    } finally {
      if (_current(epoch, account, attendance)) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _loadHistory({required int epoch, int? before}) async {
    final attendance = widget.student.attendanceId!;
    final account = widget.accountId;
    final result = await widget.source.history(
      widget.instituteId, widget.classId, widget.sessionId,
      attendance, beforeVersion: before);
    if (!_current(epoch, account, attendance)) return;
    setState(() {
      if (before == null) _history.clear();
      final existing = _history.map((x) => x.version).toSet();
      for (final item in result.items) {
        if (existing.add(item.version)) _history.add(item);
      }
      _lastPage = result;
    });
  }

  Future<void> _refreshHistory() async {
    if (_loading || _writing) return;
    final epoch = ++_epoch;
    setState(() {
      _loading = true;
      _message = null;
    });
    try {
      await _loadHistory(epoch: epoch, before: null);
    } catch (_) {
      if (mounted && epoch == _epoch) {
        setState(() => _message = 'History unavailable. Retry when online.');
      }
    } finally {
      if (mounted && epoch == _epoch) setState(() => _loading = false);
    }
  }

  Future<void> _more() async {
    final next = _lastPage?.nextBeforeVersion;
    if (_loading || _writing || next == null) return;
    final epoch = _epoch;
    setState(() => _loading = true);
    try {
      await _loadHistory(epoch: epoch, before: next);
    } catch (_) {
      if (mounted && epoch == _epoch) {
        setState(() => _message = 'Could not load older corrections.');
      }
    } finally {
      if (mounted && epoch == _epoch) setState(() => _loading = false);
    }
  }

  Future<void> _confirmNew() async {
    if (_loading || _writing || _stale || _pending != null ||
        !_reviewed || !validCorrectionReason(_reason.text)) { return; }
    final text = _reason.text.trim();
    final account = widget.accountId;
    final attendance = widget.student.attendanceId!;
    final epoch = _epoch;
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm audited correction?'),
        content: Text('${widget.student.code} · ${widget.student.name}\n'
          '${widget.student.status} → $_opposite\n'
          'Reason: $text\n\n'
          'This changes the effective attendance status, not the '
          'original scan or finalization record.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm correction')),
        ],
      ),
    );
    if (approved != true || !_current(epoch, account, attendance) ||
        _pending != null || _writing || _stale) { return; }
    final intent = CorrectionIntent(
      requestId: const Uuid().v4(),
      accountId: account, instituteId: widget.instituteId,
      classId: widget.classId, sessionId: widget.sessionId,
      attendanceId: attendance,
      expectedVersion: widget.student.correctionVersion,
      correctedStatus: _opposite, reason: text);
    // Persist *before* sending. If persistence fails, do not risk a write.
    setState(() => _writing = true);
    try {
      await widget.intentStore.write(intent);
      if (!_current(epoch, account, attendance)) return;
      setState(() => _pending = intent);
      await _submit(intent, epoch);
    } catch (_) {
      if (_current(epoch, account, attendance)) {
        setState(() {
          _stale = true;
          _message = 'Could not safely persist or submit correction. '
              'Reopen and reconcile pending intent before continuing.';
        });
      }
    } finally {
      if (_current(epoch, account, attendance)) {
        setState(() => _writing = false);
      }
    }
  }

  Future<void> _retryPending() async {
    final intent = _pending;
    if (intent == null || _loading || _writing || _stale) return;
    final epoch = _epoch;
    setState(() => _writing = true);
    try {
      await _submit(intent, epoch);
    } finally {
      if (mounted && epoch == _epoch) setState(() => _writing = false);
    }
  }

  Future<void> _submit(CorrectionIntent intent, int epoch) async {
    try {
      final outcome = await widget.source.correct(intent);
      if (!_current(epoch, intent.accountId, intent.attendanceId)) return;
      final notice = correctionOutcomeMessage(outcome);
      // A server-reported outcome is definitive. Network errors are not.
      await widget.intentStore.clear(
        intent.accountId, intent.instituteId, intent.classId,
        intent.sessionId, intent.attendanceId);
      if (!_current(epoch, intent.accountId, intent.attendanceId)) return;
      setState(() {
        _pending = null;
        _message = notice;
        _reviewed = false;
        _reason.clear();
        _stale = true; // Register version must be refreshed before another edit.
        _changed = outcome.acknowledged;
      });
      try {
        await _loadHistory(epoch: epoch, before: null);
      } catch (_) {
        if (_current(epoch, intent.accountId, intent.attendanceId)) {
          setState(() => _message = '$notice History refresh unavailable.');
        }
      }
    } catch (error) {
      if (_current(epoch, intent.accountId, intent.attendanceId)) {
        setState(() => _message = correctionErrorMessage(error));
      }
      // Keep encrypted exact UUID/payload for a deliberate safe retry.
    }
  }

  @override
  Widget build(BuildContext context) {
    final student = widget.student;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Attendance correction'),
        actions: [
          IconButton(
            tooltip: 'Return to register',
            onPressed: () => Navigator.of(context).pop(_changed),
            icon: const Icon(Icons.close)),
        ],
      ),
      body: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780),
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text('${student.code} · ${student.name}',
            style: Theme.of(context).textTheme.titleLarge),
          Text(widget.classLabel),
          Text(widget.sessionLabel),
          const SizedBox(height: 12),
          Text('Effective attendance: ${student.status} '
            '· Correction version: ${student.correctionVersion}'),
          Text('Original method: ${student.method ?? 'Unknown'} '
            '· Recorded at: ${student.recordedAt ?? 'Unknown'}'),
          const Text('Corrections are append-only. Original QR/manual/absence '
            'evidence and session closure remain unchanged.'),
          if (_loading || _writing) const LinearProgressIndicator(),
          if (_message != null) Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(_message!, key: const ValueKey('correction-status'))),
          if (_pending != null) ...[
            const SizedBox(height: 12),
            Text('Unresolved correction request: '
              '${_pending!.correctedStatus} · ${_pending!.reason}'),
            const Text('Review current register and history before retrying. '
              'Retry sends the identical saved request ID and payload.'),
            OutlinedButton(
              key: const ValueKey('retry-correction'),
              onPressed: _loading || _writing || _stale ? null : _retryPending,
              child: const Text('Retry exact pending request')),
          ],
          if (!_stale && _pending == null &&
              (student.status == 'PRESENT' || student.status == 'ABSENT')) ...[
            const SizedBox(height: 16),
            Text('Change to $_opposite',
              style: Theme.of(context).textTheme.titleMedium),
            if (_opposite == 'PRESENT')
              const Text('Present correction requires payment fully settled '
                'by the original session closure. Current PAID status '
                'alone does not prove historical entitlement.'),
            TextField(
              controller: _reason,
              maxLength: 240,
              maxLines: 3,
              key: const ValueKey('correction-reason'),
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Correction reason (5–240 characters)',
                hintText: 'Describe the factual recording mistake',
                border: OutlineInputBorder()),
            ),
            CheckboxListTile(
              key: const ValueKey('correction-reviewed'),
              value: _reviewed,
              onChanged: _writing ? null :
                (value) => setState(() => _reviewed = value == true),
              title: const Text('I verified the student and the factual '
                'reason for this correction.'),
            ),
            FilledButton(
              key: const ValueKey('submit-correction'),
              onPressed: _writing || _loading || !_reviewed ||
                  !validCorrectionReason(_reason.text)
                ? null : _confirmNew,
              child: const Text('Review and correct attendance')),
          ],
          if (_stale && _pending == null)
            const Text('Return to the session register and refresh '
              'before making any further correction.'),
          const SizedBox(height: 24),
          Row(children: [
            Expanded(child: Text('Audited correction history',
              style: Theme.of(context).textTheme.titleMedium)),
            IconButton(
              tooltip: 'Refresh correction history',
              onPressed: _loading || _writing ? null : _refreshHistory,
              icon: const Icon(Icons.refresh)),
          ]),
          if (_history.isEmpty && !_loading)
            const Text('No correction events found. The original '
              'attendance record is preserved.'),
          for (final entry in _history)
            Card(child: ListTile(
              title: Text('Version ${entry.version}: '
                '${entry.fromStatus} → ${entry.toStatus}'),
              subtitle: Text('${entry.reason}\n'
                'At: ${entry.correctedAt} · Actor: ${entry.actorId}'),
              isThreeLine: true,
            )),
          if (_lastPage?.hasMore == true)
            OutlinedButton(
              onPressed: _loading || _writing ? null : _more,
              child: const Text('Load older corrections')),
        ]),
      )),
    );
  }
}
