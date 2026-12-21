import 'package:flutter/material.dart';

import '../core/l10n.dart';
import '../data/app_state.dart';
import '../data/backend.dart';
import 'common.dart';

/// Ajouter une porte : la créer dans la résidence, puis installer le lecteur neuf en Bluetooth.
class AddDoorScreen extends StatefulWidget {
  const AddDoorScreen({super.key, this.doorId});

  /// Porte déjà créée dont le lecteur reste à installer.
  final String? doorId;

  @override
  State<AddDoorScreen> createState() => _AddDoorScreenState();
}

class _AddDoorScreenState extends State<AddDoorScreen> {
  final _name = TextEditingController();
  HomeRef? _home;
  String? _doorId;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _doorId = widget.doorId;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final homes = AppScope.read(context).managedHomes;
    final home = _home ?? (homes.length == 1 ? homes.first : null);
    if (home == null || _name.text.trim().isEmpty) {
      showMessage(context, context.tr('add.fillAll'), error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final id = await AppScope.read(context).backend.createDoor(home.id, _name.text.trim());
      if (mounted) setState(() => _doorId = id);
    } catch (e) {
      if (mounted) showMessage(context, errorText(context, e), error: true);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _install() async {
    final ok = await runDoorTask(context, context.tr('add.installing'), (s) => s.install(_doorId!),
        successText: context.tr('add.installed'));
    if (!mounted) return;
    await AppScope.read(context).refresh();
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final homes = AppScope.of(context).managedHomes;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('home.addDoor'))),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        if (_doorId == null) ...[
          Text(context.tr('add.step1'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          if (homes.length > 1) ...[
            DropdownButtonFormField<HomeRef>(
              initialValue: _home,
              isExpanded: true,
              decoration: InputDecoration(labelText: context.tr('add.residence')),
              items: [for (final h in homes) DropdownMenuItem(value: h, child: Text(h.name))],
              onChanged: (h) => setState(() => _home = h),
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _name,
            decoration: InputDecoration(labelText: context.tr('add.name'), hintText: context.tr('add.nameHint')),
          ),
          const SizedBox(height: 20),
          FilledButton(onPressed: _busy ? null : _create, child: Text(context.tr('add.create'))),
        ] else ...[
          Text(context.tr('add.step2'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(context.tr('add.step2Help')),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _install,
            icon: const Icon(Icons.bluetooth_searching_rounded),
            label: Text(context.tr('add.install')),
          ),
        ],
      ]),
    );
  }
}
