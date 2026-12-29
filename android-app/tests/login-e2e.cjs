// 로그인 화면 E2E: 로컬 Supabase(supabase start)에 연결된 www 빌드를 브라우저로 열어 가입 → 나 화면 → 새로고침 → 로그아웃까지.
//   SUPABASE_URL=http://127.0.0.1:54321 SUPABASE_ANON_KEY=... npm run build:web
//   (cd www && python3 -m http.server 8766) &
//   node tests/login-e2e.cjs [스크린샷 폴더]
const { chromium } = require('playwright');
const assert = require('node:assert/strict');

const APP = process.env.APP_URL || 'http://127.0.0.1:8766/index.html';
const MAIL = process.env.MAILPIT_URL || 'http://127.0.0.1:54324';
const SHOTS = process.argv[2];
const ok = (m) => console.log('ok -', m);

async function code(to) {
  for (let i = 0; i < 40; i++) {
    const r = await fetch(`${MAIL}/api/v1/search?query=${encodeURIComponent('to:' + to)}`).then((x) => x.json());
    const c = (r.messages?.[0]?.Subject.match(/\b(\d{6})\b/) || [])[1];
    if (c) return c;
    await new Promise((res) => setTimeout(res, 250));
  }
  throw new Error('no mail for ' + to);
}

(async () => {
  const browser = await chromium.launch({ args: ['--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader'] });
  const page = await browser.newPage({ viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true, deviceScaleFactor: 2 });
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('dialog', (d) => d.accept());
  const shot = (n) => SHOTS && page.screenshot({ path: `${SHOTS}/${n}.png` });
  const id = 'e2e' + Date.now().toString(36);
  const email = `${id}@sungkyul.ac.kr`;
  await fetch(`${MAIL}/api/v1/messages`, { method: 'DELETE' });

  await page.goto(APP);
  await page.getByText('학교 메일로 시작하기').waitFor();
  assert.ok(await page.isVisible('#auth'));
  ok('시작하면 로그인 화면이 3D 캠퍼스를 가림');
  await shot('1-email');

  await page.fill('#auth input', 'bad id!');
  await page.click('text=인증 코드 받기');
  await page.getByText('메일 아이디를 확인해 주세요').waitFor();
  await shot('e1-bad-id');
  ok('잘못된 아이디 형식 안내');

  await page.fill('#auth input', id);
  await page.click('text=인증 코드 받기');
  await page.getByText('메일로 온 코드 6자리').waitFor();
  assert.ok(await page.isVisible(`text=${email}`));
  ok('코드 발송 → 코드 입력 화면 (' + email + ')');
  await shot('2-code');

  const real = await code(email);
  await page.fill('.au-code', real === '000000' ? '111111' : '000000');
  await page.getByText('코드가 맞지 않거나 만료됐어요').waitFor();
  await shot('e2-wrong-code');
  ok('틀린 코드 안내');

  await page.fill('.au-code', real);
  await page.getByText('거의 다 왔어요').waitFor();
  ok('맞는 코드 → 학과·닉네임 화면');
  await page.selectOption('#auCollege', { label: '컴퓨터공학과' });
  await page.getByText('너구리 학과예요').waitFor();
  ok('학과를 고르면 동물 안내');
  const nick = '새내기' + id.slice(-4);
  await page.fill('input[aria-label="닉네임"]', nick);
  assert.ok(await page.isDisabled('text=캠퍼스 들어가기'), 'button disabled before consent');
  await page.check('text=만 14세 이상이에요');
  await page.check('text=이용약관과 개인정보처리방침에 동의해요');
  await shot('3-profile');
  await page.click('text=캠퍼스 들어가기');
  await page.waitForSelector('#auth', { state: 'hidden' });
  ok('동의 후 들어가기 → 인증 완료, 로그인 화면 닫힘');

  await page.click('#tabBar button[data-tab="me"]');
  await page.locator('#mePage').getByText(nick, { exact: true }).waitFor();
  assert.ok(await page.locator('#mePage').getByText('성결대학교 · 컴퓨터공학과').isVisible());
  assert.ok(await page.locator('#mePage').getByText('🦝').isVisible());
  assert.equal(await page.getAttribute('#tabBar button[data-tab="me"]', 'aria-current'), 'page');
  ok('나 탭: 닉네임, 학교·학과, 학과 동물');
  await page.waitForTimeout(400);
  await shot('4-me');
  assert.equal(await page.evaluate(() => window.univilleBack()), true);
  assert.ok(await page.isHidden('#mePage'));
  ok('뒤로 버튼으로 나 화면 닫힘');

  await page.reload();
  await page.waitForTimeout(2500);
  assert.ok(await page.isHidden('#auth'));
  ok('새로고침해도 로그인 유지');

  await page.click('#tabBar button[data-tab="me"]');
  await page.click('text=로그아웃');
  await page.getByText('학교 메일로 시작하기').waitFor();
  ok('로그아웃 → 로그인 화면');

  // 같은 메일로 다시 로그인하면 학과를 다시 묻지 않고 바로 들어간다
  await page.fill('#auth input', id);
  await new Promise((r) => setTimeout(r, 61000));          // 같은 메일 재발송은 60초 간격
  await fetch(`${MAIL}/api/v1/messages`, { method: 'DELETE' });
  await page.click('text=인증 코드 받기');
  await page.getByText('메일로 온 코드 6자리').waitFor();
  await page.fill('.au-code', await code(email));
  await page.waitForSelector('#auth', { state: 'hidden' });
  ok('기존 사용자는 코드만 넣으면 바로 들어감');

  assert.deepEqual(errors, []);
  ok('페이지 오류 없음');
  await browser.close();
  console.log('LOGIN E2E PASSED');
})().catch((e) => { console.error(e); process.exit(1); });
