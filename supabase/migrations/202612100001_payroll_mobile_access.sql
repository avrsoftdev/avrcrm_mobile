-- Restrict payroll access to payroll managers and employee-owned payslip data.
-- Apply after payroll_management.sql and the existing profile/employee helpers.

create or replace function public.payroll_current_tenant()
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

create or replace function public.payroll_is_manager()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select public.is_super_admin()
    or coalesce(public.current_app_role(), '') in
      ('admin', 'tenant_admin', 'super_admin')
    or (
      coalesce(public.current_app_role(), '') = 'employee'
      and public.current_employee_department() = 'hr'
    )
$$;

create or replace function public.payroll_current_employee_ids()
returns text[]
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select coalesce(array_agg(distinct employee_key), '{}'::text[])
  from (
    select lower(btrim(value)) as employee_key
    from public.profiles as profile
    cross join lateral unnest(array[
      auth.uid()::text,
      to_jsonb(profile)->>'login_id',
      to_jsonb(profile)->>'email',
      to_jsonb(profile)->>'employee_id'
    ]) as values_list(value)
    where profile.id = auth.uid()
      and nullif(btrim(value), '') is not null

    union

    select lower(btrim(employee.id)) as employee_key
    from public.employees as employee
    join public.profiles as profile
      on profile.id = auth.uid()
    where employee.tenant_id = public.payroll_current_tenant()
      and (
        (
          nullif(btrim(to_jsonb(profile)->>'employee_id'), '') is not null
          and lower(btrim(employee.id)) =
            lower(btrim(to_jsonb(profile)->>'employee_id'))
        )
        or (
          nullif(btrim(to_jsonb(profile)->>'login_id'), '') is not null
          and lower(btrim(coalesce(employee.login_id, ''))) =
            lower(btrim(to_jsonb(profile)->>'login_id'))
          and (
            select count(*)
            from public.employees as matched
            where matched.tenant_id = employee.tenant_id
              and lower(btrim(coalesce(matched.login_id, ''))) =
                lower(btrim(to_jsonb(profile)->>'login_id'))
          ) = 1
        )
        or (
          nullif(btrim(to_jsonb(profile)->>'employee_id'), '') is null
          and (
            nullif(btrim(to_jsonb(profile)->>'login_id'), '') is null
            or not exists (
              select 1
              from public.employees as matched_login
              where matched_login.tenant_id = employee.tenant_id
                and lower(btrim(coalesce(matched_login.login_id, ''))) =
                  lower(btrim(to_jsonb(profile)->>'login_id'))
            )
          )
          and nullif(btrim(to_jsonb(profile)->>'email'), '') is not null
          and lower(btrim(coalesce(employee.email, ''))) =
            lower(btrim(to_jsonb(profile)->>'email'))
          and (
            select count(*)
            from public.employees as matched_email
            where matched_email.tenant_id = employee.tenant_id
              and lower(btrim(coalesce(matched_email.email, ''))) =
                lower(btrim(to_jsonb(profile)->>'email'))
          ) = 1
        )
      )
  ) as identities
  where employee_key is not null
$$;

create or replace function public.payroll_employee_owns(p_employee_id text)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select p_employee_id is not null
    and lower(btrim(p_employee_id)) = any(public.payroll_current_employee_ids())
$$;

create or replace function public.payroll_can_read_storage_path(p_path text)
returns boolean
language sql
stable
security definer
set search_path = public, storage, pg_temp
as $$
  select p_path is not null
    and (storage.foldername(p_path))[1] = public.payroll_current_tenant()
    and (
      public.payroll_is_manager()
      or (
        public.payroll_employee_owns((storage.foldername(p_path))[2])
        and exists (
          select 1
          from public.payroll_documents as document
          where document.tenant_id = public.payroll_current_tenant()
            and document.employee_id = (storage.foldername(p_path))[2]
            and document.file_path = p_path
            and lower(coalesce(document.document_type, '')) like '%payslip%'
            and document.status in ('Generated', 'Issued', 'Paid')
        )
      )
    )
$$;

revoke all on function public.payroll_current_tenant() from public, anon;
revoke all on function public.payroll_is_manager() from public, anon;
revoke all on function public.payroll_current_employee_ids() from public, anon;
revoke all on function public.payroll_employee_owns(text) from public, anon;
revoke all on function public.payroll_can_read_storage_path(text) from public, anon;
grant execute on function public.payroll_current_tenant() to authenticated;
grant execute on function public.payroll_is_manager() to authenticated;
grant execute on function public.payroll_current_employee_ids() to authenticated;
grant execute on function public.payroll_employee_owns(text) to authenticated;
grant execute on function public.payroll_can_read_storage_path(text) to authenticated;

grant select, insert, update, delete on
  public.payroll_settings,
  public.salary_components,
  public.employee_salary_structures,
  public.salary_revisions,
  public.payroll_runs,
  public.payroll_run_employees,
  public.employee_reimbursements,
  public.employee_investment_declarations,
  public.employee_loans,
  public.payroll_documents,
  public.payroll_audit_logs
to authenticated;

alter table public.payroll_documents
  add column if not exists payroll_run_id uuid
    references public.payroll_runs(id) on delete cascade;
alter table public.payroll_documents
  add column if not exists payment_date date;
alter table public.payroll_documents
  add column if not exists payment_reference text;

create index if not exists payroll_documents_run_employee_idx
  on public.payroll_documents (tenant_id, payroll_run_id, employee_id);
create unique index if not exists payroll_documents_run_payslip_unique
  on public.payroll_documents (tenant_id, payroll_run_id, employee_id)
  where payroll_run_id is not null and document_type = 'Payslip';

do $$
declare
  target_table text;
  target_tables text[] := array[
    'payroll_settings',
    'salary_components',
    'employee_salary_structures',
    'salary_revisions',
    'payroll_runs',
    'payroll_run_employees',
    'employee_reimbursements',
    'employee_investment_declarations',
    'employee_loans',
    'payroll_documents',
    'payroll_audit_logs'
  ];
  select_policy text;
begin
  foreach target_table in array target_tables loop
    execute format('alter table public.%I enable row level security', target_table);

    select_policy := case target_table
      when 'payroll_run_employees' then
        'public.payroll_is_manager() or ('
        || 'public.payroll_employee_owns(employee_id) and exists ('
        || 'select 1 from public.payroll_documents as document '
        || 'where document.tenant_id = payroll_run_employees.tenant_id '
        || 'and document.payroll_run_id = payroll_run_employees.payroll_run_id '
        || 'and document.employee_id = payroll_run_employees.employee_id '
        || 'and lower(coalesce(document.document_type, '''')) like ''%payslip%'' '
        || 'and document.status in (''Generated'', ''Issued'', ''Paid'') '
        || 'and nullif(document.file_path, '''') is not null))'
      when 'payroll_documents' then
        'public.payroll_is_manager() or ('
        || 'lower(coalesce(document_type, '''')) like ''%payslip%'' '
        || 'and status in (''Generated'', ''Issued'', ''Paid'') '
        || 'and nullif(file_path, '''') is not null '
        || 'and public.payroll_employee_owns(employee_id))'
      else 'public.payroll_is_manager()'
    end;

    execute format(
      'drop policy if exists payroll_mobile_select_scope on public.%I',
      target_table
    );
    execute format(
      'create policy payroll_mobile_select_scope on public.%I '
      || 'as restrictive for select to authenticated using (%s)',
      target_table,
      select_policy
    );

    execute format(
      'drop policy if exists payroll_mobile_insert_scope on public.%I',
      target_table
    );
    execute format(
      'create policy payroll_mobile_insert_scope on public.%I '
      || 'as restrictive for insert to authenticated '
      || 'with check (public.payroll_is_manager())',
      target_table
    );

    execute format(
      'drop policy if exists payroll_mobile_update_scope on public.%I',
      target_table
    );
    execute format(
      'create policy payroll_mobile_update_scope on public.%I '
      || 'as restrictive for update to authenticated '
      || 'using (public.payroll_is_manager()) '
      || 'with check (public.payroll_is_manager())',
      target_table
    );

    execute format(
      'drop policy if exists payroll_mobile_delete_scope on public.%I',
      target_table
    );
    execute format(
      'create policy payroll_mobile_delete_scope on public.%I '
      || 'as restrictive for delete to authenticated '
      || 'using (public.payroll_is_manager())',
      target_table
    );
  end loop;
end
$$;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'payroll-documents',
  'payroll-documents',
  false,
  10485760,
  array['application/pdf']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists payroll_documents_storage_read on storage.objects;
create policy payroll_documents_storage_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'payroll-documents'
    and public.payroll_can_read_storage_path(name)
  );
drop policy if exists payroll_documents_storage_read_scope on storage.objects;
create policy payroll_documents_storage_read_scope on storage.objects
  as restrictive for select to authenticated
  using (
    bucket_id <> 'payroll-documents'
    or public.payroll_can_read_storage_path(name)
  );

drop policy if exists payroll_documents_storage_insert on storage.objects;
create policy payroll_documents_storage_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'payroll-documents'
    and (storage.foldername(name))[1] = public.payroll_current_tenant()
    and public.payroll_is_manager()
  );
drop policy if exists payroll_documents_storage_insert_scope on storage.objects;
create policy payroll_documents_storage_insert_scope on storage.objects
  as restrictive for insert to authenticated
  with check (
    bucket_id <> 'payroll-documents'
    or (
      (storage.foldername(name))[1] = public.payroll_current_tenant()
      and public.payroll_is_manager()
    )
  );

drop policy if exists payroll_documents_storage_update on storage.objects;
create policy payroll_documents_storage_update on storage.objects
  for update to authenticated
  using (
    bucket_id = 'payroll-documents'
    and (storage.foldername(name))[1] = public.payroll_current_tenant()
    and public.payroll_is_manager()
  )
  with check (
    bucket_id = 'payroll-documents'
    and (storage.foldername(name))[1] = public.payroll_current_tenant()
    and public.payroll_is_manager()
  );
drop policy if exists payroll_documents_storage_update_scope on storage.objects;
create policy payroll_documents_storage_update_scope on storage.objects
  as restrictive for update to authenticated
  using (
    bucket_id <> 'payroll-documents'
    or (
      (storage.foldername(name))[1] = public.payroll_current_tenant()
      and public.payroll_is_manager()
    )
  )
  with check (
    bucket_id <> 'payroll-documents'
    or (
      (storage.foldername(name))[1] = public.payroll_current_tenant()
      and public.payroll_is_manager()
    )
  );

drop policy if exists payroll_documents_storage_delete on storage.objects;
create policy payroll_documents_storage_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'payroll-documents'
    and (storage.foldername(name))[1] = public.payroll_current_tenant()
    and public.payroll_is_manager()
  );
drop policy if exists payroll_documents_storage_delete_scope on storage.objects;
create policy payroll_documents_storage_delete_scope on storage.objects
  as restrictive for delete to authenticated
  using (
    bucket_id <> 'payroll-documents'
    or (
      (storage.foldername(name))[1] = public.payroll_current_tenant()
      and public.payroll_is_manager()
    )
  );
