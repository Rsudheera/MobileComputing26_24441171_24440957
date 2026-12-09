import 'package:flutter/material.dart';
import '../../data/models/institute_context.dart';

class InstituteSelectionScreen extends StatelessWidget {
  const InstituteSelectionScreen({
    super.key, required this.institutes, required this.onSelect,
    required this.onRefresh, required this.onSignOut,
  });
  final List<InstituteContext> institutes;
  final ValueChanged<String> onSelect;
  final VoidCallback onRefresh, onSignOut;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Select institute'), actions: [
      IconButton(onPressed: onRefresh, icon: const Icon(Icons.refresh)),
      IconButton(onPressed: onSignOut, icon: const Icon(Icons.logout)),
    ]),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Choose the institute you want to manage.'),
        for (final item in institutes)
          Card(child: ListTile(
            leading: const Icon(Icons.school),
            title: Text(item.name),
            subtitle: Text('${item.code} · ${item.roleLabel}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => onSelect(item.id),
          )),
      ],
    ),
  );
}
