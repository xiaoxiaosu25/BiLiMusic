import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {formatApkTimestamp, readAppVersion, standardIpaFileName} from './build-outputs.mjs';

function run(program, args, options) {
  const outcome = spawnSync(program, args, {...options, stdio: 'inherit'});
  if (outcome.error) throw outcome.error;
  if (outcome.status !== 0) {
    throw new Error(`${path.basename(program)} failed with ${outcome.signal ?? outcome.status}`);
  }
}

function signedIpa(directory) {
  const entries = fs.existsSync(directory) ? fs.readdirSync(directory, {withFileTypes: true}) : [];
  const files = entries.filter(entry => entry.isFile() &&
    entry.name.endsWith('.ipa') && fs.statSync(path.join(directory, entry.name)).size > 0);
  if (files.length !== 1) throw new Error('Expected one newly exported signed IPA in ' + directory);
  return path.join(directory, files[0].name);
}

function signingConfigurationError({root, options}) {
  const parentConfig = options.env?.XCODE_XCCONFIG_FILE?.trim();
  if (parentConfig) {
    const resolved = path.resolve(options.cwd, parentConfig);
    if (!fs.existsSync(resolved) || !fs.statSync(resolved).isFile()) {
      return `XCODE_XCCONFIG_FILE does not exist: ${resolved}`;
    }
    return null;
  }
  let project = '';
  try {
    project = fs.readFileSync(path.join(root, 'ios', 'Runner.xcodeproj', 'project.pbxproj'), 'utf8');
  } catch {
    project = '';
  }
  if (/DEVELOPMENT_TEAM\s*=\s*"?[A-Za-z0-9]{10}"?\s*;/.test(project)) return null;
  return 'Signed iOS IPA export requires an Apple development team and provisioning profile. ' +
    'Set XCODE_XCONFIG_FILE to a protected xcconfig outside the repository (for example with ' +
    'DEVELOPMENT_TEAM, CODE_SIGN_STYLE and PROVISIONING_PROFILE_SPECIFIER), or configure ' +
    'DEVELOPMENT_TEAM in the Xcode project. Use --unsigned only for local build verification; ' +
    'unsigned IPAs are not distribution artifacts.';
}

export function buildIosIpa({root, paths, plan, flutterInvocation}) {
  const outputDir = plan.outputDir
    ? path.resolve(plan.outputDir)
    : path.join(paths.artifacts, 'ios-ipa');
  const outputName = plan.outputName ?? standardIpaFileName({
    version: readAppVersion(root),
    ...plan,
    timestamp: formatApkTimestamp(),
  });
  if (path.basename(outputName) !== outputName || outputName === '.' || outputName === '..') {
    throw new Error('--output-name must be a file name');
  }

  const locked = path.join(paths.build, 'ios-ipa.lock');
  try {
    fs.mkdirSync(locked);
  } catch (error) {
    if (error.code !== 'EEXIST') throw error;
    throw new Error('An iOS IPA build already owns ' + locked);
  }
  const previousOutput = path.join(locked, 'previous-output');
  const buildOutput = plan.unsigned
    ? path.join(paths.build, 'ios', 'iphoneos', 'Runner.app')
    : path.join(paths.build, 'ios', 'ipa');
  let delivered = false;
  try {
    const {program, parameters, options} = flutterInvocation([
      'build', plan.unsigned ? 'ios' : 'ipa', ...plan.flags,
      ...(plan.unsigned ? ['--no-codesign'] : []),
      ...(plan.adHoc ? ['--export-method=ad-hoc'] : []),
    ]);
    if (!plan.unsigned) {
      const signingError = signingConfigurationError({root, options});
      if (signingError) throw new Error(signingError);
    }
    const parentConfig = options.env.XCODE_XCCONFIG_FILE;
    const entitlement = plan.carplay ? 'Runner.entitlements' : 'Runner-NoCarPlay.entitlements';
    const config = path.join(locked, 'Signing.xcconfig');
    const include = parentConfig ? path.resolve(options.cwd, parentConfig) : '';
    if (/["\r\n]/.test(include)) throw new Error('Unsupported Xcode configuration path');
    fs.writeFileSync(config, [
      ...(include ? [`#include "${include}"`] : []),
      `BILIMUSIC_IOS_ENTITLEMENTS = Runner/${entitlement}`,
      '',
    ].join('\n'));

    // An archive can succeed even when Flutter fails to export its IPA.
    if (fs.existsSync(buildOutput)) fs.renameSync(buildOutput, previousOutput);
    run(program, parameters, {
      ...options,
      env: {...options.env, XCODE_XCCONFIG_FILE: config},
    });

    fs.mkdirSync(outputDir, {recursive: true});
    const staging = fs.mkdtempSync(path.join(outputDir, '.ipa-'));
    try {
      const stagedIpa = path.join(staging, 'build.ipa');
      if (plan.unsigned) {
        if (!fs.statSync(buildOutput, {throwIfNoEntry: false})?.isDirectory()) {
          throw new Error('Expected a newly built Runner.app in ' + buildOutput);
        }
        const payload = path.join(locked, 'Payload');
        const app = path.join(payload, 'Runner.app');
        fs.cpSync(buildOutput, app, {recursive: true, verbatimSymlinks: true});
        if (plan.carplay) {
          const signing = spawnSync('codesign', [
            '--force', '--sign', '-', '--entitlements',
            path.join(root, 'ios', 'Runner', entitlement), app,
          ], {stdio: 'inherit'});
          if (signing.status !== 0) {
            console.warn('Could not attach CarPlay entitlements to the unsigned IPA.');
          }
        }
        run('zip', ['-qry', stagedIpa, 'Payload'], {cwd: locked});
      } else {
        fs.copyFileSync(signedIpa(buildOutput), stagedIpa);
      }
      const target = path.join(outputDir, outputName);
      fs.renameSync(stagedIpa, target);
      delivered = true;
      return target;
    } finally {
      fs.rmSync(staging, {recursive: true, force: true});
    }
  } finally {
    if (!delivered && fs.existsSync(previousOutput)) {
      if (fs.existsSync(buildOutput)) fs.renameSync(buildOutput, path.join(locked, 'failed-output'));
      fs.renameSync(previousOutput, buildOutput);
    }
    fs.rmSync(locked, {recursive: true, force: true});
  }
}
