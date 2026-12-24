class StartupOptions {
  const StartupOptions({
    this.dataDirectory,
    this.credentialScope,
    this.launcherStopFile,
    this.launcherStartupFile,
    this.report,
    this.screenshots,
    this.smoke = false,
    this.bilibiliSearchCheck = false,
    this.pcmProbe = false,
    this.uiCheck = false,
    this.libraryBenchmark = false,
    this.libraryCheck = false,
    this.browseCheck = false,
    this.playbackCheck = false,
    this.playbackBenchmark = false,
    this.settingsCheck = false,
    this.stabilityCheck = false,
    this.recoveryCheck = false,
    this.gpuRecoveryCheck = false,
    this.gpuRecoveryReopened = false,
    this.sleepExitProbe = false,
    this.closeExitProbe = false,
    this.restartWait = false,
    this.verificationAudioOutput,
    this.benchmarkLabel = 'after',
  });
  final String? dataDirectory;
  final String? credentialScope;
  final String? launcherStopFile;
  final String? launcherStartupFile;
  final String? report;
  final String? screenshots;
  final bool smoke;
  final bool bilibiliSearchCheck;
  final bool pcmProbe;
  final bool uiCheck;
  final bool libraryBenchmark;
  final bool libraryCheck;
  final bool browseCheck;
  final bool playbackCheck;
  final bool playbackBenchmark;
  final bool settingsCheck, stabilityCheck, recoveryCheck;
  final bool gpuRecoveryCheck, gpuRecoveryReopened;
  final bool sleepExitProbe;
  final bool closeExitProbe;
  final bool restartWait;
  final String? verificationAudioOutput;
  final String benchmarkLabel;
  bool get isolated =>
      smoke ||
      bilibiliSearchCheck ||
      pcmProbe ||
      uiCheck ||
      libraryBenchmark ||
      libraryCheck ||
      browseCheck ||
      playbackCheck ||
      playbackBenchmark ||
      settingsCheck ||
      stabilityCheck ||
      recoveryCheck ||
      gpuRecoveryCheck ||
      gpuRecoveryReopened ||
      sleepExitProbe ||
      closeExitProbe;
  factory StartupOptions.parse(List<String> args) {
    String? value(String prefix) => args
        .where((arg) => arg.startsWith(prefix))
        .map((arg) => arg.substring(prefix.length))
        .firstOrNull;
    final result = StartupOptions(
      dataDirectory: value('--data-dir='),
      credentialScope: value('--credential-scope='),
      launcherStopFile: value('--launcher-stop-file='),
      launcherStartupFile: value('--launcher-startup-file='),
      report: value('--report='),
      screenshots: value('--screenshots='),
      smoke: args.contains('--smoke'),
      bilibiliSearchCheck: args.contains('--bilibili-search-check'),
      pcmProbe: args.contains('--pcm-probe'),
      uiCheck: args.contains('--ui-check'),
      libraryBenchmark: args.contains('--library-benchmark'),
      libraryCheck: args.contains('--library-check'),
      browseCheck: args.contains('--browse-check'),
      playbackCheck: args.contains('--playback-check'),
      playbackBenchmark: args.contains('--playback-benchmark'),
      settingsCheck: args.contains('--settings-check'),
      stabilityCheck: args.contains('--stability-check'),
      recoveryCheck: args.contains('--recovery-check'),
      gpuRecoveryCheck: args.contains('--gpu-recovery-check'),
      gpuRecoveryReopened: args.contains('--gpu-recovery-reopened'),
      sleepExitProbe: args.contains('--sleep-exit-probe'),
      closeExitProbe: args.contains('--close-exit-probe'),
      restartWait: args.contains('--restart-wait'),
      verificationAudioOutput: value('--verification-audio-output='),
      benchmarkLabel: value('--benchmark-label=') ?? 'after',
    );
    if (result.verificationAudioOutput != null &&
        (!result.isolated || result.verificationAudioOutput != 'null')) {
      throw ArgumentError(
        'Null audio output is only available for isolated verification',
      );
    }
    if (result.pcmProbe && result.verificationAudioOutput != null) {
      throw ArgumentError(
        'PCM verification requires a real WASAPI render endpoint',
      );
    }
    if (result.credentialScope != null &&
        (result.isolated ||
            result.dataDirectory == null ||
            !RegExp(r'^review-[a-z0-9-]{6,64}$')
                .hasMatch(result.credentialScope!))) {
      throw ArgumentError(
        'A review credential scope requires an explicit data directory and ordinary manual startup',
      );
    }
    if (result.isolated &&
        (result.dataDirectory == null || result.dataDirectory!.isEmpty)) {
      throw ArgumentError(
        'Verification requires --data-dir with an isolated directory',
      );
    }
    if (result.bilibiliSearchCheck &&
        (result.report == null ||
            result.report!.isEmpty ||
            result.smoke ||
            result.pcmProbe ||
            result.uiCheck ||
            result.libraryBenchmark ||
            result.libraryCheck ||
            result.browseCheck ||
            result.playbackCheck ||
            result.playbackBenchmark ||
            result.settingsCheck ||
            result.stabilityCheck ||
            result.recoveryCheck ||
            result.gpuRecoveryCheck ||
            result.gpuRecoveryReopened ||
            result.sleepExitProbe ||
            result.closeExitProbe ||
            result.screenshots != null)) {
      throw ArgumentError(
        'Bilibili search check requires its own isolated mode and --report',
      );
    }
    if (result.smoke && (result.report == null || result.report!.isEmpty)) {
      throw ArgumentError('Smoke requires --report');
    }
    if (result.pcmProbe &&
        (result.report == null ||
            result.smoke == result.uiCheck ||
            result.uiCheck && result.screenshots == null ||
            result.settingsCheck ||
            result.stabilityCheck ||
            result.recoveryCheck ||
            result.gpuRecoveryCheck ||
            result.gpuRecoveryReopened ||
            result.libraryCheck ||
            result.libraryBenchmark ||
            result.browseCheck ||
            result.playbackCheck ||
            result.playbackBenchmark ||
            result.sleepExitProbe ||
            result.closeExitProbe)) {
      throw ArgumentError(
        'PCM requires its own isolated smoke or visual check and report',
      );
    }
    final fifthModes = [
      result.settingsCheck,
      result.stabilityCheck,
      result.recoveryCheck,
      result.gpuRecoveryCheck,
      result.gpuRecoveryReopened,
    ].where((v) => v).length;
    if (fifthModes > 0 &&
        (!result.uiCheck ||
            result.screenshots == null ||
            result.report == null ||
            fifthModes != 1 ||
            result.smoke ||
            result.libraryCheck ||
            result.browseCheck ||
            result.playbackCheck ||
            result.playbackBenchmark ||
            result.libraryBenchmark ||
            result.sleepExitProbe ||
            result.closeExitProbe)) {
      throw ArgumentError(
        'Fifth-batch verification requires its own isolated --ui-check, --screenshots and --report',
      );
    }
    if ((result.playbackCheck || result.playbackBenchmark) &&
        (!result.uiCheck ||
            result.screenshots == null ||
            result.report == null ||
            result.smoke ||
            result.browseCheck ||
            result.libraryCheck ||
            result.libraryBenchmark ||
            result.playbackCheck && result.playbackBenchmark)) {
      throw ArgumentError(
        'Playback verification requires isolated --ui-check, --screenshots and --report; choose one mode',
      );
    }
    if ((result.sleepExitProbe || result.closeExitProbe) &&
        (result.report == null ||
            result.smoke ||
            result.uiCheck ||
            result.sleepExitProbe && result.closeExitProbe)) {
      throw ArgumentError(
        'Exit probes require an isolated report and their own process',
      );
    }
    if ((result.libraryCheck || result.libraryBenchmark) &&
        (!result.uiCheck ||
            result.screenshots == null ||
            result.report == null ||
            result.libraryCheck && result.libraryBenchmark)) {
      throw ArgumentError(
        'Library verification requires --ui-check, --screenshots and --report; choose one mode',
      );
    }
    if (result.browseCheck &&
        (!result.uiCheck ||
            result.screenshots == null ||
            result.report == null ||
            result.libraryCheck ||
            result.libraryBenchmark ||
            result.smoke)) {
      throw ArgumentError(
        'Browse verification requires isolated --ui-check, --screenshots and --report',
      );
    }
    if (result.libraryBenchmark &&
        !RegExp(r'^[a-z0-9-]{1,40}$').hasMatch(result.benchmarkLabel)) {
      throw ArgumentError('Invalid benchmark label');
    }
    if (result.screenshots != null &&
        (!result.uiCheck ||
            result.smoke ||
            result.screenshots!.isEmpty ||
            result.report == null ||
            result.report!.isEmpty)) {
      throw ArgumentError('Screenshots require --ui-check and --report');
    }
    return result;
  }
}
