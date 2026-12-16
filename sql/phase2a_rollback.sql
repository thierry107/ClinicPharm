-- =============================================================================
-- ROLLBACK for phase2a_schema_changes.sql
-- WARNING: dropping columns permanently deletes the data stored in them
-- (allergies, medical history, symptoms, diagnosis, SKUs, sale tax/discount, etc).
-- Restoring "profile_id NOT NULL" fails if walk-in patients (no account) exist;
-- delete or link those rows first.
-- =============================================================================
begin;

drop trigger if exists trg_sync_profile_details on public.profiles;
drop trigger if exists trg_sync_staff_on_role_change on public.profiles;
drop function if exists public.sync_profile_details();
drop function if exists public.sync_staff_on_role_change();

-- Restore the Phase 4A version of handle_new_user() (profile only)
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.profiles (id, full_name, email, role)
  values (new.id, coalesce(new.raw_user_meta_data->>'full_name', new.email, 'Curis User'), new.email, 'patient')
  on conflict (id) do nothing;
  return new;
end;
$$;
revoke execute on function public.handle_new_user() from public, anon, authenticated;

alter table public.sales drop constraint if exists sale_money_nonnegative;
alter table public.sales drop column if exists subtotal, drop column if exists tax_amount, drop column if exists discount_amount;
alter table public.prescription_items drop column if exists frequency;
drop index if exists public.medicines_sku_key;
alter table public.medicines drop column if exists sku;
alter table public.consultations drop column if exists symptoms, drop column if exists diagnosis;

alter table public.staff alter column staff_number drop default;
alter table public.staff drop constraint if exists staff_full_name_not_blank;
alter table public.staff drop column if exists full_name;

alter table public.patients alter column patient_number drop default;
alter table public.patients drop constraint if exists patients_blood_group_valid;
alter table public.patients drop constraint if exists patients_full_name_not_blank;
alter table public.patients
  drop column if exists full_name, drop column if exists phone, drop column if exists blood_group,
  drop column if exists allergies, drop column if exists medical_history;
-- Only works if no walk-in patients exist:
alter table public.patients alter column profile_id set not null;

drop sequence if exists public.patient_number_seq;
drop sequence if exists public.staff_number_seq;

commit;
