import 'dart:convert';

import 'package:capstone_app/Providers/dayung_provider.dart';
import 'package:capstone_app/Providers/dayung_role_provider.dart';
import 'package:capstone_app/Members/gcash_payment_page.dart'
    show GCashPaymentPage;
import 'package:capstone_app/ui/loading/page_skeleton.dart';
import 'package:capstone_app/ui/theme/branding.dart';
import 'package:capstone_app/utils/philippine_time.dart';
import 'package:capstone_app/utils/announcement_text.dart';
import 'package:capstone_app/widgets/record_data_table.dart';
import 'package:capstone_app/utils/theme_surface.dart';
import 'package:flutter/material.dart';
import 'package:capstone_app/shared/dayung_back_button.dart';
import 'package:auto_size_text/auto_size_text.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';

// Additional colors for notification-specific styling
const kPrimaryLight = Color(0xFF3B82F6);
const kAccentDark = Color(0xFF059669);
const kSuccess = Color(0xFF10B981);
const double kEdge = 16;

enum _NotificationKind {
  announcement,
  pendingPayment,
  recentDeath,
  membership,
  application,
  other,
}

const _applicationSubmittedNotificationTitle =
    'Application Submitted Successfully';

class NotificationPage extends StatefulWidget {
  final VoidCallback? onBack;
  final bool showBackButton;

  const NotificationPage({super.key, this.onBack, this.showBackButton = true});

  @override
  State<NotificationPage> createState() => _NotificationPageState();

  static Widget _emptyState({
    required BuildContext context,
    required bool isWide,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Container(
        margin: EdgeInsets.symmetric(horizontal: isWide ? 24 : 16),
        padding: EdgeInsets.all(isWide ? 32 : 24),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: colors.outlineVariant.withValues(alpha: 0.3),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: kPrimary.withValues(alpha: 0.08),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.03),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: kPrimary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(
                Icons.notifications_none_rounded,
                size: isWide ? 64 : 56,
                color: kPrimary,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'You’re all caught up',
              style: TextStyle(
                fontSize: isWide ? 22 : 20,
                fontWeight: FontWeight.w800,
                color: colors.onSurface,
                fontFamily: 'Montserrat',
                letterSpacing: 0.3,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'No new notifications at the moment.',
              style: TextStyle(
                fontSize: isWide ? 16 : 15,
                color: colors.onSurfaceVariant,
                fontFamily: 'OpenSans',
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _notificationCard({
    required BuildContext context,
    required String title,
    required String message,
    required String category,
    required String time,
    required IconData icon,
    required Color accentColor,
    required Color surfaceColor,
    required Color iconBg,
    required Color iconColor,
    required bool isWide,
    required bool isUnread,
    required VoidCallback onTap,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: '$title. $message. $time.',
      button: true,
      child: Container(
        margin: EdgeInsets.symmetric(horizontal: isWide ? 24 : 16),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(20),
            child: Ink(
              decoration: BoxDecoration(
                color: isUnread ? surfaceColor : colors.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: isUnread
                      ? accentColor.withValues(alpha: 0.35)
                      : colors.outlineVariant.withValues(alpha: 0.8),
                  width: 1.2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: accentColor.withValues(
                      alpha: isUnread ? 0.10 : 0.04,
                    ),
                    blurRadius: 14,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              padding: EdgeInsets.all(isWide ? 22 : 18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: isWide ? 56 : 52,
                    height: isWide ? 56 : 52,
                    decoration: BoxDecoration(
                      color: iconBg,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(icon, color: iconColor, size: isWide ? 30 : 28),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: iconBg,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                category,
                                style: TextStyle(
                                  fontSize: isWide ? 15 : 14,
                                  fontWeight: FontWeight.w700,
                                  color: iconColor,
                                  fontFamily: 'Montserrat',
                                ),
                              ),
                            ),
                            if (isUnread)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.errorContainer,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: colors.error.withValues(alpha: 0.2),
                                  ),
                                ),
                                child: Text(
                                  'Unread',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: colors.onErrorContainer,
                                    fontFamily: 'Montserrat',
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        AutoSizeText(
                          title,
                          style: TextStyle(
                            fontSize: isWide ? 20 : 19,
                            fontWeight: FontWeight.w800,
                            color: colors.onSurface,
                            fontFamily: 'Montserrat',
                            height: 1.25,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          message,
                          style: TextStyle(
                            fontSize: isWide ? 17 : 16,
                            height: 1.55,
                            color: colors.onSurface,
                            fontFamily: 'OpenSans',
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Icon(
                              Icons.access_time_rounded,
                              size: 18,
                              color: colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                time,
                                style: TextStyle(
                                  fontSize: 16,
                                  color: colors.onSurfaceVariant,
                                  fontFamily: 'OpenSans',
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const Icon(
                              Icons.chevron_right_rounded,
                              color: kPrimary,
                              size: 26,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NotificationPageState extends State<NotificationPage> {
  ColorScheme get colors => Theme.of(context).colorScheme;

  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _announcementLogs = [];
  String? _announcementLogWarning;
  bool _loading = true;
  bool _markingAllRead = false;
  bool _scopeInitialized = false;
  int? _currentUnitId;

  Future<void> _refreshScopedUnitId() async {
    var unitId =
        context.read<DayungUnitProvider>().currentUnitId ??
        context.read<DayungRoleProvider>().unitId;

    if (unitId == null) {
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId != null) {
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getString('selectedDayungUnitOwnerId') == userId &&
            Supabase.instance.client.auth.currentUser?.id == userId) {
          final unitJson =
              prefs.getString('selectedDayungUnitData') ??
              prefs.getString('selectedDayungUnit');
          if (unitJson != null) {
            try {
              final unit = Map<String, dynamic>.from(
                jsonDecode(unitJson) as Map,
              );
              final id = unit['id'];
              unitId = id is int ? id : int.tryParse('$id');
            } catch (_) {}
          }
        }
      }
    }

    if (!mounted) return;
    unitId =
        context.read<DayungUnitProvider>().currentUnitId ??
        context.read<DayungRoleProvider>().unitId ??
        unitId;
    if (!mounted || (_scopeInitialized && unitId == _currentUnitId)) return;

    _scopeInitialized = true;
    _currentUnitId = unitId;
    setState(() {
      _items = [];
      _announcementLogs = [];
      _announcementLogWarning = null;
    });
    _fetchAll(unitId: unitId);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    context.watch<DayungUnitProvider>();
    context.watch<DayungRoleProvider>();
    _refreshScopedUnitId();
  }

  void _showNotificationModal({
    required String title,
    required String message,
    required bool showPaymentButton,
    required int? dayungUnitId,
    required String category,
    required String time,
    required String exactDate,
    required IconData icon,
    required Color iconColor,
  }) {
    if (!mounted) return;
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= 720;

    if (isWide) {
      showDialog<void>(
        context: context,
        useRootNavigator: true,
        barrierDismissible: true,
        builder: (dialogContext) => Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 24,
          ),
          child: SizedBox(
            width: (MediaQuery.sizeOf(dialogContext).width - 48)
                .clamp(0.0, 680.0)
                .toDouble(),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.86,
              ),
              child: _buildNotificationDetailsContent(
                title: title,
                message: message,
                showPaymentButton: showPaymentButton,
                dayungUnitId: dayungUnitId,
                category: category,
                time: time,
                exactDate: exactDate,
                icon: icon,
                iconColor: iconColor,
                isWide: true,
                onClose: () =>
                    Navigator.of(dialogContext, rootNavigator: true).pop(),
              ),
            ),
          ),
        ),
      );
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.88,
          ),
          child: _buildNotificationDetailsContent(
            title: title,
            message: message,
            showPaymentButton: showPaymentButton,
            dayungUnitId: dayungUnitId,
            category: category,
            time: time,
            exactDate: exactDate,
            icon: icon,
            iconColor: iconColor,
            isWide: false,
            onClose: () =>
                Navigator.of(sheetContext, rootNavigator: true).pop(),
          ),
        ),
      ),
    );
  }

  Widget _buildNotificationDetailsContent({
    required String title,
    required String message,
    required bool showPaymentButton,
    required int? dayungUnitId,
    required String category,
    required String time,
    required String exactDate,
    required IconData icon,
    required Color iconColor,
    required bool isWide,
    required VoidCallback onClose,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colors.outlineVariant),
        boxShadow: const [
          BoxShadow(
            color: Color(0x22000000),
            blurRadius: 24,
            offset: Offset(0, 8),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: double.infinity,
            padding: EdgeInsets.fromLTRB(
              isWide ? 32 : 22,
              isWide ? 28 : 20,
              isWide ? 24 : 14,
              isWide ? 28 : 20,
            ),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [kPrimary, Color(0xFF2563EB)],
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: isWide ? 58 : 52,
                  height: isWide ? 58 : 52,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.22),
                    ),
                  ),
                  child: Icon(
                    icon,
                    color: Colors.white,
                    size: isWide ? 30 : 27,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Notification details',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.82),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'OpenSans',
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: isWide ? 23 : 19,
                          height: 1.2,
                          fontWeight: FontWeight.w800,
                          fontFamily: 'Montserrat',
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close notification details',
                  onPressed: onClose,
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white.withValues(alpha: 0.14),
                    minimumSize: const Size(48, 48),
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(isWide ? 32 : 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildTableBadge(
                    label: category,
                    color: iconColor,
                    background: iconColor.withValues(alpha: 0.09),
                    icon: icon,
                  ),
                  SizedBox(height: isWide ? 26 : 22),
                  Text(
                    'Message',
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: isWide ? 16 : 14,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'OpenSans',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: EdgeInsets.all(isWide ? 22 : 18),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: colors.outlineVariant),
                    ),
                    child: SelectableText(
                      message,
                      style: TextStyle(
                        fontSize: isWide ? 18 : 16,
                        color: colors.onSurface,
                        fontFamily: 'OpenSans',
                        fontWeight: FontWeight.w600,
                        height: 1.6,
                      ),
                    ),
                  ),
                  SizedBox(height: isWide ? 22 : 18),
                  Container(
                    width: double.infinity,
                    padding: EdgeInsets.all(isWide ? 20 : 16),
                    decoration: BoxDecoration(
                      color: dayungAccentSurface(context, kPrimary),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: kPrimary.withValues(alpha: 0.16),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.event_available_rounded,
                              size: 20,
                              color: kPrimary,
                            ),
                            SizedBox(width: 8),
                            Text(
                              'Date and time sent',
                              style: TextStyle(
                                color: kPrimary,
                                fontSize: isWide ? 16 : 15,
                                fontWeight: FontWeight.w800,
                                fontFamily: 'Montserrat',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          exactDate.isEmpty
                              ? 'Exact date unavailable'
                              : exactDate,
                          style: TextStyle(
                            color: colors.onSurface,
                            fontSize: isWide ? 18 : 17,
                            fontWeight: FontWeight.w700,
                            fontFamily: 'OpenSans',
                          ),
                        ),
                        if (time.isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Text(
                            time,
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              fontFamily: 'OpenSans',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (showPaymentButton) ...[
                    SizedBox(height: isWide ? 22 : 18),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: () {
                          onClose();
                          Navigator.of(context, rootNavigator: true).push(
                            MaterialPageRoute<void>(
                              builder: (_) => GCashPaymentPage(
                                dayungUnitId: dayungUnitId ?? _currentUnitId,
                              ),
                            ),
                          );
                        },
                        icon: const Icon(Icons.payments_rounded),
                        label: const Text('Go to GCash Payment'),
                        style: FilledButton.styleFrom(
                          backgroundColor: kPrimary,
                          foregroundColor: Colors.white,
                          padding: EdgeInsets.symmetric(
                            vertical: isWide ? 18 : 16,
                          ),
                          textStyle: TextStyle(
                            fontSize: isWide ? 16 : 15,
                            fontWeight: FontWeight.w700,
                            fontFamily: 'OpenSans',
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _markApplicationNotifSeen(int id) async {
    final sb = Supabase.instance.client;
    try {
      await sb
          .from('dayung_application_notifications')
          .update({'seen': true})
          .eq('id', id)
          .eq('seen', false);
    } catch (_) {}
  }

  Future<void> _fetchAll({int? unitId}) async {
    setState(() => _loading = true);
    final sb = Supabase.instance.client;
    final uid = sb.auth.currentUser?.id;
    final scopedUnitId = unitId ?? _currentUnitId;
    var loadStage = 'starting notification load';

    void logLoadError(Object error, StackTrace stackTrace) {
      debugPrint('[Notification] Failed during $loadStage: $error');
      if (error is PostgrestException) {
        debugPrint(
          '[Notification] PostgREST code=${error.code}, '
          'message=${error.message}, details=${error.details}, '
          'hint=${error.hint}',
        );
      }
      debugPrintStack(
        stackTrace: stackTrace,
        label: '[Notification] Stack trace',
      );
    }

    if (uid == null) {
      setState(() {
        _items = [];
        _announcementLogs = [];
        _announcementLogWarning = null;
        _loading = false;
      });
      return;
    }

    try {
      bool isPresidentForUnit = false;
      bool isSecretaryForUnit = false;
      bool isTreasurerForUnit = false;
      if (scopedUnitId != null) {
        loadStage = 'loading dayung_units';
        final unit = await sb
            .from('dayung_units')
            .select('president_id, secretary_id, treasurer_id')
            .eq('id', scopedUnitId)
            .maybeSingle();
        isPresidentForUnit = (unit?['president_id'] ?? '').toString() == uid;
        isSecretaryForUnit = (unit?['secretary_id'] ?? '').toString() == uid;
        isTreasurerForUnit = (unit?['treasurer_id'] ?? '').toString() == uid;
      }

      // 1) Personal notifications for this user across the account.
      dynamic notificationsQuery = sb
          .from('notifications')
          .select(
            'id, type, title, body, created_at, read_at, dayung_unit_id, announcement_id',
          )
          .eq('recipient_id', uid);
      notificationsQuery = scopedUnitId == null
          ? notificationsQuery.or(
              'dayung_unit_id.is.null,title.eq."$_applicationSubmittedNotificationTitle"',
            )
          : notificationsQuery.or(
              'dayung_unit_id.eq.$scopedUnitId,dayung_unit_id.is.null,title.eq."$_applicationSubmittedNotificationTitle"',
            );
      loadStage = 'loading notifications';
      final notifData = List<Map<String, dynamic>>.from(
        await notificationsQuery.order('created_at', ascending: false),
      );

      // Capture announcement_ids already present in notifications to avoid duplicates
      final announcedInNotifs = notifData
          .map((n) => n['announcement_id'])
          .where((x) => x != null)
          .cast<int>()
          .toSet();

      // 2) Direct announcements for the current unit (if any)
      List<Map<String, dynamic>> annData = const [];
      String? announcementLogWarning;
      if (scopedUnitId != null) {
        loadStage = 'loading approved application';
        final approvedApplication = await sb
            .from('applications')
            .select('approved_at')
            .eq('user_id', uid)
            .eq('dayung_unit_id', scopedUnitId)
            .eq('status', 'approved')
            .order('approved_at', ascending: false)
            .limit(1)
            .maybeSingle();
        final approvedAt = DateTime.tryParse(
          approvedApplication?['approved_at']?.toString() ?? '',
        );
        if (approvedApplication != null && approvedAt == null) {
          throw const FormatException(
            'An approved application is missing a valid approved_at date.',
          );
        }

        dynamic announcementQuery = sb
            .from('announcements')
            .select(
              'id, dayung_unit_id, title, body, category, created_by, created_at',
            )
            .eq('dayung_unit_id', scopedUnitId);
        if (approvedAt != null) {
          announcementQuery = announcementQuery.gte(
            'created_at',
            approvedAt.toUtc().toIso8601String(),
          );
        }

        dynamic ann;
        loadStage = 'loading announcements';
        try {
          ann = await announcementQuery.order('created_at', ascending: false);
        } on PostgrestException catch (error) {
          if (error.code != '42703' ||
              !error.message.contains('announcements.category')) {
            rethrow;
          }
          debugPrint(
            '[Notification] announcements.category is missing; loading legacy announcement fields.',
          );
          announcementLogWarning =
              'Announcement categories are not enabled yet. Run docs/supabase-announcement-category.sql in the Supabase SQL Editor to enable them.';
          loadStage = 'loading legacy announcement fields';
          dynamic legacyAnnouncementQuery = sb
              .from('announcements')
              .select('id, dayung_unit_id, title, body, created_by, created_at')
              .eq('dayung_unit_id', scopedUnitId);
          if (approvedAt != null) {
            legacyAnnouncementQuery = legacyAnnouncementQuery.gte(
              'created_at',
              approvedAt.toUtc().toIso8601String(),
            );
          }
          ann = await legacyAnnouncementQuery.order(
            'created_at',
            ascending: false,
          );
        }
        annData = List<Map<String, dynamic>>.from(ann);
        if (announcementLogWarning != null) {
          annData = annData
              .map(
                (announcement) => {
                  ...announcement,
                  'category': 'General Announcement',
                },
              )
              .toList();
        }
      }

      final posterIds = annData
          .map((announcement) => announcement['created_by'])
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      final posterNames = <String, String>{};
      if (posterIds.isNotEmpty) {
        loadStage = 'loading announcement poster names';
        try {
          final posters = await sb
              .from('users')
              .select('id, full_name')
              .inFilter('id', posterIds);
          for (final poster in List<Map<String, dynamic>>.from(posters)) {
            final id = poster['id']?.toString();
            final name = poster['full_name']?.toString().trim();
            if (id != null && name != null && name.isNotEmpty) {
              posterNames[id] = name;
            }
          }
        } catch (error, stackTrace) {
          logLoadError(error, stackTrace);
          debugPrint(
            '[Notification] Could not load announcement posters: $error',
          );
          announcementLogWarning ??=
              'Poster names could not be loaded. Please check your access and try again.';
        }
      }
      final announcementLogs = annData
          .map(
            (announcement) => {
              ...announcement,
              'posted_by':
                  posterNames[announcement['created_by']?.toString()] ??
                  'Name unavailable',
            },
          )
          .toList();

      // 3) Read states for announcements (per-user)
      final annIds = annData.map((a) => a['id'] as int).toList();
      Set<int> readAnn = {};
      if (annIds.isNotEmpty) {
        loadStage = 'loading announcement read states';
        final reads = await sb
            .from('announcement_reads')
            .select('announcement_id')
            .eq('user_id', uid)
            .inFilter('announcement_id', annIds);
        readAnn = (reads as List)
            .map((e) => (e as Map)['announcement_id'] as int)
            .toSet();
      }

      // 4) Map direct announcements to unified item shape, excluding those already in notifications
      final mappedAnnouncements = annData
          .where((a) => !announcedInNotifs.contains(a['id']))
          .map<Map<String, dynamic>>((a) {
            return {
              'id': a['id'],
              'type': 'announcement_direct',
              'title': a['title'],
              'body': a['body'],
              'created_at': a['created_at'],
              'read_at': null, // announcements track read via is_read
              'is_read': readAnn.contains(a['id']),
              'dayung_unit_id': a['dayung_unit_id'],
            };
          })
          .toList();

      List<Map<String, dynamic>> appNotifs = [];
      if (scopedUnitId != null) {
        dynamic query = sb
            .from('dayung_application_notifications')
            .select(
              'id, application_id, dayung_unit_id, created_at, seen, applications(name,status,user_id)',
            )
            .eq('dayung_unit_id', scopedUnitId);

        if (isSecretaryForUnit && !isPresidentForUnit) {
          query = query.eq('secretary_id', uid);
        }

        loadStage = 'loading application notifications';
        final raw = await query.order('created_at', ascending: false);
        appNotifs = List<Map<String, dynamic>>.from(raw)
            .map(
              (r) => {
                'id': r['id'],
                'type': 'application_new',
                'title': 'New Application',
                'body':
                    '${(r['applications']?['name'] ?? 'Applicant')} submitted an application that is ${(r['applications']?['status'] ?? 'pending')}.',
                'created_at': r['created_at'],
                'read_at': r['seen'] == true ? r['created_at'] : null,
                'is_read': r['seen'] == true,
                'dayung_unit_id': r['dayung_unit_id'],
                'app_notif_id': r['id'],
                'application_id': r['application_id'],
              },
            )
            .toList();
      }

      List<Map<String, dynamic>> treasurerUnitUpdates = [];
      if (scopedUnitId != null && isTreasurerForUnit) {
        loadStage = 'loading death notices';
        List<Map<String, dynamic>> deathNoticeRows = [];
        try {
          final notices = await sb
              .from('death_notices')
              .select(
                'id, name, created_at, date_of_death, unpaid_count, total_payment_amount, total_paid_amount',
              )
              .eq('dayung_unit_id', scopedUnitId)
              .order('created_at', ascending: false)
              .limit(12);
          deathNoticeRows = List<Map<String, dynamic>>.from(notices);
        } on PostgrestException catch (error, stackTrace) {
          if (error.code != '42P01') rethrow;
          debugPrint(
            '[Notification] death_notices relation is missing; '
            'skipping treasurer-specific notifications.',
          );
          logLoadError(error, stackTrace);
        }

        final recentDeathItems = deathNoticeRows.map<Map<String, dynamic>>((r) {
          final noticeId = r['id'];
          final name = (r['name'] ?? 'Death Notice').toString();
          final createdAt = r['created_at'] ?? r['date_of_death'];
          return {
            'id': 'death_notice_$noticeId',
            'type': 'recent_death_notice',
            'title': 'Recent Death Notice',
            'body': '$name was added to your unit death notice queue.',
            'created_at': createdAt,
            'read_at': createdAt,
            'is_read': true,
            'dayung_unit_id': scopedUnitId,
          };
        });

        final pendingItems = deathNoticeRows
            .where((r) {
              final unpaidCount =
                  int.tryParse('${r['unpaid_count'] ?? ''}') ?? 0;
              final totalAmount =
                  double.tryParse('${r['total_payment_amount'] ?? ''}') ?? 0;
              final paidAmount =
                  double.tryParse('${r['total_paid_amount'] ?? ''}') ?? 0;
              return unpaidCount > 0 || paidAmount < totalAmount;
            })
            .map<Map<String, dynamic>>((r) {
              final noticeId = r['id'];
              final name = (r['name'] ?? 'Death Notice').toString();
              final unpaidCount =
                  int.tryParse('${r['unpaid_count'] ?? ''}') ?? 0;
              final totalAmount =
                  double.tryParse('${r['total_payment_amount'] ?? ''}') ?? 0;
              final paidAmount =
                  double.tryParse('${r['total_paid_amount'] ?? ''}') ?? 0;
              final remainingAmount = (totalAmount - paidAmount).clamp(
                0,
                double.infinity,
              );
              return {
                'id': 'pending_collection_$noticeId',
                'type': 'pending_payment_summary',
                'title': 'Pending Payment Collection',
                'body': unpaidCount > 0
                    ? '$unpaidCount member${unpaidCount == 1 ? '' : 's'} still need to pay for $name. Remaining: PHP ${remainingAmount.toStringAsFixed(2)}.'
                    : 'Collection for $name is still incomplete. Remaining: PHP ${remainingAmount.toStringAsFixed(2)}.',
                'created_at': r['created_at'] ?? r['date_of_death'],
                'read_at': r['created_at'] ?? r['date_of_death'],
                'is_read': true,
                'dayung_unit_id': scopedUnitId,
              };
            });

        treasurerUnitUpdates = [...recentDeathItems, ...pendingItems];
      }

      // 5) Merge and sort by created_at desc
      final merged =
          <Map<String, dynamic>>[
            ...notifData,
            ...mappedAnnouncements,
            ...appNotifs,
            ...treasurerUnitUpdates,
          ]..sort((a, b) {
            final ta = DateTime.tryParse('${a['created_at']}') ?? DateTime(0);
            final tb = DateTime.tryParse('${b['created_at']}') ?? DateTime(0);
            return tb.compareTo(ta);
          });

      if (!mounted) return;
      setState(() {
        _items = merged;
        _announcementLogs = announcementLogs;
        _announcementLogWarning = announcementLogWarning;
        _loading = false;
      });
    } catch (error, stackTrace) {
      logLoadError(error, stackTrace);
      if (!mounted) return;
      setState(() {
        _items = [];
        _announcementLogs = [];
        _loading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to load notifications: $error')),
      );
    }
  }

  bool _isDirectAnnouncement(Map<String, dynamic> item) {
    return item['type'] == 'announcement_direct';
  }

  bool _isApplicationNotification(Map<String, dynamic> item) {
    return item['type'] == 'application_new';
  }

  _NotificationKind _itemKind(Map<String, dynamic> item) {
    final type = '${item['type'] ?? ''}'.toLowerCase();
    final title = '${item['title'] ?? ''}'.toLowerCase();
    final body = '${item['body'] ?? ''}'.toLowerCase();
    final hasAnnouncementLink =
        item['announcement_id'] != null || type == 'announcement_direct';

    if (type == 'application_new' || type == 'application_submitted') {
      return _NotificationKind.application;
    }
    if (hasAnnouncementLink || type == 'announcement') {
      return _NotificationKind.announcement;
    }
    if (title.contains('payment reminder') ||
        title.contains('pending payment') ||
        title.contains('payment')) {
      return _NotificationKind.pendingPayment;
    }
    if (type == 'recent_activity' ||
        title.contains('recent death') ||
        title.contains('death') ||
        body.contains('passed away') ||
        body.contains('death notice')) {
      return _NotificationKind.recentDeath;
    }
    if (type == 'membership_approved') return _NotificationKind.membership;
    return _NotificationKind.other;
  }

  bool _isUnread(Map<String, dynamic> item) {
    if (_isApplicationNotification(item) || _isDirectAnnouncement(item)) {
      return item['is_read'] != true;
    }
    return item['read_at'] == null;
  }

  String _categoryLabel(Map<String, dynamic> item) {
    switch (_itemKind(item)) {
      case _NotificationKind.announcement:
        return 'Announcement';
      case _NotificationKind.pendingPayment:
        return 'Pending Payment';
      case _NotificationKind.recentDeath:
        return 'Recent Death';
      case _NotificationKind.membership:
        return 'Membership';
      case _NotificationKind.application:
        return 'Application';
      case _NotificationKind.other:
        return 'Notification';
    }
  }

  IconData _itemIcon(Map<String, dynamic> item) {
    switch (_itemKind(item)) {
      case _NotificationKind.announcement:
        return Icons.campaign_rounded;
      case _NotificationKind.pendingPayment:
        return Icons.payments_rounded;
      case _NotificationKind.recentDeath:
        return Icons.local_florist_rounded;
      case _NotificationKind.membership:
        return Icons.verified_rounded;
      case _NotificationKind.application:
        return Icons.assignment_rounded;
      case _NotificationKind.other:
        return Icons.notifications_active_rounded;
    }
  }

  Color _itemAccent(Map<String, dynamic> item) {
    switch (_itemKind(item)) {
      case _NotificationKind.announcement:
        return kPrimary;
      case _NotificationKind.pendingPayment:
        return const Color(0xFFB45309);
      case _NotificationKind.recentDeath:
        return const Color(0xFFBE123C);
      case _NotificationKind.membership:
        return kSuccess;
      case _NotificationKind.application:
        return kAccentDark;
      case _NotificationKind.other:
        return kAccent;
    }
  }

  Color _itemSurface(Map<String, dynamic> item) {
    switch (_itemKind(item)) {
      case _NotificationKind.announcement:
        return dayungAccentSurface(context, _itemAccent(item));
      case _NotificationKind.pendingPayment:
        return dayungAccentSurface(context, _itemAccent(item));
      case _NotificationKind.recentDeath:
        return dayungAccentSurface(context, _itemAccent(item));
      case _NotificationKind.membership:
        return dayungAccentSurface(context, _itemAccent(item));
      case _NotificationKind.application:
        return dayungAccentSurface(context, _itemAccent(item));
      case _NotificationKind.other:
        return colors.surfaceContainerLow;
    }
  }

  String _itemTitle(Map<String, dynamic> item) {
    final title = cleanAnnouncementTitle(item['title']);
    if (title.isNotEmpty) return title;
    switch (_itemKind(item)) {
      case _NotificationKind.announcement:
        return 'Announcement';
      case _NotificationKind.pendingPayment:
        return 'Pending Payment';
      case _NotificationKind.recentDeath:
        return 'Recent Death';
      case _NotificationKind.membership:
        return 'Membership Update';
      case _NotificationKind.application:
        return 'New Application';
      case _NotificationKind.other:
        return 'Notification';
    }
  }

  String _itemMessage(Map<String, dynamic> item) {
    final message = '${item['body'] ?? ''}'.trim();
    if (message.isNotEmpty) {
      return _itemKind(item) == _NotificationKind.announcement
          ? cleanAnnouncementText(message)
          : message;
    }
    if (_isApplicationNotification(item)) {
      return 'A new application needs your attention.';
    }
    return 'Open this notification to see more details.';
  }

  int _countByKind(_NotificationKind kind) {
    return _items.where((item) => _itemKind(item) == kind).length;
  }

  Widget _buildTopCategoryChip({
    required String label,
    required int count,
    required Color color,
    required Color background,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.16)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '$count',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: color,
                fontFamily: 'Montserrat',
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: color,
              fontFamily: 'Montserrat',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTableBadge({
    required String label,
    required Color color,
    required Color background,
    IconData? icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, color: color, size: 17),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              label,
              softWrap: true,
              style: TextStyle(
                color: color,
                fontSize: 14,
                fontWeight: FontWeight.w700,
                fontFamily: 'OpenSans',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAnnouncementLogs({
    required bool isWide,
    required bool useTableLayout,
  }) {
    final logsContent = _loading
        ? const SizedBox(
            height: 320,
            child: DayungPageSkeleton(
              layout: DayungSkeletonLayout.list,
              padding: EdgeInsets.all(12),
              itemCount: 2,
            ),
          )
        : _announcementLogs.isEmpty
        ? Padding(
            padding: EdgeInsets.all(20),
            child: Text(
              'No announcement logs yet for this Dayung.',
              style: TextStyle(
                fontSize: 16,
                color: colors.onSurfaceVariant,
                fontFamily: 'OpenSans',
              ),
            ),
          )
        : useTableLayout
        ? RecordDataTable(
            minWidth: 1050,
            cardStyle: true,
            fillAvailableWidth: true,
            showCheckboxColumn: false,
            headingRowColor: colors.primaryContainer,
            headingTextStyle: TextStyle(
              color: colors.primary,
              fontSize: 16,
              fontWeight: FontWeight.w800,
              fontFamily: 'Montserrat',
            ),
            dataTextStyle: TextStyle(
              color: colors.onSurface,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              fontFamily: 'OpenSans',
            ),
            columnSpacing: 20,
            horizontalMargin: 20,
            dataRowMinHeight: 84,
            dataRowMaxHeight: 140,
            columns: const [
              DataColumn(label: Text('Title')),
              DataColumn(label: Text('Category')),
              DataColumn(label: Text('Description')),
              DataColumn(label: Text('Posted By')),
              DataColumn(label: Text('Date and Time')),
            ],
            rows: _announcementLogs.map((announcement) {
              final category =
                  (announcement['category'] ?? 'General Announcement')
                      .toString();
              final description = cleanAnnouncementText(announcement['body']);
              return DataRow(
                cells: [
                  DataCell(
                    SizedBox(
                      width: 190,
                      child: Text(
                        cleanAnnouncementTitle(
                          announcement['title'] ?? 'Announcement',
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  DataCell(
                    SizedBox(
                      width: 190,
                      child: _buildTableBadge(
                        label: category,
                        color: kPrimary,
                        background: dayungAccentSurface(context, kPrimary),
                      ),
                    ),
                  ),
                  DataCell(
                    SizedBox(
                      width: 300,
                      child: Text(
                        description,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(height: 1.4),
                      ),
                    ),
                  ),
                  DataCell(
                    SizedBox(
                      width: 170,
                      child: Text(
                        (announcement['posted_by'] ?? 'Name unavailable')
                            .toString(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  DataCell(
                    SizedBox(
                      width: 180,
                      child: Text(
                        _formatAnnouncementDateTime(announcement['created_at']),
                        style: TextStyle(height: 1.4),
                      ),
                    ),
                  ),
                ],
              );
            }).toList(),
          )
        : Column(
            children: _announcementLogs.map((announcement) {
              final category =
                  (announcement['category'] ?? 'General Announcement')
                      .toString();
              final title = cleanAnnouncementTitle(
                announcement['title'] ?? 'Announcement',
              );
              final description = cleanAnnouncementText(announcement['body']);
              final postedBy = (announcement['posted_by'] ?? 'Name unavailable')
                  .toString();

              return Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: dayungSurface(context),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: dayungBorder(context)),
                  boxShadow: [dayungElevatedShadow(context)],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: colors.onSurface,
                        fontFamily: 'Montserrat',
                      ),
                    ),
                    const SizedBox(height: 10),
                    _buildTableBadge(
                      label: category,
                      color: kPrimary,
                      background: dayungAccentSurface(context, kPrimary),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      description.isEmpty ? 'No description' : description,
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.45,
                        color: colors.onSurface,
                        fontFamily: 'OpenSans',
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Divider(height: 1),
                    const SizedBox(height: 12),
                    _buildAnnouncementLogDetail(
                      icon: Icons.person_outline_rounded,
                      label: 'Posted by',
                      value: postedBy,
                    ),
                    const SizedBox(height: 8),
                    _buildAnnouncementLogDetail(
                      icon: Icons.schedule_rounded,
                      label: 'Date and time',
                      value: _formatAnnouncementDateTime(
                        announcement['created_at'],
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          );

    return Padding(
      padding: EdgeInsets.fromLTRB(isWide ? 24 : 16, 20, isWide ? 24 : 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                const Icon(Icons.history_rounded, color: kPrimary, size: 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Announcement Logs',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: colors.onSurface,
                      fontFamily: 'Montserrat',
                    ),
                  ),
                ),
                if (!_loading)
                  Text(
                    '${_announcementLogs.length} record${_announcementLogs.length == 1 ? '' : 's'}',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                      fontFamily: 'OpenSans',
                    ),
                  ),
              ],
            ),
          ),
          if (_announcementLogWarning case final warning?)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.tertiaryContainer,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.tertiary),
              ),
              child: Text(
                warning,
                style: TextStyle(
                  fontSize: 14,
                  color: colors.onTertiaryContainer,
                  fontFamily: 'OpenSans',
                ),
              ),
            ),
          logsContent,
        ],
      ),
    );
  }

  Widget _buildAnnouncementLogDetail({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: colors.onSurfaceVariant, size: 20),
        const SizedBox(width: 8),
        Text(
          '$label: ',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: colors.onSurfaceVariant,
            fontFamily: 'OpenSans',
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 14,
              color: colors.onSurface,
              fontFamily: 'OpenSans',
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _markVisibleNotificationsRead() async {
    if (_markingAllRead) return;

    final sb = Supabase.instance.client;
    final uid = sb.auth.currentUser?.id;
    if (uid == null) return;

    setState(() => _markingAllRead = true);
    try {
      dynamic notificationsQuery = sb
          .from('notifications')
          .update({'read_at': DateTime.now().toIso8601String()})
          .eq('recipient_id', uid)
          .isFilter('read_at', null);
      notificationsQuery = _currentUnitId == null
          ? notificationsQuery.or(
              'dayung_unit_id.is.null,title.eq."$_applicationSubmittedNotificationTitle"',
            )
          : notificationsQuery.or(
              'dayung_unit_id.eq.$_currentUnitId,dayung_unit_id.is.null,title.eq."$_applicationSubmittedNotificationTitle"',
            );
      await notificationsQuery;

      final unreadDirect = _items.where(
        (item) => _isDirectAnnouncement(item) && _isUnread(item),
      );
      for (final item in unreadDirect) {
        final id = item['id'];
        if (id is int) {
          await _markAnnouncementRead(id);
        } else if (id is num) {
          await _markAnnouncementRead(id.toInt());
        }
      }

      final unreadApplications = _items.where(
        (item) => _isApplicationNotification(item) && _isUnread(item),
      );
      for (final item in unreadApplications) {
        final id = item['app_notif_id'];
        if (id is int) {
          await _markApplicationNotifSeen(id);
        } else if (id is num) {
          await _markApplicationNotifSeen(id.toInt());
        }
      }

      await _fetchAll(unitId: _currentUnitId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('All visible notifications marked as read'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to mark all as read: $e')));
    } finally {
      if (mounted) {
        setState(() => _markingAllRead = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final unreadCount = _items.where(_isUnread).length;
    final announcementCount = _countByKind(_NotificationKind.announcement);
    final pendingPaymentCount = _countByKind(_NotificationKind.pendingPayment);
    final recentDeathCount = _countByKind(_NotificationKind.recentDeath);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final isWide = width > 700;
        final useTableLayout = width >= 1200;

        return Scaffold(
          backgroundColor: dayungPageBackground(context),
          body: SafeArea(
            child: Column(
              children: [
                // Modern Curved Header
                Container(
                  padding: EdgeInsets.fromLTRB(
                    30,
                    isWide ? 36 : 28,
                    isWide ? 24 : 16,
                    isWide ? 32 : 24,
                  ),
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
                      if (widget.showBackButton)
                        DayungBackButton(
                          onPressed:
                              widget.onBack ??
                              () => Navigator.of(context).maybePop(),
                        ),
                      if (widget.showBackButton) const SizedBox(width: 16),
                      Expanded(
                        child: Text(
                          'Notifications',
                          style: TextStyle(
                            fontSize: isWide ? 24 : 17,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            fontFamily: 'Montserrat',
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _markingAllRead
                            ? null
                            : _markVisibleNotificationsRead,
                        icon: _markingAllRead
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(
                                Icons.done_all_rounded,
                                color: Colors.white,
                                size: 20,
                              ),
                        label: Text(
                          _markingAllRead ? 'Updating...' : 'Mark all read',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            fontFamily: 'OpenSans',
                          ),
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          textStyle: TextStyle(fontSize: 14),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: RefreshIndicator(
                    color: kPrimary,
                    onRefresh: () => _fetchAll(unitId: _currentUnitId),
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.only(bottom: 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              isWide ? 24 : 16,
                              16,
                              isWide ? 24 : 16,
                              0,
                            ),
                            child: Container(
                              width: double.infinity,
                              padding: EdgeInsets.symmetric(
                                horizontal: isWide ? 20 : 16,
                                vertical: isWide ? 18 : 16,
                              ),
                              decoration: BoxDecoration(
                                color: dayungSurface(context),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: dayungBorder(context),
                                ),
                                boxShadow: [dayungElevatedShadow(context)],
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: kPrimary.withValues(alpha: 0.10),
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: const Icon(
                                      Icons.notifications_active_rounded,
                                      color: kPrimary,
                                      size: 24,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          unreadCount == 0
                                              ? 'All caught up'
                                              : '$unreadCount unread notification${unreadCount == 1 ? '' : 's'}',
                                          style: TextStyle(
                                            fontSize: isWide ? 18 : 16,
                                            fontWeight: FontWeight.w800,
                                            color: colors.onSurface,
                                            fontFamily: 'Montserrat',
                                          ),
                                        ),

                                        const SizedBox(height: 12),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: [
                                            _buildTopCategoryChip(
                                              label: 'Pending Payment',
                                              count: pendingPaymentCount,
                                              color: const Color(0xFFB45309),
                                              background: dayungAccentSurface(
                                                context,
                                                const Color(0xFFB45309),
                                              ),
                                            ),
                                            _buildTopCategoryChip(
                                              label: 'Announcement',
                                              count: announcementCount,
                                              color: kPrimary,
                                              background: dayungAccentSurface(
                                                context,
                                                kPrimary,
                                              ),
                                            ),
                                            _buildTopCategoryChip(
                                              label: 'Recent Death',
                                              count: recentDeathCount,
                                              color: const Color(0xFFBE123C),
                                              background: dayungAccentSurface(
                                                context,
                                                const Color(0xFFBE123C),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          _buildAnnouncementLogs(
                            isWide: isWide,
                            useTableLayout: useTableLayout,
                          ),
                          _loading
                              ? const DayungPageSkeleton(
                                  layout: DayungSkeletonLayout.list,
                                  itemCount: 6,
                                  padding: EdgeInsets.fromLTRB(0, 20, 0, 24),
                                )
                              : _items.isEmpty
                              ? NotificationPage._emptyState(
                                  context: context,
                                  isWide: isWide,
                                )
                              : useTableLayout
                              ? Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    24,
                                    20,
                                    24,
                                    24,
                                  ),
                                  child: RecordDataTable(
                                    minWidth: 1050,
                                    cardStyle: true,
                                    fillAvailableWidth: true,
                                    showCheckboxColumn: false,
                                    headingRowColor: colors.primaryContainer,
                                    headingTextStyle: TextStyle(
                                      color: colors.primary,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      fontFamily: 'Montserrat',
                                    ),
                                    dataTextStyle: TextStyle(
                                      color: colors.onSurface,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      fontFamily: 'OpenSans',
                                    ),
                                    columnSpacing: 22,
                                    horizontalMargin: 20,
                                    dataRowMinHeight: 88,
                                    dataRowMaxHeight: 148,
                                    columns: const [
                                      DataColumn(label: Text('Notification')),
                                      DataColumn(label: Text('Message')),
                                      DataColumn(label: Text('Category')),
                                      DataColumn(label: Text('Received')),
                                      DataColumn(label: Text('Status')),
                                    ],
                                    rows: List.generate(_items.length, (i) {
                                      final n = _items[i];
                                      final isDirect = _isDirectAnnouncement(n);
                                      final isApplication =
                                          _isApplicationNotification(n);
                                      final isUnread = _isUnread(n);
                                      final category = _categoryLabel(n);
                                      final accent = _itemAccent(n);

                                      return DataRow(
                                        color: WidgetStatePropertyAll(
                                          isUnread
                                              ? colors.primaryContainer
                                              : i.isEven
                                              ? colors.surface
                                              : colors.surfaceContainerLow,
                                        ),
                                        cells: [
                                          DataCell(
                                            SizedBox(
                                              width: 250,
                                              child: Row(
                                                children: [
                                                  Container(
                                                    width: 40,
                                                    height: 40,
                                                    decoration: BoxDecoration(
                                                      color: _itemSurface(n),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            12,
                                                          ),
                                                    ),
                                                    child: Icon(
                                                      _itemIcon(n),
                                                      color: accent,
                                                      size: 22,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 12),
                                                  Expanded(
                                                    child: Text(
                                                      _itemTitle(n),
                                                      maxLines: 2,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 17,
                                                        fontWeight: isUnread
                                                            ? FontWeight.w800
                                                            : FontWeight.w700,
                                                        color: colors.onSurface,
                                                      ),
                                                    ),
                                                  ),
                                                  IconButton(
                                                    tooltip:
                                                        'Open notification',
                                                    constraints:
                                                        const BoxConstraints.tightFor(
                                                          width: 48,
                                                          height: 48,
                                                        ),
                                                    icon: const Icon(
                                                      Icons.open_in_new_rounded,
                                                      color: kPrimary,
                                                      size: 21,
                                                    ),
                                                    onPressed: () =>
                                                        _openNotification(
                                                          context,
                                                          i,
                                                          n,
                                                          isDirect,
                                                          isApplication,
                                                          isUnread,
                                                          category,
                                                        ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                          DataCell(
                                            SizedBox(
                                              width: 300,
                                              child: Text(
                                                _itemMessage(n),
                                                maxLines: 3,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  height: 1.45,
                                                  fontSize: 16,
                                                ),
                                              ),
                                            ),
                                          ),
                                          DataCell(
                                            _buildTableBadge(
                                              label: category,
                                              color: accent,
                                              background: _itemSurface(n),
                                            ),
                                          ),
                                          DataCell(
                                            SizedBox(
                                              width: 150,
                                              child: Text(
                                                _formatTime(n['created_at']),
                                                style: TextStyle(
                                                  fontSize: 16,
                                                  height: 1.4,
                                                ),
                                              ),
                                            ),
                                          ),
                                          DataCell(
                                            _buildTableBadge(
                                              label: isUnread
                                                  ? 'Unread'
                                                  : 'Read',
                                              color: isUnread
                                                  ? colors.error
                                                  : colors.secondary,
                                              background: isUnread
                                                  ? colors.errorContainer
                                                  : colors.secondaryContainer,
                                              icon: isUnread
                                                  ? Icons
                                                        .mark_email_unread_rounded
                                                  : Icons
                                                        .mark_email_read_rounded,
                                            ),
                                          ),
                                        ],
                                      );
                                    }),
                                  ),
                                )
                              : Padding(
                                  padding: const EdgeInsets.only(
                                    top: 20,
                                    bottom: 24,
                                  ),
                                  child: Column(
                                    children: List.generate(_items.length, (i) {
                                      final item = _items[i];
                                      final isUnread = _isUnread(item);
                                      final category = _categoryLabel(item);
                                      final accent = _itemAccent(item);
                                      final surface = _itemSurface(item);
                                      final isDirect = _isDirectAnnouncement(
                                        item,
                                      );
                                      final isApplication =
                                          _isApplicationNotification(item);

                                      return Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 12,
                                        ),
                                        child:
                                            NotificationPage._notificationCard(
                                              context: context,
                                              title: _itemTitle(item),
                                              message: _itemMessage(item),
                                              category: category,
                                              time: _formatTime(
                                                item['created_at'],
                                              ),
                                              icon: _itemIcon(item),
                                              accentColor: accent,
                                              surfaceColor: surface,
                                              iconBg: accent.withValues(
                                                alpha: 0.12,
                                              ),
                                              iconColor: accent,
                                              isWide: false,
                                              isUnread: isUnread,
                                              onTap: () => _openNotification(
                                                context,
                                                i,
                                                item,
                                                isDirect,
                                                isApplication,
                                                isUnread,
                                                category,
                                              ),
                                            ),
                                      );
                                    }),
                                  ),
                                ),
                        ],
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
  }

  Future<void> _openNotification(
    BuildContext context,
    int index,
    Map<String, dynamic> notification,
    bool isDirect,
    bool isApplication,
    bool isUnread,
    String category,
  ) async {
    final iconColor = _itemAccent(notification);
    if (isUnread && mounted) {
      setState(() {
        _items[index] = {
          ...notification,
          if (isApplication || isDirect)
            'is_read': true
          else
            'read_at': DateTime.now().toIso8601String(),
        };
      });
    }

    final messenger = ScaffoldMessenger.of(context);
    var ok = true;
    try {
      if (isApplication && isUnread) {
        final id = notification['app_notif_id'];
        if (id != null) {
          await _markApplicationNotifSeen(
            id is num ? id.toInt() : int.parse('$id'),
          );
        }
      } else if (isDirect && isUnread) {
        final id = notification['id'];
        if (id is int) {
          ok = await _markAnnouncementRead(id);
        } else if (id is num) {
          ok = await _markAnnouncementRead(id.toInt());
        }
      } else if (isUnread) {
        await Supabase.instance.client
            .from('notifications')
            .update({'read_at': DateTime.now().toIso8601String()})
            .eq('id', notification['id'])
            .isFilter('read_at', null);
      }
    } catch (_) {
      ok = false;
    }

    _showNotificationModal(
      title: _itemTitle(notification),
      message: _itemMessage(notification),
      showPaymentButton:
          !isDirect &&
          !isApplication &&
          (notification['title'] == 'Payment for Membership' ||
              notification['title'] == 'Payment Reminder'),
      dayungUnitId: switch (notification['dayung_unit_id']) {
        final num id => id.toInt(),
        final String id => int.tryParse(id),
        _ => null,
      },
      category: category,
      time: _formatTime(notification['created_at']),
      exactDate: _formatExactDateTime(notification['created_at']),
      icon: _itemIcon(notification),
      iconColor: iconColor,
    );
    // ignore: unawaited_futures
    _fetchAll(unitId: _currentUnitId);
    if (!ok && mounted) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Could not update the notification status.'),
        ),
      );
    }
  }

  String _formatTime(dynamic iso) {
    if (iso == null) return '';
    final date = DateTime.tryParse(iso.toString());
    if (date == null) return '';
    final utcDate = date.toUtc();
    final diff = DateTime.now().toUtc().difference(utcDate);
    if (diff.isNegative) {
      final until = diff.abs();
      if (until.inMinutes < 1) return 'in less than a minute';
      if (until.inMinutes < 60) return 'in ${until.inMinutes} min';
      if (until.inHours < 24) return 'in ${until.inHours} hr';
      if (until.inDays < 7) return 'in ${until.inDays} days';
    }
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
    if (diff.inHours < 24) return '${diff.inHours} hr ago';
    if (diff.inDays < 7) return '${diff.inDays} days ago';
    return '${utcDate.year}-${utcDate.month.toString().padLeft(2, '0')}-${utcDate.day.toString().padLeft(2, '0')}';
  }

  String _formatAnnouncementDateTime(dynamic iso) {
    if (iso == null) return '—';
    final date = DateTime.tryParse(iso.toString());
    if (date == null) return '—';
    return DateFormat('MMM d, y • h:mm a').format(date.toUtc());
  }

  String _formatExactDateTime(dynamic iso) {
    final date = parseUtcTimestamp(iso);
    if (date == null) return '';
    return DateFormat(
      "MMMM d, y, 'at' h:mm:ss a ",
    ).format(toPhilippineWallTime(date));
  }
}

Future<bool> _markAnnouncementRead(int announcementId) async {
  final sb = Supabase.instance.client;
  final uid = sb.auth.currentUser?.id;
  if (uid == null) return false;

  try {
    await sb
        .from('announcement_reads')
        .upsert(
          [
            {
              'announcement_id': announcementId,
              'user_id': uid,
              'read_at': DateTime.now().toIso8601String(),
            },
          ],
          onConflict: 'announcement_id,user_id',
          ignoreDuplicates: true,
        );
    return true;
  } on PostgrestException catch (e) {
    if (e.code == '23505') {
      // already exists, update timestamp best-effort
      try {
        await sb
            .from('announcement_reads')
            .update({'read_at': DateTime.now().toIso8601String()})
            .eq('announcement_id', announcementId)
            .eq('user_id', uid);
      } catch (_) {}
      return true;
    }
    // any other error -> treat as failure (e.g., RLS)
    return false;
  } catch (_) {
    return false;
  }
}
