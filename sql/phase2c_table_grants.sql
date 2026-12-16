-- =============================================================================
-- PHASE 2C: TABLE PRIVILEGES FOR SIGNED-IN USERS (safe to re-run)
-- Project: Curis Health / ClinicPharm
--
-- Problem this fixes: the browser got "permission denied for table profiles"
-- (HTTP 403) after login, so the app could not read the user's role and fell
-- back to the patient view. Row-level security (RLS) only filters rows AFTER
-- the database role is allowed to touch the table at all. That basic permission
-- (GRANT) was missing for the "authenticated" role.
--
-- Safety: RLS is enabled on all 15 tables and has no policy for "anon", so
-- signed-out visitors still get nothing. Signed-in users still only see and
-- change what the 33 RLS policies allow. TRUNCATE is deliberately not granted.
-- Tables created later need their own GRANT (nothing is granted automatically).
-- =============================================================================

grant usage on schema public to authenticated;

grant select, insert, update, delete on
  public.profiles,
  public.patients,
  public.staff,
  public.categories,
  public.suppliers,
  public.medicines,
  public.inventory_batches,
  public.appointments,
  public.consultations,
  public.prescriptions,
  public.prescription_items,
  public.orders,
  public.order_items,
  public.sales,
  public.sale_items
to authenticated;

-- Check (run separately):
--   select table_name, string_agg(privilege_type, ', ' order by privilege_type) as privileges
--   from information_schema.role_table_grants
--   where table_schema = 'public' and grantee = 'authenticated'
--   group by table_name order by table_name;
-- Expect 15 tables (plus medicine_stock with SELECT only), each DELETE, INSERT, SELECT, UPDATE.
