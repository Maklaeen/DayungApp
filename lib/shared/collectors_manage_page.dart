import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter/material.dart';
import 'package:capstone_app/ui/loading/page_skeleton.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:capstone_app/widgets/record_data_table.dart';
import 'package:intl/intl.dart';

const Color _kPrimary = Color(0xFF0D47A1);
const Color _kDanger = Color(0xFFEF4444);
const Color _kSuccess = Color(0xFF10B981);

class CollectorsManagePage extends StatefulWidget {
  final int dayungUnitId;
  const CollectorsManagePage({super.key, required this.dayungUnitId});

  @override
  State<CollectorsManagePage> createState() => _CollectorsManagePageState();
}

class _CollectorsManagePageState extends State<CollectorsManagePage> {
  Color get _onSurface => Theme.of(context).colorScheme.onSurface;

  Color get _onSurfaceVariant => Theme.of(context).colorScheme.onSurfaceVariant;

  static const int _pageSize = 10;

  final _sb = Supabase.instance.client;
  bool _loading = true;
  List<Map<String, dynamic>> _collectors = [];
  List<Map<String, dynamic>> _activeMembers = [];
  Set<String> _collectorUserIds = {};
  Map<String, String> _collectorIdByUser = {};
  Map<String, String> _collectorNameById = {};
  Map<String, int> _assignedCounts = {};
  int _collectorPageIndex = 0;
  int _activeMemberPageIndex = 0;

  String _secretaryId = '';
  String _treasurerId = '';
  String _secretaryName = '';
  String _secretaryProfileUrl = '';
  String _treasurerName = '';
  String _treasurerProfileUrl = '';

  int _pageCount(int itemCount) =>
      itemCount == 0 ? 1 : (itemCount / _pageSize).ceil();

  List<Map<String, dynamic>> _page(
    List<Map<String, dynamic>> items,
    int pageIndex,
  ) {
    final start = pageIndex * _pageSize;
    if (start >= items.length) return const [];
    final end = (start + _pageSize).clamp(0, items.length);
    return items.sublist(start, end);
  }

  void _changePage(
    int current,
    int count,
    ValueChanged<int> update,
    int delta,
  ) {
    final next = current + delta;
    if (next < 0 || next >= _pageCount(count)) return;
    setState(() => update(next));
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      // Load unit officer assignments from dayung_units.
      final unitRow = await _sb
          .from('dayung_units')
          .select('secretary_id, treasurer_id')
          .eq('id', widget.dayungUnitId)
          .maybeSingle();

      _secretaryId = (unitRow?['secretary_id'] ?? '').toString();
      _treasurerId = (unitRow?['treasurer_id'] ?? '').toString();

      // Load collector rows and map collectors_id values.
      final colRows = await _sb
          .from('dayung_collectors')
          .select('collectors_id, user_id, created_at')
          .eq('dayung_unit_id', widget.dayungUnitId);

      final collectorUserIds = <String>{};
      final collectorIdByUser = <String, String>{};
      final collectorAssignedAtByUser = <String, dynamic>{};
      for (final row in List<Map<String, dynamic>>.from(colRows)) {
        final userId = (row['user_id'] ?? '').toString();
        if (userId.isEmpty) continue;
        final collectorId = (row['collectors_id'] ?? row['user_id'] ?? '')
            .toString();
        collectorUserIds.add(userId);
        collectorIdByUser[userId] = collectorId;
        collectorAssignedAtByUser[userId] = row['created_at'];
      }

      // Load collector and officer user details.
      List<Map<String, dynamic>> collectors = [];
      final collectorNamesById = <String, String>{};
      final roleUserIds = <String>{
        if (_secretaryId.isNotEmpty) _secretaryId,
        if (_treasurerId.isNotEmpty) _treasurerId,
      };
      final userIdsToLoad = {
        ...collectorUserIds,
        ...roleUserIds,
      }.where((id) => id.isNotEmpty).toList();

      if (userIdsToLoad.isNotEmpty) {
        final users = await _sb
            .from('users')
            .select('id, full_name, profile_url, mobile_number')
            .inFilter('id', userIdsToLoad);
        final userRows = List<Map<String, dynamic>>.from(users);

        final usersById = {
          for (final user in userRows) ((user['id'] ?? '').toString()): user,
        };

        if (_secretaryId.isNotEmpty && usersById.containsKey(_secretaryId)) {
          final sec = usersById[_secretaryId]!;
          _secretaryName = (sec['full_name'] ?? 'Secretary').toString();
          _secretaryProfileUrl = (sec['profile_url'] ?? '').toString();
        } else {
          _secretaryName = _secretaryId.isNotEmpty ? 'Secretary' : '';
          _secretaryProfileUrl = '';
        }

        if (_treasurerId.isNotEmpty && usersById.containsKey(_treasurerId)) {
          final tre = usersById[_treasurerId]!;
          _treasurerName = (tre['full_name'] ?? 'Treasurer').toString();
          _treasurerProfileUrl = (tre['profile_url'] ?? '').toString();
        } else {
          _treasurerName = _treasurerId.isNotEmpty ? 'Treasurer' : '';
          _treasurerProfileUrl = '';
        }

        final collectorRows = userRows.where((user) {
          final userId = (user['id'] ?? '').toString();
          return collectorUserIds.contains(userId);
        });

        collectors = collectorRows.map((user) {
          final userId = (user['id'] ?? '').toString();
          final collectorId = collectorIdByUser[userId] ?? userId;
          collectorNamesById[collectorId] = (user['full_name'] ?? 'Collector')
              .toString();
          return {
            'id': userId,
            'collectors_id': collectorId,
            'full_name': (user['full_name'] ?? 'Collector').toString(),
            'profile_url': (user['profile_url'] ?? '').toString(),
            'mobile_number': (user['mobile_number'] ?? '').toString(),
            'created_at': collectorAssignedAtByUser[userId],
          };
        }).toList();
      } else {
        _secretaryName = _secretaryId.isNotEmpty ? 'Secretary' : '';
        _secretaryProfileUrl = '';
        _treasurerName = _treasurerId.isNotEmpty ? 'Treasurer' : '';
        _treasurerProfileUrl = '';
      }

      // Load active members from paid membership payments and current assignment.
      final payments = await _sb
          .from('payments')
          .select(
            'user_id, users!payments_user_id_fkey(id, full_name, profile_url)',
          )
          .eq('dayung_unit_id', widget.dayungUnitId)
          .eq('type', 'membership_payment')
          .eq('status', 'paid');

      final paymentRows = List<Map<String, dynamic>>.from(payments);
      final memberMap = <String, Map<String, dynamic>>{};
      for (final r in paymentRows) {
        final u = r['users'] as Map?;
        if (u == null) continue;
        final userId = (u['id'] ?? '').toString();
        if (userId.isEmpty) continue;
        final member = {
          'id': userId,
          'full_name': (u['full_name'] ?? '').toString(),
          'profile_url': (u['profile_url'] ?? '').toString(),
          'assigned_collector': '',
        };
        memberMap[userId] = member;
      }

      final applications = await _sb
          .from('applications')
          .select('user_id, assigned_collector, isRemovedInDayung')
          .eq('dayung_unit_id', widget.dayungUnitId);
      final applicationRows = List<Map<String, dynamic>>.from(applications);
      final removedApplicationUserIds = <String>{};
      final nonRemovedApplicationUserIds = <String>{};
      var removedApplicationRowCount = 0;
      for (final app in applicationRows) {
        final userId = (app['user_id'] ?? '').toString();
        final assignedCollector = (app['assigned_collector'] ?? '').toString();
        final isRemoved = app['isRemovedInDayung'] == true;
        if (isRemoved) removedApplicationRowCount++;
        if (userId.isEmpty) continue;

        if (isRemoved) {
          removedApplicationUserIds.add(userId);
          continue;
        }
        nonRemovedApplicationUserIds.add(userId);
        if (assignedCollector.isEmpty) continue;

        if (memberMap.containsKey(userId)) {
          memberMap[userId]!['assigned_collector'] = assignedCollector;
        }
      }

      final totalPaidMembersBeforeRemoval = memberMap.length;
      final removedPaidMemberIds = removedApplicationUserIds
          .difference(nonRemovedApplicationUserIds)
          .intersection(memberMap.keys.toSet());
      for (final userId in removedPaidMemberIds) {
        memberMap.remove(userId);
      }

      final members = memberMap.values.toList();
      if (kDebugMode) {
        debugPrint(
          '[CollectorsManagePage] unit=${widget.dayungUnitId}: '
          'paymentRows=${paymentRows.length}, '
          'paidMembers=$totalPaidMembersBeforeRemoval, '
          'applicationRows=${applicationRows.length}, '
          'removedApplicationRows=$removedApplicationRowCount, '
          'removedApplicationUsers=${removedApplicationUserIds.length}, '
          'removedPaidMembers=${removedPaidMemberIds.length}, '
          'activeMembers=${members.length}',
        );
      }
      members.sort(
        (a, b) =>
            (a['full_name'] as String).compareTo(b['full_name'] as String),
      );

      final assignedCounts = <String, int>{};
      for (final member in members) {
        final assignedCollector = (member['assigned_collector'] ?? '')
            .toString();
        if (assignedCollector.isNotEmpty) {
          assignedCounts[assignedCollector] =
              (assignedCounts[assignedCollector] ?? 0) + 1;
        }
      }

      if (mounted) {
        setState(() {
          _collectorUserIds = collectorUserIds;
          _collectorIdByUser = collectorIdByUser;
          _collectorNameById = collectorNamesById;
          _collectors = collectors;
          _activeMembers = members;
          _assignedCounts = assignedCounts;
          _collectorPageIndex = 0;
          _activeMemberPageIndex = 0;
          _loading = false;
        });
      }
    } catch (error, stackTrace) {
      if (kDebugMode) {
        debugPrint(
          '[CollectorsManagePage] Failed to load collector member totals: '
          '$error\n$stackTrace',
        );
      }
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addCollector(String userId) async {
    try {
      // Attempt to compute a new integer primary key for collectors_id.
      // Note: this is a simple max+1 approach and may not be safe under high concurrency.
      int newCollectorsId = 1;
      try {
        final res = await _sb
            .from('dayung_collectors')
            .select('collectors_id')
            .order('collectors_id', ascending: false)
            .limit(1);
        final rows = List<Map<String, dynamic>>.from(res ?? []);
        if (rows.isNotEmpty) {
          final v = rows[0]['collectors_id'];
          if (v is int) {
            newCollectorsId = v + 1;
          } else if (v is String) {
            final parsed = int.tryParse(v);
            if (parsed != null) newCollectorsId = parsed + 1;
          }
        }
      } catch (_) {
        // ignore and fall back to default 1
      }

      await _sb.from('dayung_collectors').insert({
        'collectors_id': newCollectorsId,
        'dayung_unit_id': widget.dayungUnitId,
        'user_id': userId,
        'added_by': _sb.auth.currentUser?.id,
      });
      if (mounted) {
        _load();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed: $e')));
      }
    }
  }

  Future<void> _removeCollector(String userId) async {
    try {
      await _sb.from('dayung_collectors').delete().match({
        'dayung_unit_id': widget.dayungUnitId,
        'user_id': userId,
      });
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Collector removed.')));
        _load();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed: $e')));
      }
    }
  }

  Future<void> _assignUnitRole(String role, String? userId) async {
    try {
      final column = role == 'secretary' ? 'secretary_id' : 'treasurer_id';
      await _sb
          .from('dayung_units')
          .update({column: userId})
          .eq('id', widget.dayungUnitId);

      if (role == 'secretary') {
        _secretaryId = userId ?? '';
      } else {
        _treasurerId = userId ?? '';
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              userId == null
                  ? '${role[0].toUpperCase()}${role.substring(1)} unassigned.'
                  : '${role[0].toUpperCase()}${role.substring(1)} updated.',
            ),
          ),
        );
        _load();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to update ${role.replaceAll('_', ' ')}: $e'),
          ),
        );
      }
    }
  }

  void _showAssignRoleSheet(String role) {
    final roleLabel = role == 'secretary' ? 'Secretary' : 'Treasurer';
    final currentId = role == 'secretary' ? _secretaryId : _treasurerId;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        height: MediaQuery.of(context).size.height * 0.75,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 10),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Assign $roleLabel',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: _onSurface,
                      fontFamily: 'Montserrat',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Choose an active member to serve as $roleLabel for this unit.',
                    style: TextStyle(
                      fontSize: 13,
                      color: _onSurfaceVariant,
                      fontFamily: 'OpenSans',
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
            Expanded(
              child: _activeMembers.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          'No active members are available to assign as $roleLabel.',
                          style: TextStyle(color: _onSurfaceVariant),
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      itemCount: _activeMembers.length + 1,
                      itemBuilder: (_, index) {
                        if (index == 0) {
                          return ListTile(
                            title: Text('Unassign $roleLabel'),
                            subtitle: Text(
                              'Remove the current $roleLabel assignment.',
                            ),
                            leading: const Icon(Icons.clear, color: _kDanger),
                            selected: currentId.isEmpty,
                            onTap: () {
                              Navigator.pop(context);
                              _assignUnitRole(role, null);
                            },
                          );
                        }
                        final member = _activeMembers[index - 1];
                        final profileUrl = member['profile_url'] as String;
                        final name = member['full_name'] as String;
                        final userId = member['id'] as String;
                        return ListTile(
                          leading: CircleAvatar(
                            backgroundImage: profileUrl.isNotEmpty
                                ? NetworkImage(profileUrl)
                                : null,
                            backgroundColor: _kPrimary.withValues(alpha: 0.1),
                            child: profileUrl.isEmpty
                                ? Text(
                                    name.isNotEmpty
                                        ? name[0].toUpperCase()
                                        : 'M',
                                    style: TextStyle(
                                      color: _kPrimary,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  )
                                : null,
                          ),
                          title: Text(name),
                          subtitle: Text('Active member'),
                          trailing: currentId == userId
                              ? const Icon(Icons.check_circle, color: _kSuccess)
                              : null,
                          onTap: () {
                            Navigator.pop(context);
                            _assignUnitRole(role, userId);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _roleTile(
    String title,
    String userId,
    String name,
    String profileUrl,
    VoidCallback onTap,
  ) {
    final assigned = userId.isNotEmpty;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: assigned
            ? Theme.of(context).colorScheme.surfaceContainerLow
            : Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundImage: profileUrl.isNotEmpty
                ? NetworkImage(profileUrl)
                : null,
            backgroundColor: _kPrimary.withValues(alpha: 0.1),
            child: profileUrl.isEmpty
                ? Text(
                    title.isNotEmpty ? title[0] : 'R',
                    style: TextStyle(
                      color: _kPrimary,
                      fontWeight: FontWeight.bold,
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: _onSurface,
                    fontFamily: 'Montserrat',
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  assigned ? name : 'Not assigned',
                  style: TextStyle(
                    fontSize: 13,
                    color: _onSurfaceVariant,
                    fontFamily: 'OpenSans',
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onTap,
            style: TextButton.styleFrom(
              foregroundColor: _kPrimary,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            child: Text(
              assigned ? 'Change' : 'Assign',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontFamily: 'Montserrat',
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showAddCollectorSheet() {
    final nonCollectors = _activeMembers
        .where((m) => !_collectorUserIds.contains(m['id']))
        .toList();
    String search = '';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final filtered = search.isEmpty
              ? nonCollectors
              : nonCollectors.where((m) {
                  return (m['full_name'] as String).toLowerCase().contains(
                    search.toLowerCase(),
                  );
                }).toList();

          return Container(
            height: MediaQuery.of(context).size.height * 0.75,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Column(
              children: [
                Container(
                  margin: const EdgeInsets.only(top: 10),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Assign Collector',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: _onSurface,
                          fontFamily: 'Montserrat',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        decoration: InputDecoration(
                          hintText: 'Search active member...',
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            color: _kPrimary,
                          ),
                          filled: true,
                          fillColor: Theme.of(
                            context,
                          ).colorScheme.surfaceContainerLow,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 12,
                          ),
                        ),
                        onChanged: (v) => setSheet(() => search = v.trim()),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: Text(
                            'No available members',
                            style: TextStyle(color: _onSurfaceVariant),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          itemCount: filtered.length,
                          itemBuilder: (_, i) {
                            final m = filtered[i];
                            final profileUrl = m['profile_url'] as String;
                            final name = m['full_name'] as String;
                            return ListTile(
                              leading: CircleAvatar(
                                backgroundImage: profileUrl.isNotEmpty
                                    ? NetworkImage(profileUrl)
                                    : null,
                                backgroundColor: _kPrimary.withValues(
                                  alpha: 0.1,
                                ),
                                child: profileUrl.isEmpty
                                    ? Text(
                                        name.isNotEmpty
                                            ? name[0].toUpperCase()
                                            : 'M',
                                        style: TextStyle(
                                          color: _kPrimary,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      )
                                    : null,
                              ),
                              title: Text(
                                name,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontFamily: 'Montserrat',
                                ),
                              ),
                              trailing: ElevatedButton(
                                onPressed: () {
                                  Navigator.pop(context);
                                  _confirmAndAddCollector(
                                    m['id'] as String,
                                    name,
                                  );
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: _kPrimary,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  elevation: 0,
                                ),
                                child: Text(
                                  'Assign',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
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
            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              decoration: const BoxDecoration(
                color: _kPrimary,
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
                  const Expanded(
                    child: Text(
                      'Manage Collectors',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: _loading
                  ? const DayungPageSkeleton(
                      layout: DayungSkeletonLayout.list,
                      padding: EdgeInsets.all(16),
                      itemCount: 3,
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
                        children: [
                          Container(
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.surface,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: Theme.of(
                                  context,
                                ).colorScheme.outlineVariant,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.shadow.withValues(alpha: 0.04),
                                  blurRadius: 10,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: _kPrimary.withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: const Icon(
                                        Icons.badge_rounded,
                                        color: _kPrimary,
                                        size: 20,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Text(
                                      'Assigned Collectors',
                                      style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w800,
                                        color: _onSurface,
                                        fontFamily: 'Montserrat',
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                if (_collectors.isEmpty)
                                  Container(
                                    padding: const EdgeInsets.all(16),
                                    decoration: BoxDecoration(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.surfaceContainerLow,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.outlineVariant,
                                      ),
                                    ),
                                    child: Center(
                                      child: Text(
                                        'No collectors assigned yet',
                                        style: TextStyle(
                                          color: _onSurfaceVariant,
                                          fontFamily: 'OpenSans',
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  )
                                else
                                  LayoutBuilder(
                                    builder: (context, constraints) {
                                      if (constraints.maxWidth < 720) {
                                        return _collectorMobileRows();
                                      }
                                      return RecordDataTable(
                                        modernStyle: true,
                                        minWidth: constraints.maxWidth > 620
                                            ? constraints.maxWidth
                                            : 760,
                                        columns: const [
                                          DataColumn(label: Text('Collector')),
                                          DataColumn(
                                            label: Text('Assigned Members'),
                                          ),
                                          DataColumn(
                                            label: Text('Phone Number'),
                                          ),
                                          DataColumn(
                                            label: Text('Date Assigned'),
                                          ),
                                          DataColumn(label: Text('Action')),
                                        ],
                                        rows: _page(
                                          _collectors,
                                          _collectorPageIndex,
                                        ).map(_collectorTile).toList(),
                                      );
                                    },
                                  ),
                                if (_collectors.length > _pageSize)
                                  _buildPager(
                                    itemCount: _collectors.length,
                                    pageIndex: _collectorPageIndex,
                                    onPrevious: () => _changePage(
                                      _collectorPageIndex,
                                      _collectors.length,
                                      (page) => _collectorPageIndex = page,
                                      -1,
                                    ),
                                    onNext: () => _changePage(
                                      _collectorPageIndex,
                                      _collectors.length,
                                      (page) => _collectorPageIndex = page,
                                      1,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),

                          // Active members section
                          Container(
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.surface,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: Theme.of(
                                  context,
                                ).colorScheme.outlineVariant,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.shadow.withValues(alpha: 0.04),
                                  blurRadius: 10,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: _kSuccess.withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: const Icon(
                                        Icons.groups_rounded,
                                        color: _kSuccess,
                                        size: 20,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        'Active Members (${_activeMembers.length})',
                                        style: TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w800,
                                          color: _onSurface,
                                          fontFamily: 'Montserrat',
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                if (_sb.auth.currentUser?.id != _secretaryId)
                                  _roleTile(
                                    'Secretary',
                                    _secretaryId,
                                    _secretaryName,
                                    _secretaryProfileUrl,
                                    () => _showAssignRoleSheet('secretary'),
                                  ),
                                _roleTile(
                                  'Treasurer',
                                  _treasurerId,
                                  _treasurerName,
                                  _treasurerProfileUrl,
                                  () => _showAssignRoleSheet('treasurer'),
                                ),
                                const SizedBox(height: 16),
                                if (_activeMembers.isNotEmpty)
                                  LayoutBuilder(
                                    builder: (context, constraints) {
                                      if (constraints.maxWidth < 720) {
                                        return _activeMemberMobileRows();
                                      }
                                      return RecordDataTable(
                                        modernStyle: true,
                                        minWidth: constraints.maxWidth > 480
                                            ? constraints.maxWidth
                                            : 480,
                                        columns: const [
                                          DataColumn(label: Text('Member')),
                                          DataColumn(
                                            label: Text('Assigned Collector'),
                                          ),
                                        ],
                                        rows: _page(
                                          _activeMembers,
                                          _activeMemberPageIndex,
                                        ).map(_activeMemberTile).toList(),
                                      );
                                    },
                                  ),
                                if (_activeMembers.length > _pageSize)
                                  _buildPager(
                                    itemCount: _activeMembers.length,
                                    pageIndex: _activeMemberPageIndex,
                                    onPrevious: () => _changePage(
                                      _activeMemberPageIndex,
                                      _activeMembers.length,
                                      (page) => _activeMemberPageIndex = page,
                                      -1,
                                    ),
                                    onNext: () => _changePage(
                                      _activeMemberPageIndex,
                                      _activeMembers.length,
                                      (page) => _activeMemberPageIndex = page,
                                      1,
                                    ),
                                  ),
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
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showAddCollectorSheet,
        backgroundColor: _kPrimary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.person_add_rounded),
        label: Text(
          'Add Collector',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontFamily: 'Montserrat',
          ),
        ),
      ),
    );
  }

  Widget _collectorMobileRows() {
    final pageCollectors = _page(_collectors, _collectorPageIndex);
    return Column(
      children: [
        for (var index = 0; index < pageCollectors.length; index++) ...[
          _collectorMobileRow(pageCollectors[index]),
          if (index < pageCollectors.length - 1)
            const Divider(height: 1, indent: 12, endIndent: 12),
        ],
      ],
    );
  }

  Widget _collectorMobileRow(Map<String, dynamic> collector) {
    final name = (collector['full_name'] ?? 'Collector').toString();
    final userId = (collector['id'] ?? '').toString();
    final collectorId = (collector['collectors_id'] ?? '').toString();
    final phone = (collector['mobile_number'] ?? '').toString();
    final dateAssigned = _formatAssignedDate(collector['created_at']);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _onSurface,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'Montserrat',
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${_assignedCounts[collectorId] ?? 0} members · ${phone.isEmpty ? 'No phone number' : phone}',
                  style: TextStyle(
                    fontSize: 12,
                    color: _onSurfaceVariant,
                    fontFamily: 'OpenSans',
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Date assigned: $dateAssigned',
                  style: TextStyle(
                    fontSize: 12,
                    color: _onSurfaceVariant,
                    fontFamily: 'OpenSans',
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.remove_circle_rounded, color: _kDanger),
            tooltip: 'Remove collector',
            onPressed: () => _showRemoveConfirm(userId, name),
          ),
        ],
      ),
    );
  }

  Widget _activeMemberMobileRows() {
    final pageMembers = _page(_activeMembers, _activeMemberPageIndex);
    return Column(
      children: [
        for (var index = 0; index < pageMembers.length; index++) ...[
          _activeMemberMobileRow(pageMembers[index]),
          if (index < pageMembers.length - 1)
            const Divider(height: 1, indent: 12, endIndent: 12),
        ],
      ],
    );
  }

  Widget _buildPager({
    required int itemCount,
    required int pageIndex,
    required VoidCallback onPrevious,
    required VoidCallback onNext,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            onPressed: pageIndex == 0 ? null : onPrevious,
            icon: const Icon(Icons.arrow_back_ios_new_rounded),
            color: _kPrimary,
          ),
          Text(
            'Page ${pageIndex + 1} of ${_pageCount(itemCount)}',
            style: TextStyle(
              color: _onSurface,
              fontWeight: FontWeight.w700,
              fontFamily: 'Montserrat',
            ),
          ),
          IconButton(
            onPressed: pageIndex >= _pageCount(itemCount) - 1 ? null : onNext,
            icon: const Icon(Icons.arrow_forward_ios_rounded),
            color: _kPrimary,
          ),
        ],
      ),
    );
  }

  Widget _activeMemberMobileRow(Map<String, dynamic> member) {
    final name = (member['full_name'] ?? 'Member').toString();
    final assignedCollectorId = (member['assigned_collector'] ?? '').toString();
    final assignedCollectorLabel = assignedCollectorId.isNotEmpty
        ? _collectorNameById[assignedCollectorId] ?? 'Assigned collector'
        : 'No collector assigned';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: _onSurface,
              fontWeight: FontWeight.w700,
              fontFamily: 'Montserrat',
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(Icons.badge_outlined, size: 14, color: _onSurfaceVariant),
              const SizedBox(width: 5),
              Text(
                'Assigned collector:',
                style: TextStyle(
                  fontSize: 12,
                  color: _onSurfaceVariant,
                  fontFamily: 'OpenSans',
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  assignedCollectorLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: assignedCollectorId.isEmpty
                        ? _onSurfaceVariant
                        : _kPrimary,
                    fontFamily: 'OpenSans',
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  DataRow _collectorTile(Map<String, dynamic> c) {
    final name = (c['full_name'] ?? 'Collector').toString();
    final userId = (c['id'] ?? '').toString();
    final collectorId = (c['collectors_id'] ?? '').toString();
    final phone = (c['mobile_number'] ?? '').toString();
    final dateAssigned = _formatAssignedDate(c['created_at']);

    return DataRow(
      cells: [
        DataCell(Text(name)),
        DataCell(Text('${_assignedCounts[collectorId] ?? 0}')),
        DataCell(Text(phone.isEmpty ? '—' : phone)),
        DataCell(Text(dateAssigned)),
        DataCell(
          IconButton(
            icon: const Icon(Icons.remove_circle_rounded, color: _kDanger),
            tooltip: 'Remove collector',
            onPressed: () => _showRemoveConfirm(userId, name),
          ),
        ),
      ],
    );
  }

  String _formatAssignedDate(dynamic value) {
    final date = DateTime.tryParse((value ?? '').toString());
    return date == null ? '—' : DateFormat.yMMMd().format(date.toLocal());
  }

  DataRow _activeMemberTile(Map<String, dynamic> m) {
    final name = (m['full_name'] ?? 'Member').toString();
    final userId = (m['id'] ?? '').toString();
    final assignedCollectorId = (m['assigned_collector'] ?? '').toString();
    final assignedCollectorLabel = assignedCollectorId.isNotEmpty
        ? _collectorNameById[assignedCollectorId] ?? 'Assigned collector'
        : 'No collector assigned';

    return DataRow(
      cells: [DataCell(Text(name)), DataCell(Text(assignedCollectorLabel))],
    );
  }

  void _confirmAndAddCollector(String userId, String name) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Assign Collector',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontFamily: 'Montserrat',
          ),
        ),
        content: Text(
          'Assign $name as a collector?',
          style: TextStyle(fontFamily: 'OpenSans'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              _addCollector(userId);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: _kPrimary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(
              'Assign',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  void _showAssignMemberSheet(Map<String, dynamic> member) {
    final memberName = (member['full_name'] ?? 'Member').toString();
    final currentCollectorId = (member['assigned_collector'] ?? '').toString();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        height: MediaQuery.of(context).size.height * 0.6,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 10),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Assign collector for $memberName',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: _onSurface,
                      fontFamily: 'Montserrat',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Choose which collector should be responsible for this approved member.',
                    style: TextStyle(
                      fontSize: 13,
                      color: _onSurfaceVariant,
                      fontFamily: 'OpenSans',
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
            Expanded(
              child: _collectors.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          'No collectors are assigned yet. Add a collector first to assign this member.',
                          style: TextStyle(color: _onSurfaceVariant),
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      itemCount: _collectors.length + 1,
                      itemBuilder: (_, index) {
                        if (index == 0) {
                          return ListTile(
                            title: Text('Unassign collector'),
                            subtitle: Text(
                              'Leave this member without an assigned collector.',
                            ),
                            leading: const Icon(Icons.clear, color: _kDanger),
                            selected: currentCollectorId.isEmpty,
                            onTap: () {
                              Navigator.pop(context);
                              _assignMemberToCollector(
                                member['id'] as String,
                                '',
                              );
                            },
                          );
                        }
                        final collector = _collectors[index - 1];
                        final collectorId = (collector['collectors_id'] ?? '')
                            .toString();
                        final collectorName =
                            (collector['full_name'] ?? 'Collector').toString();
                        return ListTile(
                          title: Text(collectorName),
                          subtitle: Text('Collector for this unit'),
                          leading: const Icon(
                            Icons.badge_rounded,
                            color: _kPrimary,
                          ),
                          trailing: currentCollectorId == collectorId
                              ? const Icon(Icons.check_circle, color: _kSuccess)
                              : null,
                          onTap: () {
                            Navigator.pop(context);
                            _assignMemberToCollector(
                              member['id'] as String,
                              collectorId,
                            );
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _assignMemberToCollector(
    String userId,
    String collectorsId,
  ) async {
    try {
      final payload = collectorsId.isEmpty
          ? {'assigned_collector': null}
          : {'assigned_collector': collectorsId};
      await _sb.from('applications').update(payload).match({
        'user_id': userId,
        'dayung_unit_id': widget.dayungUnitId,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              collectorsId.isEmpty
                  ? 'Collector assignment removed for the member.'
                  : 'Member assigned to collector successfully.',
            ),
          ),
        );
        _load();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to update assignment: $e')),
        );
      }
    }
  }

  void _showRemoveConfirm(String userId, String name) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Remove Collector',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontFamily: 'Montserrat',
          ),
        ),
        content: Text(
          'Remove $name as a collector?',
          style: TextStyle(fontFamily: 'OpenSans'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              _removeCollector(userId);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: _kDanger,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(
              'Remove',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
