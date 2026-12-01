-- Panther Pantry: restore primary administrator and grant account-specific access.
-- Run AFTER PANTRY_FIVE_ROLES_UPGRADE.sql. This does not alter purchases,
-- financial amounts, student points, personal tab charges or stock counts.
-- Only the confirmed primary Auth login is administrator.
BEGIN;

-- Restore administrator from the previously confirmed Supabase Auth user ID.
DO $restore$
DECLARE primary_id uuid := '2d8cbbb9-e980-48bf-96bd-de29acbf5473'::uuid;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id=primary_id) THEN
    RAISE EXCEPTION 'Primary administrator Auth UID not found. No roles were changed.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.staff WHERE id=primary_id) THEN
    RAISE EXCEPTION 'Primary administrator staff record missing. No roles were changed.';
  END IF;
  UPDATE public.staff SET role='cashier'
  WHERE role='admin' AND id<>primary_id;
  UPDATE public.staff SET role='admin',active=true WHERE id=primary_id;
END;
$restore$;

ALTER TABLE public.staff DROP CONSTRAINT IF EXISTS staff_role_check;
ALTER TABLE public.staff ADD CONSTRAINT staff_role_check
 CHECK (role IN ('admin','staff','cashier','finance','stocker','finance_viewer'));
ALTER TABLE public.staff ALTER COLUMN role SET DEFAULT 'cashier';

-- Optional overrides for the seven NON-ADMINISTRATOR capabilities.
-- NULL means inherit the standard account role setting.
CREATE TABLE IF NOT EXISTS public.pantry_staff_access (
 staff_id uuid PRIMARY KEY REFERENCES public.staff(id) ON DELETE CASCADE,
 pos boolean,
 students boolean,
 snacks boolean,
 activity boolean,
 finances boolean,
 overview boolean,
 stock_edit boolean,
 updated_at timestamptz NOT NULL DEFAULT now(),
 updated_by uuid REFERENCES public.staff(id)
);
ALTER TABLE public.pantry_staff_access ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.pantry_staff_access FROM PUBLIC,anon,authenticated;
DROP POLICY IF EXISTS admin_staff_access_read ON public.pantry_staff_access;

CREATE OR REPLACE FUNCTION public.is_pantry_admin()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
 SELECT EXISTS (
  SELECT 1 FROM public.staff s WHERE s.id=auth.uid()
    AND s.id='2d8cbbb9-e980-48bf-96bd-de29acbf5473'::uuid
    AND s.role='admin' AND s.active
 );
$fn$;

CREATE OR REPLACE FUNCTION public.has_pantry_access(p_module text)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE v_role text; v public.pantry_staff_access; v_override boolean; v_default boolean;
BEGIN
 IF p_module NOT IN ('pos','students','snacks','activity','finances','overview','stock_edit') THEN
  RETURN false;
 END IF;
 SELECT role INTO v_role FROM public.staff
 WHERE id=auth.uid() AND active=true;
 IF v_role IS NULL THEN RETURN false; END IF;
 IF public.is_pantry_admin() THEN RETURN true; END IF;
 SELECT * INTO v FROM public.pantry_staff_access WHERE staff_id=auth.uid();
 v_override := CASE p_module
  WHEN 'pos' THEN v.pos
  WHEN 'students' THEN v.students
  WHEN 'snacks' THEN v.snacks
  WHEN 'activity' THEN v.activity
  WHEN 'finances' THEN v.finances
  WHEN 'overview' THEN v.overview
  WHEN 'stock_edit' THEN v.stock_edit END;
 v_default := CASE p_module
  WHEN 'pos' THEN v_role IN ('cashier','staff')
  WHEN 'students' THEN v_role IN ('cashier','staff')
  WHEN 'snacks' THEN v_role='stocker'
  WHEN 'activity' THEN v_role IN ('finance','stocker')
  WHEN 'finances' THEN v_role='finance'
  WHEN 'overview' THEN v_role IN ('finance','finance_viewer')
  WHEN 'stock_edit' THEN v_role='stocker'
  ELSE false END;
 RETURN coalesce(v_override,v_default,false);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.can_pantry_checkout()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
 SELECT public.has_pantry_access('pos');
$fn$;
CREATE OR REPLACE FUNCTION public.can_pantry_register_students()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
 SELECT public.has_pantry_access('students');
$fn$;
CREATE OR REPLACE FUNCTION public.can_pantry_stock()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
 SELECT public.has_pantry_access('stock_edit');
$fn$;
CREATE OR REPLACE FUNCTION public.can_pantry_activity()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
 SELECT public.has_pantry_access('activity');
$fn$;
CREATE OR REPLACE FUNCTION public.can_pantry_full_finances()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
 SELECT public.has_pantry_access('finances');
$fn$;
CREATE OR REPLACE FUNCTION public.can_pantry_finance_summary()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
 SELECT public.has_pantry_access('overview');
$fn$;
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

CREATE OR REPLACE FUNCTION public.get_pantry_role()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE v_role text; admin boolean;
BEGIN
 SELECT role INTO v_role FROM public.staff WHERE id=auth.uid() AND active;
 IF v_role IS NULL THEN RAISE EXCEPTION 'Active staff login required'; END IF;
 admin:=public.is_pantry_admin();
 RETURN jsonb_build_object(
  'role',CASE WHEN admin THEN 'admin' WHEN v_role='staff' THEN 'cashier' ELSE v_role END,
  'can_checkout',admin OR public.has_pantry_access('pos'),
  'can_view_students',admin OR public.has_pantry_access('students'),
  'can_view_snacks',admin OR public.has_pantry_access('snacks'),
  'can_manage_stock',admin OR public.has_pantry_access('stock_edit'),
  'can_view_activity',admin OR public.has_pantry_access('activity'),
  'can_view_finances',admin OR public.has_pantry_access('finances'),
  'can_view_finance_summary',admin OR public.has_pantry_access('overview')
 );
END;
$fn$;

-- Reapply per-module SELECT permissions. No personal tab ledgers or
-- administrator settings are exposed to regular roles.
DROP POLICY IF EXISTS pantry_role_students_read ON public.students;
DROP POLICY IF EXISTS pantry_role_snacks_read ON public.snacks;
DROP POLICY IF EXISTS pantry_role_transactions_read ON public.transactions;
CREATE POLICY pantry_role_students_read ON public.students FOR SELECT TO authenticated
 USING (public.has_pantry_access('pos') OR public.has_pantry_access('students')
   OR public.has_pantry_access('activity'));
CREATE POLICY pantry_role_snacks_read ON public.snacks FOR SELECT TO authenticated
 USING (public.has_pantry_access('pos') OR public.has_pantry_access('snacks')
  OR public.has_pantry_access('activity') OR public.has_pantry_access('finances'));
CREATE POLICY pantry_role_transactions_read ON public.transactions FOR SELECT TO authenticated
 USING (public.has_pantry_access('activity'));
DROP POLICY IF EXISTS direct_sales_viewers ON public.pantry_direct_sales;
CREATE POLICY direct_sales_viewers ON public.pantry_direct_sales FOR SELECT TO authenticated
 USING (public.has_pantry_access('activity'));
DROP POLICY IF EXISTS cash_counts_finance_viewers ON public.pantry_cash_counts;
CREATE POLICY cash_counts_finance_viewers ON public.pantry_cash_counts FOR SELECT TO authenticated
 USING (public.has_pantry_access('finances'));

-- The Students-only permission should allow registering a student without
-- accidentally granting access to checkout or the POS.
DO $student$
DECLARE f regprocedure; original text; revised text;
BEGIN
 f:=to_regprocedure('public.save_student(text,text)');
 IF f IS NOT NULL THEN
  original:=pg_get_functiondef(f::oid);
  revised:=replace(original,'public.can_pantry_checkout()','public.can_pantry_register_students()');
  IF revised<>original THEN EXECUTE revised; END IF;
 END IF;
END;
$student$;

-- The original administrator may define exact module access per employee.
CREATE OR REPLACE FUNCTION public.set_pantry_staff_access(
 p_staff_id uuid,p_access jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE k text;
BEGIN
 IF NOT public.is_pantry_admin() THEN RAISE EXCEPTION 'Administrator only'; END IF;
 IF p_access IS NULL OR jsonb_typeof(p_access)<>'object' THEN
  RAISE EXCEPTION 'Access settings must be an object';
 END IF;
 IF NOT EXISTS (
  SELECT 1 FROM public.staff WHERE id=p_staff_id AND role<>'admin'
    AND id<>'2d8cbbb9-e980-48bf-96bd-de29acbf5473'::uuid
 ) THEN RAISE EXCEPTION 'Employee not found or administrator is protected'; END IF;
 FOR k IN SELECT jsonb_object_keys(p_access) LOOP
  IF k NOT IN ('pos','students','snacks','activity','finances','overview','stock_edit')
   OR jsonb_typeof(p_access->k)<>'boolean' THEN
   RAISE EXCEPTION 'Invalid access permission: %',k;
  END IF;
 END LOOP;
 INSERT INTO public.pantry_staff_access(
  staff_id,pos,students,snacks,activity,finances,overview,stock_edit,updated_at,updated_by
 ) VALUES (
  p_staff_id,(p_access->>'pos')::boolean,(p_access->>'students')::boolean,
  (p_access->>'snacks')::boolean,(p_access->>'activity')::boolean,
  (p_access->>'finances')::boolean,(p_access->>'overview')::boolean,
  (p_access->>'stock_edit')::boolean,now(),auth.uid()
 )
 ON CONFLICT(staff_id) DO UPDATE SET
  pos=EXCLUDED.pos,students=EXCLUDED.students,snacks=EXCLUDED.snacks,
  activity=EXCLUDED.activity,finances=EXCLUDED.finances,
  overview=EXCLUDED.overview,stock_edit=EXCLUDED.stock_edit,
  updated_at=now(),updated_by=auth.uid();
 RETURN jsonb_build_object('saved',true,'staff_id',p_staff_id);
END;
$fn$;

-- Switching a user's account TYPE resets any prior custom overrides, so
-- the new role's defaults take effect until changed individually by admin.
CREATE OR REPLACE FUNCTION public.set_pantry_staff_role(
 p_staff_id uuid,p_role text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE updated_row public.staff;
BEGIN
 IF NOT public.is_pantry_admin() THEN RAISE EXCEPTION 'Administrator only'; END IF;
 IF p_staff_id IS NULL OR p_role NOT IN
 ('cashier','finance','stocker','finance_viewer') THEN
  RAISE EXCEPTION 'Select Cashier, Finance, Stocker or Finance Viewer';
 END IF;
 UPDATE public.staff SET role=p_role
 WHERE id=p_staff_id AND role<>'admin'
  AND id<>'2d8cbbb9-e980-48bf-96bd-de29acbf5473'::uuid
 RETURNING * INTO updated_row;
 IF NOT FOUND THEN RAISE EXCEPTION 'Account unavailable or protected'; END IF;
 DELETE FROM public.pantry_staff_access WHERE staff_id=p_staff_id;
 RETURN jsonb_build_object('id',updated_row.id,'role',updated_row.role,'active',updated_row.active);
END;
$fn$;

-- Include every staff role in Admin's account manager, and attach the
-- effective permissions to each entry for the checkboxes and role filters.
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
  UNION ALL SELECT c.staff_id,c.created_at,c.amount
   FROM public.pantry_tab_charges c WHERE c.voided_at IS NULL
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

-- Existing account enable/disable and audit views must include all
-- non-admin roles (not only legacy 'staff').
CREATE OR REPLACE FUNCTION public.set_cashier_active(
 p_staff_id uuid,p_active boolean
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=public,pg_temp AS $fn$
DECLARE r public.staff;
BEGIN
 IF NOT public.is_pantry_admin() THEN RAISE EXCEPTION 'Administrator only'; END IF;
 IF p_active IS NULL THEN RAISE EXCEPTION 'Choose active or disabled'; END IF;
 UPDATE public.staff SET active=p_active
 WHERE id=p_staff_id AND role<>'admin'
 AND id<>'2d8cbbb9-e980-48bf-96bd-de29acbf5473'::uuid
 RETURNING * INTO r;
 IF NOT FOUND THEN RAISE EXCEPTION 'Staff member not found or protected'; END IF;
 RETURN jsonb_build_object('id',r.id,'active',r.active,'role',r.role);
END;
$fn$;

-- Staff purchase-history button includes every staff account type, rather
-- than only accounts from the original legacy cashier role.
DO $audit$
DECLARE f regprocedure; original text; revised text;
BEGIN
 f:=to_regprocedure('public.get_admin_cashier_purchases(uuid,integer)');
 IF f IS NOT NULL THEN
  original:=pg_get_functiondef(f::oid);
  revised:=replace(original,'''staff''','''cashier''');
  revised:=replace(revised,'role = ''cashier''','role <> ''admin''');
  revised:=replace(revised,'role=''cashier''','role<>''admin''');
  revised:=replace(revised,'AND role=''staff''','AND role<>''admin''');
  IF revised<>original THEN EXECUTE revised; END IF;
 END IF;
END;
$audit$;

-- Keep the personal-tab ledger private to the primary administrator.
-- Overview accounts receive anonymous generic payment labels only.
DO $label$
DECLARE f regprocedure; original text; revised text;
BEGIN
 f:=to_regprocedure('public.get_pantry_finance_overview()');
 IF f IS NOT NULL THEN
  original:=pg_get_functiondef(f::oid);
  revised:=replace(original,'''Tab''','''Other payment''');
  IF revised<>original THEN EXECUTE revised; END IF;
 END IF;
END;
$label$;

-- Hide personal administrator account balances from Finance staff at the
-- RPC level, not only from the user interface. Aggregated snack sales remain
-- included in business totals for accurate accounting.
DO $privateFinance$
DECLARE f regprocedure; definition text; revised text;
BEGIN
 f:=to_regprocedure('public.get_snack_finances()');
 IF f IS NULL THEN RAISE EXCEPTION 'Missing financial report function'; END IF;
 definition:=pg_get_functiondef(f::oid);
 IF strpos(definition,'RETURN result;')>0 THEN
  revised:=replace(definition,'RETURN result;',
    'IF NOT public.is_pantry_admin() THEN result := result - ''tab_charges'' - ''tab_payments'' - ''tab_balance''; END IF; RETURN result;');
 ELSIF strpos(definition,'RETURN report;')>0 THEN
  revised:=replace(definition,'RETURN report;',
    'IF NOT public.is_pantry_admin() THEN report := report - ''tab_charges'' - ''tab_payments'' - ''tab_balance''; END IF; RETURN report;');
 ELSE
  RAISE EXCEPTION 'Finance report shape changed; cannot safely protect personal account fields';
 END IF;
 EXECUTE revised;
END;
$privateFinance$;

REVOKE ALL ON FUNCTION public.is_pantry_admin(),public.has_pantry_access(text),
 public.can_pantry_checkout(),public.can_pantry_register_students(),
 public.can_pantry_stock(),public.can_pantry_activity(),
 public.can_pantry_full_finances(),public.can_pantry_finance_summary(),
 public.can_view_pantry_activity(),public.can_view_pantry_finances(),
 public.get_pantry_role(),public.set_pantry_staff_access(uuid,jsonb),
 public.set_pantry_staff_role(uuid,text),public.get_admin_cashiers(),
 public.set_cashier_active(uuid,boolean)
 FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.is_pantry_admin(),public.has_pantry_access(text),
 public.can_pantry_checkout(),public.can_pantry_register_students(),
 public.can_pantry_stock(),public.can_pantry_activity(),
 public.can_pantry_full_finances(),public.can_pantry_finance_summary(),
 public.can_view_pantry_activity(),public.can_view_pantry_finances(),
 public.get_pantry_role(),public.set_pantry_staff_access(uuid,jsonb),
 public.set_pantry_staff_role(uuid,text),public.get_admin_cashiers(),
 public.set_cashier_active(uuid,boolean)
 TO authenticated;

COMMIT;

-- Verify the owner stays administrator. All seven modules should be true.
SELECT id,display_name,role,active FROM public.staff
WHERE id='2d8cbbb9-e980-48bf-96bd-de29acbf5473'::uuid;
