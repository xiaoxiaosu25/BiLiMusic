export const settingsChecks = ['settings-and-focus', 'welcome-edit-and-recovery', 'favorite-link-conflict-and-reconcile', 'maintenance-preview-and-cancel', 'backup-native-roundtrip', 'light-and-narrow', 'render-and-release'];

export function settingsReportError(report) {
  if (report.platform !== 'windows' || report.mode !== 'Release' || report.phase !== 'settings-ui' || report.fixture !== 'windows-settings-v1') return 'Settings checks require the isolated Windows Release fifth-batch workflow';
  if (!Array.isArray(report.checks) || settingsChecks.some(name => !report.checks.some(check => check.name === name && check.status === 'passed'))) return 'Settings workflow did not complete every required behavior';
  if (!Array.isArray(report.uiErrors) || report.uiErrors.length || report.activeReadsAtEnd !== 0 || report.activePreparationsAtEnd !== 0) return 'Settings workflow has render errors or unfinished reads';
  if (!Array.isArray(report.screenshots) || report.screenshots.length < 10) return 'Settings workflow is missing native screenshots';
  return null;
}
