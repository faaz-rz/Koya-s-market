import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_environment.dart';
import '../../orders/models/order.dart';
import '../../store/providers/store_provider.dart';

final adminOrderBillRepositoryProvider = Provider<AdminOrderBillRepository>((
  ref,
) {
  final session = ref.watch(
    storeProvider.select((state) => (state.profile?.id, state.isAdminAccount)),
  );
  return AdminOrderBillRepository(
    client: AppEnvironment.hasSupabaseConfig ? Supabase.instance.client : null,
    canUseDemo: AppEnvironment.allowAdminDemo && session.$2,
  );
});

class AdminOrderBillRepository {
  AdminOrderBillRepository({SupabaseClient? client, bool canUseDemo = false})
    : _client = client,
      _canUseDemo = canUseDemo;

  final SupabaseClient? _client;
  final bool _canUseDemo;
  final _demo = <String, List<OrderBillRevision>>{};
  static const _timeout = Duration(seconds: 20);
  static const _fields =
      'revision, reason, created_at, items, '
      'delivery_charge_paise, discount_paise';

  OrderBillRevision? latestDemoRevision(String orderId) =>
      _demo[orderId]?.firstOrNull;

  Future<List<OrderBillRevision>> list(String orderId) async {
    final client = _client;
    if (client == null) {
      if (!_canUseDemo) throw StateError('Staff access is required.');
      return List.unmodifiable(_demo[orderId] ?? const []);
    }
    final rows = await client
        .from('order_bill_revisions')
        .select(_fields)
        .eq('order_id', orderId)
        .order('revision', ascending: false)
        .limit(50)
        .timeout(_timeout);
    return rows.map(_fromRow).toList(growable: false);
  }

  Future<OrderBillRevision> save(
    String orderId,
    OrderBillRevision correction,
  ) async {
    final client = _client;
    if (client == null) {
      if (!_canUseDemo) throw StateError('Staff access is required.');
      final revisions = _demo.putIfAbsent(orderId, () => []);
      if (correction.revision != (revisions.firstOrNull?.revision ?? 0) + 1) {
        throw const PostgrestException(code: 'PT409', message: 'Stale bill.');
      }
      revisions.insert(0, correction);
      return correction;
    }

    final row = await client
        .from('order_bill_revisions')
        .insert({
          'order_id': orderId,
          'revision': correction.revision,
          'reason': correction.reason,
          'items': [
            for (final item in correction.items)
              {
                'name': item.name,
                'unit': item.unit,
                'quantity': item.quantity,
                'unit_price_paise': item.unitPricePaise,
              },
          ],
          'delivery_charge_paise': correction.deliveryChargePaise,
          'discount_paise': correction.discountPaise,
        })
        .select(_fields)
        .single()
        .timeout(_timeout);
    return _fromRow(row);
  }

  static OrderBillRevision _fromRow(Map<String, dynamic> row) =>
      OrderBillRevision(
        revision: row['revision'] as int,
        reason: row['reason'] as String,
        createdAt: DateTime.parse(row['created_at'] as String),
        items: [
          for (final item in row['items'] as List<dynamic>)
            OrderItemSnapshot(
              productId: '',
              visualKey: '',
              name: item['name'] as String,
              unit: item['unit'] as String,
              quantity: item['quantity'] as int,
              unitPricePaise: item['unit_price_paise'] as int,
            ),
        ],
        deliveryChargePaise: row['delivery_charge_paise'] as int,
        discountPaise: row['discount_paise'] as int,
      );
}
