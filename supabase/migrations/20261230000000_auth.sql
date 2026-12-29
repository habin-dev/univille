-- 로그인 · 학교 인증 (docs/16 §2)

-- 메일 도메인 → 학교. 소문자 비교, 정확히 일치하는 도메인만 (sub.sungkyul.ac.kr 같은 하위 도메인은 따로 등록)
create function app.school_for_email(p_email text) returns text language sql stable security definer set search_path = '' as $$
  select s.id from app.schools s
  where lower(split_part(btrim(p_email), '@', 2)) = any (s.email_domains)
    and position('@' in btrim(p_email)) > 1
  limit 1
$$;

-- Supabase Auth "before user created" hook: 학교 메일이 아니면 계정 자체를 만들지 않는다.
create function public.hook_before_user_created(event jsonb) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_email text := event -> 'user' ->> 'email';
begin
  if v_email is null or app.school_for_email(v_email) is null then
    return jsonb_build_object('error', jsonb_build_object(
      'http_code', 403, 'message', '지원하는 학교 메일이 아니에요. 학교에서 받은 메일 주소로 가입해 주세요.'));
  end if;
  return '{}'::jsonb;
end $$;
revoke all on function public.hook_before_user_created(jsonb) from public, anon, authenticated;
grant execute on function public.hook_before_user_created(jsonb) to supabase_auth_admin;

-- 로그인 화면: 지원 학교 목록 (로그인 전에도 보임)
create function public.list_schools() returns table (id text, name text, email_domain text)
language sql stable security definer set search_path = '' as $$
  select s.id, s.name, s.email_domains[1] from app.schools s order by s.name
$$;
revoke all on function public.list_schools() from public;
grant execute on function public.list_schools() to anon, authenticated;

-- 가입 화면: 내 메일 학교의 학과 목록 (인증 전, 로그인만 된 상태에서 부른다)
create function public.list_colleges()
returns table (id bigint, name text, animal_key text, animal_name text, former_name text)
language sql stable security definer set search_path = '' as $$
  select c.id, c.name, c.animal_key, a.name, o.name
  from app.colleges c
  join app.animal_types a on a.key = c.animal_key
  left join app.colleges o on o.id = c.alias_of
  where c.school_id = app.school_for_email(auth.jwt() ->> 'email')
  order by c.name
$$;
revoke all on function public.list_colleges() from public, anon;
grant execute on function public.list_colleges() to authenticated;

-- my_profile에 college_id 추가 (재인증할 때 학과를 다시 묻지 않으려고)
create or replace function public.my_profile() returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((
    select jsonb_build_object(
      'verified', app.current_school() is not null, 'school', p.school_id, 'school_name', s.name,
      'nickname', p.nickname, 'college_id', p.college_id, 'college', c.name, 'animal', c.animal_key,
      'total_bricks', p.total_bricks, 'role', p.role, 'verification_expires_at', v.expires_at)
    from app.profiles p
    join app.colleges c on c.id = p.college_id
    join app.schools s on s.id = p.school_id
    left join app.school_verifications v on v.user_id = p.user_id
    where p.user_id = auth.uid()), jsonb_build_object('verified', false))
$$;

-- Edge Function `verify-school` 전용 (service_role만). 학교는 메일 도메인으로 서버가 정한다.
-- 오류 메시지는 코드 문자열로 돌려준다: school_not_supported / college_invalid / nickname_invalid / nickname_taken / email_already_used
create function public.svc_verify_school(p_user uuid, p_email text, p_email_hmac text, p_college bigint, p_nickname text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_school text := app.school_for_email(p_email); v_has_profile boolean;
begin
  if v_school is null then raise exception 'school_not_supported'; end if;
  if p_email_hmac !~ '^[0-9a-f]{64}$' then raise exception 'bad_hmac'; end if;
  select exists (select 1 from app.profiles where user_id = p_user) into v_has_profile;
  if not v_has_profile then
    if p_nickname is null or p_nickname !~ '^[가-힣A-Za-z0-9_]{2,12}$' then raise exception 'nickname_invalid'; end if;
    if not exists (select 1 from app.colleges where id = p_college and school_id = v_school) then raise exception 'college_invalid'; end if;
    if exists (select 1 from app.profiles where school_id = v_school and nickname = p_nickname) then raise exception 'nickname_taken'; end if;
  end if;
  if exists (select 1 from app.school_verifications where school_id = v_school
             and email_hmac = decode(p_email_hmac, 'hex') and user_id <> p_user) then
    raise exception 'email_already_used';
  end if;

  perform app.complete_verification(p_user, v_school, decode(p_email_hmac, 'hex'),
    coalesce(p_college, (select college_id from app.profiles where user_id = p_user)),
    coalesce(p_nickname, (select nickname from app.profiles where user_id = p_user)));
  return jsonb_build_object('school', v_school, 'new_profile', not v_has_profile);
end $$;
revoke all on function public.svc_verify_school(uuid, text, text, bigint, text) from public, anon, authenticated;
grant execute on function public.svc_verify_school(uuid, text, text, bigint, text) to service_role;
