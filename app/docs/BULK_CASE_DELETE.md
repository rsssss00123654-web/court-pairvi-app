# Bulk reversible case removal

Register → filter/search → कई मुकदमे हटाएँ. Select individual rows or all rows in the filtered list (up to the existing 200-record limit). Review count and provide an explicit reason. Nothing is selected by default. The transaction validates every reviewed case snapshot, changes only deleted_at_utc, and records the existing case.deleted audit event per case. Stale or missing records and update/audit failures reject the whole batch. No schema changes, no child record or file deletion. Restore remains in the existing हटाए हुए view with its existing duplicate checks. Permanent purge is unchanged.

Run full CI and real-device tests before release.
