import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/role_shell.dart';
import '../profile/profile_screen.dart';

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
            builder: (_, _) => const PlannedScreen(
                title: 'Home', icon: Icons.home, description: 'Your room, rent and payment status.'),
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/tenant/pay',
            builder: (_, _) => const PlannedScreen(
                title: 'Pay Rent', icon: Icons.currency_rupee, description: 'Pay your rent, or rent for others, by UPI.'),
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/tenant/history',
            builder: (_, _) => const PlannedScreen(
                title: 'Payment history', icon: Icons.receipt_long, description: 'Payments and receipts.'),
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(path: '/tenant/profile', builder: (_, _) => const ProfileScreen()),
        ]),
      ],
    );
