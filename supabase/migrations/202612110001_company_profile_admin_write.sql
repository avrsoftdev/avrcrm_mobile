-- Company settings and logos are editable only by tenant admins or super admins.
-- Reads remain scoped to the signed-in tenant, with the existing super-admin
-- access preserved.

drop policy if exists "company_settings_tenant_all"
  on public.company_settings;
drop policy if exists "company_settings_tenant_read"
  on public.company_settings;
drop policy if exists "company_settings_admin_insert"
  on public.company_settings;
drop policy if exists "company_settings_admin_update"
  on public.company_settings;
drop policy if exists "company_settings_admin_delete"
  on public.company_settings;

create policy "company_settings_tenant_read"
on public.company_settings
for select
to authenticated
using (
  tenant_id = public.current_tenant_id()
  or public.is_super_admin()
);

create policy "company_settings_admin_insert"
on public.company_settings
for insert
to authenticated
with check (
  (
    tenant_id = public.current_tenant_id()
    and coalesce(public.current_app_role(), '') in
      ('admin', 'tenant_admin', 'super_admin')
  )
  or public.is_super_admin()
);

create policy "company_settings_admin_update"
on public.company_settings
for update
to authenticated
using (
  (
    tenant_id = public.current_tenant_id()
    and coalesce(public.current_app_role(), '') in
      ('admin', 'tenant_admin', 'super_admin')
  )
  or public.is_super_admin()
)
with check (
  (
    tenant_id = public.current_tenant_id()
    and coalesce(public.current_app_role(), '') in
      ('admin', 'tenant_admin', 'super_admin')
  )
  or public.is_super_admin()
);

create policy "company_settings_admin_delete"
on public.company_settings
for delete
to authenticated
using (
  (
    tenant_id = public.current_tenant_id()
    and coalesce(public.current_app_role(), '') in
      ('admin', 'tenant_admin', 'super_admin')
  )
  or public.is_super_admin()
);

drop policy if exists "company_assets_insert" on storage.objects;
drop policy if exists "company_assets_update" on storage.objects;
drop policy if exists "company_assets_delete" on storage.objects;

create policy "company_assets_insert"
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'company-assets'
  and (
    (
      (storage.foldername(name))[1] = public.current_tenant_id()
      and coalesce(public.current_app_role(), '') in
        ('admin', 'tenant_admin', 'super_admin')
    )
    or public.is_super_admin()
  )
);

create policy "company_assets_update"
on storage.objects
for update
to authenticated
using (
  bucket_id = 'company-assets'
  and (
    (
      (storage.foldername(name))[1] = public.current_tenant_id()
      and coalesce(public.current_app_role(), '') in
        ('admin', 'tenant_admin', 'super_admin')
    )
    or public.is_super_admin()
  )
)
with check (
  bucket_id = 'company-assets'
  and (
    (
      (storage.foldername(name))[1] = public.current_tenant_id()
      and coalesce(public.current_app_role(), '') in
        ('admin', 'tenant_admin', 'super_admin')
    )
    or public.is_super_admin()
  )
);

create policy "company_assets_delete"
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'company-assets'
  and (
    (
      (storage.foldername(name))[1] = public.current_tenant_id()
      and coalesce(public.current_app_role(), '') in
        ('admin', 'tenant_admin', 'super_admin')
    )
    or public.is_super_admin()
  )
);
