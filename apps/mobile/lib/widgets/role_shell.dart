import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class ShellTab {
  const ShellTab(this.label, this.icon, this.selectedIcon);
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// Bottom-navigation shell used by both roles; each role passes its own tabs.
class RoleShell extends StatelessWidget {
  const RoleShell({super.key, required this.shell, required this.tabs});
  final StatefulNavigationShell shell;
  final List<ShellTab> tabs;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: shell,
        bottomNavigationBar: DecoratedBox(
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFE6E8F0)))),
          child: NavigationBar(
          selectedIndex: shell.currentIndex,
          onDestinationSelected: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
          destinations: [
            for (final t in tabs) NavigationDestination(icon: Icon(t.icon), selectedIcon: Icon(t.selectedIcon), label: t.label),
          ],
          ),
        ),
      );
}

/// Placeholder body for tabs whose module lands in a later milestone.
class PlannedScreen extends StatelessWidget {
  const PlannedScreen({super.key, required this.title, required this.description, required this.icon});
  final String title;
  final String description;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 56, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 16),
              Text(description, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
            ]),
          ),
        ),
      );
}
