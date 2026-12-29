-- univille v0 schema (Supabase / PostgreSQL 15+)
-- Design: docs/16-backend.md
--
-- Rules this file enforces:
--   * Tables live in schema `app`, which PostgREST does NOT expose. Clients only call the
--     functions in `public` (RPC). So a client can never read author_id or edit brick counts directly.
--   * Every read/write is scoped to the caller's verified school (app.current_school()).
--   * Authors of anonymous content are stored but never returned to other users.
--   * Bricks are an append-only ledger; building totals are recomputed by a batch (app.refresh_campus()).

create extension if not exists pgcrypto;

create schema if not exists app;
revoke all on schema app from public;

-- ============================================================
-- 1. Schools, departments, people
-- ============================================================

create table app.schools (
  id             text primary key,                         -- 'sungkyul'
  name           text not null,
  email_domains  text[] not null,                          -- {'sungkyul.ac.kr'}
  student_count  int check (student_count > 0),            -- 재학생 수 N (완공 기준). null = 미확인
  league         text,
  colors         jsonb not null default '{}',
  campus         jsonb not null default '{}',              -- docs/10 §3 campus JSON
  created_at     timestamptz not null default now()
);

create table app.animal_types (
  key       text primary key,                              -- 'raccoon'
  name      text not null,                                 -- '너구리'
  category  text
);

-- 30명 미만 학과를 같은 계열로 묶는 단위 (학과 건축팀·학과 하우스·순위는 이 단위)
create table app.college_groups (
  id         bigint generated always as identity primary key,
  school_id  text not null references app.schools(id),
  name       text not null,
  unique (school_id, name)
);

create table app.colleges (
  id          bigint generated always as identity primary key,
  school_id   text not null references app.schools(id),
  name        text not null,                               -- 개편 전/후 이름 모두 행으로 둔다
  alias_of    bigint references app.colleges(id),          -- 개편 후 이름 → 개편 전 학과
  animal_key  text not null references app.animal_types(key),
  group_id    bigint not null references app.college_groups(id),
  unique (school_id, name)
);

-- 로그인 계정(auth.users) 1개 = 프로필 1개. 학교 인증이 끝나야 생성된다.
create table app.profiles (
  user_id       uuid primary key references auth.users(id) on delete cascade,
  school_id     text not null references app.schools(id),
  college_id    bigint not null references app.colleges(id),
  nickname      text not null check (char_length(nickname) between 2 and 12),
  avatar        jsonb not null default '{}',
  total_bricks  int not null default 0,
  show_name     boolean not null default false,            -- 건물 명판 공개 동의
  role          text not null default 'student' check (role in ('student', 'site_lead', 'admin')),
  created_at    timestamptz not null default now(),
  unique (school_id, nickname)
);

-- 학교 메일 인증. 메일 주소는 저장하지 않고 HMAC(pepper, 소문자 메일)만 둔다 → 같은 메일로 두 계정 금지.
create table app.school_verifications (
  user_id      uuid primary key references auth.users(id) on delete cascade,
  school_id    text not null references app.schools(id),
  email_hmac   bytea not null,
  verified_at  timestamptz not null default now(),
  expires_at   timestamptz not null,                       -- 매년 재인증 (졸업생 구분)
  unique (school_id, email_hmac)
);

-- ============================================================
-- 2. Campus: buildings and the brick ledger
-- ============================================================

create table app.buildings (
  id                 bigint generated always as identity primary key,
  school_id          text not null references app.schools(id),
  key                text not null,                        -- 'library'
  role               text not null,                        -- library / lecture / cafeteria / hall / counsel / dorm / market / landmark
  name               text not null,
  size               text not null check (size in ('small', 'medium', 'large', 'landmark')),
  required_bricks    int not null check (required_bricks > 0),
  required_builders  int not null check (required_builders > 0),
  bricks             int not null default 0,               -- batch output
  builders           int not null default 0,               -- batch output
  progress           numeric(5, 4) not null default 0,     -- 0..1, the weaker of the two conditions
  completed_at       timestamptz,
  unique (school_id, key)
);

create table app.dept_houses (
  college_group_id   bigint primary key references app.college_groups(id),
  required_bricks    int not null,
  required_builders  int not null,
  bricks             int not null default 0,
  builders           int not null default 0,
  progress           numeric(5, 4) not null default 0,
  completed_at       timestamptz
);

-- 모든 기여는 여기 한 줄씩 쌓인다. 점수표를 바꿔도 이 표로 다시 계산할 수 있다.
create table app.bricks (
  id                bigint generated always as identity primary key,
  user_id           uuid references auth.users(id) on delete set null,
  school_id         text not null references app.schools(id),
  college_group_id  bigint references app.college_groups(id),
  building_id       bigint references app.buildings(id),
  action            text not null,                         -- post / comment / review / report_helpful / ...
  amount            int not null check (amount > 0),
  ref_type          text,
  ref_id            bigint,
  valid             boolean not null default true,         -- 삭제·블라인드·제재 시 false
  created_at        timestamptz not null default now()
);
create index bricks_user_day on app.bricks (user_id, created_at);
create index bricks_ref on app.bricks (ref_type, ref_id);
create index bricks_school_building on app.bricks (school_id, building_id) where valid;

-- 건물별 참여 인원 (distinct user). 벽돌을 줄 때 같이 넣는다.
create table app.building_builders (
  building_id  bigint not null references app.buildings(id),
  user_id      uuid not null references auth.users(id) on delete cascade,
  first_at     timestamptz not null default now(),
  primary key (building_id, user_id)
);

create table app.seasons (
  id         bigint generated always as identity primary key,
  starts_at  timestamptz not null,
  ends_at    timestamptz not null
);
create table app.season_school (
  season_id    bigint references app.seasons(id),
  school_id    text references app.schools(id),
  build_score  numeric(6, 2),
  rank         int,
  primary key (season_id, school_id)
);
create table app.college_weekly (
  college_group_id  bigint references app.college_groups(id),
  week              date,                                  -- 월요일 (KST)
  bricks            int not null default 0,
  members           int not null default 0,
  rank              int,
  primary key (college_group_id, week)
);

-- ============================================================
-- 3. 1층: 시간표, 강의평, 학식, 학사일정
-- ============================================================

create table app.courses (
  id         bigint generated always as identity primary key,
  school_id  text not null references app.schools(id),
  term       text not null,                                -- '2026-2'
  code       text not null,
  section    text not null default '01',
  name       text not null,
  professor  text,
  schedule   jsonb not null default '[]',                  -- [{day:'mon', start:'09:00', end:'10:15', room:'성301'}]
  building_id bigint references app.buildings(id),         -- 강의실 표기로 매핑한 강의동
  source     text not null default 'official' check (source in ('official', 'user')),
  unique (school_id, term, code, section)
);
create index courses_search on app.courses (school_id, term, name);

create table app.timetable_entries (
  user_id    uuid not null references auth.users(id) on delete cascade,
  course_id  bigint not null references app.courses(id),
  added_at   timestamptz not null default now(),
  primary key (user_id, course_id)
);

create table app.reviews (
  id          bigint generated always as identity primary key,
  course_id   bigint not null references app.courses(id),
  author_id   uuid references auth.users(id) on delete set null,
  rating      smallint not null check (rating between 1 and 5),
  workload    smallint not null check (workload between 1 and 3),
  exam_style  text,
  attendance  text,
  body        text not null check (char_length(body) between 20 and 1000),
  status      text not null default 'visible' check (status in ('visible', 'blinded', 'deleted')),
  created_at  timestamptz not null default now(),
  unique (course_id, author_id)
);

create table app.meals (
  id         bigint generated always as identity primary key,
  school_id  text not null references app.schools(id),
  date       date not null,
  place      text not null,
  menu       jsonb not null,
  unique (school_id, date, place)
);
create table app.meal_ratings (
  meal_id     bigint not null references app.meals(id),
  user_id     uuid not null references auth.users(id) on delete cascade,
  rating      smallint not null check (rating between 1 and 5),
  photo_path  text,                                        -- Storage 경로 (meal-photos/{school}/{date}/{uuid}.webp)
  created_at  timestamptz not null default now(),
  primary key (meal_id, user_id)
);

create table app.academic_events (
  id         bigint generated always as identity primary key,
  school_id  text not null references app.schools(id),
  title      text not null,
  starts_on  date not null,
  ends_on    date,
  type       text not null default 'academic'
);

-- ============================================================
-- 4. 2층: 게시판, 댓글, 제보
-- ============================================================

create table app.boards (
  id           bigint generated always as identity primary key,
  school_id    text not null references app.schools(id),
  key          text not null,                              -- 'free', 'info', 'worry', 'qna', 'market', 'college-12'
  name         text not null,
  kind         text not null check (kind in ('free', 'info', 'worry', 'college', 'qna', 'market')),
  college_group_id bigint references app.college_groups(id), -- kind='college'일 때만: 그 학과(묶음)만 보인다
  building_id  bigint references app.buildings(id),        -- 글 벽돌이 쌓이는 건물
  anon_policy  text not null check (anon_policy in ('anon_default', 'always_anon', 'nickname')),
  unique (school_id, key)
);

create table app.posts (
  id                  bigint generated always as identity primary key,
  board_id            bigint not null references app.boards(id),
  school_id           text not null references app.schools(id),
  author_id           uuid references auth.users(id) on delete set null,   -- 절대 다른 사용자에게 내려보내지 않는다
  is_anonymous        boolean not null,
  show_animal         boolean not null default false,
  title               text not null check (char_length(title) between 1 and 80),
  body                text not null check (char_length(body) between 1 and 5000),
  status              text not null default 'visible' check (status in ('visible', 'blinded', 'deleted')),
  like_count          int not null default 0,
  comment_count       int not null default 0,
  accepted_comment_id bigint,                              -- 질문 & 답변 채택
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);
create index posts_board_feed on app.posts (board_id, id desc) where status = 'visible';
create index posts_author on app.posts (author_id, created_at);
create index posts_hot on app.posts (school_id, like_count desc, id desc) where status = 'visible';

create table app.comments (
  id          bigint generated always as identity primary key,
  post_id     bigint not null references app.posts(id),
  author_id   uuid references auth.users(id) on delete set null,
  parent_id   bigint references app.comments(id),
  anon_index  int not null,                                -- 0 = 글쓴이, 1.. = 익명1, 익명2
  body        text not null check (char_length(body) between 1 and 1000),
  status      text not null default 'visible' check (status in ('visible', 'blinded', 'deleted')),
  created_at  timestamptz not null default now()
);
create index comments_post on app.comments (post_id, id);
create index comments_author on app.comments (author_id, created_at);
alter table app.posts add constraint posts_accepted_fk foreign key (accepted_comment_id) references app.comments(id);

create table app.post_likes (
  post_id     bigint not null references app.posts(id),
  user_id     uuid not null references auth.users(id) on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (post_id, user_id)
);

-- 제보 게시판 (지금 캠퍼스)
create table app.campus_reports (
  id             bigint generated always as identity primary key,
  school_id      text not null references app.schools(id),
  author_id      uuid references auth.users(id) on delete set null,
  category       text not null check (category in ('seat', 'meal', 'bus', 'event', 'lost', 'fix', 'etc')),
  building_id    bigint references app.buildings(id),
  place_text     text check (char_length(place_text) between 1 and 20),
  body           text not null check (char_length(body) between 5 and 200),
  pin_until      timestamptz,                              -- 건물 위 핀 (2시간). 기타 장소는 null
  helpful_count  int not null default 0,
  wrong_count    int not null default 0,
  status         text not null default 'visible' check (status in ('visible', 'blinded', 'deleted')),
  created_at     timestamptz not null default now(),
  check (building_id is not null or place_text is not null)
);
create index campus_reports_feed on app.campus_reports (school_id, id desc) where status = 'visible';
create index campus_reports_author on app.campus_reports (author_id, created_at);

create table app.campus_report_votes (
  report_id  bigint not null references app.campus_reports(id),
  user_id    uuid not null references auth.users(id) on delete cascade,
  vote       text not null check (vote in ('helpful', 'wrong')),
  created_at timestamptz not null default now(),
  primary key (report_id, user_id)
);

-- ============================================================
-- 5. 3층: 장터
-- ============================================================

create table app.market_items (
  id          bigint generated always as identity primary key,
  school_id   text not null references app.schools(id),
  seller_id   uuid references auth.users(id) on delete set null,
  title       text not null check (char_length(title) between 1 and 60),
  body        text not null default '' check (char_length(body) <= 2000),
  price       int not null check (price between 0 and 10000000),
  status      text not null default 'selling' check (status in ('selling', 'reserved', 'sold', 'deleted')),
  buyer_id    uuid references auth.users(id) on delete set null,
  created_at  timestamptz not null default now()
);
create index market_feed on app.market_items (school_id, id desc) where status <> 'deleted';

-- ============================================================
-- 6. 운영: 신고, 차단, 제재, 감사 기록, 분석
-- ============================================================

create table app.content_reports (
  id           bigint generated always as identity primary key,
  target_type  text not null check (target_type in ('post', 'comment', 'campus_report', 'review', 'market_item')),
  target_id    bigint not null,
  reporter_id  uuid not null references auth.users(id) on delete cascade,
  reason       text not null check (reason in ('abuse', 'privacy', 'spam', 'sexual', 'illegal', 'fake', 'other')),
  created_at   timestamptz not null default now(),
  resolved_at  timestamptz,
  unique (target_type, target_id, reporter_id)
);

create table app.blocks (
  blocker_id  uuid not null references auth.users(id) on delete cascade,
  blocked_id  uuid not null references auth.users(id) on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (blocker_id, blocked_id)
);

create table app.sanctions (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references auth.users(id) on delete cascade,
  kind        text not null check (kind in ('warning', 'write_ban', 'permanent')),
  starts_at   timestamptz not null default now(),
  ends_at     timestamptz,                                 -- null = 영구 (permanent)
  reason      text not null,
  created_by  uuid references auth.users(id)
);
create index sanctions_user on app.sanctions (user_id, ends_at);

-- 운영자가 작성자를 조회하거나 제재한 기록. 지우거나 고칠 수 없다 (아래 트리거).
create table app.audit_log (
  id          bigint generated always as identity primary key,
  actor_id    uuid,
  action      text not null,
  target      text not null,
  reason      text not null,
  created_at  timestamptz not null default now()
);
create function app.audit_log_immutable() returns trigger language plpgsql as $$
begin raise exception 'audit_log is append-only'; end $$;
create trigger audit_log_no_update before update or delete on app.audit_log
  for each row execute function app.audit_log_immutable();

-- 분석 이벤트: 학교·학과·익명 ID만. 글 내용·이메일은 넣지 않는다 (docs/09).
create table app.analytics_events (
  id          bigint generated always as identity primary key,
  school_id   text,
  anon_id     uuid not null,
  name        text not null,
  props       jsonb not null default '{}',
  created_at  timestamptz not null default now()
);

-- ============================================================
-- 7. Internal helpers (schema app, not callable by clients)
-- ============================================================

create function app.kst_today_start() returns timestamptz language sql stable as $$
  select (date_trunc('day', now() at time zone 'Asia/Seoul')) at time zone 'Asia/Seoul'
$$;

-- 인증된 재학생이면 학교 id, 아니면 null
create function app.current_school() returns text language sql stable security definer set search_path = '' as $$
  select v.school_id from app.school_verifications v
  where v.user_id = auth.uid() and v.expires_at > now()
$$;

create function app.require_school() returns text language plpgsql stable security definer set search_path = '' as $$
declare s text := app.current_school();
begin
  if s is null then raise exception 'school verification required' using errcode = '42501'; end if;
  return s;
end $$;

create function app.assert_can_write() returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if exists (select 1 from app.sanctions s where s.user_id = auth.uid() and s.kind in ('write_ban', 'permanent')
             and s.starts_at <= now() and (s.ends_at is null or s.ends_at > now())) then
    raise exception 'writing is suspended for this account' using errcode = '42501';
  end if;
end $$;

-- 같은 종류를 너무 빨리 연속으로 쓰지 못하게 (매크로·도배). 초 단위.
create function app.assert_rate(p_last timestamptz, p_seconds int) returns void language plpgsql immutable as $$
begin
  if p_last is not null and p_last > now() - make_interval(secs => p_seconds) then
    raise exception 'too many requests, slow down' using errcode = 'P0429';
  end if;
end $$;

-- 행동별 하루 횟수 상한 (docs/04 §2). null = 횟수 상한 없음 (다른 조건으로 제한)
create function app.action_daily_limit(p_action text) returns int language sql immutable as $$
  select case p_action
    when 'post' then 5 when 'comment' then 10 when 'checkin' then 1 when 'meal' then 1
    when 'daily_goals' then 1 when 'thanks' then 3 else null end
$$;

create function app.action_amount(p_action text) returns int language sql immutable as $$
  select case p_action
    when 'review' then 30 when 'accepted_answer' then 25 when 'report_helpful' then 2
    when 'meal' then 5 when 'popular_post' then 10 when 'thanks' then 10 when 'market_done' then 10
    when 'timetable_first' then 10 when 'post' then 2 when 'comment' then 1 when 'checkin' then 2
    when 'daily_goals' then 10 end
$$;

-- 벽돌 지급: 행동별 상한, 1인 하루 80개 상한(강의평 제외)을 지키고, 원장에 한 줄 남긴다.
-- 건물 합계는 여기서 바꾸지 않는다 → 인기 건물 행에 쓰기가 몰리지 않는다 (app.refresh_campus가 집계).
create function app.award_bricks(p_user uuid, p_action text, p_building bigint, p_ref_type text, p_ref_id bigint)
returns int language plpgsql security definer set search_path = '' as $$
declare
  v_school text; v_group bigint; v_amount int := app.action_amount(p_action);
  v_limit int := app.action_daily_limit(p_action); v_today timestamptz := app.kst_today_start();
  v_used int; v_count int; v_landmark bigint;
begin
  if v_amount is null then raise exception 'unknown brick action %', p_action; end if;
  -- 같은 사용자의 동시 요청이 상한을 넘지 않게 사용자 단위로 줄 세운다
  perform pg_advisory_xact_lock(hashtextextended(p_user::text, 0));

  select p.school_id, c.group_id into v_school, v_group
  from app.profiles p join app.colleges c on c.id = p.college_id where p.user_id = p_user;
  if v_school is null then return 0; end if;

  if v_limit is not null then
    select count(*) into v_count from app.bricks
    where user_id = p_user and action = p_action and created_at >= v_today and valid;
    if v_count >= v_limit then return 0; end if;
  end if;

  if p_action <> 'review' then
    select coalesce(sum(amount), 0) into v_used from app.bricks
    where user_id = p_user and action <> 'review' and created_at >= v_today and valid;
    v_amount := least(v_amount, 80 - v_used);
    if v_amount <= 0 then return 0; end if;
  end if;

  insert into app.bricks (user_id, school_id, college_group_id, building_id, action, amount, ref_type, ref_id)
  values (p_user, v_school, v_group, p_building, p_action, v_amount, p_ref_type, p_ref_id);

  update app.profiles set total_bricks = total_bricks + v_amount where user_id = p_user;

  if p_building is not null then
    insert into app.building_builders (building_id, user_id) values (p_building, p_user) on conflict do nothing;
  end if;
  select id into v_landmark from app.buildings where school_id = v_school and role = 'landmark';
  if v_landmark is not null then
    insert into app.building_builders (building_id, user_id) values (v_landmark, p_user) on conflict do nothing;
  end if;
  return v_amount;
end $$;

-- 삭제·블라인드된 글의 벽돌 회수
create function app.revoke_bricks(p_ref_type text, p_ref_id bigint) returns void
language plpgsql security definer set search_path = '' as $$
begin
  with r as (
    update app.bricks set valid = false
    where ref_type = p_ref_type and ref_id = p_ref_id and valid
    returning user_id, amount
  )
  update app.profiles p set total_bricks = greatest(0, p.total_bricks - s.amount)
  from (select user_id, sum(amount) amount from r group by user_id) s where p.user_id = s.user_id;
end $$;

-- 건물·학과 하우스 합계 다시 계산 (pg_cron으로 1분마다). 랜드마크 = 학교 전체 벽돌의 10%, 학과 하우스 = 학과 벽돌의 10%.
create function app.refresh_campus() returns void language plpgsql security definer set search_path = '' as $$
begin
  with per_building as (
    select building_id, sum(amount)::int bricks from app.bricks where valid and building_id is not null group by building_id
  ), per_school as (
    select school_id, sum(amount)::int bricks from app.bricks where valid group by school_id
  ), counts as (
    select building_id, count(*)::int builders from app.building_builders group by building_id
  ), totals as (
    select b.id,
           case when b.role = 'landmark' then coalesce(pb.bricks, 0) + floor(coalesce(ps.bricks, 0) * 0.1)::int
                else coalesce(pb.bricks, 0) end as bricks,
           coalesce(c.builders, 0) as builders
    from app.buildings b
    left join per_building pb on pb.building_id = b.id
    left join per_school ps on ps.school_id = b.school_id
    left join counts c on c.building_id = b.id
  )
  update app.buildings b set
    bricks = t.bricks, builders = t.builders,
    progress = least(1, least(t.bricks::numeric / b.required_bricks, t.builders::numeric / b.required_builders)),
    completed_at = coalesce(b.completed_at,
      case when t.bricks >= b.required_bricks and t.builders >= b.required_builders then now() end)
  from totals t where t.id = b.id
    and (b.bricks, b.builders) is distinct from (t.bricks, t.builders);

  with g as (
    select college_group_id, floor(sum(amount) * 0.1)::int bricks, count(distinct user_id)::int builders
    from app.bricks where valid and college_group_id is not null group by college_group_id
  )
  update app.dept_houses d set
    bricks = g.bricks, builders = g.builders,
    progress = least(1, least(g.bricks::numeric / d.required_bricks, g.builders::numeric / d.required_builders)),
    completed_at = coalesce(d.completed_at,
      case when g.bricks >= d.required_bricks and g.builders >= d.required_builders then now() end)
  from g where g.college_group_id = d.college_group_id;
end $$;

-- 화면에 보이는 작성자 표시. 익명이면 '익명 학생', 학과 동물은 학교 안에 그 동물 학과가 2개 이상일 때만 (펭귄·치타 같은 단독 학과 보호).
create function app.author_view(p_author uuid, p_anonymous boolean, p_show_animal boolean)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case
    when p_author is null then jsonb_build_object('label', '탈퇴한 학생', 'animal', null)
    when not p_anonymous then jsonb_build_object('label', p.nickname, 'animal', c.animal_key)
    when p_show_animal and (select count(*) from app.colleges c2 where c2.school_id = c.school_id
                            and c2.animal_key = c.animal_key and c2.alias_of is null) >= 2
      then jsonb_build_object('label', '익명 학생', 'animal', c.animal_key)
    else jsonb_build_object('label', '익명 학생', 'animal', null) end
  from app.profiles p join app.colleges c on c.id = p.college_id where p.user_id = p_author
$$;

-- 이 사용자가 볼 수 있는 게시판인가 (같은 학교 + 학과 게시판은 같은 학과 묶음만)
create function app.can_see_board(p_board bigint) returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from app.boards b where b.id = p_board and b.school_id = app.current_school()
      and (b.college_group_id is null or b.college_group_id = (
        select c.group_id from app.profiles p join app.colleges c on c.id = p.college_id where p.user_id = auth.uid())))
$$;

-- 자동 블라인드 기준: 서로 다른 신고자 수
create function app.auto_blind_threshold() returns int language sql immutable as $$ select 5 $$;

-- ============================================================
-- 8. Client API (schema public, RPC only)
-- ============================================================

-- 내 정보 (인증 전이면 verified=false만)
create function public.my_profile() returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((
    select jsonb_build_object(
      'verified', app.current_school() is not null, 'school', p.school_id, 'nickname', p.nickname,
      'college', c.name, 'animal', c.animal_key, 'total_bricks', p.total_bricks, 'role', p.role,
      'verification_expires_at', v.expires_at)
    from app.profiles p join app.colleges c on c.id = p.college_id
    left join app.school_verifications v on v.user_id = p.user_id
    where p.user_id = auth.uid()), jsonb_build_object('verified', false))
$$;

create function public.list_boards() returns table (id bigint, key text, name text, kind text, anon_policy text)
language sql stable security definer set search_path = '' as $$
  select b.id, b.key, b.name, b.kind, b.anon_policy from app.boards b
  where app.can_see_board(b.id) order by b.id
$$;

create function public.create_post(p_board bigint, p_title text, p_body text, p_anonymous boolean default true, p_show_animal boolean default false)
returns bigint language plpgsql security definer set search_path = '' as $$
declare v_school text := app.require_school(); b app.boards; v_id bigint; v_last timestamptz;
begin
  perform app.assert_can_write();
  if not app.can_see_board(p_board) then raise exception 'board not found' using errcode = 'P0002'; end if;
  select * into b from app.boards where id = p_board;
  select max(created_at) into v_last from app.posts where author_id = auth.uid();
  perform app.assert_rate(v_last, 30);

  insert into app.posts (board_id, school_id, author_id, is_anonymous, show_animal, title, body)
  values (p_board, v_school, auth.uid(),
          case b.anon_policy when 'always_anon' then true when 'nickname' then false else coalesce(p_anonymous, true) end,
          case when b.anon_policy = 'always_anon' then false else coalesce(p_show_animal, false) end,
          btrim(p_title), btrim(p_body))
  returning id into v_id;
  perform app.award_bricks(auth.uid(), 'post', b.building_id, 'post', v_id);
  return v_id;
end $$;

-- 게시판 글 목록 (커서 방식: before_id보다 오래된 글 p_limit개)
create function public.list_posts(p_board bigint, p_before bigint default null, p_limit int default 20)
returns table (id bigint, title text, preview text, author jsonb, like_count int, comment_count int, created_at timestamptz, is_mine boolean)
language sql stable security definer set search_path = '' as $$
  select p.id, p.title, left(p.body, 80), app.author_view(p.author_id, p.is_anonymous, p.show_animal),
         p.like_count, p.comment_count, p.created_at, p.author_id = auth.uid()
  from app.posts p
  where app.can_see_board(p_board) and p.board_id = p_board and p.status = 'visible'
    and (p_before is null or p.id < p_before)
    and not exists (select 1 from app.blocks k where k.blocker_id = auth.uid() and k.blocked_id = p.author_id)
  order by p.id desc limit least(greatest(p_limit, 1), 50)
$$;

create function public.get_post(p_post bigint)
returns table (id bigint, board_id bigint, title text, body text, author jsonb, like_count int, comment_count int,
               liked boolean, accepted_comment_id bigint, created_at timestamptz, is_mine boolean)
language sql stable security definer set search_path = '' as $$
  select p.id, p.board_id, p.title, p.body, app.author_view(p.author_id, p.is_anonymous, p.show_animal),
         p.like_count, p.comment_count,
         exists (select 1 from app.post_likes l where l.post_id = p.id and l.user_id = auth.uid()),
         p.accepted_comment_id, p.created_at, p.author_id = auth.uid()
  from app.posts p where p.id = p_post and p.status = 'visible' and app.can_see_board(p.board_id)
$$;

create function public.create_comment(p_post bigint, p_body text, p_parent bigint default null)
returns bigint language plpgsql security definer set search_path = '' as $$
declare v_school text := app.require_school(); v_post app.posts; v_idx int; v_id bigint; v_last timestamptz; v_building bigint;
begin
  perform app.assert_can_write();
  select * into v_post from app.posts where id = p_post and status = 'visible' for update;   -- 익명 번호를 정하는 동안 잠금
  if v_post.id is null or not app.can_see_board(v_post.board_id) then raise exception 'post not found' using errcode = 'P0002'; end if;
  if p_parent is not null and not exists (select 1 from app.comments where id = p_parent and post_id = p_post) then
    raise exception 'parent comment not found' using errcode = 'P0002';
  end if;
  select max(created_at) into v_last from app.comments where author_id = auth.uid();
  perform app.assert_rate(v_last, 5);

  if v_post.author_id = auth.uid() then v_idx := 0;
  else
    select anon_index into v_idx from app.comments where post_id = p_post and author_id = auth.uid() limit 1;
    if v_idx is null then
      select coalesce(max(anon_index), 0) + 1 into v_idx from app.comments where post_id = p_post and anon_index > 0;
    end if;
  end if;

  insert into app.comments (post_id, author_id, parent_id, anon_index, body)
  values (p_post, auth.uid(), p_parent, v_idx, btrim(p_body)) returning id into v_id;
  update app.posts set comment_count = comment_count + 1 where id = p_post;
  select building_id into v_building from app.boards where id = v_post.board_id;
  if v_post.author_id is distinct from auth.uid() then
    perform app.award_bricks(auth.uid(), 'comment', v_building, 'comment', v_id);
  end if;
  return v_id;
end $$;

create function public.list_comments(p_post bigint)
returns table (id bigint, parent_id bigint, label text, body text, created_at timestamptz, is_mine boolean)
language sql stable security definer set search_path = '' as $$
  select c.id, c.parent_id,
         case when c.author_id is null then '탈퇴한 학생'
              when c.anon_index = 0 then '글쓴이' else '익명' || c.anon_index end,
         case when c.status = 'visible' then c.body else '삭제되거나 가려진 댓글이에요' end,
         c.created_at, c.author_id = auth.uid()
  from app.comments c join app.posts p on p.id = c.post_id
  where c.post_id = p_post and p.status = 'visible' and app.can_see_board(p.board_id)
    and not exists (select 1 from app.blocks k where k.blocker_id = auth.uid() and k.blocked_id = c.author_id)
  order by c.id
$$;

-- 공감 토글. 서로 다른 10명이 공감하면 글쓴이에게 벽돌 +10 (글 1개당 1회)
create function public.toggle_like(p_post bigint) returns boolean language plpgsql security definer set search_path = '' as $$
declare v_post app.posts; v_building bigint; v_liked boolean;
begin
  perform app.require_school();
  select * into v_post from app.posts where id = p_post and status = 'visible' for update;
  if v_post.id is null or not app.can_see_board(v_post.board_id) then raise exception 'post not found' using errcode = 'P0002'; end if;
  if v_post.author_id = auth.uid() then raise exception 'cannot like your own post' using errcode = '42501'; end if;

  delete from app.post_likes where post_id = p_post and user_id = auth.uid();
  if found then
    update app.posts set like_count = like_count - 1 where id = p_post; v_liked := false;
  else
    insert into app.post_likes (post_id, user_id) values (p_post, auth.uid());
    update app.posts set like_count = like_count + 1 where id = p_post returning like_count into v_post.like_count;
    v_liked := true;
    if v_post.like_count >= 10 and v_post.author_id is not null
       and not exists (select 1 from app.bricks where ref_type = 'popular_post' and ref_id = p_post) then
      select building_id into v_building from app.boards where id = v_post.board_id;
      perform app.award_bricks(v_post.author_id, 'popular_post', v_building, 'popular_post', p_post);
    end if;
  end if;
  return v_liked;
end $$;

create function public.delete_my_post(p_post bigint) returns void language plpgsql security definer set search_path = '' as $$
begin
  update app.posts set status = 'deleted', updated_at = now()
  where id = p_post and author_id = auth.uid() and status <> 'deleted';
  if not found then raise exception 'post not found' using errcode = 'P0002'; end if;
  perform app.revoke_bricks('post', p_post);
  perform app.revoke_bricks('popular_post', p_post);
end $$;

-- 질문 & 답변: 질문자가 댓글(답변)을 채택 → 답변자 벽돌 +25 (그 게시판 건물)
create function public.accept_answer(p_comment bigint) returns void language plpgsql security definer set search_path = '' as $$
declare v_c app.comments; v_post app.posts; v_board app.boards;
begin
  perform app.require_school();
  select * into v_c from app.comments where id = p_comment and status = 'visible';
  select * into v_post from app.posts where id = v_c.post_id for update;
  select * into v_board from app.boards where id = v_post.board_id;
  if v_post.id is null or v_post.author_id is distinct from auth.uid() or v_board.kind <> 'qna' then
    raise exception 'only the question author can accept an answer' using errcode = '42501';
  end if;
  if v_post.accepted_comment_id is not null then raise exception 'an answer is already accepted'; end if;
  if v_c.author_id = auth.uid() then raise exception 'cannot accept your own answer' using errcode = '42501'; end if;
  update app.posts set accepted_comment_id = p_comment where id = v_post.id;
  if v_c.author_id is not null then
    perform app.award_bricks(v_c.author_id, 'accepted_answer', v_board.building_id, 'comment', p_comment);
  end if;
end $$;

-- 제보 쓰기: 건물 또는 기타 장소(직접 입력). 건물이면 2시간 핀
create function public.create_campus_report(p_category text, p_building bigint, p_place text, p_body text)
returns bigint language plpgsql security definer set search_path = '' as $$
declare v_school text := app.require_school(); v_id bigint; v_last timestamptz;
begin
  perform app.assert_can_write();
  if p_building is not null and not exists (select 1 from app.buildings where id = p_building and school_id = v_school) then
    raise exception 'building not found' using errcode = 'P0002';
  end if;
  select max(created_at) into v_last from app.campus_reports where author_id = auth.uid();
  perform app.assert_rate(v_last, 60);
  insert into app.campus_reports (school_id, author_id, category, building_id, place_text, body, pin_until)
  values (v_school, auth.uid(), p_category, p_building,
          case when p_building is null then nullif(btrim(p_place), '') end, btrim(p_body),
          case when p_building is not null then now() + interval '2 hours' end)
  returning id into v_id;
  return v_id;
end $$;

create function public.list_campus_reports(p_category text default null, p_before bigint default null, p_limit int default 30)
returns table (id bigint, category text, building_key text, place text, body text, helpful_count int,
               pinned boolean, created_at timestamptz, is_mine boolean, my_vote text)
language sql stable security definer set search_path = '' as $$
  select r.id, r.category, b.key, coalesce(b.name, r.place_text), r.body, r.helpful_count,
         coalesce(r.pin_until > now(), false), r.created_at, r.author_id = auth.uid(),
         (select v.vote from app.campus_report_votes v where v.report_id = r.id and v.user_id = auth.uid())
  from app.campus_reports r left join app.buildings b on b.id = r.building_id
  where r.school_id = app.current_school() and r.status = 'visible'
    and (p_category is null or r.category = p_category) and (p_before is null or r.id < p_before)
    and not exists (select 1 from app.blocks k where k.blocker_id = auth.uid() and k.blocked_id = r.author_id)
  order by r.id desc limit least(greatest(p_limit, 1), 50)
$$;

-- "도움 됨" → 제보자 +2 (제보 1건당 최대 10). "틀린 정보"가 많으면 블라인드 + 회수
create function public.vote_campus_report(p_report bigint, p_vote text) returns void
language plpgsql security definer set search_path = '' as $$
declare r app.campus_reports; v_given int;
begin
  perform app.require_school();
  select * into r from app.campus_reports where id = p_report and status = 'visible' for update;
  if r.id is null or r.school_id <> app.current_school() then raise exception 'report not found' using errcode = 'P0002'; end if;
  if r.author_id = auth.uid() then raise exception 'cannot vote on your own report' using errcode = '42501'; end if;
  insert into app.campus_report_votes (report_id, user_id, vote) values (p_report, auth.uid(), p_vote);  -- 1인 1표 (PK)

  if p_vote = 'helpful' then
    update app.campus_reports set helpful_count = helpful_count + 1 where id = p_report;
    select coalesce(sum(amount), 0) into v_given from app.bricks where ref_type = 'campus_report' and ref_id = p_report;
    if r.author_id is not null and v_given < 10 then
      perform app.award_bricks(r.author_id, 'report_helpful', r.building_id, 'campus_report', p_report);
    end if;
  else
    update app.campus_reports set wrong_count = wrong_count + 1 where id = p_report returning * into r;
    if r.wrong_count >= 3 and r.wrong_count > r.helpful_count then
      update app.campus_reports set status = 'blinded' where id = p_report;
      perform app.revoke_bricks('campus_report', p_report);
    end if;
  end if;
end $$;

-- 강의평: 내 시간표에 있는 과목만, 과목당 1회, 벽돌 +30 (학술정보관)
create function public.create_review(p_course bigint, p_rating int, p_workload int, p_exam text, p_attendance text, p_body text)
returns bigint language plpgsql security definer set search_path = '' as $$
declare v_school text := app.require_school(); v_id bigint; v_library bigint;
begin
  perform app.assert_can_write();
  if not exists (select 1 from app.timetable_entries t join app.courses c on c.id = t.course_id
                 where t.user_id = auth.uid() and t.course_id = p_course and c.school_id = v_school) then
    raise exception 'add the course to your timetable first' using errcode = '42501';
  end if;
  insert into app.reviews (course_id, author_id, rating, workload, exam_style, attendance, body)
  values (p_course, auth.uid(), p_rating, p_workload, p_exam, p_attendance, btrim(p_body)) returning id into v_id;
  select id into v_library from app.buildings where school_id = v_school and role = 'library';
  perform app.award_bricks(auth.uid(), 'review', v_library, 'review', v_id);
  return v_id;
end $$;

create function public.search_courses(p_term text, p_query text)
returns table (id bigint, code text, section text, name text, professor text, schedule jsonb)
language sql stable security definer set search_path = '' as $$
  select c.id, c.code, c.section, c.name, c.professor, c.schedule from app.courses c
  where c.school_id = app.current_school() and c.term = p_term
    and (c.name ilike '%' || p_query || '%' or c.professor ilike '%' || p_query || '%' or c.code = p_query)
  order by c.name, c.section limit 30
$$;

create function public.add_to_timetable(p_course bigint) returns void language plpgsql security definer set search_path = '' as $$
declare v_school text := app.require_school(); v_building bigint; v_first boolean;
begin
  select building_id into v_building from app.courses where id = p_course and school_id = v_school;
  if not found then raise exception 'course not found' using errcode = 'P0002'; end if;
  v_first := not exists (select 1 from app.timetable_entries where user_id = auth.uid());
  insert into app.timetable_entries (user_id, course_id) values (auth.uid(), p_course) on conflict do nothing;
  if v_first and not exists (select 1 from app.bricks where user_id = auth.uid() and action = 'timetable_first') then
    perform app.award_bricks(auth.uid(), 'timetable_first', v_building, 'course', p_course);
  end if;
end $$;

create function public.campus_state()
returns table (key text, name text, role text, size text, bricks int, required_bricks int,
               builders int, required_builders int, progress numeric, completed_at timestamptz, pins int)
language sql stable security definer set search_path = '' as $$
  select b.key, b.name, b.role, b.size, b.bricks, b.required_bricks, b.builders, b.required_builders, b.progress, b.completed_at,
         (select count(*)::int from app.campus_reports r where r.building_id = b.id and r.status = 'visible' and r.pin_until > now())
  from app.buildings b where b.school_id = app.current_school() order by b.id
$$;

-- 신고. 서로 다른 5명이 신고하면 자동 블라인드 + 벽돌 회수 → 운영자/현장소장단 검토
create function public.report_content(p_type text, p_id bigint, p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_school text := app.require_school(); v_count int; v_target_school text;
begin
  v_target_school := case p_type
    when 'post' then (select school_id from app.posts where id = p_id)
    when 'comment' then (select p.school_id from app.comments c join app.posts p on p.id = c.post_id where c.id = p_id)
    when 'campus_report' then (select school_id from app.campus_reports where id = p_id)
    when 'review' then (select c.school_id from app.reviews r join app.courses c on c.id = r.course_id where r.id = p_id)
    when 'market_item' then (select school_id from app.market_items where id = p_id) end;
  if v_target_school is distinct from v_school then raise exception 'content not found' using errcode = 'P0002'; end if;

  insert into app.content_reports (target_type, target_id, reporter_id, reason) values (p_type, p_id, auth.uid(), p_reason)
  on conflict do nothing;
  select count(*) into v_count from app.content_reports where target_type = p_type and target_id = p_id and resolved_at is null;
  if v_count >= app.auto_blind_threshold() then
    case p_type
      when 'post' then update app.posts set status = 'blinded' where id = p_id and status = 'visible';
      when 'comment' then update app.comments set status = 'blinded' where id = p_id and status = 'visible';
      when 'campus_report' then update app.campus_reports set status = 'blinded' where id = p_id and status = 'visible';
      when 'review' then update app.reviews set status = 'blinded' where id = p_id and status = 'visible';
      when 'market_item' then update app.market_items set status = 'deleted' where id = p_id;
    end case;
    perform app.revoke_bricks(p_type, p_id);
  end if;
end $$;

-- 차단: 작성자 id를 모르는 채로, 글·댓글·제보를 기준으로 그 작성자를 차단
create function public.block_author(p_type text, p_id bigint) returns void language plpgsql security definer set search_path = '' as $$
declare v_author uuid;
begin
  perform app.require_school();
  v_author := case p_type
    when 'post' then (select author_id from app.posts where id = p_id and school_id = app.current_school())
    when 'comment' then (select c.author_id from app.comments c join app.posts p on p.id = c.post_id
                         where c.id = p_id and p.school_id = app.current_school())
    when 'campus_report' then (select author_id from app.campus_reports where id = p_id and school_id = app.current_school()) end;
  if v_author is null then raise exception 'content not found' using errcode = 'P0002'; end if;
  if v_author = auth.uid() then raise exception 'cannot block yourself'; end if;
  insert into app.blocks (blocker_id, blocked_id) values (auth.uid(), v_author) on conflict do nothing;
end $$;

-- ============================================================
-- 9. Server-only API (Edge Functions with the service_role key)
-- ============================================================

-- 학교 메일 인증 완료 → 인증 기록 + 프로필 생성. HMAC 계산과 메일 발송은 Edge Function이 한다.
create function app.complete_verification(p_user uuid, p_school text, p_email_hmac bytea, p_college bigint, p_nickname text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from app.colleges where id = p_college and school_id = p_school) then
    raise exception 'college does not belong to school';
  end if;
  insert into app.school_verifications (user_id, school_id, email_hmac, expires_at)
  values (p_user, p_school, p_email_hmac, now() + interval '1 year')
  on conflict (user_id) do update set email_hmac = excluded.email_hmac, verified_at = now(),
    expires_at = excluded.expires_at
    where app.school_verifications.school_id = excluded.school_id;   -- 학교를 바꾸는 재인증은 운영자 처리
  insert into app.profiles (user_id, school_id, college_id, nickname)
  values (p_user, p_school, p_college, p_nickname)
  on conflict (user_id) do nothing;
end $$;

-- 운영자 작성자 조회: 신고 처리·법적 요청에만, 사유와 함께 감사 기록이 남는다
create function app.moderator_lookup_author(p_actor uuid, p_type text, p_id bigint, p_reason text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_author uuid;
begin
  if not exists (select 1 from app.profiles where user_id = p_actor and role = 'admin') then
    raise exception 'admin only' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'reason required'; end if;
  v_author := case p_type
    when 'post' then (select author_id from app.posts where id = p_id)
    when 'comment' then (select author_id from app.comments where id = p_id)
    when 'campus_report' then (select author_id from app.campus_reports where id = p_id)
    when 'review' then (select author_id from app.reviews where id = p_id) end;
  insert into app.audit_log (actor_id, action, target, reason) values (p_actor, 'lookup_author', p_type || ':' || p_id, p_reason);
  return v_author;
end $$;

-- ============================================================
-- 10. Privileges
-- ============================================================

-- app 스키마의 함수는 클라이언트가 직접 부를 수 없다
revoke all on all functions in schema app from public;
revoke all on all tables in schema app from public;
grant usage on schema app to service_role;
grant execute on function app.complete_verification(uuid, text, bytea, bigint, text) to service_role;
grant execute on function app.moderator_lookup_author(uuid, text, bigint, text) to service_role;
grant execute on function app.refresh_campus() to service_role;

-- public RPC: 로그인한 사용자만 (anon 불가)
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in (
             'my_profile', 'list_boards', 'create_post', 'list_posts', 'get_post', 'create_comment', 'list_comments',
             'toggle_like', 'delete_my_post', 'accept_answer', 'create_campus_report', 'list_campus_reports',
             'vote_campus_report', 'create_review', 'search_courses', 'add_to_timetable', 'campus_state',
             'report_content', 'block_author')
  loop
    execute format('revoke all on function %s from public, anon', f.sig);
    execute format('grant execute on function %s to authenticated', f.sig);
  end loop;
end $$;

-- 1분마다 건물 합계 갱신 (Supabase에서 pg_cron 확장을 켠 뒤 실행)
-- select cron.schedule('refresh-campus', '* * * * *', 'select app.refresh_campus()');
