import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:timezone/data/latest.dart' as tzdata;
import '../data/fee_repository.dart';

class FeeScreen extends StatefulWidget {
  const FeeScreen({super.key, required this.source, required this.instituteId,
    required this.classId, required this.timezone, required this.canManage});
  final FeeSource source;
  final String instituteId, classId, timezone;
  final bool canManage;
  @override
  State<FeeScreen> createState() => _FeeScreenState();
}
class _FeeScreenState extends State<FeeScreen> {
  late Future<List<FeeVersion>> _future;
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
    _future = widget.source.loadFees(widget.instituteId, widget.classId);
  }
  Future<void> _configure(List<FeeVersion> versions) async {
    if (_busy || !widget.canManage) {
      return;
    }
    final today = DateTime.parse(_today);
    final latest = versions.isEmpty ? null : DateTime.parse(versions.first.from);
    final minimum = latest != null && !latest.isBefore(today)
        ? DateTime(latest.year, latest.month, latest.day + 1) : today;
    final result = await showDialog<FeeInput>(context: context,
      builder: (_) => FeeForm(minimum: minimum));
    if (!mounted || result == null || !widget.canManage || _busy) {
      return;
    }
    setState(() { _busy = true; _message = null; });
    String message;
    try {
      await widget.source.setFee(widget.instituteId, widget.classId,
        result.amount, result.day, result.from);
      message = 'Fee configuration saved.';
    } catch (error) {
      message = feeError(error);
    }
    if (!mounted) {
      return;
    }
    setState(() { _busy = false; _message = message; _reload(); });
  }
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text('Monthly fees', style: Theme.of(context).textTheme.titleLarge)),
        IconButton(tooltip: 'Refresh fees', onPressed: _busy ? null : () => setState(_reload),
          icon: const Icon(Icons.refresh)),
      ]),
      if (!widget.canManage) const Text('Read-only fee history.'),
      if (_busy) const LinearProgressIndicator(),
      if (_message != null) Text(_message!),
      FutureBuilder<List<FeeVersion>>(future: _future, builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError || !snapshot.hasData) {
          return Column(children: [
            const Text('Unable to load fee history.'),
            TextButton(onPressed: () => setState(_reload), child: const Text('Retry fees')),
          ]);
        }
        final versions = snapshot.data!;
        final today = _today;
        final current = versions.where((v) => v.status(today) == 'Current');
        final money = NumberFormat.currency(locale: 'en_LK', symbol: 'LKR ', decimalDigits: 2);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Card(child: ListTile(title: const Text('Current fee'),
            subtitle: Text(current.isEmpty ? 'No effective fee configured' :
              '${money.format(current.first.amount)} · ${current.first.cycle}'))),
          if (widget.canManage) FilledButton.icon(
            onPressed: _busy ? null : () => _configure(versions),
            icon: const Icon(Icons.add), label: const Text('Configure monthly fee')),
          const SizedBox(height: 12),
          const Text('Fee configuration history'),
          if (versions.isEmpty) const Text('No fee versions yet.'),
          for (final v in versions) Card(child: ListTile(
            title: Text('${money.format(v.amount)} · ${v.status(today)}'),
            subtitle: Text('${v.cycle} · Due day: ${v.day ?? "Not specified"}\nFrom ${v.from}${v.to == null ? " · Open ended" : " · Until ${v.to} (exclusive)"}'),
          )),
        ]);
      }),
    ]);
}
class FeeInput {
  const FeeInput(this.amount, this.day, this.from);
  final String amount, from;
  final int day;
}
class FeeForm extends StatefulWidget {
  const FeeForm({super.key, required this.minimum});
  final DateTime minimum;
  @override
  State<FeeForm> createState() => _FeeFormState();
}
class _FeeFormState extends State<FeeForm> {
  final _key = GlobalKey<FormState>();
  final _amount = TextEditingController();
  int _day = 1;
  late DateTime _date = widget.minimum;
  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Configure monthly fee'),
    content: SizedBox(width: 420, child: SingleChildScrollView(child: Form(key: _key,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextFormField(controller: _amount, decoration: const InputDecoration(labelText: 'Amount (LKR)'),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: (v) => validateFeeAmount(v ?? '')),
        InputDecorator(
          decoration: const InputDecoration(labelText: 'Monthly due day'),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: _day,
              isExpanded: true,
              items: [for (var i = 1; i <= 31; i++) DropdownMenuItem(value: i, child: Text('$i'))],
              onChanged: (v) => setState(() => _day = v ?? 1),
            ),
          ),
        ),
        ListTile(title: const Text('Effective from'),
          subtitle: Text(DateFormat('yyyy-MM-dd').format(_date)),
          trailing: const Icon(Icons.calendar_today),
          onTap: () async {
            final picked = await showDatePicker(context: context, initialDate: _date,
              firstDate: widget.minimum, lastDate: DateTime(9999, 12, 31));
            if (mounted && picked != null) {
              setState(() => _date = picked);
            }
          }),
        const Text('Saving creates a new fee version and closes the previous period. Existing history is retained.'),
      ])))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () {
        if (_key.currentState!.validate()) {
          Navigator.pop(context, FeeInput(_amount.text.trim(), _day, DateFormat('yyyy-MM-dd').format(_date)));
        }
      }, child: const Text('Save fee')),
    ],
  );
}
