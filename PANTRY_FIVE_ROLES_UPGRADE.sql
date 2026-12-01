-- Panther Pantry role-based access, five role tiers.
-- RUN ONCE after ADMIN_UPGRADE_RUN_ONCE.sql, upgrade_cashier_accounts.sql,
-- upgrade_krish_activity_finances.sql (if used), and the latest payment upgrades.
-- Does not delete students, staff accounts, transactions, or stock.
BEGIN;

DO $pre$
BEGIN
 IF to_regprocedure('public.is_pantry_admin()') IS NULL
    OR to_regprocedure('public.get_snack_finances()') IS NULL
    OR to_regprocedure('public.get_admin_cashiers()') IS NULL THEN
  RAISE EXCEPTION 'Install the existing admin, finance and cashier migrations first';
 END IF;
END
$pre$;

ALTER TABLE public.staff DROP CONSTRAINT IF EXISTS staff_role_check;
ALTER TABLE public.staff ADD CONSTRAINT staff_role_check
 CHECK (role IN ('admin','staff','cashier','finance','stocker','finance_viewer'));
ALTER TABLE public.staff ALTER COLUMN role SET DEFAULT 'cashier';

-- Preserve the old special Finance/Activity permission for an existing staff
-- member (including Krish), if the prior permission table was installed.
DO $legacy$
BEGIN
 IF to_regclass('public.pantry_staff_permissions') IS NOT NULL THEN
  UPDATE public.staff s SET role='finance'
  FROM public.pantry_staff_permissions p
  WHERE s.id=p.staff_id AND s.role='staff'
    AND p.can_view_activity AND p.can_view_finances;
 END IF;
 UPDATE public.staff SET role='cashier' WHERE role='staff';
END
$legacy$;

CREATE OR REPLACE FUNCTION public.can_pantry_checkout()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
 SELECT EXISTS (
  SELECT 1 FROM public.staff WHERE id=auth.uid() AND active
     AND role IN ('admin','cashier','staff')
 );
$fn$;
CREATE OR REPLACE FUNCTION public.can_pantry_stock()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
 SELECT EXISTS (
  SELECT 1 FROM public.staff WHERE id=auth.uid() AND active
     AND role IN ('admin','stocker')
 );
$fn$;
CREATE OR REPLACE FUNCTION public.can_pantry_activity()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
 SELECT EXISTS (
  SELECT 1 FROM public.staff WHERE id=auth.uid() AND active
     AND role IN ('admin','finance','stocker')
 );
$fn$;
CREATE OR REPLACE FUNCTION public.can_pantry_full_finances()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
 SELECT EXISTS (
  SELECT 1 FROM public.staff WHERE id=auth.uid() AND active
     AND role IN ('admin','finance')
 );
$fn$;
CREATE OR REPLACE FUNCTION public.can_pantry_finance_summary()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
 SELECT EXISTS (
  SELECT 1 FROM public.staff WHERE id=auth.uid() AND active
     AND role IN ('admin','finance','finance_viewer')
 );
$fn$;
REVOKE ALL ON FUNCTION public.can_pantry_checkout(),public.can_pantry_stock(),
 public.can_pantry_activity(),public.can_pantry_full_finances(),
 public.can_pantry_finance_summary() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.can_pantry_checkout(),public.can_pantry_stock(),
 public.can_pantry_activity(),public.can_pantry_full_finances(),
 public.can_pantry_finance_summary() TO authenticated;

CREATE OR REPLACE FUNCTION public.get_pantry_role()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE current_role text;
BEGIN
 SELECT s.role INTO current_role FROM public.staff s
 WHERE s.id=auth.uid() AND s.active;
 IF current_role IS NULL THEN RAISE EXCEPTION 'Active staff account required'; END IF;
 RETURN jsonb_build_object(
  'role',CASE WHEN current_role='staff' THEN 'cashier' ELSE current_role END,
  'can_checkout',public.can_pantry_checkout(),
  'can_view_students',(current_role IN ('admin','cashier','staff')),
  'can_view_snacks',(current_role IN ('admin','stocker')),
  'can_manage_stock',public.can_pantry_stock(),
  'can_view_activity',public.can_pantry_activity(),
  'can_view_finances',public.can_pantry_full_finances(),
  'can_view_finance_summary',public.can_pantry_finance_summary()
 );
END;
$fn$;

-- Compatibility with earlier Krish read-only permissions and finance RPC
-- versions. Those older functions used the former 'staff' role for access.
CREATE OR REPLACE FUNCTION public.can_view_pantry_activity()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
 SELECT public.can_pantry_activity();
$fn$;
CREATE OR REPLACE FUNCTION public.can_view_pantry_finances()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
 SELECT public.can_pantry_full_finances();
$fn$;
REVOKE ALL ON FUNCTION public.can_view_pantry_activity(),
 public.can_view_pantry_finances() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.can_view_pantry_activity(),
 public.can_view_pantry_finances() TO authenticated;

DO $financeGuard$
DECLARE f regprocedure; original text; revised text;
BEGIN
 f:=to_regprocedure('public.get_snack_finances()');
 IF f IS NULL THEN RAISE EXCEPTION 'Finance report function is missing'; END IF;
 original:=pg_get_functiondef(f::oid);
 revised:=replace(original,
  'IF NOT public.is_pantry_admin() THEN',
  'IF NOT public.can_pantry_full_finances() THEN');
 revised:=replace(revised,
  'IF NOT public.can_view_pantry_finances() THEN',
  'IF NOT public.can_pantry_full_finances() THEN');
 IF revised<>original THEN EXECUTE revised; END IF;
END;
$financeGuard$;

-- Read-only users must not retrieve the whole student register or raw
-- inventory rows through the REST API. All cashier mutations stay in RPCs.
DROP POLICY IF EXISTS staff_students_read ON public.students;
DROP POLICY IF EXISTS staff_snacks_read ON public.snacks;
DROP POLICY IF EXISTS staff_transactions_read ON public.transactions;
DROP POLICY IF EXISTS admin_transactions_read ON public.transactions;
DROP POLICY IF EXISTS pantry_activity_transactions_read ON public.transactions;
DROP POLICY IF EXISTS pantry_role_students_read ON public.students;
DROP POLICY IF EXISTS pantry_role_snacks_read ON public.snacks;
DROP POLICY IF EXISTS pantry_role_transactions_read ON public.transactions;
CREATE POLICY pantry_role_students_read ON public.students FOR SELECT TO authenticated
 USING (public.can_pantry_checkout() OR public.can_pantry_activity());
CREATE POLICY pantry_role_snacks_read ON public.snacks FOR SELECT TO authenticated
 USING (public.can_pantry_checkout() OR public.can_pantry_stock()
        OR public.can_pantry_activity() OR public.can_pantry_full_finances());
CREATE POLICY pantry_role_transactions_read ON public.transactions FOR SELECT TO authenticated
 USING (public.can_pantry_activity());

-- Payment receipt / admin tab tables retain their server-side restrictions.
DROP POLICY IF EXISTS direct_sales_viewers ON public.pantry_direct_sales;
CREATE POLICY direct_sales_viewers ON public.pantry_direct_sales
 FOR SELECT TO authenticated USING (public.can_pantry_activity());
DROP POLICY IF EXISTS cash_counts_finance_viewers ON public.pantry_cash_counts;
CREATE POLICY cash_counts_finance_viewers ON public.pantry_cash_counts
 FOR SELECT TO authenticated USING (public.can_pantry_full_finances());

-- Update older SECURITY DEFINER checkout and inventory RPCs in place. This
-- prevents a stocker or finance-only login from calling checkout endpoints
-- manually even though those users are still valid staff members.
DO $restrict$
DECLARE signature text; source_sql text; checked_sql text; f regprocedure;
BEGIN
 FOREACH signature IN ARRAY ARRAY[
  'public.checkout_snack(text,text,uuid)',
  'public.checkout_snack_v2(text,text,uuid,boolean)',
  'public.reload_points(text,integer,text,uuid)',
  'public.reload_points_custom(text,integer,text,uuid)',
  'public.reload_points_tender(text,integer,text,uuid)',
  'public.record_direct_snack_sale(text,text,text,uuid,boolean)',
  'public.save_student(text,text)'
 ] LOOP
  f:=to_regprocedure(signature);
  IF f IS NULL THEN RAISE EXCEPTION 'Missing essential cashier function: %',signature; END IF;
  source_sql:=pg_get_functiondef(f::oid);
  checked_sql:=replace(source_sql,
    'IF NOT public.is_staff() THEN',
    'IF NOT public.can_pantry_checkout() THEN');
  checked_sql:=replace(checked_sql,
    'if not public.is_staff() then',
    'if not public.can_pantry_checkout() then');
  IF checked_sql=source_sql THEN
   RAISE EXCEPTION 'Cannot find cashier permission check in %',signature;
  END IF;
  EXECUTE checked_sql;
 END LOOP;

 -- Stockers may count products, but cannot change price, pack costs,
 -- barcode, student balances, or remove anything.
 f:=to_regprocedure('public.set_snack_stock_count(text,integer)');
 IF f IS NULL THEN RAISE EXCEPTION 'Missing stock count function'; END IF;
 source_sql:=pg_get_functiondef(f::oid);
 checked_sql:=replace(source_sql,'public.is_pantry_admin()',
    'public.can_pantry_stock()');
 checked_sql:=replace(checked_sql,'public.is_staff()',
    'public.can_pantry_stock()');
 IF checked_sql=source_sql THEN RAISE EXCEPTION 'Stock count guard not found'; END IF;
 EXECUTE checked_sql;
END;
$restrict$;

-- Keep the existing administrator as the only privileged account.
-- Staff role assignment requires an active administrator session.
CREATE OR REPLACE FUNCTION public.set_pantry_staff_role(
 p_staff_id uuid,p_role text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE changed public.staff;
BEGIN
 IF NOT public.is_pantry_admin() THEN RAISE EXCEPTION 'Administrator only'; END IF;
 IF p_staff_id IS NULL OR p_role NOT IN
  ('cashier','finance','stocker','finance_viewer') THEN
  RAISE EXCEPTION 'Select Cashier, Finance, Stocker or Finance Viewer';
 END IF;
 UPDATE public.staff SET role=p_role
 WHERE id=p_staff_id AND role<>'admin'
 RETURNING * INTO changed;
 IF NOT FOUND THEN RAISE EXCEPTION 'Account not found or cannot change administrator'; END IF;
 RETURN jsonb_build_object('id',changed.id,'role',changed.role,'active',changed.active);
END;
$fn$;

-- Adjust the existing staff administration reports and enable/disable controls
-- so they work across every non-administrator role.
DO $staffAdmin$
DECLARE p regprocedure; old_sql text; updated text; signature text;
BEGIN
 FOREACH signature IN ARRAY ARRAY[
  'public.get_admin_cashiers()',
  'public.get_admin_cashier_purchases(uuid,integer)',
  'public.set_cashier_active(uuid,boolean)',
  'public.enforce_active_cashier_limit()'
 ] LOOP
  p:=to_regprocedure(signature);
  IF p IS NULL THEN RAISE EXCEPTION 'Missing account manager function: %',signature; END IF;
  old_sql:=pg_get_functiondef(p::oid);
  updated:=replace(old_sql, $$role='staff'$$, $$role<>'admin'$$);
  updated:=replace(updated, $$role = 'staff'$$, $$role <> 'admin'$$);
  updated:=replace(updated, $$NEW.role='staff'$$, $$NEW.role<>'admin'$$);
  updated:=replace(updated, $$OLD.role='staff'$$, $$OLD.role<>'admin'$$);
  IF updated=old_sql THEN
   RAISE EXCEPTION 'Could not adapt account manager permissions: %',signature;
  END IF;
  IF signature='public.get_admin_cashiers()' THEN
   updated:=replace(updated,
    $$'id',id,'display_name',display_name,'email',email,'active',active$$,
    $$'id',id,'display_name',display_name,'email',email,'role',role,'active',active$$);
   updated:=replace(updated,
    $$SELECT s.id,s.display_name,s.email,s.active,s.created_at$$,
    $$SELECT s.id,s.display_name,s.email,s.role,s.active,s.created_at$$);
  END IF;
  EXECUTE updated;
 END LOOP;
END;
$staffAdmin$;

-- Finance-only summary: no account editing, student names or transaction IDs.
-- Activity is provided as read-only recent transaction snippets.
CREATE OR REPLACE FUNCTION public.get_pantry_finance_overview()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE report jsonb;
BEGIN
 IF NOT public.can_pantry_finance_summary() THEN RAISE EXCEPTION 'Finance viewer access required'; END IF;
 WITH sales AS (
  SELECT t.created_at,coalesce(n.name,'Snack') AS snack_name,
   coalesce(t.sale_price,(-t.delta_points)::numeric) AS revenue,
   coalesce(t.unit_cost_at_sale,
      CASE WHEN n.pack_size>0 THEN n.pack_cost/n.pack_size ELSE NULL END) AS unit_cost,
   'Points'::text AS tender
  FROM public.transactions t LEFT JOIN public.snacks n ON n.id=t.snack_id
  WHERE t.kind='purchase' AND t.archived_at IS NULL
   AND NOT EXISTS(
    SELECT 1 FROM public.transactions r
    WHERE r.kind='refund' AND r.archived_at IS NULL AND r.related_transaction_id=t.id
   )
  UNION ALL
  SELECT c.created_at,c.snack_name,c.amount,c.unit_cost,'Tab'
  FROM public.pantry_tab_charges c WHERE c.voided_at IS NULL
  UNION ALL
  SELECT d.created_at,d.snack_name,d.sale_amount,
   coalesce(d.unit_cost_at_sale,
     CASE WHEN n.pack_size>0 THEN n.pack_cost/n.pack_size END),
   CASE d.payment_method
    WHEN 'cash' THEN 'Cash' WHEN 'cash_app' THEN 'Cash App'
    WHEN 'stripe' THEN 'Stripe' ELSE 'Unknown' END
  FROM public.pantry_direct_sales d
  LEFT JOIN public.snacks n ON n.id=d.snack_id WHERE d.voided_at IS NULL
 ),
 totals AS (
  SELECT count(*) AS units,coalesce(sum(revenue),0) AS revenue,
     coalesce(sum(unit_cost),0) AS cogs,
     count(*) FILTER(WHERE unit_cost IS NULL) AS uncosted
  FROM sales
 ),
 inventory AS (
  SELECT coalesce(sum(stock*price),0) AS retail,
   count(*) FILTER (WHERE stock IS NULL) AS untracked
  FROM public.snacks WHERE active
 ),
 payments AS (
  SELECT delta_points::numeric AS amount,payment_method AS tender
  FROM public.transactions WHERE kind='reload' AND archived_at IS NULL
  UNION ALL
  SELECT sale_amount,payment_method FROM public.pantry_direct_sales
  WHERE voided_at IS NULL
  UNION ALL
  SELECT amount,payment_method FROM public.pantry_tab_payments
  WHERE voided_at IS NULL
 ),
 method_totals AS (
  SELECT
   coalesce(sum(amount) FILTER(WHERE tender='cash'),0) AS cash,
   coalesce(sum(amount) FILTER(WHERE tender='cash_app'),0) AS cash_app,
   coalesce(sum(amount) FILTER(WHERE tender='stripe'),0) AS stripe,
   coalesce(sum(amount) FILTER(WHERE tender IS NULL),0) AS unknown
  FROM payments
 ),
 count_snapshot AS (
  SELECT counted_amount,counted_at FROM public.pantry_cash_counts
  ORDER BY counted_at DESC,id DESC LIMIT 1
 ),
 recent AS (
  SELECT created_at,snack_name AS label,revenue AS amount,tender AS method
   FROM sales
  UNION ALL
  SELECT created_at,'Point reload',delta_points::numeric,
   CASE payment_method WHEN 'cash' THEN 'Cash'
    WHEN 'cash_app' THEN 'Cash App' WHEN 'stripe' THEN 'Stripe'
    ELSE 'Unknown' END
  FROM public.transactions
  WHERE kind='reload' AND archived_at IS NULL
 ),
 recent_json AS (
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'date',created_at,'item',label,'amount',round(amount,2),'method',method
  ) ORDER BY created_at DESC),'[]'::jsonb) AS rows
  FROM (SELECT * FROM recent ORDER BY created_at DESC LIMIT 30) r
 )
 SELECT jsonb_build_object(
  'units_sold',totals.units,
  'snack_sales',round(totals.revenue,2),
  'gross_profit',round(totals.revenue-totals.cogs,2),
  'cost_of_goods',round(totals.cogs,2),
  'uncosted_sales',totals.uncosted,
  'stock_selling_value',round(inventory.retail,2),
  'untracked_stock_count',inventory.untracked,
  'cash_received',round(method_totals.cash,2),
  'cash_app_received',round(method_totals.cash_app,2),
  'stripe_received',round(method_totals.stripe,2),
  'unclassified_received',round(method_totals.unknown,2),
  'last_cash_count',(SELECT counted_amount FROM count_snapshot),
  'last_cash_count_at',(SELECT counted_at FROM count_snapshot),
  'activity',recent_json.rows
 ) INTO report
 FROM totals CROSS JOIN inventory CROSS JOIN method_totals CROSS JOIN recent_json;
 RETURN report;
END;
$fn$;

REVOKE ALL ON FUNCTION public.get_pantry_role(),
 public.set_pantry_staff_role(uuid,text),public.get_pantry_finance_overview()
 FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_pantry_role(),
 public.set_pantry_staff_role(uuid,text),public.get_pantry_finance_overview()
 TO authenticated;

COMMIT;

SELECT display_name,role,active FROM public.staff ORDER BY role,display_name;
