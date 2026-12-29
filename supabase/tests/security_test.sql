-- 보안·규칙 테스트. 실패하면 예외로 멈춘다 (run.sh가 ON_ERROR_STOP).
\set QUIET on
\o /dev/null
set client_min_messages = notice;

create schema test;
create function test.ok(cond boolean, name text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FAIL: %', name; end if;
  raise notice 'ok - %', name;
end $$;
create function test.throws(stmt text, pattern text, name text) returns void language plpgsql as $$
begin
  begin execute stmt;
  exception when others then
    if sqlerrm ilike '%' || pattern || '%' then raise notice 'ok - % (%)', name, sqlerrm; return; end if;
    raise exception 'FAIL: % — wrong error: %', name, sqlerrm;
  end;
  raise exception 'FAIL: % — no error', name;
end $$;
grant usage on schema test to anon, authenticated;
grant execute on all functions in schema test to anon, authenticated;

-- 사용자: A~G 성결대, P 유아교육과(펭귄 단독 학과), X 다른 학교, U 미인증
\set A '00000000-0000-0000-0000-00000000000a'
\set B '00000000-0000-0000-0000-00000000000b'
\set C '00000000-0000-0000-0000-00000000000c'
\set D '00000000-0000-0000-0000-00000000000d'
\set E '00000000-0000-0000-0000-00000000000e'
\set F '00000000-0000-0000-0000-00000000000f'
\set G '00000000-0000-0000-0000-000000000010'
\set P '00000000-0000-0000-0000-000000000011'
\set X '00000000-0000-0000-0000-000000000012'
\set U '00000000-0000-0000-0000-000000000013'

insert into app.schools (id, name, email_domains, student_count) values ('other', '다른대학교', '{other.ac.kr}', 3000);
insert into app.college_groups (school_id, name) values ('other', '전체');
insert into app.colleges (school_id, name, animal_key, group_id)
  select 'other', '경영학과', 'squirrel', id from app.college_groups where school_id = 'other';
insert into app.boards (school_id, key, name, kind, anon_policy) values ('other', 'free', '자유', 'free', 'anon_default');

insert into auth.users (id) values (:'A'), (:'B'), (:'C'), (:'D'), (:'E'), (:'F'), (:'G'), (:'P'), (:'X'), (:'U');
select app.complete_verification(u::uuid, 'sungkyul', digest(u, 'sha256'),
         (select id from app.colleges where name = '컴퓨터공학과'), 'user' || right(u, 2))
  from unnest(array[:'A', :'B', :'C', :'D', :'E', :'F', :'G']) u;
select app.complete_verification(:'P', 'sungkyul', digest(:'P', 'sha256'), (select id from app.colleges where name = '유아교육과'), '펭귄이');
select app.complete_verification(:'X', 'other', digest(:'X', 'sha256'), (select id from app.colleges where school_id = 'other'), '다른학교');

select test.throws($$select app.complete_verification('00000000-0000-0000-0000-00000000000b', 'sungkyul',
  digest('00000000-0000-0000-0000-00000000000a', 'sha256'), 1, 'dup')$$, 'school_verifications', '같은 학교 메일로 두 번째 계정 인증 불가');

-- 게시판 id
select id as free  from app.boards where school_id = 'sungkyul' and key = 'free'  \gset
select id as worry from app.boards where school_id = 'sungkyul' and key = 'worry' \gset
select id as qna   from app.boards where school_id = 'sungkyul' and key = 'qna'   \gset
select b.id as it_board from app.boards b join app.college_groups g on g.id = b.college_group_id where g.name = 'IT 계열' \gset
select b.id as pen_board from app.boards b join app.college_groups g on g.id = b.college_group_id where g.name = '유아교육과' \gset

-- ---------- 1. 비로그인 / 미인증 ----------
set role anon;
select test.throws('select public.list_boards()', 'permission denied', '비로그인(anon)은 API 호출 불가');
reset role;

set role authenticated;
select set_config('request.jwt.claim.sub', :'U', false);
select test.ok((select count(*) from public.list_boards()) = 0, '미인증 사용자는 게시판이 안 보임');
select test.throws(format('select public.create_post(%s, %L, %L)', :free, 't', 'b'), 'verification required', '미인증 사용자는 글쓰기 불가');
select test.throws('select * from app.posts', 'permission denied', '클라이언트는 app 테이블을 직접 못 읽음');
select test.throws($$select app.award_bricks(auth.uid(), 'review', null, null, null)$$, 'permission denied', '클라이언트는 벽돌 지급 함수를 직접 못 부름');
select test.throws($$select app.complete_verification(auth.uid(), 'sungkyul', '\x00', 1, 'hack')$$, 'permission denied', '클라이언트는 스스로 학교 인증 처리 불가');
reset role;

-- ---------- 2. 익명성 ----------
set role authenticated;
select set_config('request.jwt.claim.sub', :'A', false);
select public.create_post(:free, '익명 글', '본문입니다', true, true) as post_a \gset
select test.ok((select is_mine from public.list_posts(:free) where id = :post_a), '내 글은 is_mine=true');
select set_config('request.jwt.claim.sub', :'B', false);
select test.ok((select author->>'label' from public.list_posts(:free) where id = :post_a) = '익명 학생', '다른 사람에게는 "익명 학생"');
select test.ok((select author->>'animal' from public.list_posts(:free) where id = :post_a) = 'raccoon', '동물 공개 + 같은 동물 학과 여러 개 → 너구리 표시');
select test.ok((select not is_mine from public.get_post(:post_a)), '남의 글은 is_mine=false');
select test.ok(not exists (select 1 from information_schema.columns where table_schema = 'public'
  and column_name in ('author_id', 'user_id')), 'public 스키마 어디에도 작성자 id 컬럼 없음');
select test.ok(not exists (
  select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and pg_get_function_result(p.oid) ~* '(author_id|user_id)'), 'API 함수 결과에 작성자 id 없음');

select set_config('request.jwt.claim.sub', :'P', false);
select public.create_post(:free, '펭귄 글', '본문', true, true) as post_p \gset
select set_config('request.jwt.claim.sub', :'B', false);
select test.ok((select author->>'animal' from public.list_posts(:free) where id = :post_p) is null, '단독 학과(펭귄)는 동물 공개를 켜도 숨김');
reset role;
update app.posts set created_at = created_at - interval '1 minute';

set role authenticated;
select set_config('request.jwt.claim.sub', :'A', false);
select public.create_post(:worry, '고민', '고민 본문', false, true) as post_w \gset
select set_config('request.jwt.claim.sub', :'B', false);
select test.ok((select author->>'label' = '익명 학생' and author->>'animal' is null from public.get_post(:post_w)),
  '고민 게시판은 익명 해제·동물 공개를 요청해도 항상 익명');

-- ---------- 3. 학교·학과 경계 ----------
select set_config('request.jwt.claim.sub', :'X', false);
select test.ok((select count(*) from public.list_posts(:free)) = 0, '다른 학교 사용자는 성결대 글 목록을 못 봄');
select test.ok((select count(*) from public.get_post(:post_a)) = 0, '다른 학교 사용자는 성결대 글을 못 엶');
select test.throws(format('select public.create_comment(%s, %L)', :post_a, 'hi'), 'not found', '다른 학교 글에 댓글 불가');
select test.throws(format('select public.create_post(%s, %L, %L)', :free, 't', 'b'), 'not found', '다른 학교 게시판에 글쓰기 불가');
select test.ok((select count(*) from public.campus_state()) = 0, '다른 학교 캠퍼스 진행도 안 보임');
select set_config('request.jwt.claim.sub', :'A', false);
select test.ok(exists (select 1 from public.list_boards() where id = :it_board), '내 학과(IT 계열) 게시판은 보임');
select test.ok(not exists (select 1 from public.list_boards() where id = :pen_board), '다른 학과 게시판은 안 보임');
select test.throws(format('select public.create_post(%s, %L, %L)', :pen_board, 't', 'b'), 'not found', '다른 학과 게시판에 글쓰기 불가');

-- ---------- 4. 댓글 익명 번호 ----------
select set_config('request.jwt.claim.sub', :'B', false); select public.create_comment(:post_a, 'B 첫 댓글');
reset role; update app.comments set created_at = created_at - interval '1 minute'; set role authenticated;
select set_config('request.jwt.claim.sub', :'C', false); select public.create_comment(:post_a, 'C 댓글');
reset role; update app.comments set created_at = created_at - interval '1 minute'; set role authenticated;
select set_config('request.jwt.claim.sub', :'B', false); select public.create_comment(:post_a, 'B 두번째');
select set_config('request.jwt.claim.sub', :'A', false); select public.create_comment(:post_a, '글쓴이 댓글');
select test.ok((select string_agg(label, ',' order by id) from public.list_comments(:post_a)) = '익명1,익명2,익명1,글쓴이',
  '댓글 익명 번호: 같은 사람은 같은 번호, 글쓴이 표시');
select test.ok((select comment_count from public.get_post(:post_a)) = 4, '댓글 수 집계');

-- ---------- 5. 도배 방지 ----------
select test.throws(format('select public.create_post(%s, %L, %L)', :free, '연속', '연속'), 'too many requests', '30초 안에 글 두 개 불가');
select set_config('request.jwt.claim.sub', :'B', false);
select test.throws(format('select public.create_comment(%s, %L)', :post_a, '연속'), 'too many requests', '5초 안에 댓글 두 개 불가');

-- ---------- 6. 벽돌 ----------
reset role;
select test.ok((select total_bricks from app.profiles where user_id = :'A') = 4, 'A: 글 2개 × 2 = 벽돌 4 (자기 글 댓글은 0)');
select test.ok((select total_bricks from app.profiles where user_id = :'B') = 2, 'B: 댓글 2개 × 1 = 벽돌 2');
-- 글 하루 5개 상한: A는 이미 2개 → 3개 더 쓰면 끝, 6번째는 0
do $$ declare v_board bigint := (select id from app.boards where school_id = 'sungkyul' and key = 'free');
begin
  for i in 1..4 loop
    update app.posts set created_at = created_at - interval '1 minute';
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', true);
    perform public.create_post(v_board, '글' || i, '본문');
    perform set_config('role', 'postgres', true);
  end loop;
end $$;
select test.ok((select count(*) from app.bricks where user_id = :'A' and action = 'post') = 5, '글 벽돌은 하루 5개까지만');
select test.ok((select total_bricks from app.profiles where user_id = :'A') = 10, 'A 벽돌 10 (5개 × 2)');
-- 하루 80개 상한 (강의평 제외): C에게 79개를 미리 쌓아 두면 다음 지급은 1개로 깎인다
insert into app.bricks (user_id, school_id, action, amount) values (:'C', 'sungkyul', 'checkin', 78);
select test.ok(app.award_bricks(:'C', 'thanks', null, 'test', 1) = 1, '하루 80개 상한에 맞춰 지급량을 깎음');
select test.ok(app.award_bricks(:'C', 'thanks', null, 'test', 2) = 0, '80개를 채우면 더 안 줌');

-- 강의평: 시간표에 있는 과목만, +30은 하루 상한과 별도
select id as course from app.courses where code = 'CS201' \gset
set role authenticated;
select set_config('request.jwt.claim.sub', :'C', false);
select test.throws(format('select public.create_review(%s, 5, 2, %L, %L, %L)', :course, '객관식', '자율', repeat('좋은 수업이에요 ', 3)),
  'timetable first', '시간표에 없는 과목은 강의평 불가');
select public.add_to_timetable(:course);
select public.create_review(:course, 5, 2, '객관식', '자율', repeat('좋은 수업이에요 ', 3));
select test.throws(format('select public.create_review(%s, 4, 2, %L, %L, %L)', :course, 'x', 'x', repeat('두 번째 강의평 ', 3)),
  'duplicate', '같은 과목 강의평은 한 번만');
reset role;
select test.ok((select coalesce(sum(amount), 0) from app.bricks where user_id = :'C' and action = 'review') = 30, '80개를 채운 뒤에도 강의평 +30은 지급');
select test.ok((select count(*) from app.bricks where user_id = :'C' and action = 'timetable_first') = 0, '하루 상한을 넘긴 시간표 첫 등록 벽돌은 0');

-- ---------- 7. 제보 "도움 됨" ----------
select id as library from app.buildings where key = 'library' \gset
set role authenticated;
select set_config('request.jwt.claim.sub', :'A', false);
select public.create_campus_report('seat', :library, null, '3층 자리 많아요') as rep \gset
select test.throws(format('select public.vote_campus_report(%s, %L)', :rep, 'helpful'), 'own report', '내 제보에는 도움 됨 불가');
select test.throws(format($$select public.create_campus_report('event', null, null, %L)$$, '장소 없는 제보'), 'too many requests', '제보는 1분에 하나');
select set_config('request.jwt.claim.sub', :'B', false); select public.vote_campus_report(:rep, 'helpful');
select test.throws(format('select public.vote_campus_report(%s, %L)', :rep, 'helpful'), 'duplicate', '같은 제보에 두 번 투표 불가');
select set_config('request.jwt.claim.sub', :'C', false); select public.vote_campus_report(:rep, 'helpful');
select set_config('request.jwt.claim.sub', :'D', false); select public.vote_campus_report(:rep, 'helpful');
select set_config('request.jwt.claim.sub', :'E', false); select public.vote_campus_report(:rep, 'helpful');
select set_config('request.jwt.claim.sub', :'F', false); select public.vote_campus_report(:rep, 'helpful');
select set_config('request.jwt.claim.sub', :'G', false); select public.vote_campus_report(:rep, 'helpful');
select test.ok((select helpful_count from public.list_campus_reports() where id = :rep) = 6, '도움 됨 6개 집계');
select test.ok((select pinned and place = '학술정보관' from public.list_campus_reports() where id = :rep), '건물 제보는 핀이 뜸');
select set_config('request.jwt.claim.sub', :'X', false);
select test.ok((select count(*) from public.list_campus_reports()) = 0, '다른 학교 제보는 안 보임');
reset role;
select test.ok((select sum(amount) from app.bricks where ref_type = 'campus_report' and ref_id = :rep) = 10, '제보 1건 벽돌은 최대 10 (6표여도)');

-- ---------- 8. 신고 → 자동 블라인드 → 벽돌 회수 ----------
select total_bricks as a_before from app.profiles where user_id = :'A' \gset
set role authenticated;
select set_config('request.jwt.claim.sub', :'B', false); select public.report_content('campus_report', :rep, 'fake');
select set_config('request.jwt.claim.sub', :'B', false); select public.report_content('campus_report', :rep, 'fake');
select set_config('request.jwt.claim.sub', :'C', false); select public.report_content('campus_report', :rep, 'fake');
select set_config('request.jwt.claim.sub', :'D', false); select public.report_content('campus_report', :rep, 'fake');
select set_config('request.jwt.claim.sub', :'E', false); select public.report_content('campus_report', :rep, 'fake');
select test.ok((select count(*) from public.list_campus_reports() where id = :rep) = 1, '같은 사람 중복 신고는 1번으로 (4명 → 아직 보임)');
select set_config('request.jwt.claim.sub', :'F', false); select public.report_content('campus_report', :rep, 'fake');
select test.ok((select count(*) from public.list_campus_reports() where id = :rep) = 0, '서로 다른 5명 신고 → 자동 블라인드');
select set_config('request.jwt.claim.sub', :'X', false);
select test.throws(format('select public.report_content(%L, %s, %L)', 'post', :post_a, 'abuse'), 'not found', '다른 학교 글은 신고 불가');
reset role;
select test.ok((select total_bricks from app.profiles where user_id = :'A') = :a_before - 10, '블라인드된 제보의 벽돌 회수');

-- ---------- 9. 차단 ----------
set role authenticated;
select set_config('request.jwt.claim.sub', :'B', false);
select public.block_author('post', :post_a);
select test.ok(not exists (select 1 from public.list_posts(:free) where id = :post_a), '차단한 사람의 글이 목록에서 사라짐');
select test.ok((select count(*) from public.list_posts(:free)) > 0, '다른 사람 글은 그대로 보임');

-- ---------- 10. 제재 ----------
reset role;
insert into app.sanctions (user_id, kind, ends_at, reason) values (:'D', 'write_ban', now() + interval '7 days', '테스트');
set role authenticated;
select set_config('request.jwt.claim.sub', :'D', false);
select test.throws(format('select public.create_post(%s, %L, %L)', :free, 't', 'b'), 'suspended', '글쓰기 정지 중에는 글쓰기 불가');
select test.ok((select count(*) from public.list_posts(:free)) > 0, '정지 중에도 읽기는 가능');

-- ---------- 11. 질문 채택 ----------
select set_config('request.jwt.claim.sub', :'E', false);
select public.create_post(:qna, '중간고사 범위?', '아시는 분') as q \gset
select set_config('request.jwt.claim.sub', :'F', false);
select public.create_comment(:q, '3장까지예요') as ans \gset
select test.throws(format('select public.accept_answer(%s)', :ans), 'question author', '질문자가 아니면 채택 불가');
select set_config('request.jwt.claim.sub', :'E', false);
select public.accept_answer(:ans);
select test.throws(format('select public.accept_answer(%s)', :ans), 'already accepted', '채택은 한 번만');
reset role;
select test.ok(exists (select 1 from app.bricks where user_id = :'F' and action = 'accepted_answer' and amount = 25), '채택된 답변자 +25');

-- ---------- 12. 캠퍼스 집계 ----------
select app.refresh_campus();
select test.ok((select bricks from app.buildings where key = 'library') =
  (select sum(amount) from app.bricks where valid and building_id = (select id from app.buildings where key = 'library')), '학술정보관 벽돌 = 원장 합계');
select test.ok((select bricks from app.buildings where key = 'landmark') =
  floor((select sum(amount) from app.bricks where valid and school_id = 'sungkyul') * 0.1)
  + coalesce((select sum(amount) from app.bricks where valid and building_id = (select id from app.buildings where key = 'landmark')), 0),
  '재림관 = 학교 전체 벽돌의 10% (+ 직접 쌓인 벽돌)');
select test.ok((select builders from app.buildings where key = 'landmark') =
  (select count(distinct user_id) from app.bricks where school_id = 'sungkyul' and building_id is not null), '재림관 참여 인원 = 건물에 벽돌을 쌓은 사람 수');
select test.ok((select progress > 0 and completed_at is null from app.buildings where key = 'library'), '진행도 계산, 아직 미완공');

-- ---------- 13. 운영자 조회 감사 기록 ----------
update app.profiles set role = 'admin' where user_id = :'G';
select test.ok(app.moderator_lookup_author(:'G', 'post', :post_a, '신고 처리 #1') = :'A', '운영자는 사유와 함께 작성자 조회');
select test.throws(format($$select app.moderator_lookup_author(%L, 'post', %s, 'x')$$, :'B', :post_a), 'admin only', '운영자가 아니면 조회 불가');
select test.ok((select count(*) from app.audit_log where action = 'lookup_author') = 1, '조회 기록이 남음');
select test.throws('delete from app.audit_log', 'append-only', '감사 기록은 지울 수 없음');
select test.throws('update app.audit_log set reason = $$x$$', 'append-only', '감사 기록은 고칠 수 없음');

-- ---------- 14. 탈퇴 ----------
delete from auth.users where id = :'B';
set role authenticated;
select set_config('request.jwt.claim.sub', :'C', false);
select test.ok((select count(*) from public.list_comments(:post_a) where label = '탈퇴한 학생') = 2, '탈퇴하면 댓글은 "탈퇴한 학생"으로 남음');
reset role;
select test.ok(not exists (select 1 from app.profiles where user_id = :'B') and not exists (select 1 from app.school_verifications where user_id = :'B'),
  '탈퇴하면 프로필·인증 기록 삭제');

-- ---------- 15. 로그인 · 학교 인증 ----------
select test.ok(public.hook_before_user_created('{"user":{"email":"Kim@SungKyul.ac.kr"}}') = '{}'::jsonb, '가입 훅: 학교 메일(대소문자 무관) 허용');
select test.ok(public.hook_before_user_created('{"user":{"email":"kim@gmail.com"}}') -> 'error' ->> 'http_code' = '403', '가입 훅: 다른 메일 거절');
select test.ok(public.hook_before_user_created('{"user":{"email":"kim@evil.sungkyul.ac.kr.com"}}') ? 'error', '가입 훅: 비슷한 가짜 도메인 거절');
select test.ok(public.hook_before_user_created('{"user":{"email":"@sungkyul.ac.kr"}}') ? 'error', '가입 훅: 아이디 없는 메일 거절');
\set N '00000000-0000-0000-0000-000000000099'
insert into auth.users (id, email) values (:'N', 'new@sungkyul.ac.kr');
set role anon;
select test.ok((select count(*) from public.list_schools()) >= 1, '로그인 전에도 학교 목록은 보임');
select test.throws('select public.list_colleges()', 'permission denied', '로그인 전에는 학과 목록 불가');
select test.throws($$select public.svc_verify_school(null, 'a@sungkyul.ac.kr', repeat('a', 64), 1, 'x')$$, 'permission denied', 'anon은 인증 처리 함수 불가');
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub', :'N', false);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000099","email":"new@sungkyul.ac.kr"}', false);
select test.ok((select count(*) from public.list_colleges()) = 10, '인증 전 로그인 상태: 내 메일 학교의 학과 목록');
select test.ok((select former_name from public.list_colleges() where name = '컴퓨터AI공학과') = '컴퓨터공학과', '개편 후 학과에 개편 전 이름 표시');
select test.ok((public.my_profile() ->> 'verified')::boolean = false, '인증 전 my_profile: verified=false');
select test.throws($$select public.svc_verify_school(auth.uid(), 'new@sungkyul.ac.kr', repeat('a', 64), 1, 'x')$$, 'permission denied', '사용자는 인증 처리 함수를 직접 못 부름');
reset role;
select id as cs from app.colleges where name = '컴퓨터공학과' \gset
select id as other_college from app.colleges where school_id = 'other' \gset
select test.throws(format($$select public.svc_verify_school(%L, 'new@gmail.com', repeat('a', 64), %s, '새내기')$$, :'N', :cs), 'school_not_supported', '서버: 학교 메일 아니면 거절');
select test.throws(format($$select public.svc_verify_school(%L, 'new@sungkyul.ac.kr', repeat('a', 64), %s, '새내기')$$, :'N', :other_college), 'college_invalid', '서버: 다른 학교 학과 거절');
select test.throws(format($$select public.svc_verify_school(%L, 'new@sungkyul.ac.kr', repeat('a', 64), %s, '<script>')$$, :'N', :cs), 'nickname_invalid', '서버: 닉네임 형식 검사');
select test.throws(format($$select public.svc_verify_school(%L, 'new@sungkyul.ac.kr', repeat('a', 64), %s, 'user0a')$$, :'N', :cs), 'nickname_taken', '서버: 같은 학교 닉네임 중복 거절');
select test.throws(format($$select public.svc_verify_school(%L, 'new@sungkyul.ac.kr', %L, %s, '새내기')$$, :'N',
  encode(digest('00000000-0000-0000-0000-00000000000a', 'sha256'), 'hex'), :cs), 'email_already_used', '서버: 이미 다른 계정이 인증한 메일 거절');
select test.ok(public.svc_verify_school(:'N', 'new@sungkyul.ac.kr', repeat('b', 64), :cs, '새내기') ->> 'new_profile' = 'true', '서버: 인증 + 프로필 생성');
select test.ok(public.svc_verify_school(:'N', 'new@sungkyul.ac.kr', repeat('b', 64), null, null) ->> 'new_profile' = 'false', '서버: 재인증은 학과·닉네임 없이');
set role authenticated;
select test.ok((public.my_profile() ->> 'verified')::boolean and public.my_profile() ->> 'nickname' = '새내기', '인증 후 my_profile: verified=true');
select test.ok((select count(*) from public.list_boards()) > 0, '인증 후 게시판이 보임');
reset role;

\o
\echo 'ALL TESTS PASSED'
