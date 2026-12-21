# Dak person identity without a database migration

- Use the existing role keys in `fields_json` for a person's name, explicit
  relation and complete address. Preserve old split fields and display them
  under a role only when ownership is clear. Keep ambiguous legacy data
  available for manual review. Multiple people in one role use separate lines.
- The witness contact is a separate optional `witness_phone` key inside the
  existing JSON, only for witness summons. It is not the identifier of a
  released mobile device. If one number cannot be tied to one witness, review
  it manually rather than pre-filling or opening a message. SMS and WhatsApp
  open an external draft after preview; there is no automatic dispatch or
  delivery confirmation. The case register, witness case contacts and access
  settings are unchanged.
- Use the same person projection in the form, bulk review, Dak register and
  selected-column exports. Preserve older name-only export selections as
  name-only. Do not implicitly include the separate phone in an export. GD
  renders each available role once and does not rewrite approved documents.
- Duplicate suggestions compare names by role and reject conflicting known
  details. A shared name alone is not a duplicate. Learnt rules are generic
  labels, not persisted names, relative names, addresses or phone numbers.

## One Android acceptance pass (synthetic records)

1. Restore an old test backup on a separate test profile. Open a witness
   summons, ADR notice, vehicle order, bail verification and 173(4) request.
   Confirm old detail survives viewing, editing another field, and reopening.
2. Enter a synthetic Hindi witness summons containing a father or husband and
   full address; repeat text entry, device-only OCR and approved cloud/AI.
   For two witnesses, verify independent identities and no shared phone.
3. In a 173(4) request, verify separate applicant/opponent identities and no
   case number, crime number or section fields. Verify accused/surety remain
   separate in bail verification.
4. Check two distinct people using identical names but different relationships
   and addresses, then preview GD and export only chosen columns to PDF, CSV
   and spreadsheet. Reopen the saved Dak.
5. In a single-witness test with a controlled test contact, preview SMS and
   WhatsApp and cancel without sending. Verify the correct hearing date and
   that neither the address nor relative name is included in the message.
