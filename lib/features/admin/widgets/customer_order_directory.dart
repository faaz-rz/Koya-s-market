import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/price_format.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/koyas_surface.dart';
import '../../orders/models/order.dart';
import '../../orders/widgets/order_status_ui.dart';
import '../analytics/admin_sales_analytics.dart';

class CustomerOrderDirectory extends StatefulWidget {
  const CustomerOrderDirectory({
    required this.orders,
    required this.onOpenOrder,
    super.key,
  });

  final List<CustomerOrder> orders;
  final ValueChanged<CustomerOrder> onOpenOrder;

  @override
  State<CustomerOrderDirectory> createState() => _CustomerOrderDirectoryState();
}

class _CustomerOrderDirectoryState extends State<CustomerOrderDirectory> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<CustomerOrder>>{};
    final byDate = [...widget.orders]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    for (final order in byDate) {
      final id = order.customerId;
      if (id != null && id.isNotEmpty) {
        groups.putIfAbsent(id, () => []).add(order);
      }
    }
    final digits = _query.replaceAll(RegExp(r'\D'), '');
    final phoneQuery = RegExp(r'^[\d\s+()-]+$').hasMatch(_query) ? digits : '';
    final visible = groups.entries
        .where(
          (entry) => entry.value.any((order) {
            final fields = [
              order.customerName,
              order.customerPhone,
              order.displayReference,
              order.customerDisplayNumber,
            ];
            return fields.any(
                  (value) => value.toLowerCase().contains(_query),
                ) ||
                (phoneQuery.isNotEmpty &&
                    order.customerPhone
                        .replaceAll(RegExp(r'\D'), '')
                        .contains(phoneQuery));
          }),
        )
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('admin-customer-search'),
          onChanged: (query) =>
              setState(() => _query = query.trim().toLowerCase()),
          decoration: const InputDecoration(
            labelText: 'Search customers',
            hintText: 'Name, phone, or order number',
            prefixIcon: Icon(Icons.search_rounded),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (visible.isEmpty)
          const EmptyState(
            icon: Icons.people_outline_rounded,
            title: 'No customers found',
            message: 'Customer accounts appear here after their first order.',
          ),
        for (final entry in visible)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: KoyasSurface(
              padding: EdgeInsets.zero,
              child: ExpansionTile(
                key: ValueKey('admin-customer-${entry.key}'),
                leading: const Icon(Icons.person_outline_rounded),
                title: Text(
                  entry.value.first.customerName.isEmpty
                      ? 'Customer'
                      : entry.value.first.customerName,
                ),
                subtitle: Text(
                  [
                    if (entry.value.first.customerPhone.isNotEmpty)
                      entry.value.first.customerPhone,
                    '${entry.value.length} ${entry.value.length == 1 ? 'order' : 'orders'}',
                  ].join(' · '),
                ),
                children: [
                  for (final order in entry.value)
                    ListTile(
                      title: Text('Order ${order.displayReference}'),
                      subtitle: Text(
                        [
                          DateFormat('d MMM yyyy').format(
                            AdminSalesAnalyticsCalculator.storeDate(
                              order.createdAt,
                            ),
                          ),
                          order.status.label,
                          formatPrice(order.totalPaise),
                        ].join(' · '),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => widget.onOpenOrder(order),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
