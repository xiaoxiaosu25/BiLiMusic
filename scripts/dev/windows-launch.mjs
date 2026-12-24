import {spawn, spawnSync} from 'node:child_process';
import {randomUUID} from 'node:crypto';
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';
import {createInterface} from 'node:readline';
import {setTimeout as delay} from 'node:timers/promises';
import {paths, root} from '../workspace-paths.mjs';

function isProcessAlive(pid) {
  if (!Number.isInteger(pid) || pid <= 0) return false;
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    return error?.code === 'EPERM';
  }
}

async function waitForExitByPid(pid, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (!isProcessAlive(pid)) return true;
    await delay(150);
  }
  return !isProcessAlive(pid);
}

function powershell(script, env) {
  const encoded = Buffer.from(script, 'utf16le').toString('base64');
  return spawnSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-EncodedCommand', encoded], {
    encoding: 'utf8',
    windowsHide: true,
    env: {...process.env, ...env},
  });
}

function extractStopFile(commandLine) {
  const entireArgumentQuoted = /(?:^|\s)(?:"(?:--dart-entrypoint-args=)?|--dart-entrypoint-args=")--launcher-stop-file=([^"]+)"(?=\s|$)/i;
  const flag = /(?:^|\s)(?:--dart-entrypoint-args=)?--launcher-stop-file=(?:"([^"]+)"|([^\s"]+))(?=\s|$)/i;
  const quoted = entireArgumentQuoted.exec(commandLine);
  const match = flag.exec(commandLine);
  return quoted?.[1] ?? match?.[1] ?? match?.[2];
}

function decodeFlutterStopFile(commandLine) {
  const argMatch = /-EncodedFlutterArguments\s+"?([A-Za-z0-9+/=]+)"?(?=\s|$)/i.exec(commandLine);
  if (!argMatch) return;
  try {
    const args = JSON.parse(Buffer.from(argMatch[1], 'base64').toString('utf8'));
    const prefix = '--dart-entrypoint-args=--launcher-stop-file=';
    return args.find(arg => typeof arg === 'string' && arg.startsWith(prefix))?.slice(prefix.length);
  } catch {
    return undefined;
  }
}

export function ownedLauncherProcesses(rows, {debugExePaths, cache, flutterScripts}) {
  const debugExecutables = new Set(debugExePaths.map(exe => path.win32.normalize(exe).toLowerCase()));
  const cacheDirectory = path.win32.normalize(cache).toLowerCase();
  const wrapperScripts = flutterScripts.map(script => path.win32.normalize(script).toLowerCase());
  const wrapperNames = new Set(['pwsh.exe', 'powershell.exe', 'cmd.exe', 'dart.exe', 'dartaotruntime.exe']);
  const stopFileName = /^windows-launch-[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\.stop$/i;
  const apps = [];
  const wrappers = [];
  for (const row of rows) {
    if (!row || typeof row.ProcessId !== 'number') continue;
    const name = String(row.Name ?? '').toLowerCase();
    const executable = path.win32.normalize(String(row.ExecutablePath ?? '')).toLowerCase();
    const app = name === 'bilimusic.exe' && debugExecutables.has(executable);
    if (!app && !wrapperNames.has(name)) continue;
    const command = String(row.CommandLine ?? '');
    const stopFile = extractStopFile(command) ??
      (wrapperScripts.some(script => command.toLowerCase().includes(script)) ? decodeFlutterStopFile(command) : undefined);
    if (!stopFile || !path.win32.isAbsolute(stopFile)) continue;
    const normalized = path.win32.normalize(stopFile);
    if (path.win32.dirname(normalized).toLowerCase() === cacheDirectory &&
        stopFileName.test(path.win32.basename(normalized))) {
      (app ? apps : wrappers).push({
        pid: row.ProcessId,
        createdAt: row.CreatedAt,
        stopFile: normalized,
      });
    }
  }
  return {apps, wrappers};
}

function queryStaleLaunchProcesses() {
  const flutterScript = path.join(root, 'scripts', 'dev', 'flutter.ps1');
  const legacyFlutterScript = path.join(root, 'scripts', 'flutter.ps1');
  const options = {
    debugExePaths: [paths.build, path.join(root, 'build')].map(
      directory => path.join(directory, 'windows', 'x64', 'runner', 'Debug', 'bilimusic.exe'),
    ),
    cache: paths.cache,
    flutterScripts: [flutterScript, legacyFlutterScript],
  };
  const result = powershell(`
$ErrorActionPreference = 'Stop'
$items = Get-CimInstance Win32_Process | Where-Object {
  $_.Name -eq 'bilimusic.exe' -or ($_.CommandLine -and (
    $_.CommandLine.ToLowerInvariant().Contains($env:BILIMUSIC_LAUNCH_PREFIX) -or
    $_.CommandLine.ToLowerInvariant().Contains($env:BILIMUSIC_FLUTTER_SCRIPT) -or
    $_.CommandLine.ToLowerInvariant().Contains($env:BILIMUSIC_LEGACY_FLUTTER_SCRIPT)
  ))
} | Select-Object ProcessId, Name, ExecutablePath, CommandLine,
    @{Name='CreatedAt'; Expression={if ($_.CreationDate) { $_.CreationDate.ToUniversalTime().ToString('o') }}}
@($items) | ConvertTo-Json -Compress
`, {
    BILIMUSIC_LAUNCH_PREFIX: path.join(paths.cache, 'windows-launch-').toLowerCase(),
    BILIMUSIC_FLUTTER_SCRIPT: flutterScript.toLowerCase(),
    BILIMUSIC_LEGACY_FLUTTER_SCRIPT: legacyFlutterScript.toLowerCase(),
  });
  if (result.status !== 0 || !result.stdout?.trim()) return {apps: [], wrappers: []};
  try {
    const rows = JSON.parse(result.stdout.trim());
    return ownedLauncherProcesses(Array.isArray(rows) ? rows : [rows], options);
  } catch {
    return {apps: [], wrappers: []};
  }
}

function killTree(pid) {
  if (!isProcessAlive(pid)) return;
  spawnSync('taskkill.exe', ['/PID', String(pid), '/T', '/F'], {
    stdio: 'ignore',
    windowsHide: true,
  });
}

function killStaleProcess({pid, createdAt}) {
  if (!createdAt || !isProcessAlive(pid)) return;
  const match = powershell(`
$item = Get-CimInstance Win32_Process -Filter "ProcessId = $env:BILIMUSIC_STALE_PID"
if ($item.CreationDate -and $item.CreationDate.ToUniversalTime().ToString('o') -eq $env:BILIMUSIC_STALE_STARTED_AT) {
  exit 0
}
exit 1
`, {BILIMUSIC_STALE_PID: String(pid), BILIMUSIC_STALE_STARTED_AT: createdAt});
  if (match.status === 0) killTree(pid);
}

async function stopStaleLaunchProcesses() {
  const {apps, wrappers} = queryStaleLaunchProcesses();
  if (apps.length === 0 && wrappers.length === 0) return;

  const createdStopFiles = [];
  try {
    for (const app of apps) {
      console.log(`Stopping previous BiLiMusic debug instance (PID ${app.pid}) before rebuilding…`);
      try {
        fs.writeFileSync(app.stopFile, '', {flag: 'wx'});
        createdStopFiles.push(app.stopFile);
      } catch (error) {
        if (error.code !== 'EEXIST') throw error;
      }
    }

    for (const app of apps) {
      if (!await waitForExitByPid(app.pid, 8000)) {
        killStaleProcess(app);
        await waitForExitByPid(app.pid, 3000);
      }
    }

    if (wrappers.length > 0) {
      const deadline = Date.now() + 2000;
      while (Date.now() < deadline && wrappers.some((w) => isProcessAlive(w.pid))) {
        await delay(150);
      }
      for (const wrapper of wrappers) {
        killStaleProcess(wrapper);
      }
    }
    await delay(250);
  } finally {
    for (const file of createdStopFiles) {
      try { fs.rmSync(file, {force: true}); } catch {}
    }
  }
}

function listen(server, pipe) {
  return new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(pipe, () => {
      server.off('error', reject);
      resolve();
    });
  });
}

function requestRelaunch(pipe) {
  return new Promise((resolve, reject) => {
    const socket = net.connect(pipe);
    socket.setEncoding('utf8');
    let response = '';
    socket.on('data', (chunk) => { response += chunk; });
    socket.once('end', () => resolve(response.trim()));
    socket.once('error', reject);
    socket.setTimeout(1500, () => socket.destroy(new Error('Launcher is not responding')));
  });
}

export async function launchWindows(flutterInvocation) {
  const identity = Buffer.from(paths.instance.toLowerCase()).toString('base64url');
  const pipe = `\\\\.\\pipe\\BiLiMusic-${identity}`;
  let relaunch = false;
  let stopSession;
  const server = net.createServer((socket) => {
    socket.on('error', () => {});
    try {
      if (stopSession?.()) {
        relaunch = true;
        socket.end('relaunch\n');
      } else {
        socket.end('starting\n');
      }
    } catch (error) {
      console.error(`Cannot request shutdown: ${error.message}`);
      socket.end('error\n');
    }
  });
  for (let attempt = 0; ; attempt++) {
    try {
      await listen(server, pipe);
      break;
    } catch (error) {
      if (error.code !== 'EADDRINUSE') throw error;
      try {
        const response = await requestRelaunch(pipe);
        if (response === 'starting') console.log('BiLiMusic is already starting. Keep the original launcher open.');
        else if (response === 'relaunch') console.log('BiLiMusic will rebuild in the original launcher.');
        else throw new Error('Unexpected response from the existing launcher');
        return 0;
      } catch (connectionError) {
        // The existing launcher may have finished between listen and connect.
        if (attempt === 10 || !['ENOENT', 'ECONNREFUSED'].includes(connectionError.code)) throw connectionError;
        await delay(100);
      }
    }
  }

  let activeSession;
  const onSignal = () => {
    relaunch = false;
    activeSession?.terminate();
  };
  for (const sig of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(sig, onSignal);

  try {
    fs.mkdirSync(paths.instance, {recursive: true});
    let status;
    do {
      relaunch = false;
      await stopStaleLaunchProcesses();
      const sessionPath = path.join(paths.cache, `windows-launch-${randomUUID()}`);
      const stopFile = `${sessionPath}.stop`;
      const startupFile = `${sessionPath}.startup`;
      console.log('Building and starting BiLiMusic…');
      const session = runSession(flutterInvocation, stopFile, startupFile);
      activeSession = session;
      stopSession = session.stop;
      try {
        status = await session.finished;
      } finally {
        stopSession = undefined;
        activeSession = undefined;
        fs.rmSync(stopFile, {force: true});
        fs.rmSync(startupFile, {force: true});
      }
    } while (relaunch);
    return status;
  } finally {
    for (const sig of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.off(sig, onSignal);
    server.close();
  }
}

function runSession(flutterInvocation, stopFile, startupFile) {
  const {program, parameters, options} = flutterInvocation([
    'run', '-d', 'windows', '--machine',
    `--dart-entrypoint-args=--data-dir=${paths.instance}`,
    `--dart-entrypoint-args=--launcher-stop-file=${stopFile}`,
    `--dart-entrypoint-args=--launcher-startup-file=${startupFile}`,
  ]);
  const flutter = spawn(program, parameters, {...options, stdio: ['pipe', 'pipe', 'inherit']});
  const lines = createInterface({input: flutter.stdout});
  let appId;
  let startup;
  let startupPoll;
  let stopping = false;
  let stopTimer;
  let reloadTimer;
  let reloadPending = false;
  let reloadInProgress = false;

  const send = (id, method) => {
    flutter.stdin.write(`${JSON.stringify([{id, method, params: {appId}}])}\n`);
  };
  flutter.stdin.on('error', (error) => {
    if (error.code !== 'EPIPE') console.error(error.message);
  });

  function reload() {
    if (stopping || !appId || startup !== 'ready' || !reloadPending || reloadInProgress || reloadTimer) return;
    reloadPending = false;
    reloadInProgress = true;
    send(1, 'app.restart');
  }

  const watcher = fs.watch(path.join(root, 'lib'), {recursive: true}, (_, filename) => {
    if (stopping || !filename?.endsWith('.dart')) return;
    reloadPending = true;
    clearTimeout(reloadTimer);
    reloadTimer = setTimeout(() => {
      reloadTimer = undefined;
      reload();
    }, 350);
  });
  watcher.on('error', (error) => console.error(`Cannot watch Dart files: ${error.message}`));

  function checkStartup({closed = false} = {}) {
    let state;
    try {
      state = fs.readFileSync(startupFile, 'utf8').trim();
    } catch (error) {
      if (error.code === 'ENOENT') return;
      clearInterval(startupPoll);
      console.error(`Cannot read BiLiMusic startup status: ${error.message}`);
      return;
    }
    if (!state || state === startup) return;
    startup = state;
    if (state === 'ready') {
      clearInterval(startupPoll);
      if (!closed) {
        console.log('BiLiMusic is ready. Save Dart files for hot reload. Double-click start.cmd to rebuild.');
        reload();
      }
    } else if (state.startsWith('failed:')) {
      console.error(`BiLiMusic startup failed (${state.slice(7)}). See ${path.join(paths.instance, 'logs', 'client.jsonl')}.`);
    }
  }

  function waitForExit() {
    stopTimer = setTimeout(() => {
      console.warn('BiLiMusic did not finish exiting. Stopping the previous debug session.');
      send(2, 'app.stop');
    }, 15000);
  }

  lines.on('line', (line) => {
    let messages;
    try { messages = JSON.parse(line); } catch { console.log(line); return; }
    if (!Array.isArray(messages)) { console.log(line); return; }
    for (const {event, params, id, error, result} of messages) {
      if (event === 'app.started') {
        appId = params.appId;
        startupPoll = setInterval(checkStartup, 250);
        checkStartup();
      } else if (event === 'app.log' || event === 'daemon.logMessage') {
        console.log(params.log ?? params.message);
      } else if (event === 'app.progress' && params.message) {
        console.log(params.message);
      } else if (id === 1) {
        reloadInProgress = false;
        if (error || result?.code !== 0) {
          console.error(`Hot reload failed: ${error ?? result?.message ?? 'unknown error'}`);
        }
        reload();
      } else if (error || (event === 'app.stop' && params.error)) {
        console.error(error ?? params.error);
      }
    }
  });

  const finished = new Promise((resolve, reject) => {
    flutter.once('error', reject);
    flutter.once('close', (code) => {
      checkStartup({closed: true});
      if (startup === 'existing') {
        console.log('BiLiMusic is already open.');
        resolve(0);
      } else if (!stopping && startup !== 'ready') {
        if (!startup) console.error('BiLiMusic exited before it finished starting. Check the build output above.');
        resolve(code || 1);
      } else {
        resolve(code ?? 1);
      }
    });
  }).finally(() => {
    clearInterval(startupPoll);
    clearTimeout(stopTimer);
    clearTimeout(reloadTimer);
    watcher.close();
    lines.close();
  });

  return {
    finished,
    stop() {
      if (stopping || !appId || (startup !== 'ready' && !startup?.startsWith('failed:'))) return false;
      console.log('Closing BiLiMusic before rebuilding…');
      fs.writeFileSync(stopFile, '');
      stopping = true;
      waitForExit();
      return true;
    },
    terminate() {
      if (this.stop()) return;
      stopping = true;
      if (flutter.pid) killTree(flutter.pid);
    },
  };
}
