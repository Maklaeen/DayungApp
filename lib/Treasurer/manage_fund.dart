import 'dart:math';
import 'package:capstone_app/Treasurer/membership_page.dart';
import 'package:capstone_app/ui/loading/page_skeleton.dart';
import 'package:flutter/material.dart';
import 'package:capstone_app/widgets/record_data_table.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const Color kBg = Color(0xFFFAFAF7);
const Color kPrimary = Color(0xFF0D47A1);
const Color kPrimaryDark = Color(0xFF083366);
const Color kNeutralText = Color(0xFF111827);
const Color kSubtleText = Color(0xFF6B7280);
const Color kCard = Colors.white;
const Color kBorder = Color(0xFFE5E7EB);
const Color kSurface = Color(0xFFF8FAFC);

bool shouldCountDeceasedCollectionPayment(Map<String, dynamic> payment) {
  final status = (payment['status'] ?? '').toString().toLowerCase();
  final rawFlag = payment['iscollectedbytreasurer'];
  bool isTreasurerCollected;

  if (rawFlag is bool) {
    isTreasurerCollected = rawFlag;
  } else if (rawFlag is num) {
    isTreasurerCollected = rawFlag != 0;
  } else {
    final value = (rawFlag ?? '').toString().trim().toLowerCase();
    isTreasurerCollected = value == 'true' || value == '1' || value == 'yes';
  }

  return status == 'paid' && isTreasurerCollected;
}

List<String> deceasedUsersFromClaims(List<Map<String, dynamic>> claims) {
  final userIds = <String>{};
  for (final claim in claims) {
    final userId = (claim['user_id'] ?? '').toString().trim();
    if (userId.isNotEmpty && userId != 'null') {
      userIds.add(userId);
    }
  }
  return userIds.toList();
}

class ManageFundPage extends StatefulWidget {
  final int dayungUnitId;
  final bool hideTreasurerMetrics;

  const ManageFundPage({
    super.key,
    required this.dayungUnitId,
    this.hideTreasurerMetrics = false,
  });

  @override
  State<ManageFundPage> createState() => _ManageFundPageState();
}

class _ManageFundPageState extends State<ManageFundPage> {
  static const Duration _queryTimeout = Duration(seconds: 10);

  final sb = Supabase.instance.client;

  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _funds = [];

  String _search = '';
  String _statusFilter = 'all';
  final String _sort = 'date_desc';
  String _typeFilter = 'members';

  String _deceasedSearch = '';
  String _advanceSearch = '';
  String _membershipSearch = '';
  int _membershipPage = 0;
  List<Map<String, dynamic>> _membershipPayments = [];
  List<Map<String, dynamic>> _advancePayments = [];

  double _totalPaid = 0.0;
  double _totalGoal = 0.0;
  int _approvedMemberCount = 0;

  int _membershipPaidMembers = 0;
  int _membershipPendingMembers = 0;
  double _membershipPaidAmount = 0.0;
  double _membershipPendingAmount = 0.0;

  // Deceased Payment Tracking - Per Deceased Person
  double _deceasedPaymentPaid = 0.0;
  double _deceasedPaymentTotal = 0.0;
  List<Map<String, dynamic>> _deceasedPayments = [];

  bool get _hasActiveFilters {
    return _search.isNotEmpty ||
        _statusFilter != 'all' ||
        _typeFilter != 'members';
  }

  double _asDouble(dynamic value, {double fallback = 0.0}) {
    if (value is num) return value.toDouble();
    return double.tryParse('${value ?? ''}') ?? fallback;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final approvedResFuture = sb
          .from('applications')
          .select('user_id')
          .eq('dayung_unit_id', widget.dayungUnitId)
          .eq('status', 'approved')
          .timeout(_queryTimeout);
      final paymentResFuture = sb
          .from('payments')
          .select(
            'amount, status, paid_at, created_at, user_id, collected_by, is_claimed, type, users!payments_user_id_fkey(full_name)',
          )
          .eq('dayung_unit_id', widget.dayungUnitId)
          .order('created_at', ascending: false)
          .timeout(_queryTimeout);
      final advancePaymentsFuture = sb
          .from('advance_payments')
          .select(
            'id, user_id, amount, deducted_amount, has_remaining, type, created_at, users!advance_payments_user_id_fkey(full_name)',
          )
          .eq('dayung_unit_id', widget.dayungUnitId)
          .order('created_at', ascending: false)
          .timeout(_queryTimeout);

      final results = await Future.wait([
        approvedResFuture,
        paymentResFuture,
        advancePaymentsFuture,
      ]);

      final approvedRes = results[0];
      final approvedUserIds = {
        for (final row in List<Map<String, dynamic>>.from(approvedRes))
          (row['user_id'] ?? '').toString(),
      }..remove('');

      final paymentRes = results[1];

      final rows = List<Map<String, dynamic>>.from(paymentRes);
      final membershipPayments = rows
          .where((row) => row['type'] == 'membership_payment')
          .toList();
      final advancePayments = List<Map<String, dynamic>>.from(results[2]);
      final currentUserId = sb.auth.currentUser?.id;
      double treasurerCollected = 0.0;
      for (final row in rows) {
        final collectedBy = (row['collected_by'] ?? '').toString();
        final status = (row['status'] ?? '').toString().toLowerCase();
        if (currentUserId != null &&
            collectedBy == currentUserId &&
            status == 'paid' &&
            row['is_claimed'] != true) {
          treasurerCollected += _asDouble(row['amount']);
        }
      }

      final list = <Map<String, dynamic>>[];

      final paidMembershipUserIds = <String>{};
      final unpaidMembershipUserIds = <String>{};
      _membershipPaidAmount = 0.0;
      _membershipPendingAmount = 0.0;
      for (final payment in membershipPayments) {
        final status = (payment['status'] ?? '').toString().toLowerCase();
        final amount = _asDouble(payment['amount']);
        final userId = (payment['user_id'] ?? '').toString().trim();

        if (status == 'paid') {
          _membershipPaidAmount += amount;
          if (userId.isNotEmpty && userId != 'null') {
            paidMembershipUserIds.add(userId);
          }
        } else if (status == 'unpaid') {
          _membershipPendingAmount += amount;
          if (userId.isNotEmpty && userId != 'null') {
            unpaidMembershipUserIds.add(userId);
          }
        }
      }
      unpaidMembershipUserIds.removeAll(paidMembershipUserIds);
      _membershipPaidMembers = paidMembershipUserIds.length;
      _membershipPendingMembers = unpaidMembershipUserIds.length;

      if (membershipPayments.isNotEmpty) {
        var membershipGoal = 0.0;
        var membershipPaid = 0.0;
        var paidPaymentCount = 0;
        for (final payment in membershipPayments) {
          final amount = _asDouble(payment['amount']);
          membershipGoal += amount;
          if ((payment['status'] ?? '').toString().toLowerCase() == 'paid') {
            membershipPaid += amount;
            paidPaymentCount++;
          }
        }
        list.add({
          'id': 0,
          'name': 'Membership Payment',
          'paid': membershipPaid,
          'goal': membershipGoal,
          'deadline': '',
          'status': membershipGoal > 0 && membershipPaid >= membershipGoal
              ? 'Completed'
              : 'Still Collecting...',
          'progress': membershipGoal <= 0
              ? 0.0
              : (membershipPaid / membershipGoal).clamp(0.0, 1.0),
          'type': 'membership',
          'expectedMembers': membershipPayments.length,
          'recordedMembers': paidPaymentCount,
          'missingMembers': membershipPayments.length - paidPaymentCount,
        });
      }

      // --- DECEASED PAYMENT TRACKING (Per Deceased Person) ---
      final claimsRes = await sb
          .from('claims')
          .select('user_id')
          .eq('dayung_unit_id', widget.dayungUnitId)
          .timeout(_queryTimeout);
      final claimedDeceasedUserIds = deceasedUsersFromClaims(
        List<Map<String, dynamic>>.from(claimsRes),
      ).toSet();

      final deceasedRes = await sb
          .from('payments')
          .select(
            'id, amount, status, userdeceased, deceased_name, iscollectedbytreasurer, created_at',
          )
          .eq('dayung_unit_id', widget.dayungUnitId)
          .eq('type', 'deceased_payment')
          .timeout(_queryTimeout);

      // Group payments by deceased user snapshot
      final paymentsByNotice = <String, List<Map<String, dynamic>>>{};
      final deceasedNameLookup = <String, String>{};
      for (final r in List<Map<String, dynamic>>.from(deceasedRes)) {
        final dnId = (r['userdeceased'] ?? '').toString();
        if (!claimedDeceasedUserIds.contains(dnId)) continue;
        final deceasedName = (r['deceased_name'] ?? '').toString();
        if (deceasedName.isNotEmpty) {
          deceasedNameLookup[dnId] = deceasedName;
        }
        paymentsByNotice.putIfAbsent(dnId, () => []).add(r);
      }

      final deceasedPaymentsList = <Map<String, dynamic>>[];
      double deceasedPaid = 0.0;
      double deceasedTotal = 0.0;

      for (final entry in paymentsByNotice.entries) {
        final dnId = entry.key;
        final payments = entry.value;

        final noticeName = deceasedNameLookup[dnId] ?? 'Death Notice';

        double paidAmount = 0.0;
        double totalAmount = 0.0;

        for (final p in payments) {
          final amt = (p['amount'] is num)
              ? (p['amount'] as num).toDouble()
              : double.tryParse('${p['amount']}') ?? 0.0;
          totalAmount += amt;
          if (shouldCountDeceasedCollectionPayment(
            Map<String, dynamic>.from(p),
          )) {
            paidAmount += amt;
          }
        }

        deceasedPaid += paidAmount;
        deceasedTotal += totalAmount;

        final latestPaymentDate = payments.fold<DateTime?>(null, (
          latest,
          payment,
        ) {
          final current = DateTime.tryParse(
            payment['created_at']?.toString() ?? '',
          );
          if (current == null || (latest != null && !current.isAfter(latest))) {
            return latest;
          }
          return current;
        });

        deceasedPaymentsList.add({
          'id': dnId,
          'name': noticeName.isNotEmpty ? noticeName : 'Death Notice',
          'date': latestPaymentDate?.toIso8601String() ?? '',
          'paid': paidAmount,
          'total': totalAmount,
          'progress': totalAmount > 0
              ? (paidAmount / totalAmount).clamp(0.0, 1.0)
              : 0.0,
        });
      }

      // Sort by date (newest first)
      deceasedPaymentsList.sort((a, b) {
        final ad = DateTime.tryParse((a['date'] ?? '').toString());
        final bd = DateTime.tryParse((b['date'] ?? '').toString());
        if (ad == null && bd == null) return 0;
        if (ad == null) return 1;
        if (bd == null) return -1;
        return bd.compareTo(ad);
      });

      // --- ADVANCE FUND LOGIC ---
      final advanceRes = await sb
          .from('payments')
          .select('amount, status')
          .eq('dayung_unit_id', widget.dayungUnitId)
          .eq('type', 'deceased_payment')
          .neq('is_claimed', true)
          .timeout(_queryTimeout);

      double advancePaid = 0.0;
      double advanceGoal = 0.0;
      for (final r in List<Map<String, dynamic>>.from(advanceRes)) {
        final amt = (r['amount'] is num)
            ? (r['amount'] as num).toDouble()
            : double.tryParse('${r['amount']}') ?? 0.0;
        final status = (r['status'] ?? '').toString().toLowerCase();
        advanceGoal += amt;
        if (status == 'paid') advancePaid += amt;
      }

      if (advanceGoal > 0 || advancePaid > 0) {
        list.add({
          'id': 0,
          'name': 'Advance Fund',
          'paid': advancePaid,
          'goal': advanceGoal,
          'deadline': '',
          'status': (advancePaid >= advanceGoal && advanceGoal > 0)
              ? 'Completed'
              : 'Still Collecting...',
          'progress': advanceGoal <= 0
              ? 0.0
              : (advancePaid / advanceGoal).clamp(0.0, 1.0),
          'type': 'member', // default bucket
          'expectedMembers': approvedUserIds.length,
          'recordedMembers': 0,
          'missingMembers': 0,
        });
      }
      // --- END ADVANCE FUND LOGIC ---

      double totalGoal = 0.0;
      for (final fund in list) {
        totalGoal += _asDouble(fund['goal']);
      }

      if (!mounted) return;
      setState(() {
        _funds = list;
        _totalPaid = treasurerCollected;
        _totalGoal = totalGoal;
        _approvedMemberCount = approvedUserIds.length;
        _deceasedPaymentPaid = deceasedPaid;
        _deceasedPaymentTotal = deceasedTotal;
        _deceasedPayments = deceasedPaymentsList;
        _membershipPayments = membershipPayments;
        _advancePayments = advancePayments;
        _loading = false;
      });
    } on PostgrestException catch (e) {
      if (!mounted) return;
      setState(() {
        _funds = [];
        _totalPaid = 0.0;
        _totalGoal = 0.0;
        _approvedMemberCount = 0;
        _deceasedPaymentPaid = 0.0;
        _deceasedPaymentTotal = 0.0;
        _deceasedPayments = [];
        _membershipPayments = [];
        _advancePayments = [];
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _funds = [];
        _totalPaid = 0.0;
        _totalGoal = 0.0;
        _approvedMemberCount = 0;
        _deceasedPaymentPaid = 0.0;
        _deceasedPaymentTotal = 0.0;
        _deceasedPayments = [];
        _membershipPayments = [];
        _advancePayments = [];
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _onRefresh() => _load();

  Future<void> _openMembershipPayments() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MembershipPage(dayungUnitId: widget.dayungUnitId),
      ),
    );
    if (mounted) await _load();
  }

  void _resetFilters() {
    setState(() {
      _search = '';
      _statusFilter = 'all';
      _typeFilter = 'members';
    });
  }

  List<Map<String, dynamic>> get _visibleFunds {
    List<Map<String, dynamic>> list = _funds;

    // Filter by status
    if (_statusFilter == 'collecting') {
      list = list
          .where((f) => (f['status'] ?? '').toString() != 'Completed')
          .toList();
    } else if (_statusFilter == 'completed') {
      list = list
          .where((f) => (f['status'] ?? '').toString() == 'Completed')
          .toList();
    }

    // Search by name
    if (_search.isNotEmpty) {
      final q = _search.toLowerCase();
      list = list
          .where((f) => (f['name'] ?? '').toString().toLowerCase().contains(q))
          .toList();
    }

    // Type filter: Members | Beneficiaries
    bool isMember(Map f) =>
        (f['type'] ?? 'member').toString().toLowerCase().contains('member');
    bool isBeneficiary(Map f) =>
        (f['type'] ?? '').toString().toLowerCase().contains('benefic');
    bool isMembership(Map f) =>
        (f['type'] ?? '').toString().toLowerCase() == 'membership';

    if (_typeFilter == 'members') {
      list = list.where(isMember).toList();
    } else if (_typeFilter == 'beneficiaries') {
      list = list.where(isBeneficiary).toList();
    } else if (_typeFilter == 'membership') {
      list = list.where(isMembership).toList();
    }

    // Sort
    int cmpDate(a, b, {bool desc = true}) {
      final ad = DateTime.tryParse((a['deadline'] ?? '').toString());
      final bd = DateTime.tryParse((b['deadline'] ?? '').toString());
      if (ad == null && bd == null) return 0;
      if (ad == null) return 1;
      if (bd == null) return -1;
      return desc ? bd.compareTo(ad) : ad.compareTo(bd);
    }

    switch (_sort) {
      case 'date_asc':
        list.sort((a, b) => cmpDate(a, b, desc: false));
        break;
      case 'progress_desc':
        list.sort((a, b) {
          final pa = ((a['progress'] ?? 0.0) as double);
          final pb = ((b['progress'] ?? 0.0) as double);
          return pb.compareTo(pa);
        });
        break;
      case 'date_desc':
      default:
        list.sort((a, b) => cmpDate(a, b, desc: true));
    }

    return list;
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isWide = width > 700;
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            _buildPageHeader(isWide),
            Expanded(
              child: _loading
                  ? const DayungPageSkeleton(
                      layout: DayungSkeletonLayout.dashboard,
                      itemCount: 4,
                    )
                  : _error != null
                  ? _buildErrorState()
                  : RefreshIndicator(
                      onRefresh: _onRefresh,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
                        children: [
                          _summaryHeader(),
                          const SizedBox(height: 12),
                          _paymentSections(),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  List<Map<String, dynamic>> get _visibleDeceasedPayments {
    final query = _deceasedSearch.trim().toLowerCase();
    return _deceasedPayments
        .where(
          (payment) =>
              query.isEmpty ||
              (payment['name'] ?? '').toString().toLowerCase().contains(query),
        )
        .take(10)
        .toList();
  }

  List<Map<String, dynamic>> get _filteredMembershipPayments {
    final query = _membershipSearch.trim().toLowerCase();
    return _membershipPayments.where((payment) {
      if (query.isEmpty) return true;
      final userData = payment['users'];
      final memberName = userData is Map
          ? (userData['full_name'] ?? '').toString()
          : '';
      final status = (payment['status'] ?? '').toString();
      return memberName.toLowerCase().contains(query) ||
          status.toLowerCase().contains(query);
    }).toList();
  }

  List<Map<String, dynamic>> get _visibleMembershipPayments {
    final start = _membershipPage * 10;
    final payments = _filteredMembershipPayments;
    if (start >= payments.length) return [];
    return payments.skip(start).take(10).toList();
  }

  int get _membershipPageCount =>
      (_filteredMembershipPayments.length + 9) ~/ 10;

  List<Map<String, dynamic>> get _visibleAdvancePayments {
    final query = _advanceSearch.trim().toLowerCase();
    return _advancePayments.where((payment) {
      if (query.isEmpty) return true;
      final userData = payment['users'];
      final memberName = userData is Map
          ? (userData['full_name'] ?? '').toString()
          : '';
      return memberName.toLowerCase().contains(query);
    }).toList();
  }

  Widget _paymentSections() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeading('Membership Payment'),
        _membershipPaymentProgress(),
        const SizedBox(height: 10),
        _paymentSearchField(
          hint: 'Search member or status',
          onChanged: (value) => setState(() {
            _membershipSearch = value;
            _membershipPage = 0;
          }),
        ),
        const SizedBox(height: 10),
        if (_filteredMembershipPayments.isEmpty)
          _emptyPaymentTable(
            _membershipSearch.trim().isEmpty
                ? 'No membership payments yet.'
                : 'No membership payments match your search.',
          )
        else
          RecordDataTable(
            minWidth: 700,
            showCheckboxColumn: false,
            dataRowMinHeight: 56,
            dataRowMaxHeight: 72,
            columns: const [
              DataColumn(label: Text('Member')),
              DataColumn(label: Text('Amount')),
              DataColumn(label: Text('Status')),
              DataColumn(label: Text('Date')),
            ],
            rows: _visibleMembershipPayments.map((payment) {
              final userData = payment['users'];
              final memberName = userData is Map
                  ? (userData['full_name'] ?? 'Unknown user').toString()
                  : 'Unknown user';
              final status = (payment['status'] ?? 'unknown').toString();
              return DataRow(
                cells: [
                  DataCell(Text(memberName)),
                  DataCell(Text(_currency(_asDouble(payment['amount'])))),
                  DataCell(Text(status.toUpperCase())),
                  DataCell(
                    Text(
                      _formatPaymentDate(
                        payment['paid_at'] ?? payment['created_at'],
                      ),
                    ),
                  ),
                ],
              );
            }).toList(),
          ),
        if (_filteredMembershipPayments.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Showing ${_membershipPage * 10 + 1}-'
                  '${_membershipPage * 10 + _visibleMembershipPayments.length} '
                  'of ${_filteredMembershipPayments.length}',
                  style: const TextStyle(color: kSubtleText, fontSize: 12),
                ),
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Previous page',
                      onPressed: _membershipPage == 0
                          ? null
                          : () => setState(() => _membershipPage--),
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    Text(
                      '${_membershipPage + 1} / $_membershipPageCount',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    IconButton(
                      tooltip: 'Next page',
                      onPressed: _membershipPage >= _membershipPageCount - 1
                          ? null
                          : () => setState(() => _membershipPage++),
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                  ],
                ),
              ],
            ),
          ),
        const SizedBox(height: 24),
        _sectionHeading('Deceased Member'),
        const SizedBox(height: 10),
        _paymentSearchField(
          hint: 'Search deceased name',
          onChanged: (value) => setState(() => _deceasedSearch = value),
        ),
        const SizedBox(height: 10),
        if (_visibleDeceasedPayments.isEmpty)
          _emptyPaymentTable(
            _deceasedSearch.isEmpty
                ? 'No deceased member payments yet.'
                : 'No deceased members match your search.',
          )
        else
          RecordDataTable(
            minWidth: 850,
            showCheckboxColumn: false,
            dataRowMinHeight: 56,
            dataRowMaxHeight: 72,
            columns: const [
              DataColumn(label: Text('Deceased member')),
              DataColumn(label: Text('Collected')),
              DataColumn(label: Text('Goal')),
              DataColumn(label: Text('Remaining')),
              DataColumn(label: Text('Latest payment')),
              DataColumn(label: Text('Progress')),
            ],
            rows: _visibleDeceasedPayments.map(_paymentStatusDataRow).toList(),
          ),
        const SizedBox(height: 24),
        _sectionHeading('Advance Payment'),
        const SizedBox(height: 10),
        _paymentSearchField(
          hint: 'Search member name',
          onChanged: (value) => setState(() => _advanceSearch = value),
        ),
        const SizedBox(height: 10),
        if (_visibleAdvancePayments.isEmpty)
          _emptyPaymentTable(
            _advanceSearch.isEmpty
                ? 'No advance payment records yet.'
                : 'No advance payments match your search.',
          )
        else
          RecordDataTable(
            minWidth: 900,
            showCheckboxColumn: false,
            dataRowMinHeight: 56,
            dataRowMaxHeight: 72,
            columns: const [
              DataColumn(label: Text('Member')),
              DataColumn(label: Text('Amount')),
              DataColumn(label: Text('Amount deducted')),
              DataColumn(label: Text('Payment method')),
              DataColumn(label: Text('Date recorded')),
              DataColumn(label: Text('Has remaining')),
            ],
            rows: _visibleAdvancePayments.map((payment) {
              final userData = payment['users'];
              final memberName = userData is Map
                  ? (userData['full_name'] ?? 'Unknown user').toString()
                  : 'Unknown user';
              final type = (payment['type'] ?? 'cash').toString().toLowerCase();
              final hasRemaining =
                  (payment['has_remaining'] ?? false)
                      .toString()
                      .toLowerCase() ==
                  'true';
              return DataRow(
                cells: [
                  DataCell(Text(memberName)),
                  DataCell(Text(_currency(_asDouble(payment['amount'])))),
                  DataCell(
                    Text(_currency(_asDouble(payment['deducted_amount']))),
                  ),
                  DataCell(Text(type == 'gcash' ? 'GCash' : 'Cash')),
                  DataCell(Text(_formatPaymentDate(payment['created_at']))),
                  DataCell(
                    Text(
                      hasRemaining ? 'YES' : 'NO',
                      style: TextStyle(color: hasRemaining ? null : Colors.red),
                    ),
                  ),
                ],
              );
            }).toList(),
          ),
      ],
    );
  }

  Widget _sectionHeading(String title, {Widget? action}) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: kNeutralText,
            ),
          ),
        ),
        if (action != null) action,
      ],
    );
  }

  Widget _membershipPaymentProgress() {
    final totalAmount = _membershipPayments.fold<double>(
      0,
      (total, payment) => total + _asDouble(payment['amount']),
    );
    final progress = totalAmount <= 0
        ? 0.0
        : (_membershipPaidAmount / totalAmount).clamp(0.0, 1.0).toDouble();

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${_currency(_membershipPaidAmount)} / ${_currency(totalAmount)} paid',
                style: const TextStyle(
                  color: kSubtleText,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '${(progress * 100).round()}%',
                style: const TextStyle(
                  color: kNeutralText,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 8,
              backgroundColor: kBorder,
              valueColor: const AlwaysStoppedAnimation(Color(0xFF10B981)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _paymentSearchField({
    required String hint,
    required ValueChanged<String> onChanged,
  }) {
    return TextField(
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: const Icon(Icons.search),
        filled: true,
        fillColor: kSurface,
        contentPadding: const EdgeInsets.symmetric(
          vertical: 12,
          horizontal: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: kBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: kBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: Color(0xFF1E40AF)),
        ),
      ),
      onChanged: onChanged,
    );
  }

  Widget _emptyPaymentTable(String message) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: kBorder),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        message,
        style: const TextStyle(color: kSubtleText, fontWeight: FontWeight.w600),
      ),
    );
  }

  String _formatPaymentDate(dynamic value) {
    final raw = (value ?? '').toString();
    final date = DateTime.tryParse(raw);
    if (date == null) return raw.isEmpty ? '—' : raw;
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }

  Widget _fundMobileRows(List<Map<String, dynamic>> funds) {
    return Column(
      children: [
        for (var index = 0; index < funds.length; index++) ...[
          _fundMobileRow(funds[index]),
          if (index < funds.length - 1)
            const Divider(height: 1, indent: 12, endIndent: 12),
        ],
      ],
    );
  }

  Widget _fundMobileRow(Map<String, dynamic> fund) {
    final isMembership = fund['type'] == 'membership';
    final paid = (fund['paid'] as double?) ?? 0.0;
    final goal = (fund['goal'] as double?) ?? 0.0;
    final progress = ((fund['progress'] as double?) ?? 0.0).clamp(0.0, 1.0);
    final completed = (fund['status'] ?? '').toString() == 'Completed';
    final recordedMembers = (fund['recordedMembers'] as int?) ?? 0;
    final expectedMembers = (fund['expectedMembers'] as int?) ?? 0;
    final missingMembers = (fund['missingMembers'] as int?) ?? 0;
    final noticeId = fund['id'] is int
        ? fund['id'] as int
        : int.tryParse('${fund['id']}') ?? 0;
    final deadline = (fund['deadline'] ?? '').toString();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  (fund['name'] ?? 'Death Notice').toString(),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: kNeutralText,
                  ),
                ),
              ),
              _fundStatusBadge(completed),
            ],
          ),
          const SizedBox(height: 10),
          _fundMobileDetail(
            'Collected / goal',
            '₱${paid.toStringAsFixed(2)} / ₱${goal.toStringAsFixed(2)}',
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 9,
                    valueColor: AlwaysStoppedAnimation(
                      completed
                          ? const Color(0xFF10B981)
                          : const Color(0xFF3B82F6),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '${(progress * 100).round()}%',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _fundMobileDetail(
            isMembership ? 'Payments' : 'Members',
            '$recordedMembers / $expectedMembers'
            '${missingMembers > 0
                ? isMembership
                      ? ' ($missingMembers pending)'
                      : ' ($missingMembers missing)'
                : ''}',
          ),
          if (!isMembership) ...[
            const SizedBox(height: 6),
            _fundMobileDetail('Deadline', deadline.isEmpty ? '—' : deadline),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (isMembership)
                OutlinedButton.icon(
                  onPressed: _openMembershipPayments,
                  icon: const Icon(Icons.card_membership_rounded),
                  label: const Text('View Payments'),
                )
              else ...[
                OutlinedButton.icon(
                  onPressed: noticeId <= 0
                      ? null
                      : () => _showPaymentStatusSheet(
                          noticeId,
                          widget.dayungUnitId,
                        ),
                  icon: const Icon(Icons.people_alt_rounded),
                  label: const Text('Members'),
                ),
                ElevatedButton.icon(
                  onPressed: noticeId <= 0 || completed
                      ? null
                      : () => _triggerPaymentCollection(
                          noticeId,
                          widget.dayungUnitId,
                        ),
                  icon: const Icon(Icons.campaign_rounded),
                  label: Text(
                    missingMembers > 0 ? 'Create Missing' : 'Collect',
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _fundMobileDetail(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$label: ',
          style: TextStyle(
            color: Colors.grey[700],
            fontWeight: FontWeight.w600,
          ),
        ),
        Expanded(
          child: Text(value, style: const TextStyle(color: kNeutralText)),
        ),
      ],
    );
  }

  Widget _fundStatusBadge(bool completed) {
    final color = completed ? Colors.teal : Colors.orange;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        completed ? 'Completed' : 'Collecting',
        style: TextStyle(color: color, fontWeight: FontWeight.w800),
      ),
    );
  }

  DataRow _fundDataRow(Map<String, dynamic> fund) {
    final isMembership = fund['type'] == 'membership';
    final paid = (fund['paid'] as double?) ?? 0.0;
    final goal = (fund['goal'] as double?) ?? 0.0;
    final progress = ((fund['progress'] as double?) ?? 0.0).clamp(0.0, 1.0);
    final completed = (fund['status'] ?? '').toString() == 'Completed';
    final recordedMembers = (fund['recordedMembers'] as int?) ?? 0;
    final expectedMembers = (fund['expectedMembers'] as int?) ?? 0;
    final missingMembers = (fund['missingMembers'] as int?) ?? 0;
    final noticeId = fund['id'] is int
        ? fund['id'] as int
        : int.tryParse('${fund['id']}') ?? 0;
    final deadline = (fund['deadline'] ?? '').toString();

    return DataRow(
      cells: [
        DataCell(Text((fund['name'] ?? 'Death Notice').toString())),
        DataCell(
          Text('₱${paid.toStringAsFixed(2)} / ₱${goal.toStringAsFixed(2)}'),
        ),
        DataCell(
          SizedBox(
            width: 110,
            child: LinearProgressIndicator(
              value: progress,
              valueColor: AlwaysStoppedAnimation(
                completed ? const Color(0xFF10B981) : const Color(0xFF3B82F6),
              ),
            ),
          ),
        ),
        DataCell(
          Text(
            '$recordedMembers / $expectedMembers'
            '${missingMembers > 0
                ? isMembership
                      ? ' ($missingMembers pending)'
                      : ' ($missingMembers missing)'
                : ''}',
          ),
        ),
        DataCell(Text(deadline.isEmpty ? '—' : deadline)),
        DataCell(
          isMembership
              ? OutlinedButton.icon(
                  onPressed: _openMembershipPayments,
                  icon: const Icon(Icons.card_membership_rounded),
                  label: const Text('View Payments'),
                )
              : Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: noticeId <= 0
                          ? null
                          : () => _showPaymentStatusSheet(
                              noticeId,
                              widget.dayungUnitId,
                            ),
                      icon: const Icon(Icons.people_alt_rounded),
                      label: const Text('Members'),
                    ),
                    ElevatedButton.icon(
                      onPressed: noticeId <= 0 || completed
                          ? null
                          : () => _triggerPaymentCollection(
                              noticeId,
                              widget.dayungUnitId,
                            ),
                      icon: const Icon(Icons.campaign_rounded),
                      label: Text(
                        missingMembers > 0 ? 'Create Missing' : 'Collect',
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildPageHeader(bool isWide) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
      decoration: const BoxDecoration(
        color: Color(0xFF0D47A1),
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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Manage Funds',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF7ED),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFFED7AA)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.error_outline_rounded, color: Color(0xFFB45309)),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Could not load fund records',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: kNeutralText,
                        fontFamily: 'Montserrat',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                _error ?? 'Unknown error',
                style: const TextStyle(
                  color: kSubtleText,
                  fontWeight: FontWeight.w600,
                  fontFamily: 'OpenSans',
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _onRefresh,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Retry fetch'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    final hasDeceasedPayments =
        _deceasedPayments.isNotEmpty && _typeFilter != 'membership';

    return Column(
      children: [
        if (_hasActiveFilters)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: OutlinedButton.icon(
              onPressed: _resetFilters,
              icon: const Icon(Icons.filter_alt_off_rounded),
              label: const Text('Reset filters'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        // Deceased Payment Progress - Per Person
        if (hasDeceasedPayments) ...[
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Payment Status',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: kNeutralText,
                  ),
                ),
                const SizedBox(height: 14),
                LayoutBuilder(
                  builder: (context, constraints) {
                    if (constraints.maxWidth < 720) {
                      return _paymentStatusMobileRows(_deceasedPayments);
                    }
                    return RecordDataTable(
                      modernStyle: true,
                      minWidth: constraints.maxWidth > 850
                          ? constraints.maxWidth
                          : 850,
                      dataRowMinHeight: 64,
                      columns: const [
                        DataColumn(label: Text('Death notice')),
                        DataColumn(label: Text('Collected')),
                        DataColumn(label: Text('Goal')),
                        DataColumn(label: Text('Remaining')),
                        DataColumn(label: Text('Progress')),
                      ],
                      rows: _deceasedPayments
                          .map(_paymentStatusDataRow)
                          .toList(),
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _paymentStatusMobileRows(List<Map<String, dynamic>> payments) {
    return Column(
      children: [
        for (var index = 0; index < payments.length; index++) ...[
          _paymentStatusMobileRow(payments[index]),
          if (index < payments.length - 1)
            const Divider(height: 1, indent: 12, endIndent: 12),
        ],
      ],
    );
  }

  Widget _paymentStatusMobileRow(Map<String, dynamic> deceased) {
    final paid = (deceased['paid'] as double?) ?? 0.0;
    final total = (deceased['total'] as double?) ?? 0.0;
    final progress = ((deceased['progress'] as double?) ?? 0.0).clamp(0.0, 1.0);
    final remaining = (total - paid).clamp(0.0, double.infinity);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            (deceased['name'] ?? 'Death Notice').toString(),
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              color: kNeutralText,
            ),
          ),
          const SizedBox(height: 8),
          _fundMobileDetail('Collected', _currency(paid)),
          const SizedBox(height: 4),
          _fundMobileDetail('Goal', _currency(total)),
          const SizedBox(height: 4),
          _fundMobileDetail('Remaining', _currency(remaining)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 9,
                  valueColor: const AlwaysStoppedAnimation(Color(0xFFF59E0B)),
                ),
              ),
              const SizedBox(width: 10),
              Text('${(progress * 100).round()}%'),
            ],
          ),
        ],
      ),
    );
  }

  DataRow _paymentStatusDataRow(Map<String, dynamic> deceased) {
    final paid = (deceased['paid'] as double?) ?? 0.0;
    final total = (deceased['total'] as double?) ?? 0.0;
    final progress = (deceased['progress'] as double?) ?? 0.0;
    final remaining = (total - paid).clamp(0.0, double.infinity);
    return DataRow(
      cells: [
        DataCell(Text((deceased['name'] ?? 'Death Notice').toString())),
        DataCell(Text(_currency(paid))),
        DataCell(Text(_currency(total))),
        DataCell(Text(_currency(remaining))),
        DataCell(Text(_formatPaymentDate(deceased['date']))),
        DataCell(
          SizedBox(
            width: 130,
            child: LinearProgressIndicator(
              value: progress.clamp(0.0, 1.0),
              minHeight: 10,
              valueColor: const AlwaysStoppedAnimation(Color(0xFFF59E0B)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDeceasedPaymentCard(Map<String, dynamic> deceased) {
    final paid = (deceased['paid'] as double?) ?? 0.0;
    final total = (deceased['total'] as double?) ?? 0.0;
    final progress = (deceased['progress'] as double?) ?? 0.0;
    final name = (deceased['name'] ?? 'Death Notice').toString();
    final percentage = (progress * 100).round();
    final remaining = (total - paid).clamp(0.0, double.infinity);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFFF59E0B).withValues(alpha: 0.3),
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.person_rounded,
                  color: Color(0xFFF59E0B),
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: kNeutralText,
                        fontFamily: 'Montserrat',
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Death Fund Collection',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: kSubtleText,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$percentage%',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFFA16207),
                    fontFamily: 'Montserrat',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Collected',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: kSubtleText,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _currency(paid),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        color: kNeutralText,
                        fontFamily: 'Montserrat',
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Total Goal',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: kSubtleText,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _currency(total),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        color: kNeutralText,
                        fontFamily: 'Montserrat',
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Remaining',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: kSubtleText,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _currency(remaining),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFFF59E0B),
                        fontFamily: 'Montserrat',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: progress.clamp(0.0, 1.0),
              minHeight: 10,
              backgroundColor: const Color(0xFFF59E0B).withValues(alpha: 0.15),
              valueColor: const AlwaysStoppedAnimation(Color(0xFFF59E0B)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _summaryHeader() {
    final remaining = (_totalGoal - _totalPaid).clamp(0.0, double.infinity);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.grey.shade200),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1A000000),
            blurRadius: 20,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Fund Overview',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: kNeutralText,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _infoBadge(
                icon: Icons.groups_rounded,
                label: '$_approvedMemberCount members',
                color: const Color(0xFF1E40AF),
              ),
              _infoBadge(
                icon: Icons.rule_folder_rounded,
                label: '${_funds.length} funds',
                color: const Color(0xFF0F766E),
              ),
            ],
          ),
          if (_typeFilter == 'membership') ...[
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 520;
                final cards = [
                  _kpi(
                    'Total Members',
                    '$_membershipPaidMembers',
                    color: Colors.teal,
                  ),
                  _kpi(
                    'Total Paid',
                    _currency(_membershipPaidAmount),
                    color: const Color(0xFF10B981),
                  ),
                  _kpi(
                    'Pending Memberships',
                    '$_membershipPendingMembers',
                    color: Colors.orange,
                  ),
                  _kpi(
                    'Pending Amount',
                    _currency(_membershipPendingAmount),
                    color: const Color(0xFFDC2626),
                  ),
                ];

                if (compact) {
                  return Column(
                    children: [
                      Row(
                        children: [
                          cards[0],
                          const SizedBox(width: 12),
                          cards[1],
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          cards[2],
                          const SizedBox(width: 12),
                          cards[3],
                        ],
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    cards[0],
                    const SizedBox(width: 12),
                    cards[1],
                    const SizedBox(width: 12),
                    cards[2],
                    const SizedBox(width: 12),
                    cards[3],
                  ],
                );
              },
            ),
          ],
          if (!widget.hideTreasurerMetrics) ...[
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 520;
                if (compact) {
                  return Column(
                    children: [
                      Row(
                        children: [
                          _kpi(
                            'Collected',
                            _currency(_totalPaid),
                            color: Colors.teal,
                          ),
                          const SizedBox(width: 12),
                          _kpi(
                            'Goal',
                            _currency(_totalGoal),
                            color: Colors.indigo,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          _kpi(
                            'Remaining',
                            _currency(remaining),
                            color: Colors.orange,
                          ),
                          const Spacer(),
                        ],
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    _kpi(
                      'Own Collected',
                      _currency(_totalPaid),
                      color: Colors.teal,
                    ),
                    const SizedBox(width: 12),
                    _kpi('Goal', _currency(_totalGoal), color: Colors.indigo),
                    const SizedBox(width: 12),
                    _kpi(
                      'Remaining',
                      _currency(remaining),
                      color: Colors.orange,
                    ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _filtersBar() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: kBorder),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0F000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Filters',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: kNeutralText,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            decoration: InputDecoration(
              hintText: 'Search deceased name',
              hintStyle: const TextStyle(fontWeight: FontWeight.w500),
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: kSurface,
              contentPadding: const EdgeInsets.symmetric(
                vertical: 12,
                horizontal: 14,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: kBorder),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: kBorder),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: Color(0xFF1E40AF)),
              ),
            ),
            onChanged: (v) => setState(() => _search = v.trim()),
          ),
          const SizedBox(height: 10),
          _segmentedGroup(
            children: [
              _segChip('All', 'all'),
              _segChip('Collecting', 'collecting'),
              _segChip('Completed', 'completed'),
            ],
          ),
          const SizedBox(height: 10),
          _segmentedGroup(
            children: [
              _segChipType('Members', 'members'),
              _segChipType('Beneficiaries', 'beneficiaries'),
              _segChipType('Membership Payment', 'membership'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _segmentedGroup({required List<Widget> children}) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Wrap(spacing: 2, runSpacing: 2, children: children),
    );
  }

  Widget _infoBadge({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w700,
              fontFamily: 'Montserrat',
            ),
          ),
        ],
      ),
    );
  }

  Widget _segChip(String label, String key) {
    final selected = _statusFilter == key;
    return GestureDetector(
      onTap: selected ? null : () => setState(() => _statusFilter = key),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF1E40AF) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: selected ? Colors.white : const Color(0xFF1E40AF),
          ),
        ),
      ),
    );
  }

  Widget _segChipType(String label, String key) {
    final selected = _typeFilter == key;
    return GestureDetector(
      onTap: selected ? null : () => setState(() => _typeFilter = key),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF1E40AF) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: selected ? Colors.white : const Color(0xFF1E40AF),
          ),
        ),
      ),
    );
  }

  Widget _fundCard(Map<String, dynamic> fund) {
    final paid = (fund['paid'] as double?) ?? 0.0;
    final goal = (fund['goal'] as double?) ?? 0.0;
    final progress = (fund['progress'] as double?)?.clamp(0.0, 1.0) ?? 0.0;
    final deadline = (fund['deadline'] ?? '').toString();
    final completed = (fund['status'] ?? '').toString() == 'Completed';
    final recordedMembers = (fund['recordedMembers'] as int?) ?? 0;
    final missingMembers = (fund['missingMembers'] as int?) ?? 0;
    final expectedMembers = (fund['expectedMembers'] as int?) ?? 0;
    final noticeId = fund['id'] is int
        ? fund['id'] as int
        : int.tryParse('${fund['id']}') ?? 0;

    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: () {},
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: kCard,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.grey.shade200),
          boxShadow: const [
            BoxShadow(
              color: Color(0x14000000),
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _jarIcon(progress: progress),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _metricPill(
                        icon: Icons.groups_rounded,
                        label: '$expectedMembers members',
                        color: const Color(0xFF1E40AF),
                      ),
                      _metricPill(
                        icon: Icons.receipt_long_rounded,
                        label: '$recordedMembers with fund',
                        color: const Color(0xFF10B981),
                      ),
                      if (missingMembers > 0)
                        _metricPill(
                          icon: Icons.warning_amber_rounded,
                          label: '$missingMembers missing',
                          color: const Color(0xFFF59E0B),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          (fund['name'] ?? 'Death Notice').toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 18,
                            color: kNeutralText,
                            fontFamily: 'Montserrat',
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: completed
                              ? Colors.teal.withValues(alpha: .12)
                              : Colors.orange.withValues(alpha: .12),
                          border: Border.all(
                            color: completed ? Colors.teal : Colors.orange,
                          ),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          completed ? 'Completed' : 'Collecting',
                          style: TextStyle(
                            color: completed
                                ? Colors.teal[800]
                                : Colors.orange[800],
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // Amounts
                  Text(
                    '₱${paid.toStringAsFixed(2)} / ₱${goal.toStringAsFixed(2)}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                      color: kNeutralText,
                    ),
                  ),
                  const SizedBox(height: 8),
                  // Progress
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 10,
                            backgroundColor: const Color(0xFFE5E7EB),
                            valueColor: AlwaysStoppedAnimation(
                              completed
                                  ? const Color(0xFF10B981)
                                  : const Color(0xFF3B82F6),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '${(progress * 100).round()}%',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  // Date of death
                  Row(
                    children: [
                      const Icon(
                        Icons.event_rounded,
                        size: 16,
                        color: kSubtleText,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Date of Death: ${deadline.isEmpty ? '"'
                                  "'—'"
                                  '"' : deadline}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          color: kSubtleText,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final compact = constraints.maxWidth < 430;
                      final buttons = [
                        SizedBox(
                          width: compact ? double.infinity : null,
                          child: OutlinedButton.icon(
                            onPressed: noticeId <= 0
                                ? null
                                : () => _showPaymentStatusSheet(
                                    noticeId,
                                    widget.dayungUnitId,
                                  ),
                            icon: const Icon(
                              Icons.people_alt_rounded,
                              size: 20,
                            ),
                            label: const Text('View Members'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(52),
                              textStyle: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: compact ? double.infinity : null,
                          child: ElevatedButton.icon(
                            onPressed: noticeId <= 0 || completed
                                ? null
                                : () => _triggerPaymentCollection(
                                    noticeId,
                                    widget.dayungUnitId,
                                  ),
                            icon: const Icon(Icons.campaign_rounded, size: 20),
                            label: Text(
                              missingMembers > 0
                                  ? 'Create Missing Funds'
                                  : 'Collect',
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF1E40AF),
                              foregroundColor: Colors.white,
                              minimumSize: const Size.fromHeight(52),
                              textStyle: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              elevation: 0,
                            ),
                          ),
                        ),
                      ];

                      if (compact) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            buttons[0],
                            const SizedBox(height: 10),
                            buttons[1],
                          ],
                        );
                      }

                      return Row(
                        children: [
                          Expanded(child: buttons[0]),
                          const SizedBox(width: 10),
                          Expanded(child: buttons[1]),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _kpi(String label, String value, {required Color color}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: .25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (label == 'Goal')
              Text(
                '$_approvedMemberCount active members',
                style: TextStyle(
                  color: color.withValues(alpha: .7),
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              )
            else
              const SizedBox(height: 0),
            Text(
              label,
              style: TextStyle(
                color: color.withValues(alpha: .9),
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              value,
              style: TextStyle(
                color: color.darken(),
                fontWeight: FontWeight.w900,
                fontSize: 18,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _triggerPaymentCollection(
    int deathNoticeId,
    int dayungUnitId,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final createdAt = DateTime.now().toUtc().toIso8601String();
    final String? excludedUserId = null;

    // Cleanup: remove any existing payment row for the excluded user (if any)
    if (excludedUserId != null && excludedUserId.isNotEmpty) {
      try {
        await sb
            .from('payments')
            .delete()
            .eq('dayung_unit_id', dayungUnitId)
            .eq('user_id', excludedUserId);
      } catch (_) {}
    }

    // Get active members for the dayung
    final appsRes = await sb
        .from('applications')
        .select('user_id')
        .eq('dayung_unit_id', dayungUnitId)
        .eq('status', 'approved')
        .timeout(_queryTimeout);
    final members = List<Map<String, dynamic>>.from(appsRes);

    // Already generated payments for this notice/dayung
    final existingRes = await sb
        .from('payments')
        .select('user_id')
        .eq('dayung_unit_id', dayungUnitId)
        .timeout(_queryTimeout);
    final existingIds = {
      for (final r in List<Map<String, dynamic>>.from(existingRes))
        (r['user_id'] ?? '').toString(),
    };

    // Prepare new rows
    final rows = <Map<String, dynamic>>[];
    for (final u in members) {
      final uid = (u['user_id'] ?? '').toString(); // CHANGED from u['id']
      if (uid.isEmpty) continue;
      if (excludedUserId != null && uid == excludedUserId) continue;
      if (existingIds.contains(uid)) continue;
      rows.add({
        'user_id': uid,
        'amount': '1',
        'status': 'pending',

        'dayung_unit_id': dayungUnitId,
        'created_at': createdAt,
      });
    }

    if (rows.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('No new payments to create.')),
      );
      await _fetchAll();
      return;
    }

    try {
      await sb.from('payments').insert(rows);
      messenger.showSnackBar(
        SnackBar(content: Text('Created ${rows.length} payment(s).')),
      );
    } on PostgrestException catch (e) {
      if (e.code == '23505') {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Some payments already existed. New ones added.'),
          ),
        );
      } else {
        messenger.showSnackBar(
          SnackBar(content: Text('Failed to create payments: ${e.message}')),
        );
      }
    }

    await _fetchAll();
  }

  Future<void> _fetchAll() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    await _load();
  }

  Future<void> _showPaymentStatusSheet(
    int deathNoticeId,
    int dayungUnitId,
  ) async {
    try {
      final excludedUserId = '';

      final approvedRes = await sb
          .from('applications')
          .select('user_id, user:users!applications_user_id_fkey(full_name)')
          .eq('dayung_unit_id', dayungUnitId)
          .eq('status', 'approved')
          .timeout(_queryTimeout);

      final rows = await sb
          .from('payments')
          .select(
            'id, user_id, amount, status, paid_at, collected_by, '
            'user:users!payments_user_id_fkey(full_name), '
            'collector:users!payments_collected_by_fkey(full_name)',
          )
          .eq('dayung_unit_id', dayungUnitId)
          .timeout(_queryTimeout);

      final items = List<Map<String, dynamic>>.from(rows);
      final existingUserIds = {
        for (final row in items) (row['user_id'] ?? '').toString(),
      };

      for (final row in List<Map<String, dynamic>>.from(approvedRes)) {
        final userId = (row['user_id'] ?? '').toString();
        if (userId.isEmpty || userId == excludedUserId) continue;
        if (existingUserIds.contains(userId)) continue;

        items.add({
          'id': 'virtual_$userId',
          'user_id': userId,
          'amount': '1',
          'status': 'pending',
          'paid_at': null,
          'collected_by': null,
          'user': row['user'],
          'collector': null,
          'is_virtual_pending': true,
        });
      }

      // Fallback fetch for missing collector names
      final missingCollectorIds = <String>{
        for (final r in items)
          if ((r['collected_by'] ?? '').toString().isNotEmpty &&
              ((((r['collector'] as Map?)?['full_name']) ?? '')
                  .toString()
                  .isEmpty))
            (r['collected_by']).toString(),
      }.toList();

      final collectorLookup = <String, String>{};
      if (missingCollectorIds.isNotEmpty) {
        try {
          final u = await sb
              .from('users')
              .select('id, full_name')
              .inFilter('id', missingCollectorIds)
              .timeout(_queryTimeout);
          for (final m in List<Map<String, dynamic>>.from(u)) {
            collectorLookup[(m['id'] ?? '').toString()] =
                (m['full_name'] ?? 'Collector').toString();
          }
        } catch (_) {}
      }

      // Sort by payer name
      items.sort((a, b) {
        final an = (((a['user'] as Map?)?['full_name']) ?? '')
            .toString()
            .toLowerCase();
        final bn = (((b['user'] as Map?)?['full_name']) ?? '')
            .toString()
            .toLowerCase();
        if (an.isEmpty && bn.isEmpty) return 0;
        if (an.isEmpty) return 1;
        if (bn.isEmpty) return -1;
        return an.compareTo(bn);
      });

      if (!mounted) return;
      final paidItems = items
          .where((r) => (r['status'] ?? '').toString().toLowerCase() == 'paid')
          .toList();
      final pendingItems = items
          .where((r) => (r['status'] ?? '').toString().toLowerCase() != 'paid')
          .toList();
      final virtualPendingCount = pendingItems
          .where((r) => r['is_virtual_pending'] == true)
          .length;

      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        builder: (context) {
          const noticeName = 'Fund members';
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 56,
                      height: 6,
                      decoration: BoxDecoration(
                        color: const Color(0xFFCBD5E1),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    noticeName,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w900,
                      color: kPrimaryDark,
                      fontFamily: 'Montserrat',
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: _sheetStatCard(
                          label: 'May Pondo',
                          value: '${items.length - virtualPendingCount}',
                          icon: Icons.receipt_long_rounded,
                          color: const Color(0xFF10B981),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _sheetStatCard(
                          label: 'Missing Fund',
                          value: '$virtualPendingCount',
                          icon: Icons.warning_amber_rounded,
                          color: const Color(0xFFF59E0B),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 460),
                      child: ListView(
                        children: [
                          if (paidItems.isNotEmpty) ...[
                            _sectionLabel('Paid Members'),
                            ...paidItems.map(
                              (row) => _buildPaymentTile(
                                row,
                                collectorLookup: collectorLookup,
                              ),
                            ),
                          ],
                          if (pendingItems.isNotEmpty) ...[
                            if (paidItems.isNotEmpty)
                              const SizedBox(height: 12),
                            _sectionLabel('Pending Members'),
                            ...pendingItems.map(
                              (row) => _buildPaymentTile(
                                row,
                                collectorLookup: collectorLookup,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to load payments: $e')));
    }
  }

  String _fmtDateTime(dynamic v) {
    if (v == null) return '';
    final s = v.toString();
    DateTime? dt = DateTime.tryParse(s);
    if (dt == null) return '';
    dt = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  Widget _metricPill({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: .25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: color.withValues(alpha: .95),
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sheetStatCard({
    required String label,
    required String value,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 24),
          const SizedBox(height: 10),
          Text(
            value,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w900,
              color: kNeutralText,
              fontFamily: 'Montserrat',
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: kSubtleText,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: kPrimaryDark,
          fontFamily: 'Montserrat',
        ),
      ),
    );
  }

  Widget _buildPaymentTile(
    Map<String, dynamic> row, {
    required Map<String, String> collectorLookup,
  }) {
    final status = (row['status'] ?? '').toString().toLowerCase();
    final isPaid = status == 'paid';
    final isVirtualPending = row['is_virtual_pending'] == true;
    final payerName = (((row['user'] as Map?)?['full_name']) ?? '').toString();
    final title = payerName.isNotEmpty ? payerName : 'Payment #${row['id']}';
    final amt = _asDouble(row['amount'], fallback: 1.0);
    final paidAtStr = _fmtDateTime(row['paid_at']);
    final directCollectorName =
        (((row['collector'] as Map?)?['full_name']) ?? '').toString();
    final collectorName = directCollectorName.isNotEmpty
        ? directCollectorName
        : (collectorLookup[(row['collected_by'] ?? '').toString()] ?? '');

    final subtitle = isPaid
        ? 'Collected${paidAtStr.isNotEmpty ? ' on: $paidAtStr' : ''}${collectorName.isNotEmpty ? '\nCollected by: $collectorName' : ''}'
        : isVirtualPending
        ? 'No fund created yet for this member.'
        : 'Fund created, waiting for payment.';

    final accent = isPaid
        ? const Color(0xFF10B981)
        : isVirtualPending
        ? const Color(0xFFF59E0B)
        : const Color(0xFF3B82F6);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withValues(alpha: 0.18)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 24,
            backgroundColor: accent.withValues(alpha: 0.12),
            child: Icon(
              isPaid
                  ? Icons.check_circle_rounded
                  : isVirtualPending
                  ? Icons.warning_amber_rounded
                  : Icons.receipt_long_rounded,
              color: accent,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: kNeutralText,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: kSubtleText,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '₱${amt.toStringAsFixed(0)}',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: kNeutralText,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  isPaid
                      ? 'Paid'
                      : isVirtualPending
                      ? 'No Fund Yet'
                      : 'Pending',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // Animated, asset-free “jar” indicator
  Widget _jarIcon({double progress = 0.0}) {
    final clamped = progress.clamp(0.0, 1.0);

    return SizedBox(
      width: 56,
      height: 86,
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          // Jar neck
          Positioned(
            top: 0,
            child: Container(
              width: 20,
              height: 12,
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: Colors.black12),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          // Jar body outline
          Positioned(
            top: 10,
            left: 6,
            right: 6,
            bottom: 6,
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: Colors.black26),
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          // Liquid fill with animation
          Positioned(
            left: 10,
            right: 10,
            bottom: 10,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: clamped),
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeOutCubic,
              builder: (context, value, child) {
                final height = 60 * value;
                return Container(
                  height: height,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [Colors.teal.shade400, Colors.teal.shade200],
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: CustomPaint(
                    painter: _WavePainter(amplitude: 3, phase: 0.0),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  String _currency(double n) {
    return '₱${n.toStringAsFixed(2)}';
  }
}

// Subtle wave overlay inside the liquid
class _WavePainter extends CustomPainter {
  final double amplitude;
  final double phase;
  _WavePainter({this.amplitude = 3, this.phase = 0});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.14)
      ..style = PaintingStyle.fill;

    final path = Path();
    final midY = size.height * 0.25;

    path.moveTo(0, midY);
    for (double x = 0; x <= size.width; x++) {
      final y = midY + amplitude * sin(0.5 * (x / size.width * 6.283 + phase));
      path.lineTo(x, y);
    }
    path.lineTo(size.width, size.height);
    path.lineTo(0, size.height);
    path.close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _WavePainter oldDelegate) {
    return oldDelegate.phase != phase || oldDelegate.amplitude != amplitude;
  }
}

extension _ColorX on Color {
  Color darken([double amount = .2]) {
    assert(amount >= 0 && amount <= 1);
    final hsl = HSLColor.fromColor(this);
    final h = hsl.hue,
        s = hsl.saturation,
        l = (hsl.lightness - amount).clamp(0.0, 1.0);
    return HSLColor.fromAHSL(hsl.alpha, h, s, l).toColor();
  }
}
