# Offline case text entry

Use मुकदमा जोड़ें → टेक्स्ट से भरें. Paste a two-column Markdown key/value table, labelled lines or a comma-separated case/summons paragraph, one case at a time. The local parser separates FIR number and explicit four-digit year, combines known court designation with court number, preserves section lists and party roles, recognizes next hearing date and explicit existing stage, and scopes witness/accused details to the named person. Case and witness stations/districts are not interchangeable. Time and explicitly stated district use existing remarks; no new data columns. Missing values are not guessed. Same-name incompatible details require manual review; conflicting case identity blocks transfer. Existing review, save and duplicate checks remain. Neither pasted text nor current records are uploaded. Public tests use synthetic cases only.

Run CI and test both formats on a phone before release.
