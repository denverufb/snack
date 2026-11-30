-- Panther Pantry: reconcile previously recorded money as cash.
-- RUN AFTER PAYMENTS_RECONCILIATION_RUN_ONCE.sql.
-- Historical reloads, direct receipts and tab payments are classified as
-- Cash ONLY ONCE. No transaction amount, student balance, sale, or stock changes.
-- User-reported physical cash count of $234 is recorded separately as a snapshot.
BEGIN;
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
