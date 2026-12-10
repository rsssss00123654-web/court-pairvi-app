import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models/case_model.dart';
import 'database/database_helper.dart';
import 'screens/app_lock_screen.dart';
import 'screens/backup_screen.dart';
import 'screens/calendar_screen.dart';
import 'screens/case_form_screen.dart';
import 'screens/case_detail_screen.dart';
import 'screens/home_screen.dart';
import 'screens/officer_report_screen.dart';
import 'screens/register_screen.dart';
import 'screens/stats_screen.dart';
import 'services/device_authentication_service.dart';
import 'services/attachment_vault_service.dart';
import 'utils/constants.dart';
import 'utils/diagnostics_service.dart';
import 'utils/notification_helper.dart';
import 'utils/portable_backup_service.dart';

Future<void> _runStartupRecovery() async {
  await AttachmentVaultService.instance.initialize();
  await DatabaseHelper.instance.reconcilePendingAttachmentFileOperations();
  try {
    await PortableBackupService.instance.cleanupTemporaryFiles();
  } catch (_) {
    // A backup-cache cleanup failure must not block register recovery/open.
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  DiagnosticsService.instance.installGlobalHandlers();
  try {
    await _runStartupRecovery();
  } catch (_) {
    DiagnosticsService.instance.record(
      code: DiagnosticErrorCode.startupRecoveryFailed,
      component: DiagnosticComponent.startupRecovery,
    );
    runApp(const StartupRecoveryBlockedApp());
    _initializeDiagnosticsAfterFirstFrame();
    return;
  }
  try {
    await NotificationHelper.init();
  } catch (_) {
    // Notifications are optional; database/vault recovery is not.
  }
  runApp(const CourtPairviApp());
  _initializeDiagnosticsAfterFirstFrame();
}

void _initializeDiagnosticsAfterFirstFrame() {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(DiagnosticsService.instance.initialize());
  });
}

class StartupRecoveryBlockedApp extends StatefulWidget {
  const StartupRecoveryBlockedApp({super.key});

  @override
  State<StartupRecoveryBlockedApp> createState() => _StartupRecoveryBlockedAppState();
}

class _StartupRecoveryBlockedAppState extends State<StartupRecoveryBlockedApp> {
  bool _retrying = false;

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      await _runStartupRecovery();
      runApp(const CourtPairviApp());
      _initializeDiagnosticsAfterFirstFrame();
    } catch (_) {
      DiagnosticsService.instance.record(
        code: DiagnosticErrorCode.startupRecoveryRetryFailed,
        component: DiagnosticComponent.startupRecovery,
      );
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 48),
              const SizedBox(height: 16),
              const Text(
                'रजिस्टर की recovery पूरी नहीं हो सकी। आपका encrypted डेटा सुरक्षित रखा गया है। सुरक्षा के लिए ऐप ने रजिस्टर खोलना रोक दिया है।',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _retrying ? null : _retry,
                icon: _retrying
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh),
                label: const Text('Recovery फिर चलाएँ'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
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

  Future<void> _openCaseQuickAction(CaseDetailQuickAction action) async {
    List<CaseModel> cases;
    try {
      cases = await DatabaseHelper.instance.getAllCases();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('मुकदमे लोड नहीं हो सके: $error')),
        );
      }
      return;
    }
    if (!mounted) return;
    if (cases.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('पहले एक मुकदमा जोड़ें।')),
      );
      return;
    }

    final selected = await showDialog<CaseModel>(
      context: context,
      builder: (_) => _CaseQuickActionPickerDialog(cases: cases),
    );
    if (!mounted || selected == null) return;

    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => CaseDetailScreen(
          caseItem: selected,
          onUpdated: _triggerRefresh,
          initialQuickAction: action,
        ),
      ),
    );
    if (mounted) _triggerRefresh();
  }

  Future<void> _openSearch() async {
    final controller = TextEditingController();
    final query = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('रजिस्टर में खोजें'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            labelText: 'मुकदमा, अपराध संख्या, नाम या धारा',
            prefixIcon: Icon(Icons.search),
            border: OutlineInputBorder(),
          ),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('रद्द करें'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('खोजें'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || query == null) return;
    if (query.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('खोजने के लिए कोई शब्द लिखें।')),
      );
      return;
    }
    _openRegisterWithFilter(RegisterFilter(search: query.trim()));
  }

  void _openReports() => setState(() => _tabIndex = 2);

  void _openBackup() => setState(() => _tabIndex = 4);

  @override
  Widget build(BuildContext context) {
    final titles = ['कोर्ट पैरवी रजिस्टर', 'रजिस्टर सूची', 'अधिकारी सूचना प्रारूप', 'सांख्यिकी व सज़ा दर', 'रिपोर्ट व बैकअप'];
    final Widget body = switch (_tabIndex) {
      0 => HomeScreen(
        key: ValueKey('h_$_refreshToken'),
        onOpenRegister: _openRegisterWithFilter,
        onAddCase: () => _openCaseForm(),
        onEditCase: (c) => _openCaseForm(c),
        onOpenCalendar: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CalendarScreen(onDataChanged: _triggerRefresh))),
        onAddWitness: () => _openCaseQuickAction(CaseDetailQuickAction.addWitness),
        onAddHearingEntry: () => _openCaseQuickAction(CaseDetailQuickAction.addHearingEntry),
        onSearch: _openSearch,
        onOpenReports: _openReports,
        onOpenBackup: _openBackup,
      ),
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

class _CaseQuickActionPickerDialog extends StatefulWidget {
  final List<CaseModel> cases;

  const _CaseQuickActionPickerDialog({required this.cases});

  @override
  State<_CaseQuickActionPickerDialog> createState() =>
      _CaseQuickActionPickerDialogState();
}

class _CaseQuickActionPickerDialogState
    extends State<_CaseQuickActionPickerDialog> {
  final TextEditingController _searchController = TextEditingController();
  late List<CaseModel> _filteredCases;
  int _searchGeneration = 0;
  bool _isSearching = false;
  String? _searchError;

  @override
  void initState() {
    super.initState();
    _filteredCases = widget.cases;
  }

  @override
  void dispose() {
    _searchGeneration++;
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    final query = value.trim();
    final request = ++_searchGeneration;
    if (query.isEmpty) {
      setState(() {
        _filteredCases = widget.cases;
        _isSearching = false;
        _searchError = null;
      });
      return;
    }

    setState(() {
      _filteredCases = [];
      _isSearching = true;
      _searchError = null;
    });
    _searchCases(query, request);
  }

  Future<void> _searchCases(String query, int request) async {
    try {
      // Reuse the register's database search so existing witness and accused
      // names are included without loading sensitive person data into the UI.
      final databaseMatches =
          await DatabaseHelper.instance.getFilteredCases(query: query);
      if (!mounted || request != _searchGeneration) return;

      final matchedCaseIds = databaseMatches.map((item) => item.id).toSet();
      final normalizedQuery = query.toLowerCase();
      final matches = widget.cases.where((item) {
        // Keep the picker-specific year and court-name search as well.
        final localFields =
            [item.year.toString(), item.courtName].join(' ').toLowerCase();
        return matchedCaseIds.contains(item.id) ||
            localFields.contains(normalizedQuery);
      }).toList();

      setState(() {
        _filteredCases = matches;
        _isSearching = false;
      });
    } catch (_) {
      if (!mounted || request != _searchGeneration) return;
      setState(() {
        _filteredCases = [];
        _isSearching = false;
        _searchError = 'खोज नहीं हो सकी। कृपया पुनः प्रयास करें।';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cases = _filteredCases;
    return AlertDialog(
      title: const Text('मुकदमा चुनें'),
      content: SizedBox(
        width: double.maxFinite,
        height: 440,
        child: Column(
          children: [
            TextField(
              controller: _searchController,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'मुकदमा, गवाह, अभियुक्त, संख्या या धारा खोजें',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: _onSearchChanged,
            ),
            if (_isSearching) const LinearProgressIndicator(),
            const SizedBox(height: 10),
            Expanded(
              child: _isSearching && cases.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _searchError != null
                      ? Center(child: Text(_searchError!))
                      : cases.isEmpty
                          ? const Center(
                              child: Text('इस खोज से कोई मुकदमा नहीं मिला।'),
                            )
                          : ListView.separated(
                              itemCount: cases.length,
                              separatorBuilder: (_, __) =>
                                  const Divider(height: 1),
                              itemBuilder: (context, index) {
                                final item = cases[index];
                                return ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  title: Text(
                                    item.parties.isEmpty
                                        ? 'मुकदमा ${item.mukadmaNo}'
                                        : item.parties,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    'मु.अ.सं. ${item.crimeNo}/${item.year} • ${item.courtName} • ${AppConstants.formatDisplayDate(item.nextDate)}',
                                  ),
                                  onTap: () => Navigator.pop(context, item),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('रद्द करें'),
        ),
      ],
    );
  }
}
