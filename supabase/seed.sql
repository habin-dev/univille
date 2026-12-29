-- 성결대 파일럿 기본 데이터 (개발·테스트용)
-- ⚠️ student_count 5000은 임시값이다. 대학알리미 재학생 수로 바꾼 뒤 건물 필요량을 다시 계산한다 (docs/13 §7).

insert into app.schools (id, name, email_domains, student_count, colors) values
  ('sungkyul', '성결대학교', '{sungkyul.ac.kr}', 5000, '{"primary":"#1D2C50","secondary":"#ADDEF8"}');

insert into app.animal_types (key, name, category) values
  ('sheep', '양', '인문'), ('fox', '여우', '사회'), ('squirrel', '다람쥐', '경영'), ('raccoon', '너구리', 'IT'),
  ('beaver', '비버', '공학'), ('dove', '비둘기', '신학'), ('cat', '고양이', '예술'), ('penguin', '펭귄', '교육'),
  ('cheetah', '치타', '체육');

insert into app.college_groups (school_id, name) values
  ('sungkyul', 'IT 계열'), ('sungkyul', '공학 계열'), ('sungkyul', '경영 계열'), ('sungkyul', '유아교육과'), ('sungkyul', '체육교육과');

insert into app.colleges (school_id, name, animal_key, group_id)
select 'sungkyul', c.name, c.animal, g.id from (values
  ('컴퓨터공학과', 'raccoon', 'IT 계열'), ('정보통신공학과', 'raccoon', 'IT 계열'), ('미디어소프트웨어학과', 'raccoon', 'IT 계열'),
  ('산업경영공학과', 'beaver', '공학 계열'), ('도시디자인정보공학과', 'beaver', '공학 계열'),
  ('경영학과', 'squirrel', '경영 계열'), ('관광학과', 'squirrel', '경영 계열'),
  ('유아교육과', 'penguin', '유아교육과'), ('체육교육과', 'cheetah', '체육교육과')
) c(name, animal, grp) join app.college_groups g on g.school_id = 'sungkyul' and g.name = c.grp;

-- 개편 후 이름 → 개편 전 학과 (가입할 때 둘 다 고를 수 있게)
insert into app.colleges (school_id, name, alias_of, animal_key, group_id)
select 'sungkyul', '컴퓨터AI공학과', c.id, c.animal_key, c.group_id from app.colleges c where c.name = '컴퓨터공학과';

-- 건물: 필요 벽돌 = 1인당 × 재학생, 필요 인원 = 비율 × 재학생 (docs/04 §4)
insert into app.buildings (school_id, key, role, name, size, required_bricks, required_builders)
select 'sungkyul', b.key, b.role, b.name, b.size,
       s.student_count * case b.size when 'small' then 3 when 'medium' then 6 when 'large' then 10 else 15 end,
       ceil(s.student_count * case b.size when 'small' then 0.02 when 'medium' then 0.04 when 'large' then 0.06 else 0.20 end)
from (values
  ('library', 'library', '학술정보관', 'large'), ('sungkyul', 'lecture', '성결관', 'medium'),
  ('jungsaeng', 'lecture', '중생관', 'medium'), ('youngam', 'lecture', '영암관', 'medium'),
  ('ginyeom', 'lecture', '기념관', 'medium'), ('cafeteria', 'cafeteria', '학생식당', 'medium'),
  ('hall', 'hall', '학생회관', 'medium'), ('cafe', 'counsel', '고민 카페', 'small'),
  ('landmark', 'landmark', '재림관', 'landmark')
) b(key, role, name, size) cross join app.schools s where s.id = 'sungkyul';

insert into app.dept_houses (college_group_id, required_bricks, required_builders)
select g.id, 15 * 100, 30 from app.college_groups g;   -- ⚠️ 학과 인원(임시 100명) 기준, 실제 인원으로 교체

insert into app.boards (school_id, key, name, kind, building_id, anon_policy)
select 'sungkyul', b.key, b.name, b.kind, (select id from app.buildings where school_id = 'sungkyul' and key = b.building), b.policy
from (values
  ('free', '자유게시판', 'free', 'hall', 'anon_default'),
  ('info', '정보게시판', 'info', 'library', 'anon_default'),
  ('worry', '고민 게시판', 'worry', 'cafe', 'always_anon'),
  ('qna', '질문 & 답변', 'qna', 'sungkyul', 'anon_default'),
  ('market', '장터', 'market', 'landmark', 'nickname')
) b(key, name, kind, building, policy);

insert into app.boards (school_id, key, name, kind, college_group_id, building_id, anon_policy)
select 'sungkyul', 'college-' || g.id, g.name || ' 게시판', 'college', g.id,
       (select id from app.buildings where school_id = 'sungkyul' and key = 'sungkyul'), 'anon_default'
from app.college_groups g where g.school_id = 'sungkyul';

insert into app.courses (school_id, term, code, section, name, professor, schedule, building_id)
select 'sungkyul', '2026-2', c.code, '01', c.name, c.prof, c.sched::jsonb, (select id from app.buildings where key = c.building)
from (values
  ('CS201', '자료구조', '김교수', '[{"day":"mon","start":"09:00","end":"10:15","room":"성301"}]', 'sungkyul'),
  ('CS305', '운영체제', '이교수', '[{"day":"tue","start":"13:30","end":"14:45","room":"성405"}]', 'sungkyul'),
  ('GE101', '대학영어', '박교수', '[{"day":"wed","start":"10:30","end":"11:45","room":"영201"}]', 'youngam')
) c(code, name, prof, sched, building);
