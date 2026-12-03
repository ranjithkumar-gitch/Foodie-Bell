import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../data/providers/order_actions.dart';
import '../../data/providers/settlement_provider.dart';
import '../widgets/currency_text.dart';
import 'daily_money.dart';
import '../widgets/busy_overlay.dart';
import 'settlement_report.dart';

String _rupees(int paise) => AppFormat.currency(paise / 100);

String _kindText(PartyMoneyLine l) => switch (l.kind) {
  MoneyLineKind.codCash => l.todayDayFeePaise == 0
      ? 'COD cash'
      : l.todayPaise <= l.todayDayFeePaise
      ? 'day fee'
      : 'COD cash + day fee',
  MoneyLineKind.deliveryFees => 'delivery fees',
  MoneyLineKind.shopPayout => 'COD orders',
  MoneyLineKind.shopUpiDues => 'commission + delivery',
  _ => 'order money',
};

/// The one sentence: "Pay your Manager ₹155" / "Your Manager pays you ₹80".
String partyNetTitle(PartyNet n) => switch (n.leftPaise) {
  0 => 'Settled with your Manager ✓',
  > 0 && final p => 'Pay your Manager ${_rupees(p)}',
  final p => 'Your Manager pays you ${_rupees(-p)}',
};

/// Where the amount comes from: today's parts, then the rest.
String partyNetDetail(PartyNet n) {
  final left = n.leftPaise;
  final today = [
    for (final l in n.lines)
      if (l.todayPaise > 0) l,
  ];
  // Added or taken off, from the side the amount is paid in.
  String sign(bool adds, bool first) => adds ? (first ? '' : '+ ') : '− ';
  final parts = <String>[
    for (final l in [...today.where((l) => l.iPay == n.iPay), ...today.where((l) => l.iPay != n.iPay)])
      '${sign(l.iPay == n.iPay, l == today.firstWhere((x) => x.iPay == n.iPay, orElse: () => today.first))}${_rupees(l.todayPaise)} ${_kindText(l)}',
  ];
  final rest = left > 0 ? n.earlierPaise : -n.earlierPaise;
  if (rest > 0) parts.add('${parts.isEmpty ? '' : '+ '}${_rupees(rest)} from earlier days');
  if (rest < 0) parts.add('− ${_rupees(-rest)} earlier days and payments');
  return parts.join(' ');
}

/// "Today's money" for a Driver or Vendor: the one amount between them and
/// their Manager (2026-12-03). The Manager marks each payment settled and
/// it counts at once (2026-11-20); the Driver or Vendor can report a problem
/// within 24 hours. Payments recorded before then may still ask for a Yes /
/// No here.
class PartyTodayMoneyCard extends ConsumerWidget {
  const PartyTodayMoneyCard({super.key, required this.lines, required this.me, this.onOpenPayments, this.title = 'Today’s money'});

  final String title;

  final List<PartyMoneyLine> lines;
  final PartyKey me;

  /// Opens the full payment list.
  final VoidCallback? onOpenPayments;

  Future<void> _answer(BuildContext context, SettlementTransfer t, bool confirm) async {
    String? note;
    if (!confirm) {
      final c = TextEditingController();
      note = await showDialog<String>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('What is wrong with this payment?'),
          content: TextField(
            controller: c,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'e.g. the amount is different'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Back')),
            ElevatedButton(onPressed: () => c.text.trim().isEmpty ? null : Navigator.pop(d, c.text.trim()), child: const Text('Send')),
          ],
        ),
      );
      if (note == null) return;
    }
    try {
      await runBusy(() => acknowledgeSettlementTransfer(t.id, confirm: confirm, note: note));
    } on OrderActionException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.colors;
    final net = PartyNet(lines);
    // Settled on an earlier day with nothing new today: nothing to show.
    final empty = lines.isEmpty || (net.state == MoneyLineState.done && !net.hasToday);
    final allDone = net.state == MoneyLineState.done;
    return Container(
      key: const Key('partyTodayMoneyCard'),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: !empty && allDone ? palette.success : palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          if (empty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Nothing to settle with your Manager right now.', style: TextStyle(color: palette.textSecondary)),
            ),
          if (!empty) _PartyNetRow(net: net, me: me, onAnswer: (t, ok) => _answer(context, t, ok)),
          if (onOpenPayments != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: onOpenPayments, child: const Text('All settlements')),
            ),
        ],
      ),
    );
  }
}

class _PartyNetRow extends StatelessWidget {
  const _PartyNetRow({required this.net, required this.me, required this.onAnswer});
  final PartyNet net;
  final PartyKey me;
  final void Function(SettlementTransfer t, bool confirm) onAnswer;

  @override
  Widget build(BuildContext context) {
    final palette = context.colors;
    final state = net.state;
    final done = state == MoneyLineState.done;
    final toAnswer = [
      for (final t in net.pending)
        if (t.counterparty == me) t,
    ];
    final mine = [
      for (final t in net.pending)
        if (t.counterparty != me) t,
    ];
    final note = done || toAnswer.isNotEmpty || mine.isNotEmpty
        ? null
        : net.iPay
        ? 'Your Manager marks it settled when they get it.'
        : 'Your Manager marks it settled when they pay you.';
    // Settled payments still open to a report, or with a report going (2026-11-20).
    final settled = [
      for (final t in net.transfers)
        if (t.status == 'voided' || (t.status == 'confirmed' && (t.canReport(me) || t.report != null))) t,
    ];
    final detail = partyNetDetail(net);
    return Padding(
      key: const ValueKey('partyNet'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                done ? Icons.check_circle_rounded : (net.iPay ? Icons.north_east_rounded : Icons.south_west_rounded),
                size: 22,
                color: done ? palette.success : palette.textSecondary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      partyNetTitle(net),
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: done ? palette.success : palette.textPrimary),
                    ),
                    if (!done && detail.isNotEmpty) Text(detail, style: TextStyle(color: palette.textSecondary, fontSize: 13)),
                    if (note != null) Text(note, style: TextStyle(color: palette.textSecondary, fontSize: 13)),
                    for (final t in mine)
                      Text(
                        'You recorded ${_rupees(t.amountPaise)} — waiting for your Manager to confirm.',
                        style: TextStyle(color: palette.warning, fontSize: 12.5),
                      ),
                    if (net.disputed)
                      Text(
                        'A payment here was disputed. Your Manager will sort it out.',
                        style: TextStyle(color: palette.error, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                  ],
                ),
              ),
            ],
          ),
          for (final t in settled)
            Padding(
              padding: const EdgeInsets.only(left: 32),
              child: SettledPaymentNote(
                transfer: t,
                me: me,
                text:
                    '${t.from == me ? 'Your Manager marked receiving' : 'Your Manager marked paying you'} ${_rupees(t.amountPaise)}'
                    '${t.method == 'upi' ? ' by UPI' : ' in cash'}',
              ),
            ),
          for (final t in toAnswer)
            Padding(
              padding: const EdgeInsets.only(left: 32, top: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${t.from == me ? 'Your Manager says they received' : 'Your Manager says they paid you'} ${_rupees(t.amountPaise)}'
                    '${t.method == 'upi' ? ' by UPI ${t.reference ?? ''}' : ' in cash'}',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(key: ValueKey('reject:${t.id}'), onPressed: () => onAnswer(t, false), child: const Text('Something’s wrong')),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton(
                          key: ValueKey('confirm:${t.id}'),
                          onPressed: () => onAnswer(t, true),
                          child: Text(t.from == me ? 'Yes, I paid it' : 'Yes, received'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
