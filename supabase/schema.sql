-- =====================================================================
-- 임용고시 학습 시스템 - Phase 1 스키마
-- Supabase SQL Editor에서 전체를 한 번에 실행하세요.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. 확장
-- ---------------------------------------------------------------------
create extension if not exists "uuid-ossp";
create extension if not exists pg_trgm;

-- ---------------------------------------------------------------------
-- 1. profiles
--    Supabase Auth 사용자가 생성되면 자동으로 row가 생성됩니다.
-- ---------------------------------------------------------------------
create table if not exists profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  email text,
  created_at timestamptz not null default now()
);

create or replace function handle_new_user()
returns trigger as $$
begin
  insert into public.profiles (id, email)
  values (new.id, new.email);
  return new;
end;
$$ language plpgsql security definer;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function handle_new_user();

-- ---------------------------------------------------------------------
-- 2. 전공수학: 과목 / 소주제
-- ---------------------------------------------------------------------
create table if not exists math_subjects (
  id uuid primary key default uuid_generate_v4(),
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null,
  order_index integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists math_topics (
  id uuid primary key default uuid_generate_v4(),
  subject_id uuid not null references math_subjects (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null,
  order_index integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_math_topics_subject on math_topics (subject_id);

-- ---------------------------------------------------------------------
-- 3. 전공수학: 문제 / 이미지 / 태그
-- ---------------------------------------------------------------------
create table if not exists math_problems (
  id uuid primary key default uuid_generate_v4(),
  topic_id uuid not null references math_topics (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  title text not null,
  source text,
  year integer,
  problem_number text,
  -- 문제/해설을 이미지 대신(또는 이미지와 함께) 텍스트로 직접 입력할 때 사용합니다.
  -- $...$ / $$...$$ 로 LaTeX 수식을 쓸 수 있습니다.
  content text,
  solution_content text,
  memo text,
  youtube_url text,
  is_favorite boolean not null default false,
  -- 연습/시험 출제 우선순위 계산용 캐시 컬럼 (Phase 3에서 사용)
  last_practiced_at timestamptz,
  -- progress_history는 이력을 절대 수정하지 않는 append-only 로그이므로,
  -- 목록 화면에서 상태별로 빠르게 표시/필터링하기 위한 캐시 컬럼입니다.
  -- 이해도를 변경할 때마다 progress_history insert와 함께 이 컬럼도 갱신됩니다.
  current_status text check (current_status in ('blank', 'unknown', 'partial', 'mastered')),
  -- 이해도를 선택(=문제를 풀었다고 기록)할 때마다 1씩 증가하는 캐시 컬럼입니다.
  solve_count integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- 이미 배포된 DB(Phase 1)에 Phase 2/4에서 추가된 컬럼을 반영하기 위한 안전한 마이그레이션.
-- 위 create table이 이미 실행되어 테이블이 존재하는 경우에도 이 문장들만 추가로 적용됩니다.
alter table math_problems add column if not exists current_status text
  check (current_status in ('blank', 'unknown', 'partial', 'mastered'));
alter table math_problems add column if not exists solve_count integer not null default 0;
alter table math_problems add column if not exists content text;
alter table math_problems add column if not exists solution_content text;

create index if not exists idx_math_problems_topic on math_problems (topic_id);
create index if not exists idx_math_problems_user on math_problems (user_id);
create index if not exists idx_math_problems_favorite on math_problems (user_id, is_favorite);
create index if not exists idx_math_problems_status on math_problems (user_id, current_status);
-- 연습 모드의 "오래 학습하지 않은 문제 우선" 출제 정렬용
create index if not exists idx_math_problems_last_practiced on math_problems (user_id, last_practiced_at);

-- 이해도 선택("문제 풀이") 시 solve_count를 원자적으로 증가시킵니다.
-- security definer가 아니므로 math_problems의 RLS(owner-only)가 그대로 적용됩니다.
create or replace function increment_solve_count(p_problem_id uuid)
returns integer as $$
declare
  new_count integer;
begin
  update math_problems
  set solve_count = solve_count + 1
  where id = p_problem_id
  returning solve_count into new_count;
  return new_count;
end;
$$ language plpgsql;

grant execute on function increment_solve_count(uuid) to authenticated;
create index if not exists idx_math_problems_title_trgm on math_problems using gin (title gin_trgm_ops);

create table if not exists problem_images (
  id uuid primary key default uuid_generate_v4(),
  problem_id uuid not null references math_problems (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  image_type text not null check (image_type in ('problem', 'solution')),
  storage_path text not null,
  order_index integer not null default 0,
  created_at timestamptz not null default now()
);

create index if not exists idx_problem_images_problem on problem_images (problem_id, image_type);

-- 문제 하나에 메모를 여러 개 추가로 남길 수 있게 하는 테이블입니다. math_problems.memo
-- (원래 메모) 는 그대로 두고, 여기에는 "메모 추가"로 만든 추가 메모들이 순서대로 쌓입니다.
create table if not exists problem_memos (
  id uuid primary key default uuid_generate_v4(),
  problem_id uuid not null references math_problems (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  content text not null,
  order_index integer not null default 0,
  created_at timestamptz not null default now()
);

create index if not exists idx_problem_memos_problem on problem_memos (problem_id, order_index);

create table if not exists tags (
  id uuid primary key default uuid_generate_v4(),
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null,
  created_at timestamptz not null default now(),
  unique (user_id, name)
);

create table if not exists problem_tags (
  problem_id uuid not null references math_problems (id) on delete cascade,
  tag_id uuid not null references tags (id) on delete cascade,
  primary key (problem_id, tag_id)
);

-- ---------------------------------------------------------------------
-- 4. 교육학 / 수학교육: 마인드맵
-- ---------------------------------------------------------------------
create table if not exists mindmap_topics (
  id uuid primary key default uuid_generate_v4(),
  user_id uuid not null references auth.users (id) on delete cascade,
  domain text not null check (domain in ('pedagogy', 'math_education')),
  name text not null,
  order_index integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_mindmap_topics_domain on mindmap_topics (user_id, domain);

create table if not exists mindmap_nodes (
  id uuid primary key default uuid_generate_v4(),
  topic_id uuid not null references mindmap_topics (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  domain text not null check (domain in ('pedagogy', 'math_education')),
  parent_node_id uuid references mindmap_nodes (id) on delete cascade,
  name text not null,
  description text,
  keywords text,
  memo text,
  order_index integer not null default 0,
  is_collapsed boolean not null default false,
  -- PC 캔버스형 마인드맵에서 노드를 자유 배치한 좌표. null이면 자동 배치합니다.
  position_x double precision,
  position_y double precision,
  -- 빈칸 퀴즈 모드에서 이 노드의 이름을 가려서 빈칸으로 표시할지 여부.
  is_blank boolean not null default false,
  last_practiced_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- 이미 배포된 DB에 Phase 4에서 추가된 컬럼을 반영하기 위한 안전한 마이그레이션.
alter table mindmap_nodes add column if not exists position_x double precision;
alter table mindmap_nodes add column if not exists position_y double precision;
alter table mindmap_nodes add column if not exists is_blank boolean not null default false;

create index if not exists idx_mindmap_nodes_topic on mindmap_nodes (topic_id);
create index if not exists idx_mindmap_nodes_parent on mindmap_nodes (parent_node_id);
create index if not exists idx_mindmap_nodes_domain on mindmap_nodes (user_id, domain);

create table if not exists concept_questions (
  id uuid primary key default uuid_generate_v4(),
  node_id uuid not null references mindmap_nodes (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  question text not null,
  answer text not null,
  memo text,
  order_index integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_concept_questions_node on concept_questions (node_id);

-- ---------------------------------------------------------------------
-- 4-1. 수학교육: 키워드 빵꾸노트 (책을 그대로 넘겨보는 형태 — 마인드맵과 별개)
--    주제(keyword_note_topics) 하나가 페이지 하나이고, 그 안에 개념
--    (keyword_note_concepts)들이 순서대로 나열됩니다.
--    book: 어느 빵꾸노트 책인지 ('kim' = 김민아, 'lee' = 이지윤). 탭이 책별로 나뉩니다.
-- ---------------------------------------------------------------------
create table if not exists keyword_note_topics (
  id uuid primary key default uuid_generate_v4(),
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null,
  book text not null default 'kim' check (book in ('kim', 'lee')),
  order_index integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_keyword_note_topics_book on keyword_note_topics (book, order_index);

create table if not exists keyword_note_concepts (
  id uuid primary key default uuid_generate_v4(),
  topic_id uuid not null references keyword_note_topics (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null,
  -- 빈칸 위치를 "___"로 표시한 원문. 예: "수학의 ___, ___을 이해하고 ..."
  question text not null,
  -- question에 나오는 "___" 순서대로 정답 단어/구를 담은 배열. 예: ["개념", "원리"]
  blanks jsonb not null default '[]'::jsonb,
  order_index integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_keyword_note_concepts_topic on keyword_note_concepts (topic_id);

-- ---------------------------------------------------------------------
-- 5. 이해도 이력 (전공수학 문제 + 교육학/수학교육 개념문제 공통)
-- ---------------------------------------------------------------------
create table if not exists progress_history (
  id uuid primary key default uuid_generate_v4(),
  user_id uuid not null references auth.users (id) on delete cascade,
  item_type text not null check (item_type in ('math_problem', 'concept_question')),
  item_id uuid not null,
  status text not null check (status in ('blank', 'unknown', 'partial', 'mastered')),
  created_at timestamptz not null default now()
);

create index if not exists idx_progress_history_item on progress_history (item_type, item_id, created_at desc);
create index if not exists idx_progress_history_user on progress_history (user_id, created_at desc);

-- ---------------------------------------------------------------------
-- 5-1. 전공수학 문제별 "계정 개인" 진행 상태 (이해도 / 즐겨찾기 / 풀이횟수 / 최근학습일)
--    math_problems(과목/단원/문제/이미지/태그)는 계정 간 공유 콘텐츠지만, 이 정보만은
--    계정마다 완전히 분리해서 관리합니다.
-- ---------------------------------------------------------------------
create table if not exists problem_progress (
  problem_id uuid not null references math_problems (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  is_favorite boolean not null default false,
  current_status text check (current_status in ('blank', 'unknown', 'partial', 'mastered')),
  solve_count integer not null default 0,
  last_practiced_at timestamptz,
  -- 오답노트: 시험 결과 화면에서 "틀림"으로 표시하면 true가 되고, 이유를 함께 저장합니다.
  is_wrong boolean not null default false,
  wrong_reason text,
  updated_at timestamptz not null default now(),
  primary key (problem_id, user_id)
);

-- 이미 배포된 DB에 오답노트 기능(is_wrong/wrong_reason)을 추가하기 위한 안전한 마이그레이션.
alter table problem_progress add column if not exists is_wrong boolean not null default false;
alter table problem_progress add column if not exists wrong_reason text;

create index if not exists idx_problem_progress_user_status on problem_progress (user_id, current_status);
create index if not exists idx_problem_progress_user_favorite on problem_progress (user_id, is_favorite);
create index if not exists idx_problem_progress_user_last_practiced on problem_progress (user_id, last_practiced_at);
create index if not exists idx_problem_progress_user_wrong on problem_progress (user_id, is_wrong);

-- 이해도 선택 시 solve_count를 원자적으로 증가시킵니다(행이 없으면 1로 새로 만듭니다).
create or replace function increment_problem_progress_solve_count(p_problem_id uuid)
returns integer as $$
declare
  new_count integer;
begin
  insert into problem_progress (problem_id, user_id, solve_count)
  values (p_problem_id, auth.uid(), 1)
  on conflict (problem_id, user_id)
  do update set solve_count = problem_progress.solve_count + 1
  returning solve_count into new_count;
  return new_count;
end;
$$ language plpgsql;

grant execute on function increment_problem_progress_solve_count(uuid) to authenticated;

-- 기존(관리자) 계정의 math_problems 캐시 컬럼 값을 problem_progress로 1회 이관합니다.
-- 이미 이관된 뒤 재실행해도 안전합니다(on conflict do nothing).
insert into problem_progress (problem_id, user_id, is_favorite, current_status, solve_count, last_practiced_at, updated_at)
select id, user_id, is_favorite, current_status, solve_count, last_practiced_at, now()
from math_problems
on conflict (problem_id, user_id) do nothing;

-- ---------------------------------------------------------------------
-- 6. 연습 / 시험 세션
-- ---------------------------------------------------------------------
create table if not exists study_sessions (
  id uuid primary key default uuid_generate_v4(),
  user_id uuid not null references auth.users (id) on delete cascade,
  domain text not null check (domain in ('math', 'pedagogy', 'math_education')),
  mode text not null check (mode in ('practice', 'exam')),
  filter_json jsonb,
  item_count integer not null default 0,
  time_limit_seconds integer,
  started_at timestamptz not null default now(),
  ended_at timestamptz
);

create index if not exists idx_study_sessions_user on study_sessions (user_id, started_at desc);

create table if not exists study_session_items (
  id uuid primary key default uuid_generate_v4(),
  session_id uuid not null references study_sessions (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  item_type text not null check (item_type in ('math_problem', 'concept_question')),
  item_id uuid not null,
  order_index integer not null default 0,
  self_rating text check (self_rating in ('blank', 'unknown', 'partial', 'mastered')),
  answered_at timestamptz
);

create index if not exists idx_study_session_items_session on study_session_items (session_id, order_index);

-- =====================================================================
-- Row Level Security
-- 두 계정(관리자 + 두 번째 계정)이 전공수학/교육학/수학교육 콘텐츠를 동일한 권한으로
-- 함께 쓰는 공유 작업공간입니다. 이메일 allowlist로 판별하므로(auth.jwt()의 email
-- 클레임) 계정을 나중에 만들어도 미리 적용해 둘 수 있습니다.
-- 단, 이해도/즐겨찾기/오답노트(problem_progress)와 이력/세션은 계정별로 완전히
-- 분리됩니다(본인 것만 읽고 쓸 수 있음).
-- =====================================================================

alter table profiles enable row level security;
alter table math_subjects enable row level security;
alter table math_topics enable row level security;
alter table math_problems enable row level security;
alter table problem_images enable row level security;
alter table problem_memos enable row level security;
alter table tags enable row level security;
alter table problem_tags enable row level security;
alter table problem_progress enable row level security;
alter table mindmap_topics enable row level security;
alter table mindmap_nodes enable row level security;
alter table concept_questions enable row level security;
alter table keyword_note_topics enable row level security;
alter table keyword_note_concepts enable row level security;
alter table progress_history enable row level security;
alter table study_sessions enable row level security;
alter table study_session_items enable row level security;

-- 공유 콘텐츠(과목/단원/문제/이미지/태그/마인드맵)에 접근 가능한 계정들을 한 곳에서
-- 관리합니다. 이메일이 바뀌거나 계정이 추가/제거되면 이 함수만 고치면 됩니다.
create or replace function is_shared_account()
returns boolean as $$
  select (auth.jwt() ->> 'email') in (
    'hs991219@naver.com',
    'ey2020202@gmail.com',
    'he9273@ajou.ac.kr',
    'kse0412@ajou.ac.kr'
  );
$$ language sql stable;

drop policy if exists "profiles_self" on profiles;
create policy "profiles_self" on profiles
  for all using (auth.uid() = id) with check (auth.uid() = id);

drop policy if exists "math_subjects_shared" on math_subjects;
create policy "math_subjects_shared" on math_subjects
  for all using (is_shared_account()) with check (is_shared_account());

drop policy if exists "math_topics_shared" on math_topics;
create policy "math_topics_shared" on math_topics
  for all using (is_shared_account()) with check (is_shared_account());

drop policy if exists "math_problems_shared" on math_problems;
create policy "math_problems_shared" on math_problems
  for all using (is_shared_account()) with check (is_shared_account());

drop policy if exists "problem_images_shared" on problem_images;
create policy "problem_images_shared" on problem_images
  for all using (is_shared_account()) with check (is_shared_account());

drop policy if exists "problem_memos_shared" on problem_memos;
create policy "problem_memos_shared" on problem_memos
  for all using (is_shared_account()) with check (is_shared_account());

drop policy if exists "tags_shared" on tags;
create policy "tags_shared" on tags
  for all using (is_shared_account()) with check (is_shared_account());

drop policy if exists "problem_tags_shared" on problem_tags;
create policy "problem_tags_shared" on problem_tags
  for all using (is_shared_account()) with check (is_shared_account());

drop policy if exists "mindmap_topics_shared" on mindmap_topics;
create policy "mindmap_topics_shared" on mindmap_topics
  for all using (is_shared_account()) with check (is_shared_account());

drop policy if exists "mindmap_nodes_shared" on mindmap_nodes;
create policy "mindmap_nodes_shared" on mindmap_nodes
  for all using (is_shared_account()) with check (is_shared_account());

drop policy if exists "concept_questions_shared" on concept_questions;
create policy "concept_questions_shared" on concept_questions
  for all using (is_shared_account()) with check (is_shared_account());

drop policy if exists "keyword_note_topics_shared" on keyword_note_topics;
create policy "keyword_note_topics_shared" on keyword_note_topics
  for all using (is_shared_account()) with check (is_shared_account());

drop policy if exists "keyword_note_concepts_shared" on keyword_note_concepts;
create policy "keyword_note_concepts_shared" on keyword_note_concepts
  for all using (is_shared_account()) with check (is_shared_account());

-- 이해도/즐겨찾기/오답노트는 계정별 소유 데이터라 owner-only 그대로 유지합니다.
drop policy if exists "problem_progress_owner" on problem_progress;
create policy "problem_progress_owner" on problem_progress
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

drop policy if exists "progress_history_owner" on progress_history;
create policy "progress_history_owner" on progress_history
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

drop policy if exists "study_sessions_owner" on study_sessions;
create policy "study_sessions_owner" on study_sessions
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

drop policy if exists "study_session_items_owner" on study_session_items;
create policy "study_session_items_owner" on study_session_items
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

-- =====================================================================
-- Storage: 문제/해설 이미지 버킷 (두 계정 모두 업로드/열람/삭제 가능)
-- =====================================================================

insert into storage.buckets (id, name, public)
values ('problem-images', 'problem-images', true)
on conflict (id) do nothing;

drop policy if exists "problem_images_storage_shared_select" on storage.objects;
create policy "problem_images_storage_shared_select" on storage.objects
  for select using (bucket_id = 'problem-images' and is_shared_account());

drop policy if exists "problem_images_storage_shared_insert" on storage.objects;
create policy "problem_images_storage_shared_insert" on storage.objects
  for insert with check (bucket_id = 'problem-images' and is_shared_account());

drop policy if exists "problem_images_storage_shared_update" on storage.objects;
create policy "problem_images_storage_shared_update" on storage.objects
  for update using (bucket_id = 'problem-images' and is_shared_account());

drop policy if exists "problem_images_storage_shared_delete" on storage.objects;
create policy "problem_images_storage_shared_delete" on storage.objects
  for delete using (bucket_id = 'problem-images' and is_shared_account());

-- =====================================================================
-- updated_at 자동 갱신 트리거
-- =====================================================================

create or replace function set_updated_at()
returns trigger as $$
begin
  new.updated_at = now();
  return new;
end;
$$ language plpgsql;

do $$
declare
  t text;
begin
  foreach t in array array[
    'math_subjects', 'math_topics', 'math_problems', 'problem_progress',
    'mindmap_topics', 'mindmap_nodes', 'concept_questions',
    'keyword_note_topics', 'keyword_note_concepts'
  ]
  loop
    execute format(
      'drop trigger if exists set_updated_at on %I; create trigger set_updated_at before update on %I for each row execute function set_updated_at();',
      t, t
    );
  end loop;
end $$;


-- Mathematics education past exams (apply after the existing schema).
create table if not exists public.past_exam_categories (
  id text primary key default gen_random_uuid()::text,
  parent_id text references public.past_exam_categories(id) on delete restrict,
  name text not null check (length(trim(name)) > 0),
  order_index integer not null default 0
);
create table if not exists public.past_exam_problems (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id),
  category_id text not null references public.past_exam_categories(id) on delete restrict,
  title text not null check (length(trim(title)) > 0),
  year integer check (year between 1900 and 2200),
  source text not null default '',
  problem_number text not null default '',
  content text not null default '',
  solution_content text not null default '',
  memo text not null default '',
  youtube_url text not null default '',
  problem_images text[] not null default '{}',
  solution_images text[] not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint past_exam_has_content check (length(trim(content)) > 0 or cardinality(problem_images) > 0)
);
create index if not exists past_exam_problems_category_idx on public.past_exam_problems(category_id);
alter table public.past_exam_categories enable row level security;
alter table public.past_exam_problems enable row level security;
drop policy if exists past_exam_categories_shared on public.past_exam_categories;
create policy past_exam_categories_shared on public.past_exam_categories
  for all using (public.is_shared_account()) with check (public.is_shared_account());
drop policy if exists past_exam_problems_shared on public.past_exam_problems;
create policy past_exam_problems_shared on public.past_exam_problems
  for all using (public.is_shared_account()) with check (public.is_shared_account());
drop trigger if exists set_updated_at on public.past_exam_problems;
create trigger set_updated_at before update on public.past_exam_problems
  for each row execute function public.set_updated_at();

insert into public.past_exam_categories (id, parent_id, name, order_index) values
  ('past-root-0', null, '수학교육학', 0),
  ('past-root-0-0', 'past-root-0', '설명적 이해', 0),
  ('past-root-0-0-0', 'past-root-0-0', '수학교육의 발달', 0),
  ('past-root-0-0-1', 'past-root-0-0', '수학교육의 목적', 1),
  ('past-root-0-1', 'past-root-0', '내용적 이해', 1),
  ('past-root-0-1-0', 'past-root-0-1', '절대주의', 0),
  ('past-root-0-1-1', 'past-root-0-1', '수학기초론', 1),
  ('past-root-0-1-2', 'past-root-0-1', '준경험주의', 2),
  ('past-root-0-1-3', 'past-root-0-1', '구성주의', 3),
  ('past-root-0-1-4', 'past-root-0-1', '문제의 구성요소', 4),
  ('past-root-0-1-5', 'past-root-0-1', '문제해결 전략(추론유형)', 5),
  ('past-root-0-1-6', 'past-root-0-1', '문제해결 전략(발견술)', 6),
  ('past-root-0-1-7', 'past-root-0-1', '문제해결 전략(해결 전략)', 7),
  ('past-root-0-1-8', 'past-root-0-1', '문제해결 과정', 8),
  ('past-root-0-1-9', 'past-root-0-1', '문제제기', 9),
  ('past-root-0-2', 'past-root-0', '교육적 이해', 2),
  ('past-root-0-2-0', 'past-root-0-2', '형태심리학', 0),
  ('past-root-0-2-1', 'past-root-0-2', '유의미 학습', 1),
  ('past-root-0-2-2', 'past-root-0-2', '연합주의 심리학', 2),
  ('past-root-0-2-3', 'past-root-0-2', '피아제', 3),
  ('past-root-0-2-4', 'past-root-0-2', '브루너', 4),
  ('past-root-0-2-5', 'past-root-0-2', '비고츠키', 5),
  ('past-root-0-2-6', 'past-root-0-2', '스켐프', 6),
  ('past-root-0-2-7', 'past-root-0-2', '딘즈', 7),
  ('past-root-0-2-8', 'past-root-0-2', '오수벨', 8),
  ('past-root-0-2-9', 'past-root-0-2', '가네', 9),
  ('past-root-0-2-10', 'past-root-0-2', '프로이덴탈', 10),
  ('past-root-0-2-11', 'past-root-0-2', '반힐레', 11),
  ('past-root-0-2-12', 'past-root-0-2', '쉐발라드', 12),
  ('past-root-0-2-13', 'past-root-0-2', '브루소', 13),
  ('past-root-0-2-14', 'past-root-0-2', '공학도구', 14),
  ('past-root-0-3', 'past-root-0', '평가', 3),
  ('past-root-0-3-0', 'past-root-0-3', '수학과 평가 동향', 0),
  ('past-root-0-3-1', 'past-root-0-3', '수학과 평가틀', 1),
  ('past-root-0-3-2', 'past-root-0-3', '서술형 평가', 2),
  ('past-root-0-3-3', 'past-root-0-3', '프로젝트 평가', 3),
  ('past-root-0-3-4', 'past-root-0-3', '포트폴리오 평가', 4),
  ('past-root-0-3-5', 'past-root-0-3', '관찰 및 면담 평가', 5),
  ('past-root-1', null, '수학교육과정과 교재연구', 1),
  ('past-root-1-0', 'past-root-1', '수와 연산', 0),
  ('past-root-1-1', 'past-root-1', '대수', 1),
  ('past-root-1-2', 'past-root-1', '함수', 2),
  ('past-root-1-3', 'past-root-1', '기하와 증명', 3),
  ('past-root-1-4', 'past-root-1', '미분과 적분', 4),
  ('past-root-1-5', 'past-root-1', '확률과 통계', 5)
on conflict (id) do nothing;


-- Keep existing math/concept sessions and allow past exam practice items.
begin;
alter table public.study_session_items
  drop constraint if exists study_session_items_item_type_check;
alter table public.study_session_items
  add constraint study_session_items_item_type_check
  check (item_type in ('math_problem', 'concept_question', 'past_exam_problem'));
commit;


-- Keywords for mathematics education problems. Keep existing source/link data.
alter table public.past_exam_problems
  add column if not exists keywords text[] not null default '{}';

-- Shared study accounts use one editable curriculum. The marker survives topic deletion.
alter table public.mindmap_nodes add column if not exists importance text
  check (importance in ('A', 'B', 'C', 'D 기출', 'D 미기출'));

create table if not exists public.math_mindmap_initialization (
  initialized boolean primary key check (initialized)
);
alter table public.math_mindmap_initialization enable row level security;
drop policy if exists math_mindmap_init_read on public.math_mindmap_initialization;
create policy math_mindmap_init_read on public.math_mindmap_initialization
  for select to authenticated using (public.is_shared_account());
drop policy if exists math_mindmap_init_insert on public.math_mindmap_initialization;
create policy math_mindmap_init_insert on public.math_mindmap_initialization
  for insert to authenticated with check (public.is_shared_account());

create or replace function public.ensure_math_mindmap()
returns void language plpgsql security invoker set search_path = '' as $$
declare
  entry jsonb;
  depth integer;
  topic uuid;
  parents uuid[];
  node uuid;
  item_order integer := 0;
  topic_order integer;
begin
  insert into public.math_mindmap_initialization values (true) on conflict do nothing;
  if not found then return; end if;

  select coalesce(max(order_index), -1) + 1 into topic_order
    from public.mindmap_topics where domain = 'math_education';
  -- Each entry gives its depth, title and optional importance, in outline order.
  for entry in select value from jsonb_array_elements($outline$[
    [0,"수학교육학"],
    [1,"설명적 이해"],
    [2,"수학교육의 발달","B"],
    [3,"수학교육의 발달","B"],
    [4,"근대화 운동"],
    [4,"현대화 운동"],
    [4,"기본으로 돌아가기 운동"],
    [4,"NCTM의 「학교수학을 위한 제안」"],
    [4,"1980년대 이후"],
    [3,"국내 교육과정의 변화"],
    [2,"수학교육의 목적","D 미기출"],
    [3,"수학교육의 목적","D 미기출"],
    [4,"정신도야성"],
    [4,"실용성"],
    [4,"문화적 가치 및 심미성"],
    [1,"내용적 이해"],
    [2,"수학교육의 관점"],
    [3,"절대주의","D 기출"],
    [4,"플라톤주의","D 기출"],
    [3,"수학기초론","C"],
    [4,"논리주의"],
    [4,"직관주의"],
    [4,"형식주의"],
    [3,"준경험주의(오류주의)","A"],
    [4,"라카토스의 증명과 반박"],
    [4,"전면적 반례와 국소적 반례"],
    [4,"괴물배제법·예외배제법·보조정리합체법"],
    [3,"구성주의"],
    [4,"조작적 구성주의","D 미기출"],
    [4,"급진적 구성주의","B"],
    [4,"사회적 구성주의","B"],
    [4,"구성주의 교수·학습 원리","D 미기출"],
    [3,"수학교육의 이데올로기"],
    [2,"문제해결 교육"],
    [3,"문제의 구성 요소","D 기출"],
    [4,"문제의 의미"],
    [4,"문제의 유형"],
    [4,"문제해결 행동 관련 요인(손펠드)"],
    [4,"지식의 분류(폴리아·쉐플러)"],
    [3,"문제해결 전략"],
    [4,"귀납과 유추","A"],
    [4,"수학적 발견술","A"],
    [5,"분석법과 종합법"],
    [5,"데카르트의 문제해결"],
    [4,"해결 전략"],
    [5,"크루릭·루드닉"],
    [5,"그리노"],
    [5,"문제해결 전략의 유형"],
    [3,"문제해결 과정"],
    [4,"폴리아의 문제해결 과정","A"],
    [4,"손펠드의 문제해결 과정"],
    [4,"버튼의 문제해결 과정"],
    [4,"수학적 모델링","A"],
    [3,"문제 제기","C"],
    [4,"문제 제기의 유형"],
    [5,"수용"],
    [5,"도전(What-if-not 전략)"],
    [5,"문제생성"],
    [5,"문제변형"],
    [5,"잘못된 문제 제기"],
    [1,"교육적 이해"],
    [2,"학습 심리"],
    [3,"형태심리학","C"],
    [4,"관계적 결정 원리"],
    [4,"통찰"],
    [4,"생산적 사고"],
    [3,"유의미 학습","D 미기출"],
    [4,"학습 내용의 구조와 관계 이해"],
    [4,"원리를 바탕으로 답을 재구성"],
    [3,"연합주의 심리학","D 기출"],
    [4,"효과의 법칙"],
    [4,"귀납적 설명"],
    [4,"추론적 사고"],
    [3,"피아제","B"],
    [4,"인지 발달 단계"],
    [4,"동화와 조절"],
    [4,"추상화의 종류"],
    [5,"경험적 추상화"],
    [5,"반영적 추상화","B"],
    [5,"의사경험적 추상화"],
    [3,"브루너","B"],
    [4,"지식의 구조"],
    [4,"EIS 이론","B"],
    [4,"발견학습"],
    [3,"비고츠키","A"],
    [4,"실제적 발달 수준"],
    [4,"잠재적 발달 수준"],
    [4,"근접발달영역"],
    [4,"비계"],
    [3,"스켐프","B"],
    [4,"스키마식 학습"],
    [4,"일차 개념과 이차 개념"],
    [4,"직관적 지능과 반영적 지능"],
    [4,"지휘 체계와 지능 모델"],
    [4,"도구적 이해"],
    [4,"관계적 이해","B"],
    [3,"딘즈","A"],
    [4,"수학 개념의 학습 과정"],
    [4,"수학 학습 원리"],
    [4,"개폐연속체"],
    [3,"오스벨","C"],
    [4,"유의미 수용학습 이론"],
    [4,"선행조직자"],
    [4,"수용학습과 발견학습"],
    [4,"기계적 학습과 유의미 학습"],
    [4,"유의미 수용학습의 교수·학습 전략"],
    [5,"학습의 종류"],
    [5,"교수·학습 전략"],
    [3,"가네","D 미기출"],
    [4,"학습 능력"],
    [4,"학습의 과정"],
    [4,"학습의 위계 요인"],
    [2,"교수·학습"],
    [3,"프로이덴탈","A"],
    [4,"수학화"],
    [5,"수학화 활동"],
    [5,"기성수학과 실행수학"],
    [5,"반교수학적 전도"],
    [5,"발전적 조작 가능성"],
    [4,"수학화 교수·학습 원리"],
    [5,"안내된 재발명"],
    [5,"반성적 사고"],
    [5,"조직화"],
    [4,"안내된 재발명 관련 내용"],
    [5,"역사발생적 원리"],
    [5,"형식불역의 원리"],
    [5,"사고 실험"],
    [5,"현실과 결부된 수학"],
    [5,"응용 가능성"],
    [4,"반성적 사고 관련 내용"],
    [5,"바닥 수준"],
    [5,"탐구 수준"],
    [3,"반 힐레","B"],
    [4,"기하 학습 수준 이론"],
    [4,"교수·학습 단계"],
    [3,"쉐발라드","B"],
    [4,"학문적 지식과 교수학적 지식"],
    [4,"가르칠 지식과 학습된 지식"],
    [4,"교수학적 변환"],
    [4,"지식의 파손성"],
    [3,"브루소","A"],
    [4,"개인화와 배경화"],
    [4,"극단적 교수현상"],
    [4,"인식론적 장애"],
    [3,"공학적 도구","D 기출"],
    [4,"공학적 도구 활용 방법과 의의"],
    [4,"컴퓨터를 이용한 교수·학습 양식"],
    [1,"평가"],
    [2,"평가 방향"],
    [3,"수학과 평가의 동향"],
    [4,"수학과 평가 원리와 방향"],
    [4,"과정 중심 평가"],
    [4,"수행 평가"],
    [2,"평가 방법"],
    [3,"수학과 평가 틀","D 기출"],
    [4,"평가 절차"],
    [4,"평가 요소"],
    [3,"서술형 평가","B"],
    [4,"서술형 평가의 유의사항"],
    [4,"분석적 점수화 방법과 총체적 점수화 방법"],
    [3,"프로젝트 평가"],
    [4,"개방형 문제와 열린 반응"],
    [4,"프로젝트 개발 시 유의사항"],
    [3,"포트폴리오 평가","C"],
    [4,"해결 과정의 기록"],
    [4,"반성적 자기평가 결과"],
    [4,"포트폴리오의 목적과 구성 요소"],
    [3,"관찰 및 면담 평가","D 기출"],
    [4,"공식적 면담과 비공식적 면담"],
    [4,"일화 기록법·체크리스트·평정척도법"],
    [0,"수학교육과정과 교재연구"],
    [1,"수와 연산"],
    [2,"수 개념의 발생","D 기출"],
    [3,"수 개념의 발생에 관한 관점"],
    [4,"경험론"],
    [4,"관념론"],
    [4,"통합론"],
    [3,"듀이의 산술 지도 과정"],
    [3,"수 개념의 조작적 구성"],
    [4,"피아제의 관점"],
    [2,"정수"],
    [3,"음수 개념의 발생"],
    [4,"음수의 역사적 발생 과정","C"],
    [3,"음수 지도 모델","B"],
    [4,"직관적 모델"],
    [4,"형식적 모델"],
    [4,"역사발생적 원리에 따른 음수 지도"],
    [2,"유리수","D 기출"],
    [3,"유리수의 정의"],
    [4,"내포적 정의"],
    [4,"외연적 정의"],
    [2,"무리수"],
    [3,"무리수 개념 지도의 어려움"],
    [3,"무리수 개념의 도입"],
    [3,"공학적 도구의 활용"],
    [2,"자연수와 집합론"],
    [3,"집합론"],
    [4,"기수 개념"],
    [4,"서수 개념"],
    [4,"피아제의 관점"],
    [3,"집합과 무한"],
    [4,"가무한과 실무한"],
    [1,"대수"],
    [2,"대수의 발달","B"],
    [3,"대수의 역사적 발달"],
    [4,"대수의 의미 변화"],
    [4,"대수의 발달 단계"],
    [3,"구조적 대수로의 발달"],
    [4,"절차적 관점"],
    [4,"구조적 관점"],
    [3,"대수적 원리"],
    [4,"대수적 원리"],
    [4,"산술대수와 기호대수"],
    [2,"변수 개념의 이해","B"],
    [3,"변수에 대한 관점"],
    [4,"피셔"],
    [4,"프로이덴탈"],
    [3,"변수 개념의 본질"],
    [3,"변수의 다면성(역할)과 대수 학습"],
    [2,"변수 개념과 인지 장애"],
    [3,"변수에 대한 오개념의 유형"],
    [2,"대수 학습 전략"],
    [2,"교과서의 이해: 대수"],
    [3,"문자식 지도","C"],
    [4,"특수화와 일반화의 지도","C"],
    [4,"문자식의 구성","D 미기출"],
    [4,"문자식 지도 수업의 이해"],
    [4,"대수적 원리 적용"],
    [3,"수학 교수·학습 이론 적용"],
    [4,"딘즈의 수학적 다양성의 원리"],
    [4,"브루너의 EIS 이론"],
    [4,"폴리아의 문제해결론"],
    [3,"공학적 도구의 활용"],
    [1,"함수"],
    [2,"함수의 발달","C"],
    [3,"함수의 역사적 발달"],
    [2,"함수의 특징과 지도","B"],
    [3,"함수의 특징"],
    [3,"프로이덴탈"],
    [4,"구조주의적 함수 지도"],
    [3,"크라벤담","B"],
    [3,"잔비에르"],
    [4,"번역활동","C"],
    [2,"함수 학습의 인식론적 장애","C"],
    [3,"비너의 개념 이미지","C"],
    [3,"함수의 인식론적 장애 요인","C"],
    [2,"교과서의 이해: 함수"],
    [3,"함수 개념 지도","B"],
    [4,"종속 관점"],
    [4,"대응 관점"],
    [3,"함수의 유형","C"],
    [3,"공학적 도구의 활용"],
    [1,"기하와 증명"],
    [2,"기하학의 역사적 발달"],
    [3,"유클리드 『원론』의 증명 방법"],
    [2,"추론과 증명 방법"],
    [3,"종합적 방법과 분석적 방법"],
    [4,"파푸스의 분석법"],
    [3,"연역적 추론과 귀납적 추론"],
    [3,"유클리드 『원론』의 교수학적 변환"],
    [2,"기하학의 종류"],
    [2,"기하와 증명의 교수·학습"],
    [3,"기하 개념 체계의 종류","D 미기출"],
    [3,"개념 체계와 관련된 장애의 요인"],
    [3,"반 힐레의 기하 학습 수준"],
    [3,"프로이덴탈의 기하 교수·학습론"],
    [3,"수리철학 관점에서의 증명의 의미"],
    [2,"교과서의 이해: 기하와 증명"],
    [3,"증명 학습의 어려움을 일으키는 요인"],
    [3,"증명 교수·학습 개선 방안"],
    [3,"공학적 도구의 활용"],
    [1,"미분과 적분"],
    [2,"미적분의 역사적 발달","D 기출"],
    [3,"미적분의 발달 과정"],
    [2,"미적분의 지도 이론"],
    [3,"비너의 개념 이미지"],
    [4,"극한·연속과 관련된 오개념"],
    [3,"APOS 이론","B"],
    [3,"스파드(Sfard)의 개념 형성 과정","B"],
    [3,"역사발생적 원리"],
    [4,"현대적 역사발생적 원리"],
    [4,"역사발생적 원리의 의의"],
    [4,"퇴플리츠의 발생적 접근"],
    [4,"미적분학 지도의 어려움"],
    [2,"교과서의 이해: 미분과 적분"],
    [3,"수열 지도"],
    [3,"무한 개념","C"],
    [3,"미적분학의 기본 정리"],
    [3,"자연로그의 밑 e","D 미기출"],
    [2,"교수·학습 개선","D 기출"],
    [3,"수열의 극한"],
    [4,"극한의 정의 비교"],
    [3,"미분"],
    [3,"접선 개념 지도"],
    [2,"공학적 도구의 활용"],
    [1,"확률과 통계"],
    [2,"확률과 통계의 발달","D 기출"],
    [2,"확률과 통계의 교수·학습","C"],
    [3,"확률적 판단의 전략"],
    [3,"확률 교육에서 직관의 역할"],
    [3,"패러독스와 확률 교육"],
    [3,"확률적 사고 수준"],
    [4,"존스의 확률적 사고 수준"],
    [4,"쇼네시의 확률적 사고"],
    [3,"조건부 확률과 오개념"],
    [3,"탐색적 자료 분석","B"],
    [4,"투키의 탐색적 자료 분석","B"],
    [4,"통계적 문제해결"],
    [3,"통계적 소양 교육"],
    [4,"갈(Gal)의 통계적 소양"],
    [3,"비형식적 통계적 추리 교육"],
    [3,"데이터 기반 확률 교육"],
    [3,"데이터 기반 통계 교육"],
    [3,"통계적 사고 과정"],
    [4,"무어의 통계적 사고 과정"],
    [4,"와일드와 판쿠크(Wild & Pfannkuch)의 통계적 사고"],
    [3,"현실 맥락과 통계 교육"],
    [4,"프로이덴탈"],
    [4,"베커"],
    [2,"교과서의 이해: 확률과 통계"],
    [3,"확률과 통계 개념 지도"],
    [4,"통계의 유용성 인식"],
    [4,"확률 개념 지도"],
    [4,"정규분포 지도"],
    [3,"확률과 통계 수업의 이해"],
    [4,"극단적 교수현상"],
    [4,"대상 수준과 메타 수준의 학습"],
    [5,"메타 수준의 학습","D 미기출"],
    [4,"대표값 관련 과제 변형"],
    [2,"공학적 도구의 활용"]
  ]$outline$::jsonb) with ordinality order by ordinality
  loop
    depth := (entry->>0)::integer;
    if depth = 0 then
      insert into public.mindmap_topics(user_id, domain, name, order_index)
        values (auth.uid(), 'math_education', entry->>1, topic_order) returning id into topic;
      topic_order := topic_order + 1;
      parents := array[]::uuid[];
    else
      insert into public.mindmap_nodes(user_id, domain, topic_id, parent_node_id, name,
                                      importance, description, order_index, is_collapsed)
        values (auth.uid(), 'math_education', topic, parents[depth - 1], entry->>1, entry->>2,
          case when entry->>1 = '확률과 통계의 교수·학습' then '중요도 목록에 C(빈출), D(기출), D(미기출)로 함께 기재된 항목입니다.' end,
          item_order, depth > 1)
        returning id into node;
      parents[depth] := node;
      item_order := item_order + 1;
    end if;
  end loop;
end;
$$;
revoke all on function public.ensure_math_mindmap() from public, anon;
grant execute on function public.ensure_math_mindmap() to authenticated;
