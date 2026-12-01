# Panther Pantry: Restore Administrator Access and Manage Staff Permissions

## What this corrects

The primary administrator login previously provided in Supabase Auth is restored as the **sole administrator**, with access to every tab and feature:

**POS, Classic Checkout, Students, Snacks, Activity, Finances, Finance Overview, and Admin.**

The Admin screen also has a filter for **All / Administrator / Cashier / Finance / Stocker / Finance Viewer** accounts. Each employee has an **Access** button for granting or removing access to individual areas.

Employees can NEVER be granted the Admin area, your personal prepaid-points/running-account switch, your personal account balance, or administrator-only record deletion. The Finance report remains read-only for staff; individual stock counts can be edited only when you allow Stock Edit.

## Activate the repair

1. Open [RESTORE_ADMIN_AND_CUSTOM_ACCESS.sql](./RESTORE_ADMIN_AND_CUSTOM_ACCESS.sql).
2. Run the full script in your existing **Supabase SQL Editor** for project `sjfbullohvrewfnslnmp`.
3. Refresh [Snack Pass](https://denverufb.github.io/snack/) using **Command + Shift + R**.
4. Log in with your administrator account. Open **Admin > Staff accounts and permissions**.
5. Choose a role filter to view the corresponding staff list. In a staff row, choose a new role from the dropdown, or click **Access** to customize that one employee's permissions and **Save employee access**.

The role defaults are:
- **Cashier:** POS, Students
- **Finance:** Activity, Finances, Finance Overview
- **Stocker:** Snacks, Activity, Update Stock Counts
- **Finance Viewer:** Finance Overview only
- **Primary Administrator:** Every area, always

Changing a role resets that employee's custom tab choices to the new role's defaults. Customizing the checkboxes afterward overrides the preset. Access changes require the employee to refresh or sign back in to see updated tabs.

## Privacy

The personal running-account settings and charges remain in **your Admin area only**. Staff Finance views do not receive your personal account balances or payment ledger fields. Aggregate snack sales remain included so sales totals stay accurate.

The access permissions are stored in Supabase and enforced using Row Level Security and server-side permission checks. Editing only the browser's UI does not grant staff access.

## Important

The new SQL requires the preceding role and payment migrations to have run successfully. **Do not run an older role migration again after this repair**, because it can overwrite these permissions.

If Supabase reports an error, copy the exact SQL error including its line number. A failed migration transaction does not partially apply the changes.

The GitHub website scripts have been updated, but the live database cannot be changed from GitHub alone.
