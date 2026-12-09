# LoyaltyMart — Final Database Execution & Verification Guide

This guide documents the exact execution order, dependencies, read-only orphan inspection queries, non-destructive upgrade steps for an existing populated database, and verification steps for the **LoyaltyMart** MySQL 8.0+ database (`loyaltymart`).

---

## 1. Script Classification & Fresh-Database Execution Order

For a **brand-new / disposable database**, execute the SQL scripts inside `sql/` in the exact order below:

| Step | Script | Category | Destructive? | Purpose |
| :--- | :--- | :--- | :---: | :--- |
| 1 | `sql/01_customers_loyalty_schema.sql` | DB + Tables + Logic (M1) | **Yes (`DROP TABLE`)** | Creates `loyaltymart`, `Customers`, `Loyalty_Accounts`, M1 routines, `vw_customer_profile`. |
| 2 | `sql/01_customers_loyalty_data.sql` | Sample Data (M1) | No | Inserts 10 sample customers via `sp_add_customer` (opens 10 `Loyalty_Accounts` at 0 pts). |
| 3 | `sql/02_products_sales_schema.sql` | Tables & Indexes (M2) | **Yes (`DROP TABLE`)** | Creates `Products`, `Sales`, `Sale_Items`, constraints, and indexes. |
| 4 | `sql/02_products_sales_data.sql` | Sample Data (M2) | No | Inserts 12 sample products across 5 categories. |
| 5 | `sql/02_products_sales_logic.sql` | Functions, Procs, Views (M2) | Replaces routines/views only | Creates `fn_calculate_line_total`, M2 procedures (`sp_record_sale`, etc.), and 4 sales/stock views. |
| 6 | `sql/03_rewards_loyalty_transactions_schema.sql` | Tables & Indexes (M3) | **Yes (`DROP TABLE`)** | Creates `Rewards`, `Redemptions`, `Loyalty_Transactions`, constraints, and indexes. |
| 7 | `sql/03_rewards_loyalty_data.sql` | Sample Data (M3) | No | Inserts 8 sample rewards (7 active, 1 inactive). |
| 8 | `sql/03_rewards_loyalty_logic.sql` | Function & Procedures (M3) | Replaces routines only | Creates `fn_calculate_points`, base `sp_award_sale_points`, and `sp_redeem_reward`. |
| 9 | `sql/03_sales_loyalty_integration.sql` | **Integration Migration & Logic** | **Non-destructive** | Inspects `Loyalty_Transactions` for orphaned `sale_id`s, safely adds `fk_loyalty_txn_sale` (`ON UPDATE RESTRICT ON DELETE RESTRICT`), upgrades `sp_award_sale_points`, and creates `sp_complete_sale` & `sp_retry_sale_points`. |
| 10 | `sql/04_reports_views.sql` | Views & Report Queries | Replaces views only | Creates all 7 loyalty & integrated views plus analytical report queries. |
| 11 | `sql/05_integration_tests.sql` | **End-to-End Integration Tests** | Adds persistent test rows | Runs `TEST A`–`TEST G`. **Run ONLY on a fresh or disposable test database.** |

---

## 2. Standalone Module Test Scripts (Do Not Run After Integration)

- `sql/01_customers_loyalty_tests.sql` — Standalone M1 test (inserts 4 persistent test customers).
- `sql/02_products_sales_tests.sql` — Standalone M2 test (inserts 2 products, updates milk price, creates 4 direct `Sales` without loyalty awards).
- `sql/03_rewards_loyalty_tests.sql` — **Pre-integration standalone M3 test only** (inserts synthetic `sale_id`s `900001`, `900002`, `900003`, `900005` plus redemptions and `'Test 1-Point Candy'`). **Do NOT run after Step 9**, because `fk_loyalty_txn_sale` rejects nonexistent `sale_id`s.

---

## 3. Integrating an Existing Populated `loyaltymart` Database (Non-Destructive)

> [!CAUTION]
> **NEVER** run `01_customers_loyalty_schema.sql`, `02_products_sales_schema.sql`, or `03_rewards_loyalty_transactions_schema.sql` on an existing populated database—each starts with `DROP TABLE IF EXISTS` and will destroy existing rows.
> **NEVER** run `05_integration_tests.sql` on a populated database you want to keep clean—it inserts persistent test products, sales, redemptions, and loyalty transactions.

Follow this safe, non-destructive process instead:

### Step A — Back Up First
```powershell
& "C:\Program Files\MySQL\MySQL Server 8.0\bin\mysqldump.exe" -u <user> -p loyaltymart > loyaltymart_backup.sql
```

### Step B — Read-Only Diagnostic Inspection
Run these `SELECT` queries first to inspect what exists and identify any orphaned `sale_id`s (such as `900001`, `900002`, `900003`, `900005` from `03_rewards_loyalty_tests.sql`) plus their downstream redemptions and balance impacts:

```sql
USE loyaltymart;

-- 1. Identify all orphaned sale_id rows in Loyalty_Transactions
SELECT lt.loyalty_txn_id,
       lt.customer_id,
       c.full_name,
       lt.sale_id AS orphaned_sale_id,
       lt.txn_type,
       lt.points,
       lt.txn_date,
       lt.description,
       CASE
           WHEN lt.sale_id >= 900000 THEN 'TEST_GENERATED (sale_id >= 900000)'
           ELSE 'UNEXPECTED_ORPHAN'
       END AS classification
  FROM Loyalty_Transactions lt
  LEFT JOIN Sales s ON s.sale_id = lt.sale_id
  JOIN Customers c  ON c.customer_id = lt.customer_id
 WHERE lt.sale_id IS NOT NULL
   AND s.sale_id IS NULL
 ORDER BY lt.loyalty_txn_id;

-- 2. Inspect ALL loyalty transactions (EARN and REDEEM) for those affected customers
SELECT lt.loyalty_txn_id,
       lt.customer_id,
       c.full_name,
       lt.txn_type,
       lt.sale_id,
       lt.reward_id,
       lt.points,
       lt.txn_date,
       lt.description
  FROM Loyalty_Transactions lt
  JOIN Customers c ON c.customer_id = lt.customer_id
 WHERE lt.customer_id IN (
       SELECT DISTINCT lt2.customer_id
         FROM Loyalty_Transactions lt2
         LEFT JOIN Sales s2 ON s2.sale_id = lt2.sale_id
        WHERE lt2.sale_id IS NOT NULL AND s2.sale_id IS NULL
 )
 ORDER BY lt.customer_id, lt.loyalty_txn_id;

-- 3. Inspect Redemptions for those affected customers + test-only rewards
SELECT rd.redemption_id,
       rd.customer_id,
       c.full_name,
       rd.reward_id,
       r.reward_name,
       rd.points_used,
       rd.redemption_date
  FROM Redemptions rd
  JOIN Customers c ON c.customer_id = rd.customer_id
  JOIN Rewards r   ON r.reward_id = rd.reward_id
 WHERE rd.customer_id IN (
       SELECT DISTINCT lt2.customer_id
         FROM Loyalty_Transactions lt2
         LEFT JOIN Sales s2 ON s2.sale_id = lt2.sale_id
        WHERE lt2.sale_id IS NOT NULL AND s2.sale_id IS NULL
 )
 ORDER BY rd.redemption_id;

SELECT * FROM Rewards WHERE reward_name = 'Test 1-Point Candy';

-- 4. Compare Loyalty_Accounts.points_balance vs ledger net points
SELECT c.customer_id,
       c.full_name,
       la.points_balance AS current_balance,
       COALESCE(SUM(CASE WHEN lt.txn_type = 'EARN'
                         THEN CAST(lt.points AS SIGNED)
                         ELSE -CAST(lt.points AS SIGNED) END), 0) AS ledger_net_points
  FROM Customers c
  JOIN Loyalty_Accounts la ON la.customer_id = c.customer_id
  LEFT JOIN Loyalty_Transactions lt ON lt.customer_id = c.customer_id
 GROUP BY c.customer_id, c.full_name, la.points_balance
 ORDER BY c.customer_id;
```

### Step C — Safe Reconciliation (Manual DBA Decision)
- **Never** delete only the `EARN` rows (`900001`–`900005`) while leaving `REDEEM` rows, `Redemptions`, and `+155` points balance on customer 2 (`Diya Kapoor`) untouched, or `points_balance` and the ledger will diverge.
- **Never** fabricate fake `Sales` rows for `900001`–`900005`.
- Choose the appropriate option after reviewing Query 1–4 output:
  - **If all rows in `Loyalty_Transactions` / `Redemptions` are solely from `03_rewards_loyalty_tests.sql`** (no real business sales/redemptions exist): archive or reset only after explicit approval, or test on a separate clean/disposable database.
  - **If legitimate business records also exist:** archive the verified test-only rows into audit tables first, reverse the exact test `Loyalty_Transactions`, dependent test `Redemptions`, test-induced `points_balance` deltas, and `'Test 1-Point Candy'` in a single explicit transaction, verify Query 1 returns 0 rows and Query 4 balances match, then proceed to Step D.

### Step D — Run Only Non-Destructive Logic, Migration, and View Scripts
Once Query 1 returns **0 orphaned rows** (and assuming Member 2's tables `Products`, `Sales`, `Sale_Items` already exist):
1. `sql/02_products_sales_logic.sql` *(updates M2 routines/views; no `DROP TABLE`)*
2. `sql/03_rewards_loyalty_logic.sql` *(applies `sp_redeem_reward` handler fix; no `DROP TABLE`)*
3. `sql/03_sales_loyalty_integration.sql` *(adds `fk_loyalty_txn_sale`, upgrades `sp_award_sale_points`, creates `sp_complete_sale` & `sp_retry_sale_points`)*
4. `sql/04_reports_views.sql` *(creates/replaces the 7 loyalty & integrated views)*

---

## 4. Running in MySQL Workbench

> **Note:** MySQL Workbench does not execute `SOURCE` commands inside SQL tabs. Open and run each `.sql` file individually.

1. Connect to **MySQL80** in MySQL Workbench.
2. Open each script in order via **File -> Open SQL Script...** and click **Execute (`Ctrl+Shift+Enter`)**.
3. Check the **Action Output** panel after every script before running the next.
4. For **full end-to-end testing**, run Steps 1–11 on a **fresh/disposable test build** (never run Step 11 on a populated database you want to preserve), and inspect the `test_results` and summary (`failed = 0`) result tabs in `05_integration_tests.sql`.

---

## 5. Running from PowerShell / Command Line (`mysql` CLI)

On a **fresh or disposable test build** (Steps 1–11):

```powershell
$mysql = "C:\Program Files\MySQL\MySQL Server 8.0\bin\mysql.exe"
$scripts = @(
    "sql\01_customers_loyalty_schema.sql",
    "sql\01_customers_loyalty_data.sql",
    "sql\02_products_sales_schema.sql",
    "sql\02_products_sales_data.sql",
    "sql\02_products_sales_logic.sql",
    "sql\03_rewards_loyalty_transactions_schema.sql",
    "sql\03_rewards_loyalty_data.sql",
    "sql\03_rewards_loyalty_logic.sql",
    "sql\03_sales_loyalty_integration.sql",
    "sql\04_reports_views.sql",
    "sql\05_integration_tests.sql"
)
foreach ($s in $scripts) {
    Write-Host "Running $s..."
    Get-Content $s -Raw | & $mysql -u root -p --table
    if ($LASTEXITCODE -ne 0) { throw "Failed on $s" }
}
```

---

## 6. Final Verification Queries

Run these read-only checks after integration to confirm schema and data health:

```sql
USE loyaltymart;

-- 1. Confirm all 8 base tables and 12 views exist
SHOW FULL TABLES;

-- 2. Confirm fk_loyalty_txn_sale is active with RESTRICT referential actions
SELECT rc.CONSTRAINT_NAME,
       rc.TABLE_NAME,
       kcu.COLUMN_NAME,
       rc.REFERENCED_TABLE_NAME,
       kcu.REFERENCED_COLUMN_NAME,
       rc.UPDATE_RULE,
       rc.DELETE_RULE
  FROM information_schema.REFERENTIAL_CONSTRAINTS rc
  JOIN information_schema.KEY_COLUMN_USAGE kcu
    ON kcu.CONSTRAINT_SCHEMA = rc.CONSTRAINT_SCHEMA
   AND kcu.CONSTRAINT_NAME   = rc.CONSTRAINT_NAME
   AND kcu.TABLE_NAME        = rc.TABLE_NAME
 WHERE rc.CONSTRAINT_SCHEMA = 'loyaltymart'
 ORDER BY rc.TABLE_NAME, rc.CONSTRAINT_NAME;

-- 3. Confirm zero ledger discrepancies and zero pending sales
SELECT * FROM vw_customer_loyalty_summary WHERE balance_matches_ledger = FALSE;
SELECT * FROM vw_sale_loyalty_details WHERE loyalty_txn_status = 'PENDING_AWARD';

-- 4. Inspect integrated customer & sales summary
SELECT * FROM vw_customer_purchase_loyalty_summary ORDER BY total_purchase_amount DESC;
```
