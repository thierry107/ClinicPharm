-- =============================================================================
-- PHASE 2C: TABLE PRIVILEGES FOR SIGNED-IN USERS (safe to re-run)
-- Project: Curis Health / ClinicPharm
--
-- Problem this fixes: after login the browser got "permission denied for table
-- profiles" (HTTP 403), so the app could not read the user's role and fell back
-- to the patient view. Row-level security (RLS) filters ROWS only after the
-- database role is allowed to use the table at all. That basic GRANT was missing.
--
-- What this does:
--   1. Removes TRUNCATE, REFERENCES and TRIGGER, which the audit found were
--      granted to anon and authenticated. Row-level security does not guard these.
--   2. Grants SELECT, INSERT, UPDATE and DELETE to signed-in users only.
--
-- Signed-out visitors still have no access. Signed-in users are still limited
-- by the RLS policies. Direct writes to sales, sale_items and prescriptions are
-- NOT fixed here; that is a separate Phase 4 change.
-- Tables created later need their own GRANT.
-- =============================================================================

-- 1. Remove the broad privileges
REVOKE TRUNCATE, REFERENCES, TRIGGER ON ALL TABLES IN SCHEMA public FROM anon, authenticated;
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon;

-- 2. Signed-in users: schema access and the four normal operations
GRANT USAGE ON SCHEMA public TO authenticated;

GRANT SELECT, INSERT, UPDATE, DELETE ON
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
TO authenticated;

-- 3. Stock view: read-only for signed-in users
REVOKE ALL ON public.medicine_stock FROM anon;
GRANT SELECT ON public.medicine_stock TO authenticated;

-- Check (run separately):
--   select table_name, string_agg(privilege_type, ', ' order by privilege_type) as privileges
--   from information_schema.role_table_grants
--   where table_schema = 'public' and grantee = 'authenticated'
--   group by table_name order by table_name;
-- Expect each table to show DELETE, INSERT, SELECT, UPDATE only.
-- No TRUNCATE, REFERENCES or TRIGGER should appear.