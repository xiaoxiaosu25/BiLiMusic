import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

export const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const standalonePaths = {
  build: 'build',
  artifacts: 'artifacts',
  testRuntime: 'runtime/tests',
  cache: '.cache/bilimusic',
  instance: 'data',
};
const directoryKeys = Object.keys(standalonePaths);
const outputKeys = directoryKeys.filter(key => key !== 'instance');
const otherOutputKeys = outputKeys.filter(key => key !== 'build');

function readPathFile(projectRoot, name, optional = false) {
  try {
    return JSON.parse(fs.readFileSync(path.join(projectRoot, name), 'utf8'));
  } catch (error) {
    if (optional && error.code === 'ENOENT') return {};
    throw new Error(`Cannot read ${name}: ${error.message}`, {cause: error});
  }
}

function resolvePath(projectRoot, value, key) {
  if (typeof value !== 'string' || !value.trim()) throw new Error(`Invalid path for ${key}`);
  return path.resolve(projectRoot, value);
}

function contains(parent, directory) {
  const relative = path.relative(parent, directory);
  return relative !== '..' && !relative.startsWith(`..${path.sep}`) && !path.isAbsolute(relative);
}

function isFile(file) {
  try {
    return fs.statSync(file, {throwIfNoEntry: false})?.isFile() ?? false;
  } catch (error) {
    if (['ENOENT', 'ENOTDIR', 'EINVAL'].includes(error.code)) return false;
    if (['EACCES', 'EPERM', 'UNKNOWN'].includes(error.code)) {
      // Windows Store App Execution Aliases (e.g. WindowsApps/pwsh.exe) deny
      // stat() on the reparse point while lstat() and process launch succeed.
      // Malformed PATH entries may also report UNKNOWN; skip them via lstat.
      try {
        const entry = fs.lstatSync(file, {throwIfNoEntry: false});
        return entry != null && !entry.isDirectory();
      } catch {
        return false;
      }
    }
    throw error;
  }
}

// Resolve existing ancestors as well as paths that have yet to be created.
function directoryLocation(directory) {
  if (!fs.lstatSync(directory, {throwIfNoEntry: false})) {
    const parent = path.dirname(directory);
    if (parent === directory) throw new Error(`Directory root is unavailable: ${directory}`);
    return path.join(directoryLocation(parent), path.basename(directory));
  }
  if (!fs.statSync(directory, {throwIfNoEntry: false})?.isDirectory()) {
    throw new Error(`Expected a directory or a working directory link at ${directory}`);
  }
  return fs.realpathSync(directory);
}

function directoryLocations(selected) {
  return Object.fromEntries(directoryKeys.map(key => [key, directoryLocation(selected[key])]));
}

function assertSeparateDirectories(locations) {
  function requireSeparate(first, second) {
    if (contains(locations[first], locations[second]) || contains(locations[second], locations[first])) {
      throw new Error(`${first} and ${second} must be separate directories`);
    }
  }
  for (const key of outputKeys) requireSeparate('instance', key);
  for (const key of otherOutputKeys) requireSeparate('build', key);
}

export function resolveWorkspacePaths(projectRoot) {
  const declaration = readPathFile(projectRoot, 'workspace.paths.json');
  if (declaration?.schemaVersion !== 1 || declaration.project !== 'BiLiMusic') {
    throw new Error('Invalid project path declaration');
  }
  const studio = resolvePath(projectRoot, declaration.paths?.studio, 'studio');
  const platform = resolvePath(projectRoot, declaration.paths?.platform, 'platform');
  const inStudio = path.relative(path.join(studio, 'projects'), path.dirname(projectRoot)) === '' &&
    isFile(path.join(platform, 'scripts', 'workspace-layout.json')) &&
    isFile(path.join(platform, 'scripts', 'workspace.mjs'));

  const overrides = readPathFile(projectRoot, 'workspace.paths.local.json', true);
  if (!overrides || typeof overrides !== 'object' || Array.isArray(overrides) ||
      Object.keys(overrides).some(key => !directoryKeys.includes(key))) {
    throw new Error(`workspace.paths.local.json accepts only: ${directoryKeys.join(', ')}`);
  }
  const resolved = {studio: inStudio ? studio : null, platform: inStudio ? platform : null};
  for (const key of directoryKeys) {
    const explicit = Object.hasOwn(overrides, key);
    const value = explicit ? overrides[key] : (inStudio ? declaration.paths[key] : standalonePaths[key]);
    resolved[key] = resolvePath(projectRoot, value, key);
  }
  const locations = directoryLocations(resolved);
  if (!inStudio) {
    const physicalRoot = fs.realpathSync(projectRoot);
    for (const key of directoryKeys) {
      if (!Object.hasOwn(overrides, key) && !contains(physicalRoot, locations[key])) {
        throw new Error(`Default ${key} path leaves the checkout. Set ${key} explicitly in workspace.paths.local.json.`);
      }
    }
  }
  assertSeparateDirectories(locations);
  return resolved;
}

export const paths = resolveWorkspacePaths(root);

export function preparePaths(projectRoot = root, selected = paths) {
  const locations = directoryLocations(selected);
  assertSeparateDirectories(locations);

  const build = path.join(projectRoot, 'build');
  const nativeBuild = directoryLocation(build);
  const needsLink = path.relative(nativeBuild, locations.build) !== '';
  const assertBuildTarget = () => {
    if (path.relative(directoryLocation(build), locations.build) !== '') {
      throw new Error(`build/ must resolve to ${selected.build}; existing output was left in place`);
    }
  };
  const linkExists = fs.lstatSync(build, {throwIfNoEntry: false});
  if (needsLink && linkExists) assertBuildTarget();
  if (needsLink) {
    for (const key of directoryKeys) {
      if (contains(nativeBuild, locations[key])) throw new Error(`${key} cannot use build/ while it is reserved for a build link`);
    }
  }

  for (const key of outputKeys) {
    try {
      fs.mkdirSync(selected[key], {recursive: true});
    } catch (error) {
      throw new Error(`Cannot create ${key} directory ${selected[key]}: ${error.message}`, {cause: error});
    }
  }
  if (needsLink && !linkExists) {
    try {
      fs.symlinkSync(locations.build, build, process.platform === 'win32' ? 'junction' : 'dir');
    } catch (error) {
      if (error.code !== 'EEXIST') throw error;
      assertBuildTarget();
    }
  }
}

function executableOnPath(file, env) {
  for (const entry of (env.PATH ?? '').split(path.delimiter)) {
    const directory = process.platform === 'win32' ? entry.replace(/^"(.*)"$/, '$1') : entry;
    if (!directory) continue;
    const candidate = path.resolve(directory, file);
    if (isFile(candidate)) return candidate;
  }
}

export function flutterExecutable(selected = paths, env = process.env) {
  const file = process.platform === 'win32' ? 'flutter.bat' : 'flutter';
  if (env.FLUTTER_SDK) {
    const explicit = path.resolve(env.FLUTTER_SDK, 'bin', file);
    if (isFile(explicit)) return explicit;
    throw new Error(`FLUTTER_SDK must point to the Flutter SDK directory containing bin/${file}`);
  }
  if (selected.studio) {
    const bundled = path.join(selected.studio, 'local', 'tools', 'flutter-sdk', 'bin', file);
    if (isFile(bundled)) return bundled;
  }
  const executable = executableOnPath(file, env);
  if (executable) return executable;
  throw new Error('Flutter not found. Install the SDK version in .flutter-version and set FLUTTER_SDK or add its bin directory to PATH.');
}

export function powerShellExecutable(env = process.env) {
  if (env.BILIMUSIC_PWSH) {
    const explicit = path.resolve(env.BILIMUSIC_PWSH);
    if (isFile(explicit)) return explicit;
    throw new Error('BILIMUSIC_PWSH must point to a PowerShell 7 (pwsh) executable file.');
  }
  const executable = executableOnPath('pwsh.exe', env);
  if (!executable) throw new Error('PowerShell 7 (pwsh) is required on Windows. Install it and add it to PATH.');
  return executable;
}

export function verificationFfmpeg() {
  if (process.env.BILIMUSIC_VERIFICATION_FFMPEG) return path.resolve(process.env.BILIMUSIC_VERIFICATION_FFMPEG);
  if (paths.studio) {
    const bundled = path.join(paths.studio, 'local', 'tools', 'PLAYER-001', 'ffmpeg', 'package', 'ffmpeg.exe');
    if (isFile(bundled)) return bundled;
  }
  return executableOnPath('ffmpeg.exe', process.env);
}
