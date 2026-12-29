// 로컬 Supabase(supabase start)에 대고 로그인·학교 인증 API를 확인한다.
//   node tests/api-smoke.mjs   (SUPABASE_URL, SUPABASE_ANON_KEY, MAILPIT_URL 환경변수 또는 로컬 기본값)
import { createClient } from '@supabase/supabase-js';
import assert from 'node:assert/strict';

const URL_ = process.env.SUPABASE_URL ?? 'http://127.0.0.1:54321';
const ANON = process.env.SUPABASE_ANON_KEY;
const MAIL = process.env.MAILPIT_URL ?? 'http://127.0.0.1:54324';
if (!ANON) throw new Error('SUPABASE_ANON_KEY is required (see `supabase status -o env`)');
const client = () => createClient(URL_, ANON, { auth: { persistSession: false, autoRefreshToken: false } });
const ok = (name) => console.log('ok -', name);

export async function latestCode(to) {
  for (let i = 0; i < 40; i++) {
    const r = await fetch(`${MAIL}/api/v1/search?query=${encodeURIComponent('to:' + to)}`).then((x) => x.json());
    const m = r.messages?.[0];
    if (m) {
      const code = (m.Subject.match(/\b(\d{6})\b/) || [])[1];
      if (code) return code;
    }
    await new Promise((r) => setTimeout(r, 250));
  }
  throw new Error('no code mail for ' + to);
}
async function clearMail() { await fetch(`${MAIL}/api/v1/messages`, { method: 'DELETE' }); }

const run = Date.now().toString(36);
const email = `api${run}@sungkyul.ac.kr`;
await clearMail();

// 1. 학교 메일이 아니면 가입 거절 (before_user_created 훅)
{
  const { error } = await client().auth.signInWithOtp({ email: `x${run}@gmail.com` });
  assert.ok(error, 'gmail should be rejected');
  assert.match(error.message, /학교 메일/);
  ok('학교 메일이 아니면 코드 발송 자체를 거절: ' + error.message);
}

// 2. 로그인 전: 학교 목록은 보이고, 학과 목록·게시판은 안 됨
{
  const sb = client();
  const { data } = await sb.rpc('list_schools');
  assert.equal(data[0].email_domain, 'sungkyul.ac.kr');
  ok('로그인 전 학교 목록');
  const { error } = await sb.rpc('list_boards');
  assert.ok(error, 'anon list_boards must fail');
  ok('로그인 전 게시판 API 거절');
}

// 3. 학교 메일로 코드 받기 → 틀린 코드 거절 → 맞는 코드로 로그인
const sb = client();
{
  const { error } = await sb.auth.signInWithOtp({ email });
  assert.ifError(error);
  const code = await latestCode(email);
  ok('학교 메일로 6자리 코드 발송');
  const wrong = await sb.auth.verifyOtp({ email, token: code === '000000' ? '111111' : '000000', type: 'email' });
  assert.ok(wrong.error, 'wrong code must fail');
  ok('틀린 코드 거절');
  const { data, error: e2 } = await sb.auth.verifyOtp({ email, token: code, type: 'email' });
  assert.ifError(e2);
  assert.ok(data.session?.access_token);
  ok('맞는 코드로 로그인, 세션 발급');
}

// 4. 인증 전: 프로필 없음, 학과 목록은 보임, 게시판은 비어 있음
{
  const { data: me } = await sb.rpc('my_profile');
  assert.equal(me.verified, false);
  const { data: colleges } = await sb.rpc('list_colleges');
  assert.ok(colleges.length >= 9);
  const { data: boards } = await sb.rpc('list_boards');
  assert.equal(boards.length, 0);
  ok('인증 전: verified=false, 학과 목록 보임, 게시판 0개');
}

// 5. verify-school: 잘못된 입력 → 오류 코드, 올바른 입력 → 인증 완료
const colleges = (await sb.rpc('list_colleges')).data;
const cs = colleges.find((c) => c.name === '컴퓨터공학과');
{
  const noAuth = await fetch(`${URL_}/functions/v1/verify-school`, { method: 'POST', headers: { apikey: ANON } });
  assert.equal(noAuth.status, 401);
  ok('토큰 없이 verify-school 호출 거절 (401)');
  const bad = await sb.functions.invoke('verify-school', { body: { college_id: cs.id, nickname: '<b>' } });
  assert.equal(bad.error?.context?.status, 400);
  assert.equal((await bad.error.context.json()).error, 'nickname_invalid');
  ok('닉네임 형식 오류 → nickname_invalid');
  const nick = '테스트' + run.slice(-5);
  const good = await sb.functions.invoke('verify-school', { body: { college_id: cs.id, nickname: nick } });
  assert.ifError(good.error);
  assert.equal(good.data.profile.verified, true);
  assert.equal(good.data.profile.nickname, nick);
  assert.equal(good.data.profile.animal, 'raccoon');
  ok('verify-school 성공 → 인증된 프로필 (' + nick + ', 너구리)');
  const { data: boards } = await sb.rpc('list_boards');
  assert.ok(boards.length >= 5);
  ok('인증 후 게시판 ' + boards.length + '개 보임');
  const again = await sb.functions.invoke('verify-school', { body: {} });
  assert.ifError(again.error);
  ok('재인증은 빈 본문으로 성공');
}

// 6. 인증된 사용자로 실제 기능 호출 (RPC가 실서버 PostgREST에서 동작하는지)
{
  const free = (await sb.rpc('list_boards')).data.find((b) => b.key === 'free');
  const { data: id, error } = await sb.rpc('create_post', { p_board: free.id, p_title: 'API 테스트', p_body: '실제 서버에서 쓴 글' });
  assert.ifError(error);
  const { data: posts } = await sb.rpc('list_posts', { p_board: free.id });
  const mine = posts.find((p) => p.id === id);
  assert.equal(mine.author.label, '익명 학생');
  assert.equal(mine.is_mine, true);
  assert.ok(!('author_id' in mine));
  const { data: me } = await sb.rpc('my_profile');
  assert.equal(me.total_bricks, 2);
  ok('인증 후 글쓰기 → 익명 표시, 작성자 id 없음, 벽돌 +2');
}

// 7. 로그아웃하면 API 다시 거절
{
  await sb.auth.signOut();
  const { error } = await sb.rpc('list_boards');
  assert.ok(error);
  ok('로그아웃 후 API 거절');
}
console.log('API SMOKE PASSED');
