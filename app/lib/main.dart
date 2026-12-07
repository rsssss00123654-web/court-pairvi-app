import 'package:flutter/material.dart';
import 'models/case_model.dart';
import 'screens/backup_screen.dart';
import 'screens/calendar_screen.dart';
import 'screens/case_form_screen.dart';
import 'screens/home_screen.dart';
import 'screens/officer_report_screen.dart';
import 'screens/register_screen.dart';
import 'screens/stats_screen.dart';
import 'utils/constants.dart';
import 'utils/notification_helper.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await NotificationHelper.init();
  runApp(const CourtPairviApp());
}

class CourtPairviApp extends StatelessWidget {
  const CourtPairviApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'कोर्ट पैरवी रजिस्टर Pro',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: AppConstants.accentColor),
        scaffoldBackgroundColor: AppConstants.bgColor,
      ),
      home: const MainShell(),
    );
  }
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});
  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _tabIndex = 0;
  RegisterFilter _registerFilter = const RegisterFilter();
  int _refreshToken = 0;

  void _triggerRefresh() => setState(() => _refreshToken++);
  void _openRegisterWithFilter(RegisterFilter filter) => setState(() { _registerFilter = filter; _tabIndex = 1; });

  Future<void> _openCaseForm([CaseModel? existing]) async {
    final saved = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => CaseFormScreen(existingCase: existing)));
    if (saved == true) _triggerRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final titles = ['कोर्ट पैरवी रजिस्टर', 'रजिस्टर सूची', 'अधिकारी सूचना प्रारूप', 'सांख्यिकी व सज़ा दर', 'रिपोर्ट व बैकअप'];
    final Widget body = switch (_tabIndex) {
      0 => HomeScreen(key: ValueKey('h_$_refreshToken'), onOpenRegister: _openRegisterWithFilter, onAddCase: () => _openCaseForm(), onEditCase: (c) => _openCaseForm(c), onOpenCalendar: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CalendarScreen(onDataChanged: _triggerRefresh)))),
      1 => RegisterScreen(key: ValueKey('r_$_refreshToken'), initialFilter: _registerFilter, onDataChanged: _triggerRefresh),
      2 => OfficerReportScreen(key: ValueKey('o_$_refreshToken')),
      3 => StatsScreen(key: ValueKey('s_$_refreshToken'), onSelectFilter: _openRegisterWithFilter),
      _ => BackupScreen(key: ValueKey('b_$_refreshToken'), onDataChanged: _triggerRefresh),
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_tabIndex]),
        backgroundColor: AppConstants.primaryColor,
        foregroundColor: Colors.white,
        actions: [
          IconButton(tooltip: 'मासिक कैलेंडर', icon: const Icon(Icons.calendar_month), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CalendarScreen(onDataChanged: _triggerRefresh)))),
          IconButton(tooltip: 'नया केस', icon: const Icon(Icons.add_circle_outline), onPressed: () => _openCaseForm()),
        ],
      ),
      body: body,
      floatingActionButton: _tabIndex <= 1
          ? FloatingActionButton.extended(onPressed: () => _openCaseForm(), icon: const Icon(Icons.add), label: const Text('नया केस'))
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_outlined), label: 'होम'),
          NavigationDestination(icon: Icon(Icons.list_alt_outlined), label: 'रजिस्टर'),
          NavigationDestination(icon: Icon(Icons.table_chart_outlined), label: 'सूचना'),
          NavigationDestination(icon: Icon(Icons.bar_chart_outlined), label: 'सांख्यिकी'),
          NavigationDestination(icon: Icon(Icons.backup_outlined), label: 'बैकअप'),
        ],
      ),
    );
  }
}
