-- =====================================================================
-- File   : 03_rewards_loyalty_tests.sql
-- Module : Rewards, Redemptions & Loyalty Transactions (Member 3 - Tushar)
-- Purpose: Success, invalid-input, boundary, and rollback tests for
--          Member 3's module, plus verification queries.
--
-- Run after:
--   1. 01_customers_loyalty_schema.sql
--   2. 01_customers_loyalty_data.sql
--   3. 03_rewards_loyalty_transactions_schema.sql
--   4. 03_rewards_loyalty_data.sql
--   5. 03_rewards_loyalty_logic.sql
--   6. 04_reports_views.sql
--
-- Note: Uses synthetic sale_ids (900001+) because Member 2's Sales
--       table and sale_id FK are not added yet. Rebuild the database
--       from clean scripts before running integrated Member 2 + 3 demos.
-- =====================================================================

USE loyaltymart;

DROP TEMPORARY TABLE IF EXISTS test_results;
CREATE TEMPORARY TABLE test_results (
    test_no   INT AUTO_INCREMENT PRIMARY KEY,
    test_name VARCHAR(120) NOT NULL,
    result    VARCHAR(4)   NOT NULL,      -- PASS / FAIL
    detail    VARCHAR(255) NULL
);

DROP PROCEDURE IF EXISTS test_expect_error;
DROP PROCEDURE IF EXISTS test_check;

DELIMITER $$

-- Runs p_sql; PASS if it raises an error, FAIL if it succeeds.
CREATE PROCEDURE test_expect_error (IN p_name VARCHAR(120), IN p_sql TEXT)
BEGIN
    DECLARE v_msg TEXT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
        INSERT INTO test_results (test_name, result, detail)
        VALUES (p_name, 'PASS', CONCAT('Rejected: ', LEFT(v_msg, 200)));
    END;

    SET @test_sql = p_sql;
    PREPARE stmt FROM @test_sql;
    EXECUTE stmt;
    DEALLOCATE PREPARE stmt;

    INSERT INTO test_results (test_name, result, detail)
    VALUES (p_name, 'FAIL', 'Statement was accepted but should have failed');
END$$

-- Records PASS when p_condition is true.
CREATE PROCEDURE test_check (IN p_name VARCHAR(120), IN p_condition BOOLEAN)
BEGIN
    INSERT INTO test_results (test_name, result, detail)
    VALUES (p_name, IF(p_condition, 'PASS', 'FAIL'), NULL);
END$$

DELIMITER ;

-- Look up existing Member 1 customers and Member 3 rewards dynamically.
SELECT customer_id INTO @cust1 FROM Customers WHERE phone = '9000000001';
SELECT customer_id INTO @cust2 FROM Customers WHERE phone = '9000000002';

SELECT reward_id INTO @rew_bag       FROM Rewards WHERE reward_name = 'Reusable Cloth Shopping Bag';
SELECT reward_id INTO @rew_voucher50 FROM Rewards WHERE reward_name = 'Rs. 50 Instant Grocery Voucher';
SELECT reward_id INTO @rew_inactive  FROM Rewards WHERE reward_name = 'Seasonal Diwali Sweet Box (Old)';

CALL test_check('Precondition: seed customers and rewards exist',
     @cust1 IS NOT NULL AND @cust2 IS NOT NULL
     AND @rew_bag IS NOT NULL AND @rew_voucher50 IS NOT NULL AND @rew_inactive IS NOT NULL);

-- ---------------------------------------------------------------------
-- A. SUCCESS CASES
-- ---------------------------------------------------------------------

-- A1. Points calculation function (FLOOR(amount / 100)).
CALL test_check('A1 fn_calculate_points(0.00) = 0',      fn_calculate_points(0.00) = 0);
CALL test_check('A1 fn_calculate_points(99.99) = 0',     fn_calculate_points(99.99) = 0);
CALL test_check('A1 fn_calculate_points(100.00) = 1',    fn_calculate_points(100.00) = 1);
CALL test_check('A1 fn_calculate_points(299.99) = 2',    fn_calculate_points(299.99) = 2);
CALL test_check('A1 fn_calculate_points(1550.50) = 15',  fn_calculate_points(1550.50) = 15);

-- A2. Award points for an eligible sale (INR 3500.00 -> 35 pts).
SET @cust1_start := fn_get_points_balance(@cust1);
CALL sp_award_sale_points(@cust1, 900001, 3500.00, @pts_earned);
CALL test_check('A2 sp_award_sale_points returned 35 points',
     @pts_earned = 35);
CALL test_check('A2 Loyalty_Accounts balance increased by 35',
     fn_get_points_balance(@cust1) = @cust1_start + 35);
CALL test_check('A2 EARN row recorded in Loyalty_Transactions',
     (SELECT COUNT(*) FROM Loyalty_Transactions
       WHERE customer_id = @cust1 AND sale_id = 900001
         AND txn_type = 'EARN' AND points = 35) = 1);

-- A3. Redeem an active 25-point reward (@rew_voucher50).
CALL sp_redeem_reward(@cust1, @rew_voucher50, @redemption1);
CALL test_check('A3 redemption row created',
     (SELECT COUNT(*) FROM Redemptions
       WHERE redemption_id = @redemption1
         AND customer_id = @cust1
         AND reward_id = @rew_voucher50
         AND points_used = 25) = 1);
CALL test_check('A3 balance deducted by 25 points',
     fn_get_points_balance(@cust1) = @cust1_start + 10);
CALL test_check('A3 REDEEM row recorded in Loyalty_Transactions with NULL sale_id',
     (SELECT COUNT(*) FROM Loyalty_Transactions
       WHERE customer_id = @cust1 AND reward_id = @rew_voucher50
         AND txn_type = 'REDEEM' AND points = 25 AND sale_id IS NULL) = 1);

-- A4. Redeem remaining exact balance (10 pts -> @rew_bag), reaching 0.
CALL sp_redeem_reward(@cust1, @rew_bag, @redemption2);
CALL test_check('A4 exact-balance redemption leaves balance at start',
     fn_get_points_balance(@cust1) = @cust1_start);

-- A5. Same customer can redeem the same active reward multiple times.
CALL sp_award_sale_points(@cust2, 900002, 2500.00, @pts2);
CALL sp_redeem_reward(@cust2, @rew_bag, @red_m1);
CALL sp_redeem_reward(@cust2, @rew_bag, @red_m2);
CALL test_check('A5 multiple redemptions of same reward allowed',
     (SELECT COUNT(*) FROM Redemptions
       WHERE customer_id = @cust2 AND reward_id = @rew_bag) >= 2);

-- A6. Reporting views show ledger and balance agreement.
CALL test_check('A6 all customers balance matches loyalty ledger',
     (SELECT COUNT(*) FROM vw_customer_loyalty_summary
       WHERE balance_matches_ledger = FALSE) = 0);

-- ---------------------------------------------------------------------
-- B. INVALID INPUT & ROLLBACK CASES (each must be rejected)
-- ---------------------------------------------------------------------

-- Ensure @cust2 has >= 150 points so B8 specifically tests inactive status,
-- not insufficient balance.
CALL sp_award_sale_points(@cust2, 900003, 15000.00, @pts3);

SELECT fn_get_points_balance(@cust1) INTO @bal1_before;
SELECT fn_get_points_balance(@cust2) INTO @bal2_before;
SELECT COUNT(*) INTO @rewards_before     FROM Rewards;
SELECT COUNT(*) INTO @redemptions_before FROM Redemptions;
SELECT COUNT(*) INTO @txns_before        FROM Loyalty_Transactions;

CALL test_expect_error('B1 fn_calculate_points rejects negative amount',
     'SELECT fn_calculate_points(-10.00)');
CALL test_expect_error('B2 fn_calculate_points rejects NULL amount',
     'SELECT fn_calculate_points(NULL)');
CALL test_expect_error('B3 sp_award_sale_points rejects negative amount',
     CONCAT('CALL sp_award_sale_points(', @cust1, ', 900099, -50.00, @x)'));
CALL test_expect_error('B4 sp_award_sale_points rejects unknown customer',
     'CALL sp_award_sale_points(999999, 900099, 500.00, @x)');
CALL test_expect_error('B5 duplicate sale award rejected by procedure',
     CONCAT('CALL sp_award_sale_points(', @cust1, ', 900001, 500.00, @x)'));
CALL test_expect_error('B6 direct duplicate EARN insert rejected by UNIQUE index',
     CONCAT('INSERT INTO Loyalty_Transactions (customer_id, sale_id, reward_id, txn_type, points) ',
            'VALUES (', @cust1, ', 900001, NULL, ''EARN'', 5)'));
CALL test_expect_error('B7 redemption with insufficient balance rejected',
     CONCAT('CALL sp_redeem_reward(', @cust1, ', ', @rew_voucher50, ', @x)'));
CALL test_expect_error('B8 redemption of inactive reward rejected',
     CONCAT('CALL sp_redeem_reward(', @cust2, ', ', @rew_inactive, ', @x)'));
CALL test_expect_error('B9 redemption of unknown reward rejected',
     CONCAT('CALL sp_redeem_reward(', @cust2, ', 999999, @x)'));
CALL test_expect_error('B10 redemption for unknown customer rejected',
     CONCAT('CALL sp_redeem_reward(999999, ', @rew_bag, ', @x)'));
CALL test_expect_error('B11 reward with 0 points_required rejected',
     'INSERT INTO Rewards (reward_name, points_required) VALUES (''Free Item'', 0)');
CALL test_expect_error('B12 reward with negative points_required rejected',
     'INSERT INTO Rewards (reward_name, points_required) VALUES (''Neg Item'', -10)');
CALL test_expect_error('B13 reward with blank/space name rejected',
     'INSERT INTO Rewards (reward_name, points_required) VALUES (''   '', 20)');
CALL test_expect_error('B13b reward with empty or tab/newline name rejected',
     'INSERT INTO Rewards (reward_name, points_required) VALUES (''\t\n'', 20)');
CALL test_expect_error('B14 duplicate reward name rejected',
     'INSERT INTO Rewards (reward_name, points_required) VALUES (''Reusable Cloth Shopping Bag'', 15)');
CALL test_expect_error('B15 EARN ledger row without sale_id rejected (CHECK)',
     CONCAT('INSERT INTO Loyalty_Transactions (customer_id, sale_id, reward_id, txn_type, points) ',
            'VALUES (', @cust1, ', NULL, NULL, ''EARN'', 5)'));
CALL test_expect_error('B16 REDEEM ledger row with sale_id rejected (CHECK)',
     CONCAT('INSERT INTO Loyalty_Transactions (customer_id, sale_id, reward_id, txn_type, points) ',
            'VALUES (', @cust1, ', 900088, ', @rew_bag, ', ''REDEEM'', 5)'));
CALL test_expect_error('B17 zero points in Loyalty_Transactions rejected',
     CONCAT('INSERT INTO Loyalty_Transactions (customer_id, sale_id, reward_id, txn_type, points) ',
            'VALUES (', @cust1, ', 900089, NULL, ''EARN'', 0)'));
CALL test_expect_error('B18 sp_award_sale_points rejects NULL sale_id',
     CONCAT('CALL sp_award_sale_points(', @cust1, ', NULL, 500.00, @x)'));
CALL test_expect_error('B19 sp_redeem_reward rejects NULL reward_id',
     CONCAT('CALL sp_redeem_reward(', @cust2, ', NULL, @x)'));

-- Rollback / atomicity verification: no partial changes left behind.
CALL test_check('B cust1 balance unchanged after failures',
     fn_get_points_balance(@cust1) = @bal1_before);
CALL test_check('B cust2 balance unchanged after failures',
     fn_get_points_balance(@cust2) = @bal2_before);
CALL test_check('B Rewards count unchanged after failures',
     (SELECT COUNT(*) FROM Rewards) = @rewards_before);
CALL test_check('B Redemptions count unchanged after failures',
     (SELECT COUNT(*) FROM Redemptions) = @redemptions_before);
CALL test_check('B Loyalty_Transactions count unchanged after failures',
     (SELECT COUNT(*) FROM Loyalty_Transactions) = @txns_before);

-- ---------------------------------------------------------------------
-- C. BOUNDARY CASES
-- ---------------------------------------------------------------------

-- C1. Purchase under INR 100 awards 0 points and creates no 0-pt ledger row.
SELECT COUNT(*) INTO @txns_c1_before FROM Loyalty_Transactions;
CALL sp_award_sale_points(@cust1, 900004, 99.99, @pts_sub100);
CALL test_check('C1 INR 99.99 awards 0 points',
     @pts_sub100 = 0);
CALL test_check('C1 no 0-point row inserted into Loyalty_Transactions',
     (SELECT COUNT(*) FROM Loyalty_Transactions) = @txns_c1_before);

-- C2. Purchase of exactly INR 100.00 awards 1 point.
CALL sp_award_sale_points(@cust1, 900005, 100.00, @pts_100);
CALL test_check('C2 INR 100.00 awards exactly 1 point',
     @pts_100 = 1);

-- C3. Minimum valid reward cost (1 point) is accepted and redeemable.
INSERT INTO Rewards (reward_name, points_required, is_active)
VALUES ('Test 1-Point Candy', 1, TRUE);
SET @rew_1pt := LAST_INSERT_ID();
CALL sp_redeem_reward(@cust1, @rew_1pt, @red_1pt);
CALL test_check('C3 1-point reward redeemed cleanly',
     fn_get_points_balance(@cust1) = @bal1_before);

-- C4. Final ledger-to-balance audit passes for every customer.
CALL test_check('C4 zero ledger discrepancies across all customers',
     (SELECT COUNT(*) FROM vw_customer_loyalty_summary
       WHERE balance_matches_ledger = FALSE) = 0);

-- ---------------------------------------------------------------------
-- D. RESULTS AND VERIFICATION
-- ---------------------------------------------------------------------

SELECT * FROM test_results ORDER BY test_no;

SELECT SUM(result = 'PASS') AS passed,
       SUM(result = 'FAIL') AS failed,
       COUNT(*)             AS total
  FROM test_results;

-- Inspect final module views.
SELECT * FROM vw_customer_loyalty_summary ORDER BY customer_id;
SELECT * FROM vw_reward_redemption_summary ORDER BY reward_id;
SELECT * FROM vw_loyalty_transaction_ledger ORDER BY loyalty_txn_id;

DROP PROCEDURE IF EXISTS test_expect_error;
DROP PROCEDURE IF EXISTS test_check;
