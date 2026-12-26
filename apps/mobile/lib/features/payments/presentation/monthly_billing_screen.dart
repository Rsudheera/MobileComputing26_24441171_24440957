import 'package:supabase_flutter/supabase_flutter.dart';
import '../../students/data/student_repository.dart';
import 'package:flutter/material.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';
import '../../classes/data/class_repository.dart';
import '../data/monthly_billing_repository.dart';
import '../data/monthly_billing_intent_store.dart';

class MonthlyBillingScreen extends StatefulWidget {
  const MonthlyBillingScreen({
    super.key, required this.source, required this.classes,
    required this.store, required this.accountId,
    required this.instituteId, required this.membershipId,
    required this.timezone, required this.onCommitted,
    this.studentSource,
  });

  final MonthlyBillingSource source;
  final StudentSource? studentSource;
  final ClassSource classes;
  final MonthlyBillingIntentStore store;
  final String accountId, instituteId, membershipId, timezone;
  final VoidCallback onCommitted;

  @override
  State<MonthlyBillingScreen> createState() => _MonthlyBillingScreenState();
}

class _MonthlyBillingScreenState extends State<MonthlyBillingScreen>
    with WidgetsBindingObserver {
  final _selected = <String>{};
  List<ClassRecord> _classes = [];
  final Map<String, String> _studentLabels = {};
  MonthlyBillingPreview? _preview;
  BillingBatchIntent? _pending;
  String? _message;
  bool _busy = true, _submitting = false, _loadFailed = false;
  bool _confirmedNonWritingRejection = false;
  int _epoch = 0;

  String get _month {
    final current = tz.TZDateTime.now(tz.getLocation(widget.timezone));
    return '${current.year.toString().padLeft(4, '0')}-'
        '${current.month.toString().padLeft(2, '0')}-01';
  }

  @override
  void initState() {
    super.initState();
    tzdata.initializeTimeZones();
    WidgetsBinding.instance.addObserver(this);
    _initialize();
  }

  @override
  void didUpdateWidget(covariant MonthlyBillingScreen old) {
    super.didUpdateWidget(old);
    if (old.accountId != widget.accountId ||
        old.instituteId != widget.instituteId ||
        old.membershipId != widget.membershipId ||
        old.source != widget.source || old.classes != widget.classes ||
        old.store != widget.store || old.timezone != widget.timezone ||
        old.studentSource != widget.studentSource) {
      _selected.clear();
      _initialize();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _epoch++;
      if (mounted) {
        setState(() {
          _preview = null;
          _pending = null;
          _confirmedNonWritingRejection = false;
          _classes = [];
          _studentLabels.clear();
          _busy = false;
          _submitting = false;
          _loadFailed = true;
          _message = 'Billing view expired after interruption. '
              'Reopen to reconcile any pending generation request.';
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

  bool _valid(int epoch, String account, String institute,
      String membership) =>
      mounted && epoch == _epoch &&
      account == widget.accountId && institute == widget.instituteId &&
      membership == widget.membershipId;

  Future<void> _initialize() async {
    final epoch = ++_epoch;
    final account = widget.accountId;
    final institute = widget.instituteId;
    final membership = widget.membershipId;
    setState(() {
      _busy = true;
      _preview = null;
      _pending = null;
      _confirmedNonWritingRejection = false;
      _message = null;
      _classes = [];
      _studentLabels.clear();
      _loadFailed = false;
    });
    try {
      // Refuse any new preview/write if pending secure storage cannot be read.
      final pending = await widget.store.read(account, institute, membership);
      if (!_valid(epoch, account, institute, membership)) { return; }
      setState(() => _pending = pending);
      final classes = await widget.classes.load(institute);
      if (!_valid(epoch, account, institute, membership)) { return; }
      setState(() => _classes = classes.where((c) => !c.archived).toList());
    } catch (_) {
      if (_valid(epoch, account, institute, membership)) {
        setState(() {
          _loadFailed = true;
          _message = 'Billing setup or pending request could '
            'not be loaded. Reopen when online; do not generate fees.';
        });
      }
      return;
    } finally {
      if (_valid(epoch, account, institute, membership)) {
        setState(() => _busy = false);
      }
    }
  }

  void _toggleClass(String classId, bool selected) {
    if (_busy || _submitting || _loadFailed || _pending != null) { return; }
    setState(() {
      if (selected && _selected.length < 20) {
        _selected.add(classId);
      } else if (!selected) {
        _selected.remove(classId);
      }
      _preview = null;
      _message = null;
    });
  }

  Future<void> _loadStudentLabels(MonthlyBillingPreview preview,
      int epoch, String account, String institute, String membership) async {
    final src = widget.studentSource;
    if (src == null) { return; }
    final remaining = preview.items.map((i) => i.studentId).toSet();
    String? after;
    // Directory is cursor-paged and tenant-scoped. Never request private
    // guardian/contact fields for display; only use code and name.
    for (var pageIndex = 0; pageIndex < 40 && remaining.isNotEmpty; pageIndex++) {
      final page = await src.directory(
        institute, search: '', status: 'ALL', after: after);
      if (!_valid(epoch, account, institute, membership)) { return; }
      for (final student in page.items) {
        if (remaining.remove(student.id)) {
          _studentLabels[student.id] = '${student.code} · ${student.name}';
        }
      }
      if (!page.more) { break; }
      after = page.next;
    }
  }

  String _studentLabel(String studentId) =>
      _studentLabels[studentId] ?? 'Student ID: $studentId';

  Future<void> _loadPreview() async {
    if (_busy || _submitting || _loadFailed || _pending != null || _selected.isEmpty) { return; }
    final epoch = ++_epoch;
    final account = widget.accountId;
    final institute = widget.instituteId;
    final membership = widget.membershipId;
    final classes = _selected.toList()..sort();
    final month = _month;
    setState(() {
      _preview = null;
      _busy = true;
      _message = null;
    });
    try {
      final result = await widget.source.preview(institute, classes, month);
      if (!_valid(epoch, account, institute, membership)) { return; }
      if (month != _month ||
          classes.toSet().difference(_selected).isNotEmpty ||
          _selected.difference(classes.toSet()).isNotEmpty) { return; }
      try {
        await _loadStudentLabels(result, epoch, account, institute, membership);
      } catch (_) {
        if (_valid(epoch, account, institute, membership)) {
          setState(() => _message = 'Student names unavailable. '
              'Verify each displayed student ID before confirming billing.');
        }
      }
      if (_valid(epoch, account, institute, membership)) {
        setState(() => _preview = result);
      }
    } catch (error) {
      if (_valid(epoch, account, institute, membership)) {
        setState(() => _message = billingBatchFailure(error));
      }
    } finally {
      if (_valid(epoch, account, institute, membership)) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _confirmGenerate() async {
    final preview = _preview;
    if (_busy || _submitting || _loadFailed || _pending != null ||
        preview == null || !preview.canGenerate ||
        preview.month != _month ||
        preview.classIds.toSet().difference(_selected).isNotEmpty ||
        _selected.difference(preview.classIds.toSet()).isNotEmpty) { return; }
    final epoch = _epoch;
    final account = widget.accountId;
    final institute = widget.instituteId;
    final membership = widget.membershipId;
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Generate monthly fee obligations?'),
        content: Text('You are confirming the entire class session calendar '
            'for ${preview.month}. The server will issue ${preview.ready} '
            'new immutable student/class obligations, totaling '
            'LKR ${preview.newTotal}. ${preview.existing} existing items '
            'will be preserved and ${preview.skipped} skipped. '
            'No cash payment is collected by this action.\n\n'
            'Confirm only after reviewing all class dates and students.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              key: const ValueKey('confirm-monthly-billing'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirm calendar and generate')),
        ],
      ),
    );
    if (approved != true ||
        !_valid(epoch, account, institute, membership) ||
        _pending != null || _submitting || _busy ||
        !identical(_preview, preview) || preview.month != _month) { return; }
    final intent = BillingBatchIntent(
      accountId: account, instituteId: institute,
      membershipId: membership,
      requestId: const Uuid().v4(),
      month: preview.month, classIds: preview.classIds,
      preview: preview.raw,
    );
    setState(() {
      _submitting = true;
      _message = null;
    });
    try {
      // Exact request and unmodified server preview are durable before write.
      await widget.store.write(intent);
      if (!_valid(epoch, account, institute, membership)) { return; }
      setState(() {
        _pending = intent;
        _confirmedNonWritingRejection = false;
      });
      await _submit(intent, epoch);
    } catch (_) {
      if (_valid(epoch, account, institute, membership)) {
        setState(() => _message = 'Unable to safely persist or submit '
            'billing. Reopen to inspect the original request; do not create another.');
      }
    } finally {
      if (_valid(epoch, account, institute, membership)) {
        setState(() => _submitting = false);
      }
    }
  }

  Future<void> _retry() async {
    final pending = _pending;
    if (pending == null || _busy || _submitting) { return; }
    final epoch = _epoch;
    setState(() => _submitting = true);
    try {
      await _submit(pending, epoch);
    } finally {
      if (mounted && epoch == _epoch) {
        setState(() => _submitting = false);
      }
    }
  }

  Future<void> _submit(BillingBatchIntent intent, int epoch) async {
    try {
      final result = await widget.source.generate(intent);
      if (!_valid(epoch, intent.accountId, intent.instituteId,
          intent.membershipId)) { return; }
      // A matching server COMPLETED acknowledgment permits clearing intent.
      await widget.store.clear(intent.accountId, intent.instituteId,
          intent.membershipId);
      if (!_valid(epoch, intent.accountId, intent.instituteId,
          intent.membershipId)) { return; }
      setState(() {
        _pending = null;
        _confirmedNonWritingRejection = false;
        _preview = null;
        _message = 'Billing confirmed: ${result.created} created, '
            '${result.existing} existing, ${result.skipped} skipped. '
            'Return to balances and refresh.';
      });
      widget.onCommitted();
    } catch (error) {
      if (_valid(epoch, intent.accountId, intent.instituteId,
          intent.membershipId)) {
        final definiteRejection = error is PostgrestException &&
            error.code == '22023' && error.details is String &&
            (error.details as String).contains('BATCH_PREVIEW_CHANGED') ||
            error is PostgrestException &&
            error.code == '22023' && error.details is String &&
            (error.details as String).contains('BATCH_BLOCKED');
        setState(() {
          _confirmedNonWritingRejection = definiteRejection;
          _message = definiteRejection
              ? 'Server rejected this unchanged batch without creating '
                'new obligations. Reconcile balances, then discard the '
                'rejected request to obtain a new preview.'
              : billingBatchFailure(error);
        });
      }
      // Keep original request for a deliberate identical-key retry only.
    }
  }

  Future<void> _discardRejected() async {
    final intent = _pending;
    if (intent == null || !_confirmedNonWritingRejection ||
        _busy || _submitting) { return; }
    final epoch = _epoch;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard rejected billing request?'),
        content: const Text('The backend explicitly rejected this batch '
          'before creating obligations. Check Payments balances first, '
          'then discard this request to preview a new calendar. '
          'Never discard an ambiguous network result.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard rejected request')),
        ],
      ),
    );
    if (confirmed != true || !mounted || epoch != _epoch ||
        !identical(intent, _pending)) { return; }
    setState(() => _submitting = true);
    try {
      await widget.store.clear(intent.accountId, intent.instituteId,
          intent.membershipId);
      if (!_valid(epoch, intent.accountId, intent.instituteId,
          intent.membershipId)) { return; }
      setState(() {
        _pending = null;
        _preview = null;
        _confirmedNonWritingRejection = false;
        _message = 'Rejected request cleared. Obtain a fresh preview.';
      });
    } catch (_) {
      if (_valid(epoch, intent.accountId, intent.instituteId,
          intent.membershipId)) {
        setState(() => _message = 'Could not clear rejected request. '
            'Keep its original ID and retry after storage is available.');
      }
    } finally {
      if (mounted && epoch == _epoch) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _preview;
    return ListView(
      key: const ValueKey('monthly-billing-screen'),
      padding: const EdgeInsets.all(16),
      children: [
        Text('Generate monthly fees',
            style: Theme.of(context).textTheme.headlineSmall),
        Text('Owner-confirmed billing for current institute month: $_month'),
        const Text('Generate obligations before collecting cash or issuing '
            'paid QR cards. This operation never collects cash.'),
        if (_busy || _submitting) const LinearProgressIndicator(),
        if (_message != null)
          Text(_message!, key: const ValueKey('monthly-billing-status')),
        if (_pending != null) ...[
          const SizedBox(height: 12),
          const Text('Unresolved billing request found in encrypted storage. '
              'Review Payments balances to reconcile first. Do not create '
              'a different request while this one is pending.'),
          Text('Month: ${_pending!.month} · '
              'Classes: ${_pending!.classIds.length} · '
              'Request ID: ${_pending!.requestId}'),
          OutlinedButton(
            key: const ValueKey('retry-exact-billing'),
            onPressed: _busy || _submitting ||
                _confirmedNonWritingRejection ? null : _retry,
            child: const Text('Retry exact original billing request')),
          if (_confirmedNonWritingRejection)
            OutlinedButton(
              key: const ValueKey('discard-rejected-billing'),
              onPressed: _busy || _submitting ? null : _discardRejected,
              child: const Text('Discard server-rejected request')),
        ] else ...[
          const SizedBox(height: 12),
          Text('Select classes (maximum 20)',
              style: Theme.of(context).textTheme.titleMedium),
          if (_classes.isEmpty && !_busy)
            const Text('No active classes available, or class list '
                'could not be loaded.'),
          for (final entry in _classes)
            CheckboxListTile(
              key: ValueKey('bill-class-${entry.id}'),
              value: _selected.contains(entry.id),
              onChanged: _busy || _submitting || _loadFailed ||
                  (!_selected.contains(entry.id) && _selected.length >= 20)
                  ? null : (v) => _toggleClass(entry.id, v == true),
              title: Text('${entry.details.code} · ${entry.details.name}')),
          FilledButton(
            key: const ValueKey('preview-monthly-billing'),
            onPressed: _busy || _submitting || _loadFailed || _selected.isEmpty
                ? null : _loadPreview,
            child: const Text('Preview monthly obligations')),
          if (p != null) ...[
            const SizedBox(height: 12),
            Text('Billing preview — ${p.month}',
              style: Theme.of(context).textTheme.titleMedium),
            const Text('Preview is not a payment or an issued obligation. '
              'Review each student, eligibility and complete dated '
              'session calendar before confirmation.'),
            Wrap(spacing: 8, children: [
              Chip(label: Text('Ready: ${p.ready}')),
              Chip(label: Text('Existing: ${p.existing}')),
              Chip(label: Text('Skipped: ${p.skipped}')),
              Chip(label: Text('Blocked: ${p.blocked}')),
            ]),
            Text('New billing total: LKR ${p.newTotal}'),
            for (final item in p.items)
              Card(child: ListTile(
                title: Text('${_classes.where((c) => c.id == item.classId).isEmpty ? item.classId : _classes.firstWhere((c) => c.id == item.classId).details.name}'
                  ' · ${_studentLabel(item.studentId)}'),
                subtitle: Text('Status: ${item.status}'
                    '${item.amount == null ? '' : ' · LKR ${item.amount}'}'
                    '${item.reason == null ? '' : ' · ${item.reason}'}'
                    '${item.preview == null ? '' : ' · Scheduled days: ${item.preview!['scheduled_days']}; Eligible days: ${item.preview!['eligible_days']}'}'
                    '${item.preview == null ? '' : ' · Dates: ${item.preview!['scheduled_dates']}'}'),
              )),
            if (p.blocked > 0)
              const Text('Resolve all BLOCKED items before generating. '
                  'No partial batch generation is permitted.'),
            if (p.ready == 0)
              const Text('No new eligible obligations to generate. '
                  'Existing and skipped items are not charged again.'),
            FilledButton(
              key: const ValueKey('generate-monthly-billing'),
              onPressed: _busy || _submitting || _loadFailed || !p.canGenerate
                  ? null : _confirmGenerate,
              child: const Text('Review calendar and generate fees')),
          ],
        ],
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: _busy || _submitting ? null : _initialize,
          child: const Text('Reload billing context')),
      ],
    );
  }
}
