# Save a local copy

Require an explicit request, advertised `export_copy` and `canExport` in `describe_project`. The owner chooses the folder. Never send the file elsewhere. No format restricts the copy to visible cells. For «Только видимые столбцы» stop without exporting. No raw cell reads needed.

| format | Scope and limits |
|---|---|
| sigmatab | Entire project. Preserves empty strings separately from missing cells. Only choice for protected projects, retaining protection without asking for a password. If warned about compact storage, beta.1 cannot open that copy. |
| mpx | All worksheets and supported reports. Some reports and graphs may be incomplete or unusable in Minitab. |
| mwx | Shared worksheet including hidden columns and supported models. No other sheets or project history. |

Empty strings become missing in MPX and MWX. If exact preservation matters, agree on sigmatab first. If a selected ordinary linear model blocks either native export, explain that Predict crashed in one MWX test in Minitab 22.6. Offer sigmatab for the model or the app’s CSV/XLSX export for data. Ask before changing format.

Pass only `projectId`, current `expectedRevision`, fresh UUID `requestId`, `format` and `name` (1–180 UTF-8 bytes, letters, digits, internal spaces, hyphens or underscores, no path or extension).

- Lost reply within the same grant? Replay all five arguments unchanged, including the original revision and ID. Wait on `busy`. A replay may return an older revision.
- New or uncertain grant? Check the destination with the owner before any new request. Never retry blindly.
- Stop on `request_id_conflict`. Refresh scope on `revision_conflict` and reconfirm intent. For `file_exists` ask for a different name. For `export_blocked` refer to the app's export dialog. Never change format or settings silently.

Report `path`, format and every warning. Saving does not verify reopening. Refresh the revision before further work.
