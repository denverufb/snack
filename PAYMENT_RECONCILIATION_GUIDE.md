# Panther Pantry: payment methods and cash reconciliation

## Purpose

This update keeps **money received** separate from **snack sales**. They do not have to be equal.

- **Reload / top-up:** money received now for points a student will use later. Record exactly one verified tender: Cash, Cash App, or Stripe.
- **Direct snack purchase:** a snack paid immediately by Cash, Cash App, or Stripe. Records a sale and a receipt together, and reduces stock, but does not add or subtract points.
- **Point purchase:** a snack sold using existing prepaid points. Records the value of snacks sold, but does **not** collect new cash at checkout.
- **Manual points +/-:** corrections or complimentary points; never treated as cash received.
- **Running tab:** records snacks sold before collection; tab payments record cash received only when later paid.

This explains why the merchandise-sales total can be higher than cash in the drawer. A sale can be financed by an old point balance, free/manual points, or an unpaid tab. **Do not rewrite past sales just to make the totals agree.**

## Install

Open [PAYMENTS_RECONCILIATION_RUN_ONCE.sql](./PAYMENTS_RECONCILIATION_RUN_ONCE.sql) and run the entire file in the existing Snack Pass Supabase project's **SQL Editor**.

The SQL requires the previously installed staff/admin role, finance and tab migrations. The single-run script is wrapped in a transaction and does not change old balances, old purchase amounts, or any stock counts.

Refresh the [Snack Pass site](https://denverufb.github.io/snack/) after successful installation, including a hard refresh if the old page is cached.

## Everyday register

1. Scan or select a student.
2. **Reload:** choose tender with the gray Cash, green Cash App or orange Stripe button, then click +$5, +$10 or Custom. Confirm that payment was actually received. One reload means one incoming payment.
3. **Direct purchase:** choose a snack in the Direct snack purchase dropdown and press the corresponding Cash, Cash App, or Stripe purchase button. Confirm payment. No points are touched; stock is decremented.
4. For an ordinary purchase using stored points, simply scan the snack as before. This does **not** collect new cash.
5. If the administrator pays their running tab, select the payment method on the Admin tab before recording the actual payment received.

The app logs payments but **does not** call Cash App or Stripe APIs, charge the student, calculate Stripe fees, or verify transfers. Staff must verify receipt externally before pressing a button.

## Reconcile the reported $234 cash

On the Finance tab, the **Cash** total is the sum of transactions specifically labeled Cash, not the physical drawer count. Older reloads are intentionally labeled **unknown method** and are not automatically assumed to be cash.

As administrator:
1. In Finance, use **Record cash count** (prefilled $234.00 from the amount you reported) to save the physically counted amount. This is a dated observation, not a change to accounting or a new payment.
2. Under **Classify older reloads**, review each real historical reload and mark Cash, Cash App or Stripe only if you can verify it.
3. Compare the amounts to your cash drawer, Cash App transactions and Stripe records. The cash drawer amount might also reflect starting float, deposits, spending, refunds, or withdrawals that were not logged in Snack Pass.
4. Check the separate **Manual points added/removed** fields when investigating apparent extra sales. These are never counted as incoming cash.

The Financial dashboard shows: cash received; Cash App received; gross Stripe receipts before fees; unclassified historical receipts; point reload totals; direct-payment sales; gross merchandise sales; cost of goods and gross profit; manual point credits/debits; inventory value.

## History and permissions

Previous transaction amounts and account balances are unchanged. Older reload methods can be classified by the administrator only and method changes are audited. Krish's existing read-only finance access is preserved; regular cashiers can take verified payments and check out snacks, but cannot reclassify historical receipts or edit the physical cash count.

Direct purchases also appear in the Activity tab and can be removed only by an authorized administrator using the linked student barcode. A removal excludes the sale from the financial report, but the old physical stock count is **not** changed by archival.

## Validation checklist

After running the SQL, use a test student and product:

1. Make a $5 Cash App reload: Cash App received should rise by $5, while merchandise sales remain unchanged.
2. Use 1 point on a $1 snack: merchandise sales rise by $1, but Cash App received does not rise again.
3. Make a $2 direct Stripe purchase: Stripe received and sales each rise by $2 once; student points do not move.
4. Add 3 points manually and remove 3: manual point metrics change, but cash received does not.
5. Save a $234 physical count and confirm that it does not generate $234 in transactions.
6. Verify a cashier cannot edit Finance classifications or cash counts; the administrator can.
7. Check any unusual or historic sales discrepancies against archived test purchases and previous manual adjustments.

## Accounting limitation

These are *gross* receipts by source, before Cash App/Stripe fees or money transfers. Determining actual cash-on-hand, available bank balance, deposits or net profit requires recording expenses and withdrawals outside this simple payment ledger.
