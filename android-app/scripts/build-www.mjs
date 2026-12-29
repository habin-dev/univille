// Builds android-app/www from the prototype so the app runs fully offline:
// three.js, the Jua font and Capacitor are copied in from node_modules (no CDN),
// and a few app-only touches are injected (Android back button, no overscroll, etc.).
import { readFileSync, writeFileSync, mkdirSync, rmSync, copyFileSync, readdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const nm = join(root, 'node_modules');
// build-site.mjs reuses this script for the web demo by pointing it at another folder / page.
const www = process.env.UNIVILLE_OUT || join(root, 'www');
const SOURCE = process.env.UNIVILLE_PAGE || join(root, '..', 'prototype', 'campus-3d.html');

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

// supabase-js (UMD build → window.supabase) and the app-only login / "나" screen.
cp('@supabase/supabase-js/dist/umd/supabase.js', 'vendor/supabase/supabase.js');
mkdirSync(join(www, 'app'), { recursive: true });
for (const f of ['auth.js', 'auth.css']) copyFileSync(join(root, 'src', f), join(www, 'app', f));
copyFileSync(join(root, 'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png'), join(www, 'app/icon.png'));
// Server settings come from the environment at build time. The anon key is public by design (RLS/RPC rules protect data);
// never put the service_role key here. Without SUPABASE_URL the app builds in demo mode (no login, sample data).
const config = { supabaseUrl: process.env.SUPABASE_URL || '', supabaseAnonKey: process.env.SUPABASE_ANON_KEY || '', schoolId: process.env.UNIVILLE_SCHOOL || 'sungkyul' };
if (/service_role|sb_secret_/.test(config.supabaseAnonKey) || /"role":"service_role"/.test(Buffer.from((config.supabaseAnonKey.split('.')[1] || ''), 'base64').toString())) {
  throw new Error('build-www: SUPABASE_ANON_KEY looks like a service_role/secret key. Use the anon (public) key.');
}
writeFileSync(join(www, 'app/config.js'), `window.UNIVILLE_CONFIG = ${JSON.stringify(config)};\n`);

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

const title = html.match(/<title>[^<]*<\/title>/)?.[0] ?? '<title>';
swap(title, '<title>univille</title>\n<meta name="theme-color" content="#F2F5F9">', 'title');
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
swap('</style>', `${appCss}</style>\n<link rel="stylesheet" href="app/auth.css">`, 'end of <style>');
swap('</body>', '<script src="app/config.js"></script>\n<script src="vendor/supabase/supabase.js"></script>\n<script src="app/auth.js"></script>\n</body>', '</body>');

// Android back button: close the top-most layer first, then leave the app from the 3D home.
const backJs = `
/* ============ app: Android back button ============ */
import('@capacitor/app').then(({ App }) => {
  let lastBack = 0;
  App.addListener('backButton', () => {
    if (window.univilleBack && window.univilleBack()) return;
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
console.log('www/ built from', SOURCE, config.supabaseUrl ? `(server: ${config.supabaseUrl})` : '(demo mode: no SUPABASE_URL)');
