-- =====================================================================
-- File   : 03_rewards_loyalty_data.sql
-- Module : Rewards, Redemptions & Loyalty Transactions (Member 3 - Tushar)
-- Purpose: Fictional sample rewards catalogue for LoyaltyMart.
--          Includes both active rewards across point tiers and an
--          inactive (discontinued) reward for testing and reporting.
--
-- Note: Sample Loyalty_Transactions and Redemptions are NOT seeded
--       here with fabricated sale_ids, so this file remains 100%
--       compatible once Member 2 adds Sales and the sale_id FK.
--
-- Run order: AFTER 03_rewards_loyalty_transactions_schema.sql on a
--            fresh database.
-- =====================================================================

USE loyaltymart;

INSERT INTO Rewards (reward_name, points_required, is_active) VALUES
    ('Reusable Cloth Shopping Bag',       10, TRUE),
    ('Rs. 50 Instant Grocery Voucher',    25, TRUE),
    ('1L Cold-Pressed Mustard Oil Pack',  50, TRUE),
    ('Rs. 150 Fresh Produce Voucher',     75, TRUE),
    ('Rs. 250 Supermarket Gift Card',    120, TRUE),
    ('5kg Premium Basmati Rice Pack',    200, TRUE),
    ('Rs. 1000 Festive Shopping Hamper', 500, TRUE),
    ('Seasonal Diwali Sweet Box (Old)',  150, FALSE);

-- Quick check: 8 rewards loaded (7 active, 1 inactive).
SELECT COUNT(*) AS total_rewards,
       SUM(is_active = TRUE)  AS active_rewards,
       SUM(is_active = FALSE) AS inactive_rewards
  FROM Rewards;
