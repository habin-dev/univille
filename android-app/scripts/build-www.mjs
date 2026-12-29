// Builds android-app/www from the prototype so the app runs fully offline:
// three.js, the Jua font and Capacitor are copied in from node_modules (no CDN),
// and a few app-only touches are injected (Android back button, no overscroll, etc.).
import { readFileSync, writeFileSync, mkdirSync, rmSync, copyFileSync, readdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const nm = join(root, 'node_modules');
const www = join(root, 'www');
const SOURCE = join(root, '..', 'prototype', 'campus-3d.html');

rmSync(www, { recursive: true, force: true });
const cp = (from, to) => { mkdirSync(dirname(join(www, to)), { recursive: true }); copyFileSync(join(nm, from), join(www, to)); };

// three.js: the core build plus the two addons the page imports.
cp('three/build/three.module.js', 'vendor/three/build/three.module.js');
cp('three/examples/jsm/controls/OrbitControls.js', 'vendor/three/examples/jsm/controls/OrbitControls.js');
cp('three/examples/jsm/geometries/RoundedBoxGeometry.js', 'vendor/three/examples/jsm/geometries/RoundedBoxGeometry.js');

// Capacitor core + App plugin (ES modules, resolved through the import map).
cp('@capacitor/core/dist/index.js', 'vendor/capacitor/core/index.js');
// The package's ESM omits file extensions ('./definitions', './web'), which only bundlers resolve; add them for the WebView.
for (const f of ['index.js', 'definitions.js', 'web.js']) {
  const src = readFileSync(join(nm, `@capacitor/app/dist/esm/${f}`), 'utf8').replace(/(['"])\.\/(definitions|web)\1/g, "'./$2.js'");
  mkdirSync(join(www, 'vendor/capacitor/app'), { recursive: true });
  writeFileSync(join(www, `vendor/capacitor/app/${f}`), src);
}

// Jua (display font): woff2 subsets only. Body text falls back to the system Korean font (Noto Sans CJK on Android).
const juaDir = join(nm, '@fontsource/jua/files');
for (const f of readdirSync(juaDir)) if (f.endsWith('.woff2')) cp(`@fontsource/jua/files/${f}`, `vendor/jua/files/${f}`);
const juaCss = readFileSync(join(nm, '@fontsource/jua/index.css'), 'utf8').replace(/, url\([^)]*\.woff\) format\('woff'\)/g, '');
writeFileSync(join(www, 'vendor/jua/index.css'), juaCss);

let html = readFileSync(SOURCE, 'utf8');
const swap = (from, to, label) => {
  if (!html.includes(from)) throw new Error(`build-www: could not find ${label} in the prototype`);
  html = html.replace(from, to);
};

swap('<title>성결 캠퍼스 3D</title>', '<title>우리캠</title>\n<meta name="theme-color" content="#F2F5F9">', 'title');
swap('<meta name="claude:viewport-fit-sides" content="cover">\n', '', 'artifact viewport meta');
swap(
  '<link rel="preconnect" href="https://fonts.googleapis.com">\n<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>\n<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Jua&family=Noto+Sans+KR:wght@400;500;700&display=swap">',
  '<link rel="stylesheet" href="vendor/jua/index.css">',
  'Google Fonts links',
);
swap(
  '{"imports":{"three":"https://cdn.jsdelivr.net/npm/three@0.160.0/build/three.module.js","three/addons/":"https://cdn.jsdelivr.net/npm/three@0.160.0/examples/jsm/"}}',
  '{"imports":{"three":"./vendor/three/build/three.module.js","three/addons/":"./vendor/three/examples/jsm/","@capacitor/core":"./vendor/capacitor/core/index.js","@capacitor/app":"./vendor/capacitor/app/index.js"}}',
  'import map',
);

// App-only CSS: no pull-to-refresh / rubber-band, no grey tap flash, no accidental text selection or long-press callouts.
const appCss = `
/* app build */
html,body{overscroll-behavior:none;-webkit-tap-highlight-color:transparent}
body{-webkit-user-select:none;user-select:none;-webkit-touch-callout:none}
input,textarea,[contenteditable]{-webkit-user-select:text;user-select:text}
`;
swap('</style>', `${appCss}</style>`, 'end of <style>');

// Android back button: close the top-most layer first, then leave the app from the 3D home.
const backJs = `
/* ============ app: Android back button ============ */
import('@capacitor/app').then(({ App }) => {
  let lastBack = 0;
  App.addListener('backButton', () => {
    if (!$('sheet').hidden) { closeSheet(); return; }
    if (!$('panel').hidden) { closePanel(); return; }
    if (!$('glance').hidden) { closeGlance(); return; }
    const now = Date.now();
    if (now - lastBack < 2000) { App.exitApp(); return; }
    lastBack = now; toast('뒤로 버튼을 한 번 더 누르면 종료돼요');
  });
}).catch(() => {});
`;
const lastScript = html.lastIndexOf('</script>');
html = html.slice(0, lastScript) + backJs + html.slice(lastScript);

if (/https?:\/\/(cdn\.jsdelivr|fonts\.g)/.test(html)) throw new Error('build-www: a CDN reference is still in the page');
writeFileSync(join(www, 'index.html'), html);
console.log('www/ built from', SOURCE);
