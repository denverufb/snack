-- PANTHER PANTRY: PAYMENT METHODS + CASH RECONCILIATION + POS
-- Run once in Supabase SQL Editor after your existing Snack Pass admin upgrade.
-- Does NOT alter historical purchase amounts, student balances or stock.
-- Classifies all EXISTING receipts as Cash one time, preserves future method choices,
-- and records the reported $234 physical cash amount as a dated count.
BEGIN;

-- === PAYMENTS_RECONCILIATION_RUN_ONCE.sql ===
-- PANTHER PANTRY: ONE-RUN PAYMENT & RECONCILIATION UPGRADE
-- Run in Supabase SQL Editor after the existing Snack Pass admin/finance migrations.
-- Keeps all historical student balances, purchases and reload amounts unchanged.
-- Historic reloads without known tender remain UNCLASSIFIED until reviewed.
-- === PAYMENT_TENDERS_UPGRADE.sql ===
-- PANTHER PANTRY PAYMENT METHODS, DIRECT SALES & RECONCILIATION
-- Run after the admin, finance and activity upgrades.
-- Does NOT change existing balances, purchases, inventory or financial history.
ALTER TABLE public.transactions
 ADD COLUMN IF NOT EXISTS payment_method text;
ALTER TABLE public.transactions
 DROP CONSTRAINT IF EXISTS transactions_payment_method_valid;
ALTER TABLE public.transactions
 ADD CONSTRAINT transactions_payment_method_valid
 CHECK (payment_method IS NULL OR payment_method IN ('cash','cash_app','stripe'));

ALTER TABLE public.pantry_tab_payments
 ADD COLUMN IF NOT EXISTS payment_method text;
ALTER TABLE public.pantry_tab_payments
 DROP CONSTRAINT IF EXISTS pantry_tab_payments_method_valid;
ALTER TABLE public.pantry_tab_payments
 ADD CONSTRAINT pantry_tab_payments_method_valid
 CHECK (payment_method IS NULL OR payment_method IN ('cash','cash_app','stripe'));

CREATE TABLE IF NOT EXISTS public.pantry_direct_sales (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 request_id uuid NOT NULL UNIQUE,
 student_id bigint REFERENCES public.students(id) ON DELETE SET NULL,
 snack_id bigint REFERENCES public.snacks(id) ON DELETE SET NULL,
 snack_name text NOT NULL,
 sale_amount numeric(12,2) NOT NULL CHECK(sale_amount>0),
 unit_cost_at_sale numeric(12,4),
 payment_method text NOT NULL CHECK(payment_method IN ('cash','cash_app','stripe')),
 staff_id uuid NOT NULL REFERENCES public.staff(id),
 created_at timestamptz NOT NULL DEFAULT now(),
 voided_at timestamptz
);
CREATE INDEX IF NOT EXISTS pantry_direct_sales_recent
 ON public.pantry_direct_sales(created_at DESC);
ALTER TABLE public.pantry_direct_sales ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.pantry_direct_sales FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.pantry_direct_sales TO authenticated;
DROP POLICY IF EXISTS direct_sales_viewers ON public.pantry_direct_sales;
CREATE POLICY direct_sales_viewers ON public.pantry_direct_sales
 FOR SELECT TO authenticated USING (
  public.is_pantry_admin()
  OR coalesce((public.get_pantry_role()->>'can_view_finances')::boolean,false)
 );

CREATE TABLE IF NOT EXISTS public.pantry_cash_counts (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 counted_amount numeric(12,2) NOT NULL CHECK(counted_amount>=0),
 counted_at timestamptz NOT NULL DEFAULT now(),
 note text NOT NULL DEFAULT '',
 staff_id uuid NOT NULL REFERENCES public.staff(id)
);
ALTER TABLE public.pantry_cash_counts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.pantry_cash_counts FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.pantry_cash_counts TO authenticated;
DROP POLICY IF EXISTS cash_counts_finance_viewers ON public.pantry_cash_counts;
CREATE POLICY cash_counts_finance_viewers ON public.pantry_cash_counts
 FOR SELECT TO authenticated USING (
  public.is_pantry_admin()
  OR coalesce((public.get_pantry_role()->>'can_view_finances')::boolean,false)
 );

CREATE TABLE IF NOT EXISTS public.pantry_payment_method_changes (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 transaction_id uuid NOT NULL REFERENCES public.transactions(id),
 previous_method text,
 new_method text NOT NULL,
 changed_at timestamptz NOT NULL DEFAULT now(),
 changed_by uuid NOT NULL REFERENCES public.staff(id)
);
ALTER TABLE public.pantry_payment_method_changes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.pantry_payment_method_changes FROM PUBLIC,anon,authenticated;

-- Staff may record actual payment by three methods; points are only added for
-- money collected. Manual point adjustments remain noncash by design.
CREATE OR REPLACE FUNCTION public.reload_points_tender(
 p_student_barcode text,p_points integer,p_payment_method text,
 p_request_id uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE st public.students; tx public.transactions;
BEGIN
 IF NOT public.is_staff() THEN RAISE EXCEPTION 'Staff access required'; END IF;
 IF p_points NOT BETWEEN 1 AND 500 OR p_request_id IS NULL
    OR p_payment_method NOT IN ('cash','cash_app','stripe')
 THEN RAISE EXCEPTION 'Enter valid payment method and 1-500 whole-dollar points'; END IF;
 SELECT * INTO tx FROM public.transactions WHERE request_id=p_request_id;
 IF FOUND THEN
  IF tx.kind<>'reload' THEN RAISE EXCEPTION 'Request ID used for a different operation'; END IF;
  RETURN jsonb_build_object('balance',tx.balance_after,'duplicate',true);
 END IF;
 SELECT * INTO st FROM public.students
 WHERE barcode=trim(coalesce(p_student_barcode,'')) FOR UPDATE;
 IF NOT FOUND OR NOT st.active THEN RAISE EXCEPTION 'Student not found or inactive'; END IF;
 UPDATE public.students SET points=points+p_points,updated_at=now()
 WHERE id=st.id RETURNING * INTO st;
 INSERT INTO public.transactions(
   request_id,kind,student_id,delta_points,balance_after,
   staff_id,note,payment_method
 ) VALUES(
   p_request_id,'reload',st.id,p_points,st.points,auth.uid(),
   'Payment confirmed: '||p_payment_method,p_payment_method
 );
 RETURN jsonb_build_object('balance',st.points,'method',p_payment_method,
   'duplicate',false);
END;
$fn$;

-- A direct cash/Cash App/Stripe sale skips prepaid points and records a
-- separate sale plus tender receipt. It decrements stock exactly once.
CREATE OR REPLACE FUNCTION public.record_direct_snack_sale(
 p_student_barcode text,p_snack_barcode text,p_payment_method text,
 p_request_id uuid,p_fbla boolean DEFAULT false
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE st public.students; sn public.snacks;
DECLARE existing public.pantry_direct_sales;
DECLARE price integer; record_id uuid;
BEGIN
 IF NOT public.is_staff() THEN RAISE EXCEPTION 'Staff access required'; END IF;
 IF p_request_id IS NULL OR p_payment_method NOT IN ('cash','cash_app','stripe') THEN
  RAISE EXCEPTION 'Select Cash, Cash App or Stripe payment'; END IF;
 SELECT * INTO existing FROM public.pantry_direct_sales WHERE request_id=p_request_id;
 IF FOUND THEN
  RETURN jsonb_build_object('duplicate',true,'charged',existing.sale_amount,
     'sale_id',existing.id,'method',existing.payment_method);
 END IF;
 SELECT * INTO st FROM public.students
 WHERE barcode=trim(coalesce(p_student_barcode,'')) FOR UPDATE;
 IF NOT FOUND OR NOT st.active THEN RAISE EXCEPTION 'Select an active student first'; END IF;
 SELECT * INTO sn FROM public.snacks
 WHERE barcode=trim(coalesce(p_snack_barcode,'')) FOR UPDATE;
 IF NOT FOUND OR NOT sn.active THEN RAISE EXCEPTION 'Snack not found or inactive'; END IF;
 IF sn.stock=0 THEN RAISE EXCEPTION 'Snack out of stock'; END IF;
 IF coalesce(p_fbla,false) THEN
  IF sn.fbla_price IS NULL THEN RAISE EXCEPTION 'FBLA price not set for snack'; END IF;
  price:=sn.fbla_price;
 ELSE price:=sn.price; END IF;
 IF sn.stock IS NOT NULL THEN
  UPDATE public.snacks SET stock=stock-1,updated_at=now()
  WHERE id=sn.id RETURNING * INTO sn;
 END IF;
 INSERT INTO public.pantry_direct_sales(
  request_id,student_id,snack_id,snack_name,sale_amount,
  unit_cost_at_sale,payment_method,staff_id
 ) VALUES (
  p_request_id,st.id,sn.id,sn.name,price,
  CASE WHEN sn.pack_size>0 AND sn.pack_cost IS NOT NULL
    THEN round(sn.pack_cost/sn.pack_size,4) ELSE NULL END,
  p_payment_method,auth.uid()
 ) RETURNING id INTO record_id;
 RETURN jsonb_build_object(
  'duplicate',false,'charged',price,'stock',sn.stock,
  'sale_id',record_id,'method',p_payment_method
 );
END;
$fn$;

-- An admin may classify documented older reloads, without changing their
-- original dollar amount or student balance. Every classification is audited.
CREATE OR REPLACE FUNCTION public.classify_past_reload(
 p_transaction_id uuid,p_method text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE tx public.transactions;
BEGIN
 IF NOT public.is_pantry_admin() THEN RAISE EXCEPTION 'Administrator only'; END IF;
 IF p_method NOT IN ('cash','cash_app','stripe')
 THEN RAISE EXCEPTION 'Invalid payment method'; END IF;
 SELECT * INTO tx FROM public.transactions
 WHERE id=p_transaction_id AND kind='reload' AND archived_at IS NULL
 FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Active reload not found'; END IF;
 IF tx.payment_method IS NOT DISTINCT FROM p_method THEN
  RETURN jsonb_build_object('changed',false);
 END IF;
 UPDATE public.transactions SET payment_method=p_method WHERE id=tx.id;
 INSERT INTO public.pantry_payment_method_changes(
   transaction_id,previous_method,new_method,changed_by
 ) VALUES(tx.id,tx.payment_method,p_method,auth.uid());
 RETURN jsonb_build_object('changed',true,'amount',tx.delta_points,'method',p_method);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.get_unclassified_reloads()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE result jsonb;
BEGIN
 IF NOT public.is_pantry_admin() THEN RAISE EXCEPTION 'Administrator only'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'id',t.id,'date',t.created_at,'student',coalesce(s.full_name,'Deleted student'),
   'amount',t.delta_points
 ) ORDER BY t.created_at DESC),'[]'::jsonb)
 INTO result
 FROM public.transactions t
 LEFT JOIN public.students s ON s.id=t.student_id
 WHERE t.kind='reload' AND t.archived_at IS NULL AND t.payment_method IS NULL;
 RETURN result;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.record_pantry_cash_count(
 p_amount numeric,p_note text DEFAULT ''
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE r public.pantry_cash_counts;
BEGIN
 IF NOT public.is_pantry_admin() THEN RAISE EXCEPTION 'Administrator only'; END IF;
 IF p_amount IS NULL OR p_amount<0 OR p_amount>100000
    OR round(p_amount,2)<>p_amount THEN
    RAISE EXCEPTION 'Enter cash count with up to two decimals';
 END IF;
 INSERT INTO public.pantry_cash_counts(counted_amount,note,staff_id)
 VALUES(p_amount,left(coalesce(p_note,''),300),auth.uid())
 RETURNING * INTO r;
 RETURN jsonb_build_object('count',r.counted_amount,'counted_at',r.counted_at);
END;
$fn$;

REVOKE ALL ON FUNCTION public.reload_points_tender(text,integer,text,uuid)
 FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.record_direct_snack_sale(text,text,text,uuid,boolean)
 FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.classify_past_reload(uuid,text)
 FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.get_unclassified_reloads()
 FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.record_pantry_cash_count(numeric,text)
 FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.reload_points_tender(text,integer,text,uuid)
 TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_direct_snack_sale(text,text,text,uuid,boolean)
 TO authenticated;
GRANT EXECUTE ON FUNCTION public.classify_past_reload(uuid,text)
 TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_unclassified_reloads()
 TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_pantry_cash_count(numeric,text)
 TO authenticated;

-- Tab payments also have a tender method, never assumed to be cash.
CREATE OR REPLACE FUNCTION public.record_admin_tab_payment_tender(
 p_amount numeric,p_payment_method text,p_request_id uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE sid bigint; debits numeric; paid numeric;
BEGIN
 IF NOT public.is_pantry_admin() THEN RAISE EXCEPTION 'Administrator only'; END IF;
 IF p_request_id IS NULL OR p_payment_method IS NULL
    OR p_payment_method NOT IN ('cash','cash_app','stripe')
    OR p_amount IS NULL OR p_amount<=0 OR p_amount>10000
    OR round(p_amount,2)<>p_amount THEN
  RAISE EXCEPTION 'Provide valid amount and payment method';
 END IF;
 PERFORM 1 FROM public.pantry_admin_settings WHERE singleton=1 FOR UPDATE;
 IF EXISTS(SELECT 1 FROM public.pantry_tab_payments WHERE request_id=p_request_id) THEN
  RETURN public.get_admin_account();
 END IF;
 SELECT admin_student_id INTO sid FROM public.pantry_admin_settings
 WHERE singleton=1;
 SELECT coalesce(sum(amount),0) INTO debits
 FROM public.pantry_tab_charges WHERE voided_at IS NULL;
 SELECT coalesce(sum(amount),0) INTO paid
 FROM public.pantry_tab_payments WHERE voided_at IS NULL;
 IF p_amount>debits-paid THEN
  RAISE EXCEPTION 'Payment exceeds outstanding tab balance';
 END IF;
 INSERT INTO public.pantry_tab_payments(
  request_id,admin_student_id,amount,staff_id,payment_method
 ) VALUES(p_request_id,sid,p_amount,auth.uid(),p_payment_method);
 RETURN public.get_admin_account();
END;
$fn$;

-- Keep existing barcode-verified admin removal behavior for direct sales.
CREATE OR REPLACE FUNCTION public.admin_remove_direct_sale(
 p_sale_id uuid,p_admin_barcode text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE v public.pantry_direct_sales;
BEGIN
 PERFORM public.require_pantry_admin_barcode(p_admin_barcode);
 UPDATE public.pantry_direct_sales
 SET voided_at=now()
 WHERE id=p_sale_id AND voided_at IS NULL
 RETURNING * INTO v;
 IF NOT FOUND THEN RAISE EXCEPTION 'Direct sale not found or already removed'; END IF;
 RETURN jsonb_build_object('removed',true,'id',v.id,'amount',v.sale_amount);
END;
$fn$;
REVOKE ALL ON FUNCTION public.record_admin_tab_payment_tender(numeric,text,uuid)
 FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.admin_remove_direct_sale(uuid,text)
 FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.record_admin_tab_payment_tender(numeric,text,uuid)
 TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_remove_direct_sale(uuid,text)
 TO authenticated;



-- === PAYMENT_REPORTS_UPGRADE.sql ===
-- Panther Pantry corrected sales and payment reporting.
-- RUN AFTER PAYMENT_TENDERS_UPGRADE.sql
-- Prepaid reloads are cash receipts, NOT merchandise revenue.
-- Manual point adjustments are NOT cash receipts.
CREATE OR REPLACE FUNCTION public.get_snack_finances()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE result jsonb;
BEGIN
 IF NOT public.is_staff() OR NOT (
  public.is_pantry_admin()
  OR coalesce((public.get_pantry_role()->>'can_view_finances')::boolean,false)
 ) THEN RAISE EXCEPTION 'Finance access required'; END IF;
 WITH sales AS (
   SELECT t.id,t.snack_id,
     coalesce(t.sale_price,-t.delta_points::numeric) AS revenue,
     coalesce(t.unit_cost_at_sale,
       CASE WHEN sn.pack_size>0 THEN round(sn.pack_cost/sn.pack_size,4) END) AS unit_cost,
     t.unit_cost_at_sale IS NULL
       AND sn.pack_size>0 AND sn.pack_cost IS NOT NULL AS estimated
   FROM public.transactions t
   LEFT JOIN public.snacks sn ON sn.id=t.snack_id
   WHERE t.kind='purchase' AND t.archived_at IS NULL
     AND NOT EXISTS (
      SELECT 1 FROM public.transactions r
      WHERE r.kind='refund' AND r.archived_at IS NULL
        AND r.related_transaction_id=t.id
     )
   UNION ALL
   SELECT c.id,c.snack_id,c.amount,c.unit_cost,false
   FROM public.pantry_tab_charges c
   WHERE c.voided_at IS NULL
   UNION ALL
   SELECT d.id,d.snack_id,d.sale_amount,
     coalesce(d.unit_cost_at_sale,
       CASE WHEN sn.pack_size>0 THEN round(sn.pack_cost/sn.pack_size,4) END),
     d.unit_cost_at_sale IS NULL
       AND sn.pack_size>0 AND sn.pack_cost IS NOT NULL
   FROM public.pantry_direct_sales d
   LEFT JOIN public.snacks sn ON sn.id=d.snack_id
   WHERE d.voided_at IS NULL
 ),
 totals AS (
  SELECT count(*)::integer AS units,
   coalesce(sum(revenue),0)::numeric AS revenue,
   coalesce(sum(unit_cost),0)::numeric AS costs,
   count(*) FILTER(WHERE unit_cost IS NULL)::integer AS unknown_cost_sales,
   count(*) FILTER(WHERE estimated)::integer AS legacy_sales
  FROM sales
 ),
 methods AS (
  SELECT t.delta_points::numeric AS amount,t.payment_method AS method
  FROM public.transactions t
  WHERE t.kind='reload' AND t.archived_at IS NULL
  UNION ALL
  SELECT d.sale_amount,d.payment_method
  FROM public.pantry_direct_sales d WHERE d.voided_at IS NULL
  UNION ALL
  SELECT p.amount,p.payment_method
  FROM public.pantry_tab_payments p WHERE p.voided_at IS NULL
 ),
 receipts AS (
  SELECT
   coalesce(sum(amount) FILTER(WHERE method='cash'),0)::numeric AS cash,
   coalesce(sum(amount) FILTER(WHERE method='cash_app'),0)::numeric AS cash_app,
   coalesce(sum(amount) FILTER(WHERE method='stripe'),0)::numeric AS stripe,
   coalesce(sum(amount) FILTER(WHERE method IS NULL),0)::numeric AS unclassified,
   coalesce(sum(amount),0)::numeric AS all_methods
  FROM methods
 ),
 reloads AS (
  SELECT coalesce(sum(delta_points),0)::numeric AS total
  FROM public.transactions WHERE kind='reload' AND archived_at IS NULL
 ),
 adjustments AS (
  SELECT
   coalesce(sum(delta_points) FILTER(WHERE delta_points>0),0)::numeric AS added,
   coalesce(-sum(delta_points) FILTER(WHERE delta_points<0),0)::numeric AS removed
  FROM public.transactions
  WHERE kind='adjustment' AND archived_at IS NULL
 ),
 tab AS (
  SELECT
   (SELECT coalesce(sum(amount),0) FROM public.pantry_tab_charges
     WHERE voided_at IS NULL)::numeric AS charges,
   (SELECT coalesce(sum(amount),0) FROM public.pantry_tab_payments
     WHERE voided_at IS NULL)::numeric AS payments
 ),
 direct AS (
  SELECT coalesce(sum(sale_amount),0)::numeric AS total,
         count(*)::integer AS units
  FROM public.pantry_direct_sales WHERE voided_at IS NULL
 ),
 outstanding AS (
  SELECT coalesce(sum(points),0)::numeric AS points
  FROM public.students WHERE active=true
 ),
 inventory AS (
  SELECT
   coalesce(sum(stock*pack_cost/nullif(pack_size,0)),0)::numeric AS cost,
   coalesce(sum(stock*price),0)::numeric AS retail,
   count(*) FILTER(
    WHERE stock IS NULL OR pack_cost IS NULL OR pack_size IS NULL
   )::integer AS unvalued
  FROM public.snacks WHERE active=true
 ),
 last_count AS (
  SELECT counted_amount,counted_at FROM public.pantry_cash_counts
  ORDER BY counted_at DESC,id DESC LIMIT 1
 ),
 popularity AS (
  SELECT sn.id,sn.name,sn.barcode,sn.stock,sn.price,sn.fbla_price,
   sn.pack_cost,sn.pack_size,count(s.id)::integer AS sold,
   coalesce(sum(s.revenue),0)::numeric AS revenue,
   coalesce(sum(s.unit_cost),0)::numeric AS cost_sold,
   count(s.id) FILTER(WHERE s.unit_cost IS NULL)::integer AS unknown_cost_sales
  FROM public.snacks sn LEFT JOIN sales s ON s.snack_id=sn.id
  GROUP BY sn.id
 ),
 products AS (
  SELECT coalesce(jsonb_agg(jsonb_build_object(
   'id',id,'name',name,'barcode',barcode,'stock',stock,'price',price,
   'fbla_price',fbla_price,'pack_cost',pack_cost,'pack_size',pack_size,
   'sold',sold,'revenue',round(revenue,2),
   'gross_profit',round(revenue-cost_sold,2),
   'unknown_cost_sales',unknown_cost_sales
  ) ORDER BY sold DESC,name),'[]'::jsonb) AS rows
  FROM popularity
 )
 SELECT jsonb_build_object(
  'units_sold',totals.units,'sales_revenue',round(totals.revenue,2),
  'cost_of_goods',round(totals.costs,2),
  'gross_profit',round(totals.revenue-totals.costs,2),
  'unknown_cost_sales',totals.unknown_cost_sales,
  'estimated_legacy_sales',totals.legacy_sales,
  'reload_cash',round(reloads.total,2),
  'reload_total',round(reloads.total,2),
  'cash_received',round(receipts.cash,2),
  'cash_app_received',round(receipts.cash_app,2),
  'stripe_received',round(receipts.stripe,2),
  'unclassified_received',round(receipts.unclassified,2),
  'all_payments_received',round(receipts.all_methods,2),
  'manual_points_added',adjustments.added,
  'manual_points_removed',adjustments.removed,
  'prepaid_points_outstanding',outstanding.points,
  'direct_sales_amount',round(direct.total,2),
  'direct_sales_units',direct.units,
  'tab_charges',round(tab.charges,2),
  'tab_payments',round(tab.payments,2),
  'tab_balance',round(tab.charges-tab.payments,2),
  'inventory_cost',round(inventory.cost,2),
  'inventory_retail',round(inventory.retail,2),
  'unvalued_products',inventory.unvalued,
  'last_cash_count',(SELECT counted_amount FROM last_count),
  'last_cash_count_at',(SELECT counted_at FROM last_count),
  'products',products.rows
 ) INTO result
 FROM totals CROSS JOIN receipts CROSS JOIN reloads
 CROSS JOIN adjustments CROSS JOIN tab CROSS JOIN direct
 CROSS JOIN outstanding CROSS JOIN inventory CROSS JOIN products;
 RETURN result;
END;
$fn$;

REVOKE ALL ON FUNCTION public.get_snack_finances() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_snack_finances() TO authenticated;



-- === LIQUID_CASH_234_RUN_ONCE.sql ===
-- Panther Pantry: reconcile previously recorded money as cash.
-- RUN AFTER PAYMENTS_RECONCILIATION_RUN_ONCE.sql.
-- Historical reloads, direct receipts and tab payments are classified as
-- Cash ONLY ONCE. No transaction amount, student balance, sale, or stock changes.
-- User-reported physical cash count of $234 is recorded separately as a snapshot.
CREATE SCHEMA IF NOT EXISTS snack_private;
CREATE TABLE IF NOT EXISTS snack_private.pantry_setup_runs (
  name text PRIMARY KEY,
  completed_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON snack_private.pantry_setup_runs FROM PUBLIC,anon,authenticated;

DO $fix$
DECLARE
  previous_count integer;
  admin_id uuid;
  rec record;
BEGIN
  IF EXISTS(SELECT 1 FROM snack_private.pantry_setup_runs
    WHERE name='legacy_receipts_cash_and_drawer_234_20261130')
  THEN
    RAISE NOTICE 'Opening cash classification already applied. No changes made.';
    RETURN;
  END IF;
  SELECT id INTO admin_id FROM public.staff
    WHERE role='admin' AND active=true LIMIT 1;
  IF admin_id IS NULL THEN
    RAISE EXCEPTION 'An active administrator staff record is required';
  END IF;
  FOR rec IN
    SELECT id,payment_method FROM public.transactions
    WHERE kind='reload' AND archived_at IS NULL
      AND payment_method IS DISTINCT FROM 'cash'
  LOOP
    INSERT INTO public.pantry_payment_method_changes(
      transaction_id,previous_method,new_method,changed_by
    ) VALUES(rec.id,rec.payment_method,'cash',admin_id);
  END LOOP;
  UPDATE public.transactions SET payment_method='cash'
    WHERE kind='reload' AND archived_at IS NULL
      AND payment_method IS DISTINCT FROM 'cash';
  GET DIAGNOSTICS previous_count=ROW_COUNT;
  UPDATE public.pantry_direct_sales SET payment_method='cash'
    WHERE voided_at IS NULL AND payment_method<>'cash';
  UPDATE public.pantry_tab_payments SET payment_method='cash'
    WHERE voided_at IS NULL AND payment_method IS DISTINCT FROM 'cash';

  INSERT INTO public.pantry_cash_counts(
    counted_amount,note,staff_id
  ) VALUES(
    234.00,
    'Administrator-reported opening liquid cash count: $234.00, not a new receipt or sale',
    admin_id
  );

  INSERT INTO snack_private.pantry_setup_runs(name)
    VALUES('legacy_receipts_cash_and_drawer_234_20261130');
  RAISE NOTICE 'Classified % existing reloads as Cash and recorded a separate $234 physical cash count.',previous_count;
END;
$fix$;

-- The counted cash is a snapshot; subsequent recorded cash receipts increase
-- the estimate. There is no inferred payout/expense. Take a new physical count
-- after any withdrawals, expenses, or deposits.
CREATE OR REPLACE FUNCTION public.get_pantry_liquid_cash()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE last_count public.pantry_cash_counts; incoming numeric:=0;
BEGIN
 IF NOT public.is_staff() OR NOT (
  public.is_pantry_admin()
  OR coalesce((public.get_pantry_role()->>'can_view_finances')::boolean,false)
 ) THEN RAISE EXCEPTION 'Finance access required'; END IF;
 SELECT * INTO last_count FROM public.pantry_cash_counts
 ORDER BY counted_at DESC,id DESC LIMIT 1;
 IF NOT FOUND THEN
   RETURN jsonb_build_object('available',false,'liquid_cash',null);
 END IF;
 SELECT coalesce(sum(received),0) INTO incoming
 FROM (
  SELECT delta_points::numeric AS received
  FROM public.transactions WHERE kind='reload'
   AND archived_at IS NULL AND payment_method='cash'
   AND created_at>last_count.counted_at
  UNION ALL
  SELECT sale_amount FROM public.pantry_direct_sales
    WHERE payment_method='cash' AND voided_at IS NULL
      AND created_at>last_count.counted_at
  UNION ALL
  SELECT amount FROM public.pantry_tab_payments
    WHERE payment_method='cash' AND voided_at IS NULL
      AND created_at>last_count.counted_at
 ) x;
 RETURN jsonb_build_object(
  'available',true,'last_count',last_count.counted_amount,
  'last_count_at',last_count.counted_at,
  'cash_since_count',round(incoming,2),
  'liquid_cash',round(last_count.counted_amount+incoming,2)
 );
END;
$fn$;
REVOKE ALL ON FUNCTION public.get_pantry_liquid_cash() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_pantry_liquid_cash() TO authenticated;

COMMIT;
