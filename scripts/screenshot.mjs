#!/usr/bin/env node
/**
 * Darwin Skill - 高清截图脚本
 *
 * 用法: node scripts/screenshot.mjs [html文件路径] [输出png路径] [--no-open]
 *
 * - 先用 playwright / playwright-core；没有就用系统里的 Chrome、Chromium 或 Edge；都没有就提示手动打开
 * - 2x 高清，只截 .card 元素
 * - 截完自动打开图片（加 --no-open 关闭）
 */

import { createRequire } from 'module';
import { execFileSync, execSync } from 'child_process';
import { existsSync, mkdtempSync, rmSync } from 'fs';
import os from 'os';
import path from 'path';
import { fileURLToPath, pathToFileURL } from 'url';

const require = createRequire(import.meta.url);
const here = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2).filter(a => !a.startsWith('--'));
const htmlPath = path.resolve(args[0] || path.join(here, '../templates/result-card.html'));
const outputPath = path.resolve(args[1] || path.join(here, '../templates/result-card.png'));
const pageUrl = pathToFileURL(htmlPath).href;

// 脚本目录（含 NODE_PATH）找不到，再找 npm 全局目录
function loadPlaywright() {
  const names = ['playwright', 'playwright-core'];
  for (const m of names) {
    try { return require(m); } catch {}
  }
  try {
    const root = execSync('npm root -g', { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
    for (const m of names) {
      try { return require(path.join(root, m)); } catch {}
    }
  } catch {}
  return null;
}

async function shootWithPlaywright() {
  const pw = loadPlaywright();
  if (!pw) return false;
  let browser;
  try {
    browser = await pw.chromium.launch();
    const page = await browser.newPage({ viewport: { width: 920, height: 1600 }, deviceScaleFactor: 2 });
    await page.goto(pageUrl, { waitUntil: 'networkidle' });
    await page.evaluate(() => document.fonts.ready);
    await page.locator('.card').screenshot({ path: outputPath, type: 'png' });
    return true;
  } catch (err) {
    console.log(`playwright 截图没成功（${err.message.split('\n')[0]}），改用系统浏览器`);
    return false;
  } finally {
    await browser?.close();
  }
}

function findBrowser() {
  let candidates;
  if (process.platform === 'darwin') {
    candidates = ['/Applications', path.join(os.homedir(), 'Applications')].flatMap(dir =>
      ['Google Chrome', 'Chromium', 'Microsoft Edge'].map(n => path.join(dir, `${n}.app/Contents/MacOS/${n}`)));
  } else if (process.platform === 'win32') {
    const dirs = [process.env.PROGRAMFILES, process.env['PROGRAMFILES(X86)'], process.env.LOCALAPPDATA].filter(Boolean);
    candidates = dirs.flatMap(dir =>
      ['Google/Chrome/Application/chrome.exe', 'Chromium/Application/chrome.exe', 'Microsoft/Edge/Application/msedge.exe']
        .map(p => path.join(dir, p)));
  } else {
    candidates = ['google-chrome', 'google-chrome-stable', 'chromium', 'chromium-browser', 'microsoft-edge']
      .map(n => `/usr/bin/${n}`).concat('/snap/bin/chromium');
  }
  return candidates.find(p => existsSync(p));
}

function shootWithBrowser() {
  const bin = findBrowser();
  if (!bin) return false;
  // 独立的临时用户目录：不碰用户正在用的浏览器
  const profile = mkdtempSync(path.join(os.tmpdir(), 'darwin-shot-'));
  const run = (...extra) => execFileSync(bin, [
    '--headless=new', '--disable-gpu', '--hide-scrollbars', '--no-first-run', `--user-data-dir=${profile}`,
    '--virtual-time-budget=5000', ...(process.getuid?.() === 0 ? ['--no-sandbox'] : []), ...extra, pageUrl,
  ], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], timeout: 60000, maxBuffer: 1 << 26 });
  try {
    // 命令行截图只能截整个窗口，先读出卡片高度（模板页尾脚本写在 <html> 上）再定窗口大小
    const height = run('--window-size=900,1600', '--dump-dom').match(/data-card-height="(\d+)"/)?.[1] || 1400;
    rmSync(outputPath, { force: true });
    run(`--window-size=900,${height}`, '--force-device-scale-factor=2', `--screenshot=${outputPath}`);
  } catch {
    // 超时或异常退出时，看图有没有写出来
  } finally {
    rmSync(profile, { recursive: true, force: true, maxRetries: 3 });
  }
  return existsSync(outputPath);
}

function openImage() {
  const [cmd, ...pre] = { win32: ['cmd', '/c', 'start', ''], darwin: ['open'] }[process.platform] || ['xdg-open'];
  try { execFileSync(cmd, [...pre, outputPath], { stdio: 'ignore' }); } catch {}
}

if (existsSync(htmlPath) && (await shootWithPlaywright() || shootWithBrowser())) {
  console.log(`截图完成: ${outputPath}`);
  if (!process.argv.includes('--no-open')) openImage();
} else {
  console.log(`无法截图，请直接打开HTML：${htmlPath}`);
  process.exitCode = 1;
}
