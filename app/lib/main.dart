import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'models/case_model.dart';
import 'database/database_helper.dart';
import 'screens/backup_screen.dart';
import 'screens/register_recovery_screen.dart';
import 'services/register_profile.dart';
import 'screens/calendar_screen.dart';
import 'screens/dak_screen.dart';
import 'screens/dak_form_screen.dart';
import 'screens/gd_screen.dart';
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
import 'services/app_access_guard.dart';
import 'services/witness_reminder_service.dart';
import 'services/dak_reminder_service.dart';
import 'services/reminder_lifecycle_service.dart';
import 'services/attachment_vault_service.dart';
import 'utils/constants.dart';
import 'utils/diagnostics_service.dart';
import 'utils/portable_backup_service.dart';
import 'utils/ocr_helper.dart';
import 'ui/app_actions.dart';
import 'ui/app_action_tile.dart';
import 'ui/app_theme.dart';

Future<void> _runStartupRecovery() async {
  await RegisterProfile.load();
  await AttachmentVaultService.instance.initialize();
  await DatabaseHelper.instance.reconcilePendingAttachmentFileOperations();
  try {
    await PortableBackupService.instance.cleanupTemporaryFiles();
  } catch (_) {
    // A backup-cache cleanup failure must not block register recovery/open.
  }
}

Future<void> _initializeOptionalReminders() => ReminderLifecycleService.reconcile();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  DiagnosticsService.instance.installGlobalHandlers();
  try {
    await OcrHelper.cleanupInterruptedWork();
  } catch (_) {
    // Cache failures must not block normal or recovery startup.
  }
  await AppAppearance.instance.load();
  unawaited(OperatorSettings.instance.load());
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
  unawaited(_initializeOptionalReminders());
  runApp(const CourtPairviApp());
  _initializeDiagnosticsAfterFirstFrame();
}

void _restartAfterRecovery() {
  // Do not switch DB/vault/audit globals under old in-flight operations. The
  // verified pointer is adopted by the next engine/isolate startup only.
  runApp(_pairviMaterialApp(mode: AppAppearance.instance.mode.value,
      home: Scaffold(body: SafeArea(child: Center(child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Restore पूरा हुआ। नया रजिस्टर खोलने के लिए ऐप बंद करके दोबारा खोलें।',
              textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton(onPressed: () => SystemNavigator.pop(),
              child: const Text('ऐप बंद करें')),
        ]),
      ))))));
}

void _initializeDiagnosticsAfterFirstFrame() {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(DiagnosticsService.instance.initialize());
  });
}

class StartupRecoveryBlockedApp extends StatefulWidget {
  const StartupRecoveryBlockedApp({super.key});

  @override
  State<StartupRecoveryBlockedApp> createState() =>
      _StartupRecoveryBlockedAppState();
}

class _StartupRecoveryBlockedAppState extends State<StartupRecoveryBlockedApp> {
  bool _retrying = false;

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      await _runStartupRecovery();
      unawaited(_initializeOptionalReminders());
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
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: AppAppearance.instance.mode,
    builder: (context, mode, _) => _pairviMaterialApp(mode: mode,
      home: Builder(builder: (recoveryContext) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.lock_outline, size: 48),
                  const SizedBox(height: 16),
                  const Text(
                    'सुरक्षा जाँच पूरी नहीं हुई। आपका डेटा सुरक्षित रखा गया है। रजिस्टर खोलने से पहले फिर कोशिश करें।',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: _retrying ? null : () => Navigator.of(recoveryContext).push(
                      MaterialPageRoute<void>(builder: (_) => RegisterRecoveryScreen(
                        onRecovered: _restartAfterRecovery,
                      )),
                    ),
                    icon: const Icon(Icons.restore),
                    label: const Text('पूर्ण बैकअप से रिकवरी'),
                  ),
                  FilledButton.icon(
                    onPressed: _retrying ? null : _retry,
                    icon: _retrying
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh),
                    label: const Text('फिर कोशिश करें'),
                  ),
                ],
              ),
            ),
          ),
        ),
      )),
    ),
  );
}

Widget _pairviMaterialApp({required ThemeMode mode, required Widget home, String title = ''}) =>
    MaterialApp(title: title,
      debugShowCheckedModeBanner: false,
      locale: const Locale('hi'),
      supportedLocales: const [Locale('hi'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: mode,
      builder: (context, child) =>
          AppTextPreference(child: child ?? const SizedBox.shrink()),
      home: home,
    );

class CourtPairviApp extends StatelessWidget {
  const CourtPairviApp({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: AppAppearance.instance.mode,
    builder: (context, mode, _) => _pairviMaterialApp(mode: mode,
      title: 'कोर्ट पैरवी रजिस्टर',
      home: const MainShell(),
    ),
  );
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});
  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  int _tabIndex = 0;
  RegisterFilter _registerFilter = const RegisterFilter();
  bool _registerMissingOnly = false;
  int _registerOpenToken = 0;
  int _refreshToken = 0;
  bool _aiOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Reconcile after notification permission changes without prompting.
      unawaited(ReminderLifecycleService.reconcile());
    }
  }

  void _triggerRefresh() {
    if (!mounted) return;
    setState(() => _refreshToken++);
    unawaited(
      WitnessReminderService.reconcile().catchError((Object _) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('साक्षी रिमाइंडर अपडेट नहीं हो सके।')),
          );
        }
      }),
    );
    unawaited(
      DakReminderService.reconcile().catchError((Object _) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('डाक सुरक्षित है; रिमाइंडर अपडेट नहीं हो सके।'),
            ),
          );
        }
      }),
    );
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
      // The operator confirms a typed plan or taps a labelled quick action.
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
          if (query.length <= 120) {
            _openRegisterWithFilter(RegisterFilter(search: query));
          }
          break;
        case PairviAiAction.calendar:
          _openCalendar();
          break;
        case PairviAiAction.reports:
          _openReports();
          break;
        case PairviAiAction.statistics:
          await _openStatistics();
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
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => CaseFormScreen(existingCase: existing)),
    );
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('पहले एक मुकदमा जोड़ें।')));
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
    // Feature discovery has an explicit navigation-only allowlist. Registry
    // entries describe labels; they never authorize saves, restores or exports.
    final destinations = <String, VoidCallback>{
      'home.open': () => setState(() => _tabIndex = 0),
      'register.open': () => _openRegisterWithFilter(const RegisterFilter()),
      'dak.open': _openDak,
      'dak.create': _openDakForm,
      'gd.open': _openGd,
      'hearing.today': () =>
          _openRegisterWithFilter(const RegisterFilter(preset: 'today')),
      'case.incomplete': () =>
          _openRegisterWithFilter(const RegisterFilter(), missingOnly: true),
      'calendar.open': _openCalendar,
      'report.open': _openReports,
      'statistics.open': _openStatistics,
      'witness.list': _openWitnessOverview,
      'witness.missing_phone': () =>
          _openWitnessOverview(missingPhoneOnly: true),
      'summons.pending': () => Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (_) => const PendingSummonsScreen()),
      ),
      'backup.open': _openBackup,
      'case.create': () => _openCaseForm(),
      'witness.add': () =>
          _openCaseQuickAction(CaseDetailQuickAction.addWitness),
      'hearing.add': () =>
          _openCaseQuickAction(CaseDetailQuickAction.addHearingEntry),
      'ai.open': _openPairviAi,
      'settings.open': _openAppearance,
    };
    final selection = await showDialog<_AppSearchSelection>(
      context: context,
      builder: (_) =>
          _AppSearchDialog(allowedActionIds: destinations.keys.toSet()),
    );
    if (!mounted || selection == null) return;
    final id = selection.actionId;
    if (id != null) {
      destinations[id]?.call();
    } else {
      _openRegisterWithFilter(RegisterFilter(search: selection.query.trim()));
    }
  }

  void _openCalendar() => setState(() => _tabIndex = 4);

  void _openDak() => setState(() => _tabIndex = 2);

  Future<void> _openGd() async {
    _openDak();
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => GdScreen(onDataChanged: _triggerRefresh),
      ),
    );
  }

  Future<void> _openDakForm() async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => DakFormScreen(onDataChanged: _triggerRefresh),
      ),
    );
  }

  Future<void> _openUtilityPage(String title, Widget body) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: SafeArea(top: false, child: body),
        ),
      ),
    );
  }

  Future<void> _openReports() => _openUtilityPage(
    'अधिकारी सूचना',
    OfficerReportScreen(key: ValueKey('o_$_refreshToken')),
  );

  Future<void> _openBackup() => _openUtilityPage(
    'बैकअप और रिपोर्ट',
    BackupScreen(
      key: ValueKey('b_$_refreshToken'),
      onDataChanged: _triggerRefresh,
      onRegisterReplaced: _restartAfterRecovery,
    ),
  );

  Future<void> _openAppearance() => _openUtilityPage(
    AppActionRegistry.label('settings.open'),
    const SingleChildScrollView(
      padding: EdgeInsets.all(16),
      child: Column(children: [AppAppearancePicker(), OperatorControls()]),
    ),
  );

  Future<void> _openStatistics() => _openUtilityPage(
    'मुकदमों के आँकड़े',
    StatsScreen(
      key: ValueKey('s_$_refreshToken'),
      onSelectFilter: (filter) {
        Navigator.of(context).pop();
        _openRegisterWithFilter(filter);
      },
    ),
  );

  void _selectDestination(int index) {
    if (index == 3) {
      _openPairviAi();
      return;
    }
    setState(() => _tabIndex = index);
  }

  Widget _moreActions() => ListView(
    key: const ValueKey('screen-more'),
    padding: const EdgeInsets.all(16),
    children: [
      Text('रिपोर्ट और आँकड़े', style: Theme.of(context).textTheme.titleMedium),
      _menuAction('report.open', Icons.description_outlined, _openReports),
      _menuAction('statistics.open', Icons.bar_chart_outlined, _openStatistics),
      const SizedBox(height: 16),
      Text('साक्षी और समन', style: Theme.of(context).textTheme.titleMedium),
      _menuAction('witness.list', Icons.groups_outlined, _openWitnessOverview),
      _menuAction(
        'summons.pending',
        Icons.assignment_late_outlined,
        () => Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => const PendingSummonsScreen()),
        ),
      ),
      const SizedBox(height: 16),
      Text('सेटिंग्स', style: Theme.of(context).textTheme.titleMedium),
      _menuAction('backup.open', Icons.backup_outlined, _openBackup),
      _menuAction('settings.open', Icons.contrast, _openAppearance),
    ],
  );

  Widget _menuAction(String id, IconData icon, VoidCallback onTap) =>
      AppActionTile(
        action: AppActionRegistry.byId(id)!,
        onTap: onTap,
        icon: icon,
      );

  @override
  Widget build(BuildContext context) {
    final titles = [
      'कोर्ट पैरवी',
      'मुकदमों का रजिस्टर',
      'डाक रजिस्टर',
      'AI सहायक',
      'पेशी कैलेंडर',
      'और काम',
    ];
    final Widget body = switch (_tabIndex) {
      0 => HomeScreen(
        key: ValueKey('h_$_refreshToken'),
        onOpenRegister: _openRegisterWithFilter,
        onAddCase: () => _openCaseForm(),
        onEditCase: (c) => _openCaseForm(c),
        onOpenCalendar: _openCalendar,
        onAddWitness: () =>
            _openCaseQuickAction(CaseDetailQuickAction.addWitness),
        onAddHearingEntry: () =>
            _openCaseQuickAction(CaseDetailQuickAction.addHearingEntry),
        onSearch: _openSearch,
        onOpenReports: _openReports,
        onOpenPendingSummons: () => Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => const PendingSummonsScreen()),
        ),
        onOpenBackup: _openBackup,
        onOpenAi: _openPairviAi,
      ),
      1 => RegisterScreen(
        key: ValueKey('r_${_refreshToken}_$_registerOpenToken'),
        initialFilter: _registerFilter,
        initialMissingOnly: _registerMissingOnly,
        onDataChanged: _triggerRefresh,
      ),
      2 => DakScreen(
        key: ValueKey('dak_$_refreshToken'),
        embedded: true,
        onDataChanged: _triggerRefresh,
      ),
      4 => CalendarScreen(embedded: true, onDataChanged: _triggerRefresh),
      _ => _moreActions(),
    };
    final labelSize = Theme.of(context).textTheme.labelSmall?.fontSize ?? 13;
    final bottomLabelHeight = MediaQuery.textScalerOf(context).scale(labelSize) * 1.4;
    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_tabIndex], maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (_tabIndex == 0)
            IconButton(
              key: const ValueKey('home-appearance'),
              tooltip: 'अक्षरों का आकार और थीम',
              icon: const Icon(Icons.text_fields),
              onPressed: _openAppearance,
            ),
          IconButton(
            key: const ValueKey('action-ai.open'),
            tooltip: 'Pairvi AI',
            icon: const Icon(Icons.auto_awesome),
            onPressed: _aiOpen ? null : _openPairviAi,
          ),
          IconButton(
            key: const ValueKey('action-case.search'),
            tooltip: 'मुकदमा या काम खोजें',
            icon: const Icon(Icons.search),
            onPressed: _openSearch,
          ),
        ],
      ),
      body: SafeArea(top: false, child: body),
      floatingActionButton: _tabIndex == 1
          ? FloatingActionButton.extended(
              key: const ValueKey('action-case.create'),
              onPressed: () => _openCaseForm(),
              icon: const Icon(Icons.add),
              label: const Text('नया मुकदमा'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        height: 48 + bottomLabelHeight * 2,
        selectedIndex: _tabIndex,
        onDestinationSelected: _selectDestination,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: const [
          NavigationDestination(
            key: ValueKey('nav-home'),
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'होम',
          ),
          NavigationDestination(
            key: ValueKey('nav-register'),
            icon: Icon(Icons.list_alt_outlined),
            selectedIcon: Icon(Icons.list_alt),
            label: 'रजिस्टर',
          ),
          NavigationDestination(
            key: ValueKey('nav-dak'),
            icon: Icon(Icons.markunread_mailbox_outlined),
            selectedIcon: Icon(Icons.markunread_mailbox),
            label: 'डाक',
          ),
          NavigationDestination(
            key: ValueKey('nav-ai'),
            icon: Icon(Icons.auto_awesome_outlined),
            selectedIcon: Icon(Icons.auto_awesome),
            label: 'सहायक',
          ),
          NavigationDestination(
            key: ValueKey('nav-calendar'),
            icon: Icon(Icons.calendar_month_outlined),
            selectedIcon: Icon(Icons.calendar_month),
            label: 'कैलेंडर',
          ),
          NavigationDestination(
            key: ValueKey('nav-more'),
            icon: Icon(Icons.grid_view_outlined),
            selectedIcon: Icon(Icons.grid_view),
            label: 'और',
          ),
        ],
      ),
    );
  }
}

class _AppSearchDialog extends StatefulWidget {
  const _AppSearchDialog({required this.allowedActionIds});

  final Set<String> allowedActionIds;

  @override
  State<_AppSearchDialog> createState() => _AppSearchDialogState();
}

class _AppSearchDialogState extends State<_AppSearchDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    // A popped route can still rebuild while its closing animation runs.
    // Keep the field controller alive until the dialog leaves the tree.
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final matches = AppActionRegistry.searchable(_controller.text)
        .where((action) => widget.allowedActionIds.contains(action.id))
        .toList();
    return AlertDialog(
      key: const ValueKey('global-search-dialog'),
      title: const Text('मुकदमा या काम खोजें'),
      scrollable: true,
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('global-search-input'),
              controller: _controller,
              autofocus: true,
              maxLength: 120,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                suffixIcon: _controller.text.isEmpty ? null : IconButton(
                  tooltip: 'खोज साफ़ करें',
                  icon: const Icon(Icons.clear),
                  onPressed: () => setState(_controller.clear),
                ),
                labelText: 'नाम, संख्या या काम लिखें',
                hintText: 'जैसे कैलेंडर, साक्षी या 123/2026',
                prefixIcon: const Icon(Icons.search),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (value) => Navigator.pop(
                context,
                _AppSearchSelection.cases(value.trim()),
              ),
            ),
            const SizedBox(height: 12),
            Text('काम खोलें', style: Theme.of(context).textTheme.titleMedium),
            if (matches.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'इस नाम का काम नहीं मिला। नीचे मुकदमों में खोज सकते हैं।',
                ),
              ),
            for (final action in matches)
              Semantics(
                identifier: 'search.${action.id}',
                child: Card(
                  child: ListTile(
                    key: ValueKey('global-search-action-${action.id}'),
                    minVerticalPadding: 14,
                    title: Text(action.label),
                    subtitle: Text(action.description),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.pop(
                      context,
                      _AppSearchSelection.action(action.id),
                    ),
                  ),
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
        FilledButton.icon(
          key: const ValueKey('global-search-cases'),
          icon: const Icon(Icons.search),
          onPressed: () => Navigator.pop(
            context,
            _AppSearchSelection.cases(_controller.text.trim()),
          ),
          label: const Text('मुकदमों में खोजें'),
        ),
      ],
    );
  }
}

class _AppSearchSelection {
  const _AppSearchSelection.action(String id) : actionId = id, query = '';
  const _AppSearchSelection.cases(this.query) : actionId = null;

  final String? actionId;
  final String query;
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
      final databaseMatches = await DatabaseHelper.instance.getFilteredCases(
        query: query,
      );
      if (!mounted || request != _searchGeneration) return;

      final matchedCaseIds = databaseMatches.map((item) => item.id).toSet();
      final normalizedQuery = query.toLowerCase();
      final matches = widget.cases.where((item) {
        // Keep the picker-specific year and court-name search as well.
        final localFields = [
          item.year.toString(),
          item.courtName,
        ].join(' ').toLowerCase();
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
                  ? const Center(child: Text('इस खोज से कोई मुकदमा नहीं मिला।'))
                  : ListView.separated(
                      itemCount: cases.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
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
