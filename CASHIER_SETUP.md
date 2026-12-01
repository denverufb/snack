# Cashier account setup

The Admin tab can securely create and manage up to 15 active student cashier logins. Each completed checkout is already saved with the signed-in cashier's `staff_id`; the Admin tab uses that audit trail to show purchase count, sales total, last checkout, and item-level history.

## One-time Supabase setup

This website is hosted on GitHub Pages, but `create-cashier` runs inside **Supabase**. Committing the TypeScript file to GitHub does not deploy the function.

1. Run [`upgrade_cashier_accounts.sql`](./upgrade_cashier_accounts.sql) once in the existing project's **SQL Editor** after `ADMIN_UPGRADE_RUN_ONCE.sql`.
2. Open the Supabase project's **Edge Functions** page and check whether a function named **`create-cashier`** already exists.
3. Deploy or redeploy the **latest** [`supabase/functions/create-cashier/index.ts`](./supabase/functions/create-cashier/index.ts), using either method below.
4. Ensure **Verify JWT with legacy secret** is **OFF** for this function. The website uses an `sb_publishable_*` API key; Supabase's legacy gateway JWT check may reject that key. The function itself still verifies the signed-in user's access token and requires an active `admin` staff role.
5. If you set the optional secret `SITE_ORIGIN`, use `https://denverufb.github.io`. A full URL with `/snack/` also works with the updated function.
6. Add `https://denverufb.github.io/snack/` under **Authentication > URL Configuration > Redirect URLs**, for password reset links.

**Deploy using the Supabase dashboard (no terminal):** In **Edge Functions**, use **Deploy a new function > Via Editor** if `create-cashier` does not exist; name it exactly `create-cashier`, paste the contents of `index.ts` and deploy. If it already exists, open it, edit its code to match `index.ts`, and redeploy. In its **Details / Function configuration** page, disable the legacy JWT verification setting. The project is `sjfbullohvrewfnslnmp`.

**Deploy using the CLI (from the root of this repository):**

```sh
supabase login
supabase link --project-ref sjfbullohvrewfnslnmp
supabase functions deploy create-cashier --no-verify-jwt
```

The repository also contains [`supabase/config.toml`](./supabase/config.toml) with `verify_jwt = false` so future CLI deployments preserve this setting.

**Security:** Do not put the Supabase service-role key in GitHub, browser JavaScript, or a chat message. Supabase automatically provides its server-side secrets to the Edge Function. Disabling the *gateway's legacy check* is safe here only because the function explicitly validates the signed-in user's access token with Supabase Auth and verifies administrator membership before creating any account.

### If cashier creation still fails

- **404 / requested function not found:** `create-cashier` was never deployed to this Supabase project or its name differs.
- **401 / invalid JWT:** Check the latest deployment, switch off **Verify JWT with legacy secret**, and sign out/in again.
- **403 / administrator only:** The current Supabase Auth user must have an active `public.staff` row with `role = 'admin'`.
- **500 / server configuration missing:** Verify the project has the required server-side Supabase environment variables in **Edge Functions > Secrets**; do not paste them into the website.
- **Failed to send request / CORS:** Check the function exists, is deployed, the website is using the correct Supabase project, and the updated CORS handling is deployed. Read **Edge Functions > create-cashier > Logs** and **Invocations** for the exact response.
- **Email already registered:** That email already has a Supabase Auth user. Do not duplicate it; review and enroll it through approved administrator processes.

## Creating cashier accounts

1. Sign in with the administrator account and open **Admin**.
2. Under **Cashier accounts**, enter the student's name, login email, and a temporary password of at least 12 characters.
3. Create the account and share the temporary password privately.
4. At first sign-in, the cashier is required to replace the temporary password before the register opens.

Administrators can disable or re-enable a cashier without deleting their purchase history, send password-reset emails, and inspect every snack purchase attributed to a cashier. The database trigger enforces a maximum of 15 active regular cashier accounts; the administrator does not count toward that limit.

## Security model

- Only a valid, active administrator session can call the account-creation function.
- The Supabase service-role key stays inside the deployed Edge Function.
- Cashier passwords are sent over HTTPS to Supabase Auth and are not stored in the staff table or transaction records.
- Account management and cashier purchase reports are checked again by administrator-only database RPCs.
- Disabling a cashier immediately makes `is_staff()` fail and blocks that login from the app while preserving its audit history.
