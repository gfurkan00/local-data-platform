#!/usr/bin/env node
const { execFileSync } = require('child_process');

const PROTECTED_BRANCHES = ['main', 'master', 'develop'];

try {
  const branch = execFileSync('git', ['branch', '--show-current'], {
    encoding: 'utf-8',
    stdio: ['pipe', 'pipe', 'pipe']
  }).trim();

  if (PROTECTED_BRANCHES.includes(branch)) {
    console.error(
      `\nProtected branch "${branch}" detected. ` +
      `Create a branch first:\n` +
      `   git switch -c <feature|fix|chore|docs>/<topic>\n`
    );
    process.exit(2);
  }
  process.exit(0);
} catch (err) {
  process.exit(0);
}
