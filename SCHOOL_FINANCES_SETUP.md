# Panther Pantry: School Repayments and Financial Position

The Finance and Finance Overview tabs highlight three important measures and include a full Profit & Loss report:

**Cash on hand:** Based on the most recent physical cash count, plus subsequently recorded cash payments received, minus subsequently recorded cash repayments to the school. This is an estimate, not a live bank or Cash App balance. Recount after deposits, purchases, or other withdrawals.

**Remaining owed to the school:** Opens at **$282.11**, then decreases each time the administrator records a confirmed repayment. The full Finance tab includes a repayment history, amount, method and notes. Finance Viewer has read-only access.

**Gross profit:** Snack sales less the cost of snacks already sold. **Net operating profit** takes off other operating expenses you have recorded, such as supplies or payment-processing fees. It can still be incomplete if expenses or snack costs have not been entered. The principal of an amount owed to the school should not be counted a second time as an expense if the inventory cost has already been counted in cost of goods sold.

The **Cash minus school balance** figure compares the drawer estimate with the debt. It is a *cash coverage* number, not a net-profit calculation. It can be negative even when snack sales have a positive gross profit.

## What the provided amounts mean

Before any further transactions, based on your stated amounts:

| Measure | Amount |
| --- | ---: |
| Physical cash reported | $234.00 |
| Amount owed to school | $282.11 |
| Cash shortfall if the whole school balance were due immediately | **$48.11** |

That $48.11 is a *cash shortfall*, **not a measured operating loss**. Because not all expenses and prepaid student obligations have been reconciled, the app cannot yet establish your true net profit.

## Activate once in Supabase

1. Ensure the prior payment and administrator-role upgrades have been applied successfully.
2. Open [PANTRY_PNL_AND_SCHOOL_RUN_ONCE.sql](./PANTRY_PNL_AND_SCHOOL_RUN_ONCE.sql).
3. Run its entire contents in the Supabase SQL Editor for your existing project.
4. Refresh [Panther Pantry Snack Pass](https://denverufb.github.io/snack/) with Command + Shift + R.
5. Sign in as Administrator, open **Finances → School balance and repayments** and verify the starting balance is $282.11.

The SQL initializes the opening amount just once and does not alter student points, existing sales, inventory, prior payments or existing cash counts.

## Record a repayment

1. **Actually pay the school** outside the POS first.
2. In **Finances**, enter the amount paid.
3. Select the method: Cash, Cash App, Stripe, or Other funds.
4. Optionally add a note, and confirm **Record repayment**.

The debt is reduced when the confirmed payment is saved. The payment is appended to repayment history with a timestamp. The API uses unique request IDs so retries of the same payment do not create duplicates.

Only a signed-in **Administrator** can record repayments. Finance and Finance Viewer users see the balance, repayment history and profit, but cannot edit them.

Paying the school using **Cash** also lowers the cash-on-hand estimate after the last physical cash count. Paying from Cash App, Stripe or Other funds does **not** reduce cash in the physical drawer. The app does not actually send money or connect to the school's bank.

**Example:** Starting from $234 cash and $282.11 owed, a $50 school repayment in physical cash leaves $184 cash and $232.11 owed, so the cash shortfall stays at $48.11. That does not mean the business earned nothing; repayment reduces both cash and what is owed.

## Test before use

The **Admin → Enter a test account** mode has updated Finance screens. In the Administrator practice account, you can simulate school repayments. This will not change the real database. Finance and Finance Viewer practice accounts display the school balance without repayment-editing controls.

## Security and limitations

The school repayment tables are not accessible directly from the browser. Database functions check the signed-in user's permissions. Repayment entry is administrator-only. The Finance Viewer receives read-only amounts and repayment history.

To improve the net-profit report, record other operating expenses in the full Finances screen without re-entering inventory cost or school-debt principal repayments. Continue checking missing purchase costs, Cash App/Stripe fees, cash withdrawals and customer point liabilities. School repayments should not be double-counted as a new cost of goods sold.
