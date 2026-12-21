import 'package:flutter/material.dart';

import '../core/ble_door.dart';
import '../core/l10n.dart';
import '../core/theme.dart';
import '../data/app_state.dart';
import '../data/backend.dart';
import '../data/door_session.dart';

/// Message lisible pour une erreur (porte, Bluetooth ou serveur).
String errorText(BuildContext context, Object e) {
  if (e is DoorException) {
    if (e.code == 'door' && e.detail != null) {
      return context.tryTr('door.err.${e.detail}') ?? context.tr('door.err.unknown', {'code': e.detail});
    }
    return context.tryTr('door.err.${e.code}') ?? context.tr('door.err.unknown', {'code': e.code});
  }
  if (e is BackendException) return e.message;
  return '$e';
}

void showMessage(BuildContext context, String text, {bool error = false}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(text),
    backgroundColor: error ? AppTheme.danger : null,
  ));
}

/// Fenêtre de progression pendant une opération à la porte. Renvoie vrai si tout s'est bien passé.
Future<bool> runDoorTask(BuildContext context, String title, Future<void> Function(DoorSession s) task,
    {String? successText}) async {
  final step = ValueNotifier<DoorStep>(DoorStep.searching);
  final result = ValueNotifier<Object?>(null); // null = en cours, true = réussi, autre = erreur
  final s = DoorSession(AppScope.read(context).backend, onStep: (st) => step.value = st);
  task(s).then((_) {
    result.value = true;
  }, onError: (Object e) {
    result.value = e;
  });

  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => ValueListenableBuilder<Object?>(
      valueListenable: result,
      builder: (ctx, r, _) => AlertDialog(
        title: Text(title),
        content: r == null
            ? ValueListenableBuilder<DoorStep>(
                valueListenable: step,
                builder: (ctx, st, _) => Row(children: [
                  const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
                  const SizedBox(width: 18),
                  Expanded(child: Text(ctx.tr('step.${st.name}'))),
                ]),
              )
            : Row(children: [
                Icon(r == true ? Icons.check_circle_rounded : Icons.error_rounded,
                    color: r == true ? AppTheme.ok : AppTheme.danger, size: 34),
                const SizedBox(width: 16),
                Expanded(child: Text(r == true ? (successText ?? ctx.tr('step.done')) : errorText(ctx, r))),
              ]),
        actions: [
          if (r != null) TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('common.close'))),
        ],
      ),
    ),
  );
  return result.value == true;
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.text});
  final IconData icon;
  final String title;
  final String? text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 56, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 14),
          Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
          if (text != null) ...[
            const SizedBox(height: 6),
            Text(text!, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
          ],
        ]),
      );
}

String formatDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} '
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
