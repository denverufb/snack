-- Panther Pantry P&L and cash-expense upgrade.
-- Requires SCHOOL_BALANCE_REPAYMENTS_UPGRADE.sql and the existing finance migrations.
-- A school loan repayment reduces debt and cash, NOT profit a second time.
BEGIN;

CREATE TABLE IF NOT EXISTS public.pantry_operating_expenses (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 request_id uuid NOT NULL UNIQUE,
 amount numeric(12,2) NOT NULL CHECK(amount>0),
 category text NOT NULL CHECK(category IN ('supplies','fees','marketing','equipment','rent','other')),
 payment_method text NOT NULL CHECK(payment_method IN ('cash','cash_app','stripe','other')),
 note text NOT NULL DEFAULT '',
 created_at timestamptz NOT NULL DEFAULT now(),
 recorded_by uuid NOT NULL REFERENCES public.staff(id)
);
CREATE INDEX IF NOT EXISTS pantry_expenses_recent ON public.pantry_operating_expenses(created_at DESC);
ALTER TABLE public.pantry_operating_expenses ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.pantry_operating_expenses FROM PUBLIC,anon,authenticated;

-- An expense here is a business operating cost already paid. Do NOT record
-- inventory cost here (already recognized as COGS when sold), point reloads,
-- or a payment of the principal owed to the school.
CREATE OR REPLACE FUNCTION public.record_pantry_operating_expense(
 p_amount numeric,p_category text,p_payment_method text,p_note text,p_request_id uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE prior public.pantry_operating_expenses;
BEGIN
 IF NOT public.is_pantry_admin() THEN RAISE EXCEPTION 'Administrator only'; END IF;
 IF p_request_id IS NULL OR p_amount IS NULL OR p_amount<=0
  OR p_amount>100000 OR round(p_amount,2)<>p_amount THEN
  RAISE EXCEPTION 'Enter a valid positive amount with no more than two decimals';
 END IF;
 IF p_category IS NULL OR p_category NOT IN
    ('supplies','fees','marketing','equipment','rent','other') THEN
  RAISE EXCEPTION 'Choose a supported operating expense category';
 END IF;
 IF p_payment_method IS NULL OR p_payment_method NOT IN
    ('cash','cash_app','stripe','other') THEN
  RAISE EXCEPTION 'Choose how the expense was paid';
 END IF;
 SELECT * INTO prior FROM public.pantry_operating_expenses WHERE request_id=p_request_id;
 IF FOUND THEN
  RETURN jsonb_build_object('duplicate',true,'id',prior.id,'amount',prior.amount);
 END IF;
 INSERT INTO public.pantry_operating_expenses(
   request_id,amount,category,payment_method,note,recorded_by
 ) VALUES (
   p_request_id,p_amount,p_category,p_payment_method,
   left(coalesce(p_note,''),250),auth.uid()
 ) RETURNING * INTO prior;
 RETURN jsonb_build_object('duplicate',false,'id',prior.id,'amount',prior.amount);
END;
$fn$;

-- Statement of operations: Sales revenue - cost of goods sold
-- - operating expenses = net operating profit. Student point reloads are
-- excluded from sales (they are prepaid receipts). School debt payments
-- are excluded from operating costs to avoid double counting inventory.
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
  SELECT c.created_at,c.amount,c.unit_cost,false
  FROM public.pantry_tab_charges c
  WHERE c.voided_at IS NULL AND (start_at IS NULL OR c.created_at>=start_at)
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

-- Physical cash = last counted amount + known Cash receipts since count
-- - actual Cash school repayments since count
-- - actual Cash operating expenses since count.
-- Cash App/Stripe expenses do not reduce physical cash. For untracked
-- deposits, withdrawals, refunds or external transfers, recount the drawer.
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
  UNION ALL
  SELECT amount FROM public.pantry_tab_payments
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

REVOKE ALL ON FUNCTION public.record_pantry_operating_expense(numeric,text,text,text,uuid),
 public.get_pantry_pnl(text),public.get_pantry_liquid_cash()
 FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.record_pantry_operating_expense(numeric,text,text,text,uuid),
 public.get_pantry_pnl(text),public.get_pantry_liquid_cash()
 TO authenticated;
COMMIT;
