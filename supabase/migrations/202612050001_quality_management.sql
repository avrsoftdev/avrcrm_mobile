create or replace function public.quality_current_tenant()
returns text
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select coalesce(
    to_jsonb(profile)->>'tenant_id',
    to_jsonb(profile)->>'company_id'
  )
  from public.profiles as profile
  where profile.id = auth.uid()
  limit 1
$$;

revoke all on function public.quality_current_tenant() from public;
grant execute on function public.quality_current_tenant() to authenticated;

create or replace function public.quality_user_in_current_tenant(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.profiles as profile
    where profile.id = p_user_id
      and coalesce(
        to_jsonb(profile)->>'tenant_id',
        to_jsonb(profile)->>'company_id'
      ) = public.quality_current_tenant()
  )
$$;

revoke all on function public.quality_user_in_current_tenant(uuid) from public;
grant execute on function public.quality_user_in_current_tenant(uuid) to authenticated;

create or replace function public.quality_is_tenant_admin()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.profiles as profile
    where profile.id = auth.uid()
      and coalesce(to_jsonb(profile)->>'role', to_jsonb(profile)->>'app_role')
          in ('tenant_admin', 'super_admin', 'admin')
      and coalesce(
        to_jsonb(profile)->>'tenant_id',
        to_jsonb(profile)->>'company_id'
      ) = public.quality_current_tenant()
  )
$$;

revoke all on function public.quality_is_tenant_admin() from public;
grant execute on function public.quality_is_tenant_admin() to authenticated;

create table if not exists public.quality_issues (
  id uuid primary key default gen_random_uuid(),
  tenant_id text not null,
  title text not null,
  description text not null default '',
  status text not null default 'New',
  priority text not null default 'Medium'
    check (priority in ('Low', 'Medium', 'High', 'Critical')),
  assigned_to text,
  assignee_id uuid references auth.users(id) on delete set null,
  customer_id text,
  customer_name text,
  project_name text,
  related_record text,
  due_date date,
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  resolved_at timestamptz,
  deleted_at timestamptz
);

create table if not exists public.quality_issue_comments (
  id uuid primary key default gen_random_uuid(),
  tenant_id text not null,
  issue_id uuid not null references public.quality_issues(id) on delete cascade,
  comment text not null,
  created_by uuid not null references auth.users(id) on delete cascade,
  created_by_name text not null default '',
  created_at timestamptz not null default now()
);

create table if not exists public.quality_statuses (
  tenant_id text not null,
  record_type text not null
    check (record_type in ('issue', 'inspection', 'action')),
  status text not null,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  primary key (tenant_id, record_type, status)
);

create table if not exists public.quality_inspections (
  id uuid primary key default gen_random_uuid(),
  tenant_id text not null,
  title text not null,
  inspection_type text not null default 'Inspection',
  status text not null default 'Planned',
  assigned_to text,
  assignee_id uuid references auth.users(id) on delete set null,
  customer_name text,
  project_name text,
  scheduled_date date,
  notes text not null default '',
  checklist jsonb not null default '[]'::jsonb
    check (jsonb_typeof(checklist) = 'array'),
  photo_paths text[] not null default '{}',
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create table if not exists public.quality_actions (
  id uuid primary key default gen_random_uuid(),
  tenant_id text not null,
  title text not null,
  description text not null default '',
  action_type text not null default 'Corrective'
    check (action_type in ('Corrective', 'Preventive')),
  status text not null default 'Open',
  priority text not null default 'Medium'
    check (priority in ('Low', 'Medium', 'High', 'Critical')),
  owner text,
  owner_id uuid references auth.users(id) on delete set null,
  due_date date,
  issue_id uuid references public.quality_issues(id) on delete set null,
  inspection_id uuid references public.quality_inspections(id) on delete set null,
  customer_name text,
  project_name text,
  related_record text,
  completion_notes text not null default '',
  verified_by uuid references auth.users(id) on delete set null,
  verified_at timestamptz,
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  constraint quality_action_has_source
    check (issue_id is not null or inspection_id is not null),
  constraint quality_verified_action_has_verification
    check (
      status <> 'Verified'
      or (verified_by is not null and verified_at is not null)
    )
);

create table if not exists public.quality_notifications (
  id uuid primary key default gen_random_uuid(),
  tenant_id text not null,
  recipient_id uuid not null references auth.users(id) on delete cascade,
  sender_id uuid references auth.users(id) on delete set null,
  event_type text not null,
  title text not null,
  message text not null,
  record_type text not null,
  record_id uuid not null,
  created_at timestamptz not null default now(),
  read_at timestamptz
);

revoke all on public.quality_issues from anon, authenticated;
revoke all on public.quality_issue_comments from anon, authenticated;
revoke all on public.quality_statuses from anon, authenticated;
revoke all on public.quality_inspections from anon, authenticated;
revoke all on public.quality_actions from anon, authenticated;
revoke all on public.quality_notifications from anon, authenticated;
grant select, insert, update, delete on public.quality_issues to authenticated;
grant select, insert, delete on public.quality_issue_comments to authenticated;
grant select, insert, update, delete on public.quality_statuses to authenticated;
grant select, insert, update, delete on public.quality_inspections to authenticated;
grant select, insert, update, delete on public.quality_actions to authenticated;
grant select on public.quality_notifications to authenticated;
grant update (read_at) on public.quality_notifications to authenticated;

create index if not exists quality_issues_tenant_created_idx
  on public.quality_issues (tenant_id, created_at desc)
  where deleted_at is null;
create index if not exists quality_issues_tenant_due_idx
  on public.quality_issues (tenant_id, due_date)
  where deleted_at is null and status <> 'Resolved';
create index if not exists quality_inspections_tenant_date_idx
  on public.quality_inspections (tenant_id, scheduled_date)
  where deleted_at is null;
create index if not exists quality_actions_tenant_due_idx
  on public.quality_actions (tenant_id, due_date)
  where deleted_at is null;
create index if not exists quality_comments_issue_created_idx
  on public.quality_issue_comments (tenant_id, issue_id, created_at);
create index if not exists quality_notifications_recipient_idx
  on public.quality_notifications (recipient_id, created_at desc);

alter table public.quality_issues enable row level security;
alter table public.quality_issue_comments enable row level security;
alter table public.quality_statuses enable row level security;
alter table public.quality_inspections enable row level security;
alter table public.quality_actions enable row level security;
alter table public.quality_notifications enable row level security;

drop policy if exists quality_issues_tenant_access on public.quality_issues;
create policy quality_issues_tenant_access on public.quality_issues
  for all to authenticated
  using (tenant_id = public.quality_current_tenant())
  with check (
    tenant_id = public.quality_current_tenant()
    and (assignee_id is null or public.quality_user_in_current_tenant(assignee_id))
  );

drop policy if exists quality_comments_tenant_read on public.quality_issue_comments;
create policy quality_comments_tenant_read on public.quality_issue_comments
  for select to authenticated
  using (
    tenant_id = public.quality_current_tenant()
    and exists (
      select 1 from public.quality_issues issue
      where issue.id = quality_issue_comments.issue_id
        and issue.tenant_id = quality_issue_comments.tenant_id
    )
  );
drop policy if exists quality_comments_tenant_insert on public.quality_issue_comments;
create policy quality_comments_tenant_insert on public.quality_issue_comments
  for insert to authenticated
  with check (
    tenant_id = public.quality_current_tenant()
    and created_by = auth.uid()
    and exists (
      select 1 from public.quality_issues issue
      where issue.id = quality_issue_comments.issue_id
        and issue.tenant_id = quality_issue_comments.tenant_id
    )
  );
drop policy if exists quality_comments_own_delete on public.quality_issue_comments;
create policy quality_comments_own_delete on public.quality_issue_comments
  for delete to authenticated
  using (
    tenant_id = public.quality_current_tenant()
    and created_by = auth.uid()
  );

drop policy if exists quality_statuses_tenant_read on public.quality_statuses;
create policy quality_statuses_tenant_read on public.quality_statuses
  for select to authenticated
  using (tenant_id = public.quality_current_tenant());
drop policy if exists quality_statuses_admin_insert on public.quality_statuses;
create policy quality_statuses_admin_insert on public.quality_statuses
  for insert to authenticated
  with check (
    tenant_id = public.quality_current_tenant()
    and (
      public.quality_is_tenant_admin()
      or (record_type = 'issue'
        and status in ('New', 'In Progress', 'On Hold', 'Resolved'))
      or (record_type = 'inspection'
        and status in ('Planned', 'In Progress', 'Completed', 'Follow-up Required'))
      or (record_type = 'action'
        and status in ('Open', 'In Progress', 'Completed', 'Verified'))
    )
  );
drop policy if exists quality_statuses_admin_update on public.quality_statuses;
create policy quality_statuses_admin_update on public.quality_statuses
  for update to authenticated
  using (
    tenant_id = public.quality_current_tenant()
    and public.quality_is_tenant_admin()
  )
  with check (
    tenant_id = public.quality_current_tenant()
    and public.quality_is_tenant_admin()
  );
drop policy if exists quality_statuses_admin_delete on public.quality_statuses;
create policy quality_statuses_admin_delete on public.quality_statuses
  for delete to authenticated
  using (
    tenant_id = public.quality_current_tenant()
    and public.quality_is_tenant_admin()
  );

drop policy if exists quality_inspections_tenant_access on public.quality_inspections;
create policy quality_inspections_tenant_access on public.quality_inspections
  for all to authenticated
  using (tenant_id = public.quality_current_tenant())
  with check (
    tenant_id = public.quality_current_tenant()
    and (assignee_id is null or public.quality_user_in_current_tenant(assignee_id))
  );

drop policy if exists quality_actions_tenant_access on public.quality_actions;
create policy quality_actions_tenant_access on public.quality_actions
  for all to authenticated
  using (tenant_id = public.quality_current_tenant())
  with check (
    tenant_id = public.quality_current_tenant()
    and (owner_id is null or public.quality_user_in_current_tenant(owner_id))
    and (
      issue_id is null or exists (
        select 1 from public.quality_issues issue
        where issue.id = quality_actions.issue_id
          and issue.tenant_id = quality_actions.tenant_id
      )
    )
    and (
      inspection_id is null or exists (
        select 1 from public.quality_inspections inspection
        where inspection.id = quality_actions.inspection_id
          and inspection.tenant_id = quality_actions.tenant_id
      )
    )
  );

drop policy if exists quality_notifications_recipient_access on public.quality_notifications;
create policy quality_notifications_recipient_access
  on public.quality_notifications
  for select to authenticated
  using (
    recipient_id = auth.uid()
    and tenant_id = public.quality_current_tenant()
  );
drop policy if exists quality_notifications_update_read on public.quality_notifications;
create policy quality_notifications_update_read
  on public.quality_notifications
  for update to authenticated
  using (
    recipient_id = auth.uid()
    and tenant_id = public.quality_current_tenant()
  )
  with check (
    recipient_id = auth.uid()
    and tenant_id = public.quality_current_tenant()
  );
create or replace function public.notify_quality_assignment_or_change()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  new_row jsonb := to_jsonb(new);
  old_row jsonb := case when tg_op = 'UPDATE' then to_jsonb(old) else '{}'::jsonb end;
  assigned_user uuid;
  prior_user uuid;
  record_title text;
  record_status text;
  due_date_value text;
  event_kind text;
  event_title text;
  event_message text;
begin
  assigned_user := nullif(coalesce(new_row->>'assignee_id', new_row->>'owner_id'), '')::uuid;
  prior_user := nullif(coalesce(old_row->>'assignee_id', old_row->>'owner_id'), '')::uuid;
  record_title := coalesce(new_row->>'title', 'Quality record');
  record_status := new_row->>'status';
  due_date_value := coalesce(new_row->>'due_date', new_row->>'scheduled_date');

  if assigned_user is not null and assigned_user <> auth.uid()
     and (tg_op = 'INSERT' or assigned_user is distinct from prior_user) then
    event_kind := 'assignment';
    event_title := 'Quality item assigned';
    event_message := 'You were assigned: ' || record_title;
  elsif tg_op = 'UPDATE' and new_row->>'status' is distinct from old_row->>'status' then
    event_kind := 'status';
    event_title := 'Quality status updated';
    event_message := record_title || ' is now ' || coalesce(record_status, 'updated');
  elsif tg_op = 'UPDATE'
      and coalesce(new_row->>'due_date', new_row->>'scheduled_date')
          is distinct from coalesce(old_row->>'due_date', old_row->>'scheduled_date') then
    event_kind := 'due_date';
    event_title := 'Quality due date updated';
    event_message := record_title || ' is due ' || coalesce(due_date_value, 'at an updated date');
  else
    return new;
  end if;

  if assigned_user is not null and assigned_user <> auth.uid() then
    if not public.quality_user_in_current_tenant(assigned_user) then
      return new;
    end if;
    insert into public.quality_notifications (
      tenant_id, recipient_id, sender_id, event_type, title, message,
      record_type, record_id
    ) values (
      new_row->>'tenant_id',
      assigned_user,
      auth.uid(),
      event_kind,
      event_title,
      event_message,
      tg_table_name,
      (new_row->>'id')::uuid
    );
  end if;
  return new;
end
$$;

revoke all on function public.notify_quality_assignment_or_change() from public;
grant execute on function public.notify_quality_assignment_or_change() to authenticated;

drop trigger if exists quality_issue_notify_change on public.quality_issues;
create trigger quality_issue_notify_change
  after insert or update
  on public.quality_issues
  for each row execute function public.notify_quality_assignment_or_change();
drop trigger if exists quality_inspection_notify_change on public.quality_inspections;
create trigger quality_inspection_notify_change
  after insert or update
  on public.quality_inspections
  for each row execute function public.notify_quality_assignment_or_change();
drop trigger if exists quality_action_notify_change on public.quality_actions;
create trigger quality_action_notify_change
  after insert or update
  on public.quality_actions
  for each row execute function public.notify_quality_assignment_or_change();

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'quality-inspection-photos',
  'quality-inspection-photos',
  false,
  10485760,
  array['image/jpeg', 'image/png', 'image/webp', 'image/heic']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists quality_photo_read on storage.objects;
create policy quality_photo_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'quality-inspection-photos'
    and (storage.foldername(name))[1] = public.quality_current_tenant()
  );
drop policy if exists quality_photo_insert on storage.objects;
create policy quality_photo_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'quality-inspection-photos'
    and (storage.foldername(name))[1] = public.quality_current_tenant()
    and (storage.foldername(name))[2] = auth.uid()::text
  );
drop policy if exists quality_photo_delete on storage.objects;
create policy quality_photo_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'quality-inspection-photos'
    and (storage.foldername(name))[1] = public.quality_current_tenant()
    and (storage.foldername(name))[2] = auth.uid()::text
  );
