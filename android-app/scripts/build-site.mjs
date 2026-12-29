// Builds the public web demo into _site/ (GitHub Pages): the same bundle the app ships, always in demo mode.
//   /            공사 중인 캠퍼스 (직접 해보기)
//   /complete/   완공된 캠퍼스 미리보기
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync, rmSync, existsSync, copyFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const repo = join(here, '..', '..');
const site = join(repo, '_site');
rmSync(site, { recursive: true, force: true });

const pages = [
  { page: 'campus-3d.html', out: site, title: 'univille: 함께 짓는 3D 캠퍼스', path: '' },
  { page: 'campus-3d-complete.html', out: join(site, 'complete'), title: 'univille: 완공된 캠퍼스', path: 'complete/' },
];
const base = process.env.SITE_URL || 'https://habin-dev.github.io/univille/';
for (const { page, out, title, path } of pages) {
  execFileSync(process.execPath, [join(here, 'build-www.mjs')], {
    stdio: 'inherit',
    // The demo never talks to a server, whatever the shell has set.
    env: { ...process.env, SUPABASE_URL: '', SUPABASE_ANON_KEY: '', UNIVILLE_OUT: out, UNIVILLE_PAGE: join(repo, 'prototype', page) },
  });
  const file = join(out, 'index.html');
  const meta = `<title>${title}</title>
<meta name="description" content="활동이 벽돌이 되어 학교 건물이 지어지는 대학 커뮤니티 프로토타입 (예시 데이터, 학교 비공식)">
<link rel="icon" href="app/icon.png">
<meta property="og:title" content="${title}">
<meta property="og:description" content="활동이 벽돌이 되어 학교 건물이 지어지는 대학 커뮤니티 프로토타입">
<meta property="og:image" content="${base}cover.png">
<meta property="og:url" content="${base}${path}">`;
  writeFileSync(file, readFileSync(file, 'utf8').replace('<title>univille</title>', meta));
}
const media = join(repo, 'docs', 'images');
for (const f of ['cover.png', 'demo.mp4']) if (existsSync(join(media, f))) copyFileSync(join(media, f), join(site, f));
writeFileSync(join(site, '.nojekyll'), '');
console.log('_site/ ready');
