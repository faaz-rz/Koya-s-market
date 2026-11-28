import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_environment.dart';
import '../../../core/utils/price_format.dart';
import '../../orders/models/order.dart';
import '../data/admin_order_bill_repository.dart';
import '../printing/order_bill_printer.dart';

Future<void> showOrderBill(BuildContext context, CustomerOrder order) =>
    showDialog<void>(
      context: context,
      builder: (_) => _OrderBillDialog(order: order),
    );

String? tryPrintOrderBill(WidgetRef ref, CustomerOrder order) {
  try {
    ref.read(orderBillPrinterProvider)(order);
    return null;
  } on StateError catch (error) {
    return error.message;
  } catch (_) {
    return 'The bill could not be opened. Please try again.';
  }
}

void printOrOpenOrderBill(
  BuildContext context,
  WidgetRef ref,
  CustomerOrder order,
  ValueChanged<String?> onError,
) {
  if (AppEnvironment.hasSupabaseConfig) {
    showOrderBill(context, order);
    return;
  }
  final revision = ref
      .read(adminOrderBillRepositoryProvider)
      .latestDemoRevision(order.id);
  onError(
    tryPrintOrderBill(
      ref,
      revision == null ? order : order.copyWith(billRevision: revision),
    ),
  );
}

class _OrderBillDialog extends ConsumerStatefulWidget {
  const _OrderBillDialog({required this.order});
  final CustomerOrder order;

  @override
  ConsumerState<_OrderBillDialog> createState() => _OrderBillDialogState();
}

class _OrderBillDialogState extends ConsumerState<_OrderBillDialog> {
  late Future<List<OrderBillRevision>> _revisions = _load();
  int? _selected;
  String? _printError;

  Future<List<OrderBillRevision>> _load() =>
      ref.read(adminOrderBillRepositoryProvider).list(widget.order.id);

  void _reload() => setState(() {
    _selected = null;
    _revisions = _load();
  });

  Future<void> _edit(OrderBillRevision? latest) async {
    await showDialog<OrderBillRevision>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _BillEditor(
        order: widget.order,
        latest: latest,
        repository: ref.read(adminOrderBillRepositoryProvider),
      ),
    );
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    return FutureBuilder<List<OrderBillRevision>>(
      future: _revisions,
      builder: (context, snapshot) {
        final loaded = snapshot.connectionState == ConnectionState.done;
        final revisions = loaded ? snapshot.data : null;
        final latest = revisions?.firstOrNull;
        final current = _selected == null
            ? latest
            : revisions
                  ?.where((bill) => bill.revision == _selected)
                  .firstOrNull;
        return AlertDialog(
          title: Text('Bill · ${order.displayReference}'),
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 16,
          ),
          content: SizedBox(
            width: 520,
            child: !loaded
                ? const LinearProgressIndicator()
                : revisions == null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Saved bill revisions could not be loaded. You can still print the original order bill.',
                      ),
                      if (_printError != null)
                        Semantics(liveRegion: true, child: Text(_printError!)),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DropdownButtonFormField<int>(
                        key: ValueKey('bill-version-${latest?.revision ?? 0}'),
                        initialValue: current?.revision ?? 0,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Bill version',
                        ),
                        items: [
                          for (final revision in revisions)
                            DropdownMenuItem(
                              value: revision.revision,
                              child: Text('Revision ${revision.revision}'),
                            ),
                          const DropdownMenuItem(
                            value: 0,
                            child: Text('Original bill'),
                          ),
                        ],
                        onChanged: (version) =>
                            setState(() => _selected = version),
                      ),
                      if (current != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            '${DateFormat('d MMM yyyy, h:mm a').format(current.createdAt.toLocal())}\n'
                            '${current.reason}',
                          ),
                        ),
                      for (final item in current?.items ?? order.items)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(item.name),
                          subtitle: Text(
                            '${item.quantity} × ${item.unit} · ${formatPrice(item.totalPaise)}',
                          ),
                        ),
                      const Divider(),
                      Text(
                        'Bill total ${formatPrice(current?.totalPaise ?? order.totalPaise)}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      if (current != null)
                        Text(
                          'Original order total ${formatPrice(order.totalPaise)}',
                        ),
                      if (_printError != null)
                        Semantics(liveRegion: true, child: Text(_printError!)),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
            if (loaded && revisions == null) ...[
              OutlinedButton(onPressed: _reload, child: const Text('Retry')),
              TextButton(
                onPressed: () {
                  final error = tryPrintOrderBill(ref, order);
                  setState(() => _printError = error);
                },
                child: const Text('Print original bill'),
              ),
            ],
            if (revisions != null)
              OutlinedButton(
                onPressed: () => _edit(latest),
                child: const Text('Edit bill'),
              ),
            if (revisions != null)
              FilledButton.icon(
                key: const Key('staff-print-bill-version'),
                onPressed: () {
                  final error = tryPrintOrderBill(
                    ref,
                    order.copyWith(billRevision: current),
                  );
                  setState(() => _printError = error);
                },
                icon: const Icon(Icons.print_outlined),
                label: const Text('Print'),
              ),
          ],
        );
      },
    );
  }
}

class _BillEditor extends StatefulWidget {
  const _BillEditor({
    required this.order,
    required this.latest,
    required this.repository,
  });

  final CustomerOrder order;
  final OrderBillRevision? latest;
  final AdminOrderBillRepository repository;

  @override
  State<_BillEditor> createState() => _BillEditorState();
}

class _BillEditorState extends State<_BillEditor> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  late final _items = [
    for (final item in widget.latest?.items ?? widget.order.items)
      _BillLine(item),
  ];
  late final _delivery = TextEditingController(
    text: _rupees(
      widget.latest?.deliveryChargePaise ?? widget.order.deliveryChargePaise,
    ),
  );
  late final _discount = TextEditingController(
    text: _rupees(
      widget.latest?.discountPaise ?? widget.order.offerDiscountPaise,
    ),
  );
  String? _error;
  bool _saving = false;
  bool _stale = false;
  static const _limit = 100000000;

  @override
  void dispose() {
    for (final item in _items) {
      item.dispose();
    }
    _reason.dispose();
    _delivery.dispose();
    _discount.dispose();
    super.dispose();
  }

  static String _rupees(int paise) => (paise / 100).toStringAsFixed(2);

  static int? _paise(String? value) {
    final text = value?.trim() ?? '';
    if (!RegExp(r'^\d{1,7}(\.\d{1,2})?$').hasMatch(text)) return null;
    final parts = text.split('.');
    final paise =
        int.parse(parts.first) * 100 +
        (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
    return paise <= _limit ? paise : null;
  }

  static String? _required(String? value, int limit) {
    final length = value?.trim().runes.length ?? 0;
    return length == 0 || length > limit ? 'Enter 1–$limit characters.' : null;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final revision = OrderBillRevision(
      revision: (widget.latest?.revision ?? 0) + 1,
      reason: _reason.text.trim(),
      createdAt: DateTime.now(),
      items: [
        for (final line in _items)
          OrderItemSnapshot(
            productId: '',
            visualKey: '',
            name: line.name.text.trim(),
            unit: line.unit.text.trim(),
            quantity: int.parse(line.quantity.text.trim()),
            unitPricePaise: _paise(line.rate.text)!,
          ),
      ],
      deliveryChargePaise: _paise(_delivery.text)!,
      discountPaise: _paise(_discount.text)!,
    );
    if (revision.subtotalPaise > _limit ||
        revision.totalPaise < 0 ||
        revision.totalPaise > _limit) {
      setState(
        () => _error = 'Check the item totals, delivery fee and discount.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await widget.repository.save(widget.order.id, revision);
      if (mounted) Navigator.of(context).pop(saved);
    } on PostgrestException catch (error) {
      if (!mounted) return;
      final stale = error.code == 'PT409' || error.code == '23505';
      setState(() {
        _stale = stale;
        _error = stale
            ? 'Someone else saved a revision. Close this editor and reopen the bill to see it.'
            : error.code == '22023'
            ? error.message
            : 'The bill could not be saved. Please try again.';
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Could not confirm the save. Reopen the bill to check for the revision.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _removeItem(int index) {
    final item = _items[index];
    setState(() => _items.removeAt(index));
    WidgetsBinding.instance.addPostFrameCallback((_) => item.dispose());
  }

  Widget _field(
    TextEditingController controller,
    String label,
    String? Function(String?) validator, {
    Key? key,
    TextInputType? keyboardType,
  }) => TextFormField(
    key: key,
    controller: controller,
    validator: validator,
    keyboardType: keyboardType,
    enabled: !_saving,
    decoration: InputDecoration(labelText: label),
  );

  Widget _money(TextEditingController controller, String label) => _field(
    controller,
    label,
    (value) => _paise(value) == null ? 'Enter a valid amount.' : null,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: const Text('Edit bill'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      content: SizedBox(
        width: 520,
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'A bill correction creates a new printable revision. The original order and recorded payment stay available for comparison.',
              ),
              const SizedBox(height: 12),
              for (final (index, line) in _items.indexed)
                Padding(
                  key: ObjectKey(line),
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text('Item ${index + 1}')),
                          IconButton(
                            tooltip: 'Remove item ${index + 1}',
                            onPressed: _saving || _items.length == 1
                                ? null
                                : () => _removeItem(index),
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ],
                      ),
                      _field(
                        line.name,
                        'Item name',
                        (value) => _required(value, 200),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          SizedBox(
                            width: 132,
                            child: _field(
                              line.unit,
                              'Unit',
                              (value) => _required(value, 80),
                            ),
                          ),
                          SizedBox(
                            width: 112,
                            child: _field(
                              line.quantity,
                              'Quantity',
                              (value) {
                                final qty = int.tryParse(value?.trim() ?? '');
                                return qty == null || qty < 1 || qty > 9999
                                    ? 'Use 1–9999.'
                                    : null;
                              },
                              key: Key('staff-bill-quantity-$index'),
                              keyboardType: TextInputType.number,
                            ),
                          ),
                          SizedBox(
                            width: 132,
                            child: _money(line.rate, 'Rate (₹)'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _saving || _items.length >= 200
                      ? null
                      : () => setState(() => _items.add(_BillLine())),
                  icon: const Icon(Icons.add),
                  label: const Text('Add bill item'),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SizedBox(
                    width: 180,
                    child: _money(_delivery, 'Delivery fee (₹)'),
                  ),
                  SizedBox(
                    width: 180,
                    child: _money(_discount, 'Discount (₹)'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _field(
                _reason,
                'Reason for correction',
                (value) => _required(value, 500),
                key: const Key('staff-bill-reason'),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Semantics(liveRegion: true, child: Text(_error!)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving || _stale ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save revision'),
        ),
      ],
    ),
  );
}

class _BillLine {
  _BillLine([OrderItemSnapshot? item])
    : name = TextEditingController(text: item?.name),
      unit = TextEditingController(text: item?.unit),
      quantity = TextEditingController(text: '${item?.quantity ?? 1}'),
      rate = TextEditingController(
        text: _BillEditorState._rupees(item?.unitPricePaise ?? 0),
      );

  final TextEditingController name;
  final TextEditingController unit;
  final TextEditingController quantity;
  final TextEditingController rate;

  void dispose() {
    name.dispose();
    unit.dispose();
    quantity.dispose();
    rate.dispose();
  }
}
