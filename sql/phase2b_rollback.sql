-- ROLLBACK for phase2b_stock_and_sales_functions.sql
-- Dropping columns deletes their data (sales.prescription_id, prescriptions.dispensed_at/by).
begin;
drop view if exists public.medicine_stock;
drop function if exists public.dispense_prescription(uuid, public.payment_method);
drop function if exists public.complete_sale(jsonb, uuid, public.payment_method, numeric, numeric);
drop function if exists public._create_sale(uuid, uuid, public.payment_method, uuid, jsonb, numeric, numeric);
drop function if exists public._take_stock(uuid, integer);
drop index if exists public.sales_one_completed_per_prescription;
alter table public.sales drop column if exists prescription_id;
alter table public.prescriptions drop column if exists dispensed_at, drop column if exists dispensed_by;
drop sequence if exists public.sale_number_seq;
commit;
