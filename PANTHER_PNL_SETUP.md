# Panther Pantry: Clear Profit & Loss, School Debt and Cash Accounting

The Finance dashboard has three distinct views of money. **Do not add these three figures together.**

**Profit & Loss (P&L):** Snack sales revenue minus the cost of snacks sold (COGS) equals gross profit. Gross profit minus other recorded operating expenses equals net operating profit. This reports business operating results, not the cash in your drawer.

**Cash on hand:** The most recent physical cash count, plus recorded cash receipts since that count, minus recorded cash payments to the school and recorded cash operating expenses since that count. Cash App and Stripe are reported separately. Untracked withdrawals, deposits and refunds require a new physical count.

**School obligation:** Panther Pantry owes **$282.11** to the school before any recorded repayments. Each recorded payment reduces the amount owed. Repaying the principal of a school advance is **not** another P&L expense. If it paid for snack inventory, the snack costs are recognized as COGS when those snacks are sold. Recording the principal payment as an operating expense would count that cost twice.

## Example using the reported cash amount

If the school balance is still $282.11 and cash on hand is still $234.00:

- Cash on hand: $234.00
- Amount owed to the school: $282.11
- Cash shortfall to pay the debt immediately: **$48.11**

This is not necessarily an operating loss. Actual profit depends on recorded snack sales, their costs, and other operating expenses.

## Activate the new reports

1. Run [`PANTRY_PNL_AND_SCHOOL_RUN_ONCE.sql`](./PANTRY_PNL_AND_SCHOOL_RUN_ONCE.sql) in your existing Supabase project's SQL Editor. Run it **after** the earlier Admin, POS Cash and role-permission upgrades.
2. The one-file upgrade creates the school repayment ledger with an initial $282.11 obligation (only if not already created), operating-expense ledger, complete P&L report and corrected cash calculation. If the school ledger already exists, **existing repayments are preserved**.
3. Refresh [Snack Pass](https://denverufb.github.io/snack/) with Command + Shift + R.
4. Open **Finances**, then choose **All recorded time** or **This month** under Profit & Loss.
5. Record repayments only **after** money has actually been given to the school, using **Record a payment made to the school**. Confirm the source: Cash, Cash App, Stripe or Other funds.
6. Record legitimate non-inventory business expenses using **Other business expenses**. For example, payment processing fees or supplies. Do not record school principal repayment, point reloads or snack inventory cost there.
7. Recount physical cash and record it using **Physical cash count** whenever there are other cash movements not tracked by the ledger.

## What each total means

| Figure | Explanation |
| --- | --- |
| Snack sales | Total value of snacks sold, including purchases paid with previously loaded points |
| Cost of goods sold | Cost of snacks sold, using recorded or historical unit costs |
| Gross profit | Snack sales less COGS |
| Other operating expenses | Recorded payments for supplies, fees, marketing, rent, equipment expenses and other non-inventory costs |
| Net operating profit | Gross profit minus those operating expenses |
| Cash on hand | Estimated cash in the register based on the last actual count and subsequent logged cash movements |
| School balance | Initial $282.11 less actual recorded repayments |
| Cash after school balance | Cash available less school debt, an informal coverage comparison, **not** profit |
| Stock selling value | Possible revenue if remaining stock sells at its listed prices; **not yet earned** |
| Point reloads | Prepaid receipts, **not immediately snack sales** |

**Profit limitations:** If a sold snack has no cost, the dashboard says profit is not final rather than giving a misleading number. Older purchases that use today's cost are identified as estimates. If no operating expenses have been entered, any positive net profit may be overstated. Net operating profit is not audited net income; it excludes taxes, unentered costs and potentially other adjustments.

## Which account can access what

- **Administrator:** Full P&L, operating-expense entry, school repayment entry, payment classification and cash counts.
- **Finance:** Detailed read-only P&L, school repayment history, cash and financial reports.
- **Finance Viewer:** Simplified read-only P&L, cash, what is owed to school, repayments and activity.
- **Cashier/Stocker:** No Finance access unless you explicitly grant that permission.

The interactive **Enter a test account** experience also includes a simulated P&L, school repayments and an operating-expense form. Its sample changes never touch Supabase.

**No transfer is sent to the school** by the app. Repayment buttons are manual bookkeeping for payments that have already occurred.
