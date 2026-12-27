# Gage Run Chart · График повторных измерений

Use `gage_run_chart` for repeated measurements of parts by operators in a crossed study. This chart cannot estimate Gage R&R variance components, rank operators, certify a gauge or replace a time plot.

1. Resolve visible, distinct IDs. Map measurements to `column` (numeric), parts to `partColumn` and operators to `operatorColumn` (text or numeric). Ask about ambiguous roles. Before profiling, use `list_analyses` with projectId and, if supported, method `gage_run_chart`. Ordinary graph permission is insufficient.
2. Use numeric `trialColumn` only for explicit trial labels. Without it, row order within each part–operator pair determines repetition order. Use finite `historicalMean` only for a supplied reference line, including zero.
3. Profile these IDs together when supported. Compare `dataRowCount` if present. Stop on unequal lengths. Never pad, reassign or drop labels. After rows with missing inputs are omitted, every retained part needs every retained operator. Explicit labels must occur once each per pair with the same set across pairs. Profiles and `mode=check` cannot verify this design.
4. Follow the parent skill's save rules. A failed calculation gives no chart. Report the reason and ask for the relevant correction. Never retry by silently removing `trialColumn`.
5. Report `count`, `omittedRows`, `partCount`, `operatorCount`, `maxTrials` and `center`. The default center is the unweighted mean of pair means. A supplied center is a reference. The maximum repetition count does not establish balance. The summary cannot locate an anomalous row.

«Рассчитай график повторных измерений без сохранения» / “Preview the Gage Run Chart” requires preview support and creates no report.
