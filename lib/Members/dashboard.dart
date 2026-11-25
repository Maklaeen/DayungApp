import 'dart:async';
import 'dart:convert';
import 'package:capstone_app/Members/gcash_payment_page.dart';
import 'package:capstone_app/Members/memclaims.dart';
import 'package:capstone_app/Members/memcontributions.dart';
import 'package:capstone_app/Members/receipts.dart';
import 'package:capstone_app/Providers/dayung_provider.dart';
import 'package:capstone_app/Secretary/service_tracker.dart';
import 'package:capstone_app/pages/notification.dart';
import 'package:capstone_app/pages/recentdeathnotices.dart';
import 'package:capstone_app/ui/loading/page_skeleton.dart';
import 'package:capstone_app/Auth/login.dart';
import 'package:capstone_app/profile/dayung_profile.dart';
import 'package:capstone_app/screens/selectdayung.dart';
import 'package:capstone_app/shared/dayung_role_navigation_bar.dart';
import 'package:capstone_app/utils/theme_surface.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MemberDashboardPage extends StatefulWidget {
  const MemberDashboardPage({super.key});
  @override
  State<MemberDashboardPage> createState() => _MemberDashboardPageState();
}

class _MemberDashboardPageState extends State<MemberDashboardPage>
    with SingleTickerProviderStateMixin {
  final supabase = Supabase.instance.client;
  final List<RealtimeChannel> _announcementChannels = [];
  int? _dayungUnitId;
  final ScrollController _scrollController = ScrollController();
  RealtimeChannel? _notifChannel;
  Timer? _serviceReminderExpiryTimer;

  void _afterFrame(VoidCallback fn) {
    WidgetsBinding.instance.addPostFrameCallback((_) => fn());
  }

  Map<String, dynamic>? _selectedDayungUnitObj;

  String _fullName = 'Member';
  String _selectedDayungUnit = 'Dayung Unit';
  String? birthCertificateUrl;
  String? marriageCertificateUrl;

  bool _loadingActiveMembers = true;
  bool _handlingOverlay = false;
  bool _loadingPending = true;
  bool _loadingServiceReminders = true;
  bool _loadingAdvancePayment = true;
  bool _loadingRecentDeaths = true;
  bool _isBootstrapping = true;
  bool _loadingApplicationStatus = true;
  bool _hasAppliedBefore = false;

  int _recentDeathsCount = 0;
  final List<Map<String, dynamic>> _pendingPaymentsByDeathNotice = [];

  List<String> _pendingPaymentMessages = [];
  List<Map<String, dynamic>> _upcomingServiceReminders = [];
  String? _serviceRemindersError;

  double _pendingPaymentsAmount = 0;
  double _advancePaymentAmount = 0;

  int _unreadNotifCount = 0;
  int _activeMembersCount = 0;
  bool _hasPendingApplication = false;
  bool _hasApprovedApplication = false;
  String? _pendingApplicationDayungName;
  int? _pendingApplicationDayungUnitId;
  int? _asInt(dynamic v) => v == null ? null : int.tryParse(v.toString());
  int? _lastRoleUnitId;
  int _currentIndex = 0;

  void _logLoadFailure(String operation, Object error, StackTrace stackTrace) {
    debugPrint('[MEMBER_DASHBOARD] $operation failed: $error\n$stackTrace');
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final provUnit = context.read<DayungUnitProvider>().currentUnitId;
      _maybeOnProviderUnitChanged(provUnit);
      _fetchUnreadNotifCount();
      _subscribeNotificationsRealtime();
      _subscribeAnnouncementsRealtime();
    });
    _bootstrapDashboard();
  }

  Future<void> _bootstrapDashboard() async {
    debugPrint('[MEMBER_DASHBOARD] Dashboard bootstrap started.');
    try {
      await _reloadDayungFromPrefs();
    } catch (error, stackTrace) {
      _logLoadFailure('Dashboard bootstrap', error, stackTrace);
    } finally {
      if (mounted) {
        setState(() => _isBootstrapping = false);
        debugPrint('[MEMBER_DASHBOARD] Dashboard bootstrap completed.');
      }
    }

    if (!mounted) return;
    unawaited(_loadUserData());
    unawaited(
      Future.wait<void>([
        _fetchActiveMembers(),
        _fetchRecentDeaths(),
        _fetchPendingPayments(),
        _fetchUpcomingServiceReminders(),
        _fetchAdvancePayment(),
        _fetchPendingApplication(),
      ]).then<void>((_) {}),
    );
  }

  void _maybeOnProviderUnitChanged(int? newUnitId) async {
    if (newUnitId == null || newUnitId == _lastRoleUnitId) return;
    _lastRoleUnitId = newUnitId;
    setState(() => _dayungUnitId = newUnitId);
    await _refreshAll();
    await _fetchUnreadNotifCount();
    _subscribeNotificationsRealtime();
    await _subscribeAnnouncementsRealtime();
    await _load();
  }

  Future<List<int>> _managedDayungIds() async {
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return <int>[];

    final rows = await supabase
        .from('dayung_units')
        .select('id')
        .eq('president_id', uid)
        .order('id');

    return List<Map<String, dynamic>>.from(
      rows,
    ).map((e) => e['id'] as int).toList();
  }

  Future<void> _load() async {
    try {
      final ids = await _managedDayungIds();
      if (ids.isEmpty) {
        await _fetchPendingApplication();
        return;
      }
      await Future.wait([
        _fetchActiveMembers(),
        _fetchRecentDeaths(),
        _fetchPendingPayments(),
        _fetchUpcomingServiceReminders(),
        _fetchAdvancePayment(),
        _fetchPendingApplication(),
      ]);
    } catch (e) {
      debugPrint('Failed to load member dashboard data: $e');
    }
  }

  Future<void> _fetchPendingApplication() async {
    if (mounted) {
      setState(() => _loadingApplicationStatus = true);
    }
    try {
      final userId = supabase.auth.currentUser?.id;
      if (userId == null) {
        if (!mounted) return;
        setState(() {
          _hasPendingApplication = false;
          _pendingApplicationDayungName = null;
          _pendingApplicationDayungUnitId = null;
        });
        return;
      }

      final applicationRows = await supabase
          .from('applications')
          .select('status, dayung_unit_id')
          .eq('user_id', userId)
          .order('id', ascending: false);

      final hasApplications = (applicationRows as List).isNotEmpty;
      final hasApprovedApplication = applicationRows.any(
        (application) =>
            (application['status'] ?? '').toString().toLowerCase().trim() ==
            'approved',
      );
      if (!mounted) return;
      setState(() {
        _hasAppliedBefore = hasApplications;
        _hasApprovedApplication = hasApprovedApplication;
      });

      final row = hasApplications ? applicationRows.first : null;
      final status = row == null
          ? ''
          : (row['status'] ?? '').toString().toLowerCase().trim();
      if (status == 'pending') {
        final unitId = _asInt(row!['dayung_unit_id']);
        String? unitName;
        if (unitId != null) {
          final unitRow = await supabase
              .from('dayung_units')
              .select('name')
              .eq('id', unitId)
              .maybeSingle();
          if (unitRow is Map<String, dynamic>) {
            unitName = (unitRow['name'] ?? '').toString().trim();
          }
        }

        if (!mounted) return;
        setState(() {
          _hasPendingApplication = true;
          _pendingApplicationDayungName = unitName;
          _pendingApplicationDayungUnitId = unitId;
        });
        return;
      }

      if (!mounted) return;
      setState(() {
        _hasPendingApplication = false;
        _pendingApplicationDayungName = null;
        _pendingApplicationDayungUnitId = null;
      });
    } catch (error, stackTrace) {
      _logLoadFailure('Pending application lookup', error, stackTrace);
      if (!mounted) return;
      setState(() {
        _hasPendingApplication = false;
        _hasApprovedApplication = false;
        _hasAppliedBefore = false;
        _pendingApplicationDayungName = null;
        _pendingApplicationDayungUnitId = null;
      });
    } finally {
      if (mounted) {
        setState(() => _loadingApplicationStatus = false);
      }
    }
  }

  Future<void> _fetchUnreadNotifCount() async {
    final sb = Supabase.instance.client;
    final uid = sb.auth.currentUser?.id;
    final unitId = _dayungUnitId;
    if (uid == null) {
      if (!mounted) return;
      setState(() => _unreadNotifCount = 0);
      return;
    }

    try {
      final notifRows = await sb
          .from('notifications')
          .select('id')
          .eq('recipient_id', uid)
          .isFilter('read_at', null);
      final notifCount = (notifRows as List).length;

      int annCount = 0;
      if (unitId != null) {
        final annRows = await sb
            .from('announcements')
            .select('id')
            .eq('dayung_unit_id', unitId);
        final annIds = (annRows as List).map((r) => (r as Map)['id']).toList();

        if (annIds.isNotEmpty) {
          final reads = await sb
              .from('announcement_reads')
              .select('announcement_id')
              .eq('user_id', uid)
              .inFilter('announcement_id', annIds);

          final readIds = Set.from(
            (reads as List).map((r) => (r as Map)['announcement_id']),
          );
          annCount = annIds.where((id) => !readIds.contains(id)).length;
        }
      }

      if (!mounted) return;
      setState(() => _unreadNotifCount = notifCount + annCount);
    } catch (error, stackTrace) {
      _logLoadFailure('Unread notification lookup', error, stackTrace);
      if (!mounted) return;
      setState(() => _unreadNotifCount = 0);
    }
  }

  Future<void> _openNotifications() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const NotificationPage()),
    );
    await _fetchUnreadNotifCount();
  }

  void _showAnnouncementDialog(Map<String, dynamic> notif) {
    if (!mounted || _handlingOverlay) return;
    _handlingOverlay = true;
    _afterFrame(() {
      if (!mounted) return;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) {
          return Dialog(
            backgroundColor: Theme.of(context).colorScheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Announcement',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Icon(
                    Icons.notifications_active_rounded,
                    color: Theme.of(context).colorScheme.primary,
                    size: 48,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    notif['body']?.toString() ?? '',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () async {
                        final sb = Supabase.instance.client;
                        try {
                          await sb
                              .from('notifications')
                              .update({
                                'read_at': DateTime.now().toIso8601String(),
                              })
                              .eq('id', notif['id']);
                        } catch (_) {}
                        if (!mounted) return;
                        Navigator.of(context).pop();
                        _handlingOverlay = false;
                        await _fetchUnreadNotifCount();
                      },
                      child: const Text('Continue'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    });
  }

  Future<void> _refreshAll() async {
    await _loadUserData();
    await _reloadDayungFromPrefs();
    await _fetchAllStats();
    await _fetchPendingApplication();
    await _fetchUnreadNotifCount();
  }

  Future<void> _reloadDayungFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final unitJson = prefs.getString('selectedDayungUnit');
      if (unitJson == null) {
        debugPrint('No selectedDayungUnit in prefs.');
        return;
      }
      final map = Map<String, dynamic>.from(jsonDecode(unitJson));
      final rawId = map['id'];
      final id = rawId is int ? rawId : int.tryParse('$rawId');
      if (id != null) {
        debugPrint('Loaded Dayung unit from prefs: id=$id');
        setState(() {
          _selectedDayungUnitObj = map;
          _selectedDayungUnit = (map['name'] ?? 'Dayung Unit').toString();
          _dayungUnitId = id;
        });
      }
    } catch (e) {
      debugPrint('Failed to reload Dayung from prefs: $e');
    }
  }

  Future<void> _fetchAllStats() async {
    await Future.wait([
      _fetchActiveMembers(),
      _fetchRecentDeaths(),
      _fetchPendingPayments(),
      _fetchUpcomingServiceReminders(),
      _fetchAdvancePayment(),
    ]);
  }

  void _subscribeNotificationsRealtime() {
    final sb = Supabase.instance.client;
    final uid = sb.auth.currentUser?.id;
    if (uid == null) return;

    _notifChannel?.unsubscribe();
    _notifChannel = sb.channel('member_dashboard_notifications_$uid');

    _notifChannel!
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'recipient_id',
            value: uid,
          ),
          callback: (payload) {
            final notif = payload.newRecord;
            if (notif['type'] == 'membership_approved' ||
                notif['type'] == 'announcement') {
              _showAnnouncementDialog(Map<String, dynamic>.from(notif));
            }
            _fetchUnreadNotifCount();
          },
        )
        .subscribe();
  }

  Future<void> _subscribeAnnouncementsRealtime() async {
    for (final ch in _announcementChannels) {
      ch.unsubscribe();
    }
    _announcementChannels.clear();

    final unitId = _dayungUnitId;
    if (unitId == null) return;

    final ch = supabase.channel('member_dashboard_announcements_$unitId');
    ch
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'announcements',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'dayung_unit_id',
            value: unitId,
          ),
          callback: (_) {
            _fetchUnreadNotifCount();
          },
        )
        .subscribe();
    _announcementChannels.add(ch);
  }

  Future<void> _loadUserData() async {
    final currentUser = supabase.auth.currentUser;
    if (currentUser == null) {
      _afterFrame(() {
        if (mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => const Login()),
          );
        }
      });
      return;
    }
    try {
      final response = await supabase
          .from('users')
          .select('full_name, sex, profile_url')
          .eq('id', currentUser.id)
          .maybeSingle();

      if (!mounted) return;
      final full = (response?['full_name'] as String?)?.trim();
      final sex = response?['sex'];
      setState(() {
        _fullName = '${_getTitle(sex)} ${full ?? 'Member'}'.trim();
      });
    } catch (error, stackTrace) {
      _logLoadFailure('User profile lookup', error, stackTrace);
      if (!mounted) return;
      setState(() {
        _fullName = 'Member';
      });
    }
  }

  String _getTitle(dynamic sex) {
    final s = (sex ?? '').toString().toLowerCase().trim();
    if (s == 'male') return 'Mr.';
    if (s == 'female') return 'Mrs.';
    return '';
  }

  Future<void> _fetchActiveMembers() async {
    if (!mounted) return;
    setState(() => _loadingActiveMembers = true);
    try {
      final id = _dayungUnitId;
      if (id == null) {
        _activeMembersCount = 0;
      } else {
        final count = await supabase.rpc(
          'count_active_members_excluding_removed',
          params: {'p_dayung_unit_id': id},
        );
        _activeMembersCount = (count as num).toInt();
      }
    } catch (error, stackTrace) {
      _logLoadFailure('Active member count lookup', error, stackTrace);
      _activeMembersCount = 0;
    } finally {
      if (mounted) {
        setState(() => _loadingActiveMembers = false);
      }
    }
  }

  Future<void> _fetchRecentDeaths() async {
    if (!mounted) return;
    setState(() => _loadingRecentDeaths = true);
    try {
      final unitId = _asInt(_selectedDayungUnitObj?['id']);
      if (unitId == null) {
        _recentDeathsCount = 0;
      } else {
        _recentDeathsCount = await supabase
            .from('claims')
            .count()
            .eq('dayung_unit_id', unitId)
            .eq('status', 'Approved');
      }
    } catch (error, stackTrace) {
      _logLoadFailure('Recent death notices lookup', error, stackTrace);
      _recentDeathsCount = 0;
    } finally {
      if (mounted) {
        setState(() => _loadingRecentDeaths = false);
      }
    }
  }

  Future<void> _fetchPendingPayments() async {
    if (!mounted) return;
    setState(() => _loadingPending = true);
    try {
      final uid = supabase.auth.currentUser?.id;
      final unitId = _asInt(_selectedDayungUnitObj?['id']);
      if (uid == null || unitId == null) {
        _pendingPaymentsAmount = 0;
        _pendingPaymentMessages = [];
        return;
      }

      // Use the correct field name: userdeceased
      final unpaidRows = await supabase
          .from('payments')
          .select('amount, userdeceased, message')
          .eq('user_id', uid)
          .eq('dayung_unit_id', unitId)
          .eq('status', 'unpaid');

      final paidRows = await supabase
          .from('payments')
          .select('amount, userdeceased')
          .eq('user_id', uid)
          .eq('dayung_unit_id', unitId)
          .eq('status', 'paid');

      final Map<dynamic, double> unpaidMap = {};
      for (final row in unpaidRows) {
        final id = row['userdeceased'];
        final amt = (row['amount'] is num)
            ? (row['amount'] as num).toDouble()
            : double.tryParse('${row['amount']}') ?? 0.0;
        unpaidMap[id] = (unpaidMap[id] ?? 0) + amt;
      }

      for (final row in paidRows) {
        final id = row['userdeceased'];
        final amt = (row['amount'] is num)
            ? (row['amount'] as num).toDouble()
            : double.tryParse('${row['amount']}') ?? 0.0;
        unpaidMap[id] = (unpaidMap[id] ?? 0) - amt;
      }

      double totalDue = unpaidMap.values
          .where((v) => v > 0)
          .fold(0.0, (a, b) => a + b);

      _pendingPaymentsAmount = totalDue;
      _pendingPaymentMessages = [
        for (final row in unpaidRows)
          if ((row['message'] ?? '').toString().trim().isNotEmpty)
            row['message'].toString(),
      ];
    } catch (error, stackTrace) {
      _logLoadFailure('Pending payments lookup', error, stackTrace);
      _pendingPaymentsAmount = 0;
      _pendingPaymentMessages = [];
    } finally {
      if (mounted) {
        setState(() => _loadingPending = false);
      }
    }
  }

  Future<void> _fetchUpcomingServiceReminders() async {
    if (!mounted) return;
    setState(() => _loadingServiceReminders = true);
    try {
      _serviceRemindersError = null;
      final unitId = _asInt(_selectedDayungUnitObj?['id']);
      if (unitId == null) {
        _upcomingServiceReminders = [];
        _serviceReminderExpiryTimer?.cancel();
        return;
      }

      final rows = await supabase
          .from('service_checklist')
          .select(
            'service_name, start_time_service, end_time_service, claim_id',
          )
          .eq('dayung_unit_id', unitId)
          .or('is_removed.is.null,is_removed.eq.false')
          .gte('end_time_service', DateTime.now().toIso8601String())
          .order('start_time_service')
          .limit(3);

      final reminders = List<Map<String, dynamic>>.from(rows)
        ..removeWhere((service) {
          final endTime = DateTime.tryParse(
            service['end_time_service']?.toString() ?? '',
          )?.toLocal();
          return endTime == null || !endTime.isAfter(DateTime.now());
        });
      final claimIds = reminders
          .map((service) => service['claim_id'])
          .where((id) => id != null)
          .toSet()
          .toList();
      final deceasedNamesByClaimId = <String, String>{};

      if (claimIds.isNotEmpty) {
        final claims = await supabase
            .from('claims')
            .select('id, deceased_type, user_id, beneficiary_id')
            .inFilter('id', claimIds);
        final claimRows = List<Map<String, dynamic>>.from(claims);
        final userIds = claimRows
            .where(
              (claim) =>
                  claim['deceased_type'] == 'member' &&
                  claim['user_id'] != null,
            )
            .map((claim) => claim['user_id'])
            .toSet()
            .toList();
        final beneficiaryIds = claimRows
            .where(
              (claim) =>
                  claim['deceased_type'] == 'beneficiary' &&
                  claim['beneficiary_id'] != null,
            )
            .map((claim) => claim['beneficiary_id'])
            .toSet()
            .toList();
        final userNamesById = <String, String>{};
        final beneficiaryNamesById = <String, String>{};

        if (userIds.isNotEmpty) {
          final users = await supabase
              .from('users')
              .select('id, full_name')
              .inFilter('id', userIds);
          for (final user in List<Map<String, dynamic>>.from(users)) {
            userNamesById[user['id'].toString()] = (user['full_name'] ?? '')
                .toString();
          }
        }
        if (beneficiaryIds.isNotEmpty) {
          final beneficiaries = await supabase
              .from('beneficiaries')
              .select('id, full_name')
              .inFilter('id', beneficiaryIds);
          for (final beneficiary in List<Map<String, dynamic>>.from(
            beneficiaries,
          )) {
            beneficiaryNamesById[beneficiary['id'].toString()] =
                (beneficiary['full_name'] ?? '').toString();
          }
        }

        for (final claim in claimRows) {
          final name = claim['deceased_type'] == 'beneficiary'
              ? beneficiaryNamesById[claim['beneficiary_id']?.toString()]
              : userNamesById[claim['user_id']?.toString()];
          if (name != null && name.trim().isNotEmpty) {
            deceasedNamesByClaimId[claim['id'].toString()] = name.trim();
          }
        }
      }

      _upcomingServiceReminders = reminders.map((service) {
        return {
          ...service,
          'deceased_name':
              deceasedNamesByClaimId[service['claim_id']?.toString()] ??
              'a member',
        };
      }).toList();
      _scheduleServiceReminderExpiry();
    } catch (error, stackTrace) {
      _logLoadFailure('Upcoming service reminders lookup', error, stackTrace);
      _upcomingServiceReminders = [];
      _serviceRemindersError = 'Unable to load service reminders.';
      _serviceReminderExpiryTimer?.cancel();
    } finally {
      if (mounted) {
        setState(() => _loadingServiceReminders = false);
      }
    }
  }

  void _scheduleServiceReminderExpiry() {
    _serviceReminderExpiryTimer?.cancel();
    final now = DateTime.now();
    final endTimes =
        _upcomingServiceReminders
            .map(
              (service) => DateTime.tryParse(
                service['end_time_service']?.toString() ?? '',
              )?.toLocal(),
            )
            .whereType<DateTime>()
            .where((endTime) => endTime.isAfter(now))
            .toList()
          ..sort();
    if (endTimes.isEmpty) return;

    _serviceReminderExpiryTimer = Timer(
      endTimes.first.difference(now) + const Duration(seconds: 1),
      () {
        if (!mounted) return;
        setState(() {
          _upcomingServiceReminders.removeWhere((service) {
            final endTime = DateTime.tryParse(
              service['end_time_service']?.toString() ?? '',
            )?.toLocal();
            return endTime == null || !endTime.isAfter(DateTime.now());
          });
        });
        _scheduleServiceReminderExpiry();
        unawaited(_fetchUpcomingServiceReminders());
      },
    );
  }

  void _openServiceTracking() {
    final id =
        context.read<DayungUnitProvider>().currentUnitId ??
        _asInt(_selectedDayungUnitObj?['id']);
    if (id == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Select a Dayung first')));
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ServiceTrackerPage(
          dayungUnitId: id,
          allowManage: false,
          allowJoin: true,
          title: 'Service Tracking',
        ),
      ),
    );
  }

  Future<void> _fetchAdvancePayment() async {
    if (!mounted) return;
    setState(() => _loadingAdvancePayment = true);
    try {
      final uid = supabase.auth.currentUser?.id;
      final unitId = _asInt(_selectedDayungUnitObj?['id']);
      if (uid == null || unitId == null) {
        _advancePaymentAmount = 0;
        return;
      }

      final rows = await supabase
          .from('advance_payments')
          .select('amount, deducted_amount')
          .eq('user_id', uid)
          .eq('dayung_unit_id', unitId)
          .eq('has_remaining', true);

      double parseAmount(dynamic value) {
        if (value is num) return value.toDouble();
        return double.tryParse(value?.toString().trim() ?? '') ?? 0;
      }

      _advancePaymentAmount = (rows as List).fold<double>(0, (total, row) {
        final amount = parseAmount(row['amount']);
        final deducted = parseAmount(row['deducted_amount']);
        final remaining = amount - deducted;
        return total + (remaining > 0 ? remaining : 0);
      });
    } catch (error, stackTrace) {
      _logLoadFailure('Advance payment lookup', error, stackTrace);
      _advancePaymentAmount = 0;
    } finally {
      if (mounted) {
        setState(() => _loadingAdvancePayment = false);
      }
    }
  }

  @override
  void dispose() {
    _serviceReminderExpiryTimer?.cancel();
    _notifChannel?.unsubscribe();
    for (final ch in _announcementChannels) {
      ch.unsubscribe();
    }
    _announcementChannels.clear();
    _scrollController.dispose();
    super.dispose();
  }

  Widget _buildContentArea() {
    return Expanded(
      child: Container(
        decoration: BoxDecoration(
          color: dayungSurface(context),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          boxShadow: [dayungTopShadow(context)],
        ),
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: RefreshIndicator(
            onRefresh: _load,
            edgeOffset: 16,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              child: IndexedStack(
                key: ValueKey(_currentIndex),
                index: _currentIndex,
                children: _pages,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHomePage(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (_isBootstrapping) {
          return const DayungPageSkeleton(
            layout: DayungSkeletonLayout.dashboard,
            padding: EdgeInsets.fromLTRB(24, 20, 24, 24),
          );
        }

        final horizontalPadding = constraints.maxWidth < 400 ? 16.0 : 24.0;
        return SingleChildScrollView(
          controller: _scrollController,
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            20,
            horizontalPadding,
            dayungRoleNavigationClearance(context),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!_loadingApplicationStatus && _hasPendingApplication)
                    _buildPendingApplicationNotice(),
                  if (!_loadingApplicationStatus &&
                      !_hasAppliedBefore &&
                      !_hasPendingApplication)
                    _buildNoApplicationNotice(),
                  if (!_loadingApplicationStatus &&
                      (_hasPendingApplication || !_hasAppliedBefore))
                    const SizedBox(height: 24),
                  _overviewSection(),
                  const SizedBox(height: 24),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      if (constraints.maxWidth < 760) {
                        return Column(
                          children: [
                            _buildNextPaymentCard(false),
                            const SizedBox(height: 12),
                            _buildAdvancePaymentCard(),
                          ],
                        );
                      }
                      return IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: _buildNextPaymentCard(true)),
                            const SizedBox(width: 16),
                            Expanded(
                              child: _buildAdvancePaymentCard(isWide: true),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 24),
                  _modernActionCards(),
                  const SizedBox(height: 24),
                  _modernRecentActivity(),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildModernHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
      child: Column(
        children: [
          Row(
            children: [
              Semantics(
                button: true,
                label: 'Open menu',
                onTap: () => Scaffold.of(context).openDrawer(),
                child: ExcludeSemantics(
                  child: Builder(
                    builder: (context) => Container(
                      padding: const EdgeInsets.all(1),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.1),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: IconButton(
                        icon: const Icon(
                          Icons.menu_rounded,
                          color: Colors.white,
                        ),
                        onPressed: () => Scaffold.of(context).openDrawer(),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _selectedDayungUnit,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Montserrat',
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              _buildModernIconButton(
                icon: Icons.notifications_active_rounded,
                onTap: _openNotifications,
                badge: _unreadNotifCount > 0 ? '$_unreadNotifCount' : null,
              ),
            ],
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: dayungGreetingPanel(
                  child: Text(
                    'Good Morning,\n$_fullName!',
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Montserrat',
                      fontSize: 28,
                      fontWeight: FontWeight.w900,
                      height: 1.1,
                      color: Colors.white,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildModernIconButton({
    required IconData icon,
    required VoidCallback onTap,
    String? badge,
  }) {
    return Semantics(
      button: true,
      label: 'Notifications',
      onTap: onTap,
      child: ExcludeSemantics(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Tooltip(
              message: 'Notifications',
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0xFF1E40AF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.3),
                    width: 1,
                  ),
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: onTap,
                    child: Icon(icon, color: Colors.white, size: 20),
                  ),
                ),
              ),
            ),
            if (badge != null)
              Positioned(
                right: -2,
                top: -2,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFEF4444), Color(0xFFDC2626)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFEF4444).withValues(alpha: 0.3),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Text(
                    badge,
                    style: const TextStyle(
                      fontFamily: 'OpenSans',
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _overviewSection() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: dayungSectionCardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Overview',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: Theme.of(context).colorScheme.onSurface,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth < 520
                  ? 1
                  : constraints.maxWidth < 900
                  ? 2
                  : 3;
              const spacing = 12.0;
              final cardWidth =
                  (constraints.maxWidth - spacing * (columns - 1)) / columns;
              final cards = [
                _modernStatCard(
                  icon: Icons.groups_rounded,
                  title: 'Active Members',
                  value: _loadingActiveMembers
                      ? '—'
                      : _activeMembersCount.toString(),
                  color: Theme.of(context).colorScheme.primary,
                ),
                Semantics(
                  button: true,
                  label: 'View recent death notices',
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      onTap: () {
                        final id = _asInt(_selectedDayungUnitObj?['id']);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                RecentDeathNotices(dayungUnitId: id),
                          ),
                        );
                      },
                      borderRadius: BorderRadius.circular(16),
                      child: _recentDeathsCard(),
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  label: 'View pending contributions',
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      onTap: () => setState(() => _currentIndex = 1),
                      borderRadius: BorderRadius.circular(16),
                      child: _modernStatCard(
                        icon: Icons.account_balance_wallet_rounded,
                        title: 'Pending contributions',
                        value: _loadingPending
                            ? '—'
                            : '₱${_pendingPaymentsAmount.toStringAsFixed(0)}',
                        color: Theme.of(context).colorScheme.tertiary,
                      ),
                    ),
                  ),
                ),
              ];
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: cards
                    .map((card) => SizedBox(width: cardWidth, child: card))
                    .toList(),
              );
            },
          ),
        ],
      ),
    );
  }

  // Stat card
  Widget _modernStatCard({
    required IconData icon,
    required String title,
    required String value,
    required Color color,
  }) {
    return Container(
      constraints: const BoxConstraints(minHeight: 140),
      padding: const EdgeInsets.all(16),
      decoration: dayungAccentCardDecoration(
        context,
        accent: color,
        lightAlpha: 0.10,
        darkAlpha: 0.16,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  // Recent deaths card
  Widget _recentDeathsCard() {
    final theme = Theme.of(context);

    return Container(
      constraints: const BoxConstraints(minHeight: 140),
      padding: const EdgeInsets.all(16),
      decoration: dayungAccentCardDecoration(
        context,
        accent: theme.colorScheme.tertiary,
        lightAlpha: 0.08,
        darkAlpha: 0.14,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.colorScheme.tertiary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.family_restroom_rounded,
              color: theme.colorScheme.tertiary,
              size: 20,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Recent death notices',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          if (_loadingRecentDeaths)
            _recentDeathsSkeletonLine(theme, 56)
          else
            Text(
              _recentDeathsCount.toString(),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(
                color: theme.colorScheme.tertiary,
                fontWeight: FontWeight.w700,
              ),
            ),
        ],
      ),
    );
  }

  Widget _recentDeathsSkeletonLine(ThemeData theme, double width) {
    return Container(
      width: width,
      height: 12,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
    );
  }

  // Quick Actions
  Widget _modernActionCards() {
    final actions = [
      _ActionItem(
        icon: Icons.receipt_long_rounded,
        title: 'View Receipts',
        color: Theme.of(context).colorScheme.primary,
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const ReceiptsPage()),
          );
        },
      ),
      _ActionItem(
        icon: Icons.qr_code_rounded,
        title: 'Pay via GCash',
        color: Theme.of(context).colorScheme.secondary,
        onTap: () {
          final user = Supabase.instance.client.auth.currentUser;
          if (user != null) {
            debugPrint(
              'Pay via GCash clicked by user: ${user.id} (${user.email})',
            );
          } else {
            debugPrint('Pay via GCash clicked by unknown user');
          }
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => GCashPaymentPage(
                dayungUnitId:
                    context.read<DayungUnitProvider>().currentUnitId ??
                    _asInt(_selectedDayungUnitObj?['id']),
              ),
            ),
          );
        },
      ),
      _ActionItem(
        icon: Icons.track_changes_rounded,
        title: 'Service Tracking',
        color: Theme.of(context).colorScheme.tertiary,
        onTap: _openServiceTracking,
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Useful actions',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            color: Theme.of(context).colorScheme.onSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth < 520
                ? 1
                : constraints.maxWidth < 900
                ? 2
                : 3;
            const spacing = 12.0;
            final cardWidth =
                (constraints.maxWidth - spacing * (columns - 1)) / columns;
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: actions
                  .map(
                    (action) => SizedBox(
                      width: cardWidth,
                      child: _modernActionCard(
                        icon: action.icon,
                        title: action.title,
                        color: action.color,
                        onTap: action.onTap,
                      ),
                    ),
                  )
                  .toList(),
            );
          },
        ),
      ],
    );
  }

  Widget _modernActionCard({
    required IconData icon,
    required String title,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: dayungSurface(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: dayungBorder(context)),
        boxShadow: [dayungElevatedShadow(context)],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: color, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.arrow_forward_ios_rounded,
                  color: color.withValues(alpha: 0.6),
                  size: 16,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Application status
  Widget _buildPendingApplicationNotice() {
    final unitName = _pendingApplicationDayungName;
    final unitLabel = unitName != null && unitName.isNotEmpty
        ? unitName
        : _pendingApplicationDayungUnitId != null
        ? 'Dayung unit #$_pendingApplicationDayungUnitId'
        : 'selected Dayung unit';
    final theme = Theme.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 620;
        final message = Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Application submitted',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: dayungTextColor(context),
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Your request to $unitLabel is being reviewed.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: dayungSubtextColor(context),
                ),
              ),
            ],
          ),
        );
        final findMoreDayungButton = FilledButton.icon(
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const DayungSettingsPage()),
            );
          },
          icon: const Icon(Icons.search_rounded),
          label: const Text('Find more Dayung units'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
        );

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          decoration: dayungAccentCardDecoration(
            context,
            accent: const Color(0xFFF59E0B),
            lightAlpha: 0.10,
            darkAlpha: 0.16,
          ),
          child: isCompact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.hourglass_top_rounded,
                          color: theme.colorScheme.tertiary,
                          size: 24,
                        ),
                        const SizedBox(width: 12),
                        message,
                      ],
                    ),
                    if (!_hasApprovedApplication) ...[
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: findMoreDayungButton,
                      ),
                    ],
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.hourglass_top_rounded,
                      color: theme.colorScheme.tertiary,
                      size: 24,
                    ),
                    const SizedBox(width: 12),
                    message,
                    if (!_hasApprovedApplication) ...[
                      const SizedBox(width: 16),
                      findMoreDayungButton,
                    ],
                  ],
                ),
        );
      },
    );
  }

  Widget _buildNoApplicationNotice() {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
      decoration: dayungAccentCardDecoration(
        context,
        accent: theme.colorScheme.primary,
        radius: 18,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.info_outline_rounded,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Not a member of a Dayung unit yet?',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'You have not applied to any Dayung unit yet.',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: dayungTextColor(context),
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => openDayungRecommendations(context),
              icon: const Icon(Icons.quiz_outlined),
              label: const Text('Dayung Recommendations'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _modernRecentActivity() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Payment reminders',
          style: theme.textTheme.titleLarge?.copyWith(
            color: theme.colorScheme.onSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: dayungSectionCardDecoration(context, radius: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: dayungAccentSurface(
                    context,
                    theme.colorScheme.primary,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: theme.colorScheme.primary.withValues(
                      alpha: dayungIsDark(context) ? 0.34 : 0.18,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.notifications_active_outlined,
                      color: theme.colorScheme.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _pendingPaymentMessages.isEmpty
                            ? 'No payment reminders right now.'
                            : 'Payment reminders for you',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (_pendingPaymentMessages.isEmpty)
                Text(
                  'You have no payment reminders.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              else
                ..._pendingPaymentMessages
                    .take(3)
                    .map(
                      (msg) => Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              color: theme.colorScheme.primary,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                msg,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurface,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Service reminders',
          style: theme.textTheme.titleLarge?.copyWith(
            color: theme.colorScheme.onSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: dayungSectionCardDecoration(context, radius: 16),
          child: _loadingServiceReminders
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(8),
                    child: CircularProgressIndicator(),
                  ),
                )
              : _serviceRemindersError != null
              ? Text(
                  _serviceRemindersError!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                )
              : _upcomingServiceReminders.isEmpty
              ? Text(
                  _asInt(_selectedDayungUnitObj?['id']) == null
                      ? 'Select a Dayung unit to see service reminders.'
                      : 'No active service reminders for this Dayung unit.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: _upcomingServiceReminders.map((service) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: InkWell(
                        onTap: _openServiceTracking,
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.event_available_outlined,
                                color: theme.colorScheme.primary,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'There is a service for ${service['deceased_name']}. Please check.',
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            color: theme.colorScheme.onSurface,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${(service['service_name'] ?? 'Service').toString()} • ${_formatServiceReminderSchedule(service['start_time_service'])}',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
        ),
      ],
    );
  }

  String _formatServiceReminderSchedule(dynamic value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    if (date == null) return 'Schedule to be confirmed';

    final localDate = date.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final time = TimeOfDay.fromDateTime(localDate);
    return '${localizations.formatMediumDate(localDate)} • ${localizations.formatTimeOfDay(time)}';
  }

  //               icon: Icons.info_outline_rounded,
  //               title: "Contribution Tips",
  //               color: const Color(0xFF3B82F6),
  //               onTap: () {
  //                 // Implement tips action
  //               },
  //             ),
  //           ),
  //           const SizedBox(width: 12),
  //           Expanded(
  //             child: _modernQuickActionCard(
  //               icon: Icons.analytics_rounded,
  //               title: "View Reports",
  //               color: const Color(0xFFF59E0B),
  //               onTap: () {
  //                 // Implement reports action
  //               },
  //             ),
  //           ),
  //         ],
  //       ),
  //     ],
  //   );
  // }

  Future<void> _openDayungSelection() async {
    await Navigator.of(context).push(
      MaterialPageRoute<Map<String, dynamic>>(
        builder: (_) => const SelectDayungPage(),
      ),
    );
  }

  Widget _buildSelectDayungEmptyState({
    required IconData icon,
    required String title,
    required String description,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth < 520
            ? constraints.maxWidth
            : 520.0;

        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(28),
                decoration: dayungSectionCardDecoration(context, radius: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 76,
                      height: 76,
                      decoration: dayungAccentCardDecoration(
                        context,
                        accent: Theme.of(context).colorScheme.primary,
                        radius: 22,
                      ),
                      child: Icon(
                        icon,
                        size: 36,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 22),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        color: dayungTextColor(context),
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      description,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: dayungSubtextColor(context),
                      ),
                    ),
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _openDayungSelection,
                        icon: const Icon(Icons.apartment_rounded),
                        label: const Text('Choose a Dayung unit'),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 15),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          minimumSize: const Size.fromHeight(48),
                          textStyle: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Your contributions and claims will be shown for the selected unit.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: dayungSubtextColor(context),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  List<Widget> get _pages => [
    _buildHomePage(context),
    _dayungUnitId == null
        ? _buildSelectDayungEmptyState(
            icon: Icons.trending_up_rounded,
            title: 'Choose a Dayung unit',
            description:
                'Select a Dayung unit to view your contribution history.',
          )
        : MembersContributionHistory(dayungUnitId: _dayungUnitId!),
    _dayungUnitId == null
        ? _buildSelectDayungEmptyState(
            icon: Icons.assignment_rounded,
            title: 'Choose a Dayung unit',
            description:
                'Select a Dayung unit to submit a claim or track your existing claims.',
          )
        : MembersClaimsPage(dayungUnitId: _dayungUnitId!),
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final provUnit = context.watch<DayungUnitProvider>().currentUnitId;
    if (provUnit != _lastRoleUnitId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _maybeOnProviderUnitChanged(provUnit);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(gradient: dayungDashboardGradient(context)),
      child: Stack(
        children: [
          SafeArea(
            child: Column(
              children: [_buildModernHeader(), _buildContentArea()],
            ),
          ),
          _buildFloatingNavBar(),
        ],
      ),
    );
  }

  Widget _buildFloatingNavBar() {
    return Positioned(
      left: 16,
      right: 16,
      bottom: MediaQuery.paddingOf(context).bottom + 8,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: DayungRoleNavigationBar(
            selectedIndex: _currentIndex,
            onDestinationSelected: (index) =>
                setState(() => _currentIndex = index),
          ),
        ),
      ),
    );
  }

  Widget _buildNextPaymentCard(bool isWide) {
    final loading = _loadingPending;
    final amount = loading
        ? 'Loading…'
        : '₱ ${_pendingPaymentsAmount.toStringAsFixed(0)}';
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 24 : 20),
      decoration: BoxDecoration(
        color: dayungAccentSurface(
          context,
          accent,
          lightAlpha: 0.08,
          darkAlpha: 0.14,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: accent.withValues(alpha: dayungIsDark(context) ? 0.36 : 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Unpaid contributions',
            style: theme.textTheme.titleMedium?.copyWith(
              color: dayungTextColor(context),
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            amount,
            softWrap: true,
            style: theme.textTheme.headlineSmall?.copyWith(
              color: dayungTextColor(context),
              fontWeight: FontWeight.w700,
            ),
          ),
          if (!_loadingPending && _pendingPaymentsByDeathNotice.isNotEmpty) ...[
            const SizedBox(height: 8),
            ..._pendingPaymentsByDeathNotice.map((payment) {
              final amount = payment['amount'] is num
                  ? (payment['amount'] as num).toDouble()
                  : 0.0;
              final name = (payment['name'] ?? '').toString();
              final date = payment['date_of_death'];
              return Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '₱${amount.toStringAsFixed(0)} for $name'
                  '${date == null ? '' : ' ($date)'}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: dayungSubtextColor(context),
                  ),
                ),
              );
            }),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: loading
                  ? null
                  : () {
                      final id =
                          context.read<DayungUnitProvider>().currentUnitId ??
                          _asInt(_selectedDayungUnitObj?['id']);
                      if (id == null) {
                        return;
                      }
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => GCashPaymentPage(dayungUnitId: id),
                        ),
                      );
                    },
              icon: loading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.2),
                    )
                  : const Icon(Icons.payments_rounded),
              label: Text(loading ? 'Loading…' : 'Pay with GCash'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAdvancePaymentCard({bool isWide = false}) {
    final amount = _loadingAdvancePayment
        ? 'Loading…'
        : '₱ ${_advancePaymentAmount.toStringAsFixed(2)}';
    final theme = Theme.of(context);
    final accent = theme.colorScheme.secondary;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 24 : 20),
      decoration: dayungAccentCardDecoration(
        context,
        accent: accent,
        radius: 18,
        lightAlpha: 0.08,
        darkAlpha: 0.14,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Advance payment',
            style: theme.textTheme.titleMedium?.copyWith(
              color: dayungTextColor(context),
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            amount,
            softWrap: true,
            style: theme.textTheme.headlineSmall?.copyWith(
              color: dayungTextColor(context),
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Remaining balance',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: dayungSubtextColor(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionItem {
  const _ActionItem({
    required this.icon,
    required this.title,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final Color color;
  final VoidCallback onTap;
}

class AmountDueWidget extends StatefulWidget {
  final String userId;
  final int unitId; // <-- Change to int
  const AmountDueWidget({
    required this.userId,
    required this.unitId,
    super.key,
  });

  @override
  State<AmountDueWidget> createState() => _AmountDueWidgetState();
}

class _AmountDueWidgetState extends State<AmountDueWidget> {
  double? amountDue;
  bool isLoading = true;

  @override
  void initState() {
    super.initState();
    fetchAmountDue();
  }

  Future<void> fetchAmountDue() async {
    final response = await Supabase.instance.client
        .from('payments')
        .select('amount')
        .eq('user_id', widget.userId)
        .eq('dayung_unit_id', widget.unitId)
        .eq('status', 'unpaid') // or 'pending', adjust as needed
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();

    setState(() {
      amountDue = response?['amount']?.toDouble();
      isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const DayungSkeletonBlock(height: 18, width: 150);
    }
    return Text('Amount Due: ₱${amountDue ?? 0}');
  }
}
