import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:tuition_mobile_app/features/institute/data/institute_repository.dart';

class InstituteRegistrationScreen extends StatefulWidget {
  const InstituteRegistrationScreen({super.key, required this.onRegistered, required this.onSignOut});
  final VoidCallback onRegistered;
  final VoidCallback onSignOut;

  @override
  State<InstituteRegistrationScreen> createState() => _InstituteRegistrationScreenState();
}

class _InstituteRegistrationScreenState extends State<InstituteRegistrationScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _person = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  bool _acceptedTerms = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _person.dispose();
    _phone.dispose();
    _address.dispose();
    super.dispose();
  }

  String? _required(String? value, String label, int max) {
    final input = value?.trim() ?? '';
    if (input.isEmpty) return '$label is required';
    if (input.length > max) return '$label must be at most $max characters';
    return null;
  }

  Future<void> _submit() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    if (!_acceptedTerms) {
      setState(() => _error = 'Read and accept the applicable terms first.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final email = Supabase.instance.client.auth.currentUser?.email ?? '';
      await InstituteRepository(Supabase.instance.client).register(
        InstituteRegistration(
          name: _name.text,
          contactPerson: _person.text,
          email: email,
          phone: _phone.text,
          address: _address.text,
        ),
      );
      if (mounted) widget.onRegistered();
    } on InstituteRegistrationFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = Supabase.instance.client.auth.currentUser?.email ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('Register institute'), actions: [
        IconButton(onPressed: _busy ? null : widget.onSignOut, icon: const Icon(Icons.logout), tooltip: 'Log out'),
      ]),
      body: SafeArea(child: Center(child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480),
          child: Form(key: _formKey, child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Complete institute setup', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              const Text('Your email must be verified before an institute can be created.'),
              const SizedBox(height: 24),
              TextFormField(controller: _name, maxLength: 200, enabled: !_busy,
                decoration: const InputDecoration(labelText: 'Institute name'),
                validator: (v) => _required(v, 'Institute name', 200)),
              TextFormField(controller: _person, maxLength: 200, enabled: !_busy,
                decoration: const InputDecoration(labelText: 'Contact person'),
                validator: (v) => _required(v, 'Contact person', 200)),
              TextFormField(initialValue: email, readOnly: true,
                decoration: const InputDecoration(labelText: 'Verified contact email')),
              TextFormField(controller: _phone, keyboardType: TextInputType.phone, enabled: !_busy,
                decoration: const InputDecoration(labelText: 'Phone in E.164 (e.g. +94712345678)'),
                validator: (v) => RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(v?.trim() ?? '')
                    ? null : 'Use international format, e.g. +94712345678'),
              const SizedBox(height: 12),
              TextFormField(controller: _address, maxLength: 500, maxLines: 2, enabled: !_busy,
                decoration: const InputDecoration(labelText: 'Institute address'),
                validator: (v) => _required(v, 'Address', 500)),
              const SizedBox(height: 12),
              const InputDecorator(
                decoration: InputDecoration(labelText: 'Timezone'),
                child: Text('Asia/Colombo'),
              ),
              const SizedBox(height: 12),
              // Development only: replace with approved terms before real onboarding.
              const Text('Development testing only. Use synthetic details. Approved terms are not yet available.'),
              CheckboxListTile(
                value: _acceptedTerms,
                onChanged: _busy ? null : (v) => setState(() => _acceptedTerms = v ?? false),
                title: const Text('Accept placeholder terms for synthetic testing only'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
              ),
              if (_error != null) Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: _busy ? const SizedBox(height: 18, width: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Create institute'),
              ),
            ],
          )),
        ),
      ))),
    );
  }
}
