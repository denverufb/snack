# Panther Pantry staff roles

The app has five access levels. The selected role is stored in Supabase, not just in the webpage.

| Role | Visible tabs | Can make changes? |
| --- | --- | --- |
| **Administrator** | POS, Classic Checkout, Students, Snacks, Activity, Finances, Finance Overview, Admin | Full control including account roles, removals and personal Points/Tab setting |
| **Cashier** | POS, Students | Can register students, reload points and sell snacks. Cannot edit existing student records or snack inventory |
| **Finance** | Activity, Finances, Finance Overview | View sales, payment methods, profit, inventory values and transaction history. No editing or removal |
| **Stocker** | Snacks, Activity | Can view and update actual stock counts only. Cannot change prices, delete snacks or access Finance |
| **Finance Viewer** | Finance Overview | Simplified read-only KPIs and embedded recent activity; cannot open full Activity, Finances or edit anything |

Finance Overview contains: cash on hand (last physical count), snack sales, units sold, gross profit, cost of goods sold, stock selling value, Cash/Cash App/Stripe/unclassified receipts, and 30 recent sale/reload events without student names.

## One-time installation

1. First install any pending existing migrations, including `ADMIN_UPGRADE_RUN_ONCE.sql`, `upgrade_cashier_accounts.sql`, and `POS_CASH_SETUP_RUN_ONCE.sql` where applicable.
2. Open [PANTRY_FIVE_ROLES_UPGRADE.sql](./PANTRY_FIVE_ROLES_UPGRADE.sql). Copy and run it once in the **existing Supabase project's SQL Editor**. It changes staff roles, function-level permissions and read policies. The migration runs in a single transaction and does not erase user accounts, purchases or stock.
3. Refresh [Snack Pass](https://denverufb.github.io/snack/) with Command + Shift + R.
4. In **Admin > Staff accounts**, select **Cashier**, **Finance**, **Stocker** or **Finance Viewer** when creating an account. Use the Role dropdown in an existing staff row to change that account's permissions.
5. Existing staff users with the previous *both Activity and Finance* override are converted to **Finance** when the permission table exists. Other previous regular staff become **Cashier**. Verify your current staff roles in the Admin tab after the migration.

## Creating new logins

The [`create-cashier` Edge Function](./supabase/functions/create-cashier/index.ts) now validates the requested role on the server and creates only approved non-administrator roles. This function **must be redeployed** in Supabase under **Edge Functions > create-cashier**. GitHub Pages cannot deploy it.

Use the latest code and keep **Verify JWT with legacy secret = OFF** because the website uses a publishable Supabase key and the function validates the signed-in administrator access token and role itself. A cashier or finance account cannot create another employee.

## Permissions and data security

The backend has separate checks for point checkout, stock count updates, full financial reporting and limited finance overview. Finance Viewer does not get unrestricted transaction or student-table access. Stockers may call only the stock-count update, not price-editing functions. Administrator changes and removals still require the admin login (and linked barcode where the action requires it).

The Finance Overview numbers are a *read-only report*. They are gross receipts and historical cash counts, not a bank balance. When a product has no cost saved, gross profit can be incomplete. No payment or sale amounts are altered by assigning roles.

## If the migration fails

Do not run older role/finance SQL scripts again afterward, as those can overwrite the newer role functions. Copy the exact Supabase SQL error for diagnosis. Verify the database upgrades are installed in the order above.
