-- =============================================================================
-- PHASE 2B: STOCK, SALES AND DISPENSING FUNCTIONS (safe to re-run)
-- Project: Curis Health / ClinicPharm
-- Requires: phase2a_schema_changes.sql already applied.
--
-- Why functions? Selling or dispensing must change stock, sales and the
-- prescription together, or not at all. Doing that from the browser in several
-- separate calls can leave stock wrong (two sales at once, a lost connection).
-- These functions do it in ONE database transaction and never trust prices
-- sent by the browser.
--
-- Public functions (called from the app with supabase.rpc):
--   complete_sale(items, patient_id, payment_method, discount, tax_rate) -> sale id
--   dispense_prescription(prescription_id, payment_method)               -> sale id
-- Roles allowed: chemist, admin (checked inside the function).
--
-- Stock rule: first-expiring batch is used first; expired batches are never sold.
-- Stock lives in inventory_batches; the medicine_stock view totals it per medicine.
-- To undo: sql/phase2b_rollback.sql
-- =============================================================================

do $$
begin
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'sales'
                   and column_name = 'discount_amount') then
    raise exception 'Run phase2a_schema_changes.sql first (sales.discount_amount is missing).';
  end if;
end $$;

begin;

-- -----------------------------------------------------------------------------
-- 1. Extra columns for traceability
-- -----------------------------------------------------------------------------
create sequence if not exists public.sale_number_seq start 1001;

alter table public.sales
  add column if not exists prescription_id uuid
  references public.prescriptions(id) on delete set null;

-- A prescription can only have ONE completed sale (prevents double dispensing)
create unique index if not exists sales_one_completed_per_prescription
  on public.sales (prescription_id)
  where prescription_id is not null and status = 'completed';

alter table public.prescriptions
  add column if not exists dispensed_at timestamptz,
  add column if not exists dispensed_by uuid
  references public.staff(id) on delete set null;

-- -----------------------------------------------------------------------------
-- 2. Internal helper: take stock (earliest expiry first). Not callable from the app.
-- -----------------------------------------------------------------------------
create or replace function public._take_stock(p_medicine_id uuid, p_quantity integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_remaining integer := p_quantity;
  v_batch     record;
  v_take      integer;
  v_name      text;
begin
  if p_quantity is null or p_quantity <= 0 then
    raise exception 'Quantity must be greater than zero' using errcode = '22023';
  end if;

  for v_batch in
    select id, quantity
    from public.inventory_batches
    where medicine_id = p_medicine_id
      and quantity > 0
      and expiry_date >= current_date
    order by expiry_date, received_date, id
    for update
  loop
    exit when v_remaining = 0;
    v_take := least(v_batch.quantity, v_remaining);
    update public.inventory_batches
       set quantity = quantity - v_take
     where id = v_batch.id;
    v_remaining := v_remaining - v_take;
  end loop;

  if v_remaining > 0 then
    select name into v_name from public.medicines where id = p_medicine_id;
    raise exception 'Insufficient stock for %: short by % unit(s)',
      coalesce(v_name, 'medicine'), v_remaining using errcode = 'P0001';
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. Internal helper: create the sale + lines + deduct stock. Not callable from the app.
--    p_lines = [{"medicine_id": "<uuid>", "quantity": 2}, ...]
-- -----------------------------------------------------------------------------
create or replace function public._create_sale(
  p_patient_id      uuid,
  p_staff_id        uuid,
  p_payment_method  public.payment_method,
  p_prescription_id uuid,
  p_lines           jsonb,
  p_tax_rate        numeric,
  p_discount        numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sale     uuid;
  v_line     record;
  v_price    numeric;
  v_subtotal numeric := 0;
  v_tax      numeric;
  v_total    numeric;
begin
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then
    raise exception 'A sale needs at least one item' using errcode = '22023';
  end if;
  if p_tax_rate is null or p_tax_rate < 0 or p_tax_rate > 1 then
    raise exception 'Tax rate must be between 0 and 1 (for example 0.16)' using errcode = '22023';
  end if;
  if p_discount is null or p_discount < 0 then
    raise exception 'Discount cannot be negative' using errcode = '22023';
  end if;

  insert into public.sales (sale_number, patient_id, staff_id, payment_method, prescription_id)
  values ('S-' || to_char(now(), 'YYMMDD') || '-' ||
            lpad(nextval('public.sale_number_seq')::text, 5, '0'),
          p_patient_id, p_staff_id, p_payment_method, p_prescription_id)
  returning id into v_sale;

  -- Same medicine listed twice is added together. Ordered by id so that two
  -- simultaneous sales lock batches in the same order (avoids deadlocks).
  for v_line in
    select (e->>'medicine_id')::uuid as medicine_id,
           sum((e->>'quantity')::integer)::integer as quantity
    from jsonb_array_elements(p_lines) e
    group by (e->>'medicine_id')::uuid
    order by (e->>'medicine_id')::uuid
  loop
    select unit_price into v_price
    from public.medicines
    where id = v_line.medicine_id and status = 'active';

    if v_price is null then
      raise exception 'Medicine % is not available for sale', v_line.medicine_id
        using errcode = 'P0002';
    end if;

    perform public._take_stock(v_line.medicine_id, v_line.quantity);

    insert into public.sale_items (sale_id, medicine_id, quantity, unit_price)
    values (v_sale, v_line.medicine_id, v_line.quantity, v_price);

    v_subtotal := v_subtotal + (v_price * v_line.quantity);
  end loop;

  v_subtotal := round(v_subtotal, 2);
  v_tax      := round(v_subtotal * p_tax_rate, 2);

  if p_discount > v_subtotal then
    raise exception 'Discount (%) cannot be more than the subtotal (%)', p_discount, v_subtotal
      using errcode = '22023';
  end if;

  v_total := v_subtotal + v_tax - p_discount;

  update public.sales
     set subtotal        = v_subtotal,
         tax_amount      = v_tax,
         discount_amount = p_discount,
         total_amount    = v_total
   where id = v_sale;

  return v_sale;
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. complete_sale(): direct (over-the-counter) sale
-- -----------------------------------------------------------------------------
create or replace function public.complete_sale(
  p_items          jsonb,
  p_patient_id     uuid default null,
  p_payment_method public.payment_method default 'cash',
  p_discount       numeric default 0,
  p_tax_rate       numeric default 0
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role  text := public.get_user_role();
  v_staff uuid;
begin
  if auth.uid() is null or v_role is null or v_role not in ('chemist', 'admin') then
    raise exception 'Only chemists and admins can process sales' using errcode = '42501';
  end if;

  select id into v_staff from public.staff where profile_id = auth.uid();

  return public._create_sale(p_patient_id, v_staff, p_payment_method, null,
                             p_items, p_tax_rate, p_discount);
end;
$$;

-- -----------------------------------------------------------------------------
-- 5. dispense_prescription(): sale + stock + prescription status in one go
-- -----------------------------------------------------------------------------
create or replace function public.dispense_prescription(
  p_prescription_id uuid,
  p_payment_method  public.payment_method default 'cash'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role  text := public.get_user_role();
  v_staff uuid;
  v_rx    public.prescriptions%rowtype;
  v_lines jsonb;
  v_sale  uuid;
begin
  if auth.uid() is null or v_role is null or v_role not in ('chemist', 'admin') then
    raise exception 'Only chemists and admins can dispense prescriptions' using errcode = '42501';
  end if;

  select * into v_rx from public.prescriptions where id = p_prescription_id for update;
  if not found then
    raise exception 'Prescription not found' using errcode = 'P0002';
  end if;
  if v_rx.status <> 'pending' then
    raise exception 'Prescription is already %', v_rx.status using errcode = 'P0001';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('medicine_id', medicine_id,
                                               'quantity', quantity)), '[]'::jsonb)
    into v_lines
  from public.prescription_items
  where prescription_id = p_prescription_id;

  select id into v_staff from public.staff where profile_id = auth.uid();

  v_sale := public._create_sale(v_rx.patient_id, v_staff, p_payment_method,
                                p_prescription_id, v_lines, 0, 0);

  update public.prescriptions
     set status        = 'dispensed',
         dispensed_at  = now(),
         dispensed_by  = v_staff
   where id = p_prescription_id;

  return v_sale;
end;
$$;

-- -----------------------------------------------------------------------------
-- 6. Privileges: only signed-in users can call the two public functions.
--    The internal helpers cannot be called from the app at all.
-- -----------------------------------------------------------------------------
revoke execute on function public._take_stock(uuid, integer) from public, anon, authenticated;
revoke execute on function public._create_sale(uuid, uuid, public.payment_method, uuid, jsonb, numeric, numeric)
  from public, anon, authenticated;
revoke execute on function public.complete_sale(jsonb, uuid, public.payment_method, numeric, numeric)
  from public, anon;
revoke execute on function public.dispense_prescription(uuid, public.payment_method)
  from public, anon;
grant execute on function public.complete_sale(jsonb, uuid, public.payment_method, numeric, numeric)
  to authenticated;
grant execute on function public.dispense_prescription(uuid, public.payment_method)
  to authenticated;

-- -----------------------------------------------------------------------------
-- 7. medicine_stock view: available quantity per medicine (expired stock excluded)
--    security_invoker = true means the caller's row-level security still applies
--    (today only chemists and admins can read inventory_batches).
-- -----------------------------------------------------------------------------
create or replace view public.medicine_stock
with (security_invoker = true) as
select
  m.id as medicine_id,
  coalesce(sum(b.quantity) filter (where b.expiry_date >= current_date), 0)::integer
    as available_quantity,
  coalesce(sum(b.quantity) filter (where b.expiry_date < current_date), 0)::integer
    as expired_quantity,
  min(b.expiry_date) filter (where b.quantity > 0 and b.expiry_date >= current_date)
    as next_expiry,
  coalesce(sum(b.quantity) filter (where b.expiry_date >= current_date), 0) <= m.reorder_level
    as is_low_stock
from public.medicines m
left join public.inventory_batches b on b.medicine_id = m.id
group by m.id, m.reorder_level;

revoke all on public.medicine_stock from public, anon;
grant select on public.medicine_stock to authenticated;

commit;
