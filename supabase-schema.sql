-- EduPulse / AcademyFlow — Supabase (PostgreSQL) schema with Row Level Security
-- Run this whole file once in: Supabase Dashboard > SQL Editor > New query.

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------- tables
create table public.academies (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,
  code        text not null unique check (code = upper(code) and code ~ '^[A-Z0-9]{2,8}$'),
  city        text,
  created_at  timestamptz not null default now()
);

-- Which logged-in (Supabase Auth) users may manage which academy.
create table public.academy_staff (
  user_id     uuid not null references auth.users(id) on delete cascade,
  academy_id  uuid not null references public.academies(id) on delete cascade,
  role        text not null default 'admin' check (role in ('admin','staff')),
  primary key (user_id, academy_id)
);

create table public.students (
  id               uuid primary key default gen_random_uuid(),
  academy_id       uuid not null references public.academies(id) on delete cascade,
  roll_no          text not null check (roll_no ~ '^(00[1-9]|0[1-5][0-9]|060)$'),   -- 001 to 060 within a class
  full_name        text not null,
  father_name      text not null,
  class_name       text not null check (class_name in ('Nursery','KG','KG1','Class 1','Class 2','Class 3','Class 4','Class 5','Class 6','Class 7','Class 8','Class 9','Class 10')),
  section          text not null,
  parent_whatsapp  text not null,
  monthly_fee      integer not null check (monthly_fee >= 0),
  fee_status       text not null default 'unpaid' check (fee_status in ('paid','unpaid')),
  paid_at          timestamptz,
  created_at       timestamptz not null default now(),
  unique (academy_id, class_name, roll_no),
  unique (id, academy_id)                      -- lets child tables prove same-academy ownership
);

create table public.results (
  id          uuid primary key default gen_random_uuid(),
  academy_id  uuid not null,
  student_id  uuid not null,
  subject     text not null,
  exam_title  text not null,
  obtained    numeric not null check (obtained >= 0),
  total       numeric not null check (total > 0),
  exam_date   date not null,
  created_at  timestamptz not null default now(),
  check (obtained <= total),
  foreign key (student_id, academy_id) references public.students(id, academy_id) on delete cascade
);

create table public.assignments (
  id          uuid primary key default gen_random_uuid(),
  academy_id  uuid not null references public.academies(id) on delete cascade,
  class_name  text not null,
  section     text not null,
  type        text not null check (type in ('Homework','Quiz','Viva','Project')),
  title       text not null,
  description text not null,
  due_date    date not null,
  created_at  timestamptz not null default now()
);

create index on public.students (academy_id);
create index on public.results (student_id);
create index on public.assignments (academy_id, class_name, section);

-- ---------------------------------------------------------------- RLS
create or replace function public.is_academy_staff(a uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.academy_staff s where s.user_id = auth.uid() and s.academy_id = a);
$$;

alter table public.academies     enable row level security;
alter table public.academy_staff enable row level security;
alter table public.students      enable row level security;
alter table public.results       enable row level security;
alter table public.assignments   enable row level security;

-- Anonymous visitors get NO direct table access except the academy list (name/code/city only).
revoke all on public.students, public.results, public.assignments, public.academy_staff from anon;

create policy "anyone can list academies"  on public.academies for select to anon, authenticated using (true);
create policy "staff update own academy"   on public.academies for update to authenticated
  using (public.is_academy_staff(id)) with check (public.is_academy_staff(id));
create policy "staff see own membership"   on public.academy_staff for select to authenticated using (user_id = auth.uid());

create policy "staff manage students"      on public.students    for all to authenticated
  using (public.is_academy_staff(academy_id)) with check (public.is_academy_staff(academy_id));
create policy "staff manage results"       on public.results     for all to authenticated
  using (public.is_academy_staff(academy_id)) with check (public.is_academy_staff(academy_id));
create policy "staff manage assignments"   on public.assignments for all to authenticated
  using (public.is_academy_staff(academy_id)) with check (public.is_academy_staff(academy_id));

-- ---------------------------------------------------------------- RPCs
-- Registering a new academy: signed-in user creates it and becomes its admin.
create or replace function public.create_academy(p_name text, p_code text, p_city text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  insert into public.academies (name, code, city) values (trim(p_name), upper(trim(p_code)), p_city) returning id into v_id;
  insert into public.academy_staff (user_id, academy_id, role) values (auth.uid(), v_id, 'admin');
  return v_id;
end $$;
grant execute on function public.create_academy(text, text, text) to authenticated;

-- Read-only public portal: returns ONLY what a parent should see (no phone number, no fee amount).
create or replace function public.get_student_portal(p_academy_code text, p_class_name text, p_roll_no text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare a public.academies%rowtype; s public.students%rowtype;
begin
  select * into a from public.academies where code = upper(trim(p_academy_code));
  if not found then return null; end if;
  select * into s from public.students
    where academy_id = a.id and class_name = p_class_name and roll_no = lpad(regexp_replace(p_roll_no, '\D', '', 'g'), 3, '0');
  if not found then return null; end if;
  return jsonb_build_object(
    'academy',  jsonb_build_object('name', a.name, 'code', a.code),
    'student',  jsonb_build_object('roll_no', s.roll_no, 'full_name', s.full_name, 'father_name', s.father_name,
                                   'class_name', s.class_name, 'section', s.section, 'fee_status', s.fee_status),
    'results',  coalesce((select jsonb_agg(jsonb_build_object('subject', r.subject, 'exam_title', r.exam_title,
                            'obtained', r.obtained, 'total', r.total, 'exam_date', r.exam_date) order by r.exam_date desc)
                          from public.results r where r.student_id = s.id), '[]'::jsonb),
    'assignments', coalesce((select jsonb_agg(jsonb_build_object('type', x.type, 'title', x.title,
                            'description', x.description, 'due_date', x.due_date) order by x.due_date)
                          from public.assignments x
                          where x.academy_id = a.id and x.class_name = s.class_name and x.section = s.section), '[]'::jsonb)
  );
end $$;
grant execute on function public.get_student_portal(text, text, text) to anon, authenticated;
