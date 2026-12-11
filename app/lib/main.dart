import 'dart:async';

import 'package:flutter/material.dart';

import 'models/case_model.dart';
import 'database/database_helper.dart';
import 'screens/backup_screen.dart';
import 'screens/calendar_screen.dart';
import 'screens/case_form_screen.dart';
import 'screens/case_detail_screen.dart';
import 'screens/home_screen.dart';
import 'screens/officer_report_screen.dart';
import 'screens/register_screen.dart';
import 'screens/stats_screen.dart';
import 'screens/witness_overview_screen.dart';
import 'screens/pending_summons_screen.dart';
import 'screens/pairvi_ai_screen.dart';
import 'services/pairvi_ai.dart';
import 'services/witness_reminder_service.dart';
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
    await WitnessReminderService.reconcile();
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

class CourtPairviApp extends StatelessWidget {
  const CourtPairviApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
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

class MainShell extends StatefulWidget {
  const MainShell({super.key});
  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _tabIndex = 0;
  RegisterFilter _registerFilter = const RegisterFilter();
  bool _registerMissingOnly = false;
  int _registerOpenToken = 0;
  int _refreshToken = 0;
  bool _aiOpen = false;

  void _triggerRefresh() {
    if (!mounted) return;
    setState(() => _refreshToken++);
    unawaited(WitnessReminderService.reconcile().catchError((Object _) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('साक्षी रिमाइंडर अपडेट नहीं हो सके।')));
      }
    }));
  }
  void _openRegisterWithFilter(
    RegisterFilter filter, {
    bool missingOnly = false,
  }) {
    if (!mounted) return;
    setState(() {
      _registerFilter = filter;
      _registerMissingOnly = missingOnly;
      // A new command starts an active-register view even if the old screen
      // was showing drafts, archives, or its own subsequently changed filter.
      _registerOpenToken++;
      _tabIndex = 1;
    });
  }

  Future<bool> _openAiCase(PairviAiSelection selection) async {
    if (!mounted) return false;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CaseFormScreen(initialAiSelection: selection),
      ),
    );
    if (saved == true) _triggerRefresh();
    // The AI workspace retains unsaved/cancelled proposals for review.
    return saved == true;
  }

  Future<void> _openWitnessOverview({bool missingPhoneOnly = false}) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            WitnessOverviewScreen(initialMissingPhoneOnly: missingPhoneOnly),
      ),
    );
    if (mounted) _triggerRefresh();
  }

  Future<void> _openPairviAi() async {
    if (!mounted || _aiOpen) return;
    setState(() => _aiOpen = true);
    try {
      final result = await Navigator.push<PairviAiScreenResult>(
        context,
        MaterialPageRoute(
          builder: (_) => PairviAiScreen(onOpenCase: _openAiCase),
        ),
      );
      if (!mounted || result == null) return;
      // Navigation is dispatched only after the operator confirms the plan.
      // The model cannot call the database, export, restore, or save records.
      switch (result.plan.action) {
        case PairviAiAction.caseDraft:
          final selection = result.selection;
          if (selection != null) await _openAiCase(selection);
          break;
        case PairviAiAction.register:
          _openRegisterWithFilter(const RegisterFilter());
          break;
        case PairviAiAction.today:
          _openRegisterWithFilter(const RegisterFilter(preset: 'today'));
          break;
        case PairviAiAction.dataCheck:
          _openRegisterWithFilter(const RegisterFilter(), missingOnly: true);
          break;
        case PairviAiAction.search:
          final query = result.plan.query.trim();
          if (query.isNotEmpty && query.length <= 120) {
            _openRegisterWithFilter(RegisterFilter(search: query));
          }
          break;
        case PairviAiAction.calendar:
          await Navigator.push<void>(
            context,
            MaterialPageRoute(
              builder: (_) => CalendarScreen(onDataChanged: _triggerRefresh),
            ),
          );
          break;
        case PairviAiAction.reports:
          _openReports();
          break;
        case PairviAiAction.statistics:
          setState(() => _tabIndex = 3);
          break;
        case PairviAiAction.witnesses:
          await _openWitnessOverview();
          break;
        case PairviAiAction.missingPhones:
          await _openWitnessOverview(missingPhoneOnly: true);
          break;
        case PairviAiAction.pendingSummons:
          await Navigator.push<void>(
            context,
            MaterialPageRoute(builder: (_) => const PendingSummonsScreen()),
          );
          break;
        case PairviAiAction.backup:
          _openBackup();
          break;
        case PairviAiAction.addWitness:
          await _openCaseQuickAction(CaseDetailQuickAction.addWitness);
          break;
        case PairviAiAction.addHearing:
          await _openCaseQuickAction(CaseDetailQuickAction.addHearingEntry);
          break;
        case PairviAiAction.unsupported:
          break;
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('चुनी स्क्रीन नहीं खुल सकी। फिर प्रयास करें।'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _aiOpen = false);
    }
  }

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
        onOpenPendingSummons: () => Navigator.push<void>(context, MaterialPageRoute(
            builder: (_) => const PendingSummonsScreen())),
        onOpenBackup: _openBackup,
      ),
      1 => RegisterScreen(key: ValueKey('r_${_refreshToken}_$_registerOpenToken'),
        initialFilter: _registerFilter, initialMissingOnly: _registerMissingOnly,
        onDataChanged: _triggerRefresh),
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
          IconButton(tooltip: 'Pairvi AI', icon: const Icon(Icons.auto_awesome),
              onPressed: _aiOpen ? null : _openPairviAi),
          IconButton(tooltip: 'लंबित साक्षी / रिपोर्ट', icon: const Icon(Icons.groups_outlined),
              onPressed: _openWitnessOverview),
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
