import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/role_shell.dart';
import '../dashboard/owner_dashboard_screen.dart';
import '../notifications/notifications_screen.dart';
import '../payments/owner_payments_screen.dart';
import '../profile/profile_screen.dart';
import '../properties/bed_board_screen.dart';
import '../properties/properties_screen.dart';
import '../properties/property_detail_screen.dart';
import '../properties/property_form_screen.dart';
import '../properties/room_form_screen.dart';
import '../properties/upi_setup_screen.dart';
import '../tenants/add_tenant_screen.dart';
import '../tenants/tenant_detail_screen.dart';
import '../tenants/tenants_screen.dart';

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
            builder: (_, _) => const OwnerDashboardScreen(),
            routes: [GoRoute(path: 'notifications', builder: (_, _) => const NotificationsScreen(owner: true))],
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/owner/properties',
            builder: (_, _) => const PropertiesScreen(),
            routes: [
              GoRoute(path: 'new', builder: (_, _) => const PropertyFormScreen()),
              GoRoute(path: 'beds', builder: (_, _) => const BedBoardScreen()),
              GoRoute(
                path: ':id',
                builder: (_, s) => PropertyDetailScreen(propertyId: s.pathParameters['id']!),
                routes: [
                  GoRoute(path: 'rooms/new', builder: (_, s) => RoomFormScreen(propertyId: s.pathParameters['id']!)),
                  GoRoute(
                    path: 'upi',
                    builder: (_, s) {
                      final current = s.extra as (String?, String?)?;
                      return UpiSetupScreen(propertyId: s.pathParameters['id']!, currentVpa: current?.$1, currentName: current?.$2);
                    },
                  ),
                ],
              ),
            ],
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/owner/tenants',
            builder: (_, _) => const TenantsScreen(),
            routes: [
              GoRoute(path: 'new', builder: (_, _) => const AddTenantScreen()),
              GoRoute(path: ':id', builder: (_, s) => TenantDetailScreen(tenantId: s.pathParameters['id']!)),
            ],
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(path: '/owner/payments', builder: (_, _) => const OwnerPaymentsScreen()),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(path: '/owner/profile', builder: (_, _) => const ProfileScreen()),
        ]),
      ],
    );
