$content = Get-Content 'lib\main.dart' -Raw

$mainShellCode = @"

// --- Main Shell (Persistent Bottom Nav like Kotak) ---
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _currentIndex = 0;

  final List<GlobalKey<NavigatorState>> _navKeys = [
    GlobalKey<NavigatorState>(),
    GlobalKey<NavigatorState>(),
    GlobalKey<NavigatorState>(),
    GlobalKey<NavigatorState>(),
  ];

  List<Widget> get _pages => [
    const DashboardPage(),
    const _FeaturesHubPage(),
    const _AdminTabPage(),
    const SyncReportPage(),
  ];

  @override
  Widget build(BuildContext context) {
    const activeColor = Color(0xFF1A237E);
    const inactiveColor = Color(0xFF78909C);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final nav = _navKeys[_currentIndex].currentState;
        if (nav != null && nav.canPop()) {
          nav.pop();
          return;
        }
        if (_currentIndex != 0) {
          setState(() => _currentIndex = 0);
        }
      },
      child: Scaffold(
        body: IndexedStack(
          index: _currentIndex,
          children: _pages.asMap().entries.map((entry) {
            return Navigator(
              key: _navKeys[entry.key],
              onGenerateRoute: (settings) => MaterialPageRoute(
                builder: (_) => entry.value,
                settings: settings,
              ),
            );
          }).toList(),
        ),
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Colors.grey.shade200)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.08),
                blurRadius: 10,
                offset: const Offset(0, -3),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: 64,
              child: Row(
                children: [
                  _buildNavItem(0, Icons.home_rounded, Icons.home_outlined, 'Dashboard', activeColor, inactiveColor),
                  _buildNavItem(1, Icons.apps, Icons.apps_outlined, 'Features', activeColor, inactiveColor),
                  if (PermissionService.canAccessAdminControl)
                    _buildNavItem(2, Icons.admin_panel_settings, Icons.admin_panel_settings_outlined, 'Admin', activeColor, inactiveColor),
                  _buildNavItem(3, Icons.sync, Icons.sync_outlined, 'Sync', Colors.teal, inactiveColor),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem(int index, IconData activeIcon, IconData icon, String label, Color activeColor, Color inactiveColor) {
    final isActive = _currentIndex == index;
    return Expanded(
      child: InkWell(
        onTap: () {
          if (_currentIndex == index) {
            _navKeys[index].currentState?.popUntil((route) => route.isFirst);
          } else {
            setState(() => _currentIndex = index);
          }
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              decoration: BoxDecoration(
                color: isActive ? activeColor.withOpacity(0.12) : Colors.transparent,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(
                isActive ? activeIcon : icon,
                size: 22,
                color: isActive ? activeColor : inactiveColor,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 10,
                fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
                color: isActive ? activeColor : inactiveColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AdminTabPage extends StatelessWidget {
  const _AdminTabPage();

  @override
  Widget build(BuildContext context) {
    if (!PermissionService.canAccessAdminControl) {
      return const Scaffold(body: Center(child: Text('Access Denied')));
    }
    return const AdminControlPage();
  }
}

"@

`$insertBefore = 'class GlobalSyncIndicator extends StatefulWidget {'
`$content = `$content -replace [regex]::Escape(`$insertBefore), (`$mainShellCode + `$insertBefore)
`$content | Set-Content 'lib\main.dart' -NoNewline
Write-Host "Done"
