import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/role_shell.dart';
import '../profile/profile_screen.dart';

const ownerTabs = [
  ShellTab('Dashboard', Icons.dashboard_outlined, Icons.dashboard),
  ShellTab('Properties', Icons.apartment_outlined, Icons.apartment),
  ShellTab('Tenants', Icons.people_outline, Icons.people),
  ShellTab('Payments', Icons.payments_outlined, Icons.payments),
  ShellTab('Profile', Icons.person_outline, Icons.person),
];

StatefulShellRoute ownerShellRoute() => StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => RoleShell(shell: shell, tabs: ownerTabs),
      branches: [
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/owner/dashboard',
            builder: (_, _) => const PlannedScreen(
                title: 'Dashboard', icon: Icons.dashboard, description: 'Occupancy and rent collection at a glance.'),
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/owner/properties',
            builder: (_, _) => const PlannedScreen(
                title: 'Properties', icon: Icons.apartment, description: 'Add properties, rooms and beds.'),
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/owner/tenants',
            builder: (_, _) => const PlannedScreen(
                title: 'Tenants', icon: Icons.people, description: 'Register tenants and manage check-in and check-out.'),
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/owner/payments',
            builder: (_, _) => const PlannedScreen(
                title: 'Payments', icon: Icons.payments, description: 'Confirm UPI payments and see collections.'),
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(path: '/owner/profile', builder: (_, _) => const ProfileScreen()),
        ]),
      ],
    );
