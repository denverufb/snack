-- Panther Pantry: school balance and repayment ledger.
-- Run AFTER POS_CASH_SETUP_RUN_ONCE.sql and RESTORE_ADMIN_AND_CUSTOM_ACCESS.sql.
-- Initializes the amount owed to the school at $282.11, only once.
-- Records later repayments without touching student points, sales or inventory.
BEGIN;

CREATE TABLE IF NOT EXISTS public.pantry_school_obligation (
 id integer PRIMARY KEY DEFAULT 1 CHECK (id=1),
 initial_amount numeric(12,2) NOT NULL CHECK(initial_amount>=0),
 created_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO public.pantry_school_obligation(id,initial_amount)
VALUES(1,282.11)
ON CONFLICT(id) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.pantry_school_repayments (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 request_id uuid NOT NULL UNIQUE,
 amount numeric(12,2) NOT NULL CHECK(amount>0),
 payment_method text NOT NULL CHECK(payment_method IN ('cash','cash_app','stripe','other')),
 note text NOT NULL DEFAULT '',
 created_at timestamptz NOT NULL DEFAULT now(),
 recorded_by uuid NOT NULL REFERENCES public.staff(id)
);
CREATE INDEX IF NOT EXISTS pantry_school_repayments_created_at
 ON public.pantry_school_repayments(created_at DESC);
ALTER TABLE public.pantry_school_obligation ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pantry_school_repayments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.pantry_school_obligation,public.pantry_school_repayments
 FROM PUBLIC,anon,authenticated;

-- Read-only financial summary for admin, finance and finance viewer.
-- The employee's permission comes from database checks, not browser controls.
CREATE OR REPLACE FUNCTION public.get_pantry_school_finances()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE opening numeric(12,2); repaid numeric(12,2); recent jsonb;
BEGIN
 IF NOT (public.is_pantry_admin() OR public.can_pantry_full_finances()
     OR public.can_pantry_finance_summary()) THEN
  RAISE EXCEPTION 'Financial report access required';
 END IF;
 SELECT initial_amount INTO opening FROM public.pantry_school_obligation WHERE id=1;
 IF opening IS NULL THEN RAISE EXCEPTION 'School balance has not been initialized'; END IF;
 SELECT coalesce(sum(amount),0)::numeric(12,2) INTO repaid
 FROM public.pantry_school_repayments;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'date',r.created_at,'amount',r.amount,'method',r.payment_method,
   'note',r.note
 ) ORDER BY r.created_at DESC),'[]'::jsonb) INTO recent
 FROM (SELECT created_at,amount,payment_method,note
       FROM public.pantry_school_repayments ORDER BY created_at DESC LIMIT 25) r;
 RETURN jsonb_build_object(
  'initial_amount',opening,
  'total_repaid',repaid,
  'remaining',greatest(0,opening-repaid),
  'percent_repaid',CASE WHEN opening=0 THEN 100 ELSE
    round(repaid/opening*100,1) END,
  'repayments',recent
 );
END;
$fn$;

-- Record only a payment ALREADY made to the school.
-- No transfer to the school is initiated by this function.
-- The unique request id prevents a delayed retry from recording it twice.
CREATE OR REPLACE FUNCTION public.record_pantry_school_repayment(
 p_amount numeric,p_payment_method text,p_note text,p_request_id uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE opening numeric(12,2); repaid numeric(12,2); prior public.pantry_school_repayments;
BEGIN
 IF NOT public.is_pantry_admin() THEN RAISE EXCEPTION 'Administrator only'; END IF;
 IF p_request_id IS NULL OR p_amount IS NULL OR p_amount<=0
  OR p_amount>100000 OR round(p_amount,2)<>p_amount THEN
  RAISE EXCEPTION 'Enter a valid repayment amount with up to two decimal places';
 END IF;
 IF p_payment_method NOT IN ('cash','cash_app','stripe','other') THEN
  RAISE EXCEPTION 'Select the method used to pay the school';
 END IF;
 SELECT * INTO prior FROM public.pantry_school_repayments WHERE request_id=p_request_id;
 IF FOUND THEN
  RETURN jsonb_build_object('duplicate',true,'amount',prior.amount,
    'repayment_id',prior.id);
 END IF;
 SELECT initial_amount INTO opening FROM public.pantry_school_obligation WHERE id=1 FOR UPDATE;
 IF opening IS NULL THEN RAISE EXCEPTION 'School balance not initialized'; END IF;
 SELECT coalesce(sum(amount),0)::numeric(12,2) INTO repaid
 FROM public.pantry_school_repayments;
 IF p_amount>opening-repaid THEN
  RAISE EXCEPTION 'Payment exceeds remaining school balance of $%',opening-repaid;
 END IF;
 SELECT * INTO prior FROM public.pantry_school_repayments WHERE request_id=p_request_id;
 IF FOUND THEN
  RETURN jsonb_build_object('duplicate',true,'amount',prior.amount,
    'repayment_id',prior.id);
 END IF;
 INSERT INTO public.pantry_school_repayments(
  request_id,amount,payment_method,note,recorded_by
 ) VALUES (
  p_request_id,p_amount,p_payment_method,left(coalesce(p_note,''),250),auth.uid()
 ) RETURNING * INTO prior;
 RETURN jsonb_build_object('duplicate',false,'repayment_id',prior.id,
   'amount',prior.amount,'remaining',opening-repaid-p_amount);
END;
$fn$;

-- Physical cash estimate: last recorded drawer count + cash receipts
-- after that count - CASH repayments to the school after that count.
-- School payments made via Cash App or Stripe do not reduce the cash drawer.
-- To handle other expenses/deposits, take another physical count.
CREATE OR REPLACE FUNCTION public.get_pantry_liquid_cash()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE last_count public.pantry_cash_counts;
        receipts numeric:=0; cash_repayments numeric:=0;
BEGIN
 IF NOT (public.is_pantry_admin() OR public.can_pantry_full_finances()
     OR public.can_pantry_finance_summary()) THEN
   RAISE EXCEPTION 'Financial report access required';
 END IF;
 SELECT * INTO last_count FROM public.pantry_cash_counts
 ORDER BY counted_at DESC,id DESC LIMIT 1;
 IF NOT FOUND THEN
   RETURN jsonb_build_object('available',false,'liquid_cash',null,
     'cash_since_count',0,'cash_school_repayments',0);
 END IF;
 SELECT coalesce(sum(received),0) INTO receipts FROM (
  SELECT delta_points::numeric AS received
  FROM public.transactions
  WHERE kind='reload' AND archived_at IS NULL AND payment_method='cash'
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
 SELECT coalesce(sum(amount),0) INTO cash_repayments
 FROM public.pantry_school_repayments
 WHERE payment_method='cash' AND created_at>last_count.counted_at;
 RETURN jsonb_build_object(
  'available',true,'last_count',last_count.counted_amount,
  'last_count_at',last_count.counted_at,
  'cash_since_count',round(receipts,2),
  'cash_school_repayments',round(cash_repayments,2),
  'liquid_cash',round(last_count.counted_amount+receipts-cash_repayments,2)
 );
END;
$fn$;

REVOKE ALL ON FUNCTION public.get_pantry_school_finances(),
 public.record_pantry_school_repayment(numeric,text,text,uuid),
 public.get_pantry_liquid_cash()
 FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_pantry_school_finances(),
 public.record_pantry_school_repayment(numeric,text,text,uuid),
 public.get_pantry_liquid_cash()
 TO authenticated;
COMMIT;

-- Balance check: $282.11 before any recorded school repayments.
SELECT initial_amount FROM public.pantry_school_obligation WHERE id=1;
