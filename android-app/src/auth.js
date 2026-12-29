// 로그인 · 학교 인증 · "나" 화면 (앱 빌드 전용, docs/16 §2)
// 서버 설정(app/config.js)이 없으면 데모 모드: 로그인 없이 예시 데이터로 동작한다.
(() => {
  const cfg = window.UNIVILLE_CONFIG || {};
  const ON = Boolean(cfg.supabaseUrl && cfg.supabaseAnonKey && window.supabase);
  const ANIMAL = { sheep: '🐑', fox: '🦊', squirrel: '🐿️', raccoon: '🦝', beaver: '🦫', dove: '🕊️', cat: '🐱', penguin: '🐧', cheetah: '🐆', rabbit: '🐰', bear: '🐻', otter: '🦦', deer: '🦌', owl: '🦉', hamster: '🐹', dog: '🐶' };
  const NICK = /^[가-힣A-Za-z0-9_]{2,12}$/;
  const $ = (id) => document.getElementById(id);
  const h = (tag, props = {}, ...kids) => { const n = Object.assign(document.createElement(tag), props); n.append(...kids.filter((k) => k != null)); return n; };
  const toast = (m) => { const t = $('toast'); if (!t) return; t.textContent = m; t.classList.add('on'); clearTimeout(toast.t); toast.t = setTimeout(() => t.classList.remove('on'), 2600); };
  // 받침에 따라 '로/으로' (ㄹ 받침은 '로')
  const ro = (w) => { const c = w.charCodeAt(w.length - 1) - 0xac00; const jong = c >= 0 && c < 11172 ? c % 28 : 0; return w + (jong === 0 || jong === 8 ? '로' : '으로'); };
  const ymd = (s) => { const d = new Date(s); return `${d.getFullYear()}.${String(d.getMonth() + 1).padStart(2, '0')}.${String(d.getDate()).padStart(2, '0')}`; };

  const sb = ON ? window.supabase.createClient(cfg.supabaseUrl, cfg.supabaseAnonKey, {
    auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: false, storageKey: 'univille-auth' },
  }) : null;
  let school = null; // { id, name, email_domain }
  let email = '';
  let profile = null;

  // ---------- 오류 문구 ----------
  function authMessage(error) {
    const m = String(error?.message || '');
    if (/[가-힣]/.test(m)) return m;                                   // 가입 훅 등 서버가 준 한국어 문구
    const wait = m.match(/after (\d+) seconds?/i);
    if (wait) return `${wait[1]}초 뒤에 다시 받을 수 있어요.`;
    if (error?.status === 429 || /rate limit/i.test(m)) return '요청이 너무 많아요. 잠시 후 다시 시도해 주세요.';
    if (/expired|invalid/i.test(m)) return '코드가 맞지 않거나 만료됐어요.';
    if (/fetch|network|Failed to/i.test(m) || error?.name === 'AuthRetryableFetchError') return '인터넷 연결을 확인해 주세요.';
    return '문제가 생겼어요. 잠시 후 다시 시도해 주세요.';
  }
  async function functionMessage(error) {
    try { const body = await error.context.json(); if (body?.message) return body.message; } catch { /* not JSON */ }
    return authMessage(error);
  }

  // ---------- 로그인 화면 ----------
  const card = h('div', { className: 'au-card' });
  const au = h('div', { className: 'au', id: 'auth', hidden: true, role: 'dialog' }, card);
  au.setAttribute('aria-modal', 'true');
  document.body.append(au);

  const logo = () => h('div', { className: 'au-logo' },
    h('img', { src: 'app/icon.png', alt: '' }),
    h('div', {}, h('b', { textContent: 'univille' }), h('span', { textContent: school ? `${school.name} 캠퍼스를 함께 짓는 커뮤니티` : '우리 캠퍼스를 함께 짓는 커뮤니티' })));
  function show(...nodes) { card.replaceChildren(logo(), ...nodes); au.hidden = false; }
  const spinner = (text) => [h('div', { className: 'au-spin' }), h('p', { textContent: text, style: 'text-align:center' })];

  function loading(text = '불러오는 중이에요') { show(...spinner(text)); }

  function offline(retry) {
    show(h('h2', { textContent: '서버에 연결할 수 없어요' }), h('p', { textContent: '인터넷 연결을 확인하고 다시 시도해 주세요.' }),
      h('button', { className: 'au-btn', textContent: '다시 시도', onclick: retry }));
  }

  function emailScreen(notice) {
    const input = h('input', { type: 'text', inputMode: 'email', autocomplete: 'username', autocapitalize: 'off', spellcheck: false, placeholder: '학교 메일 아이디', value: email.split('@')[0] || '' });
    input.setAttribute('aria-label', '학교 메일 아이디');
    const err = h('div', { className: 'au-err', role: 'alert', textContent: notice || '' });
    const btn = h('button', { className: 'au-btn', textContent: '인증 코드 받기' });
    const submit = async () => {
      const id = input.value.trim().replace(/@.*$/, '');
      if (!/^[A-Za-z0-9._-]{1,64}$/.test(id)) { err.textContent = '메일 아이디를 확인해 주세요 (영문·숫자·. _ -)'; return; }
      email = `${id}@${school.email_domain}`.toLowerCase();
      btn.disabled = true; btn.textContent = '보내는 중…'; err.textContent = '';
      const { error } = await sb.auth.signInWithOtp({ email, options: { shouldCreateUser: true } });
      btn.disabled = false; btn.textContent = '인증 코드 받기';
      if (error) { err.textContent = authMessage(error); return; }
      codeScreen();
    };
    btn.onclick = submit;
    input.addEventListener('keydown', (e) => { if (e.key === 'Enter') submit(); });
    show(h('h2', { textContent: '학교 메일로 시작하기' }),
      h('p', {}, h('b', { textContent: school.name }), ' 재학생만 들어올 수 있어요. 학교 메일로 6자리 코드를 보내 드려요.'),
      h('div', { className: 'au-row' }, input, h('em', { textContent: '@' + school.email_domain })),
      err, btn,
      h('p', { className: 'me-note', textContent: '메일 주소는 인증에만 써요. 글에는 기본으로 "익명 학생"으로 보여요.' }));
    setTimeout(() => input.focus(), 50);
  }

  function codeScreen() {
    const input = h('input', { type: 'text', inputMode: 'numeric', autocomplete: 'one-time-code', maxLength: 6, className: 'au-code', placeholder: '······' });
    input.setAttribute('aria-label', '인증 코드 6자리');
    const err = h('div', { className: 'au-err', role: 'alert' });
    const btn = h('button', { className: 'au-btn', textContent: '확인', disabled: true });
    const resend = h('button', { className: 'au-link', disabled: true });
    let left = 60;
    const tick = () => { resend.textContent = left > 0 ? `코드 다시 받기 (${left}초)` : '코드 다시 받기'; resend.disabled = left > 0; };
    tick();
    const timer = setInterval(() => { left -= 1; tick(); if (left <= 0) clearInterval(timer); }, 1000);
    let busy = false;
    const submit = async () => {
      const token = input.value.replace(/\D/g, '');
      if (token.length !== 6 || busy) return;
      busy = true; btn.disabled = true; btn.textContent = '확인 중…'; err.textContent = '';
      const { error } = await sb.auth.verifyOtp({ email, token, type: 'email' });
      busy = false; btn.textContent = '확인';
      if (error) { err.textContent = authMessage(error); btn.disabled = false; input.select(); return; }
      clearInterval(timer);
      afterLogin(true);
    };
    input.addEventListener('input', () => {
      input.value = input.value.replace(/\D/g, '').slice(0, 6);
      btn.disabled = input.value.length !== 6;
      if (input.value.length === 6) submit();
    });
    btn.onclick = submit;
    resend.onclick = async () => {
      resend.disabled = true;
      const { error } = await sb.auth.signInWithOtp({ email, options: { shouldCreateUser: true } });
      if (error) { err.textContent = authMessage(error); resend.disabled = false; return; }
      toast('코드를 다시 보냈어요'); left = 60; tick();
      const t2 = setInterval(() => { left -= 1; tick(); if (left <= 0) clearInterval(t2); }, 1000);
    };
    show(h('h2', { textContent: '메일로 온 코드 6자리' }),
      h('p', {}, h('b', { textContent: email }), '로 보냈어요. 10분 안에 입력해 주세요. 메일이 안 보이면 스팸함도 확인해 주세요.'),
      input, err, btn, resend,
      h('button', { className: 'au-link', textContent: '메일 주소 바꾸기', onclick: () => { clearInterval(timer); emailScreen(); } }));
    setTimeout(() => input.focus(), 50);
  }

  async function profileScreen() {
    loading('학과 목록을 불러오는 중이에요');
    const { data: colleges, error } = await sb.rpc('list_colleges');
    if (error || !colleges?.length) { offline(profileScreen); return; }
    const select = h('select', { id: 'auCollege' }, h('option', { value: '', textContent: '학과를 골라 주세요' }),
      ...colleges.map((c) => h('option', { value: String(c.id), textContent: c.former_name ? `${c.name} (개편 전: ${c.former_name})` : c.name })));
    select.setAttribute('aria-label', '학과');
    const animal = h('div', { className: 'au-animal', hidden: true });
    const nick = h('input', { type: 'text', maxLength: 12, autocomplete: 'nickname', placeholder: '닉네임 (2~12자)' });
    nick.setAttribute('aria-label', '닉네임');
    const age = h('input', { type: 'checkbox' });
    const terms = h('input', { type: 'checkbox' });
    const err = h('div', { className: 'au-err', role: 'alert' });
    const btn = h('button', { className: 'au-btn', textContent: '캠퍼스 들어가기', disabled: true });
    const valid = () => select.value && NICK.test(nick.value.trim()) && age.checked && terms.checked;
    const refresh = () => {
      const c = colleges.find((x) => String(x.id) === select.value);
      animal.hidden = !c;
      if (c) animal.replaceChildren(h('i', { textContent: ANIMAL[c.animal_key] || '🐾' }), h('span', { textContent: `${c.animal_name} 학과예요. 캠퍼스에서 ${ro(c.animal_name)} 다녀요.` }));
      btn.disabled = !valid();
    };
    [select, nick, age, terms].forEach((n) => n.addEventListener(n === nick ? 'input' : 'change', refresh));
    btn.onclick = async () => {
      if (!valid()) { err.textContent = '닉네임은 한글·영문·숫자·_ 로 2~12자예요.'; return; }
      btn.disabled = true; btn.textContent = '들어가는 중…'; err.textContent = '';
      const { data, error: e } = await sb.functions.invoke('verify-school', { body: { college_id: Number(select.value), nickname: nick.value.trim() } });
      btn.textContent = '캠퍼스 들어가기';
      if (e) { err.textContent = await functionMessage(e); btn.disabled = false; return; }
      enter(data.profile, true);
    };
    show(h('h2', { textContent: '거의 다 왔어요' }),
      h('p', { textContent: '학과를 고르면 그 학과 동물로 캠퍼스를 다녀요.' }),
      h('label', { className: 'au-lb', textContent: '학과' }), select, animal,
      h('label', { className: 'au-lb', textContent: '닉네임' }), nick,
      h('p', { className: 'me-note', textContent: '닉네임은 장터·질문 답변처럼 공개를 고른 곳에서만 보여요.' }),
      h('label', { className: 'au-check' }, age, h('span', { textContent: '만 14세 이상이에요 (필수)' })),
      h('label', { className: 'au-check' }, terms, h('span', { textContent: '이용약관과 개인정보처리방침에 동의해요 (필수 · 정식 출시 전 확정)' })),
      err, btn,
      h('button', { className: 'au-link', textContent: '다른 메일로 로그인', onclick: () => sb.auth.signOut() }));
  }

  // 로그인 직후 / 앱 시작 시: 인증 상태에 따라 들어가거나, 프로필을 만들거나, 재인증
  async function afterLogin(fresh) {
    loading();
    const { data, error } = await sb.rpc('my_profile');
    if (error) { if (error.code === 'PGRST301' || /JWT/i.test(error.message)) { await sb.auth.signOut(); return; } offline(() => afterLogin(fresh)); return; }
    if (data.verified) { enter(data, fresh); return; }
    if (data.nickname) {                                   // 인증 만료 → 방금 메일 코드로 로그인했으면 바로 재인증
      if (!fresh) { email = ''; emailScreen('학교 메일 인증이 만료됐어요. 다시 인증해 주세요.'); return; }
      const { data: r, error: e } = await sb.functions.invoke('verify-school', { body: {} });
      if (e) { emailScreen(await functionMessage(e)); return; }
      enter(r.profile, true); return;
    }
    profileScreen();
  }

  function enter(p, fresh) {
    profile = p;
    au.hidden = true;
    if (fresh) toast(`${p.nickname}님, ${p.school_name || ''} 캠퍼스에 온 걸 환영해요!`);
    if (!me.hidden) renderMe();
  }

  // ---------- "나" 화면 ----------
  const meWrap = h('div', { className: 'me-wrap' });
  const me = h('section', { className: 'me', id: 'mePage', hidden: true }, meWrap);
  const tabBar = $('tabBar');
  if (tabBar) tabBar.before(me); else document.body.append(me);

  function renderMe() {
    const title = h('h1', { textContent: '나' });
    if (!ON) {
      meWrap.replaceChildren(title, h('div', { className: 'me-card' },
        h('div', { className: 'me-id' }, h('i', { textContent: '🦝' }), h('div', {}, h('b', { textContent: '데모 모드' }), h('span', { textContent: '서버 연결 전이라 예시 데이터로 보여 줘요' }))),
        h('p', { className: 'me-note', textContent: '정식 버전에서는 학교 메일로 로그인하고, 내 벽돌·등급·인증 정보가 여기에 보여요.' })));
      return;
    }
    if (!profile) { meWrap.replaceChildren(title, ...spinner('불러오는 중이에요')); return; }
    const p = profile;
    const out = h('button', { className: 'me-out', textContent: '로그아웃' });
    out.onclick = async () => { if (!confirm('로그아웃할까요?')) return; out.disabled = true; await sb.auth.signOut(); };
    meWrap.replaceChildren(title,
      h('div', { className: 'me-card' },
        h('div', { className: 'me-id' }, h('i', { textContent: ANIMAL[p.animal] || '🐾' }),
          h('div', {}, h('b', { textContent: p.nickname }), h('span', { textContent: `${p.school_name} · ${p.college}` }))),
        h('div', { className: 'me-stats' },
          h('div', {}, h('small', { textContent: '내 벽돌' }), h('strong', { textContent: `🧱 ${Number(p.total_bricks).toLocaleString()}` })),
          h('div', {}, h('small', { textContent: '등급' }), h('strong', { textContent: p.total_bricks >= 300 ? '🔨 목수' : '🪖 견습생' })))),
      h('div', { className: 'me-card' },
        h('div', { className: 'me-row' }, h('span', { textContent: '학교 메일 인증' }), h('b', { textContent: p.verification_expires_at ? `${ymd(p.verification_expires_at)}까지` : '-' })),
        h('div', { className: 'me-row' }, h('span', { textContent: '글 작성자 표시' }), h('b', { textContent: '기본 익명' })),
        h('p', { className: 'me-note', textContent: '인증은 1년마다 다시 해요. 회원 탈퇴는 준비 중이에요.' })),
      out);
  }

  async function openMe() {
    me.hidden = false; me.scrollTop = 0;
    document.querySelectorAll('#tabBar button[data-tab]').forEach((b) => { if (b.dataset.tab === 'me') b.setAttribute('aria-current', 'page'); else b.removeAttribute('aria-current'); });
    renderMe();
    if (ON && profile) {
      const { data } = await sb.rpc('my_profile');
      if (data?.verified) { profile = data; if (!me.hidden) renderMe(); }
    }
  }
  function closeMe() { me.hidden = true; }

  const meTab = document.querySelector('#tabBar button[data-tab="me"]');
  if (meTab) meTab.addEventListener('click', (e) => { e.stopImmediatePropagation(); openMe(); }, true);
  if (tabBar) tabBar.addEventListener('click', (e) => { const b = e.target.closest('button[data-tab]'); if (b && b.dataset.tab !== 'me') closeMe(); }, true);

  // 안드로이드 뒤로 버튼: 나 화면이 열려 있으면 닫는다 (build-www의 뒤로 버튼 처리에서 먼저 부른다)
  window.univilleBack = () => {
    if (!me.hidden) {
      closeMe();
      const k = $('glance') && !$('glance').hidden ? 'glance' : 'campus';
      document.querySelectorAll('#tabBar button[data-tab]').forEach((b) => { if (b.dataset.tab === k) b.setAttribute('aria-current', 'page'); else b.removeAttribute('aria-current'); });
      return true;
    }
    return false;
  };
  window.univilleAuth = { get profile() { return profile; }, client: sb, enabled: ON };

  // ---------- 시작 ----------
  if (!ON) return;
  sb.auth.onAuthStateChange((event) => {
    if (event === 'SIGNED_OUT') { profile = null; closeMe(); if (school) emailScreen(); }
  });
  async function start() {
    loading();
    const { data: schools, error } = await sb.rpc('list_schools');
    if (error || !schools?.length) { offline(start); return; }
    school = schools.find((s) => s.id === cfg.schoolId) || schools[0];
    const { data: { session } } = await sb.auth.getSession();
    if (session) afterLogin(false); else emailScreen();
  }
  start();
})();
