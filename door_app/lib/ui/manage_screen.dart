import 'package:flutter/material.dart';

import '../core/l10n.dart';
import '../core/protocol.dart';
import '../core/theme.dart';
import '../data/app_state.dart';
import '../data/backend.dart';
import 'add_door_screen.dart';
import 'common.dart';

/// Gestion d'une porte (propriétaire, administrateur) : clés, badges, historique.
class ManageScreen extends StatefulWidget {
  const ManageScreen({super.key, required this.doorKey});
  final DoorKey doorKey;

  @override
  State<ManageScreen> createState() => _ManageScreenState();
}

class _ManageScreenState extends State<ManageScreen> {
  List<Person> _people = [];
  List<AccessRow> _access = [];
  List<CardRow> _cards = [];
  List<EventRow> _events = [];
  bool _loading = true;
  String? _error;

  DoorKey get k => widget.doorKey;
  Backend get _b => AppScope.read(context).backend;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final b = _b;
      final results = await Future.wait([
        b.people(k.homeId),
        b.access(k.doorId),
        b.cards(k.homeId, k.doorId),
        b.events(k.doorId),
      ]);
      if (!mounted) return;
      setState(() {
        _people = results[0] as List<Person>;
        _access = results[1] as List<AccessRow>;
        _cards = results[2] as List<CardRow>;
        _events = results[3] as List<EventRow>;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = errorText(context, e);
        });
      }
    }
  }

  String _name(String? userId) {
    if (userId == null) return '';
    for (final p in _people) {
      if (p.userId == userId) return p.name.isNotEmpty ? p.name : p.email;
    }
    return context.tr('manage.formerMember');
  }

  Future<bool> _confirm(String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          content: Text(text),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('common.cancel'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppTheme.danger, minimumSize: const Size(64, 44)),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ctx.tr('common.confirm')),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _act(Future<void> Function() f, String done) async {
    try {
      await f();
      if (mounted) showMessage(context, done);
    } catch (e) {
      if (mounted) showMessage(context, errorText(context, e), error: true);
    }
    await _load();
  }

  // ---------- Clés ----------
  Future<void> _grant() async {
    final r = await showDialog<_GrantResult>(context: context, builder: (_) => _GrantDialog(people: _people));
    if (r == null || !mounted) return;
    await _act(() => _b.grant(k.doorId, r.userId, label: r.label, to: r.until), context.tr('manage.keyGiven'));
    if (mounted) showMessage(context, context.tr('manage.syncHint'));
  }

  Future<void> _revoke(AccessRow a) async {
    if (!await _confirm(context.tr('manage.revokeConfirm', {'name': _name(a.userId)}))) return;
    if (!mounted) return;
    await _act(() => _b.revoke(a.id), context.tr('manage.keyRevoked'));
  }

  // ---------- Badges ----------
  Future<void> _addCard() async {
    final r = await showDialog<_CardResult>(context: context, builder: (_) => _CardDialog(people: _people));
    if (r == null || !mounted) return;
    String? uid;
    final ok = await runDoorTask(
      context,
      context.tr('manage.addCard'),
      (s) async => uid = await s.enrollCard(k, label: r.label, holderId: r.holderId, allDoors: r.allDoors),
      successText: context.tr('manage.cardAdded'),
    );
    if (ok && uid != null) await _load();
  }

  Future<void> _revokeCard(CardRow c) async {
    if (!await _confirm(context.tr('manage.revokeCardConfirm', {'name': c.label ?? c.uid}))) return;
    if (!mounted) return;
    await _act(() => _b.revokeCard(c.id), context.tr('manage.cardRevoked'));
    if (mounted) showMessage(context, context.tr('manage.syncHint'));
  }

  // ---------- Porte ----------
  Future<void> _refreshDoor() async {
    await runDoorTask(context, k.doorName, (s) => s.refresh(k), successText: context.tr('manage.doorUpdated'));
    await _load();
  }

  Future<void> _resetDoor() async {
    if (!await _confirm(context.tr('manage.resetConfirm'))) return;
    if (!mounted) return;
    await _act(() => _b.resetDoor(k.doorId), context.tr('manage.resetDone'));
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(k.doorName),
          actions: [
            PopupMenuButton<String>(
              onSelected: (v) => switch (v) {
                'refresh' => _refreshDoor(),
                'install' => Navigator.push(
                    context, MaterialPageRoute<void>(builder: (_) => AddDoorScreen(doorId: k.doorId))),
                _ => _resetDoor(),
              },
              itemBuilder: (ctx) => [
                PopupMenuItem(value: 'refresh', child: Text(ctx.tr('manage.updateDoor'))),
                PopupMenuItem(value: 'install', child: Text(ctx.tr('manage.install'))),
                PopupMenuItem(value: 'reset', child: Text(ctx.tr('manage.reset'))),
              ],
            ),
          ],
          bottom: TabBar(tabs: [
            Tab(icon: const Icon(Icons.key_rounded), text: context.tr('manage.keys')),
            Tab(icon: const Icon(Icons.badge_rounded), text: context.tr('manage.cards')),
            Tab(icon: const Icon(Icons.history_rounded), text: context.tr('manage.history')),
          ]),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? EmptyState(icon: Icons.cloud_off_rounded, title: _error!)
                : TabBarView(children: [_keysTab(), _cardsTab(), _historyTab()]),
      ),
    );
  }

  Widget _keysTab() => RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          FilledButton.icon(
              onPressed: _grant, icon: const Icon(Icons.person_add_rounded), label: Text(context.tr('manage.giveKey'))),
          const SizedBox(height: 8),
          for (final a in _access)
            Card(
              child: ListTile(
                leading: const Icon(Icons.key_rounded),
                title: Text(_name(a.userId)),
                subtitle: Text([
                  if (a.label != null) a.label!,
                  a.validTo == null
                      ? context.tr('manage.noEnd')
                      : context.tr('manage.until', {'date': formatDate(a.validTo!)}),
                ].join(' · ')),
                trailing: IconButton(
                  tooltip: context.tr('manage.revoke'),
                  icon: const Icon(Icons.block_rounded, color: AppTheme.danger),
                  onPressed: () => _revoke(a),
                ),
              ),
            ),
        ]),
      );

  Widget _cardsTab() => RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          FilledButton.icon(
              onPressed: _addCard, icon: const Icon(Icons.nfc_rounded), label: Text(context.tr('manage.addCard'))),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(context.tr('manage.cardsHelp'), style: Theme.of(context).textTheme.bodySmall),
          ),
          if (_cards.isEmpty) EmptyState(icon: Icons.badge_outlined, title: context.tr('manage.noCards')),
          for (final c in _cards)
            Card(
              child: ListTile(
                leading: const Icon(Icons.badge_rounded),
                title: Text(c.label ?? c.uid),
                subtitle: Text([
                  if (c.holderId != null) _name(c.holderId),
                  c.allDoors ? context.tr('manage.allDoors') : context.tr('manage.thisDoor'),
                ].join(' · ')),
                trailing: IconButton(
                  tooltip: context.tr('manage.revoke'),
                  icon: const Icon(Icons.block_rounded, color: AppTheme.danger),
                  onPressed: () => _revokeCard(c),
                ),
              ),
            ),
        ]),
      );

  Widget _historyTab() {
    if (_events.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(children: [
          EmptyState(icon: Icons.history_rounded, title: context.tr('manage.noHistory'), text: context.tr('manage.historyHelp')),
        ]),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _events.length,
        itemBuilder: (ctx, i) {
          final e = _events[i];
          final denied = e.kind.startsWith('deny');
          final opened = e.kind.startsWith('open');
          final who = e.userId != null
              ? _name(e.userId)
              : _cards.where((c) => c.uid == e.ref).map((c) => c.label ?? c.uid).firstOrNull ?? (e.ref ?? '');
          return ListTile(
            dense: true,
            leading: Icon(
              denied ? Icons.do_not_disturb_on_rounded : (opened ? Icons.lock_open_rounded : Icons.info_outline_rounded),
              color: denied ? AppTheme.danger : (opened ? AppTheme.ok : null),
            ),
            title: Text(ctx.tryTr('event.${e.kind}') ?? e.kind),
            subtitle: Text([
              if (who.isNotEmpty) who,
              e.at == null ? ctx.tr('manage.unknownTime') : formatDate(e.at!),
            ].join(' · ')),
          );
        },
      ),
    );
  }
}

// ---------- Fenêtres ----------
class _GrantResult {
  const _GrantResult(this.userId, this.label, this.until);
  final String userId;
  final String? label;
  final DateTime? until;
}

class _GrantDialog extends StatefulWidget {
  const _GrantDialog({required this.people});
  final List<Person> people;

  @override
  State<_GrantDialog> createState() => _GrantDialogState();
}

class _GrantDialogState extends State<_GrantDialog> {
  String? _user;
  final _label = TextEditingController();
  DateTime? _until;

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.tr('manage.giveKey')),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: _user,
            isExpanded: true,
            decoration: InputDecoration(labelText: context.tr('manage.person')),
            items: [
              for (final p in widget.people)
                DropdownMenuItem(value: p.userId, child: Text(p.name.isNotEmpty ? '${p.name} (${p.email})' : p.email)),
            ],
            onChanged: (v) => setState(() => _user = v),
          ),
          const SizedBox(height: 6),
          Text(context.tr('manage.personHelp'), style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          TextField(controller: _label, decoration: InputDecoration(labelText: context.tr('manage.label'))),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('manage.limited')),
            subtitle: _until == null ? null : Text(context.tr('manage.until', {'date': formatDate(_until!)})),
            value: _until != null,
            onChanged: (on) async {
              if (!on) {
                setState(() => _until = null);
                return;
              }
              final d = await showDatePicker(
                context: context,
                firstDate: DateTime.now(),
                lastDate: DateTime.now().add(const Duration(days: 3650)),
                initialDate: DateTime.now().add(const Duration(days: 1)),
              );
              if (d != null && mounted) setState(() => _until = DateTime(d.year, d.month, d.day, 23, 59));
            },
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('common.cancel'))),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
          onPressed: _user == null
              ? null
              : () => Navigator.pop(context, _GrantResult(_user!, _label.text.trim().isEmpty ? null : _label.text.trim(), _until)),
          child: Text(context.tr('manage.give')),
        ),
      ],
    );
  }
}

class _CardResult {
  const _CardResult(this.label, this.holderId, this.allDoors);
  final String? label;
  final String? holderId;
  final bool allDoors;
}

class _CardDialog extends StatefulWidget {
  const _CardDialog({required this.people});
  final List<Person> people;

  @override
  State<_CardDialog> createState() => _CardDialogState();
}

class _CardDialogState extends State<_CardDialog> {
  String? _holder;
  bool _allDoors = true;
  final _label = TextEditingController();

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.tr('manage.addCard')),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(context.tr('manage.addCardHelp')),
          const SizedBox(height: 12),
          TextField(controller: _label, decoration: InputDecoration(labelText: context.tr('manage.cardLabel'))),
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            initialValue: _holder,
            isExpanded: true,
            decoration: InputDecoration(labelText: context.tr('manage.holder')),
            items: [
              DropdownMenuItem<String?>(value: null, child: Text(context.tr('manage.noHolder'))),
              for (final p in widget.people)
                DropdownMenuItem<String?>(value: p.userId, child: Text(p.name.isNotEmpty ? p.name : p.email)),
            ],
            onChanged: (v) => setState(() => _holder = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('manage.allDoors')),
            value: _allDoors,
            onChanged: (v) => setState(() => _allDoors = v),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('common.cancel'))),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
          onPressed: () => Navigator.pop(
              context, _CardResult(_label.text.trim().isEmpty ? null : _label.text.trim(), _holder, _allDoors)),
          child: Text(context.tr('manage.start')),
        ),
      ],
    );
  }
}
