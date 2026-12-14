-- ==============================================================================
-- Curis Health (ClinicPharm) - Phase 4C Table Privileges & Signed User Sync
-- ==============================================================================
-- Synced from live Supabase project (nuefkifyybqvbmurbjwe).
-- Covers:
--   1. Table & view privileges (revoke anon DML, grant authenticated DML + RLS)
--   2. Unique profile_id constraints on public.patients and public.staff
--   3. Updated handle_new_user() trigger function (auto-creates profile + patient)
--   4. Profile-to-patient/staff sync triggers (sync_profile_details, sync_staff_on_role_change)
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. TABLE & VIEW PRIVILEGES
-- ------------------------------------------------------------------------------
-- Revoke direct DML privileges from anon on all public tables.
-- Authenticated users retain DML privileges, enforced by Phase 4B RLS policies.

REVOKE SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public FROM anon;

GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO authenticated;

-- Ensure medicine_stock view is readable by authenticated users only (security_invoker = true)
REVOKE ALL ON public.medicine_stock FROM anon;
GRANT SELECT ON public.medicine_stock TO authenticated;


-- ------------------------------------------------------------------------------
-- 2. UNIQUE PROFILE LINK CONSTRAINTS
-- ------------------------------------------------------------------------------
-- Required for ON CONFLICT (profile_id) DO NOTHING in user sync triggers.

CREATE UNIQUE INDEX IF NOT EXISTS patients_profile_id_key
  ON public.patients USING btree (profile_id);

CREATE UNIQUE INDEX IF NOT EXISTS staff_profile_id_key
  ON public.staff USING btree (profile_id);


-- ------------------------------------------------------------------------------
-- 3. SIGNED USER PROVISIONING (auth.users -> public.profiles + public.patients)
-- ------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_name text := coalesce(nullif(btrim(new.raw_user_meta_data->>'full_name'), ''),
                          new.email, 'Curis User');
BEGIN
  INSERT INTO public.profiles (id, full_name, email, role)
  VALUES (new.id, v_name, new.email, 'patient')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.patients (profile_id, full_name)
  VALUES (new.id, v_name)
  ON CONFLICT (profile_id) DO NOTHING;

  RETURN new;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_new_user();


-- ------------------------------------------------------------------------------
-- 4. PROFILE DETAILS & ROLE CHANGE SYNC TRIGGERS
-- ------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.sync_profile_details()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  UPDATE public.patients
     SET full_name = new.full_name,
         phone     = coalesce(new.phone, phone)
   WHERE profile_id = new.id;

  UPDATE public.staff
     SET full_name = new.full_name
   WHERE profile_id = new.id;

  RETURN new;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.sync_profile_details() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_sync_profile_details ON public.profiles;
CREATE TRIGGER trg_sync_profile_details
  AFTER UPDATE OF full_name, phone ON public.profiles
  FOR EACH ROW
  WHEN ((old.full_name IS DISTINCT FROM new.full_name) OR (old.phone IS DISTINCT FROM new.phone))
  EXECUTE FUNCTION public.sync_profile_details();


CREATE OR REPLACE FUNCTION public.sync_staff_on_role_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF new.role IN ('doctor', 'chemist') THEN
    INSERT INTO public.staff (profile_id, full_name)
    VALUES (new.id, new.full_name)
    ON CONFLICT (profile_id) DO NOTHING;
  END IF;

  RETURN new;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.sync_staff_on_role_change() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_sync_staff_on_role_change ON public.profiles;
CREATE TRIGGER trg_sync_staff_on_role_change
  AFTER UPDATE OF role ON public.profiles
  FOR EACH ROW
  WHEN (old.role IS DISTINCT FROM new.role)
  EXECUTE FUNCTION public.sync_staff_on_role_change();
