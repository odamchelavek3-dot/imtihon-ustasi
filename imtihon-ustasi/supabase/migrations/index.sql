-- =====================================================================
-- IMTIHON USTASI — Subjects, Topics, Tests, Questions Bank & Theme Pref
-- Idempotent migration (safe to re-run without creating duplicates).
-- =====================================================================

-- 0. Persist user theme preference ('light' | 'dark') on profiles
alter table if exists public.profiles
  add column if not exists theme text not null default 'light'
  check (theme in ('light', 'dark'));

-- 1. Subjects (unique slug + unique name prevents duplicates at DB level)
create table if not exists public.subjects (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9-]+$'),
  name text not null unique check (char_length(trim(name)) >= 2 and char_length(name) <= 80),
  description text not null default '',
  icon text not null default 'menu_book',
  image_url text,
  wiki_title text,
  wikidata_qid text,
  sort_order int not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- 2. Topics per subject (unique per subject_id + slug)
create table if not exists public.topics (
  id uuid primary key default gen_random_uuid(),
  subject_id uuid not null references public.subjects (id) on delete cascade,
  slug text not null check (slug ~ '^[a-z0-9-]+$'),
  name text not null check (char_length(trim(name)) >= 2 and char_length(name) <= 120),
  description text not null default '',
  sort_order int not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (subject_id, slug)
);

-- 3. Tests / Exam variants per subject (optionally scoped to a topic)
create table if not exists public.tests (
  id uuid primary key default gen_random_uuid(),
  subject_id uuid not null references public.subjects (id) on delete cascade,
  topic_id uuid references public.topics (id) on delete set null,
  slug text not null unique check (slug ~ '^[a-z0-9-]+$'),
  title text not null check (char_length(trim(title)) >= 2 and char_length(title) <= 160),
  difficulty text not null default 'O‘rta' check (difficulty in ('Oson', 'O‘rta', 'Qiyin')),
  question_count int not null default 45 check (question_count > 0 and question_count <= 200),
  duration_minutes int not null default 90 check (duration_minutes > 0 and duration_minutes <= 300),
  is_published boolean not null default true,
  created_at timestamptz not null default now()
);

-- 4. Questions bank per subject / topic / test (NO correct_index here!)
create table if not exists public.questions (
  id uuid primary key default gen_random_uuid(),
  subject_id uuid not null references public.subjects (id) on delete cascade,
  topic_id uuid references public.topics (id) on delete set null,
  test_id uuid references public.tests (id) on delete set null,
  question_text text not null check (char_length(trim(question_text)) >= 5),
  options jsonb not null check (jsonb_typeof(options) = 'array' and jsonb_array_length(options) = 4),
  difficulty text not null default 'O‘rta' check (difficulty in ('Oson', 'O‘rta', 'Qiyin')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (subject_id, question_text)
);

-- 5. Correct answers isolated in private schema (never exposed via Data API)
create schema if not exists private;
create table if not exists private.question_answers (
  question_id uuid primary key references public.questions (id) on delete cascade,
  correct_index int not null check (correct_index >= 0 and correct_index <= 3),
  explanation text not null default ''
);

-- Indexes for FK lookups
create index if not exists idx_topics_subject_id on public.topics (subject_id, sort_order);
create index if not exists idx_tests_subject_id on public.tests (subject_id, is_published);
create index if not exists idx_tests_topic_id on public.tests (topic_id);
create index if not exists idx_questions_subject_id on public.questions (subject_id);
create index if not exists idx_questions_topic_id on public.questions (topic_id);
create index if not exists idx_questions_test_id on public.questions (test_id);

-- updated_at trigger on subjects
drop trigger if exists trg_subjects_updated_at on public.subjects;
create trigger trg_subjects_updated_at
  before update on public.subjects
  for each row execute function private.set_updated_at();

-- Enable RLS on all exposed tables
alter table public.subjects enable row level security;
alter table public.topics enable row level security;
alter table public.tests enable row level security;
alter table public.questions enable row level security;
alter table private.question_answers enable row level security;

-- Least-privilege grants
revoke all on public.subjects from anon, authenticated;
revoke all on public.topics from anon, authenticated;
revoke all on public.tests from anon, authenticated;
revoke all on public.questions from anon, authenticated;
revoke all on private.question_answers from public, anon, authenticated;

grant select on public.subjects to anon, authenticated;
grant select on public.topics to anon, authenticated;
grant select on public.tests to anon, authenticated;
grant select on public.questions to authenticated;

grant insert, update, delete on public.subjects to authenticated;
grant insert, update, delete on public.topics to authenticated;
grant insert, update, delete on public.tests to authenticated;
grant insert, update, delete on public.questions to authenticated;

-- RLS policies: Subjects
drop policy if exists "subjects_public_read" on public.subjects;
create policy "subjects_public_read"
  on public.subjects for select
  to anon, authenticated
  using (is_active = true or (select private.is_admin()));

drop policy if exists "subjects_admin_write" on public.subjects;
create policy "subjects_admin_write"
  on public.subjects for all
  to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));

-- RLS policies: Topics
drop policy if exists "topics_public_read" on public.topics;
create policy "topics_public_read"
  on public.topics for select
  to anon, authenticated
  using (is_active = true or (select private.is_admin()));

drop policy if exists "topics_admin_write" on public.topics;
create policy "topics_admin_write"
  on public.topics for all
  to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));

-- RLS policies: Tests
drop policy if exists "tests_public_read" on public.tests;
create policy "tests_public_read"
  on public.tests for select
  to anon, authenticated
  using (is_published = true or (select private.is_admin()));

drop policy if exists "tests_admin_write" on public.tests;
create policy "tests_admin_write"
  on public.tests for all
  to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));

-- RLS policies: Questions (authenticated read only; correct answers stay in private schema)
drop policy if exists "questions_auth_read" on public.questions;
create policy "questions_auth_read"
  on public.questions for select
  to authenticated
  using (is_active = true or (select private.is_admin()));

drop policy if exists "questions_admin_write" on public.questions;
create policy "questions_admin_write"
  on public.questions for all
  to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));

-- =====================================================================
-- IDEMPOTENT SEED: 6 Subjects (zero duplicates via ON CONFLICT (slug))
-- =====================================================================
insert into public.subjects (slug, name, description, icon, image_url, wiki_title, wikidata_qid, sort_order, is_active)
values
  ('matematika', 'Matematika', 'Algebra, geometriya, funksiyalar va ehtimollar nazariyasi.', 'calculate', 'images/image_5.png', 'Matematika', 'Q395', 1, true),
  ('biologiya',  'Biologiya',  'Sitologiya, genetika, odam anatomiyasi va ekologiya.', 'biotech', 'images/image_2.png', 'Biologiya', 'Q420', 2, true),
  ('ona-tili',   'Ona tili',   'Fonetika, morfologiya, sintaksis va matn tahlili.', 'menu_book', 'images/image_3.png', 'Ona_tili', 'Q9264', 3, true),
  ('kimyo',      'Kimyo',      'Umumiy, noorganik va organik kimyo, kimyoviy reaksiyalar.', 'science', null, 'Kimyo', 'Q2329', 4, true),
  ('tarix',      'Tarix',      'O‘zbekiston tarixi, jahon tarixi, sanalar va tarixiy jarayonlar.', 'history_edu', null, 'Tarix', 'Q309', 5, true),
  ('huquq',      'Huquq',      'Konstitutsiya, fuqarolik, ma’muriy va jinoyat huquqi asoslari.', 'gavel', null, 'Huquq', 'Q7748', 6, true)
on conflict (slug) do update set
  name = excluded.name,
  description = excluded.description,
  icon = excluded.icon,
  image_url = excluded.image_url,
  wiki_title = excluded.wiki_title,
  wikidata_qid = excluded.wikidata_qid,
  sort_order = excluded.sort_order,
  is_active = excluded.is_active;

-- =====================================================================
-- IDEMPOTENT SEED: Topics per subject (4 core topics each = 24 topics)
-- =====================================================================
insert into public.topics (subject_id, slug, name, description, sort_order)
select s.id, t.slug, t.name, t.description, t.sort_order
from (values
  ('matematika', 'algebra',         'Algebra va sonlar',              'Tenglamalar, tengsizliklar va progressiyalar.', 1),
  ('matematika', 'funksiyalar',     'Funksiyalar va analiz',          'Hosila, integral va logarifmlar.', 2),
  ('matematika', 'geometriya',      'Geometriya va stereometriya',    'Yuzalar, hajmlar va burchaklar.', 3),
  ('matematika', 'ehtimollik',      'Kombinatorika va ehtimollik',    'Faktorial, kombinatsiya va tasodifiy hodisalar.', 4),
  ('biologiya',  'sitologiya',      'Sitologiya va hujayra',          'Organoidlar, metabolizm va hujayra bo‘linishi.', 1),
  ('biologiya',  'genetika',        'Genetika va molekulyar biologiya','DNK, RNK, irsiyat va o‘zgaruvchanlik.', 2),
  ('biologiya',  'anatomiya',       'Odam anatomiyasi va fiziologiya','A’zolar sistemalari va gormonlar.', 3),
  ('biologiya',  'ekologiya',       'Botanika, zoologiya va ekologiya','O‘simliklar, hayvonot olami va biosfera.', 4),
  ('ona-tili',   'fonetika',        'Fonetika va imlo',               'Unli-undosh tovushlar va orfografiya.', 1),
  ('ona-tili',   'leksikologiya',   'Leksikologiya va frazeologiya',  'Sinonim, antonim, omonim va iboralar.', 2),
  ('ona-tili',   'morfologiya',     'Morfologiya',                    'So‘z turkumlari, kelishiklar va qo‘shimchalar.', 3),
  ('ona-tili',   'sintaksis',       'Sintaksis va punktuatsiya',      'Gap bo‘laklari, gap turlari va tinish belgilari.', 4),
  ('kimyo',      'atom-davriy',     'Atom tuzilishi va davriy qonun', 'Elementlar, elektron qobiqlar va bog‘lanishlar.', 1),
  ('kimyo',      'noorganik',       'Noorganik birikmalar',           'Oksidlar, asoslar, kislotalar va tuzlar.', 2),
  ('kimyo',      'eritmalar',       'Eritmalar va reaksiyalar',       'pH, elektrolitlar, oksidlanish-qaytarilish.', 3),
  ('kimyo',      'organik',         'Organik kimyo asoslari',         'Uglevodorodlar, spirtlar, kislotalar va polimerlar.', 4),
  ('tarix',      'qadimgi-dunyo',   'Qadimgi dunyo va ilk davlatlar', 'Baqtriya, Sug‘diyona, Xorazm va qadimgi sivilizatsiyalar.', 1),
  ('tarix',      'orta-asrlar',     'O‘rta asrlar va Temuriylar',     'Buyuk ipak yo‘li, Amir Temur va Temuriylar davri.', 2),
  ('tarix',      'yangi-tarix',     'Xonliklar va yangi davr',        'Buxoro, Xiva, Qo‘qon xonliklari va jahon tarixi.', 3),
  ('tarix',      'eng-yangi',       'Mustaqillik va eng yangi tarix', 'XX asr voqealari va O‘zbekiston mustaqilligi.', 4),
  ('huquq',      'konstitutsiya',   'Konstitutsiya va davlat tuzumi', 'Asosiy qonun, fuqarolar huquq va burchlari.', 1),
  ('huquq',      'fuqarolik',       'Fuqarolik va mehnat huquqi',     'Shartnomalar, mulk huquqi va mehnat munosabatlari.', 2),
  ('huquq',      'mamuriy-jinoyat', 'Ma’muriy va jinoyat huquqi',     'Huquqbuzarlik, javobgarlik va jazo tizimi.', 3),
  ('huquq',      'xalqaro-oilaviy', 'Oila va xalqaro huquq asoslari', 'Oila kodeksi, BMT va inson huquqlari.', 4)
) as t(subject_slug, slug, name, description, sort_order)
join public.subjects s on s.slug = t.subject_slug
on conflict (subject_id, slug) do update set
  name = excluded.name,
  description = excluded.description,
  sort_order = excluded.sort_order;

-- =====================================================================
-- IDEMPOTENT SEED: Default 45-question / 90-minute tests per subject
-- =====================================================================
insert into public.tests (subject_id, slug, title, difficulty, question_count, duration_minutes, is_published)
select s.id, t.slug, t.title, t.difficulty, 45, 90, true
from (values
  ('matematika', 'matematika-milliy-sertifikat-1', 'Milliy sertifikat — Matematika', 'Qiyin'),
  ('biologiya',  'biologiya-milliy-sertifikat-1',  'Milliy sertifikat — Biologiya',  'O‘rta'),
  ('ona-tili',   'ona-tili-milliy-sertifikat-1',   'Milliy sertifikat — Ona tili',   'Oson'),
  ('kimyo',      'kimyo-milliy-sertifikat-1',      'Milliy sertifikat — Kimyo',      'Qiyin'),
  ('tarix',      'tarix-milliy-sertifikat-1',      'Milliy sertifikat — Tarix',      'O‘rta'),
  ('huquq',      'huquq-milliy-sertifikat-1',      'Milliy sertifikat — Huquq',      'O‘rta')
) as t(subject_slug, slug, title, difficulty)
join public.subjects s on s.slug = t.subject_slug
on conflict (slug) do update set
  title = excluded.title,
  difficulty = excluded.difficulty,
  question_count = excluded.question_count,
  duration_minutes = excluded.duration_minutes,
  is_published = excluded.is_published;
