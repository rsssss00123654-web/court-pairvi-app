# Court Pairvi Register App — Phase-1 एवं Phase-2 Source-code Audit

> **Latest: Phase-2 deep source audit जोड़ा गया है (§§12–16)। CP-001–CP-021 कुल 21 findings: Critical 0, High 2, Medium 17, Low 2। नीचे §§1–11 Phase-1 baseline है। Live/device acceptance अभी लंबित है।**

ऑडिट दिनांक: **30 दिसंबर 2026 (Asia/Calcutta)**। स्थिति: **Phase-1 static audit पूर्ण; Android/runtime acceptance बाकी**।

## 1. निष्कर्ष और सीमा

**12 findings: Critical 0 · High 1 · Medium 9 · Low 2।** मुख्य जोखिम startup recovery से restore तक पहुँच, raw CSV export, reminder reconciliation और कुछ असीमित प्रतीक्षाएँ हैं। उपलब्ध हल्के checks सफल हैं; इससे Flutter compilation, वास्तविक SQLCipher migration अथवा Android पर end-to-end सफलता प्रमाणित नहीं होती।

- **कुल code modules: 8** — नीचे दिए `app/lib` के सात subdirectories और root bootstrap। यह source-directory आधारित गणना है; अलग package/workspace modules नहीं हैं।
- **कुल production Dart source files: 186; physical LOC: 62,956; nonblank lines: 60,151।**
- **20 functional areas** अलग feature matrix में हैं; इन्हें ऊपर के आठ code modules से अलग गिना गया है।
- tests और build tooling मिलाकर repository code: **365 files / 92,300 physical lines**।
- Source, database schema/columns, settings और Self-Learning में कोई बदलाव नहीं किया। कोई commit, push, network request या dependency download नहीं किया। केवल यह रिपोर्ट और progress दस्तावेज़ लिखे गए।
- Self-Learning के automatic post-save hooks सक्रिय मिले; कोई OFF toggle नहीं मिला। इस audit में स्थिति नहीं बदली गई। यह code-path निरीक्षण है, किसी installed device की setting का दावा नहीं।

**कार्यविधि:** tracked file inventory को आधार बनाया; सभी 186 Dart files पर local import/part references, file/type inventory और unfinished-code patterns जाँचे। मुख्य execution paths में function bodies, callers, error handling और संबंधित test/CI contracts का लक्षित निरीक्षण किया। बड़े UI files की हर layout line का exhaustive correctness proof नहीं किया गया। प्रत्येक file का inventory परिशिष्ट में है। पुराने audit documents को ऐतिहासिक संदर्भ माना, वर्तमान source का विकल्प नहीं।

**पर्यावरण सीमा:** Flutter/Dart executable उपलब्ध नहीं; `rg` चलाने पर Permission denied मिला, इसलिए Python और Git inventory इस्तेमाल की। कोई SDK/package install नहीं किया। बाहरी provider/API की वर्तमान उपलब्धता, GitHub Actions के remote run results अथवा signed APK/device state नहीं जाँचे गए। रिपोर्ट के line numbers नीचे दिए HEAD के हैं।

## 2. Git baseline

| मद | परिणाम |
|---|---|
| Current branch | `main` |
| Latest commit | `55d50e604d1fcbb97a4818afec56f904573b6b6e` |
| Commit subject | `Merge pull request #98 from rsssss00123654-web/fix/high-court-dak-receiving-court` |
| Commit timestamp | `2026-12-23 18:38:04 +0530` |
| शुरुआती `git status --short` | साफ़; कोई tracked/untracked बदलाव नहीं |
| निर्देश | project/checked parent tree और ancestor paths में `AGENTS.md` नहीं मिला |
| Source of truth | checked-out `app/` और `.github/`; root legacy ZIP active build input नहीं |

## 3. Structure, modules और माप

```text
court-pairvi-app/
├── app/
│   ├── lib/
│   │   ├── main.dart       # startup, recovery, shell/navigation
│   │   ├── database/      # SQLCipher repositories, schemas, report queries
│   │   ├── models/        # case, witness, Dak, GD, drafts, tasks, audit DTOs
│   │   ├── screens/       # forms, registers, review, settings और reports
│   │   ├── services/      # integrations, imports, AI/OCR, vault, reminders
│   │   ├── ui/            # shared choices, fields, actions, theme, tables
│   │   ├── utils/         # parsers, learning, backups, diagnostics, PDF
│   │   └── widgets/       # update card
│   ├── test/              # 142 test entry files + 2 support files
│   ├── assets/fonts/      # checkout में OFL.txt; fonts CI में डाउनलोड
│   ├── docs/
│   └── pubspec.yaml
├── .github/scripts/       # Python checks/generators, Kotlin OCR template, retry shell
├── .github/workflows/main.yml
├── docs/                  # feature/security/device acceptance documents
├── README.md
├── SQLCIPHER_MIGRATION_TEST_PLAN.md
├── V2.2_INTEGRATION_AUDIT.md
└── court_pairvi_register_flutter (5).zip  # historical bundled project
```

| Code module | Files | Physical lines | मुख्य भूमिका |
|---|---:|---:|---|
| `app/lib` bootstrap (`main.dart`) | 1 | 951 | startup/recovery, navigation, refresh |
| `app/lib/database` | 6 | 5,470 | DB version 21, repository transactions, migration |
| `app/lib/models` | 16 | 2,819 | DTOs, serialization, validation |
| `app/lib/screens` | 54 | 26,068 | UI, entry/review, register lifecycle |
| `app/lib/services` | 47 | 12,797 | application workflows और integrations |
| `app/lib/ui` | 6 | 1,871 | shared UI registries/components |
| `app/lib/utils` | 55 | 12,749 | parsing, learning, recovery, PDF |
| `app/lib/widgets` | 1 | 231 | in-app update UI |
| **Production Dart total** | **186** | **62,956** | **8 code modules** |
| `app/test` (अलग) | 144 | 24,916 | 142 test entries, 2 support files |
| `.github/scripts` (अलग) | 35 | 4,428 | 33 Python, 1 Kotlin template, 1 shell file |
| **Repository code total** | **365** | **92,300** | production + tests + tooling |

**LOC परिभाषा:** UTF-8 code files की `splitlines()` से physical lines; blank lines और comments शामिल हैं। `app/lib` nonblank count 60,151 है; यह comment-free SLOC नहीं है। YAML, Markdown, assets, ZIP के अंदर duplicate historical source, generated Android host और dependencies इस code count में शामिल नहीं हैं। Kotlin template को tooling में एक बार गिना है; runtime Dart count में नहीं। ZIP की केवल directory inventory देखी: 18 entries, 149,615 uncompressed bytes; अंदर का legacy project इस phase का active source नहीं माना।

## 4. मुख्य execution paths का निरीक्षण

| Area | निरीक्षित मुख्य files/paths | मुख्य अवलोकन |
|---|---|---|
| Startup/navigation | `app/lib/main.dart`, `services/app_access_guard.dart`, `ui/app_theme.dart` | recovery gate, optional reminders, self-declared operator; app authentication लागू नहीं |
| Cases/persistence | `database/database_helper.dart`, `case_report_queries.dart`, `related_record_schema.dart`, `models/case_model.dart`, `case_register_tools.dart` | serialized DB opening, transactions, duplicate identity checks, archive/recycle-bin guards |
| Case forms/drafts | `screens/case_form_screen.dart`, `case_form_drafts.dart`, `case_form_mapping.dart`, `register_screen.dart`, `case_detail_screen.dart` | explicit save/review, draft activation, loaded witness IDs और case snapshot guards |
| Hearings/witnesses | hearing/witness editor dialogs, `witness_history_screen.dart`, `witness_overview_screen.dart`, `models/witness_event.dart`, witness service files | preserved witness history; archive/purge separation; document references |
| Dak | `database/dak_repository.dart`, `screens/dak_form_screen.dart`, `dak_screen.dart`, `dak_detail_screen.dart`, `models/dak_record.dart` | bounded attachments, duplicate review, active case linking, quick-edit allowlist |
| Intake | `database/dak_intake_repository.dart`, `services/dak_intake_service.dart`, `screens/dak_intake_screen.dart`, `models/dak_intake.dart` | retained source documents, per-page selection, reviewed drafts, commit/version checks |
| GD | `database/gd_repository.dart`, `screens/gd_editor_screen.dart`, `gd_screen.dart`, `services/gd_export.dart`, `utils/gd_text_builder.dart` | frozen source snapshots, version checks, enter/void workflow, independent export |
| Imports/CNR | case import source/document/merge/people services, `case_import_review_screen.dart`, `case_import_mapping_screen.dart`, `cnr_case_import.dart`, `cnr_dom_extract.dart`, `cnr_lookup_screen.dart` | bounded Office ZIP metadata, explicit review, official CNR navigation allowlist |
| OCR | `services/local_ocr.dart`, `cloud_vision_ocr.dart`, `unified_ocr.dart`, `screens/ocr_session_access.dart`, `utils/ocr_helper.dart`, `pdf_ocr_document.dart`, `ocr_image_tools.dart` | bundled local channel, upload consent, limits, cancellation/fallback, pixel downscaling |
| Parsers/learning | `case_text_entry.dart`, `case_parser_learning.dart`, printed/NCRB/Dak parsers और engines, `dak_auto_learning.dart`, `dak_learning.dart`, `parser_learning_queue.dart` | generic label learning after save; serialized writes; bounded rules; no OFF switch |
| AI/chat/voice | `pairvi_ai.dart` और part files, fallback/context/decoder/fusion/policy/settings services, `chatgpt_plan_service.dart`, AI/chat/settings screens | real transports, fixed/validated endpoints, explicit consent and field allowlists; no model-authorized DB save |
| Attachments/recovery | `attachment_vault_service.dart`, `document_vault_storage.dart`, DB stage/commit/reconcile methods, `attachment_storage.dart` | private path validation, durable write/delete journals, native bridge integration |
| Backup/settings | `full_backup.dart`, `portable_backup_service.dart`, `backup_manifest.dart`, `portable_preferences.dart`, `backup_restore_file_service.dart`, `backup_screen.dart` | explicit restore confirmation, empty-target guard, counts/relationships, backup preview |
| Tasks/reminders/calendar | `home_screen.dart`, `pairvi_task_editor_dialog.dart`, `notification_helper.dart`, reminder services, `calendar_screen.dart` | stable notification namespaces, permission checks; reconciliation gaps नीचे |
| Reports/stats | `officer_report_screen.dart`, `officer_table_export.dart`, `dak_export_service.dart`, `stats_screen.dart`, PDF typography/report helpers | selected columns, text-cell XLSX, Hindi shaping; raw CSV exception नीचे |
| Health/update/native/CI | diagnostics/health services, `app_update_service.dart`, `widgets/app_update_card.dart`, native generators/template, workflow/scripts | privacy-coded diagnostics, verified update download path, generated native channels; device evidence बाकी |

यह table body-level review के मुख्य paths बताता है। छोटी सहायक files का structural/reference review और type inventory नीचे है; सभी 186 files को समान गहराई का manual review बताना उचित नहीं होगा।

## 5. Findings

Severity: **Critical** = प्रमाणित व्यापक विनाश/समझौते का तत्काल जोखिम; **High** = महत्वपूर्ण workflow अवरुद्ध/गंभीर प्रभाव; **Medium** = trigger-आधारित correctness, reliability या integration gap; **Low** = documentation/maintainability। “Static-confirmed” code में दिखने वाला gap है; “potential” का device/runtime प्रभाव इस वातावरण में reproduce नहीं किया गया।

### CP-001 — Startup blocked होने पर portable restore का प्रवेश नहीं

- **Severity: High · स्थिति: Static-confirmed integration gap।**
- **संदर्भ:** `app/lib/main.dart:35`, `app/lib/main.dart:63`, `app/lib/main.dart:85`, `app/lib/main.dart:132`; `app/lib/database/database_helper.dart:377`; `app/lib/utils/secure_settings.dart:67`; `app/lib/services/audit_trail_service.dart:28`; `app/lib/main.dart:492`।
- **Trigger/प्रभाव:** encrypted DB/key/audit/vault recovery की स्थायी त्रुटि startup को blocked app पर ले जाती है। उस screen पर केवल “फिर कोशिश करें” है; backup/restore केवल normal shell के भीतर है। Code का संदेश backup से restore करने को कह सकता है, लेकिन user वहीं से उस flow तक नहीं पहुँच सकता।
- **सुझाव:** fail-closed सुरक्षा बनाए रखते हुए अलग recovery entry और verified backup inspection/isolated restore destination डिज़ाइन करें; मूल DB/vault को preserve करें। इस audit में कोई reset/delete या key replacement नहीं किया गया।
- **अगली जाँच:** synthetic disposable device पर missing-key/corrupt-file trigger से recovery UI और valid backup का पूरा flow।

### CP-002 — Optional appearance read app के पहले frame को अनिश्चित समय रोक सकता है

- **Severity: Medium · स्थिति: Static-confirmed missing deadline; hang potential।**
- **संदर्भ:** `app/lib/main.dart:61`; `app/lib/ui/app_theme.dart:213`, `app/lib/ui/app_theme.dart:215`, `app/lib/ui/app_theme.dart:225`।
- `main()` appearance load को `runApp()` और startup recovery के try/catch से पहले await करता है। दोनों secure-store reads पर deadline नहीं है। Exceptions catch होते हैं, लेकिन कभी complete न होने वाला platform Future catch तक नहीं आता।
- **सुझाव/validation:** bounded reads/default theme और visible startup state; non-completing preference store के साथ first-frame test।

### CP-003 — Raw Case CSV export में spreadsheet formula escaping गायब

- **Severity: Medium · स्थिति: Static-confirmed।**
- **संदर्भ:** `app/lib/screens/backup_screen.dart:143`, `app/lib/screens/backup_screen.dart:156`, `app/lib/screens/backup_screen.dart:160`, `app/lib/screens/backup_screen.dart:872`; `app/lib/models/case_model.dart:158`; सुरक्षित comparison: `app/lib/services/officer_table_export.dart:19`।
- “मूल Case CSV साझा करें” user/import/OCR-derived strings को सीधे CSV converter में देता है। दूसरे report exporter की `safeCsvValue` handling इस path में लागू नहीं है। साधारण text `=1+1` spreadsheet में literal के बजाय formula माना जा सकता है। CSV quoting अकेले formula escaping नहीं है।
- **प्रभाव:** downstream spreadsheet interpretation और exported content की integrity प्रभावित हो सकती है। किसी वास्तविक spreadsheet में formula execute नहीं किया गया।
- **सुझाव:** raw export का round-trip contract स्पष्ट रखते हुए common spreadsheet-safe encoding अथवा अलग स्पष्ट raw-data format; benign formula-looking text के round-trip tests।

### CP-004 — Task reminders के लिए startup/resume reconciliation अनुपस्थित; witness resume भी छूटा

- **Severity: Medium · स्थिति: Static-confirmed integration gap।**
- **संदर्भ:** `app/lib/main.dart:45`, `app/lib/main.dart:52`, `app/lib/main.dart:210`; `app/lib/screens/home_screen.dart:442`, `app/lib/screens/home_screen.dart:487`; `app/lib/screens/backup_screen.dart:361`।
- Startup केवल witness/Dak reconcile करता है; resume केवल Dak। Task schedule create/edit/toggle/restore actions पर है। Permission denial या temporary scheduling failure के बाद saved future task reminder app दोबारा खोलने/permission grant करने से स्वतः recover नहीं होता। Witness reminders भी Settings से permission grant करके लौटने पर resume path से rebuild नहीं होते।
- **सुझाव:** serialized, permission-prompt-free reconciliation of saved eligible reminders on startup/resume, namespace-safe cleanup सहित। Plugin का boot receiver पहले से generated है; यह finding “हर reboot पर सारे reminders टूटते हैं” का दावा नहीं है।
- **Validation:** deny → save → Settings grant → resume, और injected schedule failure → restart।

### CP-005 — Daily reminder में “आज” की count scheduling के दिन पर स्थिर

- **Severity: Medium · स्थिति: Static-confirmed।**
- **संदर्भ:** `app/lib/screens/backup_screen.dart:720`, `app/lib/screens/backup_screen.dart:728`; `app/lib/utils/notification_helper.dart:63`, `app/lib/utils/notification_helper.dart:66`, `app/lib/utils/notification_helper.dart:72`।
- Dashboard count एक बार पढ़कर repeating notification body में embed होती है। अगले दिन या cases बदलने के बाद उसी schedule का “आज … (N केस)” stale हो सकता है; notification trigger पर DB दोबारा नहीं पढ़ता।
- **सुझाव:** static reminder में date-dependent count न दिखाएँ, अथवा स्वीकार्य Android execution strategy से उसे ताज़ा करें। Midnight तथा same-day edit scenarios जाँचें।

### CP-006 — APK/manifest response body पढ़ते समय bounded timeout नहीं

- **Severity: Medium · स्थिति: Static-confirmed missing bound; stalled network potential।**
- **संदर्भ:** `app/lib/services/app_update_service.dart:130`, `app/lib/services/app_update_service.dart:146`, `app/lib/services/app_update_service.dart:196`, `app/lib/services/app_update_service.dart:212`; `app/lib/widgets/app_update_card.dart:70`।
- Connect/request headers पर timeouts और bytes पर limits हैं। Headers मिलने के बाद body stream के `await for` तथा error-body `drain` पर total/idle deadline नहीं है। Server connection खुला रखकर bytes रोक दे तो checking/downloading state अनिश्चित समय रह सकती है।
- **सुझाव:** complete transfer/idle deadlines, cancellation और partial-file cleanup का संयुक्त contract। Headers के बाद stalled response वाला injected transport test करें। मौजूदा SHA-256 और installer checks बनाए रखें।

### CP-007 — CSV row/column limits allocation के बाद लागू होती हैं

- **Severity: Medium · स्थिति: Static-confirmed ordering; OOM/crash potential, profiling बाकी।**
- **संदर्भ:** `app/lib/services/case_spreadsheet_source.dart:33`, `app/lib/services/case_spreadsheet_source.dart:42`, `app/lib/services/case_spreadsheet_source.dart:49`; `app/lib/services/case_spreadsheet_import.dart:298`, `app/lib/services/case_spreadsheet_import.dart:301`; caller `app/lib/screens/backup_screen.dart:436`।
- 8 MiB input cap है, लेकिन CSV converter पूरी nested list बनाता है; फिर string-list copy और `fromSheets` में एक और row copy के बाद 10,000-row/128-column limits जाँची जाती हैं। छोटे fields की बहुत अधिक rows वाले सीमित-byte input पर reject होने से पहले बड़ी allocations हो सकती हैं।
- Caller पहले से `compute` worker इस्तेमाल करता है; UI-isolate parsing का आरोप लागू नहीं। फिर भी process memory bounded नहीं होती।
- **सुझाव:** conversion के दौरान incremental record/column/cell limits; low-memory Android पर synthetic high-row-density CSV profile करें। वास्तविक crash इस audit में reproduce नहीं किया।

### CP-008 — Dependency/font inputs पूरी तरह reproducible नहीं

- **Severity: Medium · स्थिति: Static-confirmed build gap।**
- **संदर्भ:** `app/pubspec.yaml:14`, `app/pubspec.yaml:25`; `.github/workflows/main.yml:75`, `.github/workflows/main.yml:76`, `.github/workflows/main.yml:482`।
- Tracked `app/pubspec.lock` नहीं है; अनेक dependencies ranges हैं और CI freshly resolve करता है। Font downloads upstream mutable `main` URLs से हैं, content checksum/immutable revision नहीं। एक commit के builds अलग transitive dependencies/assets resolve कर सकते हैं।
- **सुझाव:** app lockfile और immutable/checksummed font inputs की policy; clean CI builds के resolved manifests/artifact provenance तुलना करें। Workflow action SHAs और Flutter version पहले से pinned हैं। किसी package को vulnerable/outdated घोषित नहीं किया गया।

### CP-009 — Native integration/device acceptance की automated coverage/evidence अधूरी

- **Severity: Medium · स्थिति: Repository verification gap।**
- **संदर्भ:** `.github/workflows/main.yml:337`, `.github/workflows/main.yml:477`, `.github/workflows/main.yml:484`, `.github/workflows/main.yml:485`, `.github/workflows/main.yml:486`; `SQLCIPHER_MIGRATION_TEST_PLAN.md:13`, `SQLCIPHER_MIGRATION_TEST_PLAN.md:20`; `.github/scripts/test_local_ocr_channel.py:16`।
- CI में Dart tests, analysis, Python wiring/SQL checks और APK build हैं। Tracked `app/integration_test/`, Android instrumentation/emulator execution job अथवा inspected device acceptance result नहीं मिला। Python generation checks native class/channel compilation behavior और real OS lifecycle का end-to-end प्रमाण नहीं।
- **बाकी:** actual SQLCipher upgrade/interruption, attachment viewers, restore across install/device, notification permission/reboot, local OCR/voice और signed update installation। इसका अर्थ किसी बाहरी undocumented device test के कभी न होने का दावा नहीं है।
- **सुझाव:** synthetic-device acceptance record और targeted emulator/device integration coverage।

### CP-010 — Root README का local build क्रम fresh checkout के लिए अधूरा

- **Severity: Low · स्थिति: Static-confirmed documentation gap।**
- **संदर्भ:** `README.md:27`, `README.md:30`; `app/pubspec.yaml:53`, `app/pubspec.yaml:57`; `.github/workflows/main.yml:70`, `.github/workflows/main.yml:80`; `app/README.md:29`।
- Root README सीधे pub get/test/build बताता है। Checkout में Android host और दोनों referenced Hind TTF assets नहीं हैं; native channels generators से जुड़ते हैं। `app/README.md` यह अतिरिक्त workflow समझाता है, पर root quick-start इसे लागू नहीं कराता।
- **सुझाव:** root instructions को canonical bootstrap क्रम से जोड़ें; fresh-checkout local setup का हल्का validation रखें। इस audit में host/assets generate या डाउनलोड नहीं किए।

### CP-011 — “खाली रजिस्टर” eligibility में audit-only target भी अस्वीकार

- **Severity: Medium · स्थिति: Static-confirmed usability/recovery gap; guard intentional।**
- **संदर्भ:** `app/lib/utils/full_backup.dart:52`, `app/lib/utils/full_backup.dart:70`, `app/lib/utils/full_backup.dart:483`, `app/lib/utils/full_backup.dart:490`; `app/lib/screens/backup_screen.dart:300`, `app/lib/screens/backup_screen.dart:732`।
- Empty-target check cases तक सीमित नहीं, audit events सहित सभी backup tables देखता है। Fresh app में case न जोड़कर daily reminder सफलतापूर्वक सेट करने से `settings.updated` audit row बन सकती है; अब दिखाई देने वाला case register खाली होते हुए restore unavailable होता है। UI generic nonempty/pending-recovery संदेश देता है, offending table/reason नहीं।
- **सुझाव:** eligibility का स्पष्ट reason दिखाएँ और preserved existing audit के साथ अलग recovery/import strategy निर्धारित करें। Audit rows हटाना या existing-data guard bypass करना समाधान के रूप में इस audit में नहीं किया/प्रस्तावित है।
- **Validation:** zero business records + one settings audit event वाले target की restore UX जाँचें।

### CP-012 — मुख्य files में अत्यधिक coupling और repeated blocks

- **Severity: Low · स्थिति: Confirmed maintainability debt; runtime bug का प्रमाण नहीं।**
- **संदर्भ:** `app/lib/database/database_helper.dart:59`, `app/lib/screens/case_form_screen.dart:63`, `app/lib/screens/dak_form_screen.dart:1`, `app/lib/screens/pairvi_ai_screen.dart:1`; `.github/scripts/check_source_hygiene.py:24`।
- DB helper 3,289 lines, case form 3,129, Dak form 2,463, AI screen 2,365 lines हैं। Hygiene script ने 22 repeated 12-line windows advisory के रूप में बताए; कुछ interfaces/shared patterns हैं, 22 स्वतंत्र defects नहीं।
- **सुझाव:** आगामी functional fixes के दौरान transaction/workflow boundaries पर सीमित extraction करें; बड़े cosmetic rewrite को audit finding के नाम पर न मिलाएँ। कोई refactor इस phase में नहीं हुआ।

### Severity totals

| Critical | High | Medium | Low | Total |
|---:|---:|---:|---:|---:|
| 0 | 1 | 9 | 2 | 12 |

## 6. TODO / FIXME / placeholder / mock / अधूरापन

- Production Dart में explicit `TODO`, `FIXME`, `HACK`, `XXX`, `UnimplementedError`, “not implemented”/“coming soon” stub नहीं मिला। Marker न होना feature completeness का प्रमाण नहीं है।
- `app/lib/screens/cnr_lookup_screen.dart:45` का `input[placeholder*="CNR" i]` वास्तविक DOM selector है; अधूरा UI placeholder नहीं।
- Native `result.notImplemented()` केवल unknown channel methods का dispatch fallback है, supported OCR/vault/update/voice methods का mock नहीं।
- `app/lib/database/database_helper.dart:3258` का `insertSampleCases()` explicit demo-data helper है; normal DB operations का mock नहीं।
- Test files में Fake/injected transport/platform-channel responses अपेक्षित isolation हैं। इन्हें production integration पूर्ण होने का प्रमाण भी नहीं माना गया।
- “अभी कोई रिकॉर्ड नहीं”/“जानकारी उपलब्ध नहीं” जैसे UI empty/error states को अधूरा implementation नहीं गिना।
- वास्तविक अधूरापन CP-001/004/009 के integration/acceptance gaps और CP-002/006/007 के reliability bounds में है।

## 7. Features: implemented और बाकी कार्य

“Implemented” का अर्थ inspected source में UI → service/repository linkage मौजूद है; सभी rows के लिए device-certified “पूर्ण” का दावा नहीं। अलग acceptance evidence की सीमाएँ ऊपर लागू हैं।

| # | Functional area | Source में पूर्ण/जुड़ा भाग | अधूरा/असत्यापित भाग |
|---:|---|---|---|
| 1 | Dashboard/navigation/search | counts, quick actions, register filters, feature search | large-data/device behavior |
| 2 | Case register/lifecycle | create/edit, search, priority, archive/recycle, related cases | end-to-end lifecycle acceptance |
| 3 | Case forms/drafts | explicit review/save, durable drafts, activation, duplicate guards | interrupted save/device UI regression |
| 4 | Hearings/checklists/timeline | hearing entries, case updates, checklist, linked audit history | device concurrent/stale-state flows |
| 5 | Accused/person identity | separate person details, identity projection/import | representative real-format accuracy |
| 6 | Witnesses/summons | add/edit/archive, events, testimony/reminder data, draft/PDF | actual reminder lifecycle; legal-document approval manual |
| 7 | Tasks/calendar/notifications | tasks, dates, stable IDs, case/Dak calendar | CP-004, CP-005 |
| 8 | Dak register/forms | categories, fields, duplicate review, case links, export filters | representative category acceptance |
| 9 | Dak intake | multi-document/source retention, page scoping, reviewed commit | crash/retry on device |
| 10 | GD | source snapshots, drafts, enter/void/correction, PDF/copy | field acceptance and OS sharing/printing |
| 11 | OCR | bundled ML Kit bridge, Vision client, unified modes, crop/compress/PDF | real Hindi/handwriting/table accuracy; device benchmark |
| 12 | Smart paste/parsers/Self-Learning | case/Dak parser learning, typed review, local generic rules | learned-rule device persistence/backup acceptance; failure visibility |
| 13 | AI/chat/voice | local commands, Gemini/fallback/custom routing, ChatGPT plan service, consent | live account/provider/model entitlement, device speech service |
| 14 | CNR/eCourts import | official allowlist, visible DOM extraction, manual CAPTCHA workflow | current live DOM/device WebView compatibility |
| 15 | Reports/stats | Hindi shaped PDFs, selected columns, CSV/XLSX, counts | CP-003; long Hindi/large-table print checks |
| 16 | Database/migration/audit | version 21, staged migration, transactions, audit verification | real SQLCipher/interrupted upgrade acceptance |
| 17 | Vault/attachments | new encrypted writes, durable journals, previews, constrained deletion | legacy plaintext migration/retirement; external-viewer lifecycle |
| 18 | Backup/restore/preferences | portable backups, retention, inspection, manifest/row/link validation | CP-001/011; large datasets; cross-device restore acceptance |
| 19 | Settings/health/diagnostics | appearance, operator label, privacy-coded diagnostics, health UI | CP-002; app-level authentication intentionally absent |
| 20 | Updates/release/CI | manifest/version checks, APK digest/installer channel, signing/release guards | CP-006/008/009/010; ABI-aware update publication |

### Intentional limits / बाकी scope जिन्हें नए defects नहीं कहा गया

- **Self-Learning हमेशा ON:** `app/lib/services/case_parser_learning.dart:13`, `app/lib/utils/dak_auto_learning.dart:11`; case save के बाद hooks `app/lib/screens/case_form_screen.dart:2326`, Dak hooks `app/lib/screens/dak_form_screen.dart:1731` और intake save में हैं। Reset dialog स्पष्ट करता है कि सीखना सक्रिय रहेगा (`app/lib/screens/case_text_entry_dialog.dart:85`)।
- Learning offline generic labels पर bounded है; case rules अधिकतम 256 (`case_parser_learning.dart:17`), Dak rules भी bounded (`dak_learning.dart:314`)। Storage failure data save को rollback नहीं करता; fixed developer diagnostic लिख सकता है (`case_parser_learning.dart:351`, `dak_auto_learning.dart:183`)। ON का अर्थ हर input से rule सीखना अथवा unlimited rules नहीं। Failure visibility अगली acceptance समीक्षा में जाँची जाए।
- Existing plaintext DB migration के बाद जानबूझकर retain है (`database_helper.dart:425`); legacy attachments भी auto-rewrite नहीं होते (`attachment_vault_service.dart:9`)। सभी पुराने bytes encrypted हैं, ऐसा दावा उचित नहीं। Verified portable backup के बाद owner-approved retirement/migration workflow अलग काम है; यहाँ कोई deletion नहीं किया।
- App-level biometric/PIN authentication लागू नहीं है। `app_access_guard.dart:5` operator को optional self-declared attribution बताता है। केवल manifest biometric permission/FragmentActivity होने से authentication मौजूद नहीं माना गया। इसे अनघोषित required feature मानकर नया security defect नहीं जोड़ा।
- Backup limits: aggregate attachment bytes **40 MiB** (`backup_manifest.dart:58`), payload **64 MiB** (`full_backup.dart:77`); restore empty target पर है। इनसे बड़े operational register के backup की capacity strategy बाकी है।
- CI split APK बनाता है; updater universal asset contract पर है। Public universal build >100 MB होने पर workflow जानबूझकर रोकता है (`.github/workflows/main.yml:529`, `:538`)। यह fail-safe है; ABI-aware updater अभी बाकी है।
- Automatic scheduled/background backup job का active integration नहीं मिला; retained copies explicit export पर बनती हैं। Local copies अपने-आप off-device disaster recovery नहीं हैं।
- Real handwriting recognition और voice availability guaranteed नहीं; ONNX/custom handwriting model शामिल न होने की बात `app/README.md:22` में स्पष्ट है।

## 8. Tests और CI

### उपलब्ध tests

- `app/test`: **142 `*_test.dart` entry files**, **2 support files**, **24,916 lines**।
- Text inventory में **942 literal `test(...)`/`testWidgets(...)` call sites** मिले; यह executed test count नहीं है—loops/parameterization से वास्तविक संख्या अलग हो सकती है।
- Coverage areas: parser/learning, identity/duplicate handling, case forms/drafts, witness events, Dak intake/OCR/export, GD, backup manifests/restore, vault/storage, AI policy/routing/chat/voice mocks, Hindi PDF, UI/accessibility preferences, updates और diagnostics।
- Python suite: **28 `test_*.py` scripts उपलब्ध; 27 चलाए और PASS; 1 SKIPPED**। इसके अलावा source hygiene PASS। अर्थात locally executed **28 checks PASS**, test-count “942 passed” नहीं।
- Python checks में source assertions, generated-host contract checks और host SQLite regression cases हैं; वे Flutter widget suite/Android SQLCipher का स्थानापन्न नहीं।

### इस session के वास्तविक check परिणाम

| Script | परिणाम |
|---|---|
| `.github/scripts/test_android_manifest.py` | PASS |
| `.github/scripts/test_android_permissions.py` | PASS |
| `.github/scripts/test_app_update_contract.py` | PASS |
| `.github/scripts/test_backup_restore_picker.py` | PASS |
| `.github/scripts/test_case_archive_recycle_bin.py` | PASS |
| `.github/scripts/test_case_checklist.py` | PASS |
| `.github/scripts/test_case_drafts.py` | PASS |
| `.github/scripts/test_case_duplicate_detection.py` | PASS |
| `.github/scripts/test_case_priority_age.py` | PASS |
| `.github/scripts/test_case_related_cases.py` | PASS |
| `.github/scripts/test_case_timeline_audit.py` | PASS |
| `.github/scripts/test_case_transfer_reopen.py` | PASS |
| `.github/scripts/test_dak_intake_migration.py` | PASS |
| `.github/scripts/test_dak_migration.py` | PASS |
| `.github/scripts/test_dashboard_query.py` | PASS |
| `.github/scripts/test_dashboard_quick_actions.py` | PASS |
| `.github/scripts/test_dashboard_recent_activity.py` | PASS |
| `.github/scripts/test_gd_migration.py` | PASS |
| `.github/scripts/test_health_check_channel.py` | PASS |
| `.github/scripts/test_local_ocr_channel.py` | PASS |
| `.github/scripts/test_pairvi_tasks.py` | PASS |
| `.github/scripts/test_pdf_hindi_shaping.py` | PASS |
| `.github/scripts/test_portable_backup_contract.py` | PASS |
| `.github/scripts/test_related_record_schema.py` | PASS |
| `.github/scripts/test_release_signing_guard.py` | SKIPPED — temporary Git commits बनाता है; no-commit नियम रखा |
| `.github/scripts/test_s08_crash_recovery.py` | PASS |
| `.github/scripts/test_s09_diagnostics.py` | PASS |
| `.github/scripts/test_witness_entry_quick_actions.py` | PASS |
| `.github/scripts/check_source_hygiene.py` | PASS |

`check_source_hygiene.py`: 186 sources examined; no unresolved production imports; 22 repeated windows advisory। स्वतंत्र anchored import/part inventory में भी missing relative references 0 मिले।

**नहीं चलाया:** `flutter pub get`, `flutter analyze`, `flutter test`, `flutter build apk`, Gradle/instrumentation, live cloud/CNR requests, actual file viewer/printer और release publication। Flutter/Dart अनुपस्थित थे; downloads मना थे। Release-signing test का source पढ़ा और CI hook देखा, पर इसे चलाया नहीं क्योंकि यह temporary repository में commits बनाता है।

### CI source review

- एक workflow: `.github/workflows/main.yml`; push/PR/manual triggers, concurrency cancellation, 45-minute build timeout।
- Pinned action SHAs, Java 21, Flutter `3.50.2`; generated Android host, manifest/permission audits, native vault/health/voice/update/OCR wiring, Kotlin/NDK/desugaring configuration।
- Python regression/contract checks के बाद source hygiene, `flutter analyze --no-fatal-infos`, `flutter test`, release split-per-ABI build, APK size/hash report और artifact upload configured हैं।
- Signing secrets trusted main push/manual paths तक सीमित हैं; manual release tag validation और version/tag consistency checks हैं; public assets overwrite करने से इनकार है।
- Remote latest CI status/branch protection/secrets availability inspect नहीं की गई; “configured” को “आज सफल run” न समझें। कोई remote mutation नहीं हुई।

## 9. अगला audit phase

1. **Recovery पहले:** CP-001/002/011 के synthetic missing-key, corrupt-file, non-completing store और audit-only target scenarios; preserved-data recovery design का runtime सत्यापन।
2. **Reproducible toolchain:** approved existing Flutter/Android environment में bootstrap, lockfile resolution, fonts/native host generation, analyzer और पूरे Dart suite का evidence। इस phase में dependencies न डाउनलोड करने का नियम रखा गया।
3. **Device integration:** SQLCipher in-place upgrade, process kill at migration/attachment/restore boundaries, retry/rollback, low disk, missing document, actual vault preview/viewer और cross-device portable restore।
4. **Reminder acceptance:** deny/grant/resume/reboot/time change, stale daily counts, task complete/delete और imported/restored witness/Dak schedules।
5. **Imports/exports:** harmless formula-looking CSV, large row-density input, Excel merged cells/encoding, Hindi long-text pagination, XLSX cell limits और round-trip identities। CP-007 का memory profile actual limits के साथ करें।
6. **Providers/CNR/voice:** explicit synthetic consent के साथ supported accounts/endpoints/models और live eCourts DOM की जाँच; server/network cancellation और offline behavior। अभी कोई paid/live request नहीं किया गया।
7. **Large operational data:** paged register/search/report performance, append-only audit history के startup cost, 40/64 MiB backup limits, learning rule bounds और temp-file lifecycle।
8. **Release/update:** CP-006 stalled transfer, installer permission/signature/application-ID continuity, split/universal artifact contract और rollback-compatible upgrade।
9. **Acceptance evidence:** test coverage report, device/OS/ABI matrix, result logs और unresolved findings को ID से track करें। किसी source fix/schema migration/column addition की अनुमति इस audit से infer न करें।

## 10. पूरी production source inventory

सभी paths repository-relative हैं। `Lines` physical count है। `Types` declared named types हैं; `part` helper में type न हो तो `part/helper` है। Inventory membership का अर्थ हर line का manual verification नहीं; review depth §4 में स्पष्ट है।

| File | Lines | Types |
|---|---:|---|
| `app/lib/database/case_report_queries.dart` | 94 | _CaseReportQueries |
| `app/lib/database/dak_intake_repository.dart` | 736 | DakIntakeRepository |
| `app/lib/database/dak_repository.dart` | 674 | DakRepository |
| `app/lib/database/database_helper.dart` | 3,289 | DashboardSummary, StatItem, DatabaseHelper |
| `app/lib/database/gd_repository.dart` | 612 | GdRepository |
| `app/lib/database/related_record_schema.dart` | 65 | _RelatedRecordSchema |
| `app/lib/main.dart` | 951 | StartupRecoveryBlockedApp, _StartupRecoveryBlockedAppState, CourtPairviApp, MainShell, _MainShellState, _AppSearchDialog, _AppSearchDialogState, _AppSearchSelection, _CaseQuickActionPickerDialog, _CaseQuickActionPickerDialogState |
| `app/lib/models/case_audit_timeline_item.dart` | 229 | CaseAuditTimelineItem |
| `app/lib/models/case_checklist_item.dart` | 51 | CaseChecklistItem |
| `app/lib/models/case_draft.dart` | 41 | CaseDraft |
| `app/lib/models/case_model.dart` | 326 | CaseModel, HearingHistoryItem, AccusedItem, WitnessItem, AttachmentItem |
| `app/lib/models/case_register_tools.dart` | 64 | CaseRegisterTools |
| `app/lib/models/dak_intake.dart` | 132 | DakIntakeDraft, DakIntakeSource, DakIntakeBatch |
| `app/lib/models/dak_record.dart` | 729 | DakCategory, DakStatus, DakRecord, DakAttachment, DakSummary, DakFields |
| `app/lib/models/gd_report.dart` | 425 | GdReportStatus, GdSourceFilter, GdSourceCandidate, GdReportException, GdReportItem, GdReport |
| `app/lib/models/ocr_source_audit.dart` | 137 | OcrSourceSelection, OcrFieldAudit |
| `app/lib/models/officer_report_columns.dart` | 209 | OfficerReportGroup, OfficerReportColumn, OfficerReportColumns, OfficerReportRecord |
| `app/lib/models/pairvi_task.dart` | 60 | PairviTask, PairviTaskDraft |
| `app/lib/models/pending_summons_row.dart` | 64 | PendingSummonsRow |
| `app/lib/models/person_details.dart` | 47 | PersonDetails |
| `app/lib/models/witness_edit_plan.dart` | 20 | part/helper |
| `app/lib/models/witness_event.dart` | 151 | WitnessEvent |
| `app/lib/models/witness_overview.dart` | 134 | WitnessOverview |
| `app/lib/screens/backup_screen.dart` | 901 | BackupScreen, _BackupScreenState |
| `app/lib/screens/bulk_case_delete_screen.dart` | 90 | BulkCaseDeleteScreen, _BulkCaseDeleteScreenState |
| `app/lib/screens/calendar_screen.dart` | 462 | CalendarScreen, _CalendarScreenState |
| `app/lib/screens/case_date_tile.dart` | 30 | _CaseDateTile |
| `app/lib/screens/case_detail_screen.dart` | 1,680 | CaseDetailQuickAction, CaseDetailScreen, _CaseDetailScreenState, WitnessSummaryStatusDialog, _WitnessSummaryStatusDialogState |
| `app/lib/screens/case_form_drafts.dart` | 56 | _AccusedDraft, _WitnessDraft, CaseFormReadAccess |
| `app/lib/screens/case_form_mapping.dart` | 26 | _CaseFormMapping |
| `app/lib/screens/case_form_screen.dart` | 3,129 | CaseFormScreen, _CaseFormScreenState |
| `app/lib/screens/case_hearing_editor_dialog.dart` | 227 | CaseHearingEditorDialog, _CaseHearingEditorDialogState |
| `app/lib/screens/case_import_mapping_screen.dart` | 161 | CaseImportMappingScreen, _CaseImportMappingScreenState |
| `app/lib/screens/case_import_review_screen.dart` | 364 | CaseImportReviewScreen, _CaseImportReviewScreenState |
| `app/lib/screens/case_text_entry_dialog.dart` | 153 | CaseTextEntryDialog, _CaseTextEntryDialogState |
| `app/lib/screens/case_witness_editor_dialog.dart` | 223 | CaseWitnessEditorDialog, _CaseWitnessEditorDialogState |
| `app/lib/screens/chatgpt_conversation_screen.dart` | 154 | ChatGptConversationScreen, _ChatGptConversationScreenState |
| `app/lib/screens/chatgpt_plan_settings_screen.dart` | 311 | ChatGptPlanSettingsActions, ChatGptPlanSettingsScreen, _ChatGptPlanSettingsScreenState |
| `app/lib/screens/cloud_ocr_settings_screen.dart` | 137 | CloudOcrSettingsScreen, _CloudOcrSettingsScreenState |
| `app/lib/screens/cnr_lookup_screen.dart` | 154 | CnrLookupScreen, _CnrLookupScreenState |
| `app/lib/screens/dak_case_picker.dart` | 109 | _DakCasePicker, _DakCasePickerState |
| `app/lib/screens/dak_detail_screen.dart` | 518 | DakDetailScreen, _DakDetailScreenState |
| `app/lib/screens/dak_document_card.dart` | 60 | _DakDocumentCard |
| `app/lib/screens/dak_export_screen.dart` | 378 | DakExportScreen, _DakExportScreenState |
| `app/lib/screens/dak_form_mapping.dart` | 26 | _DakFormMapping |
| `app/lib/screens/dak_form_screen.dart` | 2,463 | DakFormPersistence, DakFormScreen, _DakFormScreenState |
| `app/lib/screens/dak_intake_screen.dart` | 1,217 | DakIntakeScreen, _DakIntakeScreenState |
| `app/lib/screens/dak_learning_screen.dart` | 163 | DakLearningScreen, _DakLearningScreenState |
| `app/lib/screens/dak_person_editor.dart` | 157 | DakIdentityField, _DakIdentityFieldState |
| `app/lib/screens/dak_screen.dart` | 847 | DakScreen, _DakScreenState |
| `app/lib/screens/dak_smart_preview.dart` | 134 | DakSmartPreview, _DakSmartPreviewState |
| `app/lib/screens/dak_source_selection.dart` | 165 | DakSourceSelection, _DakSourceSelectionState |
| `app/lib/screens/dak_widgets.dart` | 218 | DakRecordTile |
| `app/lib/screens/gd_editor_screen.dart` | 943 | GdEditorScreen, _GdEditorScreenState, _GdEntryConfirmation, _GdEntryDialog, _GdEntryDialogState, _GdVoidDialog, _GdVoidDialogState |
| `app/lib/screens/gd_screen.dart` | 264 | GdScreen, _GdScreenState |
| `app/lib/screens/gd_sentence_template_editor.dart` | 99 | GdSentenceTemplateEditor, _GdSentenceTemplateEditorState |
| `app/lib/screens/gd_source_picker.dart` | 369 | GdSourceChoice, GdSourcePicker, _GdSourcePickerState |
| `app/lib/screens/gd_ui.dart` | 92 | GdUiActions |
| `app/lib/screens/home_screen.dart` | 769 | HomeScreen, _HomeScreenState |
| `app/lib/screens/local_ocr_setup.dart` | 92 | LocalOcrSetup, _LocalOcrSetupState |
| `app/lib/screens/ocr_photo_review.dart` | 280 | part/helper |
| `app/lib/screens/ocr_session_access.dart` | 60 | OcrSessionAccess |
| `app/lib/screens/officer_report_column_picker.dart` | 71 | OfficerReportColumnPicker, _OfficerReportColumnPickerState |
| `app/lib/screens/officer_report_screen.dart` | 400 | OfficerReportScreen, _OfficerReportScreenState |
| `app/lib/screens/pairvi_ai_fallback_settings.dart` | 404 | PairviFallbackSettingsScreen, _ProviderCard, _ProviderCardState, _CustomProviderCard, _CustomProviderCardState |
| `app/lib/screens/pairvi_ai_form.dart` | 187 | part/helper |
| `app/lib/screens/pairvi_ai_policy_editor.dart` | 142 | PairviPolicyEditor, _PairviPolicyEditorState |
| `app/lib/screens/pairvi_ai_screen.dart` | 2,365 | PairviAiSelection, PairviAiScreenResult, _TurnStatus, _AiRequest, _AiTurn, PairviAiScreen, _PairviAiScreenState |
| `app/lib/screens/pairvi_ai_settings_screen.dart` | 554 | PairviAiSettingsScreen, _PairviAiSettingsScreenState |
| `app/lib/screens/pairvi_task_editor_dialog.dart` | 286 | PairviTaskEditorDialog, _PairviTaskEditorDialogState |
| `app/lib/screens/pending_summons_screen.dart` | 389 | PendingSummonsScreen, _PendingSummonsScreenState, _PendingSummonsPreview, _PendingSummonsPreviewState |
| `app/lib/screens/register_screen.dart` | 1,918 | RegisterFilter, RegisterScreen, _RegisterScreenState, _RegisterFiltersDialog, _RegisterFiltersDialogState |
| `app/lib/screens/stats_screen.dart` | 233 | StatsScreen, _StatsScreenState |
| `app/lib/screens/unified_ocr_settings.dart` | 82 | UnifiedOcrSettingsCard, _UnifiedOcrSettingsCardState |
| `app/lib/screens/witness_history_screen.dart` | 908 | WitnessHistoryScreen, _WitnessHistoryScreenState, WitnessHistoryActions, WitnessEventStatusChoices, WitnessIdentityCard, WitnessHistoryEntryCard |
| `app/lib/screens/witness_overview_screen.dart` | 357 | WitnessOverviewScreen, _WitnessOverviewScreenState |
| `app/lib/screens/witness_summons_draft_screen.dart` | 91 | WitnessSummonsDraftScreen, _WitnessSummonsDraftScreenState |
| `app/lib/services/app_access_guard.dart` | 65 | OperatorSettings, OperatorControls, _OperatorControlsState |
| `app/lib/services/app_update_service.dart` | 302 | AppUpdateRelease, AppUpdateDownloadProgress, AppUpdateInstallResult, AppUpdateService |
| `app/lib/services/attachment_vault_service.dart` | 73 | AttachmentVaultService |
| `app/lib/services/audit_trail_service.dart` | 220 | AuditTrailService |
| `app/lib/services/backup_restore_file_service.dart` | 104 | BackupRestoreFileService |
| `app/lib/services/case_import_document.dart` | 237 | ImportCellMerge, CaseImportDocument |
| `app/lib/services/case_import_draft.dart` | 57 | CaseImportDraft |
| `app/lib/services/case_import_merge.dart` | 474 | CaseImportMerge, CaseImportResult |
| `app/lib/services/case_import_people.dart` | 190 | ImportedCasePerson |
| `app/lib/services/case_parser_learning.dart` | 466 | CaseParserLearning, CaseFormParser |
| `app/lib/services/case_spreadsheet_headers.dart` | 50 | _CaseSpreadsheetHeaders |
| `app/lib/services/case_spreadsheet_import.dart` | 719 | CaseImportRow, CaseImportMapping, CaseImportPreview, CaseSpreadsheetImport |
| `app/lib/services/case_spreadsheet_source.dart` | 117 | _CaseSpreadsheetSource |
| `app/lib/services/case_text_entry.dart` | 1,118 | CaseTextResult, CaseTextEntry, _PersonText |
| `app/lib/services/case_text_learning_labels.dart` | 24 | _CaseTeachableLabels |
| `app/lib/services/case_text_scalar_fields.dart` | 30 | _CaseScalarFields |
| `app/lib/services/chatgpt_plan_service.dart` | 762 | _ChatGptPlanSecureStore, ChatGptPlanException, ChatGptPlanSelection, ChatGptPlanProfile, ChatGptPlanModel, ChatGptPlanService |
| `app/lib/services/cloud_vision_ocr.dart` | 260 | CloudOcrException, CloudVisionSettings, CloudVisionResult, CloudOcrSession, CloudVisionOcr |
| `app/lib/services/cnr_case_import.dart` | 638 | CnrCaseImport, _CnrPartyRows |
| `app/lib/services/cnr_dom_extract.dart` | 202 | part/helper |
| `app/lib/services/dak_export_service.dart` | 395 | DakExportFormat, DakExportPreferences, DakExportService |
| `app/lib/services/dak_intake_service.dart` | 981 | DakIntakeSourcePage, DakIntakeCandidate, DakIntakeService |
| `app/lib/services/dak_reminder_service.dart` | 34 | DakReminderService |
| `app/lib/services/dak_witness_contact.dart` | 62 | DakWitnessContact |
| `app/lib/services/document_vault_storage.dart` | 497 | _PlatformVaultCryptoBridge, VaultKeysetManager, VaultStoredFile, VaultPreviewFile, DocumentVaultStorage |
| `app/lib/services/gd_export.dart` | 105 | GdExport |
| `app/lib/services/local_ocr.dart` | 128 | LocalOcrException, LocalOcrService, LocalOcrSession |
| `app/lib/services/ocr_ai_evidence.dart` | 372 | OcrAiEvidence, _PageEvidence |
| `app/lib/services/ocr_workflow_error.dart` | 19 | OcrWorkflowError |
| `app/lib/services/officer_table_export.dart` | 37 | OfficerTableExport |
| `app/lib/services/pairvi_ai.dart` | 1,004 | PairviAiValue, PairviAiPerson, PairviAiCase, PairviAiPlan, PairviAiAttachment, PairviAiHistoryTurn, PairviAiCancellation, PairviAiClient |
| `app/lib/services/pairvi_ai_context.dart` | 261 | PairviAiSuggestion, PairviAiContext |
| `app/lib/services/pairvi_ai_decoder.dart` | 251 | PairviAiDecoder |
| `app/lib/services/pairvi_ai_dispatch.dart` | 26 | PairviAiDispatch |
| `app/lib/services/pairvi_ai_errors.dart` | 33 | PairviAiErrorCode, PairviAiException |
| `app/lib/services/pairvi_ai_fallback.dart` | 627 | PairviFallbackProvider, PairviCustomAiConfig, PairviFallbackSettings, PairviFallbackClient |
| `app/lib/services/pairvi_ai_form_policy.dart` | 138 | PairviAiFormPolicy |
| `app/lib/services/pairvi_ai_fusion.dart` | 406 | PairviAiMode, PairviAiProvider, PairviAiPolicy, PairviAiPolicySettings, PairviAiParallel, PairviProviderResult, PairviFieldAlternative, PairviCaseComparison, PairviFusionResult, PairviAiFusion |
| `app/lib/services/pairvi_ai_local_commands.dart` | 205 | PairviLocalCommands |
| `app/lib/services/pairvi_ai_registry.dart` | 266 | PairviAiAction, PairviAiForm, PairviAiRegistry |
| `app/lib/services/pairvi_ai_scan_upload.dart` | 205 | PairviAiScanUpload |
| `app/lib/services/pairvi_ai_settings.dart` | 239 | _PairviAiSecureStore, PairviAiSavedSelection, PairviAiSettings |
| `app/lib/services/pairvi_ai_transport.dart` | 81 | PairviAiModel, PairviAiHttpResponse, _PairviAiHttpTransport |
| `app/lib/services/unified_ocr.dart` | 181 | UnifiedOcrMode, UnifiedOcrSettings, UnifiedOcrSession |
| `app/lib/services/witness_contact.dart` | 31 | WitnessContact |
| `app/lib/services/witness_reminder_service.dart` | 23 | WitnessReminderService |
| `app/lib/services/witness_summons_draft.dart` | 82 | WitnessSummonsDraft |
| `app/lib/ui/app_action_tile.dart` | 139 | AppActionTile |
| `app/lib/ui/app_actions.dart` | 257 | AppActionSpec, AppActionRegistry |
| `app/lib/ui/app_choices.dart` | 610 | AppChoiceOption, AppChoiceGroup, _ChoiceRows, _ChoiceRowsParentData, _RenderChoiceRows, AppMultiChoiceGroup, AppChoiceField, _ChoiceResult, _ChoiceSheet, _ChoiceSheetState, _ChoiceHeading, _ChoiceError, _ChoiceTile |
| `app/lib/ui/app_fields.dart` | 170 | AppFieldType, AppFieldSpec, AppFieldRegistry |
| `app/lib/ui/app_theme.dart` | 401 | HindTextTheme, AppTheme, AppTextSize, _AppPreferenceTextScaler, AppAppearance, AppTextPreference, AppAppearancePicker, _AppAppearancePickerState |
| `app/lib/ui/register_table.dart` | 294 | RegisterTableSettings, RegisterViewControls, _ColumnDialog, _ColumnDialogState, RegisterTable, _RegisterTableState |
| `app/lib/utils/attachment_storage.dart` | 44 | AttachmentStorage |
| `app/lib/utils/backup_manifest.dart` | 298 | BackupInspection, BackupManifest, _HashCountingSink |
| `app/lib/utils/backup_stream_crypto.dart` | 62 | MethodChannelBackupStreamingCrypto |
| `app/lib/utils/case_identity.dart` | 49 | CaseIdentity |
| `app/lib/utils/constants.dart` | 77 | AppConstants |
| `app/lib/utils/dak_auto_learning.dart` | 208 | DakAutoLearning |
| `app/lib/utils/dak_category_engine.dart` | 204 | _DakCategoryEngine |
| `app/lib/utils/dak_court_match.dart` | 29 | DakCourtMatch |
| `app/lib/utils/dak_fact_engine.dart` | 540 | _DakFactEngine |
| `app/lib/utils/dak_field_policy.dart` | 68 | _DakFieldPolicy |
| `app/lib/utils/dak_identity.dart` | 318 | DakIdentity |
| `app/lib/utils/dak_identity_engine.dart` | 444 | _DakIdentityEngine |
| `app/lib/utils/dak_learning.dart` | 402 | DakLearning |
| `app/lib/utils/dak_mapping_engine.dart` | 52 | _DakMappingEngine |
| `app/lib/utils/dak_ocr_parser.dart` | 478 | DakOcrParser, DakLabelledValue |
| `app/lib/utils/dak_ocr_result.dart` | 84 | DakOcrResult |
| `app/lib/utils/dak_page_selection.dart` | 35 | part/helper |
| `app/lib/utils/dak_paste_text.dart` | 900 | DakPasteLetter, DakPasteText |
| `app/lib/utils/dak_person_edit.dart` | 102 | DakPersonEdit |
| `app/lib/utils/dak_person_identity.dart` | 222 | DakPersonIdentity |
| `app/lib/utils/dak_quick_edit.dart` | 32 | DakQuickEdit |
| `app/lib/utils/dak_search.dart` | 58 | DakSearch |
| `app/lib/utils/diagnostics_service.dart` | 221 | DiagnosticErrorCode, DiagnosticComponent, DiagnosticMetadata, _PendingDiagnosticEvent, DiagnosticsService |
| `app/lib/utils/flexible_paste_text.dart` | 374 | PastePart, PasteLine, PasteTable, FlexiblePasteText |
| `app/lib/utils/full_backup.dart` | 1,167 | FullBackup |
| `app/lib/utils/gd_sentence_templates.dart` | 172 | GdSentenceTemplates |
| `app/lib/utils/gd_text_builder.dart` | 217 | GdTextBuilder |
| `app/lib/utils/google_api_key.dart` | 22 | GoogleApiKey |
| `app/lib/utils/health_check_service.dart` | 313 | HealthCheckStatus, HealthCheckItem, HealthCheckService |
| `app/lib/utils/legal_alias_parser.dart` | 169 | LegalPersonIdentity, LegalAliasParser |
| `app/lib/utils/ncrb_ocr_parser.dart` | 717 | _NcrbPage, _NcrbParser |
| `app/lib/utils/notification_helper.dart` | 239 | NotificationHelper |
| `app/lib/utils/ocr_document_crop.dart` | 146 | OcrDocumentCrop |
| `app/lib/utils/ocr_helper.dart` | 355 | OcrHelper |
| `app/lib/utils/ocr_image_tools.dart` | 228 | OcrImageTools |
| `app/lib/utils/ocr_page_layout.dart` | 447 | OcrTextBox, OcrPageLayout, _OcrBand |
| `app/lib/utils/officer_report_pdf.dart` | 169 | OfficerReportBand, OfficerReportPdf |
| `app/lib/utils/parser_conflicts.dart` | 21 | ParserConflicts |
| `app/lib/utils/parser_date_engine.dart` | 44 | _ParserDateEngine |
| `app/lib/utils/parser_learning_queue.dart` | 19 | ParserLearningQueue |
| `app/lib/utils/parser_number_engine.dart` | 30 | _ParserNumberEngine |
| `app/lib/utils/parser_person_match.dart` | 32 | ParserPersonMatch |
| `app/lib/utils/paste_learning_label.dart` | 34 | PasteLearningLabel |
| `app/lib/utils/pdf_ocr_document.dart` | 166 | PdfOcrException, PdfOcrDocument |
| `app/lib/utils/pdf_typography.dart` | 179 | PdfTypography |
| `app/lib/utils/pending_summons_pdf.dart` | 50 | PendingSummonsPdf |
| `app/lib/utils/portable_backup_service.dart` | 801 | PortableBackupService, _HeaderInfo, _OpenedPayload |
| `app/lib/utils/portable_preferences.dart` | 98 | PortablePreferences |
| `app/lib/utils/printed_ocr_page_engine.dart` | 453 | _PrintedPageEngine |
| `app/lib/utils/printed_ocr_parser.dart` | 680 | OcrDocumentHint, OcrScanCancelled, OcrCandidate, OcrPagePreview, OcrPageImage, OcrDraft, PrintedOcrParser |
| `app/lib/utils/scan_compression.dart` | 130 | ScanUploadCopy, ScanCompressionException, ScanCompression |
| `app/lib/utils/secure_settings.dart` | 87 | _FlutterSecureValueStore, SecureSettings |
| `app/lib/utils/smart_parser_core.dart` | 117 | SmartParserCore |
| `app/lib/utils/tink_file_channel.dart` | 16 | TinkFileChannel |
| `app/lib/utils/universal_parser_labels.dart` | 130 | UniversalParserLabels |
| `app/lib/widgets/app_update_card.dart` | 231 | AppUpdateCard, _AppUpdateCardState |

## 11. Audit integrity / handoff

- Audit baseline HEAD और source counts ऊपर स्थिर हैं। Final checks में tracked source/CI/schema diff शून्य होना आवश्यक है; केवल दो नए audit Markdown files अपेक्षित हैं।
- Progress handoff: `COURT_PAIRVI_AUDIT_PROGRESS.md`। Quota/interruption की स्थिति में यह baseline, completed checks और remaining work सुरक्षित रखता है; full report में findings और inventory भी हैं।
- Production source नहीं बदला; database columns नहीं जोड़े; Self-Learning बंद नहीं किया; कोई commit/push नहीं। Phase-2 fixes इस report का हिस्सा नहीं हैं।


---

## 12. Phase-2 deep audit — baseline, निष्कर्ष और सीमाएँ

**दिनांक: 30 दिसंबर 2026 · स्थिति: source-level deep review पूर्ण; live/device acceptance लंबित।**

**नई findings: CP-013–CP-021 — 9 (Critical 0, High 1, Medium 8, Low 0)।**
**सम्मिलित CP-001–CP-021: 21 (Critical 0, High 2, Medium 17, Low 2)।**

Phase-1 के §§1–11 ऐतिहासिक baseline हैं; उनकी 12 findings बदली/फिर से नहीं गिनी गईं। HEAD अभी भी `55d50e604d1fcbb97a4818afec56f904573b6b6e` है। पुराने global inventory, TODO scan और 27-script suite को दोहराया नहीं। Review migration/restore transaction boundaries, native bridge callers, lifecycle, category mappings, parser/provider fusion और downstream consumers तक बढ़ाया गया।

**प्रतिबंध पूरे रखे:** केवल इस report और progress file को बदला; source/test/CI files, settings, database और columns अपरिवर्तित। कोई commit/push या dependency download नहीं। Self-Learning ON रखने वाले flows नहीं बदले। App Lock, Screenshot Protection अथवा नए AI-warning flows का प्रस्ताव नहीं है। सभी fixes आगे के implementation के सुझाव हैं, इस phase में लागू नहीं किए गए।

**साक्ष्य के तीन स्तर:**

1. **Source-confirmed:** exact caller/callee और failure ordering में दिखने वाला gap।
2. **Host evidence:** disposable files/SQLite में सीमित interruption example, extracted SQL constraints, अथवा source/control-flow model। यह actual Dart method/plugin execution नहीं।
3. **Live/device pending:** Android/SQLCipher/ML Kit/provider account/eCourts पर acceptance। कोई वास्तविक account/token/document इस्तेमाल या cloud request नहीं किया गया। Flutter/Dart SDK की Phase-1 सीमा बनी हुई है। Provider code होने को live entitlement/availability का प्रमाण नहीं माना।

### 12.1 CP-013 — Legacy attachment rename filesystem और DB के बीच crash-safe नहीं

- **Severity: Medium · Evidence: source-confirmed + P2-01 disposable filesystem/SQLite boundary।**
- **File/lines:** `app/lib/screens/case_form_screen.dart:1938`, `app/lib/screens/case_form_screen.dart:1944`, `app/lib/screens/case_form_screen.dart:1948`, `app/lib/screens/case_form_screen.dart:1974`; `app/lib/database/database_helper.dart:2865`।
- **Trigger:** legacy saved attachment का वास्तविक file rename सफल हो जाए, फिर DB path update से पहले process बंद हो। In-process catch rollback करने की कोशिश करता है, पर process death पर catch नहीं चलता। Existing write/delete journals rename operation दर्ज नहीं करते।
- **प्रभाव:** DB पुराने path पर रहता है, bytes नए path पर; attachment unavailable और नई file app reference से orphan हो सकती है। Bytes मिटने का दावा नहीं, पर user का document खोलना/backup export प्रभावित हो सकता है। नए vault files का metadata-only rename इस विशेष gap से बचता है।
- **समाधान:** legacy files के लिए भी display-name-only rename और immutable physical path रखें; वैकल्पिक रूप से मौजूदा recovery mechanism में durable rename/reconcile design करें। नए DB columns आवश्यक नहीं।
- **Validation:** rename-before-DB तथा DB-failure boundaries, restart और subsequent backup/open। Host probe ने केवल दोनों actions के बीच की अवस्था दिखाई; Android process-kill test बाकी है।

### 12.2 CP-014 — Failed restore staging पीछे journal/artifacts छोड़कर retry रोक सकता है

- **Severity: Medium · Evidence: source-confirmed + P2-03 extracted journal schema।**
- **File/lines:** `app/lib/utils/full_backup.dart:973`, `app/lib/utils/full_backup.dart:1015`, `app/lib/utils/full_backup.dart:1029`; `app/lib/database/database_helper.dart:1560`, `app/lib/database/database_helper.dart:1584`, `app/lib/database/database_helper.dart:1850`; `app/lib/utils/full_backup.dart:27`।
- **Trigger:** पहला restore attachment durable `ready` बने, अगली file पर I/O failure अथवा बाद की row transaction failure हो। Staging अलग transactions में होती है; restore method में उसी attempt की staged IDs की unwind/resume handling नहीं है।
- **प्रभाव:** restored cases शून्य रह सकते हैं, पर pending/ready journal entries बचती हैं। अगला restore preflight और backup export unresolved writes पर रुकते हैं। Startup unassigned files सुरक्षित रखता है, लेकिन failed restore को resume/rollback करने का backup-screen flow नहीं देता। सामान्य unassigned-document recovery मौजूद है; उसे restore-attempt recovery न समझें।
- **समाधान:** attempt-owned reserved IDs को track कर caught failure पर केवल उसी attempt की uncommitted copies unwind करें; restart के लिए explicit safe resume/discard handoff दें। Existing user documents और committed rows preserve करें; audit-only/blocked target की strategy CP-001/011 के साथ मिलाएँ। कोई blanket delete या guard bypass नहीं।
- **अलग finding क्यों:** CP-001 startup navigation और CP-011 target eligibility हैं; यह **restore के भीतर partial failure का cleanup/ownership gap** है।

### 12.3 CP-015 — Reminder rebuild पहले सभी पुराने schedules हटाता है

- **Severity: Medium · Evidence: source-confirmed + P2-04 control-flow model।**
- **File/lines:** `app/lib/utils/notification_helper.dart:138`, `app/lib/utils/notification_helper.dart:140`, `app/lib/utils/notification_helper.dart:155`, `app/lib/utils/notification_helper.dart:188`, `app/lib/utils/notification_helper.dart:191`, `app/lib/utils/notification_helper.dart:206`।
- **Trigger:** witness/Dak reconciliation शुरू हो; पुराने matching payload schedules cancel हों; desired schedules में पहले या बीच के `zonedSchedule` पर exception हो। Loop abort हो जाता है; पुरानी बाकी valid schedules पहले ही हट चुकी होती हैं।
- **प्रभाव:** temporary failure से unrelated valid reminders भी गायब हो सकते हैं, जबकि DB में dates सही हैं। Plugin operations atomic नहीं हैं।
- **समाधान:** stable IDs के आधार पर desired-vs-existing reconciliation; eligible additions/replacements की सफलता track करके obsolete IDs हटाएँ; per-item failure से दूसरे reminders को बचाएँ। Permission revocation पर cancellation और stale/done record cleanup का contract अलग बनाए रखें।
- **अलग finding क्यों:** CP-004 में reconciliation entry points छूटे हैं; यहाँ **reconciliation मौजूद होकर partial failure में schedules खोती है**। Boot/Doze व्यवहार का वास्तविक प्रमाण अलग चाहिए।

### 12.4 CP-016 — AI combined fusion साझा FIR को समान court case मान सकती है

- **Severity: Medium · Evidence: source-confirmed + P2-05 matching-predicate model।**
- **File/lines:** `app/lib/services/pairvi_ai_fusion.dart:310`, `app/lib/services/pairvi_ai_fusion.dart:320`, `app/lib/services/pairvi_ai_fusion.dart:326`, `app/lib/services/pairvi_ai_fusion.dart:375`, `app/lib/services/pairvi_ai_fusion.dart:394`; comparison `app/lib/utils/case_identity.dart:38`, `app/lib/services/case_import_merge.dart:96`।
- **Trigger/example:** provider A `case_no=101/2026, court=CJM-1, crime_no=17, year=2026, thana=fixture station` देता है। Provider B केवल वही FIR/year/thana और अतिरिक्त `sections` देता है, court/case number नहीं। `_matches` उन्हें जोड़ता है क्योंकि missing identities को conflicting नहीं माना और FIR branch true है। Shared FIR से अलग court cases बन सकते हैं। Unique reciprocal matching इस दो-provider/एक-record example को नहीं रोकता।
- **प्रभाव:** B का extra field A के court case में combined suggestion बन सकता है, बिना explicit field conflict के। User review/save gate अभी भी है; automatic DB mutation का दावा नहीं।
- **समाधान:** cross-provider fill के लिए verified CNR या उपयुक्त complete court-case identity माँगें; partial FIR-only result को अलग unmatched proposal रखें। Database/import identity semantics और AI/OCR fusion में साझा conservative policy रखें; field columns न बढ़ाएँ।
- **Validation:** एक FIR के दो court cases, एक provider की missing identity, same-page multi-case input, और अलग explicit CNR।

### 12.5 CP-017 — वैध Self-Learning बढ़ने से पूरा portable backup बंद हो सकता है

- **Severity: High · Evidence: source-confirmed bound mismatch + P2-06 reproducible size fixture।**
- **File/lines:** `app/lib/utils/dak_learning.dart:17`, `app/lib/utils/dak_learning.dart:18`, `app/lib/utils/dak_learning.dart:58`, `app/lib/utils/dak_learning.dart:114`, `app/lib/utils/dak_learning.dart:314`; `app/lib/utils/portable_backup_service.dart:140`, `app/lib/utils/portable_backup_service.dart:217`; `app/lib/utils/backup_manifest.dart:141`, `app/lib/utils/backup_manifest.dart:147`।
- **Trigger:** valid Dak rules JSON 16,000 से बड़ा, 64,000 तक हो। Learning store इसे स्वीकार करता है, exporter इसे `dakParserRules` में पूरा रखता है; exported backup के mandatory `inspect` में manifest validator उस rules string को 16,000 पर reject करता है।
- **साक्ष्य:** 256 unique, generic ASCII court-label rules, प्रत्येक label 48 characters और target `court_name`। Compact JSON **16,410 characters**; current `validRule`/category allowlist/rule count/64,000 bound के भीतर, लेकिन backup rule-field cap से बाहर। ASCII fixture में Python और Dart string character units का अंतर लागू नहीं होता। Fixture के बाद actual Dart exporter नहीं चलाया गया।
- **प्रभाव:** user का case/Dak data valid और backup size छोटा होने पर भी नया **पूरा backup** नहीं बनता। Export verification से पहले older copies rotate नहीं होतीं—पुराने backups का तत्काल deletion इस finding का दावा नहीं।
- **समाधान:** learner/exporter/manifest/restore की rules size policy एक करें और settings को consistent validated representation दें। Self-Learning बंद करना, valid rules घटाना या DB columns जोड़ना समाधान नहीं। Boundary tests 15,999/16,000/16,001 तथा maximum valid dictionary के साथ करें।

### 12.6 CP-018 — Duplicate raw Dak rules field portable-rule validator को bypass करता है

- **Severity: Medium · Evidence: source-confirmed + P2-07 validator-path example।**
- **File/lines:** `app/lib/utils/portable_preferences.dart:29`, `app/lib/utils/portable_preferences.dart:34`; `app/lib/utils/portable_backup_service.dart:140`, `app/lib/utils/portable_backup_service.dart:141`, `app/lib/utils/portable_backup_service.dart:327`; `app/lib/utils/backup_manifest.dart:141`; `app/lib/utils/dak_learning.dart:58`, `app/lib/utils/dak_learning.dart:69`।
- `preferences` के Dak rules को strict `safePortableLabel` validator जाँचता है। साथ ही अलग raw `dakParserRules = DakLearning.encode()` export होता है; manifest इस field का केवल type/size देखता है और restore सीधे `DakLearning.decode(...).save()` करता है।
- **उदाहरण:** कोई manual scalar label जैसे काल्पनिक `राम न्यायालय` broad `validLabel` में legal-word condition पूरी कर सकता है; automatic/portable generic-vocabulary validator इसे reject करेगा। Strict preferences path उसे छोड़े, फिर भी duplicate raw path उसे migrate कर देता है। यह credentials के leak या live attack का दावा नहीं; घोषित generic-rule portability boundary की असंगति है।
- **प्रभाव:** नए device पर ऐसी rule mappings पहुँच सकती हैं जिन्हें canonical portable validator अस्वीकार करता है; parser mapping policy source/destination में असंगत रहती है।
- **समाधान:** एक canonical export/restore validator और rules representation रखें; legacy field पढ़ते समय भी वही validation लगाएँ। Valid local/manual rules की policy स्पष्ट और symmetric हो; automatic learning ON रखें। नए DB fields/नए चेतावनी dialogs आवश्यक नहीं।

### 12.7 CP-019 — Vault health check retained Dak intake sources को नहीं जाँचता

- **Severity: Medium · Evidence: source-confirmed + P2-08 persisted-source coverage check।**
- **File/lines:** `app/lib/utils/health_check_service.dart:280`, `app/lib/utils/health_check_service.dart:282`, `app/lib/utils/health_check_service.dart:289`; `app/lib/database/dak_intake_repository.dart:71`, `app/lib/database/dak_intake_repository.dart:637`; `app/lib/utils/full_backup.dart:991`।
- Vault health query case attachments और saved Dak attachments तक सीमित है; `dak_intake_sources` के retained encrypted originals छूटते हैं। ये drafting/retry और full backup के वास्तविक inputs हैं।
- **Trigger/प्रभाव:** intake-only original missing/unreadable हो, दूसरे attachment tables खाली/ठीक हों; vault check failure count में इसे नहीं गिनता, पर intake commit या backup बाद में fail कर सकता है। यह केवल missing instrumentation नहीं, health feature की scope inconsistency है।
- **समाधान:** same bounded vault-availability checks में retained intake sources शामिल करें; duplicate paths/IDs का consistent ownership check और scoped failure result दें। Automatically orphan files delete न करें।
- **Device pending:** actual native readability/error injection; host probe ने query coverage और persisted row की उपस्थिति जाँची।

### 12.8 CP-020 — Retention preference बदलते ही existing backups prune होते हैं

- **Severity: Medium · Evidence: source-confirmed + P2-09 ordering model।**
- **File/lines:** `app/lib/screens/backup_screen.dart:779`, `app/lib/screens/backup_screen.dart:795`; `app/lib/utils/portable_backup_service.dart:92`, `app/lib/utils/portable_backup_service.dart:101`, `app/lib/utils/portable_backup_service.dart:104`, `app/lib/utils/portable_backup_service.dart:116`, `app/lib/utils/portable_backup_service.dart:664`।
- UI कहता है preference **आगे बनाए जाने वाले** backups पर लागू होगी। Setter तत्काल `_rotateBackups()` बुलाकर पहले से मौजूद copies हटाता है; नया successful export जरूरी नहीं। Selection filename/mtime से है, file content की verification से नहीं।
- **प्रभाव:** user केवल setting घटाकर पुराने recovery points खो सकता है। यदि newest file बाद में corrupt हुई हो, mtime-only ordering older valid copy हटाकर unreadable newer copy बचा सकती है। Corruption scenario host ordering model है, किसी वास्तविक backup पर प्रयोग नहीं।
- **समाधान:** preference save पर केवल preference बदलें; next successful, verified new export के बाद existing rotation चलाएँ। इससे UI contract और “new verified copy before prune” guarantee मिलेंगे। कोई नया DB column आवश्यक नहीं।

### 12.9 CP-021 — Startup audit verification पूरी history memory में लेती है

- **Severity: Medium · Evidence: source-confirmed unbounded allocation + P2-10 bounded SQL sample।**
- **File/lines:** `app/lib/services/audit_trail_service.dart:43`, `app/lib/services/audit_trail_service.dart:125`, `app/lib/services/audit_trail_service.dart:126`; `app/lib/database/database_helper.dart:180`, `app/lib/database/database_helper.dart:183`; `app/lib/main.dart:35`।
- Append-only history हर startup पर `db.query(tableName, orderBy: 'id ASC')` से पूरी list में आती है और फिर verify होती है। Row/detail total पर bound/pagination नहीं; first normal app screen से पहले यह path चलता है।
- **प्रभाव:** लंबे समय के large register में memory usage/startup delay history के साथ बढ़ता है; low-memory device पर startup failure/OOM का संभावित जोखिम। 2,000-row host sample ने केवल query की all-row scope दिखाई; कोई Android timing/OOM measurement नहीं हुआ।
- **समाधान:** deterministic ID-order batches में सभी entries की वही verification करें, cross-batch continuity बनाए रखें और memory bounded रखें; progress/retry UI दें। Verification skip/truncate करना या audit records हटाना समाधान नहीं। यह performance/functional correctness review है, cryptographic algorithm/security-hardness analysis नहीं।

## 13. Phase-2 के बारह क्षेत्रों का coverage और बाकी सत्यापन

| Requested क्षेत्र | Source review में परिणाम | Code gap / अलग live-device work |
|---|---|---|
| 1. SQLite migration/integrity/data loss | read-only legacy source, separate staging, row counts, integrity_check, atomic publish; upgrade errors propagate; case lifecycle guards और explicit child cleanup पढ़े | CP-021 large history; native SQLCipher old-schema upgrade/ENOSPC/process-kill बाकी। Core case links में application checks हैं; PRAGMA अकेले उनका पूरा प्रमाण नहीं |
| 2. Backup/restore/corruption | manifest/table counts, relationship validation, empty-target guard, per-file staging और preference restore trace किया | नए CP-014/017/018/020; पुराने CP-001/011 retained। Corrupt DB को खोलकर salvage/repair इस phase में नहीं किया |
| 3. Notifications/background | task/witness/Dak IDs अलग; permission guards; queue serialization; generated boot/package-replaced receivers; UTC/IST handling देखा | नया CP-015; पुराने CP-004/005। Actual reboot, killed process, Settings grant, Doze/OEM behavior अभी test नहीं |
| 4. CSV/duplicates/memory | spreadsheet import `compute` worker पर; reviewed field patches, ambiguous matches और disposed/archived guards; CaseIdentity/CaseImportMerge shared FIR को पर्याप्त court identity नहीं मानते | CP-003/007 पुराने हैं, नए IDs नहीं। CP-016 में AI की अलग identity policy मिली। Large-data RAM/throughput अभी measured नहीं |
| 5. APK updater/version | expected HTTPS release path, content-length/count limit, digest check, higher semantic/build comparison; native cache-root/size guard और permission/installer handoff पढ़ा | CP-006/008 पुराने। Signed installed-app → newer APK, ABI/minSdk/signing continuity और permission-return flow device पर बाकी; नया unsupported updater defect नहीं जोड़ा |
| 6. OCR/AI integration | local MethodChannel ↔ generated bundled ML Kit handler; Vision HTTP client; Gemini/fallback transports; sequential/fallback/combined/3-at-a-time parallel paths trace किए | नया CP-016। Live API keys/catalog/entitlement/handwriting benchmark असत्यापित; code मौजूद होना live सेवा सफल होने का प्रमाण नहीं |
| 7. Learning/parser mapping | post-success save hooks, serialized store mutation, scoped label vocabulary, ambiguity and source evidence checks पढ़े | CP-017/018; learning ON रहेगा। Real labelled corpus पर wrong-fill/false-negative rates मापने बाकी |
| 8. CNR/eCourts | official host/origin, manual CAPTCHA, returned CNR equality, existing CNR/FIR/year protection, court transfer separation और date opt-in पढ़े | Source guards मिले; नया confirmed CNR defect नहीं। Current live DOM, Hindi/English result variants और device WebView checks बाकी |
| 9. सभी Dak categories | 10 enum IDs, base fields/labels, OCR exclusions, subject-specific Other/Musanna fields, role ownership, retired 173(4) compatibility trace किए | नीचे category matrix; source/DDL checks पास, हर category का real-document OCR→review→save acceptance नहीं चला |
| 10. Attachment lifecycle | new-file journal, copies for intake commits, private-path deletion, preview cleanup, case/Dak/source ownership trace किया | CP-013/014/019। Rename/delete/viewer crash और disk-full native tests बाकी; कोई orphan/file हटाई नहीं |
| 11. Keys/network/offline | secure-settings-backed credentials, distinct Vision/provider slots, header-based API auth, validated custom URLs, bounded AI transport/cancel और no automatic offline-mode uploads पढ़े | No credential values read/exported। Actual keystore/HTTP error scenarios अभी live/device pending; extra AI warnings/App Lock नहीं जोड़े |
| 12. Cross-module consistency | case purge detaches Dak/JSON links; saved GD snapshots retained; active case checks; backup witness-event links; shared schema source पढ़ा | CP-016/018/019 consistency gaps; parent/child transaction failure और restored register end-to-end बाकी |

### 13.1 Dak category mapping matrix

सभी base keys के display labels मौजूद मिले। Source references `app/lib/models/dak_record.dart:7`, `:32`, `:110`, `:120`, `:155`, `:587`; SQL category CHECK `app/lib/database/dak_repository.dart:34`।

| Category ID | मुख्य identity/fields | Specific protection / जाँच |
|---|---|---|
| `surrenderApplication` | crime_no, sections, applicant_name, court_name, next_date | crime/sections absent हों तो invented mandatory facts नहीं |
| `surrenderNotice` | accused_name, surety_name, crime_no, sections, applicant_name, court_name, next_date | ambiguous legacy address किसी एक role को स्वतः assign नहीं |
| `highCourt` | court_name, appeal_no, parties, opponent_name, next_date | High Court heading को local receiving court समझने से रोकने की policy; `dak_field_policy.dart:6` |
| `mediation` | court_name, recipient_name, father_name, address, next_date | default ADR; combined person recipient के अधीन |
| `suretyVerification` | address, crime_no, sections, court_name, accused_name, surety_name, next_date | OCR allowlist में ambiguous generic address excluded; manual/historical data अलग |
| `witnessSummons` | accused_name, surety_name, court_name, case_no, crime_no, sections, parties, recipient_name, father_name, address, witness_phone, next_date | OCR में surety_name excluded; recipient owns witness components; phone normalizer |
| `anticipatoryBail` | crime_no, sections, court_name, applicant_name, next_date | heading की procedural 438/482 को offence section मानने से बचाने की policy; `dak_field_policy.dart:59` |
| `application1734` | court_name, applicant_name, father_name, address, opponent_name, opponent_address, next_date | procedural 173(4) handling; retired historical fields form mapping में preserve; `dak_form_mapping.dart:7` |
| `vehicleRelease` | subject, court_name, case_no, crime_no, sections, vehicle_no, applicant_name, document_details, next_date | application/order subject से applicant role/label बदलता है |
| `other` | subject, court_name, recipient_name, next_date; recognized subject से expanded fields | NBW/BW/arrest, accused summons, plaintiff notice, process fee, death report, decision/progress, mobile/vehicle subtypes; inactive stored fields और role ownership अलग |

**उचित सीमा:** host SQLite केवल persisted IDs/constraints जाँच सकता है; legal content, OCR quality या category के हर UI mapping की semantic correctness उसके पास होने का दावा नहीं। Statutory labels का कानूनी सत्यापन इस source audit से प्रमाणित नहीं किया गया।

### 13.2 OCR/AI dispatch का trace

- **Offline:** `UnifiedOcrSession.recognize` की offline branch local session पर लौटती है (`unified_ocr.dart:158`)। Native OCR status/selfTest/recognize वास्तविक handlers हैं, placeholders नहीं (`.github/scripts/local_ocr_channel.kt:35`)।
- **Smart Auto:** पहले local read, weak/incomplete/conflicting result होने पर consented Vision call (`unified_ocr.dart:163`)। यह completeness heuristic है, measured confidence score नहीं।
- **Combined OCR:** local और Vision readings retain होती हैं; disagreement को alternatives/evidence के माध्यम से review तक ले जाया जाता है। Parallel OCR दोनों reads को `Future.wait` में चलाता है (`unified_ocr.dart:160`)।
- **Fallback AI:** configured eligible providers का snapshot; consent; success पर first acceptable result। Cancel/storage/settings change/rejected payload जैसे non-eligible errors पर reroute रुकता है (`pairvi_ai_screen.dart:1025`, `:1155`; `pairvi_ai_fallback.dart:274`)।
- **Combined AI:** deterministic fusion; disputed values single merged field नहीं बनते; person disagreement पर whole-source review। Partial identity वाला exception CP-016 में है।
- **Parallel AI:** maximum 3 concurrent calls, waves में input-order results, non-eligible batch failure पर अगली wave रोकना (`pairvi_ai_fusion.dart:172`)। In-flight same-wave calls को पहले से configured/consented मानता है; यह serial fallback जैसा one-call-only व्यवहार नहीं।
- **Derived text review:** OCR-derived output को independent image evidence/vote न मानने के paths देखे (`pairvi_ai_screen.dart:1217`, `ocr_ai_evidence.dart:135`)।
- **Provider wiring:** Gemini `generateContent`, Vision `images:annotate`, Groq/OpenRouter/Cloudflare/custom chat transports और ChatGPT account/model/Responses service code trace किया। **किसी model name, OAuth entitlement, billing, endpoint response या uptime को live-verified नहीं कहा गया।**

## 14. Phase-2 verification evidence

Source references के साथ छोटे bounded probes किए। Disposable filesystem और in-memory SQLite के अलावा app data पर कुछ नहीं चलाया। नीचे “model” actual Dart/plugin method execution नहीं है।

| Probe | प्रकार | परिणाम/सीमा |
|---|---|---|
| P2-01 | disposable real FS + SQLite | legacy rename के बाद DB update से पहले dangling path reproduced; Android kill नहीं |
| P2-02 | downstream source review | **Hypothesis rejected:** Dak filename extension loss से viewer/OCR टूटने की finding नहीं; viewer `fileType` (`dak_widgets.dart:97`) और OCR `%PDF-` header (`ocr_helper.dart:257`) इस्तेमाल करते हैं |
| P2-03 | extracted journal DDL + failure boundary model | one staged row/zero case rows; unresolved-write retry guard लागू होगा; full Dart restore नहीं |
| P2-04 | cancellation/schedule control-flow model | cancel-all + first scheduling failure के बाद zero pending schedules; plugin नहीं चला |
| P2-05 | exact simple-fixture identity predicate model | partial shared-FIR extraction complete court-case extraction से matches; actual AI request नहीं |
| P2-06 | bounded generic JSON fixture | 256 rules, 48-char labels, 16,410-char payload; 64,000 बनाम 16,000 incompatibility |
| P2-07 | validator-path source example | manual broad label vs strict portable vocabulary और raw bypass confirmed; Dart deserializer नहीं चला |
| P2-08 | extracted intake DDL + health query coverage | retained missing source row है, health query में source table नहीं |
| P2-09 | source setter + ordering model | preference immediately rotates; mtime-only order newer unchecked file को रख सकता है; वास्तविक backups delete नहीं किए |
| P2-10 | source query + 2,000-row SQLite sample | unbounded SELECT सभी rows देता है; device performance/OOM benchmark नहीं |
| P2-11 | actual extracted Dak SQLite DDL | foreign_keys OFF और ON, दोनों में 10 categories accepted, unknown category rejected, integrity_check=ok, foreign_key_check empty |
| P2-12 | static all-category fields/labels | सभी 10 base category field sets के labels मौजूद; semantic OCR/UI runtime test नहीं |

अर्थात **12 evidence probes/reviews, जिनमें 1 hypothesis खारिज हुई**; इन्हें “12 Flutter tests पास” नहीं कहा जा सकता। Phase-1 की 27 Python scripts + hygiene की पुरानी सफल स्थिति baseline है, Phase-2 में पूरी suite दोबारा नहीं चलाई।

### 14.1 Live/device verification backlog — findings से अलग

- Synthetic old-version DB → current SQLCipher upgrade; retained original hash/counts, interrupted publication, missing key, corrupt page, low disk और restart recovery। Failure-closed behavior बनाए रखें; कोई original DB repair/delete न करें।
- Empty/audit-only/failed-staging targets; new device portable restore, partial-write rollback/resume, corrupted/wrong-password backup, restored source documents और full ownership checks।
- Notification deny/grant/resume, reboot/package replace, scheduled trigger, complete/delete record, time-zone/date transition, Doze/OEM background policy और injected nth-schedule failure।
- Actual Flutter parser/import suite; high-row-density CSV, valid/ambiguous duplicate identities, same-FIR distinct court cases, long Hindi/merged-cell exports, low-memory profiling।
- APK updates on installed signed build: same/new version/build, unsupported ABI/OS, permission-return retry, interrupted download, signature continuity; manifest/server failure handling।
- प्रत्येक Dak category और relevant Other subject का de-identified source corpus: OCR → alternatives → selected fields → save → GD/export → backup/restore।
- Authorized synthetic provider calls पर models/account scopes, fallback ordering, cancellation, combined conflict/recheck और parallel limits; local Hindi OCR/voice on device। Credentials/session न होने से यहाँ live success evidence नहीं है।
- CNR result के live English/Hindi/DOM changes, returned identity mismatch, existing case date/court protection और original form cancel/save behavior। CAPTCHA operator ही भरे।

## 15. CP-001 से CP-021: समेकित आवश्यक fixes

सभी **OPEN / not fixed in this audit** हैं। प्राथमिकता: recovery और backup availability (CP-001/014/017/020), फिर गलत field composition/export और reminders, फिर scale/tooling/docs। सभी सुझाव मौजूदा columns के साथ logic/tests/UI wiring में संभव दिशा देते हैं; schema expansion प्रस्तावित नहीं।

| ID | Severity | संक्षिप्त finding | आवश्यक fix |
|---|---|---|---|
| CP-001 | High | blocked startup से restore inaccessible | मूल data preserve करके isolated recovery entry |
| CP-002 | Medium | appearance read startup रोक सकता है | bounded read/default startup UI |
| CP-003 | Medium | raw CSV formula handling छूटी | shared safe-export/round-trip policy |
| CP-004 | Medium | task/witness reminder entry points छूटे | startup/resume serialized reconciliation |
| CP-005 | Medium | daily alert की count stale | static reminder या safely refreshed count |
| CP-006 | Medium | updater body stream unbounded wait | transfer/idle deadline, cancel, partial cleanup |
| CP-007 | Medium | CSV allocation limits से पहले | incremental row/column/cell bounds |
| CP-008 | Medium | unlocked/mutable build inputs | lockfile और immutable/checksummed fonts |
| CP-009 | Medium | native acceptance evidence अधूरी | targeted device/emulator evidence |
| CP-010 | Low | root local-build निर्देश अधूरे | canonical bootstrap से quick-start जोड़ें |
| CP-011 | Medium | audit-only empty-target confusion | explicit eligibility reason/isolated restore strategy |
| CP-012 | Low | large coupled/repeated source blocks | functional fixes के साथ scoped extraction |
| CP-013 | Medium | legacy rename crash window | immutable path, metadata-only rename/recovery |
| CP-014 | Medium | failed restore staging retry रोकती है | per-attempt unwind/resume, owned-artifact recovery |
| CP-015 | Medium | cancel-all rebuild valid reminders खोती है | stable-ID diff और per-item failure handling |
| CP-016 | Medium | AI FIR-only court-case fusion | complete identity; ambiguous proposals अलग रखें |
| CP-017 | High | valid learned rules full backup रोकते हैं | shared learner/backup size-validation policy; learning ON |
| CP-018 | Medium | raw rules portable validator bypass | canonical symmetric rules validator/representation |
| CP-019 | Medium | intake originals vault health में नहीं | retained-source availability/ownership checks जोड़ें |
| CP-020 | Medium | retention setting immediate prune करती है | next verified new export के बाद ही prune |
| CP-021 | Medium | startup audit history पूरी memory में | all-entry verification को bounded ordered batches में करें |

| Scope | Critical | High | Medium | Low | Total |
|---|---:|---:|---:|---:|---:|
| Phase-1 CP-001–012 | 0 | 1 | 9 | 2 | 12 |
| Phase-2 CP-013–021 | 0 | 1 | 8 | 0 | 9 |
| **Combined CP-001–021** | **0** | **2** | **17** | **2** | **21** |

## 16. Phase-2 handoff और integrity

Progress file में checkpoints, rejected hypothesis और final scope सुरक्षित हैं। Final validation में IDs/severity counts, cited file/line existence और empty tracked source diff जाँचे गए। केवल `COURT_PAIRVI_AUDIT.md` और `COURT_PAIRVI_AUDIT_PROGRESS.md` documentation changes अपेक्षित हैं। Source/DB columns/settings नहीं बदले; Self-Learning बंद नहीं किया; कोई commit/push/dependency download नहीं हुआ।

## 17. Fresh remediation audit — 2026-12-31

Original Phase-1/2 findings above remain historical evidence. Implementation branch: `feat/comprehensive-audit-fixes-v1`; source-changing work separately authorized. No DB columns added; Self-Learning remains ON. No push/merge. Fresh source status: **13 FIXED / 7 LIVE VERIFICATION REQUIRED / 1 PARTIAL / 0 OPEN**. FIXED denotes source remediation, not an unrun Flutter/native PASS. CP-008 still needs the pinned-toolchain resolved/reviewed lockfile. Full changes, commits, test evidence and remaining acceptance matrix: `COURT_PAIRVI_FIX_REPORT.md`.

| ID | Severity | Fresh status | Source / line | Fix / remaining verification |
| --- | --- | --- | --- | --- |
| CP-001 | High | LIVE VERIFICATION REQUIRED | `app/lib/main.dart:149` | Blocked-startup recovery + verified isolated generation; पुराना DB/vault/keys retained. Native failure/restart tests बाकी। |
| CP-002 | Medium | FIXED | `app/lib/ui/app_theme.dart:213` | दो bounded preference reads/defaults; optional reminders first frame नहीं रोकते। |
| CP-003 | Medium | FIXED | `app/lib/utils/register_csv_codec.dart:4` | Formula escaping + marked exact round-trip; legacy CSV unchanged; spreadsheet verification बाकी। |
| CP-004 | Medium | LIVE VERIFICATION REQUIRED | `app/lib/services/reminder_lifecycle_service.dart:8` | Serialized task/witness/Dak startup-resume reconciliation; reboot/permission/OEM evidence बाकी। |
| CP-005 | Medium | FIXED | `app/lib/utils/notification_helper.dart:35` | Recurring count-free body; instant test count retained। |
| CP-006 | Medium | LIVE VERIFICATION REQUIRED | `app/lib/services/update_transfer.dart:23` | Idle/total deadlines, cancel/abort, partial cleanup and length/hash checks; native signed upgrade/network tests बाकी। |
| CP-007 | Medium | FIXED | `app/lib/utils/bounded_csv.dart:3` | Incremental row/column/cell bounds + paged CSV export; 8MiB preview still bounded in-memory, device profiling बाकी। |
| CP-008 | Medium | PARTIAL | `.github/scripts/verify_build_inputs.py:21` | Fonts pinned/vendored/checksummed; publication lock guard added. Actual resolved/reviewed app/pubspec.lock अभी बनाना/commit करना बाकी। |
| CP-009 | Medium | LIVE VERIFICATION REQUIRED | `app/integration_test/audit_acceptance_test.dart:16` | Native SQLCipher/Tink restore/rollback/legacy suites + dedicated-device CI/checklist added; actual execution/evidence बाकी। |
| CP-010 | Low | FIXED | `docs/BUILDING.md:1` | README canonical bootstrap से linked; same native CI recipe, fonts, lock/signing limits documented। |
| CP-011 | Medium | LIVE VERIFICATION REQUIRED | `app/lib/screens/backup_screen.dart:328` | Nonempty/audit-only restore का explicit isolated route; audit rows नहीं हटते। Native activation check बाकी। |
| CP-012 | Low | FIXED | `app/lib/ui/confirm_delete.dart:5` | Recovery/identity/reminder/CSV/transfer policies extracted; existing delete dialogs shared. Large legacy files और 21 advisory duplicate windows remain; broad rewrite नहीं। |
| CP-013 | Medium | FIXED | `app/lib/screens/case_form_screen.dart:1921` | Saved/pending legacy rename display metadata only; persisted byte paths immutable। |
| CP-014 | Medium | LIVE VERIFICATION REQUIRED | `app/lib/utils/full_backup.dart:990` | Attempt-owned unwind + original empty-target audit key restoration; UI restores isolated. Kill/low-disk/transaction fault device matrix बाकी। |
| CP-015 | Medium | LIVE VERIFICATION REQUIRED | `app/lib/services/reminder_reconciler.dart:3` | Stable-ID upsert before obsolete cancellation; individual failure continues without discarding desired old IDs. Plugin failure verification बाकी। |
| CP-016 | Medium | FIXED | `app/lib/utils/case_extraction_identity.dart:6` | Shared valid CNR or complete case/court/FIR/year/station; known conflicts block both fusion and OCR recovery। |
| CP-017 | High | FIXED | `app/lib/utils/backup_manifest.dart:144` | 64K learner bound used by backup; >16K safe-rule regressions; Self-Learning ON। |
| CP-018 | Medium | FIXED | `app/lib/utils/portable_preferences.dart:22` | Same canonical portable-rule allowlist on duplicate export/restore paths; unsafe-only scopes normalize to empty। |
| CP-019 | Medium | FIXED | `app/lib/utils/health_check_service.dart:280` | Case/Dak/intake-source vault coverage in bounded pages; no evidence auto-deletion। |
| CP-020 | Medium | FIXED | `app/lib/utils/portable_backup_service.dart:92` | Setting changes only preference; prune only after next successful verified export। |
| CP-021 | Medium | FIXED | `app/lib/services/audit_trail_service.dart:139` | Complete sequence/link/digest verification in 256-row pages, including restore; no audit truncation or schema change। |
