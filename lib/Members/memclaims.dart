import 'package:capstone_app/pages/submit_claim.dart'
    hide kNeutralText, kPrimaryDark, kPrimary;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:capstone_app/providers/claim_tracking_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' as r;
import 'package:capstone_app/ui/loading/page_skeleton.dart';
import 'package:capstone_app/utils/theme_surface.dart';
import 'package:capstone_app/widgets/record_data_table.dart';
import 'package:capstone_app/shared/claim_vigil_location_card.dart';

// Collor palette
const double kCardRadius = 18;
const kBg = Color(0xFFFAFAF7);
const kText = Color(0xFF1F2937);
const kSubText = Color(0xFF6B7280);
const kAccent = Color(0xFF3B82F6);
const kPrimary = Color(0xFF3B82F6);
const kPrimaryDark = Color(0xFF1E40AF);
const kWarn = Color(0xFFF59E0B);
const kDanger = Color(0xFFEF4444);
const kNeutralText = Color(0xFF1F2937);
const kSubtleText = Color(0xFF6B7280);

class MembersClaimsPage extends StatefulWidget {
  final int dayungUnitId;
  const MembersClaimsPage({
    super.key,
    required this.dayungUnitId,
    this.onNavBarVisible,
  });

  final ValueChanged<bool>? onNavBarVisible;

  @override
  State<MembersClaimsPage> createState() => _MembersClaimsPageState();
}

class _MembersClaimsPageState extends State<MembersClaimsPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  RealtimeChannel? _notifChannel;
  bool _submittingModalOpen = false;
  bool _bottomRefreshing = false;
  bool _navBarVisible = true;
  bool _loadingClaims = true;
  bool _hasLoadedClaims = false;

  // ignore: unused_field
  List<Map<String, dynamic>> _allClaims = [];
  List<Map<String, dynamic>> _pending = [];
  List<Map<String, dynamic>> _history = [];

  String _search = '';
  final _searchCtrl = TextEditingController();

  void _safeSetState(VoidCallback fn) {
    if (!mounted) return;
    setState(fn);
  }

  @override
  void initState() {
    super.initState();
    _subscribeToNotifications();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onNavBarVisible?.call(true);
    });

    _tabController =
        TabController(length: 3, vsync: this) // CHANGED: 2 -> 3
          ..addListener(() {
            if (_tabController.indexIsChanging) return;
            _fetchClaims();
          });

    _init();
  }

  @override
  void dispose() {
    _notifChannel?.unsubscribe();
    _notifChannel = null;

    widget.onNavBarVisible?.call(true);
    _tabController.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _subscribeToNotifications() {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) return;

    _notifChannel = Supabase.instance.client.channel(
      'member_claims_notifications_$userId',
    );

    _notifChannel!.onPostgresChanges(
      event: PostgresChangeEvent.insert,
      schema: 'public',
      table: 'notifications',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'recipient_id',
        value: userId,
      ),
      callback: (payload) {
        if (!mounted) return;
        final newNotif = payload.newRecord as Map<String, dynamic>?;
        if (newNotif != null) {
          _showNotificationModal(
            newNotif['title'] ?? 'Notification',
            newNotif['body'] ?? '',
          );
        }
      },
    );

    _notifChannel!.subscribe();
  }

  void _showNotificationModal(String title, String body) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _init() async {
    // await _loadDayungUnit();
    await _fetchClaims();
  }

  Future<void> _refresh() async {
    // await _loadDayungUnit();
    await _fetchClaims();
  }

  Future<void> _triggerBottomRefresh() async {
    if (_bottomRefreshing) return;
    _bottomRefreshing = true;
    try {
      await _refresh();
    } finally {
      _bottomRefreshing = false;
    }
  }

  // Future<void> _loadDayungUnit() async {
  //   final prefs = await SharedPreferences.getInstance();
  //   final unitJson = prefs.getString('selectedDayungUnit');
  //   if (unitJson != null) {
  //     try {
  //       final map = Map<String, dynamic>.from(jsonDecode(unitJson));
  //       _safeSetState(() {
  //         _dayungId = map['id'] is int
  //             ? map['id'] as int
  //             : int.tryParse('${map['id']}');
  //         _dayungName = (map['name'] ?? 'Dayung').toString();
  //         _barangay = map['barangay'];
  //         _city = map['city'];
  //       });
  //       await _fetchUnreadNotifCount();
  //     } catch (_) {
  //       _safeSetState(() {
  //         _dayungId = null;
  //         _unreadNotifCount = 0;
  //       });
  //     }
  //   } else {
  //     _safeSetState(() {
  //       _dayungId = null;
  //       _unreadNotifCount = 0;
  //     });
  //   }
  // }

  Future<Map<String, dynamic>> getDeceasedInfo(
    Map<String, dynamic> claim,
  ) async {
    final sb = Supabase.instance.client;
    // Prefer the date stored on the claim
    final claimDod = (claim['date_of_death'] ?? '').toString();

    if (claim['beneficiary_id'] != null) {
      final b = await sb
          .from('beneficiaries')
          .select('full_name, dob')
          .eq('id', claim['beneficiary_id'])
          .maybeSingle();
      return {
        'name': b?['full_name'] ?? 'Beneficiary',
        'dob': b?['dob'] ?? '', // <--- DOB
        'date_of_death': claimDod, // <--- DOD from claim
        'type': 'beneficiary',
      };
    } else {
      final u = await sb
          .from('users')
          .select('full_name, date_of_death, dob')
          .eq('id', claim['user_id'])
          .maybeSingle();
      return {
        'name': u?['full_name'] ?? 'Member',
        'dob': u?['dob'] ?? '', // optional for member
        'date_of_death': claimDod.isNotEmpty
            ? claimDod
            : (u?['date_of_death'] ?? ''),
        'type': 'member',
      };
    }
  }

  // Helper to compute age
  int? _computeAge(String? birthIso, String? deathIso) {
    if (birthIso == null ||
        birthIso.isEmpty ||
        deathIso == null ||
        deathIso.isEmpty) {
      return null;
    }
    final b =
        DateTime.tryParse(birthIso) ??
        DateTime.tryParse('${birthIso}T00:00:00');
    final d =
        DateTime.tryParse(deathIso) ??
        DateTime.tryParse('${deathIso}T00:00:00');
    if (b == null || d == null) return null;
    int age = d.year - b.year;
    final hadBirthday =
        (d.month > b.month) || (d.month == b.month && d.day >= b.day);
    return hadBirthday ? age : age - 1;
  }

  Future<void> _fetchClaims() async {
    if (!_hasLoadedClaims) {
      _safeSetState(() => _loadingClaims = true);
    }
    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) {
        _safeSetState(() {
          _allClaims = [];
          _pending = [];
          _history = [];
        });
        return;
      }

      final data = await Supabase.instance.client
          .from('claims')
          .select(
            'id, title, description, status, date_submitted, dayung_unit_id, user_id, beneficiary_id, death_certificate_url, date_of_death, claimedmoney, vigil_address, vigil_barangay, vigil_latitude, vigil_longitude',
          )
          .eq('user_id', user.id)
          .eq('dayung_unit_id', widget.dayungUnitId)
          .order('date_submitted', ascending: false);

      final claims = List<Map<String, dynamic>>.from(data).map((c) {
        final map = Map<String, dynamic>.from(c);

        // Treat as claimed if approved + claimedmoney truthy
        final rawStatus = (map['status'] ?? '').toString();
        final claimedMoneyVal = map['claimedmoney'];

        final claimedMoneyYes = (() {
          if (claimedMoneyVal == null) return false;
          if (claimedMoneyVal is bool) return claimedMoneyVal;
          if (claimedMoneyVal is num) return claimedMoneyVal != 0;
          final s = claimedMoneyVal.toString().toLowerCase();
          return s == 'yes' || s == 'true' || s == '1';
        })();

        if (rawStatus.toLowerCase() == 'approved' && claimedMoneyYes) {
          map['status'] = 'claimed';
        }

        return map;
      }).toList();

      final pending = claims
          .where(
            (c) => (c['status'] ?? '').toString().toLowerCase() == 'pending',
          )
          .toList();
      final history = claims
          .where(
            (c) => (c['status'] ?? '').toString().toLowerCase() != 'pending',
          )
          .toList();

      _safeSetState(() {
        _allClaims = claims;
        _pending = pending;
        _history = history;
      });
    } catch (_) {
      _safeSetState(() {
        _allClaims = [];
        _pending = [];
        _history = [];
      });
    } finally {
      _hasLoadedClaims = true;
      _safeSetState(() => _loadingClaims = false);
    }
  }

  // ...existing code...
  String _displayStatus(String s) {
    // f(extended)
    final low = s.toLowerCase();
    if (low == 'approved') return 'Approved';
    if (low == 'claimed') return 'Claimed';
    if (low == 'rejected') return 'Rejected';
    if (low == 'pending') return 'Pending';
    return s.isNotEmpty ? s[0].toUpperCase() + s.substring(1) : s;
  }

  Color _statusColor(String status) {
    final colors = Theme.of(context).colorScheme;
    final low = status.toLowerCase();
    if (low == 'approved' || low == 'claimed') return colors.primary;
    if (low == 'rejected') return colors.error;
    if (low == 'pending') return kWarn;
    return colors.onSurfaceVariant;
  }

  IconData _statusIcon(String status) {
    final low = status.toLowerCase();
    if (low == 'approved' || low == 'claimed') return Icons.check_circle;
    if (low == 'rejected') return Icons.cancel;
    if (low == 'pending') return Icons.pending;
    return Icons.info;
  }

  String _formatDate(dynamic date) {
    if (date == null) return 'N/A';
    final dt = DateTime.tryParse(date.toString());
    if (dt == null) return date.toString();
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  Color trackingStepColor(String status, int currentIndex, int stepIndex) {
    if (stepIndex < currentIndex) return kAccent;
    if (stepIndex == currentIndex) {
      final low = status.toLowerCase();
      if (low == 'pending') return kWarn;
      if (low == 'approved' || low == 'claimed') return kAccent;
      if (low == 'rejected') return kDanger;
    }
    return kSubtleText.withValues(alpha: .3);
  }

  IconData trackingStepIcon(String status, int currentIndex, int stepIndex) {
    if (stepIndex < currentIndex) return Icons.check_circle;
    if (stepIndex == currentIndex) return Icons.radio_button_checked;
    return Icons.radio_button_unchecked;
  }

  List<Map<String, dynamic>> _filteredList(bool ongoing) {
    final base = ongoing ? _pending : _history;
    final q = _search.trim().toLowerCase();
    final filtered = q.isEmpty
        ? List<Map<String, dynamic>>.from(base)
        : base.where((c) {
            final title = (c['title'] ?? '').toString().toLowerCase();
            final id = (c['id'] ?? '').toString().toLowerCase();
            final status = (c['status'] ?? '').toString().toLowerCase();
            final desc = (c['description'] ?? '').toString().toLowerCase();
            return title.contains(q) ||
                id.contains(q) ||
                status.contains(q) ||
                desc.contains(q);
          }).toList();

    filtered.sort((a, b) {
      final ad = DateTime.tryParse('${a['date_submitted']}');
      final bd = DateTime.tryParse('${b['date_submitted']}');
      if (ad == null && bd == null) return 0;
      if (ad == null) return 1;
      if (bd == null) return -1;
      return bd.compareTo(ad); // newest first
    });
    return filtered;
  }

  List<Map<String, dynamic>> _filteredTrackingList() {
    final q = _search.trim().toLowerCase();
    final filtered = q.isEmpty
        ? List<Map<String, dynamic>>.from(_allClaims)
        : _allClaims.where((c) {
            final title = (c['title'] ?? '').toString().toLowerCase();
            final id = (c['id'] ?? '').toString().toLowerCase();
            final status = (c['status'] ?? '').toString().toLowerCase();
            final desc = (c['description'] ?? '').toString().toLowerCase();
            return title.contains(q) ||
                id.contains(q) ||
                status.contains(q) ||
                desc.contains(q);
          }).toList();

    filtered.sort((a, b) {
      final ad = DateTime.tryParse('${a['date_submitted']}');
      final bd = DateTime.tryParse('${b['date_submitted']}');
      if (ad == null && bd == null) return 0;
      if (ad == null) return 1;
      if (bd == null) return -1;
      return bd.compareTo(ad);
    });
    return filtered;
  }

  void _openSubmitSheet() async {
    if (_submittingModalOpen) return;
    // Ensure we have the latest selected unit before opening the form
    // await _loadDayungUnit();

    _submittingModalOpen = true;
    final result = await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (_) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SubmitClaimForm(dayungUnitId: widget.dayungUnitId),
      ),
    );
    _submittingModalOpen = false;
    if (result == true) {
      await _fetchClaims();
    }
  }

  void _openDetail(Map<String, dynamic> claim) async {
    final status = (claim['status'] ?? '').toString();
    final color = _statusColor(status);

    final deceasedInfo = await getDeceasedInfo(claim);
    final deceasedName = deceasedInfo['name'] ?? '';
    final deceasedDob = deceasedInfo['dob'] ?? '';
    final deceasedDod = deceasedInfo['date_of_death'] ?? '';
    final deceasedType = deceasedInfo['type'] ?? '';
    final deceasedAge = _computeAge(deceasedDob, deceasedDod);
    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      builder: (ctx) {
        return r.Consumer(
          builder: (ctx, ref, child) {
            final tracking = ref.watch(claimTrackingProvider(status));

            Widget trackingSection() {
              if (tracking.rejected) {
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: kDanger.withValues(alpha: .08),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: kDanger.withValues(alpha: .4)),
                  ),
                  child: Row(
                    children: const [
                      Icon(Icons.cancel, color: kDanger, size: 20),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'This claim was rejected.',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontFamily: 'OpenSans',
                            fontWeight: FontWeight.w600,
                            color: kDanger,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Tracking Status',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'Montserrat',
                      color: kNeutralText,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      for (int i = 0; i < tracking.steps.length; i++) ...[
                        Expanded(
                          child: Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: trackingStepColor(
                                    status,
                                    tracking.currentIndex,
                                    i,
                                  ).withValues(alpha: .12),
                                  borderRadius: BorderRadius.circular(40),
                                  border: Border.all(
                                    color: trackingStepColor(
                                      status,
                                      tracking.currentIndex,
                                      i,
                                    ).withValues(alpha: .5),
                                    width: 1,
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      trackingStepIcon(
                                        status,
                                        tracking.currentIndex,
                                        i,
                                      ),
                                      size: 16,
                                      color: trackingStepColor(
                                        status,
                                        tracking.currentIndex,
                                        i,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        tracking.steps[i],
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          fontFamily: 'Montserrat',
                                          color: trackingStepColor(
                                            status,
                                            tracking.currentIndex,
                                            i,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (i < tracking.steps.length - 1)
                                Container(
                                  height: 4,
                                  margin: const EdgeInsets.only(top: 6),
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        trackingStepColor(
                                          status,
                                          tracking.currentIndex,
                                          i,
                                        ),
                                        trackingStepColor(
                                          status,
                                          tracking.currentIndex,
                                          i + 1,
                                        ),
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (i < tracking.steps.length - 1)
                          const SizedBox(width: 8),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  if (tracking.helperText.isNotEmpty)
                    Text(
                      tracking.helperText,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontFamily: 'OpenSans',
                        fontWeight: FontWeight.w600,
                        color: status.toLowerCase() == 'pending'
                            ? kWarn.withValues(alpha: .9)
                            : kAccent,
                      ),
                    ),
                ],
              );
            }

            return Padding(
              padding: const EdgeInsets.all(24),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: .12),
                            borderRadius: BorderRadius.circular(40),
                          ),
                          child: Row(
                            children: [
                              Icon(_statusIcon(status), size: 16, color: color),
                              const SizedBox(width: 6),
                              Text(
                                _displayStatus(status),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  fontFamily: 'Montserrat',
                                  color: color,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        // Show only short claim ID (first 6 chars) or remove if you want
                        Text(
                          '',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            fontFamily: 'OpenSans',
                            color: kSubtleText.withValues(alpha: .8),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      (claim['title'] ?? 'Untitled').toString(),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        fontFamily: 'Montserrat',
                        height: 1.15,
                        color: kNeutralText,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const Icon(
                          Icons.access_time,
                          size: 16,
                          color: kSubtleText,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _formatDate(claim['date_submitted']),
                          style: const TextStyle(
                            fontSize: 13,
                            fontFamily: 'OpenSans',
                            fontWeight: FontWeight.w600,
                            color: kSubtleText,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    // Deceased details section
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: kBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: kAccent.withValues(alpha: .12),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            deceasedType == 'beneficiary'
                                ? 'Beneficiary Details'
                                : 'Member Details',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              fontFamily: 'Montserrat',
                              color: kAccent,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Icon(Icons.person, color: kAccent, size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  deceasedName,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    fontFamily: 'OpenSans',
                                    color: kText,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Icon(Icons.cake, color: kSubText, size: 16),
                              const SizedBox(width: 8),
                              Text(
                                deceasedDob.isNotEmpty
                                    ? 'Born: ${_formatDate(deceasedDob)}'
                                    : 'Born: N/A',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontFamily: 'OpenSans',
                                  color: kSubText,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Icon(Icons.event, color: kDanger, size: 16),
                              const SizedBox(width: 8),
                              Text(
                                deceasedDod.isNotEmpty
                                    ? 'Died: ${_formatDate(deceasedDod)}'
                                    : 'Died: N/A',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontFamily: 'OpenSans',
                                  color: kDanger,
                                ),
                              ),
                            ],
                          ),
                          if (deceasedAge != null) ...[
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Icon(Icons.timeline, color: kAccent, size: 16),
                                const SizedBox(width: 8),
                                Text(
                                  'Age at death: $deceasedAge',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontFamily: 'OpenSans',
                                    color: kAccent,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    if ((claim['description'] ?? '')
                        .toString()
                        .trim()
                        .isNotEmpty)
                      Text(
                        (claim['description'] ?? '').toString(),
                        style: const TextStyle(
                          fontSize: 14.2,
                          fontFamily: 'OpenSans',
                          height: 1.32,
                        ),
                      )
                    else
                      Text(
                        'No description provided.',
                        style: TextStyle(
                          fontSize: 13.2,
                          fontFamily: 'OpenSans',
                          fontStyle: FontStyle.italic,
                          color: kSubtleText.withValues(alpha: .8),
                        ),
                      ),
                    const SizedBox(height: 18),
                    ClaimVigilLocationCard(claim: claim),
                    const SizedBox(height: 18),
                    trackingSection(),
                    const SizedBox(height: 22),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.close),
                        label: const Text(
                          'Close',
                          style: TextStyle(
                            fontFamily: 'Montserrat',
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: () => Navigator.pop(ctx),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final ongoingList = _filteredList(true);
    final historyList = _filteredList(false);
    final trackingList = _filteredTrackingList();
    final width = MediaQuery.of(context).size.width;
    final isWide = width >= 720;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      backgroundColor: dayungPageBackground(context),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1280),
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: dayungSurface(context),
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(30),
                      ),
                      boxShadow: [dayungTopShadow(context)],
                    ),
                    child: Column(
                      children: [
                        Expanded(
                          child: NestedScrollView(
                            headerSliverBuilder: (context, innerBoxIsScrolled) => [
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    isWide ? 24 : 16,
                                    18,
                                    isWide ? 24 : 16,
                                    0,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'My claims',
                                              style: theme.textTheme.titleLarge
                                                  ?.copyWith(
                                                    color: colors.onSurface,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              'Track requests and review their status.',
                                              style: theme.textTheme.bodyMedium
                                                  ?.copyWith(
                                                    color:
                                                        colors.onSurfaceVariant,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Refresh claims',
                                        onPressed: _refresh,
                                        icon: const Icon(Icons.refresh_rounded),
                                        color: colors.primary,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    isWide ? 24 : 16,
                                    18,
                                    isWide ? 24 : 16,
                                    0,
                                  ),
                                  child: _searchField(),
                                ),
                              ),
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    isWide ? 24 : 16,
                                    12,
                                    isWide ? 24 : 16,
                                    12,
                                  ),
                                  child: _buildTabShell(
                                    pendingCount: ongoingList.length,
                                    historyCount: historyList.length,
                                    trackingCount: trackingList.length,
                                  ),
                                ),
                              ),
                            ],
                            body: TabBarView(
                              controller: _tabController,
                              children: [
                                _claimListView(ongoingList, true),
                                _claimListView(historyList, false),
                                _trackingListView(trackingList),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: Padding(
        padding: EdgeInsets.only(
          bottom: isWide ? 104 : 124,
          right: isWide ? 24 : 0,
        ),
        child: FloatingActionButton.extended(
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
          elevation: 4,
          extendedPadding: const EdgeInsets.symmetric(
            horizontal: 22,
            vertical: 14,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          icon: const Icon(Icons.add_circle_outline_rounded),
          label: const Text(
            'Submit Claim',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontFamily: 'Montserrat',
            ),
          ),
          onPressed: _openSubmitSheet,
        ),
      ),
      floatingActionButtonLocation: isWide
          ? FloatingActionButtonLocation.endFloat
          : FloatingActionButtonLocation.centerFloat,
    );
  }

  Widget _buildTabShell({
    required int pendingCount,
    required int historyCount,
    required int trackingCount,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: TabBar(
        controller: _tabController,
        indicator: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: colors.shadow.withValues(alpha: 0.08),
              blurRadius: 10,
              offset: Offset(0, 4),
            ),
          ],
        ),
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        labelColor: colors.primary,
        unselectedLabelColor: colors.onSurfaceVariant,
        padding: const EdgeInsets.all(4),
        labelStyle: const TextStyle(
          fontWeight: FontWeight.w800,
          fontFamily: 'Montserrat',
          fontSize: 12,
        ),
        tabs: [
          Tab(text: 'Pending ($pendingCount)'),
          Tab(text: 'History ($historyCount)'),
          Tab(text: 'Tracking ($trackingCount)'),
        ],
      ),
    );
  }

  Widget _wrapWithRefreshAndNav(Widget scrollable) {
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.axis != Axis.vertical) return false;

        final atBottom =
            n.metrics.pixels >= n.metrics.maxScrollExtent &&
            n.metrics.maxScrollExtent > 0;

        final wantVisible = !atBottom;
        if (wantVisible != _navBarVisible) {
          _navBarVisible = wantVisible;
          widget.onNavBarVisible?.call(_navBarVisible);
        }

        if (atBottom && n is OverscrollNotification && n.overscroll > 0) {
          _triggerBottomRefresh();
        }
        return false;
      },
      child: RefreshIndicator(
        onRefresh: _refresh,
        edgeOffset: 0,
        color: kPrimary, // Material spinner color
        child: scrollable,
      ),
    );
  }

  Widget _searchField() {
    final colors = Theme.of(context).colorScheme;
    return TextField(
      controller: _searchCtrl,
      onChanged: (value) {
        setState(() => _search = value.trim().toLowerCase());
      },
      style: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        fontFamily: 'OpenSans',
      ).copyWith(color: colors.onSurface),
      decoration: InputDecoration(
        hintText: 'Search by title, description, or claim status',
        hintStyle: TextStyle(
          color: colors.onSurfaceVariant.withValues(alpha: 0.85),
          fontSize: 14,
          fontWeight: FontWeight.w600,
          fontFamily: 'OpenSans',
        ),
        prefixIcon: Icon(Icons.search_rounded, color: colors.primary),
        suffixIcon: _searchCtrl.text.isEmpty
            ? null
            : IconButton(
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() => _search = '');
                },
                icon: Icon(Icons.close_rounded, color: colors.onSurfaceVariant),
              ),
        filled: true,
        fillColor: colors.surfaceContainerLow,
        enabledBorder: OutlineInputBorder(
          borderRadius: const BorderRadius.all(Radius.circular(18)),
          borderSide: BorderSide(color: colors.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: const BorderRadius.all(Radius.circular(18)),
          borderSide: BorderSide(color: colors.primary, width: 1.6),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
      ),
    );
  }

  Widget _claimListView(List<Map<String, dynamic>> list, bool ongoing) {
    if (_loadingClaims) {
      return const DayungPageSkeleton(
        layout: DayungSkeletonLayout.list,
        padding: EdgeInsets.fromLTRB(16, 20, 16, 120),
        itemCount: 2,
      );
    }
    if (list.isEmpty) {
      return _buildEmptyState(
        icon: ongoing ? Icons.hourglass_top_rounded : Icons.history_rounded,
        title: ongoing ? 'No pending claims' : 'No claim history yet',
        message: ongoing
            ? 'Your active requests will appear here after submission.'
            : 'Completed or rejected claims will show up here.',
      );
    }

    return _wrapWithRefreshAndNav(
      ListView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
        children: [_claimsTable(list)],
      ),
    );
  }

  Widget _trackingListView(List<Map<String, dynamic>> list) {
    if (_loadingClaims) {
      return const DayungPageSkeleton(
        layout: DayungSkeletonLayout.list,
        padding: EdgeInsets.fromLTRB(16, 20, 16, 120),
        itemCount: 2,
      );
    }
    if (list.isEmpty) {
      return _buildEmptyState(
        icon: Icons.track_changes_rounded,
        title: 'No claims to track',
        message: 'Submit a claim to start tracking its progress here.',
      );
    }

    return _wrapWithRefreshAndNav(
      ListView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
        children: [_claimsTable(list)],
      ),
    );
  }

  Widget _claimsTable(List<Map<String, dynamic>> claims) {
    return RecordDataTable(
      minWidth: 900,
      headingRowHeight: 52,
      dataRowMinHeight: 60,
      dataRowMaxHeight: 88,
      columnSpacing: 20,
      columns: const [
        DataColumn(label: Text('Claim')),
        DataColumn(label: Text('Description')),
        DataColumn(label: Text('Submitted')),
        DataColumn(label: Text('Status')),
        DataColumn(label: Text('Details')),
      ],
      rows: claims.map((claim) {
        final status = (claim['status'] ?? '').toString();
        final color = _statusColor(status);
        final description = (claim['description'] ?? '').toString().trim();
        void onTap() => _openDetail(claim);
        return DataRow(
          cells: [
            DataCell(
              Text(
                (claim['title'] ?? 'Untitled').toString(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: onTap,
            ),
            DataCell(
              Text(
                description.isEmpty ? '—' : description,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: onTap,
            ),
            DataCell(Text(_formatDate(claim['date_submitted'])), onTap: onTap),
            DataCell(
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_statusIcon(status), size: 16, color: color),
                    const SizedBox(width: 6),
                    Text(
                      _displayStatus(status),
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              onTap: onTap,
            ),
            DataCell(
              Text(
                'View details',
                style: TextStyle(color: color, fontWeight: FontWeight.w700),
              ),
              onTap: onTap,
            ),
          ],
        );
      }).toList(),
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String message,
  }) {
    final colors = Theme.of(context).colorScheme;
    return _wrapWithRefreshAndNav(
      ListView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 120),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: colors.outlineVariant),
                  boxShadow: [
                    BoxShadow(
                      color: colors.shadow.withValues(alpha: 0.06),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Icon(
                        icon,
                        size: 30,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
