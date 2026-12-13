# Case spreadsheet import
The old backup CSV required nine exact English column names. The new offline
import accepts UTF-8 CSV (BOM and LF/CRLF, quoted multiline cells), XLSX and
BIFF8 XLS via the pinned excel_plus reader. It recognizes explicit aliases for
the app export and Hindi court register tables, including the 26-column
layout reported by the operator. This is not a universal arbitrary-column
mapper. It finds a header in the first 30 rows of each nonempty sheet.

FIR number/year separated at a slash; two-digit years 00–49 become 2000–2049,
50–99 become 1950–1999. Dates are validated, including dot-separated dates.
No missing case number is fabricated. Review shows incomplete/invalid fields,
unrecognized sheets and rows before writing. Extra original columns are
preserved as remarks, including combined witness/accused identity/address
text; no automatic splitting of uncertain names or invented relationships.
No history, attachment or witness row is reconstructed from aggregate counts.
Native CSV IDs are ignored. Duplicate detection uses existing case identity;
exact repeat incomplete identities are skipped. No replacement/deletion.
All accepted inserts and audit entries are transactional.

Limits: 8 MB file, 10,000 rows, 128 columns, 32,000 chars per cell. Excel formula
results are read only if cached; formulas are never evaluated. The reader runs
on a worker isolate. Unsupported legacy/encrypted/corrupt spreadsheets require
conversion to UTF-8 CSV/XLSX. Actual XLS device testing, dependency resolution,
memory limits and real-file import require CI/device verification. Synthetic
fixtures contain no actual court names, addresses, phone numbers or case IDs.
