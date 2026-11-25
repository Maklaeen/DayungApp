import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:capstone_app/Providers/dayung_role_provider.dart';
import 'package:capstone_app/Members/dashboard.dart';
import 'package:capstone_app/Secretary/dashboard.dart';
import 'package:capstone_app/President/dashboard.dart';
import 'package:capstone_app/Treasurer/dashboard.dart';
import 'package:capstone_app/Collector/dashboard.dart';
import 'package:capstone_app/SuperAdmin/dashboard.dart';
import 'package:capstone_app/ui/loading/page_skeleton.dart';
import 'package:capstone_app/widgets/global_sidebar_wrapper.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class RoleRouter extends StatefulWidget {
  const RoleRouter({super.key});

  @override
  State<RoleRouter> createState() => _RoleRouterState();
}

class _RoleRouterState extends State<RoleRouter> {
  Future<bool>? _hasNoBeneficiaries;

  Future<bool> _checkBeneficiaries() async {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) return false;

    debugPrint('[ROLE_ROUTER] Checking member beneficiaries.');
    try {
      final rows = await Supabase.instance.client
          .from('beneficiaries')
          .select('id')
          .eq('user_id', userId)
          .limit(1)
          .timeout(const Duration(seconds: 15));
      final hasNoBeneficiaries = (rows as List).isEmpty;
      debugPrint(
        '[ROLE_ROUTER] Beneficiary check completed: '
        '${hasNoBeneficiaries ? 'none found' : 'records found'}.',
      );
      return hasNoBeneficiaries;
    } catch (error, stackTrace) {
      debugPrint('[ROLE_ROUTER] Beneficiary check failed: $error\n$stackTrace');
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    final roles = context.watch<DayungRoleProvider>();

    if (roles.loading) {
      return const DayungLoadingScaffold(
        layout: DayungSkeletonLayout.dashboard,
      );
    }

    // SuperAdmin has its own layout, no sidebar needed
    if (roles.isSuperAdmin) return const SuperAdminDashboardPage();

    final Widget dashboard;
    if (roles.isPresident) {
      dashboard = const PresidentDashboardPage();
    } else if (roles.isSecretary) {
      dashboard = const SecretaryDashboardPage();
    } else if (roles.isTreasurer) {
      dashboard = const TreasurerDashboardPage();
    } else if (roles.isCollector) {
      dashboard = const CollectorDashboardPage();
    } else {
      dashboard = const MemberDashboardPage();
    }

    if (!roles.isPresident &&
        !roles.isSecretary &&
        !roles.isTreasurer &&
        !roles.isCollector) {
      _hasNoBeneficiaries ??= _checkBeneficiaries();
      return FutureBuilder<bool>(
        future: _hasNoBeneficiaries,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Scaffold(
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Could not finish loading your member dashboard.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: () {
                          setState(() {
                            _hasNoBeneficiaries = _checkBeneficiaries();
                          });
                        },
                        child: const Text('Try again'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const DayungLoadingScaffold(
              layout: DayungSkeletonLayout.dashboard,
            );
          }
          return GlobalSidebarWrapper(
            dashboard: dashboard,
            openBeneficiariesInitially: snapshot.data!,
          );
        },
      );
    }

    return GlobalSidebarWrapper(dashboard: dashboard);
  }
}
