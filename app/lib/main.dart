import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models/case_model.dart';
import 'database/database_helper.dart';
import 'screens/app_lock_screen.dart';
import 'screens/backup_screen.dart';
import 'screens/calendar_screen.dart';
import 'screens/case_form_screen.dart';
import 'screens/home_screen.dart';
import 'screens/officer_report_screen.dart';
import 'screens/register_screen.dart';
import 'screens/stats_screen.dart';
import 'services/device_authentication_service.dart';
import 'services/attachment_vault_service.dart';
import 'utils/constants.dart';
import 'utils/notification_helper.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await NotificationHelper.init();

  // Recover pending attachment deletions durably recorded before a prior
  // process exit. Vault initialization is best-effort here: a damaged/missing
  // keyset must keep the app fail-closed for vault operations, not rotate keys.
  try {
    await AttachmentVaultService.instance.initialize();
  } catch (_) {}
  try {
    await DatabaseHelper.instance.processPendingAttachmentFileDeletions();
  } catch (_) {}

  runApp(const CourtPairviApp());
}

class CourtPairviApp extends StatefulWidget {
  const CourtPairviApp({super.key});

  @override
  State<CourtPairviApp> createState() => _CourtPairviAppState();
}

class _CourtPairviAppState extends State<CourtPairviApp>
    with WidgetsBindingObserver {
  bool _isLocked = true;
  bool _authenticationInProgress = false;
  bool _authenticateOnResume = false;
  String? _authenticationMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _authenticate();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _authenticateOnResume = true;
      if (!_isLocked && mounted) {
        setState(() => _isLocked = true);
      }
      return;
    }

    if (state == AppLifecycleState.resumed &&
        _isLocked &&
        _authenticateOnResume &&
        !_authenticationInProgress) {
      _authenticateOnResume = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isLocked) _authenticate();
      });
    }
  }

  Future<void> _authenticate() async {
    if (!mounted || !_isLocked || _authenticationInProgress) return;

    setState(() {
      _authenticationInProgress = true;
      _authenticationMessage = null;
    });

    var authenticated = false;
    String? failureMessage;
    try {
      authenticated =
          await DeviceAuthenticationService.instance.authenticateToUnlock();
    } on PlatformException catch (error) {
      failureMessage = _authenticationFailureMessage(error.code);
    } catch (_) {
      failureMessage =
          'डिवाइस प्रमाणीकरण उपलब्ध नहीं हुआ। ऐप सुरक्षित रूप से लॉक रहेगा।';
    }

    if (!mounted) return;
    setState(() {
      _authenticationInProgress = false;
      _authenticateOnResume = false;
      _isLocked = !authenticated;
      _authenticationMessage = authenticated
          ? null
          : failureMessage ??
              'प्रमाणीकरण रद्द हुआ। रजिस्टर खोलने के लिए दोबारा पुष्टि करें।';
    });
  }

  String _authenticationFailureMessage(String code) {
    switch (code.toLowerCase()) {
      case 'notavailable':
      case 'notenrolled':
      case 'passcodenotset':
        return 'इस डिवाइस में PIN, Pattern, Password या biometric lock सेट करें।';
      case 'lockedout':
        return 'कई असफल प्रयास हुए हैं। डिवाइस के निर्देशानुसार कुछ समय बाद फिर प्रयास करें।';
      case 'permanentlylockedout':
        return 'Biometric अस्थायी रूप से बंद है। डिवाइस PIN, Pattern या Password से पुष्टि करें।';
      default:
        return 'डिवाइस प्रमाणीकरण पूरा नहीं हुआ। ऐप सुरक्षित रूप से लॉक रहेगा।';
    }
  }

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
      builder: (context, child) {
        return Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: _isLocked,
              child: TickerMode(
                enabled: !_isLocked,
                child: ExcludeFocus(
                  excluding: _isLocked,
                  child: ExcludeSemantics(
                    child: child ?? const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
            if (_isLocked)
              Positioned.fill(
                child: AppLockScreen(
                  isAuthenticating: _authenticationInProgress,
                  message: _authenticationMessage,
                  onUnlock: _authenticate,
                ),
              ),
          ],
        );
      },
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
