import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../api/client.dart';
import '../api/models.dart';
import '../data/account_repository.dart';
import '../data/database.dart';
import '../data/records.dart';
import '../format.dart';
import '../state/session.dart';
import '../state/toast.dart';
import '../theme.dart';
import '../widgets/common.dart';

const _fieldLabels = {
  'name': 'Nome',
  'currency': 'Moeda',
  'kind': 'Tipo',
  'amount': 'Valor',
  'paid': 'Pago',
  'needsReview': 'A confirmar',
  'variable': 'Variável',
  'day': 'Dia',
  'note': 'Nota',
  'activeDay': 'Dia aberto',
  'lockedRates': 'Cotações travadas',
};

/// A field of [record] as the person reads it.
String _value(String field, Json record) {
  final value = record[field];
  return switch (value) {
    null || '' => 'vazio',
    true => 'sim',
    false => 'não',
    'income' when field == 'kind' => 'entrada',
    'expense' when field == 'kind' => 'saída',
    num amount when field == 'amount' => formatMoney(amount.toDouble(), Currency.parse(record['currency'] as String)),
    Map rates when rates.isEmpty => 'nenhuma',
    Map rates => [for (final MapEntry(:key, :value) in ratesFromJson(rates).entries) formatRate(value, key)].join(', '),
    _ => '$value',
  };
}

/// What the record is called: its name, or the spend's note and amount.
String _title(ConflictRow conflict, Json record) => switch (conflict.type) {
      RecordType.month => monthLabel(conflict.year!, conflict.month!),
      RecordType.dailySpend => 'Gasto de ${_value('amount', record)}${record['note'] == null ? '' : ' (${record['note']})'}',
      RecordType.monthItem || RecordType.templateItem => record['name'] as String,
    };

/// Edits made on this device that lost to a change made elsewhere: what the server has, what was
/// left out, and the choice to put it back.
class ConflictsScreen extends StatefulWidget {
  const ConflictsScreen({super.key});

  @override
  State<ConflictsScreen> createState() => _ConflictsScreenState();
}

class _ConflictsScreenState extends State<ConflictsScreen> {
  final _account = AccountRepository.instance;
  List<({ConflictRow conflict, Json? current})>? _entries;

  @override
  void initState() {
    super.initState();
    _account.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _account.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final entries = await _account.conflictList();
      if (mounted) setState(() => _entries = entries);
    } catch (err) {
      // The session ended under this page, which has a message of its own.
      if (!mounted || !Session.instance.signedIn) return;
      toast('Não foi possível carregar', description: errorMessage(err), tone: ToastTone.error);
    }
  }

  Future<void> _settle(Future<void> Function() action) async {
    try {
      await action();
    } catch (err) {
      toast('Não foi possível salvar', description: errorMessage(err), tone: ToastTone.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    return Scaffold(
      appBar: AppBar(title: const Text('Alterações para revisar')),
      body: switch (entries) {
        null => const Center(child: CircularProgressIndicator()),
        [] => const EmptyState(icon: LucideIcons.check, title: 'Nada para revisar'),
        _ => ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            itemCount: entries.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, index) {
              final (:conflict, :current) = entries[index];
              return _ConflictCard(
                conflict: conflict,
                current: current,
                onUseMine: () => _settle(() => _account.useMine(conflict)),
                onDismiss: () => _settle(() => _account.dismiss(conflict)),
              );
            },
          ),
      },
    );
  }
}

class _ConflictCard extends StatelessWidget {
  const _ConflictCard({required this.conflict, required this.current, required this.onUseMine, required this.onDismiss});

  final ConflictRow conflict;

  /// The record as it is now, `null` when it is gone.
  final Json? current;
  final VoidCallback onUseMine;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final current = this.current;
    final palette = context.palette;
    final mine = jsonDecode(conflict.mine) as Json;
    final place = switch (conflict.type) {
      RecordType.templateItem => 'Template',
      RecordType.month => 'Mês',
      _ => monthLabel(conflict.year!, conflict.month!),
    };
    final explanation = switch (conflict.kind) {
      ConflictKind.edited => 'Mudou aqui e em outro lugar. Ficou o valor de lá.',
      ConflictKind.deleted => 'Você excluiu aqui, mas mudou em outro lugar. Foi mantido.',
      ConflictKind.rejected => conflict.message!,
    };
    final lost = (jsonDecode(conflict.lost) as Json).keys;
    final fields = [
      // Something new that was refused is gone from here as a whole, so all it had is shown.
      for (final field in lost.isEmpty && conflict.kind == ConflictKind.rejected
          ? [for (final group in conflict.type.groups) ...group].where((field) => mine[field] != null && field != 'needsReview')
          : lost)
        // The expression goes with the amount, which already says what it comes to.
        if (field != 'expression') field,
    ];
    final mineLabel = conflict.kind == ConflictKind.deleted ? 'Excluir mesmo assim' : 'Usar o meu';
    return Panel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(place, style: TextStyle(fontSize: 13, color: palette.muted)),
          Text(_title(conflict, mine), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: palette.highlighted)),
          const SizedBox(height: 4),
          Text(explanation, style: TextStyle(fontSize: 14, height: 1.4, color: palette.muted)),
          for (final field in fields) ...[
            const SizedBox(height: 8),
            Text(_fieldLabels[field] ?? field, style: TextStyle(fontSize: 13, color: palette.muted)),
            if (field == 'note')
              // Too long for a row, and what the person may want to copy.
              SelectableText(_value(field, mine), style: TextStyle(fontSize: 14, height: 1.4, color: palette.highlighted))
            else ...[
              if (current != null) FigureRow(label: 'Ficou', value: _value(field, current)),
              FigureRow(label: 'O meu', value: _value(field, mine), strong: true),
            ],
          ],
          const SizedBox(height: 12),
          if (current != null && conflict.kind != ConflictKind.rejected) ...[
            ActionButton(
              label: mineLabel,
              style: ActionStyle.subtle,
              danger: conflict.kind == ConflictKind.deleted,
              onPressed: onUseMine,
            ),
            const SizedBox(height: 4),
          ],
          TextButton(
            onPressed: onDismiss,
            child: Text(conflict.kind == ConflictKind.rejected || current == null ? 'Entendi' : 'Deixar como está'),
          ),
        ],
      ),
    );
  }
}
