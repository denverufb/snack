-- Reconcile real Cash App payments and separate administrator tab consumption.
-- Run AFTER: PANTRY_PNL_AND_SCHOOL_RUN_ONCE.sql and RESTORE_ADMIN_AND_CUSTOM_ACCESS.sql.
-- Changes existing receipts' method ONLY on explicit administrator confirmation.
-- No guesses, fake deposits, stock resets or student-balance changes.
-- Backdated classifications before the latest physical cash count do not rewrite
-- that actual physical count. Get a new cash count after unexplained withdrawals.
BEGIN;

-- Historic payment-method corrections are auditable. This table does not
-- duplicate receipts, sales, inventory or point reloads.
CREATE TABLE IF NOT EXISTS public.pantry_receipt_corrections (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 receipt_kind text NOT NULL CHECK (receipt_kind IN ('reload','direct_sale')),
 receipt_id uuid NOT NULL,
 previous_method text,
 new_method text NOT NULL CHECK (new_method IN ('cash','cash_app','stripe')),
 evidence_note text NOT NULL CHECK(length(btrim(evidence_note))>=4),
 changed_by uuid NOT NULL REFERENCES public.staff(id),
 changed_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS pantry_receipt_corrections_recent
 ON public.pantry_receipt_corrections(changed_at DESC);
ALTER TABLE public.pantry_receipt_corrections ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.pantry_receipt_corrections FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.get_pantry_receipts_for_review(p_day date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE answer jsonb;
BEGIN
 IF NOT public.is_pantry_admin() THEN RAISE EXCEPTION 'Administrator only'; END IF;
 IF p_day IS NULL OR p_day<date '2020-01-01' OR p_day>current_date+1
 THEN RAISE EXCEPTION 'Select a valid transaction date'; END IF;
 WITH receipts AS (
  SELECT 'reload'::text AS receipt_kind,t.id AS receipt_id,t.created_at,
    coalesce(s.full_name,'Unknown student') AS student,
    'Points reload'::text AS description,
    t.delta_points::numeric AS amount,t.payment_method
  FROM public.transactions t LEFT JOIN public.students s ON s.id=t.student_id
  WHERE t.kind='reload' AND t.archived_at IS NULL
   AND (t.created_at AT TIME ZONE 'America/Chicago')::date=p_day
  UNION ALL
  SELECT 'direct_sale',d.id,d.created_at,
   coalesce(s.full_name,'Unknown student'),d.snack_name,
   d.sale_amount,d.payment_method
  FROM public.pantry_direct_sales d
  LEFT JOIN public.students s ON s.id=d.student_id
  WHERE d.voided_at IS NULL
   AND (d.created_at AT TIME ZONE 'America/Chicago')::date=p_day
 ),
 latest_note AS (
  SELECT DISTINCT ON (receipt_kind,receipt_id)
     receipt_kind,receipt_id,evidence_note,changed_at
  FROM public.pantry_receipt_corrections
  ORDER BY receipt_kind,receipt_id,changed_at DESC
 )
 SELECT jsonb_build_object(
  'date',p_day,
  'recorded_total',coalesce((SELECT sum(amount) FROM receipts),0),
  'cash_app_total',coalesce((SELECT sum(amount) FROM receipts WHERE payment_method='cash_app'),0),
  'cash_total',coalesce((SELECT sum(amount) FROM receipts WHERE payment_method='cash'),0),
  'records',coalesce(jsonb_agg(jsonb_build_object(
    'kind',r.receipt_kind,'id',r.receipt_id,'date',r.created_at,
    'student',r.student,'item',r.description,'amount',r.amount,
    'payment_method',r.payment_method,'evidence',n.evidence_note
  ) ORDER BY r.created_at DESC) FILTER (WHERE r.receipt_id IS NOT NULL),'[]'::jsonb)
 ) INTO answer
 FROM receipts r LEFT JOIN latest_note n
 ON n.receipt_kind=r.receipt_kind AND n.receipt_id=r.receipt_id;
 RETURN answer;
END;
$fn$;

-- Reclassification updates an existing receipt only, never adds revenue.
-- Require a real source (e.g. Cash App statement time, sender and amount).
CREATE OR REPLACE FUNCTION public.correct_pantry_receipt_method(
 p_kind text,p_id uuid,p_method text,p_evidence text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE prior text; amount_paid numeric; valid boolean:=false;
BEGIN
 IF NOT public.is_pantry_admin() THEN RAISE EXCEPTION 'Administrator only'; END IF;
 IF p_kind NOT IN ('reload','direct_sale') OR
    p_method NOT IN ('cash','cash_app','stripe') OR
    p_id IS NULL OR length(btrim(coalesce(p_evidence,'')))<4 THEN
  RAISE EXCEPTION 'Provide receipt type, payment method and documented evidence';
 END IF;
 IF p_kind='reload' THEN
  SELECT payment_method,delta_points INTO prior,amount_paid
  FROM public.transactions WHERE id=p_id AND kind='reload' AND archived_at IS NULL
  FOR UPDATE;
  valid:=found;
  IF NOT valid THEN RAISE EXCEPTION 'Reload not found'; END IF;
  IF prior IS DISTINCT FROM p_method THEN
   UPDATE public.transactions SET payment_method=p_method WHERE id=p_id;
   INSERT INTO public.pantry_payment_method_changes(
     transaction_id,previous_method,new_method,changed_by
   ) VALUES(p_id,prior,p_method,auth.uid());
  END IF;
 ELSE
  SELECT payment_method,sale_amount INTO prior,amount_paid
  FROM public.pantry_direct_sales WHERE id=p_id AND voided_at IS NULL FOR UPDATE;
  valid:=found;
  IF NOT valid THEN RAISE EXCEPTION 'Direct sale not found'; END IF;
  IF prior IS DISTINCT FROM p_method THEN
   UPDATE public.pantry_direct_sales SET payment_method=p_method WHERE id=p_id;
  END IF;
 END IF;
 IF prior IS DISTINCT FROM p_method THEN
  INSERT INTO public.pantry_receipt_corrections(
   receipt_kind,receipt_id,previous_method,new_method,evidence_note,changed_by
  ) VALUES(p_kind,p_id,prior,p_method,left(btrim(p_evidence),500),auth.uid());
 END IF;
 RETURN jsonb_build_object('changed',prior IS DISTINCT FROM p_method,
  'amount',amount_paid,'previous_method',prior,'new_method',p_method);
END;
$fn$;

-- Cash App wallet balance is a separately verified snapshot.
-- The $105 the administrator recalls from 2026-11-30 is NOT inserted
-- automatically, because it could mean balance or receipts and may have changed.
CREATE TABLE IF NOT EXISTS public.pantry_cashapp_balance_counts (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 counted_amount numeric(12,2) NOT NULL CHECK(counted_amount>=0),
 note text NOT NULL DEFAULT '',
 counted_at timestamptz NOT NULL DEFAULT now(),
 staff_id uuid NOT NULL REFERENCES public.staff(id)
);
CREATE INDEX IF NOT EXISTS pantry_cashapp_balance_latest
 ON public.pantry_cashapp_balance_counts(counted_at DESC);
ALTER TABLE public.pantry_cashapp_balance_counts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.pantry_cashapp_balance_counts FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.record_pantry_cashapp_balance(p_amount numeric,p_note text DEFAULT '')
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE r public.pantry_cashapp_balance_counts;
BEGIN
 IF NOT public.is_pantry_admin() THEN RAISE EXCEPTION 'Administrator only'; END IF;
 IF p_amount IS NULL OR p_amount<0 OR p_amount>100000 OR
    round(p_amount,2)<>p_amount THEN
  RAISE EXCEPTION 'Enter the verified CURRENT Cash App balance with 2 decimals';
 END IF;
 INSERT INTO public.pantry_cashapp_balance_counts(counted_amount,note,staff_id)
 VALUES(p_amount,left(coalesce(p_note,''),250),auth.uid()) RETURNING * INTO r;
 RETURN jsonb_build_object('amount',r.counted_amount,'as_of',r.counted_at);
END;
$fn$;

-- Excludes the personal tab from operating revenue, COGS and liquidity.
-- Those items already decrement stock in checkout_snack_v2; no backfill
-- or second inventory decrement is performed here.
CREATE OR REPLACE FUNCTION public.get_snack_finances()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE result jsonb;
BEGIN
 IF NOT (public.is_pantry_admin() OR public.can_pantry_full_finances()) THEN RAISE EXCEPTION 'Finance access required'; END IF;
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
 IF NOT public.is_pantry_admin() THEN
  result := result - 'tab_charges' - 'tab_payments' - 'tab_balance';
 END IF;
 RETURN result;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.get_pantry_pnl(p_period text DEFAULT 'all')
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE result jsonb; start_at timestamptz;
BEGIN
 IF NOT (public.is_pantry_admin() OR public.can_pantry_full_finances()
   OR public.can_pantry_finance_summary()) THEN
  RAISE EXCEPTION 'Financial reporting access required';
 END IF;
 IF p_period NOT IN ('all','month') OR p_period IS NULL THEN
  RAISE EXCEPTION 'Choose all-time or this month';
 END IF;
 start_at:=CASE WHEN p_period='month'
  THEN (date_trunc('month',now() AT TIME ZONE 'America/Chicago')
     AT TIME ZONE 'America/Chicago')
  ELSE NULL END;

 WITH sales AS (
  SELECT t.created_at,
    coalesce(t.sale_price,-t.delta_points::numeric) AS revenue,
    coalesce(t.unit_cost_at_sale,
      CASE WHEN s.pack_size>0 THEN s.pack_cost/s.pack_size END) AS cost,
    t.unit_cost_at_sale IS NULL AND s.pack_size>0 AND s.pack_cost IS NOT NULL AS estimated
  FROM public.transactions t
  LEFT JOIN public.snacks s ON s.id=t.snack_id
  WHERE t.kind='purchase' AND t.archived_at IS NULL
    AND (start_at IS NULL OR t.created_at>=start_at)
    AND NOT EXISTS (
     SELECT 1 FROM public.transactions r WHERE r.kind='refund'
       AND r.archived_at IS NULL AND r.related_transaction_id=t.id
    )
  UNION ALL
  SELECT d.created_at,d.sale_amount,
    coalesce(d.unit_cost_at_sale,
      CASE WHEN s.pack_size>0 THEN s.pack_cost/s.pack_size END),
    d.unit_cost_at_sale IS NULL AND s.pack_size>0 AND s.pack_cost IS NOT NULL
  FROM public.pantry_direct_sales d
  LEFT JOIN public.snacks s ON s.id=d.snack_id
  WHERE d.voided_at IS NULL AND (start_at IS NULL OR d.created_at>=start_at)
 ),
 sales_total AS (
  SELECT count(*)::integer AS units_sold,
   coalesce(sum(revenue),0)::numeric AS snack_sales,
   coalesce(sum(cost),0)::numeric AS known_cogs,
   count(*) FILTER (WHERE cost IS NULL)::integer AS unknown_cost_sales,
   count(*) FILTER (WHERE estimated)::integer AS estimated_legacy_sales
  FROM sales
 ),
 expense_total AS (
  SELECT coalesce(sum(amount),0)::numeric AS operating_expenses,
         count(*)::integer AS expense_count
  FROM public.pantry_operating_expenses
  WHERE start_at IS NULL OR created_at>=start_at
 ),
 recent AS (
  SELECT created_at,category,payment_method,amount,note
  FROM public.pantry_operating_expenses
  WHERE start_at IS NULL OR created_at>=start_at
  ORDER BY created_at DESC LIMIT 20
 ),
 expenses_list AS (
  SELECT coalesce(jsonb_agg(jsonb_build_object(
   'date',created_at,'category',category,'method',payment_method,
   'amount',amount,'note',note
  ) ORDER BY created_at DESC),'[]'::jsonb) AS recent_expenses
  FROM recent
 )
 SELECT jsonb_build_object(
  'period',p_period,'start_at',start_at,
  'sales',round(st.snack_sales,2),
  'units_sold',st.units_sold,
  'cogs',round(st.known_cogs,2),
  'operating_expenses',round(et.operating_expenses,2),
  'gross_profit',CASE WHEN st.unknown_cost_sales>0 THEN NULL
     ELSE round(st.snack_sales-st.known_cogs,2) END,
  'net_profit',CASE WHEN st.unknown_cost_sales>0 THEN NULL
     ELSE round(st.snack_sales-st.known_cogs-et.operating_expenses,2) END,
  'provisional_gross_profit',round(st.snack_sales-st.known_cogs,2),
  'provisional_net_profit',round(st.snack_sales-st.known_cogs-et.operating_expenses,2),
  'gross_margin_pct',CASE WHEN st.unknown_cost_sales>0 OR st.snack_sales=0 THEN NULL
     ELSE round((st.snack_sales-st.known_cogs)/st.snack_sales*100,1) END,
  'expense_count',et.expense_count,
  'missing_cost_sales',st.unknown_cost_sales,
  'estimated_legacy_sales',st.estimated_legacy_sales,
  'recent_expenses',el.recent_expenses
 ) INTO result FROM sales_total st CROSS JOIN expense_total et CROSS JOIN expenses_list el;
 RETURN result;
END;
$fn$;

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

CREATE OR REPLACE FUNCTION public.get_pantry_liquid_cash()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE c public.pantry_cash_counts;
        received numeric:=0; school_out numeric:=0; operating_out numeric:=0;
BEGIN
 IF NOT (public.is_pantry_admin() OR public.can_pantry_full_finances()
   OR public.can_pantry_finance_summary()) THEN
  RAISE EXCEPTION 'Financial reporting access required';
 END IF;
 SELECT * INTO c FROM public.pantry_cash_counts ORDER BY counted_at DESC,id DESC LIMIT 1;
 IF NOT FOUND THEN
  RETURN jsonb_build_object('available',false,'liquid_cash',NULL,'last_count',NULL);
 END IF;
 SELECT coalesce(sum(amount),0) INTO received FROM (
  SELECT delta_points::numeric amount FROM public.transactions
  WHERE kind='reload' AND archived_at IS NULL AND payment_method='cash'
   AND created_at>c.counted_at
  UNION ALL
  SELECT sale_amount FROM public.pantry_direct_sales
  WHERE payment_method='cash' AND voided_at IS NULL AND created_at>c.counted_at
 ) t;
 SELECT coalesce(sum(amount),0) INTO school_out
 FROM public.pantry_school_repayments
 WHERE payment_method='cash' AND created_at>c.counted_at;
 SELECT coalesce(sum(amount),0) INTO operating_out
 FROM public.pantry_operating_expenses
 WHERE payment_method='cash' AND created_at>c.counted_at;
 RETURN jsonb_build_object(
   'available',true,'last_count',c.counted_amount,
   'last_count_at',c.counted_at,
   'cash_since_count',round(received,2),
   'cash_school_repayments',round(school_out,2),
   'cash_operating_expenses',round(operating_out,2),
   'liquid_cash',round(c.counted_amount+received-school_out-operating_out,2)
 );
END;
$fn$;

CREATE OR REPLACE FUNCTION public.get_admin_cashiers()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE answer jsonb;
BEGIN
 IF NOT public.is_pantry_admin() THEN RAISE EXCEPTION 'Administrator only'; END IF;
 WITH sales AS (
  SELECT t.staff_id,t.created_at,
   coalesce(t.sale_price,(-t.delta_points)::numeric) AS amount
  FROM public.transactions t WHERE t.kind='purchase' AND t.archived_at IS NULL
    AND NOT EXISTS (
      SELECT 1 FROM public.transactions r
      WHERE r.kind='refund' AND r.archived_at IS NULL
       AND r.related_transaction_id=t.id
    )
  UNION ALL SELECT d.staff_id,d.created_at,d.sale_amount
   FROM public.pantry_direct_sales d WHERE d.voided_at IS NULL
 ),
 stats AS (
  SELECT staff_id,count(*)::integer AS sold,
   coalesce(sum(amount),0) AS revenue,max(created_at) AS last_sale
  FROM sales GROUP BY staff_id
 ),
 staff_rows AS (
  SELECT s.id,s.display_name,s.email,s.role,s.active,
   coalesce(t.sold,0) AS purchase_count,
   coalesce(t.revenue,0) AS sales_total,t.last_sale,
   jsonb_build_object(
    'pos',coalesce(a.pos,s.role IN ('cashier','staff')),
    'students',coalesce(a.students,s.role IN ('cashier','staff')),
    'snacks',coalesce(a.snacks,s.role='stocker'),
    'activity',coalesce(a.activity,s.role IN ('finance','stocker')),
    'finances',coalesce(a.finances,s.role='finance'),
    'overview',coalesce(a.overview,s.role IN ('finance','finance_viewer')),
    'stock_edit',coalesce(a.stock_edit,s.role='stocker')
   ) AS access
  FROM public.staff s
  LEFT JOIN stats t ON t.staff_id=s.id
  LEFT JOIN public.pantry_staff_access a ON a.staff_id=s.id
  WHERE s.role<>'admin' AND
    s.id<>'2d8cbbb9-e980-48bf-96bd-de29acbf5473'::uuid
 )
 SELECT jsonb_build_object(
  'limit',15,'active_count',(SELECT count(*) FROM staff_rows WHERE active),
  'counts',jsonb_build_object(
    'admin',1,
    'cashier',(SELECT count(*) FROM staff_rows WHERE role IN ('cashier','staff')),
    'finance',(SELECT count(*) FROM staff_rows WHERE role='finance'),
    'stocker',(SELECT count(*) FROM staff_rows WHERE role='stocker'),
    'finance_viewer',(SELECT count(*) FROM staff_rows WHERE role='finance_viewer')
  ),
  'cashiers',coalesce((
   SELECT jsonb_agg(jsonb_build_object(
     'id',id,'display_name',display_name,'email',email,'role',role,
     'active',active,'purchase_count',purchase_count,
     'sales_total',round(sales_total,2),'last_sale',last_sale,
     'access',access
   ) ORDER BY active DESC,display_name ASC) FROM staff_rows
  ),'[]'::jsonb)
 ) INTO answer;
 RETURN answer;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.get_pantry_funds_position()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE cash jsonb; wallet public.pantry_cashapp_balance_counts;
        school_open numeric; school_paid numeric; school_due numeric;
        drawer numeric;
BEGIN
 IF NOT (public.is_pantry_admin() OR public.can_pantry_full_finances()
     OR public.can_pantry_finance_summary()) THEN
  RAISE EXCEPTION 'Financial access required';
 END IF;
 cash:=public.get_pantry_liquid_cash();
 SELECT * INTO wallet FROM public.pantry_cashapp_balance_counts
 ORDER BY counted_at DESC,id DESC LIMIT 1;
 SELECT initial_amount INTO school_open FROM public.pantry_school_obligation WHERE id=1;
 SELECT coalesce(sum(amount),0) INTO school_paid FROM public.pantry_school_repayments;
 school_due:=greatest(0,coalesce(school_open,0)-school_paid);
 drawer:=CASE WHEN (cash->>'available')::boolean
   THEN (cash->>'liquid_cash')::numeric ELSE NULL END;
 RETURN jsonb_build_object(
  'physical_cash',drawer,'cash_app_balance',wallet.counted_amount,
  'cash_app_verified_at',wallet.counted_at,
  'school_due',school_due,
  'total_available',CASE WHEN drawer IS NOT NULL AND wallet.id IS NOT NULL
    THEN round(drawer+wallet.counted_amount,2)
    ELSE NULL END,
  'net_after_school',CASE WHEN drawer IS NOT NULL AND wallet.id IS NOT NULL
    THEN round(drawer+wallet.counted_amount-school_due,2)
    ELSE NULL END,
  'cash_only_after_school',CASE WHEN drawer IS NOT NULL
    THEN round(drawer-school_due,2) ELSE NULL END
 );
END;
$fn$;

REVOKE ALL ON FUNCTION
 public.get_pantry_receipts_for_review(date),
 public.correct_pantry_receipt_method(text,uuid,text,text),
 public.record_pantry_cashapp_balance(numeric,text),
 public.get_pantry_funds_position(),
 public.get_snack_finances(),public.get_pantry_pnl(text),
 public.get_pantry_finance_overview(),public.get_pantry_liquid_cash(),
 public.get_admin_cashiers()
 FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION
 public.get_pantry_receipts_for_review(date),
 public.correct_pantry_receipt_method(text,uuid,text,text),
 public.record_pantry_cashapp_balance(numeric,text),
 public.get_pantry_funds_position(),
 public.get_snack_finances(),public.get_pantry_pnl(text),
 public.get_pantry_finance_overview(),public.get_pantry_liquid_cash(),
 public.get_admin_cashiers()
 TO authenticated;

COMMIT;
