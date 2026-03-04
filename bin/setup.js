#!/usr/bin/env node

'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');

// Colors
const GREEN = '\x1b[32m';
const YELLOW = '\x1b[33m';
const RED = '\x1b[31m';
const RESET = '\x1b[0m';

function ok(msg) { console.log(`${GREEN}✓${RESET} ${msg}`); }
function skip(msg) { console.log(`● ${msg}`); }
function warn(msg) { console.log(`${YELLOW}⚠${RESET} ${msg}`); }
function err(msg) { console.error(`${RED}✗${RESET} ${msg}`); }

const REPO_ROOT = path.resolve(__dirname, '..');
const HOME = os.homedir();

function symlinkTarget(linkPath) {
  try {
    return fs.readlinkSync(linkPath);
  } catch {
    return null;
  }
}

function isOurSymlink(linkPath, targetPath) {
  const target = symlinkTarget(linkPath);
  return target !== null && path.resolve(target) === path.resolve(targetPath);
}

function fileExists(p) {
  try {
    fs.lstatSync(p);
    return true;
  } catch {
    return false;
  }
}

function isSymlink(p) {
  try {
    return fs.lstatSync(p).isSymbolicLink();
  } catch {
    return false;
  }
}

function backup(filePath) {
  const bakPath = filePath + '.bak';
  fs.copyFileSync(filePath, bakPath);
  warn(`Backed up ${filePath} → ${bakPath}`);
}

function mkdirP(dirPath) {
  fs.mkdirSync(dirPath, { recursive: true });
}

function linkFile(linkPath, targetPath, label) {
  if (fileExists(linkPath)) {
    if (isOurSymlink(linkPath, targetPath)) {
      skip(`${label} already linked — skipping`);
      return;
    }
    if (!isSymlink(linkPath)) {
      backup(linkPath);
    }
    fs.unlinkSync(linkPath);
  }
  fs.symlinkSync(targetPath, linkPath);
  ok(`Linked ${linkPath} → ${targetPath}`);
}

function deepMerge(target, source) {
  const result = Object.assign({}, target);
  for (const key of Object.keys(source)) {
    if (
      typeof source[key] === 'object' &&
      source[key] !== null &&
      !Array.isArray(source[key]) &&
      typeof target[key] === 'object' &&
      target[key] !== null &&
      !Array.isArray(target[key])
    ) {
      result[key] = deepMerge(target[key], source[key]);
    } else {
      result[key] = source[key];
    }
  }
  return result;
}

function objectsEqual(a, b) {
  return JSON.stringify(a) === JSON.stringify(b);
}

// Step 1: Symlink ~/.wezterm.lua
const weztermSrc = path.join(REPO_ROOT, 'wezterm.lua');
const weztermDst = path.join(HOME, '.wezterm.lua');
linkFile(weztermDst, weztermSrc, '~/.wezterm.lua');

// Step 2: Ensure ~/.claude/ exists
const claudeDir = path.join(HOME, '.claude');
mkdirP(claudeDir);
ok(`Ensured ${claudeDir} exists`);

// Step 3: Symlink ~/.claude/statusline-command.sh
const statuslineSrc = path.join(REPO_ROOT, 'claude', 'statusline-command.sh');
const statuslineDst = path.join(claudeDir, 'statusline-command.sh');
linkFile(statuslineDst, statuslineSrc, '~/.claude/statusline-command.sh');

// Step 4: Non-destructive merge into ~/.claude/settings.json
const settingsMergeSrc = path.join(REPO_ROOT, 'claude', 'settings-statusline.json');
const settingsDst = path.join(claudeDir, 'settings.json');

let mergeKeys;
try {
  mergeKeys = JSON.parse(fs.readFileSync(settingsMergeSrc, 'utf8'));
} catch (e) {
  err(`Could not read ${settingsMergeSrc}: ${e.message}`);
  process.exit(1);
}

let existing = {};
if (fileExists(settingsDst)) {
  try {
    existing = JSON.parse(fs.readFileSync(settingsDst, 'utf8'));
  } catch (e) {
    err(`Could not parse ${settingsDst}: ${e.message}`);
    process.exit(1);
  }

  // Check if our keys already match
  const alreadySet = Object.keys(mergeKeys).every(
    (k) => objectsEqual(existing[k], mergeKeys[k])
  );

  if (alreadySet) {
    skip('~/.claude/settings.json statusLine already configured — skipping');
  } else {
    backup(settingsDst);
    const merged = deepMerge(existing, mergeKeys);
    fs.writeFileSync(settingsDst, JSON.stringify(merged, null, 2) + '\n', 'utf8');
    ok(`Merged statusLine into ${settingsDst}`);
  }
} else {
  fs.writeFileSync(settingsDst, JSON.stringify(mergeKeys, null, 2) + '\n', 'utf8');
  ok(`Created ${settingsDst} with statusLine config`);
}

console.log('\nSetup complete.');
process.exit(0);
