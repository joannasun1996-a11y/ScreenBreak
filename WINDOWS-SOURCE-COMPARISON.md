# Windows source comparison

The provided `ScreenPrecise.zip` / Windows reference is not byte-identical to the tracked `ScreenBreak/screenbreak.py`. The source files compared were the ZIP's `ScreenBreak-Test-Package/ScreenBreak/screenbreak.py` and this repository's tracked file.

| Source | Bytes | SHA-256 | Top-level/nested functions and classes |
| --- | ---: | --- | ---: |
| Tracked Git source before this task's branding-only edits | 200,255 | `0518d583c2967b1961baabaafccbdcdb79c54b941a4efa9f89d218aff7053fe1` | 142 |
| Supplied ZIP source | 161,134 | `99a636597511fef715ef8e0920127694c869bf2241bd60754d52b2d7c2661c9e` | 113 |

Both have the `ScreenBreak` legacy data directory, JSON/settings and report paths, lock file, and Windows Run registry value. Those names are compatibility-sensitive and must remain stable during the ScreenPrecise rebrand.

The ZIP's source header documents later camera retry, unknown-on-inference-failure, sleep/restart-gap and reporting changes than the tracked file's older visible header. Eleven definitions differ between the two versions: `_generate_report`, `_maybe_regenerate_live_report`, `_normalize_settings`, `_settings_with_backup`, `build_report_html`, `load_data`, `main`, `open_settings`, `save_data`, `save_settings`, and `update`. Their behavior must be reviewed before synchronizing either copy; the repository source was not replaced with the ZIP.

The tracked source has 29 additional definitions absent from the ZIP, all associated with manual/scheduled email reports and email-oriented report output, including `_generate_email_report`, `_maybe_send_daily_report`, `send_cloud_email_request`, and their scheduling/settings helpers. The ZIP has no definitions absent from the tracked source. Those tracked capabilities are preserved in Windows; no email feature is added to the Apple apps.

The shared `DEFAULTS` also differ: the tracked source adds the email/report schedule and service configuration keys (`report_enabled`, `report_email`, `report_time`, `report_every`, `report_every_unit`, `report_email_enabled`, `report_sender_email`, `report_smtp_password`, `report_cloud_url`, `report_cloud_token`, and `report_time_zone`). The ZIP default contains only the two timer durations, their legacy unit/minute keys, and `report_name`. The differing function bodies include email configuration/output, plus distinct data migration and report generation paths. No ZIP-only top-level function/class definitions or shared top-level constants other than `DEFAULTS` were found.

Both sources identify the product as version 2.32 in their package/release metadata, but the supplied ZIP script's embedded change notes stop at v2.30 while the tracked script adds a v2.32 entry (and contains older historical v2.8 notes farther down). Their version labels therefore do not establish behavioral parity. The supplied package is retained as the requested reference, and this task changes only Windows display branding plus installer/artifact labels, not timer, camera, reporting, email, or persistence logic. The internal `ScreenBreak.exe`, PyInstaller directory, data paths, registry value, and installer AppId remain stable for existing shortcuts, autostart, and settings.
