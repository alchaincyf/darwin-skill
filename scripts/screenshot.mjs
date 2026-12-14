#!/usr/bin/env node
/**
 * Darwin Skill - 成果卡片截图（WorkBuddy 优先用系统 Chromium，零依赖）
 *
 * 用法: node scripts/screenshot.mjs <html绝对路径> <输出png绝对路径> [--open]
 *
 * 策略（按优先级）:
 *  1. 系统 Chromium 无头截图（WorkBuddy 沙箱自带 /usr/bin/chromium，无需 npm 安装）
 *     - 2x：--force-device-scale-factor=2
 *     - 全卡片：--window-size 给足高度
 *  2. playwright / playwright-core（元素级 .card 截图，更精准）——仅当前者缺失时
 *
 * 特性: 传 --open 才尝试打开图片；找不到 HTML 直接报错退出；全程不写 macOS 专属命令。
 */

import { execSync, spawnSync } from 'child_process';
import { existsSync } from 'fs';
import { pathToFileURL } from 'url';
import path from 'path';

const args = process.argv.slice(2).filter(a => !a.startsWith('--'));
const flags = process.argv.slice(2).filter(a => a.startsWith('--'));

const htmlPath = args[0] ? path.resolve(args[0]) : null;
const outputPath = args[1] ? path.resolve(args[1]) : null;

if (!htmlPath || !outputPath) {
  console.error('用法: node screenshot.mjs <html绝对路径> <png绝对路径> [--open]');
  process.exit(2);
}
if (!existsSync(htmlPath)) {
  console.error(`找不到 HTML 文件: ${htmlPath}`);
  process.exit(2);
}

/** 探测系统 Chromium / Chrome 可执行文件 */
function findChromium() {
  for (const b of ['chromium', 'google-chrome', 'chromium-browser', 'google-chrome-stable', 'chrome']) {
    try {
      const p = execSync(`command -v ${b}`, { encoding: 'utf8' }).trim();
      if (p) return p;
    } catch { /* 继续 */ }
  }
  return null;
}

/** 策略 1：系统 Chromium 无头全卡片截图（零依赖） */
function viaSystemChromium(bin) {
  const url = pathToFileURL(htmlPath).href;
  const r = spawnSync(bin, [
    '--headless=new', '--no-sandbox', '--disable-gpu', '--hide-scrollbars',
    '--force-device-scale-factor=2', '--default-background-color=00000000',
    '--window-size=960,1560', `--screenshot=${outputPath}`, url,
  ], { encoding: 'utf8', timeout: 60000 });
  if (r.status === 0 && existsSync(outputPath)) {
    console.log(`截图完成(系统Chromium,2x): ${outputPath}`);
    return true;
  }
  console.warn(`系统Chromium截图失败(退出码${r.status || '?'})，转 playwright 兜底`);
  return false;
}

/** 策略 2：playwright / playwright-core（元素级 .card 截图） */
async function viaPlaywright() {
  const candidates = ['playwright', 'playwright-core'];
  let pw = null;
  for (const name of candidates) {
    try { pw = await import(name); break; } catch { /* 继续 */ }
  }
  if (!pw) {
    try {
      const globalRoot = execSync('npm root -g', { encoding: 'utf8' }).trim();
      for (const name of candidates) {
        const entry = path.join(globalRoot, name, 'index.js');
        if (existsSync(entry)) { pw = await import(pathToFileURL(entry).href); break; }
      }
    } catch { /* 忽略 */ }
  }
  if (!pw) {
    console.error('未找到 playwright 且系统 Chromium 不可用。');
    console.error('  系统 Chromium 通常在 /usr/bin/chromium 或 /usr/bin/google-chrome');
    console.error('  或安装: npm i -g playwright-core');
    return false;
  }
  const browser = await (pw.chromium ?? pw.default.chromium).launch();
  try {
    const context = await browser.newContext({ viewport: { width: 920, height: 1600 }, deviceScaleFactor: 2 });
    const page = await context.newPage();
    await page.goto(pathToFileURL(htmlPath).href, { waitUntil: 'networkidle' });
    await page.evaluate(() => document.fonts.ready);
    await page.waitForTimeout(1500);
    const card = page.locator('.card').first();
    if (await card.count()) {
      await card.screenshot({ path: outputPath, type: 'png' });
      const box = await card.boundingBox();
      console.log(`截图完成(playwright,.card,2x): ${outputPath}`);
      console.log(`卡片 CSS ${Math.round(box.width)}x${Math.round(box.height)} → 输出 ${Math.round(box.width * 2)}x${Math.round(box.height * 2)}`);
    } else {
      console.warn('未找到 .card，退化为整页截图');
      await page.screenshot({ path: outputPath, type: 'png', fullPage: true });
      console.log(`截图完成(playwright,整页): ${outputPath}`);
    }
  } finally {
    await browser.close();
  }
  return true;
}

const bin = findChromium();
let ok = bin ? viaSystemChromium(bin) : false;
if (!ok) ok = await viaPlaywright();
if (!ok) process.exit(1);

if (flags.includes('--open')) {
  const opener = process.platform === 'darwin' ? 'open'
    : process.platform === 'win32' ? 'start ""'
      : 'xdg-open';
  try {
    execSync(`${opener} "${outputPath}"`, { stdio: 'ignore' });
  } catch {
    console.log('（当前环境无法自动打开图片，请手动查看）');
  }
}
