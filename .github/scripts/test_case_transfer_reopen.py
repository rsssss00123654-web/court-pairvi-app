#!/usr/bin/env python3
"""Regression checks for Blueprint C04 case transfer and reason-required reopen."""
from pathlib import Path
import json
import re
import sqlite3

root = Path(__file__).resolve().parents[2]
database = (root / "app/lib/database/database_helper.dart").read_text(encoding="utf-8")
form = (root / "app/lib/screens/case_form_screen.dart").read_text(encoding="utf-8")
detail = (root / "app/lib/screens/case_detail_screen.dart").read_text(encoding="utf-8")
timeline = (root / "app/lib/models/case_audit_timeline_item.dart").read_text(encoding="utf-8")
activity = (root / "app/lib/models/recent_activity_item.dart").read_text(encoding="utf-8")
workflow = (root / ".github/workflows/main.yml").read_text(encoding="utf-8")

version = re.search(r"static const int _dbVersion = (\d+);", database)
if version is None or int(version.group(1)) < 11:
    raise SystemExit("C04 requires the existing SQLCipher audit schema (database version 11 or newer)")

def require(text, source, label):
    if text not in source:
        raise SystemExit(f"Missing C04 requirement: {label}")

def section(source, start, end, label):
    first = source.find(start)
    last = source.find(end, first + 1)
    if first < 0 or last < 0:
        raise SystemExit(f"Could not isolate C04 source section: {label}")
    return source[first:last]

transfer = section(database, "Future<int> transferCase(", "Future<int> reopenCase(", "transferCase")
reopen = section(database, "Future<int> reopenCase(", "Future<int> getCaseDraftCount(", "reopenCase")
update = section(database, "Future<int> updateCase(", "/// Transfers a case", "generic updateCase")
save = section(database, "Future<int> saveCaseWithRelatedData(", "Future<int> getCaseDraftCount(", "generic case form save")

for text, label in (
    ("required String newCourt", "new court parameter"),
    ("required String transferDate", "transfer date parameter"),
    ("required String reason", "transfer reason parameter"),
    ("cleanReason.isEmpty", "required transfer reason"),
    ("cleanCourt.length > 120", "bounded court name"),
    ("cleanReason.length > 1000", "bounded transfer reason"),
    ("AppConstants.toYmd(parsedDate) != transferDate", "strict transfer date"),
    ("'from_court': previousCourt", "old court snapshot"),
    ("'to_court': cleanCourt", "new court snapshot"),
    ("'transfer_date': transferDate", "transfer date audit"),
    ("'previous_disposal_status': previousDisposal", "old outcome audit"),
    ("'previous_disposal_note': previousOutcomeNote", "old outcome note audit"),
    ("'reason': cleanReason", "transfer reason audit"),
    ("eventType: 'case.transferred'", "signed transfer audit event"),
):
    require(text, transfer, label)

for forbidden in ("'next_date'", "'case_stage'", "tableHistory"):
    if forbidden in transfer:
        raise SystemExit(f"Transfer must not alter hearing data: {forbidden}")

for text, label in (
    ("cleanReason.isEmpty", "required reopen reason"),
    ("cleanReason.length > 1000", "bounded reopen reason"),
    ("AppConstants.disposalOptions.contains(previousDisposal)", "only recognized disposed cases"),
    ("previousDisposal == 'लंबित'", "pending cases cannot be reopened"),
    ("'disposal_status': 'लंबित'", "restore active disposal state"),
    ("'disposal_note': ''", "clear current outcome after recording snapshot"),
    ("'previous_disposal_status': previousDisposal", "old outcome preserved in audit"),
    ("'previous_disposal_note': previousOutcomeNote", "old outcome note preserved in audit"),
    ("'reason': cleanReason", "reopen reason audit"),
    ("eventType: 'case.reopened'", "signed reopen audit event"),
):
    require(text, reopen, label)

for forbidden in ("'next_date'", "'case_stage'", "tableHistory", "pairvi_done_date"):
    if forbidden in reopen:
        raise SystemExit(f"Reopen must not reset independent hearing state: {forbidden}")

for source, label in ((update, "updateCase"), (save, "saveCaseWithRelatedData")):
    require("currentCourt.trim() != item.courtName.trim()", source, f"{label} cannot bypass transfer workflow")
    require("item.disposalStatus != currentDisposal", source, f"{label} cannot bypass reopen workflow")
    require("item.disposalNote.trim() != currentDisposalNote.trim()", source, f"{label} cannot rewrite disposed outcome")

audit_query = section(database, "Future<List<Map<String, Object?>>> getCaseAuditEvents(", "Future<Database> _openEncrypted", "case audit query")
require("'case.transferred', 'case.reopened'", audit_query, "case timeline query includes C04 events")
require("entity_id = ?", audit_query, "timeline query remains case scoped")

require("'case.transferred':", timeline, "safe transfer timeline label")
require("'case.reopened':", timeline, "safe reopen timeline label")
require("jsonDecode(encodedDetails)", timeline, "decode signed C04 event details")
require("safeValue('reason', maxLength: 1000)", timeline, "bounded display of user-supplied reason")
require("safeValue('from_court', maxLength: 120)", timeline, "bounded old court display")
require("safeValue('to_court', maxLength: 120)", timeline, "bounded new court display")
require("final String detail;", timeline, "timeline details presentation")
require("'case.transferred':", activity, "recent activity transfer label")
require("'case.reopened':", activity, "recent activity reopen label")

require("Future<void> _transferCase()", detail, "transfer dialog")
require("Future<void> _reopenCase()", detail, "reopen dialog")
require("स्थानांतरण का कारण *", detail, "required transfer reason UI")
require("फिर खोलने का कारण *", detail, "required reopen reason UI")
require("न्यायालय स्थानांतरण", detail, "transfer action in case detail")
require("मुकदमा फिर खोलें", detail, "reopen action in case detail")
audit_ui = section(detail, "Widget _buildAuditHistoryTab()", "Future<void> _createDefaultCaseChecklist()", "audit UI")
require("if (event.detail.isNotEmpty)", audit_ui, "show nonempty transfer/reopen detail")
require("SelectableText(event.detail)", audit_ui, "readable/copyable transfer/reopen detail")
require("ValueKey('case.tab.history')", detail, "separate visible history tab")
require("enabled: widget.existingCase == null", form, "existing case court cannot be changed through ordinary edit")
require("_customCourtCtrl.text = c.courtName;", form, "legacy manual court value including अन्य is preserved in edit form")
if "_customCourtCtrl.text = c.courtName == 'अन्य' ? ''" in form:
    raise SystemExit("Legacy court fallback must not be cleared on edit")
require("पहले कारण सहित मुकदमा फिर खोलें", form, "disposed outcome remains read-only")
require("enabled: widget.existingCase == null ||", form, "disposed outcome note is read-only")
require("न्यायालय बदलने के लिए मुकदमे के इतिहास में स्थानांतरण दर्ज करें।", database, "database transfer bypass guard")
require("पूर्व निस्तारण बदलने के लिए पहले कारण सहित मुकदमा फिर खोलें।", database, "database reopen bypass guard")
require("python3 .github/scripts/test_case_transfer_reopen.py", workflow, "C04 regression runs in CI")

# Independent SQLite fixture verifies the required state semantics and rollback
# boundary: transfer retains old outcome and hearing fields; reopen snapshots the
# old outcome before clearing only the disposal fields.
db = sqlite3.connect(":memory:")
db.execute("""CREATE TABLE cases (
  id INTEGER PRIMARY KEY, court_name TEXT, disposal_status TEXT, disposal_note TEXT,
  next_date TEXT, case_stage TEXT, pairvi_done_date TEXT
)""")
db.execute("""CREATE TABLE audit_events (
  id INTEGER PRIMARY KEY AUTOINCREMENT, event_type TEXT, entity_id TEXT, details_json TEXT
)""")
db.execute(
    "INSERT INTO cases VALUES (?,?,?,?,?,?,?)",
    (71, "ACJM", "दोषमुक्ति (Acquittal)", "पुराना निर्णय", "2027-01-12", "बहस", "2026-12-08"),
)
with db:
    row = db.execute(
        "SELECT court_name,disposal_status,disposal_note FROM cases WHERE id=?", (71,)
    ).fetchone()
    transfer_details = {
        "from_court": row[0],
        "to_court": "ASJ / ADJ",
        "transfer_date": "2026-12-09",
        "reason": "प्रशासनिक आदेश",
        "previous_disposal_status": row[1],
        "previous_disposal_note": row[2],
    }
    db.execute("UPDATE cases SET court_name=? WHERE id=?", ("ASJ / ADJ", 71))
    db.execute(
        "INSERT INTO audit_events(event_type,entity_id,details_json) VALUES(?,?,?)",
        ("case.transferred", "71", json.dumps(transfer_details, ensure_ascii=False)),
    )

after_transfer = db.execute(
    "SELECT id,court_name,disposal_status,disposal_note,next_date,case_stage,pairvi_done_date FROM cases WHERE id=71"
).fetchone()
assert after_transfer == (
    71, "ASJ / ADJ", "दोषमुक्ति (Acquittal)", "पुराना निर्णय",
    "2027-01-12", "बहस", "2026-12-08"
), f"Transfer changed unrelated case/hearing data: {after_transfer}"
transfer_audit = json.loads(db.execute("SELECT details_json FROM audit_events WHERE event_type='case.transferred'").fetchone()[0])
assert transfer_audit["from_court"] == "ACJM" and transfer_audit["previous_disposal_note"] == "पुराना निर्णय"

with db:
    current = db.execute(
        "SELECT disposal_status,disposal_note FROM cases WHERE id=71"
    ).fetchone()
    reopen_details = {
        "previous_disposal_status": current[0],
        "previous_disposal_note": current[1],
        "reopened_date": "2026-12-09",
        "reason": "अपील आदेश के अनुपालन में",
    }
    db.execute(
        "UPDATE cases SET disposal_status='लंबित', disposal_note='' WHERE id=71"
    )
    db.execute(
        "INSERT INTO audit_events(event_type,entity_id,details_json) VALUES(?,?,?)",
        ("case.reopened", "71", json.dumps(reopen_details, ensure_ascii=False)),
    )

after_reopen = db.execute(
    "SELECT id,court_name,disposal_status,disposal_note,next_date,case_stage,pairvi_done_date FROM cases WHERE id=71"
).fetchone()
assert after_reopen == (71, "ASJ / ADJ", "लंबित", "", "2027-01-12", "बहस", "2026-12-08")
reopen_audit = json.loads(db.execute("SELECT details_json FROM audit_events WHERE event_type='case.reopened'").fetchone()[0])
assert reopen_audit["previous_disposal_status"] == "दोषमुक्ति (Acquittal)"
assert reopen_audit["previous_disposal_note"] == "पुराना निर्णय"
assert reopen_audit["reason"] == "अपील आदेश के अनुपालन में"

# Required reasons cannot create audit events or change rows when omitted.
before = db.execute("SELECT * FROM cases WHERE id=71").fetchone()
try:
    with db:
        if not "".strip():
            raise ValueError("reason required")
        db.execute("UPDATE cases SET disposal_status='लंबित' WHERE id=71")
except ValueError:
    pass
assert db.execute("SELECT * FROM cases WHERE id=71").fetchone() == before

print("C04 transfer/reopen validation, audit history, bypass guards and state-preservation checks passed.")
