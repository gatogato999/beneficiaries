# Changelog
Format: [version+build] - date. Keep one entry per release; the build number always increases.

## [Unreleased]
- Added: custom banks (Other tab). Add a bank or wallet with its own BBAN format; you must confirm it against a real BBAN. They are labelled "مخصص", travel inside export files and arrive unverified. data.json is now schema version 3.
- Added: duplicate finder in the Other tab. It groups records that share an account or a name, lets you pick the record to keep, merges the accounts, and offers undo; "not the same person" hides a group.
- Added: backup reminder. The Other tab shows when you last saved a full backup, and a banner appears after 14 days of unsaved changes ("later" snoozes it for 7 days).
- Changed: the letter in the bank badges is centred by its real shape and sized to fit, the same on every phone.
- Added: a coloured round badge with the bank's first letter next to every bank name (no logos).
- Added: sort the list by name, recently used or most used, and filter it by bank (usage is personal and never shared). Searching an account number now requires a digits-only query.
- Added: pin the beneficiaries you use most so they stay at the top (personal, not shared in exports).
- Added: the converter remembers the last bank; a paste button next to the account number.
- Changed: account numbers typed or pasted in Arabic-Indic digits are accepted; data.json now has a schema version (older files are backed up before migrating).
- Added: "undo" after deleting a beneficiary.
- Added: dark mode that follows the phone's setting.
- Changed: beneficiary cards are collapsed by default; a toggle button shows their accounts.
- Added: WhatsApp link for contacting the developer; save-to-device; "open with" support for files sent through WhatsApp; contact details read from a build-time config; per-ABI APKs.
- Added (Play readiness): About screen (version, privacy policy, terms, open-source licences), import size/field limits, serialised saves, cleanup of temporary export files, accessibility tooltips, cleaner manifest, localized app label.

## [1.0.0+1] - 2026-10-21
- Initial release: BBAN converter for 15 banks/wallets, beneficiaries book with search and copy buttons, share/import with merge-or-separate conflict handling.
