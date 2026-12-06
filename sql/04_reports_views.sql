-- =====================================================================
-- Supermarket Loyalty Point & Purchase System
-- File   : 04_reports_views.sql
-- Module : Loyalty Views & Reports (Member 3 - Tushar)
-- DBMS   : MySQL 8.0+ (compliant with ONLY_FULL_GROUP_BY)
--
-- Contents
--   1. Views :
--        - vw_customer_loyalty_summary
--        - vw_loyalty_transaction_ledger
--        - vw_redemption_history
--        - vw_reward_redemption_summary
--   2. Sample analytical report queries (joins, aggregates, subqueries)
--
-- Integration note (Member 2 dependency):
--   Sales-joined reports (e.g., customer purchase history combined with
--   receipt totals and points earned per sale) will be added after
--   Member 2 implements Products, Sales, and Sale_Items.
--
-- Run order: AFTER 01_customers_loyalty_schema.sql and
--            03_rewards_loyalty_transactions_schema.sql.
-- =====================================================================

USE loyaltymart;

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
-- 5. SAMPLE REPORT QUERIES
-- ---------------------------------------------------------------------

-- R1. Customer loyalty balances and earned/redeemed totals (highest balance first)
SELECT customer_id,
       full_name,
       current_balance,
       total_points_earned,
       total_points_redeemed,
       balance_matches_ledger
  FROM vw_customer_loyalty_summary
 ORDER BY current_balance DESC, customer_id ASC;

-- R2. Ledger integrity audit (returns rows ONLY if any balance disagrees with ledger)
SELECT customer_id,
       full_name,
       current_balance,
       ledger_net_points
  FROM vw_customer_loyalty_summary
 WHERE balance_matches_ledger = FALSE;

-- R3. Active rewards ranked by redemption count
SELECT reward_id,
       reward_name,
       points_required,
       times_redeemed,
       total_points_spent
  FROM vw_reward_redemption_summary
 WHERE is_active = TRUE
 ORDER BY times_redeemed DESC, points_required ASC;

-- R4. Customers eligible to redeem at least one active reward (subquery example)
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
