// verify-school: 학교 메일로 로그인한 사용자를 "인증된 재학생"으로 만든다 (docs/16 §2).
//
// 요청: POST, Authorization: Bearer <사용자 access token>
//   본문 { college_id?: number, nickname?: string }  — 처음 인증할 때만 필요, 재인증은 빈 본문
// 응답: 200 { profile } | 4xx { error: <코드>, message: <한국어 안내> }
//
// 메일 주소는 DB에 넣지 않는다. HMAC-SHA256(EMAIL_PEPPER, 소문자 메일)만 넘겨서 "메일 1개 = 계정 1개"를 지킨다.
// 외부 패키지 없이 Auth·REST API를 fetch로 직접 부른다 (콜드 스타트가 빠르고, 의존성 공급망이 없다).

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

const MESSAGES: Record<string, [number, string]> = {
  not_signed_in: [401, '다시 로그인해 주세요.'],
  bad_request: [400, '요청 형식이 올바르지 않아요.'],
  school_not_supported: [403, '지원하는 학교 메일이 아니에요.'],
  college_invalid: [400, '학과를 다시 골라 주세요.'],
  nickname_invalid: [400, '닉네임은 한글·영문·숫자·_ 로 2~12자예요.'],
  nickname_taken: [409, '이미 쓰고 있는 닉네임이에요.'],
  email_already_used: [409, '이 메일은 이미 다른 계정에서 인증됐어요. 고객센터로 문의해 주세요.'],
  server_error: [500, '잠시 후 다시 시도해 주세요.'],
};

function reply(status: number, body: unknown) {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });
}
function fail(code: string) {
  const [status, message] = MESSAGES[code] ?? MESSAGES.server_error;
  return reply(status, { error: code in MESSAGES ? code : 'server_error', message });
}

async function hmacHex(secret: string, value: string) {
  const key = await crypto.subtle.importKey('raw', new TextEncoder().encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const sig = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(value));
  return [...new Uint8Array(sig)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

function rpc(url: string, fn: string, apikey: string, bearer: string, args: unknown) {
  return fetch(`${url}/rest/v1/rpc/${fn}`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${bearer}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(args),
  });
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return fail('bad_request');

  const url = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const pepper = Deno.env.get('EMAIL_PEPPER');
  if (!url || !anonKey || !serviceKey || !pepper || pepper.length < 32) {
    console.error('verify-school: missing SUPABASE_* env or EMAIL_PEPPER (32+ chars)');
    return fail('server_error');
  }

  // 1. 토큰으로 사용자 확인 (Auth 서버에 직접 물어본다 — 만료·로그아웃된 토큰은 여기서 걸러진다)
  const token = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
  if (!token) return fail('not_signed_in');
  const userRes = await fetch(`${url}/auth/v1/user`, { headers: { apikey: anonKey, Authorization: `Bearer ${token}` } });
  const user = userRes.ok ? await userRes.json() : null;
  if (!user?.id || !user.email || !user.email_confirmed_at) return fail('not_signed_in');

  // 2. 본문
  let body: { college_id?: unknown; nickname?: unknown } = {};
  try {
    const text = await req.text();
    body = text ? JSON.parse(text) : {};
  } catch {
    return fail('bad_request');
  }
  const college = body.college_id == null ? null : Number(body.college_id);
  const nickname = body.nickname == null ? null : String(body.nickname).trim();
  if (college !== null && !Number.isSafeInteger(college)) return fail('bad_request');

  // 3. 인증 처리 (학교는 서버가 메일 도메인으로 정한다)
  const email = String(user.email).trim().toLowerCase();
  const rpcRes = await rpc(url, 'svc_verify_school', serviceKey, serviceKey, {
    p_user: user.id, p_email: email, p_email_hmac: await hmacHex(pepper, email), p_college: college, p_nickname: nickname,
  });
  if (!rpcRes.ok) {
    const message = String((await rpcRes.json().catch(() => ({})))?.message ?? '');
    const code = Object.keys(MESSAGES).find((k) => message.includes(k));
    if (!code) console.error('verify-school rpc error', rpcRes.status, message);
    return fail(code ?? 'server_error');
  }

  // 4. 사용자 권한으로 내 프로필을 읽어 돌려준다
  const profileRes = await rpc(url, 'my_profile', anonKey, token, {});
  if (!profileRes.ok) return fail('server_error');
  return reply(200, { profile: await profileRes.json() });
});
