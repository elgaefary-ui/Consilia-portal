-- =====================================================================
-- Workroom — Supabase backend
-- Schema, roles & permissions (RLS), sign-up linking, realtime.
--
-- Storage model: each record is a row with an `id`, a `data` jsonb
-- document (exactly what the frontend reads and writes) and typed,
-- indexed columns generated from it for relations and security checks.
-- This keeps custom fields, task pages and whiteboard items flexible
-- while every permission is enforced in Postgres.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Helpers
-- ---------------------------------------------------------------------

-- Deep merge used by partial updates: objects merge key by key,
-- anything else (arrays, strings, numbers, null) is replaced.
create or replace function public.wr_jsonb_merge(a jsonb, b jsonb)
returns jsonb
language plpgsql
immutable
as $$
declare
  k text;
  result jsonb;
begin
  if a is null or jsonb_typeof(a) <> 'object' or b is null or jsonb_typeof(b) <> 'object' then
    return b;
  end if;
  result := a;
  for k in select jsonb_object_keys(b) loop
    if jsonb_typeof(result -> k) = 'object' and jsonb_typeof(b -> k) = 'object' then
      result := jsonb_set(result, array[k], public.wr_jsonb_merge(result -> k, b -> k));
    else
      result := jsonb_set(result, array[k], b -> k);
    end if;
  end loop;
  return result;
end;
$$;

create or replace function public.wr_touch()
returns trigger
language plpgsql
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- ---------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------

-- Mirror of auth users that members can see (name / email / colour).
create table public.profiles (
  id         uuid primary key references auth.users (id) on delete cascade,
  email      text not null,
  name       text not null default '',
  color      text not null default '#2F6FEB',
  created_at timestamptz not null default now()
);

-- Team members and their role. data: {name,email,title,team,color,role,uid,spaces[],createdAt}
create table public.members (
  id         text primary key,
  data       jsonb not null default '{}'::jsonb,
  uid        text generated always as (data ->> 'uid') stored,
  email      text generated always as (lower(data ->> 'email')) stored,
  role       text generated always as (data ->> 'role') stored,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index members_uid_key on public.members (uid) where uid is not null and uid <> '';
create index members_email_idx on public.members (email);

-- People who signed up but are not on the team yet. id = auth user id.
create table public.requests (
  id         text primary key,
  data       jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.spaces (
  id         text primary key,
  data       jsonb not null default '{}'::jsonb,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.projects (
  id         text primary key,
  data       jsonb not null default '{}'::jsonb,
  space_id   text generated always as (data ->> 'spaceId') stored,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index projects_space_idx on public.projects (space_id);

-- Tasks hold their rich page (blocks), custom field values, subtasks
-- (parentId), assignees, time logs and running timers inside data.
create table public.tasks (
  id         text primary key,
  data       jsonb not null default '{}'::jsonb,
  project_id text generated always as (data ->> 'projectId') stored,
  parent_id  text generated always as (data ->> 'parentId') stored,
  status     text generated always as (data ->> 'status') stored,
  due        text generated always as (data ->> 'due') stored,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index tasks_project_idx on public.tasks (project_id);
create index tasks_parent_idx on public.tasks (parent_id);
create index tasks_assignees_idx on public.tasks using gin ((data -> 'assignees'));

create table public.comments (
  task_id    text not null references public.tasks (id) on delete cascade,
  id         text not null,
  data       jsonb not null default '{}'::jsonb,
  author     text generated always as (data ->> 'uid') stored,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (task_id, id)
);

-- Activity log (append-only).
create table public.activity (
  id         text primary key,
  data       jsonb not null default '{}'::jsonb,
  task_id    text generated always as (data ->> 'taskId') stored,
  project_id text generated always as (data ->> 'projectId') stored,
  actor      text generated always as (data ->> 'uid') stored,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index activity_task_idx on public.activity (task_id);
create index activity_created_idx on public.activity (created_at desc);

create table public.workflows (
  id         text primary key,
  data       jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.fields (
  id         text primary key,
  data       jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Wiki / docs pages (block content in data.blocks, nesting via parentId).
create table public.pages (
  id         text primary key,
  data       jsonb not null default '{}'::jsonb,
  parent_id  text generated always as (data ->> 'parentId') stored,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.boards (
  id         text primary key,
  data       jsonb not null default '{}'::jsonb,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Whiteboard items: stickies, shapes, text, connectors, pen strokes, frames.
create table public.board_items (
  board_id   text not null references public.boards (id) on delete cascade,
  id         text not null,
  data       jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (board_id, id)
);

do $$
declare t text;
begin
  foreach t in array array['members','requests','spaces','projects','tasks','comments','activity',
                           'workflows','fields','pages','boards','board_items'] loop
    execute format('create trigger %I before update on public.%I for each row execute function public.wr_touch()',
                   t || '_touch', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 2. Roles & permissions
-- ---------------------------------------------------------------------

-- The signed-in user's member row (null when not on the team).
create or replace function public.wr_me()
returns public.members
language sql
stable
security definer
set search_path = public
as $$
  select m.* from public.members m
  where m.uid = auth.uid()::text
  limit 1
$$;

-- admin | manager | member | client | none
create or replace function public.wr_role()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select case when m.role in ('admin','manager','member','client') then m.role else 'none' end
       from public.members m where m.uid = auth.uid()::text limit 1),
    'none')
$$;

-- Same permission table as the frontend (PERMS).
create or replace function public.wr_perms(r text)
returns text[]
language sql
immutable
as $$
  select case r
    when 'admin'   then array['members','settings','project','task.create','task.edit','task.delete','comment','time','wiki.edit','wiki.delete','board.edit']
    when 'manager' then array['settings','project','task.create','task.edit','task.delete','comment','time','wiki.edit','wiki.delete','board.edit']
    when 'member'  then array['task.create','task.edit','comment','time','wiki.edit','board.edit']
    when 'client'  then array['comment']
    else array[]::text[]
  end
$$;

create or replace function public.wr_can(p text)
returns boolean
language sql
stable
as $$
  select p = any (public.wr_perms(public.wr_role()))
$$;

create or replace function public.wr_is_member()
returns boolean
language sql
stable
as $$
  select public.wr_role() <> 'none'
$$;

-- Clients only see the spaces listed on their member card (all when empty).
create or replace function public.wr_can_see_space(sid text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select case
    when public.wr_role() = 'none' then false
    when public.wr_role() <> 'client' then true
    else (
      select coalesce(jsonb_array_length(m.data -> 'spaces'), 0) = 0
             or (m.data -> 'spaces') ? sid
      from public.members m where m.uid = auth.uid()::text limit 1
    )
  end
$$;

create or replace function public.wr_can_see_project(pid text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select case
    when public.wr_role() = 'none' then false
    when public.wr_role() <> 'client' then true
    else coalesce((select public.wr_can_see_space(p.space_id) from public.projects p where p.id = pid), false)
  end
$$;

create or replace function public.wr_can_see_task(tid text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select case
    when public.wr_role() = 'none' then false
    when public.wr_role() <> 'client' then true
    else coalesce((select public.wr_can_see_project(t.project_id) from public.tasks t where t.id = tid), false)
  end
$$;

-- ---------------------------------------------------------------------
-- 3. Row level security
-- ---------------------------------------------------------------------

alter table public.profiles    enable row level security;
alter table public.members     enable row level security;
alter table public.requests    enable row level security;
alter table public.spaces      enable row level security;
alter table public.projects    enable row level security;
alter table public.tasks       enable row level security;
alter table public.comments    enable row level security;
alter table public.activity    enable row level security;
alter table public.workflows   enable row level security;
alter table public.fields      enable row level security;
alter table public.pages       enable row level security;
alter table public.boards      enable row level security;
alter table public.board_items enable row level security;

-- profiles
create policy profiles_read on public.profiles for select to authenticated
  using (id = auth.uid() or public.wr_is_member());
create policy profiles_update_own on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

-- members: everyone on the team can see the team, only admins change it
create policy members_read on public.members for select to authenticated
  using (public.wr_is_member() or uid = auth.uid()::text);
create policy members_insert on public.members for insert to authenticated
  with check (public.wr_can('members'));
create policy members_update on public.members for update to authenticated
  using (public.wr_can('members')) with check (public.wr_can('members'));
create policy members_delete on public.members for delete to authenticated
  using (public.wr_can('members'));

-- requests: each person sees and edits only their own; admins see all
create policy requests_read on public.requests for select to authenticated
  using (id = auth.uid()::text or public.wr_can('members'));
create policy requests_insert on public.requests for insert to authenticated
  with check (id = auth.uid()::text and public.wr_role() = 'none');
create policy requests_update on public.requests for update to authenticated
  using (id = auth.uid()::text and public.wr_role() = 'none')
  with check (id = auth.uid()::text);
create policy requests_delete on public.requests for delete to authenticated
  using (id = auth.uid()::text or public.wr_can('members'));

-- spaces & projects
create policy spaces_read on public.spaces for select to authenticated
  using (public.wr_can_see_space(id));
create policy spaces_write on public.spaces for all to authenticated
  using (public.wr_can('project')) with check (public.wr_can('project'));

create policy projects_read on public.projects for select to authenticated
  using (public.wr_can_see_space(space_id));
create policy projects_write on public.projects for all to authenticated
  using (public.wr_can('project')) with check (public.wr_can('project'));

-- tasks
create policy tasks_read on public.tasks for select to authenticated
  using (public.wr_can_see_project(project_id));
create policy tasks_insert on public.tasks for insert to authenticated
  with check (public.wr_can('task.create'));
create policy tasks_update on public.tasks for update to authenticated
  using (public.wr_can('task.edit')) with check (public.wr_can('task.edit'));
create policy tasks_delete on public.tasks for delete to authenticated
  using (public.wr_can('task.delete'));

-- comments: anyone with "comment" who can see the task; authors edit their own
create policy comments_read on public.comments for select to authenticated
  using (public.wr_can_see_task(task_id));
create policy comments_insert on public.comments for insert to authenticated
  with check (public.wr_can('comment') and public.wr_can_see_task(task_id) and author = auth.uid()::text);
create policy comments_update on public.comments for update to authenticated
  using (author = auth.uid()::text) with check (author = auth.uid()::text);
create policy comments_delete on public.comments for delete to authenticated
  using (author = auth.uid()::text or public.wr_can('task.delete'));

-- activity: append-only, written as yourself
create policy activity_read on public.activity for select to authenticated
  using (public.wr_is_member() and (task_id is null or public.wr_can_see_task(task_id)));
create policy activity_insert on public.activity for insert to authenticated
  with check (public.wr_is_member() and actor = auth.uid()::text);
create policy activity_delete on public.activity for delete to authenticated
  using (public.wr_can('members'));

-- workflows & custom fields
create policy workflows_read on public.workflows for select to authenticated
  using (public.wr_is_member());
create policy workflows_write on public.workflows for all to authenticated
  using (public.wr_can('settings')) with check (public.wr_can('settings'));

create policy fields_read on public.fields for select to authenticated
  using (public.wr_is_member());
create policy fields_write on public.fields for all to authenticated
  using (public.wr_can('settings')) with check (public.wr_can('settings'));

-- wiki pages
create policy pages_read on public.pages for select to authenticated
  using (public.wr_is_member());
create policy pages_insert on public.pages for insert to authenticated
  with check (public.wr_can('wiki.edit'));
create policy pages_update on public.pages for update to authenticated
  using (public.wr_can('wiki.edit')) with check (public.wr_can('wiki.edit'));
create policy pages_delete on public.pages for delete to authenticated
  using (public.wr_can('wiki.delete'));

-- whiteboards
create policy boards_read on public.boards for select to authenticated
  using (public.wr_is_member());
create policy boards_write on public.boards for all to authenticated
  using (public.wr_can('board.edit')) with check (public.wr_can('board.edit'));

create policy board_items_read on public.board_items for select to authenticated
  using (public.wr_is_member());
create policy board_items_write on public.board_items for all to authenticated
  using (public.wr_can('board.edit')) with check (public.wr_can('board.edit'));

-- No anonymous access anywhere.
revoke all on all tables in schema public from anon;
grant select, insert, update, delete on all tables in schema public to authenticated;

-- ---------------------------------------------------------------------
-- 4. Partial update RPC (deep merge, RLS still applies)
-- ---------------------------------------------------------------------
create or replace function public.wr_patch(p_table text, p_id text, p_patch jsonb, p_parent text default null)
returns void
language plpgsql
security invoker
set search_path = public
as $$
declare n int;
begin
  if p_table not in ('members','requests','spaces','projects','tasks','comments','activity',
                     'workflows','fields','pages','boards','board_items') then
    raise exception 'unknown table %', p_table using errcode = '22023';
  end if;
  if jsonb_typeof(p_patch) <> 'object' then
    raise exception 'patch must be an object' using errcode = '22023';
  end if;
  if p_table = 'comments' then
    update public.comments set data = public.wr_jsonb_merge(data, p_patch) where task_id = p_parent and id = p_id;
  elsif p_table = 'board_items' then
    update public.board_items set data = public.wr_jsonb_merge(data, p_patch) where board_id = p_parent and id = p_id;
  else
    execute format('update public.%I set data = public.wr_jsonb_merge(data, $1) where id = $2', p_table)
      using p_patch, p_id;
  end if;
  get diagnostics n = row_count;
  if n = 0 then
    raise exception 'not found or not allowed' using errcode = 'P0002';
  end if;
end;
$$;
revoke all on function public.wr_patch(text, text, jsonb, text) from public, anon;
grant execute on function public.wr_patch(text, text, jsonb, text) to authenticated;

-- ---------------------------------------------------------------------
-- 5. Sign-up: profile, link to invited member, first admin, request
-- ---------------------------------------------------------------------
create or replace function public.wr_on_auth_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name  text := coalesce(nullif(new.raw_user_meta_data ->> 'name', ''), split_part(new.email, '@', 1));
  v_email text := lower(new.email);
  v_mid   text;
begin
  insert into public.profiles (id, email, name)
  values (new.id, v_email, v_name)
  on conflict (id) do update set email = excluded.email;

  -- 1) an admin already added this email to the team → link it
  select id into v_mid from public.members
   where email = v_email and (uid is null or uid = '')
   order by created_at limit 1;
  if v_mid is not null then
    update public.members set data = data || jsonb_build_object('uid', new.id::text) where id = v_mid;
    return new;
  end if;

  -- 2) nobody is admin yet → the first account owns the workspace
  if not exists (select 1 from public.members where role = 'admin' and uid is not null and uid <> '') then
    insert into public.members (id, data, created_by)
    values ('mb-' || replace(new.id::text, '-', ''),
            jsonb_build_object('name', v_name, 'email', v_email, 'role', 'admin', 'uid', new.id::text,
                               'title', '', 'team', '', 'spaces', '[]'::jsonb, 'color', '#C2410C',
                               'createdAt', (extract(epoch from now()) * 1000)::bigint),
            new.id);
    return new;
  end if;

  -- 3) everyone else waits for an admin
  insert into public.requests (id, data)
  values (new.id::text, jsonb_build_object('name', v_name, 'email', v_email,
                                           'at', (extract(epoch from now()) * 1000)::bigint))
  on conflict (id) do nothing;
  return new;
end;
$$;

create trigger wr_on_auth_user
  after insert on auth.users
  for each row execute function public.wr_on_auth_user();

-- When an admin adds/edits a member with an email that already has an
-- account, link it and clear that person's pending request.
create or replace function public.wr_link_member()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare v_uid uuid;
begin
  if (new.data ->> 'uid') is null or (new.data ->> 'uid') = '' then
    if new.data ->> 'email' is not null then
      select id into v_uid from auth.users where lower(email) = lower(new.data ->> 'email') limit 1;
      if v_uid is not null and not exists (select 1 from public.members where uid = v_uid::text and id <> new.id) then
        new.data := new.data || jsonb_build_object('uid', v_uid::text);
      end if;
    end if;
  end if;
  if (new.data ->> 'uid') is not null and (new.data ->> 'uid') <> '' then
    delete from public.requests where id = new.data ->> 'uid';
  end if;
  return new;
end;
$$;

create trigger wr_link_member
  before insert or update of data on public.members
  for each row execute function public.wr_link_member();

-- Keep the profile name in sync when a user changes it in auth metadata.
create or replace function public.wr_on_auth_user_update()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.profiles
     set email = lower(new.email),
         name  = coalesce(nullif(new.raw_user_meta_data ->> 'name', ''), name)
   where id = new.id;
  return new;
end;
$$;

create trigger wr_on_auth_user_update
  after update of email, raw_user_meta_data on auth.users
  for each row execute function public.wr_on_auth_user_update();

-- ---------------------------------------------------------------------
-- 6. Realtime
-- ---------------------------------------------------------------------
-- Deletes must carry the full row so clients can drop it from view.
do $$
declare t text;
begin
  foreach t in array array['members','requests','spaces','projects','tasks','comments','activity',
                           'workflows','fields','pages','boards','board_items'] loop
    execute format('alter table public.%I replica identity full', t);
    execute format('alter publication supabase_realtime add table public.%I', t);
  end loop;
end $$;
