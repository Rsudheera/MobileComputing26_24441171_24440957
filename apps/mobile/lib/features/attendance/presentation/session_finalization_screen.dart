import 'package:flutter/material.dart';
import '../data/session_finalization_repository.dart';

/// Explicit, nonbinding preview followed by an administrator-confirmed
/// atomic server finalization. Never infers that a scheduled lesson was held.
class SessionFinalizationScreen extends StatefulWidget {
  const SessionFinalizationScreen({
    super.key, required this.source, required this.instituteId,
    required this.classId, required this.sessionId,
    required this.classLabel, required this.sessionLabel,
    required this.accountId,
  });
  final SessionFinalizationSource source;
  final String instituteId, classId, sessionId, classLabel, sessionLabel,
      accountId;

  @override
  State<SessionFinalizationScreen> createState() =>
      _SessionFinalizationScreenState();
}

class _SessionFinalizationScreenState extends State<SessionFinalizationScreen>
    with WidgetsBindingObserver {
  FinalizationResult? _preview, _confirmed;
  String? _message;
  bool _loading = false, _writing = false;
  bool _rosterReviewed = false, _sessionHeld = false;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadPreview();
  }

  @override
  void didUpdateWidget(covariant SessionFinalizationScreen old) {
    super.didUpdateWidget(old);
    if (old.instituteId != widget.instituteId ||
        old.classId != widget.classId ||
        old.sessionId != widget.sessionId ||
        old.accountId != widget.accountId ||
        old.source != widget.source) {
      _loadPreview();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      final wasWriting = _writing;
      _epoch++;
      if (mounted) {
        setState(() {
          _preview = null;
          _confirmed = null;
          _loading = false;
          _writing = false;
          _rosterReviewed = false;
          _sessionHeld = false;
          _message = wasWriting
              ? 'Finalization outcome unknown after app interruption. '
                'Refresh the register and preview before any retry.'
              : 'Preview expired after app interruption. Refresh and '
                'review the roster again before finalization.';
        });
      }
    }
  }

  @override
  void dispose() {
    _epoch++;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool _scopeValid(int epoch, String institute, String classId,
      String sessionId, String accountId) =>
    mounted && _epoch == epoch &&
    widget.instituteId == institute && widget.classId == classId &&
    widget.sessionId == sessionId && widget.accountId == accountId;

  Future<void> _loadPreview() async {
    if (_writing) return;
    final epoch = ++_epoch;
    final institute = widget.instituteId, classId = widget.classId,
        sessionId = widget.sessionId, accountId = widget.accountId;
    setState(() {
      _preview = null;
      _confirmed = null;
      _rosterReviewed = false;
      _sessionHeld = false;
      _message = null;
      _loading = true;
    });
    try {
      final result = await widget.source.preview(institute, classId, sessionId);
      if (!_scopeValid(epoch, institute, classId, sessionId, accountId)) return;
      setState(() {
        if (result.ready) {
          _preview = result;
        } else if (result.completed) {
          _confirmed = result;
          _message = finalizationStatusMessage(result.status);
        } else {
          _message = finalizationStatusMessage(result.status);
        }
      });
    } catch (error) {
      if (_scopeValid(epoch, institute, classId, sessionId, accountId)) {
        setState(() => _message = finalizationFailure(error));
      }
    } finally {
      if (_scopeValid(epoch, institute, classId, sessionId, accountId)) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _finalize() async {
    final preview = _preview;
    if (_loading || _writing || preview == null || !preview.ready ||
        !_rosterReviewed || !_sessionHeld || preview.previewToken == null) {
      return;
    }
    final epoch = _epoch;
    final institute = widget.instituteId, classId = widget.classId,
        sessionId = widget.sessionId, accountId = widget.accountId;
    // A final, explicit action is required after reviewing the entire
    // unfiltered server manifest. No automatic closure on preview.
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Finalize this held session?'),
        content: Text('Confirm the lesson actually took place. '
          'The session will be closed and ${preview.counts!.notMarked} '
          'reviewed Not marked students will be recorded Absent. '
          'This cannot be undone from this screen; later corrections '
          'require a separately audited process.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Finalize session')),
        ],
      ),
    );
    if (approved != true ||
        !_scopeValid(epoch, institute, classId, sessionId, accountId) ||
        !_rosterReviewed || !_sessionHeld ||
        !identical(preview, _preview) || _writing) {
      return;
    }
    setState(() {
      _writing = true;
      _message = null;
    });
    try {
      final result = await widget.source.finalize(
        institute, classId, sessionId, preview.previewToken!,
        heldConfirmed: true);
      if (!_scopeValid(epoch, institute, classId, sessionId, accountId)) return;
      if (result.completed) {
        setState(() {
          _confirmed = result;
          _preview = null;
          _rosterReviewed = false;
          _sessionHeld = false;
          _message = finalizationStatusMessage(result.status);
        });
      } else {
        // Includes PREVIEW_CHANGED: do not reuse the original fingerprint.
        setState(() {
          _preview = null;
          _rosterReviewed = false;
          _sessionHeld = false;
          _message = finalizationStatusMessage(result.status);
        });
      }
    } catch (error) {
      if (_scopeValid(epoch, institute, classId, sessionId, accountId)) {
        setState(() {
          _preview = null;
          _rosterReviewed = false;
          _sessionHeld = false;
          _message = finalizationFailure(error);
        });
      }
    } finally {
      if (_scopeValid(epoch, institute, classId, sessionId, accountId)) {
        setState(() => _writing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final confirmed = _confirmed;
    return Scaffold(
      appBar: AppBar(title: const Text('Finalize attendance')),
      body: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(widget.classLabel,
              style: Theme.of(context).textTheme.titleLarge),
            Text(widget.sessionLabel),
            const SizedBox(height: 8),
            const Text('Finalization is irreversible here. The lesson must '
              'actually have taken place. An ended scheduled session '
              'is not proof that a lesson was held.'),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _loading || _writing ? null : _loadPreview,
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh finalization preview')),
            if (_loading || _writing) const LinearProgressIndicator(),
            if (_message != null)
              Padding(padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(_message!, key: const ValueKey('finalization-status'))),
            if (confirmed?.completed == true) ...[
              const SizedBox(height: 8),
              Card(child: ListTile(
                leading: const Icon(Icons.verified_outlined),
                title: Text(confirmed!.status == 'FINALIZED'
                  ? 'Finalization confirmed' : 'Previously finalized'),
                subtitle: Text('Present: ${confirmed.counts!.present} · '
                  'Absent: ${confirmed.counts!.absent} · '
                  'Roster: ${confirmed.counts!.roster}\n'
                  'Finalized at: ${confirmed.finalisedAt}'),
              )),
              const Text('Refresh the attendance register to see the '
                'current effective statuses. Finalization summaries '
                'are the original closure record.'),
            ],
            if (preview != null && preview.ready) ...[
              const SizedBox(height: 12),
              Text('Preview for ${preview.sessionDate}',
                style: Theme.of(context).textTheme.titleMedium),
              const Text('Nonbinding review. The server will recheck '
                'this exact roster before committing.'),
              Wrap(spacing: 8, children: [
                Chip(label: Text('Roster: ${preview.counts!.roster}')),
                Chip(label: Text('Present: ${preview.counts!.present}')),
                Chip(label: Text('Will become Absent: ${preview.counts!.notMarked}')),
              ]),
              const SizedBox(height: 12),
              Text('Full reviewed roster (${preview.roster.length} students)',
                style: Theme.of(context).textTheme.titleMedium),
              if (preview.roster.isEmpty)
                const Text('The server returned an empty eligible roster. '
                  'Confirm the session really took place before closing.'),
              for (final student in preview.roster)
                Card(child: ListTile(
                  key: ValueKey('finalization-student-${student.studentId}'),
                  title: Text('${student.code} · ${student.name}'),
                  subtitle: Text(student.status == 'NOT_MARKED'
                    ? 'Not marked → Absent on confirmation'
                    : 'Present — original record preserved'),
                  leading: Icon(student.status == 'PRESENT'
                    ? Icons.check_circle_outline
                    : Icons.radio_button_unchecked),
                )),
              const SizedBox(height: 12),
              CheckboxListTile(
                key: const ValueKey('reviewed-finalization-roster'),
                value: _rosterReviewed,
                onChanged: _writing ? null
                  : (value) => setState(() => _rosterReviewed = value == true),
                title: const Text('I reviewed the complete roster and '
                  'the proposed absent students.'),
              ),
              CheckboxListTile(
                key: const ValueKey('held-session-confirmed'),
                value: _sessionHeld,
                onChanged: _writing ? null
                  : (value) => setState(() => _sessionHeld = value == true),
                title: const Text('I confirm this lesson actually took place.'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const ValueKey('finalize-session-button'),
                onPressed: _loading || _writing || !_rosterReviewed ||
                    !_sessionHeld ? null : _finalize,
                icon: const Icon(Icons.lock_outline),
                label: const Text('Review and finalize attendance'),
              ),
              const Text('Payment is not used to decide absence: the '
                'date-effective reviewed roster is used. No notifications '
                'are sent by this screen.'),
            ],
          ],
        ),
      )),
    );
  }
}
