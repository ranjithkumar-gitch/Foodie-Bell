import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../data/providers/settlement_provider.dart';
import '../../../shared/settlement/daily_money.dart';
import '../../../shared/settlement/settlement_report.dart';
import '../../../shared/widgets/currency_text.dart';

String _rupees(int paise) => AppFormat.currency(paise / 100);

String _orders(int n) => n == 1 ? '1 order' : '$n orders';

String _kindText(ManagerMoneyLine l) => switch (l.kind) {
  MoneyLineKind.codCash => l.dayFeePaise == 0
      ? 'COD cash'
      : l.assessedPaise <= l.dayFeePaise
      ? 'day fee'
      : 'COD cash + day fee',
  MoneyLineKind.deliveryFees => 'delivery fees',
  MoneyLineKind.shopPayout => 'COD orders',
  MoneyLineKind.shopUpiDues => 'commission + delivery',
  MoneyLineKind.quicky => 'QuickMandi’s share',
  MoneyLineKind.other => 'order money',
};

/// The one sentence on a person's row: "Pays you ₹155" / "You pay ₹80".
String managerNetTitle(ManagerPartyNet n, int paise) {
  if (n.party == 'quicky') return paise > 0 ? 'QuickMandi owes you ${_rupees(paise)}' : 'You pay ${_rupees(-paise)}';
  return paise > 0 ? 'Pays you ${_rupees(paise)}' : 'You pay ${_rupees(-paise)}';
}

/// Where the amount comes from: today's parts, then what earlier days left.
String managerNetDetail(ManagerPartyNet n) {
  final parts = <String>[
    for (final l in n.lines)
      if (l.assessedPaise > 0)
        '${n.lines.where((x) => x.assessedPaise > 0).length > 1 && l != n.lines.first ? (l.collect == n.lines.first.collect ? '+ ' : '− ') : ''}'
            '${_rupees(l.assessedPaise)} ${_kindText(l)}',
  ];
  final orders = n.lines.fold(0, (a, l) => l.orders > a ? l.orders : a);
  return [
    parts.join(' '),
    if (orders > 0 && n.party != 'quicky') _orders(orders),
    if (n.openingPaise != 0) '${_rupees(n.openingPaise.abs())} ${n.openingPaise > 0 ? 'owed to you' : 'owed by you'} from earlier days',
  ].where((p) => p.isNotEmpty).join(' · ');
}

/// The Manager's daily settlement (simplified 2026-12-03): one row per
/// person with the one amount to settle and one button. "Received" / "Paid"
/// counts at once; the other side has 24 hours to report a problem. Money
/// with QuickMandi is marked settled by QuickMandi.
class ManagerTodayMoneyCard extends StatelessWidget {
  const ManagerTodayMoneyCard({
    super.key,
    required this.statement,
    required this.managerKey,
    required this.transfers,
    required this.partyName,
    required this.onRecord,
    required this.onAnswer,
    this.readOnly = false,
  });

  /// A past (closed) day: lines show, nothing can be marked settled.
  final bool readOnly;

  final SettlementStatement statement;
  final PartyKey managerKey;

  /// The Manager's live settlement payments.
  final List<SettlementTransfer> transfers;
  final String Function(PartyKey) partyName;

  /// Settle with [party]: positive [netPaise] was received, negative is paid.
  final void Function(PartyKey party, int netPaise) onRecord;

  /// Confirm or reject a payment the other side recorded.
  final void Function(SettlementTransfer transfer, bool confirm) onAnswer;

  @override
  Widget build(BuildContext context) {
    final palette = context.colors;
    final nets = managerPartyNets(statement, managerKey, transfers: transfers);
    final known = statementPaymentIds(statement);
    final done = nets.where((n) => n.state(known) == MoneyLineState.done).length;
    final settled = statement.status == SettlementStatus.completed;

    return Container(
      key: const Key('todayMoneyCard'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: settled ? palette.success : palette.border, width: settled ? 1.6 : 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Today’s money', style: Theme.of(context).textTheme.titleLarge)),
              if (settled)
                Text(
                  'Day settled ✓',
                  key: const Key('daySettled'),
                  style: TextStyle(color: palette.success, fontWeight: FontWeight.w800),
                )
              else if (nets.isNotEmpty)
                Text(
                  '$done of ${nets.length} done',
                  key: const Key('dayProgress'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
            ],
          ),
          if (nets.isEmpty) ...[
            const SizedBox(height: 8),
            Text(settled ? 'Nothing to settle for this day.' : 'No order money for this day yet.', style: TextStyle(color: palette.textSecondary)),
          ],
          for (final n in nets)
            _NetTile(net: n, known: known, managerKey: managerKey, partyName: partyName, onRecord: onRecord, onAnswer: onAnswer, readOnly: readOnly),
          if (!settled && nets.isNotEmpty && done == nets.length) ...[
            const SizedBox(height: 10),
            Text(
              'Order money is done. Anything still open is below (cancellations, refunds or problems).',
              style: TextStyle(color: palette.textSecondary, fontSize: 12.5),
            ),
          ],
        ],
      ),
    );
  }
}

/// The theme's buttons are full width (56 high); these sit in a row.
final _compact = ElevatedButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 16));

class _NetTile extends StatelessWidget {
  const _NetTile({
    required this.net,
    required this.known,
    required this.managerKey,
    required this.partyName,
    required this.onRecord,
    required this.onAnswer,
    this.readOnly = false,
  });
  final bool readOnly;
  final ManagerPartyNet net;
  final Set<String> known;
  final PartyKey managerKey;
  final String Function(PartyKey) partyName;
  final void Function(PartyKey party, int netPaise) onRecord;
  final void Function(SettlementTransfer transfer, bool confirm) onAnswer;

  @override
  Widget build(BuildContext context) {
    final palette = context.colors;
    final state = net.state(known);
    final left = net.leftPaise(known);
    final toRecord = net.toRecordPaise(known);
    final name = partyName(net.party);
    final theirs = [
      for (final t in net.pending)
        if (t.counterparty == managerKey) t,
    ];
    final mine = [
      for (final t in net.pending)
        if (t.counterparty != managerKey) t,
    ];
    final withQuicky = net.party == 'quicky';
    // Settled payments still open to a report, or with a report going.
    final settled = [
      for (final t in net.transfers)
        if (t.status == 'voided' || (t.status == 'confirmed' && (t.report != null || (t.reportUntil != null && DateTime.now().isBefore(t.reportUntil!))))) t,
    ];
    final detail = managerNetDetail(net);

    return Padding(
      key: ValueKey('net:${net.party}'),
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                switch (state) {
                  MoneyLineState.done => Icons.check_circle_rounded,
                  MoneyLineState.waiting => Icons.hourglass_top_rounded,
                  MoneyLineState.open => left > 0 ? Icons.south_west_rounded : Icons.north_east_rounded,
                },
                size: 20,
                color: switch (state) {
                  MoneyLineState.done => palette.success,
                  MoneyLineState.waiting => palette.warning,
                  MoneyLineState.open => left > 0 ? palette.success : palette.error,
                },
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: TextStyle(color: palette.textSecondary, fontSize: 13)),
                    Text(
                      state == MoneyLineState.done ? 'Settled ✓' : managerNetTitle(net, state == MoneyLineState.open ? toRecord : left),
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                        color: state == MoneyLineState.done ? palette.success : palette.textPrimary,
                      ),
                    ),
                    if (state != MoneyLineState.done && detail.isNotEmpty) Text(detail, style: TextStyle(color: palette.textSecondary, fontSize: 12.5)),
                  ],
                ),
              ),
              if (state == MoneyLineState.open && !withQuicky && !readOnly)
                ElevatedButton(
                  key: ValueKey('record:${net.party}'),
                  style: _compact,
                  onPressed: () => onRecord(net.party, toRecord),
                  child: Text(toRecord > 0 ? 'Received' : 'Paid'),
                ),
            ],
          ),
          if (withQuicky && state == MoneyLineState.open && !readOnly)
            Padding(
              padding: const EdgeInsets.only(left: 30, top: 2),
              child: Text('QuickMandi marks this settled.', style: TextStyle(color: palette.textSecondary, fontSize: 12.5)),
            ),
          for (final t in settled)
            Padding(
              padding: const EdgeInsets.only(left: 30),
              child: SettledPaymentNote(
                transfer: t,
                me: managerKey,
                text:
                    '${t.recordedBy == managerKey ? 'You marked' : 'QuickMandi marked'} ${_rupees(t.amountPaise)} settled'
                    '${t.method == 'upi' ? ' (UPI)' : ' (cash)'}',
              ),
            ),
          for (final t in mine)
            Padding(
              padding: const EdgeInsets.only(left: 30, top: 2),
              child: Text(
                'You recorded ${_rupees(t.amountPaise)} — waiting for them to confirm',
                style: TextStyle(color: palette.warning, fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
          for (final t in theirs)
            Padding(
              padding: const EdgeInsets.only(left: 30, top: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${t.from == net.party ? 'They say they paid you' : 'They say you paid them'} ${_rupees(t.amountPaise)}'
                    '${t.method == 'upi' ? ' by UPI ${t.reference ?? ''}' : ' in cash'}',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                  Row(
                    children: [
                      TextButton(key: ValueKey('reject:${t.id}'), onPressed: () => onAnswer(t, false), child: const Text('Something’s wrong')),
                      const SizedBox(width: 6),
                      ElevatedButton(key: ValueKey('confirm:${t.id}'), style: _compact, onPressed: () => onAnswer(t, true), child: const Text('Yes, correct')),
                    ],
                  ),
                ],
              ),
            ),
          if (net.disputed.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 30, top: 2),
              child: Text(
                'A payment here was disputed — see “Problems to sort out”.',
                style: TextStyle(color: palette.error, fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
  }
}
