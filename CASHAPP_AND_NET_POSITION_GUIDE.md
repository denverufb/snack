# Cash App Reconciliation, Personal Tab Exclusion, and Net Money After School Debt

## What was changed

- **Cash App transaction review:** The administrator can open Finances > Match Cash App payments, select a Central Time date, and see all already-recorded point reloads and direct snack sales, including those currently marked Cash. A payment-method correction requires administrator confirmation and a written evidence reference (for example, Cash App payer, timestamp, transaction ID, and amount). Corrections are audited; they never add a receipt, adjust student points, move inventory, or alter sales revenue.
- **Personal administrator tab:** Items purchased on the administrator's running account still reduce inventory at the original checkout. The `pantry_tab_charges` entries are excluded from snack sales revenue, units sold, COGS, gross profit, net operating profit, product popularity, staff sales totals, and Cash/Cash App receipts. Personal tab repayments are also excluded from business cash and payment-method totals. Do not run a separate stock adjustment for these historical purchases.
- **Net money after school debt:** The emphasized figure is **physical cash + latest verified Cash App balance - remaining school debt**. When no current verified Cash App balance is recorded, it shows the **cash-only** position and explicitly says so. Accounting **net operating profit** remains available separately within the P&L.
- **Cash App account balance:** An admin-only form lets you record how much money is *currently available* in Cash App, separately from individual receipts. This snapshot is not a new transaction and does not change revenue.

## Historical Cash App figure: November 30, 2026

You reported **$105 in Cash App yesterday**. That could mean either an available wallet balance or the amount received that day. They are different. The system **does not** assume which it is, and it does not automatically relabel $105 of sales. The new transaction review defaults to **November 30, 2026**.

To correctly identify the transactions, compare the list of recorded reloads and direct payments with your **Cash App activity export or screenshots** for November 30. A matching amount alone is not sufficient. Prefer payer names, date, approximate time, and confirmed received status.

**No verified individual Cash App receipts were available in the connected Gmail search**, and GitHub contains only the code, not the live Supabase transaction records. If you connect Supabase or provide the relevant receipt history, the transactions can be matched directly. Do not reclassify unrelated snack purchases just to total $105.

## Activate

1. Make sure the existing admin/roles, `PANTRY_PNL_AND_SCHOOL_RUN_ONCE.sql`, and payment-method SQL upgrades were run successfully.
2. Open [`CASHAPP_RECONCILE_EXCLUDE_PERSONAL_TAB.sql`](./CASHAPP_RECONCILE_EXCLUDE_PERSONAL_TAB.sql) and execute it in your existing Supabase project's SQL Editor. The migration is one transaction, preserves all recorded purchases and existing audit history, and does not set a Cash App balance.
3. Refresh [Snack Pass](https://denverufb.github.io/snack/) with **Command + Shift + R**.
4. Open **Finances > Match Cash App payments to Snack Pass receipts**. Keep November 30 selected, choose **Find payments**, verify a row against actual Cash App activity, select the right payment method and click **Correct**. Provide your real evidence note.
5. In **Cash App money available**, record the **current available Cash App balance** only after verifying it. Do not enter the November 30 number as the current balance without checking.
6. The headline **Net money after school debt** and the read-only Finance Viewer will show the updated position.

## Example, not a verified store balance

Reported physical cash: **$234.00**. School debt before any repayments: **$282.11**.

- Cash-only position: **-$48.11**.
- **Only if** $105.00 is a *still-available, separate* Cash App balance, with no newer cash movements: $234.00 + $105.00 - $282.11 = **+$56.89**.
- If $105 was *money received* on November 30 rather than a current available balance, it must **not** automatically be added to money on hand.

Neither example is the accounting P&L's net operating profit. An accurate P&L uses snack sales, costs of goods sold, and actual operating expenses.

## Accounting safeguards

- Point reloads are receipts, **not sales** at the moment they're purchased. The snack sale happens when points are spent.
- A payment-method correction moves the receipt from one tender column to another. It does **not** add or remove money from total receipts.
- A paid-in-advance Cash App receipt recorded before the latest **physical cash count** does not retroactively change that verified physical count.
- Corrections dated **after** the physical cash count can change the estimated cash flow. Recount the drawer if transfers or other expenses were not recorded.
- A personal running-account purchase still uses stock, but does not appear as a business sale.
- School debt repayment reduces the liability, and is not subtracted a second time as a P&L operating expense.
- The Cash App balance snapshot is as-of the displayed date, not continuously synchronized with Cash App.

Only the administrator can reclassify payment methods or enter Cash App balances. Finance and Finance Viewer may view aggregate financial reports but not edit receipt classifications.
