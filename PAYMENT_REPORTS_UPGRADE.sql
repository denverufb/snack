-- Panther Pantry corrected sales and payment reporting.
-- RUN AFTER PAYMENT_TENDERS_UPGRADE.sql
-- Prepaid reloads are cash receipts, NOT merchandise revenue.
-- Manual point adjustments are NOT cash receipts.
BEGIN;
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
COMMIT;
