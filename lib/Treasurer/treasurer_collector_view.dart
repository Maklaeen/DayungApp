import 'package:capstone_app/ui/theme/branding.dart';
import 'package:capstone_app/ui/loading/page_skeleton.dart';
import 'package:capstone_app/utils/theme_surface.dart';
import 'package:flutter/material.dart';
import 'package:capstone_app/widgets/record_data_table.dart';
import 'package:flutter/gestures.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const Color _collectorText = Color(0xFF1F2937);
const Color _collectorSubText = Color(0xFF4B5563);
const Color _collectorBorder = Color(0xFFE5E7EB);

// ---------------------------------------------------------------------------
// Models
// ---------------------------------------------------------------------------

class _LatePaymentDetail {
  final String deceasedName;
  final double amount;
  final String status;
  final String? dueDate;

  const _LatePaymentDetail({
    required this.deceasedName,
    required this.amount,
    required this.status,
    required this.dueDate,
  });
}

class CollectorSummary {
  final String id;
  final String name;
  final int dayungUnitId;
  const CollectorSummary({
    required this.id,
    required this.name,
    required this.dayungUnitId,
  });
}

class _CollectorMemberRow {
  final String memberName;
  final String paymentMethod;
  final double amountPaid;
  final double amountNeeded;
  final double advanceAmount;
  final int paidDeceasedCount;
  final int lateCount;
  final List<_LatePaymentDetail> latePayments;
  final int unpaidDeceasedCount;
  final int consecutiveLateCount;
  final String? proofUrl;
  final String dropStatus;

  const _CollectorMemberRow({
    required this.memberName,
    required this.paymentMethod,
    required this.amountPaid,
    required this.amountNeeded,
    this.advanceAmount = 0,
    required this.paidDeceasedCount,
    required this.lateCount,
    required this.latePayments,
    required this.unpaidDeceasedCount,
    required this.consecutiveLateCount,
    // ignore: unused_element_parameter
    this.proofUrl,
    required this.dropStatus,
  });

  String get suggestedDropStatus {
    final coveredAmount = amountPaid + advanceAmount;
    if (coveredAmount <= 0) return 'YES';
    if (coveredAmount < amountNeeded) return 'WARNING';
    return 'NO';
  }

  double get unpaidAmount => (amountNeeded - amountPaid - advanceAmount)
      .clamp(0, amountNeeded)
      .toDouble();

  String get paymentStatus {
    if (consecutiveLateCount == 0) return 'On Time';
    if (consecutiveLateCount <= 3) return 'Occasionally Late';
    return 'Frequently Late';
  }
}

// ---------------------------------------------------------------------------
// Collector list page
// ---------------------------------------------------------------------------

class TreasurerCollectorListPage extends StatefulWidget {
  final int dayungUnitId;
  const TreasurerCollectorListPage({super.key, required this.dayungUnitId});

  @override
  State<TreasurerCollectorListPage> createState() =>
      _TreasurerCollectorListPageState();
}

class _TreasurerCollectorListPageState
    extends State<TreasurerCollectorListPage> {
  final _sb = Supabase.instance.client;
  final _searchController = TextEditingController();
  List<CollectorSummary> _collectors = [];
  bool _loading = true;
  String? _error;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _loadCollectors();
  }

  Future<void> _loadCollectors() async {
    try {
      setState(() {
        _loading = true;
        _error = null;
      });

      final collectorRows = List<Map<String, dynamic>>.from(
        await _sb
            .from('dayung_collectors')
            .select('collectors_id, user_id')
            .eq('dayung_unit_id', widget.dayungUnitId),
      );

      final userIds = <String>{};
      for (final row in collectorRows) {
        final userId = (row['user_id'] ?? '').toString();
        if (userId.isNotEmpty) userIds.add(userId);
      }

      final users = userIds.isEmpty
          ? <Map<String, dynamic>>[]
          : List<Map<String, dynamic>>.from(
              await _sb
                  .from('users')
                  .select('id, full_name')
                  .inFilter('id', userIds.toList()),
            );

      final userMap = {for (final u in users) (u['id'] ?? '').toString(): u};

      _collectors = collectorRows
          .map((row) {
            final userId = (row['user_id'] ?? '').toString();
            final collectorId = (row['collectors_id'] ?? '').toString();
            final user = userMap[userId] ?? <String, dynamic>{};
            final name = (user['full_name'] ?? 'Collector').toString();
            return CollectorSummary(
              id: collectorId,
              name: name,
              dayungUnitId: widget.dayungUnitId,
            );
          })
          .where((c) => c.id.isNotEmpty)
          .toList();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load collectors: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<CollectorSummary> get _filteredCollectors {
    final query = _searchQuery.trim().toLowerCase();
    if (query.isEmpty) return _collectors;
    return _collectors
        .where((collector) => collector.name.toLowerCase().contains(query))
        .toList();
  }

  Widget _buildSearchBar() {
    return TextField(
      controller: _searchController,
      onChanged: (value) => setState(() => _searchQuery = value),
      style: const TextStyle(fontSize: 16, color: _collectorText),
      decoration: InputDecoration(
        hintText: 'Search collectors',
        hintStyle: const TextStyle(fontSize: 14, color: _collectorSubText),
        prefixIcon: const Icon(Icons.search_rounded, color: kPrimary),
        suffixIcon: _searchQuery.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                icon: const Icon(Icons.close_rounded, color: _collectorSubText),
                onPressed: () {
                  _searchController.clear();
                  setState(() => _searchQuery = '');
                },
              ),
        filled: true,
        fillColor: Colors.white,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: _collectorBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: _collectorBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: kPrimary, width: 2),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              decoration: const BoxDecoration(
                color: kPrimary,
                borderRadius: BorderRadius.only(
                  bottomLeft: Radius.circular(28),
                  bottomRight: Radius.circular(28),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Color(0xFF1E40AF),
                    blurRadius: 18,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(
                      Icons.arrow_back_rounded,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Collectors',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        fontFamily: 'Montserrat',
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh collectors',
                    onPressed: _loading ? null : _loadCollectors,
                    icon: const Icon(
                      Icons.refresh_rounded,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const DayungPageSkeleton(
                      layout: DayungSkeletonLayout.list,
                      padding: EdgeInsets.all(20),
                    )
                  : _error != null
                  ? _buildLoadError()
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        _buildSearchBar(),
                        const SizedBox(height: 12),
                        if (_collectors.isEmpty)
                          _buildEmptyState(
                            title: 'No collectors yet',
                            message: 'Assigned collectors will appear here.',
                          )
                        else if (_filteredCollectors.isEmpty)
                          _buildEmptyState(
                            title: 'No matches',
                            message: 'Try another name or clear the search.',
                            onClear: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          )
                        else
                          Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  'Collectors',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: _collectorText,
                                  ),
                                ),
                              ),
                              Text(
                                '${_filteredCollectors.length} shown',
                                style: const TextStyle(
                                  color: _collectorSubText,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        if (_filteredCollectors.isNotEmpty)
                          const SizedBox(height: 8),
                        if (_filteredCollectors.isEmpty)
                          const SizedBox.shrink()
                        else
                          RecordDataTable(
                            minWidth: 480,
                            headingRowHeight: 48,
                            dataRowMinHeight: 58,
                            dataRowMaxHeight: 72,
                            columnSpacing: 20,
                            horizontalMargin: 16,
                            showCheckboxColumn: false,
                            columns: const [
                              DataColumn(label: Text('Collector')),
                              DataColumn(label: Text('Details')),
                            ],
                            rows: _filteredCollectors.map((collector) {
                              void openDetails() {
                                Navigator.push<void>(
                                  context,
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        TreasurerCollectorDetailPage(
                                          collector: collector,
                                        ),
                                  ),
                                );
                              }

                              return DataRow(
                                cells: [
                                  DataCell(
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        CircleAvatar(
                                          radius: 16,
                                          backgroundColor: kPrimary.withValues(
                                            alpha: 0.1,
                                          ),
                                          child: Text(
                                            collector.name.isEmpty
                                                ? 'C'
                                                : collector.name[0]
                                                      .toUpperCase(),
                                            style: const TextStyle(
                                              color: kPrimary,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Flexible(
                                          child: Text(
                                            collector.name,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    onTap: openDetails,
                                  ),
                                  DataCell(
                                    IconButton(
                                      tooltip: 'View details',
                                      onPressed: openDetails,
                                      icon: const Icon(
                                        Icons.chevron_right_rounded,
                                      ),
                                    ),
                                    onTap: openDetails,
                                  ),
                                ],
                              );
                            }).toList(),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState({
    required String title,
    required String message,
    VoidCallback? onClear,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Column(
        children: [
          Icon(
            onClear == null ? Icons.groups_outlined : Icons.search_off_rounded,
            size: 38,
            color: _collectorSubText,
          ),
          const SizedBox(height: 10),
          Text(
            title,
            style: TextStyle(
              color: dayungTextColor(context),
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: _collectorSubText),
          ),
          if (onClear != null)
            TextButton.icon(
              onPressed: onClear,
              icon: const Icon(Icons.clear_rounded),
              label: const Text('Clear search'),
            ),
        ],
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
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFFED7AA)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Could not load collectors',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            OutlinedButton.icon(
              onPressed: _loadCollectors,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Collector detail page — tabs as table header
// ---------------------------------------------------------------------------

class TreasurerCollectorDetailPage extends StatefulWidget {
  final CollectorSummary collector;
  const TreasurerCollectorDetailPage({super.key, required this.collector});

  @override
  State<TreasurerCollectorDetailPage> createState() =>
      _TreasurerCollectorDetailPageState();
}

class _TreasurerCollectorDetailPageState
    extends State<TreasurerCollectorDetailPage> {
  int _activeTab = 0; // 0=Cash 1=NotPaid 2=Cashless 3=Totals 4=Monitoring
  final Set<int> _recordedTabs = <int>{};
  final _tableScrollController = ScrollController();
  bool _loading = true;

  List<_CollectorMemberRow> _allRows = [];

  @override
  void initState() {
    super.initState();
    _loadMembers();
  }

  Future<void> _loadMembers() async {
    try {
      final applicationRows = List<Map<String, dynamic>>.from(
        await Supabase.instance.client
            .from('applications')
            .select('user_id')
            .eq('dayung_unit_id', widget.collector.dayungUnitId)
            .eq('status', 'approved')
            .eq('assigned_collector', widget.collector.id),
      );
      final memberIds = applicationRows
          .map((row) => (row['user_id'] ?? '').toString())
          .where((id) => id.isNotEmpty)
          .toSet();

      if (memberIds.isEmpty) {
        if (mounted) setState(() => _loading = false);
        return;
      }

      final userRows = List<Map<String, dynamic>>.from(
        await Supabase.instance.client
            .from('users')
            .select('id, full_name')
            .inFilter('id', memberIds.toList()),
      );
      final names = {
        for (final row in userRows)
          (row['id'] ?? '').toString(): (row['full_name'] ?? 'Member')
              .toString(),
      };

      final paymentMonitoringRows = List<Map<String, dynamic>>.from(
        await Supabase.instance.client
            .from('payments')
            .select(
              'id, user_id, userdeceased, deceased_name, amount, status, is_due, due_date, created_at',
            )
            .eq('dayung_unit_id', widget.collector.dayungUnitId)
            .eq('type', 'deceased_payment')
            .inFilter('user_id', memberIds.toList()),
      );
      final paymentRows = paymentMonitoringRows
          .where(
            (row) => (row['status'] ?? '').toString().toLowerCase() == 'paid',
          )
          .toList();

      final unclaimedDeceasedRows = List<Map<String, dynamic>>.from(
        await Supabase.instance.client
            .from('payments')
            .select('userdeceased, is_claimed')
            .eq('dayung_unit_id', widget.collector.dayungUnitId)
            .eq('type', 'deceased_payment'),
      );
      final unclaimedDeceasedIds = unclaimedDeceasedRows
          .where(
            (row) => row['is_claimed'] == null || row['is_claimed'] == false,
          )
          .map((row) => (row['userdeceased'] ?? '').toString().trim())
          .where((id) => id.isNotEmpty)
          .toSet();
      final claimRows = unclaimedDeceasedIds.isEmpty
          ? <Map<String, dynamic>>[]
          : List<Map<String, dynamic>>.from(
              await Supabase.instance.client
                  .from('claims')
                  .select('user_id, amount')
                  .eq('dayung_unit_id', widget.collector.dayungUnitId)
                  .inFilter('user_id', unclaimedDeceasedIds.toList()),
            );
      final amountNeeded = claimRows.fold<double>(
        0,
        (total, row) => total + _toDouble(row['amount']),
      );

      List<Map<String, dynamic>> gcashRows = [];
      try {
        gcashRows = List<Map<String, dynamic>>.from(
          await Supabase.instance.client
              .from('gcash_payments')
              .select('user_id, uploaded_by, amount, status, created_at')
              .eq('dayung_unit_id', widget.collector.dayungUnitId)
              .inFilter('user_id', memberIds.toList()),
        );
      } catch (_) {
        // Older projects may not have the optional GCash table.
      }

      final advanceRows = List<Map<String, dynamic>>.from(
        await Supabase.instance.client
            .from('advance_payments')
            .select('user_id, amount')
            .inFilter('user_id', memberIds.toList()),
      );
      final cashTotals = <String, double>{};
      final gcashTotals = <String, double>{};
      final advanceTotals = <String, double>{};
      final paidDeceasedCounts = <String, int>{};
      final lateCounts = <String, int>{};
      final latePaymentsByUser = <String, List<_LatePaymentDetail>>{};
      final unpaidDeceasedCounts = <String, int>{};
      final paymentHistoryByUser = <String, List<Map<String, dynamic>>>{};
      for (final row in paymentRows) {
        final userId = (row['user_id'] ?? '').toString();
        cashTotals[userId] =
            (cashTotals[userId] ?? 0) + _toDouble(row['amount']);
      }
      for (final row in paymentMonitoringRows) {
        final userId = (row['user_id'] ?? '').toString();
        final deceasedId = (row['userdeceased'] ?? '').toString().trim();
        final status = (row['status'] ?? '').toString().toLowerCase();
        if (deceasedId.isNotEmpty && status == 'paid') {
          paidDeceasedCounts[userId] = (paidDeceasedCounts[userId] ?? 0) + 1;
        } else if (deceasedId.isNotEmpty &&
            const {'pending', 'unpaid', 'late'}.contains(status)) {
          unpaidDeceasedCounts[userId] =
              (unpaidDeceasedCounts[userId] ?? 0) + 1;
        }
        if (_isDue(row['is_due'])) {
          lateCounts[userId] = (lateCounts[userId] ?? 0) + 1;
          latePaymentsByUser
              .putIfAbsent(userId, () => [])
              .add(
                _LatePaymentDetail(
                  deceasedName: (row['deceased_name'] ?? '').toString().trim(),
                  amount: _toDouble(row['amount']),
                  status: (row['status'] ?? 'unknown').toString(),
                  dueDate: row['due_date']?.toString(),
                ),
              );
        }
        paymentHistoryByUser.putIfAbsent(userId, () => []).add(row);
      }

      final consecutiveLateCounts = <String, int>{};
      for (final entry in paymentHistoryByUser.entries) {
        entry.value.sort((a, b) {
          final aDate = DateTime.tryParse((a['created_at'] ?? '').toString());
          final bDate = DateTime.tryParse((b['created_at'] ?? '').toString());
          if (aDate == null && bDate != null) return -1;
          if (aDate != null && bDate == null) return 1;
          final dateOrder = aDate?.compareTo(bDate!) ?? 0;
          if (dateOrder != 0) return dateOrder;
          return (a['id'] ?? '').toString().compareTo(
            (b['id'] ?? '').toString(),
          );
        });
        var streak = 0;
        for (final row in entry.value.reversed) {
          if (!_isDue(row['is_due'])) break;
          streak++;
        }
        consecutiveLateCounts[entry.key] = streak;
      }

      for (final row in gcashRows) {
        final userId = (row['user_id'] ?? row['uploaded_by'] ?? '').toString();
        if ((row['status'] ?? 'paid').toString().toLowerCase() != 'paid') {
          continue;
        }
        gcashTotals[userId] =
            (gcashTotals[userId] ?? 0) + _toDouble(row['amount']);
      }
      for (final row in advanceRows) {
        final userId = (row['user_id'] ?? '').toString();
        advanceTotals[userId] =
            (advanceTotals[userId] ?? 0) + _toDouble(row['amount']);
      }

      final rows = memberIds.map((userId) {
        final cash = cashTotals[userId] ?? 0;
        final gcash = gcashTotals[userId] ?? 0;
        final method = cash > 0
            ? 'Cash'
            : gcash > 0
            ? 'GCash'
            : 'N/Y';
        return _CollectorMemberRow(
          memberName: names[userId] ?? 'Member',
          paymentMethod: method,
          amountPaid: cash + gcash,
          amountNeeded: amountNeeded,
          advanceAmount: advanceTotals[userId] ?? 0,
          paidDeceasedCount: paidDeceasedCounts[userId] ?? 0,
          lateCount: lateCounts[userId] ?? 0,
          latePayments: List.unmodifiable(latePaymentsByUser[userId] ?? []),
          unpaidDeceasedCount: unpaidDeceasedCounts[userId] ?? 0,
          consecutiveLateCount: consecutiveLateCounts[userId] ?? 0,
          dropStatus: '',
        );
      }).toList()..sort((a, b) => a.memberName.compareTo(b.memberName));

      if (mounted) {
        setState(() {
          _allRows = rows;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load assigned members: $e')),
        );
      }
    }
  }

  static double _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString()) ?? 0;
  }

  static bool _isDue(dynamic value) =>
      value == true || value.toString().toLowerCase() == 'true';

  List<_CollectorMemberRow> get _cashRows =>
      _allRows.where((r) => r.paymentMethod == 'Cash').toList();
  List<_CollectorMemberRow> get _notPaidRows =>
      _allRows.where((r) => r.paymentMethod == 'N/Y').toList();
  List<_CollectorMemberRow> get _cashlessRows =>
      _allRows.where((r) => r.paymentMethod == 'GCash').toList();

  double get _totalCash => _cashRows.fold(0, (s, r) => s + r.amountPaid);
  double get _totalCashless =>
      _cashlessRows.fold(0, (s, r) => s + r.amountPaid);
  double get _totalAdvance => _allRows.fold(0, (s, r) => s + r.advanceAmount);
  double get _totalNeeded => _allRows.fold(0, (s, r) => s + r.amountNeeded);
  double get _overallWithout => _totalCash + _totalCashless;
  double get _overallWith => _overallWithout + _totalAdvance;

  static const _tabLabels = [
    'COLLECTOR\n1 RECORD\nCASH',
    'RECORD NI\nCOLLECTOR\n1 SA WALA\nNAKA BAYAD',
    'COLLECTOR\n1 RECORD\nCASHLESS',
    'COLLECTOR\n1 TOTAL\nAMOUNTS\nCOLLECTED',
    'MEMBER\nPAYMENT\nMONITORING',
  ];

  @override
  void dispose() {
    _tableScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              decoration: const BoxDecoration(
                color: kPrimary,
                borderRadius: BorderRadius.only(
                  bottomLeft: Radius.circular(28),
                  bottomRight: Radius.circular(28),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Color(0xFF1E40AF),
                    blurRadius: 18,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(
                      Icons.arrow_back_rounded,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.collector.name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        fontFamily: 'Montserrat',
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const DayungPageSkeleton(
                      layout: DayungSkeletonLayout.detail,
                      padding: EdgeInsets.all(20),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final isMobile = constraints.maxWidth < 840;
                        return SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: _sectionLabel(widget.collector.name),
                              ),
                              if (isMobile)
                                _mobileTabsAndContent()
                              else
                                ScrollConfiguration(
                                  behavior: ScrollConfiguration.of(context)
                                      .copyWith(
                                        dragDevices: {
                                          PointerDeviceKind.touch,
                                          PointerDeviceKind.mouse,
                                          PointerDeviceKind.trackpad,
                                          PointerDeviceKind.stylus,
                                        },
                                      ),
                                  child: Scrollbar(
                                    controller: _tableScrollController,
                                    thumbVisibility: true,
                                    notificationPredicate: (notification) =>
                                        notification.metrics.axis ==
                                        Axis.horizontal,
                                    child: SingleChildScrollView(
                                      controller: _tableScrollController,
                                      scrollDirection: Axis.horizontal,
                                      child: SizedBox(
                                        width: 820,
                                        child: _tableWithTabs(),
                                      ),
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 24),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tableWithTabs() {
    return Container(
      decoration: const BoxDecoration(
        border: Border(
          top: BorderSide(color: Color(0xFF111827)),
          left: BorderSide(color: Color(0xFF111827)),
          right: BorderSide(color: Color(0xFF111827)),
          bottom: BorderSide(color: Color(0xFF111827)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [_tabHeaderRow(), _tabContent()],
      ),
    );
  }

  Widget _mobileTabsAndContent() {
    final columns = MediaQuery.sizeOf(context).width < 380 ? 1 : 2;
    const gap = 10.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final itemWidth =
                (constraints.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: List.generate(_tabLabels.length, (index) {
                final selected = _activeTab == index;
                return SizedBox(
                  width: itemWidth,
                  child: Semantics(
                    button: true,
                    selected: selected,
                    label: _tabLabels[index]
                        .replaceAll('\n', ' ')
                        .toLowerCase(),
                    child: Material(
                      color: selected ? const Color(0xFF0D47A1) : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        onTap: () => setState(() => _activeTab = index),
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 68),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: selected
                                  ? const Color(0xFF0D47A1)
                                  : const Color(0xFFD1D5DB),
                              width: selected ? 2 : 1,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            _tabLabels[index].replaceAll('\n', ' '),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: selected
                                  ? Colors.white
                                  : const Color(0xFF111827),
                              fontFamily: 'Montserrat',
                              fontSize: 14,
                              height: 1.2,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            );
          },
        ),
        const SizedBox(height: 16),
        if (_activeTab == 3)
          _mobileTotalsTab()
        else if (_activeTab == 4)
          _mobilePaymentMonitoringTab()
        else
          _mobileRecordTab(
            _activeTab == 0
                ? _cashRows
                : _activeTab == 1
                ? _notPaidRows
                : _cashlessRows,
            showProof: _activeTab == 2,
          ),
      ],
    );
  }

  Widget _mobileRecordTab(
    List<_CollectorMemberRow> rows, {
    required bool showProof,
  }) {
    if (rows.isEmpty) {
      return Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _collectorBorder),
            ),
            child: const Column(
              children: [
                Icon(Icons.inbox_outlined, size: 40, color: Color(0xFF6B7280)),
                SizedBox(height: 10),
                Text(
                  'No records',
                  style: TextStyle(
                    color: Color(0xFF111827),
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _mobileUploadButton(),
        ],
      );
    }

    return Column(
      children: [
        ...rows.map((row) => _mobileMemberCard(row, showProof: showProof)),
        _mobileUploadButton(),
      ],
    );
  }

  Widget _mobileMemberCard(_CollectorMemberRow row, {required bool showProof}) {
    final statusColor = row.suggestedDropStatus == 'NO'
        ? const Color(0xFF166534)
        : row.suggestedDropStatus == 'WARNING'
        ? const Color(0xFF92400E)
        : const Color(0xFF991B1B);
    final statusBackground = row.suggestedDropStatus == 'NO'
        ? const Color(0xFFDCFCE7)
        : row.suggestedDropStatus == 'WARNING'
        ? const Color(0xFFFEF3C7)
        : const Color(0xFFFEE2E2);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _collectorBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            row.memberName,
            style: const TextStyle(
              color: Color(0xFF111827),
              fontSize: 18,
              height: 1.25,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 12),
          _mobileDetail(
            'Payment method',
            row.paymentMethod,
            valueColor: _methodColor(row.paymentMethod),
          ),
          const SizedBox(height: 8),
          _mobileDetail(
            'Amount paid / needed',
            '₱${row.amountPaid.toStringAsFixed(0)} / ₱${row.amountNeeded.toStringAsFixed(0)}',
            emphasizeValue: true,
          ),
          const SizedBox(height: 8),
          _mobileDetail(
            'Advance payment',
            '₱${row.advanceAmount.toStringAsFixed(0)}',
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Suggested to drop',
                  style: TextStyle(
                    color: Color(0xFF4B5563),
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Container(
                constraints: const BoxConstraints(minHeight: 36),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: statusBackground,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  row.suggestedDropStatus,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          if (showProof) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: row.proofUrl == null
                  ? OutlinedButton.icon(
                      onPressed: null,
                      icon: Icon(Icons.receipt_long_rounded),
                      label: Text('No transaction proof'),
                    )
                  : OutlinedButton.icon(
                      onPressed: () => _viewTransaction(row.proofUrl!),
                      icon: const Icon(Icons.receipt_long_rounded),
                      label: const Text('View transaction proof'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF0D47A1),
                        minimumSize: const Size.fromHeight(52),
                        textStyle: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _mobileDetail(
    String label,
    String value, {
    Color? valueColor,
    bool emphasizeValue = false,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(
              color: Color(0xFF4B5563),
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              color: valueColor ?? const Color(0xFF111827),
              fontSize: emphasizeValue ? 16 : 15,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );
  }

  Widget _mobilePaymentMonitoringTab() {
    if (_allRows.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _collectorBorder),
        ),
        child: const Column(
          children: [
            Icon(Icons.inbox_outlined, size: 40, color: Color(0xFF6B7280)),
            SizedBox(height: 10),
            Text(
              'No member payment records',
              style: TextStyle(
                color: Color(0xFF111827),
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _collectorBorder),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(width: 620, child: _paymentMonitoringTable()),
          ),
        ),
        const SizedBox(height: 12),
        _mobileUploadButton(),
      ],
    );
  }

  Widget _mobileTotalsTab() {
    final totals = [
      ('Cash received', _totalCash, const Color(0xFF059669)),
      ('Cashless received', _totalCashless, const Color(0xFF2563EB)),
      ('Advance payment', _totalAdvance, const Color(0xFFB45309)),
      ('Overall without advance', _overallWithout, kPrimary),
      ('Overall with advance', _overallWith, kPrimary),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _collectorBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Collection totals',
            style: TextStyle(
              color: Color(0xFF111827),
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth < 340 ? 1 : 2;
              const gap = 10.0;
              final width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final (label, amount, color) in totals)
                    _mobileTotalMetric(
                      width: width,
                      label: label,
                      amount: amount,
                      color: color,
                      includeNeeded: label.startsWith('Overall '),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          _mobileUploadButton(),
        ],
      ),
    );
  }

  Widget _mobileTotalMetric({
    required double width,
    required String label,
    required double amount,
    required Color color,
    bool includeNeeded = false,
  }) {
    return Container(
      width: width,
      constraints: const BoxConstraints(minHeight: 92),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: Color(0xFF4B5563),
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              includeNeeded
                  ? '₱${amount.toStringAsFixed(0)} / ₱${_totalNeeded.toStringAsFixed(0)}'
                  : '₱${amount.toStringAsFixed(0)}',
              style: TextStyle(
                color: color,
                fontSize: 18,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _mobileUploadButton() {
    final recorded = _recordedTabs.contains(_activeTab);
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: () {
          setState(() => _recordedTabs.add(_activeTab));
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                recorded
                    ? 'This report is already recorded.'
                    : 'Collector report recorded in Overall Reports.',
              ),
            ),
          );
        },
        icon: Icon(
          recorded ? Icons.check_circle_rounded : Icons.upload_rounded,
        ),
        label: Text(recorded ? 'Report recorded' : 'Upload to record'),
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF15803D),
          foregroundColor: Colors.white,
          minimumSize: const Size.fromHeight(56),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
    );
  }

  Widget _tabHeaderRow() {
    return Row(
      children: List.generate(_tabLabels.length, (i) {
        final selected = _activeTab == i;
        return Expanded(
          child: GestureDetector(
            onTap: () => setState(() => _activeTab = i),
            child: Container(
              height: 123,
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              decoration: BoxDecoration(
                color: selected
                    ? const Color(0xFFD1FAE5)
                    : const Color(0xFFF9FAFB),
                border: Border(
                  left: i > 0
                      ? const BorderSide(color: Color(0xFF9CA3AF))
                      : BorderSide.none,
                  bottom: BorderSide(
                    color: selected ? kPrimary : const Color(0xFF9CA3AF),
                    width: selected ? 2 : 1,
                  ),
                ),
              ),
              child: Text(
                _tabLabels[i],
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'Montserrat',
                  fontWeight: FontWeight.w800,
                  fontSize: 10,
                  color: selected ? kPrimary : const Color(0xFF6B7280),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget _tabContent() {
    switch (_activeTab) {
      case 0:
        return _recordTab(_cashRows, showProof: false);
      case 1:
        return _recordTab(_notPaidRows, showProof: false);
      case 2:
        return _recordTab(_cashlessRows, showProof: true);
      case 4:
        return _paymentMonitoringTableWithUpload();
      default:
        return _totalsTab();
    }
  }

  Widget _paymentMonitoringTableWithUpload() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [_paymentMonitoringTable(), _uploadToRecordButton()],
    );
  }

  Widget _paymentMonitoringTable() {
    const headerBackground = Color(0xFFF3F4F6);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: headerBackground,
          child: Row(
            children: [
              Expanded(flex: 3, child: _hCell('MEMBER')),
              Expanded(flex: 2, child: _hCell('PAID')),
              Expanded(flex: 2, child: _hCell('LATE')),
              Expanded(flex: 2, child: _hCell('UNPAID')),
              Expanded(flex: 2, child: _hCell('STATUS')),
            ],
          ),
        ),
        if (_allRows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'No member payment records.',
              style: TextStyle(
                fontFamily: 'OpenSans',
                color: dayungSubtextColor(context),
              ),
            ),
          )
        else
          ..._allRows.map((row) {
            final statusColor = row.paymentStatus == 'On Time'
                ? const Color(0xFF166534)
                : row.paymentStatus == 'Occasionally Late'
                ? const Color(0xFF92400E)
                : const Color(0xFF991B1B);
            return Container(
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0xFFE5E7EB))),
              ),
              child: Row(
                children: [
                  Expanded(flex: 3, child: _dCell(row.memberName, bold: true)),
                  Expanded(flex: 2, child: _dCell('${row.paidDeceasedCount}')),
                  Expanded(
                    flex: 2,
                    child: row.lateCount > 0
                        ? InkWell(
                            onTap: () => _showLatePayments(row),
                            child: _dCell(
                              '${row.lateCount}',
                              color: const Color(0xFF92400E),
                              decoration: TextDecoration.underline,
                            ),
                          )
                        : _dCell('${row.lateCount}'),
                  ),
                  Expanded(
                    flex: 2,
                    child: _dCell(
                      '${row.unpaidDeceasedCount}',
                      color: row.unpaidDeceasedCount > 0
                          ? const Color(0xFF991B1B)
                          : null,
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 8,
                      ),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 34),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          row.paymentStatus,
                          style: TextStyle(
                            fontFamily: 'Montserrat',
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: statusColor,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  void _showLatePayments(_CollectorMemberRow row) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Late payments - ${row.memberName}'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'These contributions are marked as due in the payment records:',
                ),
                const SizedBox(height: 12),
                Table(
                  border: TableBorder.all(color: _collectorBorder),
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  columnWidths: const {
                    0: FlexColumnWidth(2),
                    1: FlexColumnWidth(1),
                    2: FlexColumnWidth(1.1),
                    3: FlexColumnWidth(1.5),
                  },
                  children: [
                    TableRow(
                      decoration: const BoxDecoration(color: Color(0xFFF3F4F6)),
                      children: [
                        _latePaymentCell('CONTRIBUTION', header: true),
                        _latePaymentCell('AMOUNT', header: true),
                        _latePaymentCell('STATUS', header: true),
                        _latePaymentCell('MARKED DUE', header: true),
                      ],
                    ),
                    ...row.latePayments.map(
                      (payment) => TableRow(
                        children: [
                          _latePaymentCell(
                            payment.deceasedName.isEmpty
                                ? 'Unnamed contribution'
                                : payment.deceasedName,
                          ),
                          _latePaymentCell(payment.amount.toStringAsFixed(2)),
                          _latePaymentCell(payment.status.toUpperCase()),
                          _latePaymentCell(_formatLateDate(payment.dueDate)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _latePaymentCell(String text, {bool header = false}) {
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: header ? 10 : 11,
          fontWeight: header ? FontWeight.w800 : FontWeight.w600,
        ),
      ),
    );
  }

  String _formatLateDate(String? value) {
    final date = DateTime.tryParse(value ?? '');
    if (date == null) return 'Date not recorded';
    final localDate = date.toLocal();
    return '${localDate.year}-${localDate.month.toString().padLeft(2, '0')}'
        '-${localDate.day.toString().padLeft(2, '0')}';
  }

  // ---------------------------------------------------------------------------
  // Record tab (Cash / Not Paid / Cashless)
  // ---------------------------------------------------------------------------

  Widget _recordTab(List<_CollectorMemberRow> rows, {required bool showProof}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Column header
        Container(
          color: const Color(0xFFF3F4F6),
          child: Row(
            children: [
              Expanded(flex: 3, child: _hCell('MEMBERS')),
              Expanded(flex: 2, child: _hCell('PAYMENT\nMETHOD')),
              if (showProof)
                Expanded(flex: 2, child: _hCell('PROOF OF\nTRANSACTION')),
              Expanded(flex: 2, child: _hCell('AMOUNT')),
              Expanded(flex: 2, child: _hCell('ADVANCE')),
              Expanded(flex: 2, child: _hCell('SUGGEST\nTO DROP')),
            ],
          ),
        ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'No records.',
              style: TextStyle(
                fontFamily: 'OpenSans',
                color: dayungSubtextColor(context),
              ),
            ),
          )
        else
          ...rows.asMap().entries.map((e) {
            final r = e.value;
            return Container(
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0xFFE5E7EB))),
              ),
              child: Row(
                children: [
                  Expanded(flex: 3, child: _dCell(r.memberName)),
                  Expanded(
                    flex: 2,
                    child: _dCell(
                      r.paymentMethod,
                      color: _methodColor(r.paymentMethod),
                    ),
                  ),
                  if (showProof)
                    Expanded(
                      flex: 2,
                      child: r.proofUrl != null
                          ? _viewTxCell(r.proofUrl!)
                          : _dCell('—'),
                    ),
                  Expanded(
                    flex: 2,
                    child: _dCell(
                      '${r.amountPaid.toStringAsFixed(0)}/${r.amountNeeded.toStringAsFixed(0)}',
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: _dCell(
                      r.advanceAmount > 0
                          ? r.advanceAmount.toStringAsFixed(0)
                          : '0',
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 8,
                      ),
                      child: _dropChip(r.suggestedDropStatus),
                    ),
                  ),
                ],
              ),
            );
          }),
        _uploadToRecordButton(),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Totals tab
  // ---------------------------------------------------------------------------

  Widget _totalsTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: const Color(0xFFF3F4F6),
          child: Row(
            children: [
              Expanded(flex: 2, child: _hCell('TOTAL SA\nCASH\nRECEIVED')),
              Expanded(flex: 2, child: _hCell('TOTAL SA\nCASHLESS\nRECEIVED')),
              Expanded(flex: 2, child: _hCell('TOTAL SA\nADVANCE\nPAYMENT')),
              Expanded(
                flex: 3,
                child: _hCell('OVERALL\nTOTAL\nWITHOUT\nADVANCE\nRECEIVED'),
              ),
              Expanded(
                flex: 3,
                child: _hCell('OVERALL\nTOTAL\nWITH\nADVANCE\nRECEIVED'),
              ),
            ],
          ),
        ),
        Container(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: Color(0xFFE5E7EB))),
          ),
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: _dCell(
                  _totalCash.toStringAsFixed(0),
                  bold: true,
                  color: kPrimary,
                ),
              ),
              Expanded(
                flex: 2,
                child: _dCell(
                  _totalCashless.toStringAsFixed(0),
                  bold: true,
                  color: kPrimary,
                ),
              ),
              Expanded(
                flex: 2,
                child: _dCell(
                  _totalAdvance.toStringAsFixed(0),
                  bold: true,
                  color: const Color(0xFFF59E0B),
                ),
              ),
              Expanded(
                flex: 3,
                child: _dCell(
                  '${_overallWithout.toStringAsFixed(0)}/${_totalNeeded.toStringAsFixed(0)}',
                  bold: true,
                  color: kPrimary,
                ),
              ),
              Expanded(
                flex: 3,
                child: _dCell(
                  '${_overallWith.toStringAsFixed(0)}/${_totalNeeded.toStringAsFixed(0)}',
                  bold: true,
                  color: kPrimary,
                ),
              ),
            ],
          ),
        ),
        _uploadToRecordButton(),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Shared helpers
  // ---------------------------------------------------------------------------

  Widget _hCell(String text) {
    return Container(
      constraints: const BoxConstraints(minHeight: 100),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        border: Border(right: BorderSide(color: Color(0xFF111827))),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontFamily: 'Montserrat',
          fontWeight: FontWeight.w800,
          fontSize: 10,
          color: Color(0xFF111827),
          height: 1.15,
        ),
      ),
    );
  }

  Widget _dCell(
    String text, {
    bool bold = false,
    Color? color,
    TextDecoration? decoration,
  }) {
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        border: Border(right: BorderSide(color: Color(0xFF111827))),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontFamily: 'OpenSans',
          fontSize: 11,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
          color: color ?? dayungTextColor(context),
          decoration: decoration,
        ),
      ),
    );
  }

  Widget _viewTxCell(String url) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      child: GestureDetector(
        onTap: () => _viewTransaction(url),
        child: const Text(
          '(View Transaction)',
          style: TextStyle(
            fontFamily: 'Montserrat',
            fontWeight: FontWeight.w700,
            fontSize: 10,
            color: Color(0xFF2563EB),
            decoration: TextDecoration.underline,
          ),
        ),
      ),
    );
  }

  Widget _dropChip(String status) {
    Color bg;
    Color fg;
    switch (status) {
      case 'NO':
        bg = const Color(0xFFD1FAE5);
        fg = const Color(0xFF065F46);
        break;
      case 'WARNING':
        bg = const Color(0xFFFEF3C7);
        fg = const Color(0xFF92400E);
        break;
      default:
        bg = const Color(0xFFFEE2E2);
        fg = const Color(0xFF991B1B);
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        status,
        style: TextStyle(
          fontFamily: 'Montserrat',
          fontSize: 9,
          fontWeight: FontWeight.w800,
          color: fg,
        ),
      ),
    );
  }

  Color _methodColor(String method) {
    switch (method) {
      case 'Cash':
        return const Color(0xFF059669);
      case 'GCash':
        return const Color(0xFF2563EB);
      default:
        return const Color(0xFF9CA3AF);
    }
  }

  Widget _uploadToRecordButton() {
    final recorded = _recordedTabs.contains(_activeTab);
    return GestureDetector(
      onTap: () {
        setState(() => _recordedTabs.add(_activeTab));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              recorded
                  ? 'This report is already recorded.'
                  : 'Collector report recorded in Overall Reports.',
            ),
          ),
        );
      },
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xFFD1FAE5),
          border: Border(top: BorderSide(color: Color(0xFF9CA3AF))),
        ),
        width: 128,
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Center(
          child: Text(
            recorded ? 'RECORDED' : 'UPLOAD TO RECORD',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: 'Montserrat',
              fontWeight: FontWeight.w800,
              fontSize: 13,
              color: kPrimary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionLabel(String text) {
    return Text(
      text,
      style: const TextStyle(
        fontFamily: 'Montserrat',
        fontWeight: FontWeight.w700,
        fontSize: 11,
        fontStyle: FontStyle.italic,
        color: Color(0xFF374151),
      ),
    );
  }

  void _viewTransaction(String url) {
    showDialog(
      context: context,
      builder: (_) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(20),
              ),
              child: Image.network(
                url,
                errorBuilder: (_, __, ___) => Container(
                  height: 200,
                  color: const Color(0xFFF3F4F6),
                  child: const Center(
                    child: Icon(
                      Icons.broken_image_rounded,
                      size: 48,
                      color: Color(0xFF9CA3AF),
                    ),
                  ),
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }
}
