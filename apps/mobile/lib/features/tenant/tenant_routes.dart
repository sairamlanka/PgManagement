import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../notifications/notifications_screen.dart';
import '../../widgets/role_shell.dart';
import '../payments/pay_rent_screen.dart';
import '../payments/payment_history_screen.dart';
import '../payments/payment_order_screen.dart';
import '../my_id/my_id_screen.dart';
import '../profile/profile_screen.dart';
import '../tenant_home/tenant_home_screen.dart';

const tenantTabs = [
  ShellTab('Home', Icons.home_outlined, Icons.home),
  ShellTab('Pay Rent', Icons.currency_rupee_outlined, Icons.currency_rupee),
  ShellTab('History', Icons.receipt_long_outlined, Icons.receipt_long),
  ShellTab('Profile', Icons.person_outline, Icons.person),
];

StatefulShellRoute tenantShellRoute() => StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => RoleShell(shell: shell, tabs: tenantTabs),
      branches: [
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/tenant/home',
            builder: (_, _) => const TenantHomeScreen(),
            routes: [GoRoute(path: 'notifications', builder: (_, _) => const NotificationsScreen(owner: false))],
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/tenant/pay',
            builder: (_, _) => const PayRentScreen(),
            routes: [
              GoRoute(path: 'order/:id', builder: (_, s) => PaymentOrderScreen(orderId: s.pathParameters['id']!)),
            ],
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(path: '/tenant/history', builder: (_, _) => const PaymentHistoryScreen()),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/tenant/profile',
            builder: (_, _) => const ProfileScreen(),
            routes: [GoRoute(path: 'id', builder: (_, _) => const MyIdScreen())],
          ),
        ]),
      ],
    );
