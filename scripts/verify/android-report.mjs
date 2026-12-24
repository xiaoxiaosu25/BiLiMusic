export const androidStage2Checks = [
  'navigation-playing-lyrics-queue',
  'search-interaction-and-play',
  'playlist-creation-and-favorite-persistence',
  'handler-controller-two-way-sync',
  'lifecycle-paused-resumed-recovery',
];

export const androidStage2Screenshots = [
  '01-discover',
  '02-charts',
  '03-search',
  '04-library',
  '04-library-persisted',
  '05-playing',
  '06-lyrics',
  '07-queue',
  '08-settings-sources',
  '09-lifecycle-resumed',
];

export const androidSettingsScreenshots = [
  'settings-01-index', 'settings-02-bilibili', 'settings-03-welcome-preview',
];

export function androidSettingsReportError(report) {
  if (report?.platform !== 'android' || report.phase !== 'settings-navigation' ||
      report.verifiedThroughMusicApp !== true || report.isolatedCredentials !== true) {
    return 'Android settings evidence must come from the isolated settings integration test';
  }
  if (!Array.isArray(report.categories) ||
      report.categories.join(',') !== 'bilibili,playback,desktop-lyrics,appearance,welcome,local-data,about') {
    return 'Android settings categories are incomplete or out of order';
  }
  if (report.resumeSummaryUpdated !== true || report.welcomeDiscardAndPersist !== true) {
    return 'Android settings did not verify summary updates and welcome persistence';
  }
  if (!Number.isFinite(report.keyboardPixels) || report.keyboardPixels <= 0 ||
      !Array.isArray(report.viewportDp) || report.viewportDp.length !== 2 ||
      report.viewportDp.some(value => !Number.isFinite(value) || value <= 0) ||
      !Number.isFinite(report.textScaleAt14) || report.textScaleAt14 <= 0) {
    return 'Android settings report is missing the viewport, font scale or real IME inset';
  }
  if (!Array.isArray(report.capturedScreenshots) ||
      androidSettingsScreenshots.some(name => !report.capturedScreenshots.includes(name))) {
    return 'Android settings report is missing required screenshots';
  }
  return null;
}

export function androidStage2ReportError(report, {requireScreenshots = true} = {}) {
  if (!report || report.platform !== 'android' || report.phase !== 'android-stage2-ui') {
    return 'Android Stage 2 report must come from integration_test/android_stage2_ui_test.dart';
  }
  if (!Array.isArray(report.checks) || androidStage2Checks.some(name => !report.checks.some(check => check.name === name && check.status === 'passed'))) {
    return 'Android Stage 2 report is missing one or more required end-to-end checks';
  }
  if (!Array.isArray(report.uiErrors) || report.uiErrors.length > 0) {
    return 'Android Stage 2 report recorded UI/framework errors';
  }
  if (requireScreenshots) {
    const captured = report.capturedScreenshots ?? report.screenshots;
    if (!Array.isArray(captured) || androidStage2Screenshots.some(name => !captured.includes(name))) {
      return 'Android Stage 2 report is missing required emulator screenshots';
    }
  }
  return null;
}
