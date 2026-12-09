-- =====================================================================
-- Supermarket Loyalty Point & Purchase System
-- File   : 04_reports_views.sql
-- Module : Loyalty & Integrated Sales Reports (Member 3 - Tushar)
-- DBMS   : MySQL 8.0+ (compliant with ONLY_FULL_GROUP_BY)
--
-- Contents
--   1. Core Loyalty Views (Member 3):
--        - vw_customer_loyalty_summary
--        - vw_loyalty_transaction_ledger
--        - vw_redemption_history
--        - vw_reward_redemption_summary
--   2. Integrated Sales + Loyalty Views (Member 2 + Member 3):
--        - vw_customer_purchase_loyalty_summary
--        - vw_sale_loyalty_details
--        - vw_category_sales_summary (reuses Member 2's vw_product_sales_summary)
--      NOTE: Member 2's vw_customer_purchase_history and
--            vw_product_sales_summary (in 02_products_sales_logic.sql)
--            are reused directly without duplicating view definitions.
--   3. Sample analytical report queries (joins, aggregates, subqueries)
--
-- Run order: AFTER
--   - 01_customers_loyalty_schema.sql
--   - 02_products_sales_schema.sql
--   - 02_products_sales_logic.sql
--   - 03_rewards_loyalty_transactions_schema.sql
--   - 03_rewards_loyalty_logic.sql
--   - 03_sales_loyalty_integration.sql
-- =====================================================================

USE loyaltymart;

DROP VIEW IF EXISTS vw_category_sales_summary;
DROP VIEW IF EXISTS vw_sale_loyalty_details;
DROP VIEW IF EXISTS vw_customer_purchase_loyalty_summary;
DROP VIEW IF EXISTS vw_reward_redemption_summary;
DROP VIEW IF EXISTS vw_redemption_history;
DROP VIEW IF EXISTS vw_loyalty_transaction_ledger;
DROP VIEW IF EXISTS vw_customer_loyalty_summary;

-- ---------------------------------------------------------------------
-- 1. VIEW: Customer loyalty summary (balances + earned/redeemed audit)
--    NOTE: CAST(lt.points AS SIGNED) prevents MySQL 8.0 unsigned
--          underflow when negating REDEEM points.
-- ---------------------------------------------------------------------
CREATE VIEW vw_customer_loyalty_summary AS
SELECT c.customer_id,
       c.full_name,
       c.phone,
       c.registration_date,
       la.points_balance AS current_balance,
       COALESCE(SUM(CASE WHEN lt.txn_type = 'EARN'
                         THEN lt.points ELSE 0 END), 0) AS total_points_earned,
       COALESCE(SUM(CASE WHEN lt.txn_type = 'REDEEM'
                         THEN lt.points ELSE 0 END), 0) AS total_points_redeemed,
       COALESCE(SUM(CASE WHEN lt.txn_type = 'EARN'
                         THEN CAST(lt.points AS SIGNED)
                         ELSE -CAST(lt.points AS SIGNED) END), 0) AS ledger_net_points,
       (la.points_balance = COALESCE(
           SUM(CASE WHEN lt.txn_type = 'EARN'
                    THEN CAST(lt.points AS SIGNED)
                    ELSE -CAST(lt.points AS SIGNED) END), 0)
       ) AS balance_matches_ledger,
       COUNT(lt.loyalty_txn_id) AS total_transactions,
       MAX(lt.txn_date)         AS last_loyalty_activity
  FROM Customers c
  JOIN Loyalty_Accounts la
    ON la.customer_id = c.customer_id
  LEFT JOIN Loyalty_Transactions lt
    ON lt.customer_id = c.customer_id
 GROUP BY c.customer_id,
          c.full_name,
          c.phone,
          c.registration_date,
          la.points_balance;

-- ---------------------------------------------------------------------
-- 2. VIEW: Complete loyalty transaction ledger (chronological audit)
-- ---------------------------------------------------------------------
CREATE VIEW vw_loyalty_transaction_ledger AS
SELECT lt.loyalty_txn_id,
       lt.txn_date,
       lt.customer_id,
       c.full_name,
       lt.txn_type,
       lt.points,
       CASE WHEN lt.txn_type = 'EARN'
            THEN CAST(lt.points AS SIGNED)
            ELSE -CAST(lt.points AS SIGNED)
       END AS signed_points,
       lt.sale_id,
       lt.reward_id,
       r.reward_name,
       lt.description
  FROM Loyalty_Transactions lt
  JOIN Customers c
    ON c.customer_id = lt.customer_id
  LEFT JOIN Rewards r
    ON r.reward_id = lt.reward_id;

-- ---------------------------------------------------------------------
-- 3. VIEW: Reward redemption history
-- ---------------------------------------------------------------------
CREATE VIEW vw_redemption_history AS
SELECT rd.redemption_id,
       rd.redemption_date,
       rd.customer_id,
       c.full_name,
       c.phone,
       rd.reward_id,
       r.reward_name,
       rd.points_used
  FROM Redemptions rd
  JOIN Customers c
    ON c.customer_id = rd.customer_id
  JOIN Rewards r
    ON r.reward_id = rd.reward_id;

-- ---------------------------------------------------------------------
-- 4. VIEW: Reward popularity and redemption totals
-- ---------------------------------------------------------------------
CREATE VIEW vw_reward_redemption_summary AS
SELECT r.reward_id,
       r.reward_name,
       r.points_required,
       r.is_active,
       COUNT(rd.redemption_id)          AS times_redeemed,
       COALESCE(SUM(rd.points_used), 0) AS total_points_spent,
       MAX(rd.redemption_date)          AS last_redeemed_at
  FROM Rewards r
  LEFT JOIN Redemptions rd
    ON rd.reward_id = r.reward_id
 GROUP BY r.reward_id,
          r.reward_name,
          r.points_required,
          r.is_active;

-- ---------------------------------------------------------------------
-- 5. INTEGRATED VIEW: Customer purchase + loyalty summary
--    Pre-aggregates Sales per customer before joining 1:1 with
--    vw_customer_loyalty_summary so multi-sale / multi-txn customers
--    never suffer Cartesian join fan-out or duplicate counting.
--    Includes customers with zero purchases or zero-point purchases.
-- ---------------------------------------------------------------------
CREATE VIEW vw_customer_purchase_loyalty_summary AS
SELECT cls.customer_id,
       cls.full_name,
       cls.phone,
       COALESCE(sa.number_of_purchases, 0)     AS number_of_purchases,
       COALESCE(sa.total_purchase_amount, 0.00) AS total_purchase_amount,
       cls.total_points_earned,
       cls.total_points_redeemed,
       cls.current_balance,
       cls.balance_matches_ledger,
       sa.last_purchase_date,
       cls.last_loyalty_activity
  FROM vw_customer_loyalty_summary cls
  LEFT JOIN (
      SELECT s.customer_id,
             COUNT(s.sale_id)                    AS number_of_purchases,
             COALESCE(SUM(s.total_amount), 0.00) AS total_purchase_amount,
             MAX(s.sale_date)                    AS last_purchase_date
        FROM Sales s
       GROUP BY s.customer_id
  ) sa
    ON sa.customer_id = cls.customer_id;

-- ---------------------------------------------------------------------
-- 6. INTEGRATED VIEW: Per-sale loyalty earning status & details
--    Reuses Member 2's vw_sales_summary (1 row per sale) and
--    fn_calculate_points(). uq_loyalty_txn_sale_type ensures at most one
--    'EARN' row per sale_id (zero duplicate rows).
--    Statuses:
--      * AWARDED       : EARN transaction recorded for this sale
--      * NOT_ELIGIBLE  : Sale total < INR 100.00 (0 eligible points)
--      * PENDING_AWARD : Eligible sale (>= INR 100.00) missing EARN row;
--                        recover via sp_retry_sale_points(sale_id, @pts)
-- ---------------------------------------------------------------------
CREATE VIEW vw_sale_loyalty_details AS
SELECT vss.sale_id,
       vss.customer_id,
       vss.full_name,
       vss.sale_date,
       vss.item_count,
       vss.total_units,
       vss.total_amount                      AS total_sale_amount,
       fn_calculate_points(vss.total_amount) AS expected_points,
       COALESCE(lt.points, 0)                AS points_earned,
       lt.loyalty_txn_id,
       lt.txn_date                           AS loyalty_txn_date,
       CASE
           WHEN lt.loyalty_txn_id IS NOT NULL THEN 'AWARDED'
           WHEN fn_calculate_points(vss.total_amount) = 0 THEN 'NOT_ELIGIBLE'
           ELSE 'PENDING_AWARD'
       END AS loyalty_txn_status
  FROM vw_sales_summary vss
  LEFT JOIN Loyalty_Transactions lt
    ON lt.sale_id  = vss.sale_id
   AND lt.txn_type = 'EARN';

-- ---------------------------------------------------------------------
-- 7. INTEGRATED VIEW: Category-level sales, revenue & stock report
--    Reuses Member 2's vw_product_sales_summary without duplicating it.
-- ---------------------------------------------------------------------
CREATE VIEW vw_category_sales_summary AS
SELECT pss.category,
       COUNT(*)                              AS product_count,
       COALESCE(SUM(pss.stock_quantity), 0)  AS total_stock_units,
       SUM(pss.stock_quantity = 0)           AS out_of_stock_products,
       COALESCE(SUM(pss.times_sold), 0)      AS total_sale_line_items,
       COALESCE(SUM(pss.total_units_sold), 0) AS total_units_sold,
       COALESCE(SUM(pss.total_revenue), 0.00) AS total_revenue
  FROM vw_product_sales_summary pss
 GROUP BY pss.category;

-- ---------------------------------------------------------------------
-- 8. SAMPLE REPORT QUERIES
-- ---------------------------------------------------------------------

-- R1. Customer purchase and loyalty overview (highest spend first)
SELECT customer_id,
       full_name,
       number_of_purchases,
       total_purchase_amount,
       total_points_earned,
       total_points_redeemed,
       current_balance,
       balance_matches_ledger
  FROM vw_customer_purchase_loyalty_summary
 ORDER BY total_purchase_amount DESC, customer_id ASC;

-- R2. Ledger integrity audit (returns rows ONLY if any balance disagrees with ledger)
SELECT customer_id,
       full_name,
       current_balance,
       ledger_net_points
  FROM vw_customer_loyalty_summary
 WHERE balance_matches_ledger = FALSE;

-- R3. Sales pending loyalty point award (returns rows ONLY if recovery is needed)
SELECT sale_id,
       customer_id,
       full_name,
       sale_date,
       total_sale_amount,
       expected_points,
       loyalty_txn_status
  FROM vw_sale_loyalty_details
 WHERE loyalty_txn_status = 'PENDING_AWARD'
 ORDER BY sale_id ASC;

-- R4. Per-sale loyalty earning breakdown
SELECT sale_id,
       customer_id,
       full_name,
       sale_date,
       total_sale_amount,
       points_earned,
       loyalty_txn_status
  FROM vw_sale_loyalty_details
 ORDER BY sale_id DESC;

-- R5. Product & category sales revenue (reusing Member 2's vw_product_sales_summary)
SELECT product_id,
       product_name,
       category,
       times_sold,
       total_units_sold,
       total_revenue
  FROM vw_product_sales_summary
 ORDER BY total_revenue DESC, product_id ASC;

SELECT category,
       product_count,
       total_stock_units,
       total_units_sold,
       total_revenue
  FROM vw_category_sales_summary
 ORDER BY total_revenue DESC, category ASC;

-- R6. Reused Member 2 customer purchase history view
SELECT sale_id,
       sale_date,
       customer_id,
       full_name,
       product_name,
       quantity,
       unit_price,
       line_total,
       sale_total_amount
  FROM vw_customer_purchase_history
 ORDER BY sale_date DESC, sale_id DESC, sale_item_id ASC;

-- R7. Active rewards ranked by redemption count
SELECT reward_id,
       reward_name,
       points_required,
       times_redeemed,
       total_points_spent
  FROM vw_reward_redemption_summary
 WHERE is_active = TRUE
 ORDER BY times_redeemed DESC, points_required ASC;

-- R8. Customers eligible to redeem at least one active reward (subquery example)
SELECT c.customer_id,
       c.full_name,
       la.points_balance
  FROM Customers c
  JOIN Loyalty_Accounts la
    ON la.customer_id = c.customer_id
 WHERE la.points_balance >= (
       SELECT MIN(r.points_required)
         FROM Rewards r
        WHERE r.is_active = TRUE
 )
 ORDER BY la.points_balance DESC, c.customer_id ASC;
