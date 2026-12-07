import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';

const backend = fileURLToPath(new URL('../', import.meta.url));
const entry = path.join(backend, 'dist/index.js');
const test = process.argv.includes('--test');
const label = test ? 'ai.openclaw.medclaw-install-test' : 'ai.openclaw.gateway';
const port = test ? 28789 : 18789;
const state = path.join(os.homedir(), '.openclaw');
const configPath = path.join(state, 'openclaw.json');
const plist = path.join(os.homedir(), 'Library/LaunchAgents', label + '.plist');
const env = {
  PATH: '/usr/bin:/bin:/usr/sbin:/sbin',
  HOME: os.homedir(),
  USER: os.userInfo().username,
  OPENCLAW_STATE_DIR: state,
  OPENCLAW_LAUNCHD_LABEL: label,
  OPENCLAW_DISABLE_BONJOUR: '1',
};
const domain = 'gui/' + process.getuid();
const service = domain + '/' + label;
const launchctl = (...args) => spawnSync('/bin/launchctl', args, { encoding: 'utf8' });
const run = (args, stateDir = state, timeout = 30000) => spawnSync(process.execPath, args, {
  cwd: backend,
  env: { ...env, OPENCLAW_STATE_DIR: stateDir },
  encoding: 'utf8',
  timeout,
});
const read = (file) => fs.existsSync(file) ? fs.readFileSync(file) : null;
const write = (file, value) => fs.writeFileSync(file, value, { mode: 0o600 });
const json = (value) => JSON.stringify(value, null, 2) + '\n';
const fail = (message) => { throw new Error(message); };


function provisionConda() {
  // Keep the same prefix the packaged skill installer probes on every platform.
  const prefix = path.join(state, 'miniconda');
  const condaWorks = () => ['condabin', 'bin'].some((dir) =>
    spawnSync(path.join(prefix, dir, 'conda'), ['--version'], {
      env, stdio: 'ignore', timeout: 10000,
    }).status === 0,
  );
  if (condaWorks()) return;

  const installer = path.join(backend, 'runtime/installers/Miniforge3-26.9.4-2-MacOSX-arm64.sh');
  if (!fs.existsSync(installer)) fail('安装包缺少 Conda 安装程序。');
  const logsDir = path.join(state, 'logs');
  fs.mkdirSync(logsDir, { recursive: true });
  const logPath = path.join(logsDir, 'conda-install.log');
  const log = fs.openSync(logPath, 'a', 0o600);
  try {
    // Reserve only a new prefix. An existing directory may contain user environments.
    try {
      fs.mkdirSync(prefix, { mode: 0o700 });
    } catch (error) {
      if (error.code !== 'EEXIST') throw error;
      fail('已有的 OpenClaw Conda 无法运行，请检查 ' + prefix + '。');
    }
    try {
      const result = spawnSync('/bin/bash', [installer, '-b', '-f', '-p', prefix], {
        env, stdio: ['ignore', log, log], timeout: 240000,
      });
      if (result.status !== 0 || !condaWorks()) fail('Conda 安装失败，请查看 ' + logPath + '。');
    } catch (error) {
      fs.rmSync(prefix, { recursive: true, force: true });
      throw error;
    }
    console.log('MedClaw Conda 已就绪。');
  } finally {
    fs.closeSync(log);
  }
}

async function main() {
  if (process.getuid() === 0) fail('请在登录的 macOS 用户会话中初始化网关。');
  if (test && state === path.join(os.userInfo().homedir, '.openclaw')) {
    fail('测试安装需要使用单独的用户目录。');
  }
  process.umask(0o077);
  fs.mkdirSync(state, { recursive: true });
  const stage = fs.mkdtempSync(path.join(state, '.medclaw-install-'));
  try {
    const previous = read(configPath);
    const oldPlist = read(plist);
    const oldService = launchctl('print', service);
    const wasRunning = oldService.status === 0;
    const old = previous ? JSON.parse(previous) : {};
    const provider = old.models?.providers?.['medclaw-primary'];
    const isMedClaw = Boolean(provider || old.plugins?.entries?.['medclaw-interaction']);
    if (!isMedClaw && (previous || oldPlist || wasRunning)) {
      fail('检测到已有的 OpenClaw 安装。请先迁移该配置，再安装 Aether Study。');
    }
    if (old.gateway?.port && old.gateway.port !== port) {
      fail('已有 MedClaw 网关使用不同的端口，请先调整本机网关端口。');
    }
    const oldRawEmbedding = old.plugins?.entries?.kb?.config?.embedding;
    const embedding = oldRawEmbedding?.baseUrl && typeof oldRawEmbedding.baseUrl === 'string'
      ? oldRawEmbedding : provider;
    const options = {
      modelFromClient: true,
      gatewayToken: typeof old.gateway?.auth?.token === 'string' ? old.gateway.auth.token : undefined,
      embedding: { baseUrl: 'http://127.0.0.1:9/v1', model: 'bge-m3', dimensions: 1024 },
    };
    const params = path.join(stage, 'deploy.json');
    const stagedConfig = path.join(stage, 'openclaw.json');
    if (previous) write(stagedConfig, previous);
    write(params, json(options));
    const configure = run([
      path.join(backend, 'scripts/medclaw-deploy.mjs'), '--config', params,
      '--pkg-root', backend, '--state-dir', stage, '--port', String(port), '--config-only',
    ], stage);
    if (configure.status !== 0) fail('无法生成 MedClaw 网关配置。');

    const config = JSON.parse(fs.readFileSync(stagedConfig));
    if (config.env?.vars) {
      delete config.env.vars.NODE_TLS_REJECT_UNAUTHORIZED;
      if (!Object.keys(config.env.vars).length) delete config.env;
    }
    config.update = { ...old.update, checkOnStart: false };
    const entries = config.plugins.entries;
    if (embedding?.baseUrl) {
      const kb = entries.kb.config.embedding;
      kb.baseUrl = embedding.baseUrl;
      kb.apiKey = embedding.apiKey ?? '';
      kb.model = embedding === provider ? 'bge-m3' : embedding.model || 'bge-m3';
      if (embedding === provider) kb.dimensions = 1024;
      else if (Number.isInteger(embedding.dimensions)) kb.dimensions = embedding.dimensions;
      else delete kb.dimensions;
    }
    const priorImaging = old.plugins?.entries?.['imaging-skills']?.config;
    if (priorImaging && entries['imaging-skills']) {
      for (const key of ['brokerBaseUrl', 'brokerToken']) {
        if (priorImaging[key]) entries['imaging-skills'].config[key] = priorImaging[key];
      }
    }
    if (isMedClaw && old.plugins?.entries?.tavily) {
      entries.tavily = old.plugins.entries.tavily;
      if (!config.plugins.allow.includes('tavily')) config.plugins.allow.push('tavily');
    }
    const configText = JSON.stringify(config, (_key, value) => {
      if (typeof value === 'string' && value.startsWith(stage + '/')) return state + value.slice(stage.length);
      return value;
    }, 2) + '\n';
    write(stagedConfig, configText);
    const validate = run([entry, 'config', 'validate', '--json'], stage);
    if (validate.status !== 0) fail('生成的网关配置未通过校验。');

    {
      const listeners = spawnSync('/usr/sbin/lsof', ['-nP', '-t', '-iTCP:' + port, '-sTCP:LISTEN'], { encoding: 'utf8' });
      const pid = oldService.stdout?.match(/^\s*pid = (\d+)$/m)?.[1];
      const occupied = (listeners.stdout ?? '').trim().split(/\s+/).filter(Boolean);
      if (occupied.some((listener) => listener !== pid)) fail('本机端口 ' + port + ' 已被其他服务占用。');
    }
    provisionConda();
    for (const dir of fs.readdirSync(stage).filter((name) => /^workspace(?:-|$)/.test(name))) {
      const source = path.join(stage, dir, 'IDENTITY.md');
      if (!fs.existsSync(source)) continue;
      const destination = path.join(state, dir);
      fs.mkdirSync(destination, { recursive: true });
      try { fs.copyFileSync(source, path.join(destination, 'IDENTITY.md'), fs.constants.COPYFILE_EXCL); }
      catch (error) { if (error.code !== 'EEXIST') throw error; }
    }
    const current = read(configPath);
    if (Boolean(previous) !== Boolean(current) || (previous && !previous.equals(current))) {
      fail('安装期间网关配置已改变，请重试安装。');
    }
    if (previous) write(configPath + '.pre-macos-install-' + Date.now() + '.bak', previous);
    fs.renameSync(stagedConfig, configPath);
    try {
      const install = run([entry, 'gateway', 'install', '--port', String(port), '--force', '--json']);
      if (install.status !== 0) fail('无法注册 OpenClaw 后台服务。');
      for (const deadline = Date.now() + 30000; Date.now() < deadline;) {
        try {
          const reply = await fetch('http://127.0.0.1:' + port + '/healthz', { signal: AbortSignal.timeout(1000) });
          if (reply.ok && (await reply.json()).ok === true) {
            const rpc = run([entry, 'gateway', 'call', 'health', '--timeout', '4000', '--json'], state, 6500);
            if (rpc.status === 0) {
              console.log('MedClaw 网关已启动，端口 ' + port + '。');
              return;
            }
          }
        } catch { /* launchd starts the service asynchronously */ }
        await delay(1000);
      }
      fail('MedClaw 网关未通过启动检查。日志在 ~/.openclaw/logs。');
    } catch (error) {
      launchctl('bootout', service);
      if (previous) write(configPath, previous);
      else fs.rmSync(configPath, { force: true });
      if (oldPlist) {
        write(plist, oldPlist);
        if (wasRunning) launchctl('bootstrap', domain, plist);
      } else fs.rmSync(plist, { force: true });
      throw error;
    }
  } finally {
    fs.rmSync(stage, { recursive: true, force: true });
  }
}

main().catch((error) => {
  console.error('Aether Study 安装失败。' + error.message);
  process.exitCode = 1;
});
