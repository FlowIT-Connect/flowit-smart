import 'package:flutter/material.dart';

import '../core/l10n.dart';
import '../core/protocol.dart';
import '../data/app_state.dart';
import 'add_door_screen.dart';
import 'auth_screen.dart';
import 'common.dart';
import 'manage_screen.dart';

/// Mes portes : un bouton « Ouvrir » par porte. Les gestionnaires gèrent aussi les accès.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => AppScope.read(context).refresh());
  }

  Future<void> _open(DoorKey k) async {
    await runDoorTask(context, k.doorName, (s) => s.open(k), successText: context.tr('home.opened'));
    if (mounted) AppScope.read(context).refresh();
  }

  Future<void> _signOut() async {
    final state = AppScope.read(context);
    await state.backend.signOut();
    state.clear();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Solea Door', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          const LanguageButton(),
          IconButton(tooltip: context.tr('home.signOut'), icon: const Icon(Icons.logout_rounded), onPressed: _signOut),
        ],
      ),
      floatingActionButton: state.managedHomes.isEmpty
          ? null
          : FloatingActionButton.extended(
              icon: const Icon(Icons.add_rounded),
              label: Text(context.tr('home.addDoor')),
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const AddDoorScreen()));
                if (context.mounted) AppScope.read(context).refresh();
              },
            ),
      body: RefreshIndicator(
        onRefresh: state.refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [
            if (!state.online)
              Card(
                color: theme.colorScheme.secondaryContainer,
                child: ListTile(
                  leading: const Icon(Icons.cloud_off_rounded),
                  title: Text(context.tr('home.offline')),
                  subtitle: Text(context.tr('home.offlineHelp')),
                ),
              ),
            if (state.loading && state.keys.isEmpty)
              const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
            if (!state.loading && state.keys.isEmpty)
              EmptyState(
                icon: Icons.key_off_rounded,
                title: context.tr('home.noKeys'),
                text: context.tr(state.managedHomes.isEmpty ? 'home.noKeysHelp' : 'home.noKeysManager'),
              ),
            for (final k in state.keys) _DoorCard(doorKey: k, onOpen: () => _open(k)),
          ],
        ),
      ),
    );
  }
}

class _DoorCard extends StatelessWidget {
  const _DoorCard({required this.doorKey, required this.onOpen});
  final DoorKey doorKey;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final until = DateTime.fromMillisecondsSinceEpoch(doorKey.validTo * 1000);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: theme.colorScheme.primaryContainer,
              child: Icon(Icons.door_front_door_rounded, color: theme.colorScheme.primary),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(doorKey.doorName, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                Text(context.tr('home.keyUntil', {'date': formatDate(until)}), style: theme.textTheme.bodySmall),
              ]),
            ),
            if (doorKey.isManager)
              IconButton(
                tooltip: context.tr('home.manage'),
                icon: const Icon(Icons.tune_rounded),
                onPressed: () => Navigator.push(
                    context, MaterialPageRoute<void>(builder: (_) => ManageScreen(doorKey: doorKey))),
              ),
          ]),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: onOpen,
            icon: const Icon(Icons.lock_open_rounded),
            label: Text(context.tr('home.open')),
          ),
        ]),
      ),
    );
  }
}
