import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:capstone_app/Collector/gcash_qr_page.dart';
import 'package:capstone_app/ui/loading/page_skeleton.dart';
import 'package:capstone_app/widgets/record_data_table.dart';

const Color _kPageBg = Color(0xFFF8FAFC);
const Color _kHeaderGradientStart = Color(0xFF083366);
const Color _kHeaderGradientEnd = Color(0xFF0D47A1);
const Color _kCard = Colors.white;
const Color _kBorder = Color(0xFFE5E7EB);

String _formatPhilippinesDate(String value) {
  final hasTimezone = RegExp(r'(?:[zZ]|[+-]\d{2}:?\d{2})$').hasMatch(value);
  final date = DateTime.tryParse(hasTimezone ? value : '${value}Z');
  if (date == null) return value;

  final philippinesDate = date.toUtc().add(const Duration(hours: 8));
  return DateFormat('MMM d, yyyy • h:mm a').format(philippinesDate);
}

class PaymentMember {
  final String id;
  final String userId;
  final String fullName;
  final String collectedBy;
  final String status;
  final double amount;
  final String userDeceasedId;
  final String? gcashQrId;
  final String? date;
  final String? dateCollected;
  final String? deceasedName;

  const PaymentMember({
    required this.id,
    required this.userId,
    required this.fullName,
    this.collectedBy = '—',
    required this.status,
    required this.amount,
    this.userDeceasedId = '',
    this.gcashQrId,
    this.date,
    this.dateCollected,
    this.deceasedName,
  });
}

typedef PaymentMemberLoader =
    Future<List<PaymentMember>> Function(String status);

class PaidUnpaidMembersPage extends StatefulWidget {
  final int dayungUnitId;
  final int initialTab;
  final PaymentMemberLoader? memberLoader;

  const PaidUnpaidMembersPage({
    super.key,
    required this.dayungUnitId,
    this.initialTab = 0,
    this.memberLoader,
  });

  @override
  State<PaidUnpaidMembersPage> createState() => _PaidUnpaidMembersPageState();
}

class _PaidUnpaidMembersPageState extends State<PaidUnpaidMembersPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _loading = true;
  String? _error;
  List<PaymentMember> _paidMembers = [];
  List<PaymentMember> _unpaidMembers = [];
  final Set<String> _updatingPaymentIds = {};
  final TextEditingController _searchController = TextEditingController();
  String _search = '';
  String? _selectedDeceasedId;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab,
    );
    _loadMembers();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  SupabaseClient? _getClient() {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadMembers() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      if (widget.memberLoader != null) {
        final paid = await widget.memberLoader!('paid');
        final unpaid = await widget.memberLoader!('pending');
        if (!mounted) return;
        setState(() {
          _setMembers(paid, unpaid);
          _loading = false;
        });
        return;
      }

      final client = _getClient();
      if (client == null) {
        if (!mounted) return;
        setState(() {
          _error = 'Supabase is not initialized.';
          _loading = false;
        });
        return;
      }

      final rows = await client
          .from('payments')
          .select(
            'id, user_id, userdeceased, amount, status, paid_at, created_at, deceased_name, users!payments_user_id_fkey(full_name), collector:users!payments_collected_by_fkey(full_name)',
          )
          .eq('dayung_unit_id', widget.dayungUnitId)
          .inFilter('status', ['paid', 'pending', 'unpaid'])
          .order('created_at', ascending: false);

      final list = List<Map<String, dynamic>>.from(rows);
      final unpaidRows = list.where((row) {
        final status = row['status']?.toString().toLowerCase();
        return status != 'paid';
      }).toList();
      final userIds = unpaidRows
          .map((row) => row['user_id']?.toString().trim() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      final deceasedIds = unpaidRows
          .map((row) => row['userdeceased']?.toString().trim() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      final gcashQrIdsByPayment = <String, String>{};
      if (userIds.isNotEmpty && deceasedIds.isNotEmpty) {
        final qrRows = await client
            .from('gcash_qr_codes')
            .select('gcashcodesID, uploaded_by, userdeceased')
            .eq('dayung_unit_id', widget.dayungUnitId)
            .eq('payment_purpose', 'for_userdeceased')
            .inFilter('uploaded_by', userIds)
            .inFilter('userdeceased', deceasedIds)
            .order('created_at', ascending: false);

        for (final qrRow in List<Map<String, dynamic>>.from(qrRows)) {
          final uploadedBy = qrRow['uploaded_by']?.toString().trim() ?? '';
          final userDeceasedId = qrRow['userdeceased']?.toString().trim() ?? '';
          final qrId = qrRow['gcashcodesID']?.toString().trim() ?? '';
          if (uploadedBy.isEmpty || userDeceasedId.isEmpty || qrId.isEmpty) {
            continue;
          }
          gcashQrIdsByPayment.putIfAbsent(
            '$uploadedBy|$userDeceasedId',
            () => qrId,
          );
        }
      }

      final paid = <PaymentMember>[];
      final unpaid = <PaymentMember>[];

      for (final row in list) {
        final status = (row['status'] ?? '').toString();
        final userName =
            ((row['users'] as Map?)?['full_name']?.toString() ?? 'Member')
                .trim();
        final collectorName =
            ((row['collector'] as Map?)?['full_name']?.toString() ?? '').trim();
        final member = PaymentMember(
          id: (row['id'] ?? '').toString(),
          userId: (row['user_id'] ?? '').toString(),
          fullName: userName.isEmpty ? 'Member' : userName,
          collectedBy: collectorName.isEmpty ? '—' : collectorName,
          status: status,
          amount: (row['amount'] is num)
              ? (row['amount'] as num).toDouble()
              : double.tryParse('${row['amount']}') ?? 0,
          userDeceasedId: (row['userdeceased'] ?? '').toString().trim(),
          gcashQrId:
              gcashQrIdsByPayment['${row['user_id']?.toString().trim() ?? ''}|'
                  '${row['userdeceased']?.toString().trim() ?? ''}'],
          date: row['created_at']?.toString(),
          dateCollected: row['paid_at']?.toString(),
          deceasedName: row['deceased_name']?.toString().trim(),
        );

        if (status == 'paid') {
          paid.add(member);
        } else {
          unpaid.add(member);
        }
      }

      if (!mounted) return;
      setState(() {
        _setMembers(paid, unpaid);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Failed to load members: $e';
        _loading = false;
      });
    }
  }

  void _setMembers(List<PaymentMember> paid, List<PaymentMember> unpaid) {
    _paidMembers = paid;
    _unpaidMembers = unpaid;
    final deceasedIds = {
      for (final member in [...paid, ...unpaid])
        if (member.userDeceasedId.isNotEmpty) member.userDeceasedId,
    };
    if (_selectedDeceasedId != null &&
        !deceasedIds.contains(_selectedDeceasedId)) {
      _selectedDeceasedId = null;
    }
  }

  Map<String, String> get _deceasedOptions {
    final options = <String, String>{};
    for (final member in [..._paidMembers, ..._unpaidMembers]) {
      final id = member.userDeceasedId;
      if (id.isEmpty) continue;
      final name = member.deceasedName?.trim();
      options.putIfAbsent(id, () => name?.isNotEmpty == true ? name! : id);
    }
    return options;
  }

  List<PaymentMember> _filteredMembers(List<PaymentMember> members) {
    if (_selectedDeceasedId == null) return [];
    final query = _search.trim().toLowerCase();
    return members
        .where(
          (member) =>
              member.userDeceasedId == _selectedDeceasedId &&
              (query.isEmpty ||
                  member.fullName.toLowerCase().contains(query) ||
                  member.userId.toLowerCase().contains(query) ||
                  member.status.toLowerCase().contains(query)),
        )
        .toList();
  }

  int _memberCountForSelectedDeceased(List<PaymentMember> members) {
    if (_selectedDeceasedId == null) return 0;
    return members
        .where((member) => member.userDeceasedId == _selectedDeceasedId)
        .length;
  }

  Future<void> _confirmMarkPaid(PaymentMember member) async {
    final deceased = member.deceasedName?.isNotEmpty == true
        ? member.deceasedName!
        : 'the deceased member';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirm Payment'),
        content: Text(
          'Mark ${member.fullName}\'s payment of '
          '₱${member.amount.toStringAsFixed(2)} for $deceased as paid?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final client = _getClient();
    if (client == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Supabase is not initialized.')),
      );
      return;
    }

    final collectorId = client.auth.currentUser?.id;
    if (collectorId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('You must be signed in to record payment.'),
        ),
      );
      return;
    }

    setState(() => _updatingPaymentIds.add(member.id));
    try {
      final now = DateTime.now().toUtc().toIso8601String();
      final updated = await client
          .from('payments')
          .update({
            'status': 'paid',
            'paid_at': now,
            'collected_by': collectorId,
            'iscollectedbytreasurer': true,
            'iscollectedbytreasurer_date': now,
          })
          .eq('id', member.id)
          .inFilter('status', ['pending', 'unpaid'])
          .select('id');

      if (updated.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('This payment was already updated. Refreshing...'),
            ),
          );
        }
      } else {
        try {
          final collector = await client
              .from('users')
              .select('full_name')
              .eq('id', collectorId)
              .maybeSingle();
          final collectorName = (collector?['full_name'] ?? 'Collector')
              .toString();

          await client.from('notifications').insert({
            'recipient_id': member.userId,
            'sender_id': collectorId,
            'dayung_unit_id': widget.dayungUnitId,
            'type': 'announcement',
            'title': 'Contribution Payment Recorded',
            'body':
                'You have paid ₱${member.amount.toStringAsFixed(2)} for the deceased member '
                '$deceased. Collected by $collectorName.',
            'announcement_id': null,
            'read_at': null,
            'created_at': now,
          });
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Payment recorded, but notification could not be sent: $e',
                ),
              ),
            );
          }
        }
      }
      if (mounted) await _loadMembers();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to update payment: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _updatingPaymentIds.remove(member.id));
      }
    }
  }

  Future<void> _openGcashQr(PaymentMember member) async {
    final qrId = member.gcashQrId;
    if (qrId == null || qrId.isEmpty) return;

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            GcashQrPage(dayungUnitId: widget.dayungUnitId, initialQrId: qrId),
      ),
    );
    if (mounted) await _loadMembers();
  }

  Widget _buildMemberList(List<PaymentMember> members) {
    if (_loading) {
      return const DayungPageSkeleton(
        layout: DayungSkeletonLayout.list,
        padding: EdgeInsets.all(16),
        itemCount: 3,
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.redAccent),
          ),
        ),
      );
    }

    if (_selectedDeceasedId == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Text(
            'Choose a deceased member to view paid and unpaid users.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF4B5563), fontSize: 16),
          ),
        ),
      );
    }

    final filtered = _filteredMembers(members);
    if (filtered.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.group_off_rounded, size: 44, color: Color(0xFF94A3B8)),
            SizedBox(height: 8),
            Text(
              'No members found.',
              style: TextStyle(color: Color(0xFF4B5563), fontSize: 16),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 900) {
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: filtered.map(_buildMemberCard).toList(),
          );
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            RecordDataTable(
              minWidth: 1120,
              showCheckboxColumn: false,
              columnSpacing: 20,
              horizontalMargin: 16,
              headingRowHeight: 48,
              dataRowMinHeight: 56,
              dataRowMaxHeight: 72,
              columns: const [
                DataColumn(label: Text('Member')),
                DataColumn(label: Text('Payment date')),
                DataColumn(label: Text('Paid at')),
                DataColumn(label: Text('Amount')),
                DataColumn(label: Text('Status')),
                DataColumn(label: Text('Collected By')),
                DataColumn(label: Text('Action')),
              ],
              rows: filtered.map((member) {
                final isPaid = member.status.toLowerCase() == 'paid';
                final statusColor = isPaid
                    ? const Color(0xFF047857)
                    : const Color(0xFFB45309);
                return DataRow(
                  cells: [
                    DataCell(Text(member.fullName)),
                    DataCell(
                      Text(
                        member.date == null
                            ? '—'
                            : _formatPhilippinesDate(member.date!),
                      ),
                    ),
                    DataCell(
                      Text(
                        member.dateCollected == null
                            ? '—'
                            : _formatPhilippinesDate(member.dateCollected!),
                      ),
                    ),
                    DataCell(Text('₱${member.amount.toStringAsFixed(2)}')),
                    DataCell(
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          member.status.toUpperCase(),
                          style: TextStyle(
                            color: statusColor,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                    DataCell(Text(member.collectedBy)),
                    DataCell(
                      isPaid
                          ? const Text('—')
                          : member.gcashQrId != null
                          ? OutlinedButton.icon(
                              onPressed: () => _openGcashQr(member),
                              icon: const Icon(Icons.account_balance_wallet),
                              label: const Text('Paid using GCash'),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                minimumSize: const Size(0, 40),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                            )
                          : FilledButton.icon(
                              onPressed: _updatingPaymentIds.contains(member.id)
                                  ? null
                                  : () => _confirmMarkPaid(member),
                              icon: const Icon(
                                Icons.check_circle_outline_rounded,
                              ),
                              label: Text(
                                _updatingPaymentIds.contains(member.id)
                                    ? 'Updating'
                                    : 'Mark paid',
                              ),
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                minimumSize: const Size(0, 40),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                            ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ],
        );
      },
    );
  }

  Widget _buildMemberCard(PaymentMember member) {
    final isPaid = member.status.toLowerCase() == 'paid';
    final statusColor = isPaid
        ? const Color(0xFF047857)
        : const Color(0xFFB45309);
    final details = <(String, String)>[
      ('Amount', '₱${member.amount.toStringAsFixed(2)}'),
      (
        'Payment date',
        member.date == null ? '—' : _formatPhilippinesDate(member.date!),
      ),
      ('Collected by', member.collectedBy),
      if (member.dateCollected != null)
        ('Paid at', _formatPhilippinesDate(member.dateCollected!)),
    ];

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _kBorder),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A0F172A),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  member.fullName,
                  style: const TextStyle(
                    color: Color(0xFF111827),
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    height: 1.3,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  member.status.toUpperCase(),
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          for (final (label, value) in details)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '$label: $value',
                style: const TextStyle(
                  color: Color(0xFF111827),
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  height: 1.4,
                ),
              ),
            ),
          if (!isPaid) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: member.gcashQrId != null
                  ? OutlinedButton.icon(
                      onPressed: () => _openGcashQr(member),
                      icon: const Icon(Icons.account_balance_wallet),
                      label: const Text('Paid using GCash'),
                    )
                  : FilledButton.icon(
                      onPressed: _updatingPaymentIds.contains(member.id)
                          ? null
                          : () => _confirmMarkPaid(member),
                      icon: const Icon(Icons.check_circle_outline_rounded),
                      label: Text(
                        _updatingPaymentIds.contains(member.id)
                            ? 'Updating...'
                            : 'Mark as Paid',
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSummaryCard({
    required String title,
    required String value,
    required Color color,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _kCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _kBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              value,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: Color(0xFF111827),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchField() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _kBorder),
      ),
      child: TextField(
        controller: _searchController,
        decoration: InputDecoration(
          hintText: 'Search members',
          border: InputBorder.none,
          prefixIcon: const Icon(
            Icons.search_rounded,
            color: Color(0xFF64748B),
          ),
          suffixIcon: _search.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _search = '');
                  },
                  icon: const Icon(Icons.clear_rounded),
                ),
        ),
        onChanged: (value) {
          setState(() {
            _search = value;
          });
        },
      ),
    );
  }

  Future<void> _selectDeceased() async {
    final options = _deceasedOptions;
    if (options.isEmpty) return;

    final selectedId = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        var query = '';
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final normalizedQuery = query.trim().toLowerCase();
            final filteredOptions = options.entries.where((entry) {
              return entry.value.toLowerCase().contains(normalizedQuery) ||
                  entry.key.toLowerCase().contains(normalizedQuery);
            }).toList();

            return AlertDialog(
              title: const Text('Select deceased member'),
              content: SizedBox(
                width: 420,
                height: 380,
                child: Column(
                  children: [
                    TextField(
                      autofocus: true,
                      decoration: InputDecoration(
                        hintText: 'Search deceased member',
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: query.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Clear search',
                                onPressed: () {
                                  setDialogState(() => query = '');
                                },
                                icon: const Icon(Icons.close_rounded),
                              ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        isDense: true,
                      ),
                      onChanged: (value) {
                        setDialogState(() => query = value);
                      },
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: filteredOptions.isEmpty
                          ? const Center(
                              child: Text('No deceased members found.'),
                            )
                          : ListView.builder(
                              itemCount: filteredOptions.length,
                              itemBuilder: (context, index) {
                                final entry = filteredOptions[index];
                                return ListTile(
                                  title: Text(entry.value),
                                  selected: entry.key == _selectedDeceasedId,
                                  onTap: () {
                                    Navigator.of(dialogContext).pop(entry.key);
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
              ],
            );
          },
        );
      },
    );

    if (selectedId != null && mounted) {
      setState(() {
        _selectedDeceasedId = selectedId;
        _search = '';
        _searchController.clear();
      });
    }
  }

  Widget _buildDeceasedSelector() {
    final selectedName = _deceasedOptions[_selectedDeceasedId];
    final isEnabled = _deceasedOptions.isNotEmpty;
    return InkWell(
      onTap: isEnabled ? _selectDeceased : null,
      borderRadius: BorderRadius.circular(14),
      child: InputDecorator(
        isEmpty: selectedName == null,
        decoration: InputDecoration(
          labelText: selectedName == null ? null : 'Select deceased member',
          filled: true,
          fillColor: Colors.white,
          enabled: isEnabled,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 12,
          ),
          suffixIcon: const Icon(Icons.arrow_drop_down_rounded),
        ),
        child: Text(
          selectedName ?? 'Choose deceased member',
          style: TextStyle(
            color: selectedName == null
                ? const Color(0xFF64748B)
                : const Color(0xFF111827),
          ),
        ),
      ),
    );
  }

  Widget _buildSelectionPrompt() {
    final hasOptions = _deceasedOptions.isNotEmpty;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasOptions
                  ? Icons.manage_search_rounded
                  : Icons.people_outline_rounded,
              size: 44,
              color: const Color(0xFF64748B),
            ),
            const SizedBox(height: 10),
            Text(
              hasOptions
                  ? 'Select a deceased member'
                  : 'No deceased members available',
              style: const TextStyle(
                color: Color(0xFF1F2937),
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (hasOptions) ...[
              const SizedBox(height: 4),
              const Text(
                'View their paid and unpaid payments.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _selectDeceased,
                icon: const Icon(Icons.person_search_rounded),
                label: const Text('Choose member'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLoadError() {
    return Center(
      child: Container(
        margin: const EdgeInsets.all(20),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF7ED),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFFED7AA)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Could not load payment records',
              style: TextStyle(
                color: Color(0xFF1F2937),
                fontWeight: FontWeight.w700,
              ),
            ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Error details'),
              children: [SelectableText(_error ?? '')],
            ),
            OutlinedButton.icon(
              onPressed: _loadMembers,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final paidCount = _memberCountForSelectedDeceased(_paidMembers);
    final unpaidCount = _memberCountForSelectedDeceased(_unpaidMembers);

    return Scaffold(
      backgroundColor: _kPageBg,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [_kHeaderGradientStart, _kHeaderGradientEnd],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.only(
                  bottomLeft: Radius.circular(28),
                  bottomRight: Radius.circular(28),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Color(0x22083366),
                    blurRadius: 18,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.3),
                          ),
                        ),
                        child: IconButton(
                          tooltip: 'Back',
                          padding: EdgeInsets.zero,
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: const Icon(
                            Icons.arrow_back_rounded,
                            color: Colors.white,
                            size: 21,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: const Text(
                          'Paid & Unpaid Members',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _buildDeceasedSelector(),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _buildSummaryCard(
                        title: 'Paid',
                        value: _selectedDeceasedId == null ? '—' : '$paidCount',
                        color: const Color(0xFF10B981),
                      ),
                      const SizedBox(width: 10),
                      _buildSummaryCard(
                        title: 'Unpaid',
                        value: _selectedDeceasedId == null
                            ? '—'
                            : '$unpaidCount',
                        color: const Color(0xFFF59E0B),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: Container(
                margin: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                decoration: BoxDecoration(
                  color: _kCard,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 18,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: _loading
                    ? const DayungPageSkeleton(
                        layout: DayungSkeletonLayout.list,
                        padding: EdgeInsets.all(16),
                        itemCount: 3,
                      )
                    : _error != null
                    ? _buildLoadError()
                    : _selectedDeceasedId == null
                    ? _buildSelectionPrompt()
                    : Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Center(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 480,
                                    ),
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: _kPageBg,
                                        borderRadius: BorderRadius.circular(18),
                                        border: Border.all(color: _kBorder),
                                      ),
                                      child: TabBar(
                                        controller: _tabController,
                                        dividerColor: Colors.transparent,
                                        splashFactory: NoSplash.splashFactory,
                                        overlayColor:
                                            const WidgetStatePropertyAll<Color>(
                                              Colors.transparent,
                                            ),
                                        labelColor: const Color(0xFF0D47A1),
                                        labelStyle: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                        unselectedLabelColor: const Color(
                                          0xFF64748B,
                                        ),
                                        indicator: BoxDecoration(
                                          color: const Color(
                                            0xFF0D47A1,
                                          ).withValues(alpha: 0.1),
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        tabs: const [
                                          Tab(text: 'Paid'),
                                          Tab(text: 'Unpaid'),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                _buildSearchField(),
                              ],
                            ),
                          ),
                          Expanded(
                            child: TabBarView(
                              controller: _tabController,
                              children: [
                                _buildMemberList(_paidMembers),
                                _buildMemberList(_unpaidMembers),
                              ],
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
