import 'package:flutter/material.dart';
import 'package:capstone_app/widgets/record_data_table.dart';
import 'package:capstone_app/Secretary/add_service_dialog.dart';
import 'package:capstone_app/pages/deathnoticedetail.dart';
import 'package:capstone_app/shared/active_members_page.dart';
import 'package:capstone_app/ui/loading/page_skeleton.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import 'dart:convert';

const kText = Color(0xFF111827);
const kSubText = Color(0xFF6B7280);
const kPrimary = Color(0xFF0D47A1);
const kPrimaryLight = Color(0xFF3B82F6);
const Color kPrimaryDark = Color(0xFF1E40AF);
const kAccentDark = Color(0xFF059669);
const Color kBg = Color(0xFFF8FAFC);
const kCardBg = Color(0xFFFFFFFF);
const kBorderColor = Color(0xFFE5E7EB);
const kSuccess = Color(0xFF10B981);
const kDanger = Color(0xFFEF4444);
const double kEdge = 16;
const _serviceRemovalWindow = Duration(minutes: 30);

bool _wasServiceCreatedWithinRemovalWindow(dynamic createdAt) {
  if (createdAt == null) return false;
  final createdAtUtc = DateTime.tryParse(createdAt.toString())?.toUtc();
  if (createdAtUtc == null) return false;

  final elapsed = DateTime.now().toUtc().difference(createdAtUtc);
  return !elapsed.isNegative && elapsed <= _serviceRemovalWindow;
}

final serviceChecklistProvider =
    StateNotifierProvider.family<
      ServiceChecklistNotifier,
      List<Map<String, dynamic>>,
      String
    >((ref, claimId) {
      return ServiceChecklistNotifier(claimId);
    });

class ServiceChecklistNotifier
    extends StateNotifier<List<Map<String, dynamic>>> {
  final String claimId;
  ServiceChecklistNotifier(this.claimId) : super([]);

  Future<void> removeService(int checklistId) async {
    final sb = Supabase.instance.client;
    final serviceIndex = state.indexWhere(
      (item) => item['id']?.toString() == checklistId.toString(),
    );
    if (serviceIndex == -1 ||
        !_wasServiceCreatedWithinRemovalWindow(
          state[serviceIndex]['created_at'],
        )) {
      return;
    }

    try {
      final response = await sb
          .from('service_checklist')
          .delete()
          .eq('id', checklistId)
          .gte(
            'created_at',
            DateTime.now()
                .toUtc()
                .subtract(_serviceRemovalWindow)
                .toIso8601String(),
          )
          .select('id');
      if (response.isEmpty) return;
      state = state.where((item) => item['id'] != checklistId).toList();
    } catch (e) {}
  }

  Future<void> fetchServices() async {
    final sb = Supabase.instance.client;
    try {
      final response = await sb
          .from('service_checklist')
          .select()
          .eq('claim_id', claimId);
      state = List<Map<String, dynamic>>.from(response as List);
    } catch (e) {}
  }
}

class ServiceTrackerPage extends StatefulWidget {
  final int dayungUnitId;
  final bool allowManage;
  final bool allowJoin;
  final String title;
  final String subtitle;

  const ServiceTrackerPage({
    super.key,
    required this.dayungUnitId,
    this.allowManage = true,
    this.allowJoin = false,
    this.title = 'Service Tracker',
    this.subtitle = '',
  });

  @override
  State<ServiceTrackerPage> createState() => _ServiceTrackerPageState();
}

class _ServiceTrackerPageState extends State<ServiceTrackerPage> {
  bool _loading = true;
  String? _error;
  String _searchQuery = '';
  List<Map<String, dynamic>> _notices = [];
  Map<String, List<Map<String, dynamic>>> _servicesByNotice = {};
  Map<String, String> _userNamesById = {};
  String? _currentUserId;
  String _currentUserName = 'You';

  @override
  void initState() {
    super.initState();
    _fetchData();
  }

  Future<void> _fetchData() async {
    final sb = Supabase.instance.client;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _currentUserId = sb.auth.currentUser?.id;
      if (!widget.allowManage &&
          (_currentUserId == null || _currentUserId!.isEmpty)) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = 'Please sign in to view Service Tracking records.';
        });
        return;
      }
      if (_currentUserId != null) {
        final profile = await sb
            .from('users')
            .select('full_name')
            .eq('id', _currentUserId!)
            .maybeSingle();
        final fullName = (profile?['full_name'] ?? '').toString().trim();
        if (fullName.isNotEmpty) {
          _currentUserName = fullName;
        }
      }

      final response = await sb
          .from('claims')
          .select()
          .eq('dayung_unit_id', widget.dayungUnitId)
          .eq('status', 'Approved')
          .order('date_of_death', ascending: false);
      var notices = List<Map<String, dynamic>>.from(response as List);

      if (!widget.allowManage) {
        final payments = await sb
            .from('payments')
            .select('userdeceased')
            .eq('dayung_unit_id', widget.dayungUnitId)
            .or('user_id.eq.$_currentUserId,userdeceased.eq.$_currentUserId');
        final paymentDeceasedIds =
            List<Map<String, dynamic>>.from(payments as List)
                .map(
                  (payment) =>
                      (payment['userdeceased'] ?? '').toString().trim(),
                )
                .where((userId) => userId.isNotEmpty)
                .toSet();
        notices = notices.where((notice) {
          final deceasedUserId = (notice['user_id'] ?? '').toString().trim();
          return deceasedUserId == _currentUserId ||
              paymentDeceasedIds.contains(deceasedUserId);
        }).toList();
      }

      // Collect user_ids and beneficiary_ids
      final userIds = notices
          .where((n) => n['deceased_type'] == 'member' && n['user_id'] != null)
          .map((n) => n['user_id'])
          .toSet()
          .toList();
      final beneficiaryIds = notices
          .where(
            (n) =>
                n['deceased_type'] == 'beneficiary' &&
                n['beneficiary_id'] != null,
          )
          .map((n) => n['beneficiary_id'])
          .toSet()
          .toList();

      // Fetch users and beneficiaries in batch
      Map userMap = {};
      Map beneficiaryMap = {};
      if (userIds.isNotEmpty) {
        final users = await sb
            .from('users')
            .select('id, full_name')
            .inFilter('id', userIds);
        userMap = {for (var u in users) u['id']: u['full_name']};
      }
      if (beneficiaryIds.isNotEmpty) {
        final beneficiaries = await sb
            .from('beneficiaries')
            .select('id, full_name')
            .inFilter('id', beneficiaryIds);
        beneficiaryMap = {for (var b in beneficiaries) b['id']: b['full_name']};
      }

      // Attach the correct name to each notice
      for (final notice in notices) {
        if (notice['deceased_type'] == 'member') {
          notice['display_name'] = userMap[notice['user_id']] ?? 'No Name';
        } else if (notice['deceased_type'] == 'beneficiary') {
          notice['display_name'] =
              beneficiaryMap[notice['beneficiary_id']] ?? 'No Name';
        } else {
          notice['display_name'] = 'No Name';
        }
      }

      final servicesByNotice = <String, List<Map<String, dynamic>>>{};
      final userNamesById = <String, String>{
        for (final entry in userMap.entries)
          entry.key.toString(): (entry.value ?? '').toString(),
      };
      final claimIds = notices
          .map((notice) => notice['id'])
          .where((id) => id != null)
          .toList();

      if (claimIds.isNotEmpty) {
        // Fetch only services that are not removed
        final services = await sb
            .from('service_checklist')
            .select()
            .inFilter('claim_id', claimIds)
            .or('is_removed.is.null,is_removed.eq.false');

        final serviceRows = List<Map<String, dynamic>>.from(services as List);
        final joinedUserIds = <String>{};

        for (final raw in serviceRows) {
          for (final member in _joinedMembersFromValue(raw['joined_members'])) {
            final userId = (member['user_id'] ?? '').trim();
            if (userId.isNotEmpty) {
              joinedUserIds.add(userId);
            }
          }
        }

        final missingUserIds = joinedUserIds
            .where((userId) => !userNamesById.containsKey(userId))
            .toList();

        if (missingUserIds.isNotEmpty) {
          final joinedUsers = await sb
              .from('users')
              .select('id, full_name')
              .inFilter('id', missingUserIds);
          for (final user in List<Map<String, dynamic>>.from(joinedUsers)) {
            userNamesById[user['id'].toString()] = (user['full_name'] ?? '')
                .toString();
          }
        }

        for (final raw in serviceRows) {
          final claimId = _noticeKey({'id': raw['claim_id']});
          if (claimId.isEmpty) continue;
          servicesByNotice.putIfAbsent(claimId, () => []).add(raw);
        }

        for (final entry in servicesByNotice.entries) {
          entry.value.sort((a, b) {
            final aDate = DateTime.tryParse('${a['time_service'] ?? ''}');
            final bDate = DateTime.tryParse('${b['time_service'] ?? ''}');
            if (aDate == null && bDate == null) return 0;
            if (aDate == null) return 1;
            if (bDate == null) return -1;
            return aDate.compareTo(bDate);
          });
        }
      }

      if (!mounted) return;
      setState(() {
        _notices = notices;
        _servicesByNotice = servicesByNotice;
        _userNamesById = userNamesById;
        _loading = false;
      });

      for (final n in notices) {}
      servicesByNotice.forEach((key, services) {
        for (final s in services) {}
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Failed to load service tracker data: $e';
      });
    }
  }

  // Always return claim id as a string for correct matching
  String _noticeKey(Map<String, dynamic> notice) =>
      notice['id']?.toString() ?? '';

  String _formatDateValue(dynamic value, {String pattern = 'MMM d, yyyy'}) {
    if (value == null) return 'N/A';
    final date = value is DateTime ? value : DateTime.tryParse('$value');
    if (date == null) return '$value';
    return DateFormat(pattern).format(date);
  }

  String _formatServiceSchedule(dynamic value) {
    if (value == null) return 'Schedule TBD';
    final date = value is DateTime ? value : DateTime.tryParse('$value');
    if (date == null) return '$value';
    return DateFormat('MMM d, yyyy • h:mm a').format(date);
  }

  String _serviceRequiredLabel(dynamic value) {
    final text = (value ?? '').toString().trim();
    if (text.isEmpty) return 'Flexible';
    if (text.toLowerCase() == 'all') return 'All members';
    return '$text person${text == '1' ? '' : 's'}';
  }

  bool _serviceAllowsJoin(Map<String, dynamic> service) {
    final text = (service['required'] ?? '').toString().trim().toLowerCase();
    return text.isNotEmpty && text != 'all';
  }

  bool _serviceJoinWindowOpen(Map<String, dynamic> service) {
    final endValue = service['end_time_service'];
    if (endValue == null) return true;

    final endTime = endValue is DateTime
        ? endValue.toLocal()
        : DateTime.tryParse('$endValue')?.toLocal();
    if (endTime == null) return true;

    return !DateTime.now().isAfter(endTime);
  }

  bool _serviceEndDateHasPassed(Map<String, dynamic> service) {
    final endValue = service['end_time_service'];
    final endTime = endValue is DateTime
        ? endValue.toLocal()
        : DateTime.tryParse('$endValue')?.toLocal();
    if (endTime == null) return false;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final endDate = DateTime(endTime.year, endTime.month, endTime.day);
    return endDate.isBefore(today);
  }

  bool _serviceIsRemovable(Map<String, dynamic> service) {
    return !_serviceEndDateHasPassed(service) &&
        _wasServiceCreatedWithinRemovalWindow(service['created_at']);
  }

  List<Map<String, String>> _joinedMembers(Map<String, dynamic> service) {
    return _joinedMembersFromValue(service['joined_members']);
  }

  List<Map<String, String>> _joinedMembersFromValue(dynamic raw) {
    dynamic decoded = raw;
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        decoded = jsonDecode(raw);
      } catch (_) {
        return const [];
      }
    }

    if (decoded is! List) return const [];

    return decoded
        .whereType<dynamic>()
        .map<Map<String, String>?>((entry) {
          if (entry is Map) {
            final userId = (entry['user_id'] ?? '').toString().trim();
            final fullName = _resolveJoinedMemberName(
              userId,
              (entry['full_name'] ?? '').toString().trim(),
            );
            if (userId.isEmpty && fullName.isEmpty) return null;
            return {'user_id': userId, 'full_name': fullName};
          }
          final value = entry.toString().trim();
          if (value.isEmpty) return null;
          if (_looksLikeUserId(value)) {
            return {
              'user_id': value,
              'full_name': _resolveJoinedMemberName(value, ''),
            };
          }
          return {'user_id': '', 'full_name': value};
        })
        .whereType<Map<String, String>>()
        .toList();
  }

  String _resolveJoinedMemberName(String userId, String fallbackName) {
    if (fallbackName.isNotEmpty) return fallbackName;
    return _userNamesById[userId]?.trim() ?? '';
  }

  bool _looksLikeUserId(String value) {
    return RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
    ).hasMatch(value);
  }

  bool _isCurrentUserJoined(Map<String, dynamic> service) {
    final currentUserId = _currentUserId;
    if (currentUserId == null || currentUserId.isEmpty) return false;
    return _joinedMembers(
      service,
    ).any((member) => member['user_id'] == currentUserId);
  }

  String _joinedMembersLabel(Map<String, dynamic> service) {
    final names = _joinedMembers(service)
        .map((member) => (member['full_name'] ?? '').trim())
        .where((name) => name.isNotEmpty)
        .toList();
    if (names.isEmpty) return 'None yet';
    return names.join(', ');
  }

  Future<void> _toggleJoinService(Map<String, dynamic> service) async {
    final currentUserId = _currentUserId;
    if (currentUserId == null || currentUserId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please sign in again to join a service.'),
        ),
      );
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    final joinedMembers = _joinedMembers(service);
    final alreadyJoined = joinedMembers.any(
      (member) => member['user_id'] == currentUserId,
    );

    final updatedMembers = alreadyJoined
        ? joinedMembers
              .where((member) => member['user_id'] != currentUserId)
              .map((member) => (member['user_id'] ?? '').trim())
              .where((userId) => userId.isNotEmpty)
              .toList()
        : [
            ...joinedMembers
                .map((member) => (member['user_id'] ?? '').trim())
                .where((userId) => userId.isNotEmpty),
            currentUserId,
          ];

    try {
      await Supabase.instance.client
          .from('service_checklist')
          .update({'joined_members': updatedMembers})
          .eq('id', int.parse(service['id'].toString()));

      await _fetchData();
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            alreadyJoined ? 'You left the service.' : 'You joined the service.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Failed to update service join: $e')),
      );
    }
  }

  List<Map<String, dynamic>> get _visibleNotices {
    final query = _searchQuery.trim().toLowerCase();
    if (query.isEmpty) return _notices;

    return _notices.where((notice) {
      final noticeId = _noticeKey(notice);
      final services = _servicesByNotice[noticeId] ?? const [];
      final noticeName = (notice['name'] ?? '').toString().toLowerCase();
      final barangay = (notice['barangay'] ?? '').toString().toLowerCase();
      final serviceNames = services
          .map(
            (service) =>
                (service['service_name'] ?? '').toString().toLowerCase(),
          )
          .join(' ');
      return noticeName.contains(query) ||
          barangay.contains(query) ||
          serviceNames.contains(query);
    }).toList();
  }

  int get _totalServices {
    return _servicesByNotice.values.fold<int>(
      0,
      (sum, items) => sum + items.length,
    );
  }

  int get _scheduledToday {
    final now = DateTime.now();
    return _servicesByNotice.values.expand((items) => items).where((service) {
      final scheduled = DateTime.tryParse(
        '${service['time_service'] ?? ''}',
      )?.toLocal();
      if (scheduled == null) return false;
      return scheduled.year == now.year &&
          scheduled.month == now.month &&
          scheduled.day == now.day;
    }).length;
  }

  int get _noticesWithServices {
    return _notices.where((notice) {
      final noticeId = _noticeKey(notice);
      return (_servicesByNotice[noticeId] ?? const []).isNotEmpty;
    }).length;
  }

  Future<void> _removeService(Map<String, dynamic> service) async {
    final messenger = ScaffoldMessenger.of(context);
    if (_serviceEndDateHasPassed(service)) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Completed services cannot be removed.')),
      );
      return;
    }
    if (!_wasServiceCreatedWithinRemovalWindow(service['created_at'])) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Services can only be removed within 30 minutes after being added.',
          ),
        ),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove service?'),
        content: Text(
          'Remove ${service['service_name'] ?? 'this service'} from the tracker?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      final response = await Supabase.instance.client
          .from('service_checklist')
          .update({'is_removed': true})
          .eq('id', int.parse(service['id'].toString()))
          .gte(
            'created_at',
            DateTime.now()
                .toUtc()
                .subtract(_serviceRemovalWindow)
                .toIso8601String(),
          )
          .select('id');
      if (response.isEmpty) {
        if (!mounted) return;
        messenger.showSnackBar(
          const SnackBar(
            content: Text(
              'Services can only be removed within 30 minutes after being added.',
            ),
          ),
        );
        await _fetchData();
        return;
      }
      await _fetchData();
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Failed to remove service: $e')),
      );
    }
  }

  void _showAddServiceDialog(Map<String, dynamic> notice) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AddServiceDialog(
        deathNotice: notice,
        dayungUnitId: widget.dayungUnitId,
        onServiceAdded: _fetchData,
      ),
    );
  }

  void _openActiveMembersPage() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ActiveMembersPage(dayungUnitId: widget.dayungUnitId),
      ),
    );
  }

  Widget _buildMetaChip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kBorderColor.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: kPrimary),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: kText,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildServiceTile(Map<String, dynamic> service) {
    final notes = (service['notes'] ?? '').toString().trim();
    final canRemove = _serviceIsRemovable(service);
    final canJoin =
        widget.allowJoin &&
        _serviceAllowsJoin(service) &&
        _serviceJoinWindowOpen(service);
    final joinedLabel = _joinedMembersLabel(service);
    final isJoined = _isCurrentUserJoined(service);

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: kBorderColor.withValues(alpha: 0.8)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFDBEAFE),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.event_available_rounded, color: kPrimary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  (service['service_name'] ?? 'Service').toString(),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: kText,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _formatServiceSchedule(service['time_service']),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: kPrimaryDark,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Required: ${_serviceRequiredLabel(service['required'])}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: kSubText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (_serviceAllowsJoin(service)) ...[
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Joined:',
                        style: TextStyle(
                          fontSize: 12,
                          color: kSubText,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          joinedLabel,
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontSize: 12,
                            color: kPrimaryDark,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (canJoin) ...[
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () => _toggleJoinService(service),
                      icon: Icon(
                        isJoined
                            ? Icons.person_remove_alt_1_rounded
                            : Icons.volunteer_activism_rounded,
                        size: 18,
                      ),
                      label: Text(isJoined ? 'Leave Service' : 'Join Service'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: isJoined ? kDanger : kPrimary,
                        side: BorderSide(
                          color: isJoined ? kDanger : kPrimaryLight,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
                // Progress/track display for start_time_service and end_time_service
                if (service['start_time_service'] != null ||
                    service['end_time_service'] != null) ...[
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      _buildScheduleMeta(
                        icon: Icons.play_arrow_rounded,
                        label:
                            'Start: ${_formatServiceSchedule(service['start_time_service'])}',
                        color: kPrimaryDark,
                      ),
                      if (service['end_time_service'] != null)
                        _buildScheduleMeta(
                          icon: Icons.flag_rounded,
                          label:
                              'End: ${_formatServiceSchedule(service['end_time_service'])}',
                          color: kAccentDark,
                        ),
                    ],
                  ),
                ],
                if (notes.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    notes,
                    style: const TextStyle(fontSize: 13, color: kSubText),
                  ),
                ],
              ],
            ),
          ),
          if (widget.allowManage)
            IconButton(
              tooltip: canRemove
                  ? 'Remove service'
                  : _serviceEndDateHasPassed(service)
                  ? 'Completed services cannot be removed'
                  : 'Services can only be removed within 30 minutes after being added',
              onPressed: canRemove ? () => _removeService(service) : null,
              icon: const Icon(Icons.delete_outline_rounded, color: kDanger),
            ),
        ],
      ),
    );
  }

  Widget _buildScheduleMeta({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            softWrap: true,
            style: TextStyle(
              fontSize: 12,
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  Widget _overviewStat({
    required IconData icon,
    required String label,
    required String value,
    required Color tone,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tone.withValues(alpha: 0.14)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: tone, size: 16),
          const SizedBox(width: 8),
          Text(
            value,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w900,
              color: kText,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: kSubText,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbarCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: kBorderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _overviewStat(
                icon: Icons.feed_rounded,
                label: 'Notices',
                value: '${_notices.length}',
                tone: kPrimary,
              ),
              _overviewStat(
                icon: Icons.event_available_rounded,
                label: 'Services',
                value: '$_totalServices',
                tone: kAccentDark,
              ),
              _overviewStat(
                icon: Icons.today_rounded,
                label: 'Today',
                value: '$_scheduledToday',
                tone: const Color(0xFFF59E0B),
              ),
              /*
              OutlinedButton.icon(
                onPressed: _openActiveMembersPage,
                icon: const Icon(Icons.groups_rounded, size: 17),
                label: const Text('Active Members'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: kPrimary,
                  side: const BorderSide(color: kPrimary),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              */
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            decoration: InputDecoration(
              hintText: 'Search...',
              prefixIcon: const Icon(Icons.search_rounded),
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 12,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: kBorderColor),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: kBorderColor),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: kPrimary),
              ),
            ),
            onChanged: (value) => setState(() => _searchQuery = value),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _buildSummaryChip(
                icon: Icons.checklist_rtl_rounded,
                label: '$_noticesWithServices with schedules',
              ),
              if (_searchQuery.trim().isNotEmpty)
                TextButton.icon(
                  onPressed: () => setState(() => _searchQuery = ''),
                  icon: const Icon(Icons.filter_alt_off_rounded),
                  label: const Text('Reset search'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryChip({required IconData icon, required String label}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: kPrimary),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: kPrimaryDark,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVigilLocation(Map<String, dynamic> notice) {
    final address = (notice['vigil_barangay'] ?? notice['vigil_address'] ?? '')
        .toString()
        .trim();

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFBFDBFE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.location_on_rounded, color: kPrimary, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  address.isEmpty ? 'Vigil location' : address,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                    color: kPrimaryDark,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _openVigilLocation(notice),
              icon: const Icon(Icons.map_outlined, size: 19),
              label: const Text('View Map'),
              style: OutlinedButton.styleFrom(
                foregroundColor: kPrimary,
                side: const BorderSide(color: kPrimary),
                minimumSize: const Size.fromHeight(48),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(11),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openVigilLocation(Map<String, dynamic> notice) {
    final noticeId = _noticeKey(notice);
    if (noticeId.isEmpty) return;

    DeathNoticeDetail.showVigilDetails(
      context: context,
      noticeId: noticeId,
      dayungUnitId: widget.dayungUnitId,
      name: (notice['display_name'] ?? 'Vigil Details').toString(),
      date: notice['date_of_death']?.toString(),
      birthDate: notice['dob']?.toString(),
      latitude: _toDouble(notice['vigil_latitude']),
      longitude: _toDouble(notice['vigil_longitude']),
      barangay: (notice['vigil_barangay'] ?? notice['vigil_address'])
          ?.toString(),
    );
  }

  double? _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse('$value');
  }

  Widget _buildErrorState() {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF7ED),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFFED7AA)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.error_outline_rounded, color: Color(0xFFB45309)),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Could not load service tracker',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: kText,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                _error ?? 'Unknown error',
                style: const TextStyle(
                  color: kSubText,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _fetchData,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Retry fetch'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String message,
    Widget? action,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 24),
      child: Center(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Icon(icon, size: 42, color: kPrimary),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: kText,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, color: kSubText),
            ),
            if (action != null) ...[const SizedBox(height: 16), action],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visibleNotices = _visibleNotices;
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
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(
                      Icons.arrow_back_rounded,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.title,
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
            _loading
                ? const Expanded(
                    child: DayungPageSkeleton(
                      layout: DayungSkeletonLayout.list,
                      padding: EdgeInsets.all(16),
                    ),
                  )
                : _error != null
                ? Expanded(child: _buildErrorState())
                : Expanded(
                    child: RefreshIndicator(
                      onRefresh: _fetchData,
                      child: _notices.isEmpty
                          ? ListView(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                16,
                                16,
                                24,
                              ),
                              children: [
                                _buildToolbarCard(),
                                _buildEmptyState(
                                  icon: Icons.playlist_add_check_circle_rounded,
                                  title: 'No tracked services yet',
                                  message: widget.allowManage
                                      ? 'Recent death notices will appear here so you can schedule services and assign participation.'
                                      : 'Death notices linked to your payments, plus your own member claim, appear here.',
                                ),
                              ],
                            )
                          : visibleNotices.isEmpty
                          ? ListView(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                16,
                                16,
                                24,
                              ),
                              children: [
                                _buildToolbarCard(),
                                _buildEmptyState(
                                  icon: Icons.search_off_rounded,
                                  title: 'No matching notices found',
                                  message:
                                      'Try a different search keyword or clear the current filter.',
                                  action: OutlinedButton.icon(
                                    onPressed: () =>
                                        setState(() => _searchQuery = ''),
                                    icon: const Icon(
                                      Icons.filter_alt_off_rounded,
                                    ),
                                    label: const Text('Reset search'),
                                  ),
                                ),
                              ],
                            )
                          : ListView(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                16,
                                16,
                                24,
                              ),
                              children: [
                                _buildToolbarCard(),
                                LayoutBuilder(
                                  builder: (context, constraints) {
                                    if (constraints.maxWidth < 720) {
                                      return _noticeMobileRows(visibleNotices);
                                    }
                                    return RecordDataTable(
                                      modernStyle: true,
                                      minWidth: constraints.maxWidth > 1200
                                          ? constraints.maxWidth
                                          : 1200,
                                      dataRowMinHeight: 100,
                                      dataRowMaxHeight: 240,
                                      columns: const [
                                        DataColumn(label: Text('Notice')),
                                        DataColumn(label: Text('Dates')),
                                        DataColumn(
                                          label: Text('Vigil location'),
                                        ),
                                        DataColumn(
                                          label: Text('Scheduled services'),
                                        ),
                                        DataColumn(label: Text('Actions')),
                                      ],
                                      rows: visibleNotices
                                          .map(_noticeDataRow)
                                          .toList(),
                                    );
                                  },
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

  List<Map<String, dynamic>> _servicesForNotice(Map<String, dynamic> notice) {
    return _servicesByNotice[_noticeKey(notice)] ?? [];
  }

  Widget _scheduledServices(
    Map<String, dynamic> notice, {
    required double width,
  }) {
    final services = _servicesForNotice(notice);
    if (services.isEmpty) {
      return Text(
        widget.allowManage
            ? 'No services added yet.'
            : 'No services scheduled yet.',
      );
    }
    return SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: services.map(_buildServiceTile).toList(),
      ),
    );
  }

  Widget _addServiceAction(Map<String, dynamic> notice) {
    if (!widget.allowManage) return const SizedBox.shrink();
    return FilledButton.icon(
      onPressed: () => _showAddServiceDialog(notice),
      icon: const Icon(Icons.add_rounded),
      label: const Text('Add service'),
    );
  }

  Widget _noticeMobileRows(List<Map<String, dynamic>> notices) {
    return Column(
      children: [
        for (var index = 0; index < notices.length; index++) ...[
          _noticeMobileRow(notices[index]),
          if (index < notices.length - 1)
            const Divider(height: 1, indent: 12, endIndent: 12),
        ],
      ],
    );
  }

  Widget _noticeMobileRow(Map<String, dynamic> notice) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            (notice['display_name'] ?? 'No Name').toString(),
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 16,
              color: kText,
            ),
          ),
          const SizedBox(height: 8),
          _mobileNoticeDetail(
            'Date of death',
            _formatDateValue(notice['date_of_death']),
          ),
          const SizedBox(height: 4),
          _mobileNoticeDetail(
            'Date of birth / age',
            '${_formatDateValue(notice['dob'])} · Age: ${notice['deceased_age'] ?? 'N/A'}',
          ),
          const SizedBox(height: 10),
          _buildVigilLocation(notice),
          const SizedBox(height: 12),
          const Text(
            'Scheduled services',
            style: TextStyle(fontWeight: FontWeight.w700, color: kText),
          ),
          _scheduledServices(notice, width: double.infinity),
          if (widget.allowManage) ...[
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, child: _addServiceAction(notice)),
          ],
        ],
      ),
    );
  }

  Widget _mobileNoticeDetail(String label, String value) {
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
          child: Text(value, style: const TextStyle(color: kText)),
        ),
      ],
    );
  }

  DataRow _noticeDataRow(Map<String, dynamic> notice) {
    return DataRow(
      cells: [
        DataCell(Text((notice['display_name'] ?? 'No Name').toString())),
        DataCell(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('DOD: ${_formatDateValue(notice['date_of_death'])}'),
              Text(
                'DOB: ${_formatDateValue(notice['dob'])} · Age: ${notice['deceased_age'] ?? 'N/A'}',
              ),
            ],
          ),
        ),
        DataCell(_buildVigilLocation(notice)),
        DataCell(_scheduledServices(notice, width: 520)),
        DataCell(_addServiceAction(notice)),
      ],
    );
  }
}
