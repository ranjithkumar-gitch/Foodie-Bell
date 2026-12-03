import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/currency_text.dart';

/// What [SettlementPaymentSheet] returns: the amount, cash or UPI, and an
/// optional reference.
typedef SettlementPaymentInput = ({int amountPaise, bool upi, String? reference});

/// "How was it paid?" (simplified 2026-12-03): the amount to settle, and one
/// tap on Cash or UPI saves it. A different amount or a reference is one
/// more tap away. Saving counts at once; the other side has 24 hours to
/// report a problem.
class SettlementPaymentSheet extends StatefulWidget {
  const SettlementPaymentSheet({super.key, required this.title, required this.suggestedPaise});
  final String title;
  final int suggestedPaise;

  @override
  State<SettlementPaymentSheet> createState() => _SettlementPaymentSheetState();
}

class _SettlementPaymentSheetState extends State<SettlementPaymentSheet> {
  late final _amount = TextEditingController(text: (widget.suggestedPaise / 100).toStringAsFixed(2));
  final _reference = TextEditingController();
  bool _editing = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    super.dispose();
  }

  void _save(bool upi) {
    final rupees = double.tryParse(_amount.text.trim());
    if (rupees == null || rupees <= 0) {
      setState(() => _error = 'Enter the amount.');
      return;
    }
    final reference = _reference.text.trim();
    Navigator.pop<SettlementPaymentInput>(context, (amountPaise: (rupees * 100).round(), upi: upi, reference: reference.isEmpty ? null : reference));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.colors;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
            if (!_editing)
              Row(
                children: [
                  Expanded(
                    child: Text(AppFormat.currency(widget.suggestedPaise / 100), style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
                  ),
                  TextButton(key: const Key('settleChange'), onPressed: () => setState(() => _editing = true), child: const Text('Change')),
                ],
              )
            else ...[
              const SizedBox(height: 12),
              TextField(
                key: const Key('settleAmount'),
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Amount', prefixText: '₹ '),
              ),
              const SizedBox(height: 12),
              TextField(controller: _reference, decoration: const InputDecoration(labelText: 'UPI reference or note (optional)')),
            ],
            if (_error != null) ...[const SizedBox(height: 8), Text(_error!, style: TextStyle(color: palette.error))],
            const SizedBox(height: 16),
            Text('How was it paid?', style: TextStyle(color: palette.textSecondary)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(key: const Key('settleCash'), onPressed: () => _save(false), icon: const Icon(Icons.payments_outlined), label: const Text('Cash')),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton.icon(key: const Key('settleUpi'), onPressed: () => _save(true), icon: const Icon(Icons.qr_code_rounded), label: const Text('UPI')),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text('Counts straight away. They can report a problem within 24 hours.', style: TextStyle(color: palette.textSecondary, fontSize: 12.5)),
          ],
        ),
      ),
    );
  }
}
