-- =====================================================================
-- Supermarket Loyalty Point & Purchase System
-- File   : 05_integration_tests.sql
-- Module : End-to-End Integration Tests (All Modules)
-- DBMS   : MySQL 8.0.16+
--
-- Purpose
--   Verifies the complete integrated workflow across Customers,
--   Loyalty_Accounts, Products, Sales, Sale_Items, Rewards,
--   Redemptions, Loyalty_Transactions, and Integrated Views.
--
-- Test Groups
--   TEST A : Successful multi-product purchase and automatic points earning
--   TEST B : Boundary conditions (<100, =100, <200, =200, 0-price)
--   TEST C : Duplicate award protection & sale ownership/amount checks
--   TEST D : Failed sales & multi-item atomic rollback
--   TEST E : Reward redemption after an actual purchase
--   TEST F : Integrated reports & pending-award recovery (sp_retry_sale_points)
--   TEST G : Full database integrity & reconciliation checks
--
-- Run order: AFTER
--   1. 01_customers_loyalty_schema.sql
--   2. 01_customers_loyalty_data.sql
--   3. 02_products_sales_schema.sql
--   4. 02_products_sales_data.sql
--   5. 02_products_sales_logic.sql
--   6. 03_rewards_loyalty_transactions_schema.sql
--   7. 03_rewards_loyalty_data.sql
--   8. 03_rewards_loyalty_logic.sql
--   9. 03_sales_loyalty_integration.sql
--  10. 04_reports_views.sql
--
-- Note: This script inserts persistent test products, sales,
--       redemptions, and loyalty transactions (because historical
--       tables use ON DELETE RESTRICT) and relies on seed customers
--       and rewards. Run ONLY on a fresh or disposable test database,
--       NEVER on an existing populated database you want to preserve.
--       All checks avoid hardcoded AUTO_INCREMENT IDs and verify
--       relative deltas.
-- =====================================================================

USE loyaltymart;

DROP TEMPORARY TABLE IF EXISTS test_results;
CREATE TEMPORARY TABLE test_results (
    test_no   INT AUTO_INCREMENT PRIMARY KEY,
    test_name VARCHAR(140) NOT NULL,
    result    VARCHAR(4)   NOT NULL,      -- PASS / FAIL
    detail    VARCHAR(255) NULL
);

DROP PROCEDURE IF EXISTS test_expect_error;
DROP PROCEDURE IF EXISTS test_check;
DROP PROCEDURE IF EXISTS sp_it_ensure_product;

DELIMITER $$

-- Runs p_sql; PASS if it raises an error, FAIL if it succeeds.
CREATE PROCEDURE test_expect_error (IN p_name VARCHAR(140), IN p_sql TEXT)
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
CREATE PROCEDURE test_check (IN p_name VARCHAR(140), IN p_condition BOOLEAN)
BEGIN
    INSERT INTO test_results (test_name, result, detail)
    VALUES (p_name, IF(p_condition, 'PASS', 'FAIL'), NULL);
END$$

-- Creates or restocks a boundary test product so tests are reproducible.
CREATE PROCEDURE sp_it_ensure_product (
    IN  p_name  VARCHAR(120),
    IN  p_cat   VARCHAR(60),
    IN  p_price DECIMAL(10, 2),
    IN  p_qty   INT UNSIGNED,
    OUT p_id    INT UNSIGNED
)
BEGIN
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET p_id = NULL;

    SELECT product_id INTO p_id FROM Products WHERE product_name = p_name;
    IF p_id IS NULL THEN
        CALL sp_add_product(p_name, p_cat, p_price, p_qty, p_id);
    ELSE
        CALL sp_update_product_price(p_id, p_price);
        CALL sp_restock_product(p_id, p_qty);
    END IF;
END$$

DELIMITER ;

-- ---------------------------------------------------------------------
-- PRECONDITIONS & SEED LOOKUPS
-- ---------------------------------------------------------------------

SELECT customer_id INTO @cust1            FROM Customers WHERE phone = '9000000001';
SELECT customer_id INTO @cust2            FROM Customers WHERE phone = '9000000002';
SELECT customer_id INTO @cust_nopoints    FROM Customers WHERE phone = '9000000008';
SELECT customer_id INTO @cust_nopurchase  FROM Customers WHERE phone = '9000000009';

SELECT product_id INTO @prod_atta   FROM Products WHERE product_name = 'Whole Wheat Atta 5kg';
SELECT product_id INTO @prod_milk   FROM Products WHERE product_name = 'Full Cream Milk 1L';
SELECT product_id INTO @prod_dal    FROM Products WHERE product_name = 'Toor Dal 1kg';
SELECT product_id INTO @prod_rice   FROM Products WHERE product_name = 'Basmati Rice Premium 5kg';
SELECT product_id INTO @prod_butter FROM Products WHERE product_name = 'Salted Butter 500g';
SELECT product_id INTO @prod_honey  FROM Products WHERE product_name = 'Organic Honey 500g';

SELECT reward_id INTO @rew_bag       FROM Rewards WHERE reward_name = 'Reusable Cloth Shopping Bag';
SELECT reward_id INTO @rew_voucher50 FROM Rewards WHERE reward_name = 'Rs. 50 Instant Grocery Voucher';

CALL test_check('Precondition: seed customers, products, and rewards exist',
     @cust1 IS NOT NULL AND @cust2 IS NOT NULL
     AND @cust_nopoints IS NOT NULL AND @cust_nopurchase IS NOT NULL
     AND @prod_atta IS NOT NULL AND @prod_milk IS NOT NULL
     AND @prod_dal IS NOT NULL AND @prod_rice IS NOT NULL
     AND @prod_butter IS NOT NULL AND @prod_honey IS NOT NULL
     AND @rew_bag IS NOT NULL AND @rew_voucher50 IS NOT NULL);

-- =====================================================================
-- TEST A: Successful multi-product purchase and automatic points earning
-- =====================================================================

SELECT unit_price, stock_quantity INTO @atta_price_a, @atta_stock_a
  FROM Products WHERE product_id = @prod_atta;
SELECT unit_price, stock_quantity INTO @milk_price_a, @milk_stock_a
  FROM Products WHERE product_id = @prod_milk;
SELECT unit_price, stock_quantity INTO @dal_price_a, @dal_stock_a
  FROM Products WHERE product_id = @prod_dal;

SET @cust1_bal_a_start = fn_get_points_balance(@cust1);
SET @expected_total_a  = ROUND(2 * @atta_price_a + 3 * @milk_price_a + 1 * @dal_price_a, 2);
SET @expected_pts_a    = fn_calculate_points(@expected_total_a);

SET @items_a = CONCAT(
    '[{"product_id": ', @prod_atta, ', "quantity": 2}, ',
    ' {"product_id": ', @prod_milk, ', "quantity": 3}, ',
    ' {"product_id": ', @prod_dal,  ', "quantity": 1}]'
);

CALL sp_complete_sale(@cust1, @items_a, @sale_a, @total_a, @pts_a, @status_a, @msg_a);

CALL test_check('A1 sp_complete_sale succeeded with AWARDED status',
     @sale_a IS NOT NULL
     AND @total_a = @expected_total_a
     AND @pts_a = @expected_pts_a
     AND @status_a = 'AWARDED');

CALL test_check('A2 Sales row created with exact calculated total',
     (SELECT COUNT(*) FROM Sales
       WHERE sale_id = @sale_a
         AND customer_id = @cust1
         AND total_amount = @expected_total_a) = 1);

CALL test_check('A3 Sale_Items rows recorded with snapshot unit prices and line totals',
     (SELECT COUNT(*) FROM Sale_Items WHERE sale_id = @sale_a) = 3
     AND (SELECT line_total FROM Sale_Items WHERE sale_id = @sale_a AND product_id = @prod_atta)
         = ROUND(2 * @atta_price_a, 2)
     AND (SELECT line_total FROM Sale_Items WHERE sale_id = @sale_a AND product_id = @prod_milk)
         = ROUND(3 * @milk_price_a, 2)
     AND (SELECT line_total FROM Sale_Items WHERE sale_id = @sale_a AND product_id = @prod_dal)
         = ROUND(1 * @dal_price_a, 2));

CALL test_check('A4 Product stock deducted for all three sold items',
     (SELECT stock_quantity FROM Products WHERE product_id = @prod_atta) = @atta_stock_a - 2
     AND (SELECT stock_quantity FROM Products WHERE product_id = @prod_milk) = @milk_stock_a - 3
     AND (SELECT stock_quantity FROM Products WHERE product_id = @prod_dal)  = @dal_stock_a - 1);

CALL test_check('A5 Loyalty_Accounts balance increased by earned points',
     fn_get_points_balance(@cust1) = @cust1_bal_a_start + @expected_pts_a);

CALL test_check('A6 EARN transaction inserted in Loyalty_Transactions linked to sale_id',
     (SELECT COUNT(*) FROM Loyalty_Transactions
       WHERE sale_id = @sale_a
         AND customer_id = @cust1
         AND reward_id IS NULL
         AND txn_type = 'EARN'
         AND points = @expected_pts_a) = 1);

CALL test_check('A7 fk_loyalty_txn_sale foreign key exists in information_schema',
     (SELECT COUNT(*)
        FROM information_schema.TABLE_CONSTRAINTS
       WHERE CONSTRAINT_SCHEMA = DATABASE()
         AND TABLE_NAME        = 'Loyalty_Transactions'
         AND CONSTRAINT_NAME   = 'fk_loyalty_txn_sale'
         AND CONSTRAINT_TYPE   = 'FOREIGN KEY') = 1);

CALL test_expect_error('A8 fk_loyalty_txn_sale rejects EARN row with nonexistent sale_id',
     CONCAT('INSERT INTO Loyalty_Transactions (customer_id, sale_id, reward_id, txn_type, points) ',
            'VALUES (', @cust1, ', 999999, NULL, ''EARN'', 5)'));

-- =====================================================================
-- TEST B: Boundary conditions (<100, =100, <200, =200, 0-price)
-- =====================================================================

CALL sp_it_ensure_product('IT Boundary Item 99.99',  'Test Boundary',  99.99, 10, @prod_99_99);
CALL sp_it_ensure_product('IT Boundary Item 100.00', 'Test Boundary', 100.00, 10, @prod_100_00);
CALL sp_it_ensure_product('IT Boundary Item 199.99', 'Test Boundary', 199.99, 10, @prod_199_99);
CALL sp_it_ensure_product('IT Boundary Item 200.00', 'Test Boundary', 200.00, 10, @prod_200_00);
CALL sp_it_ensure_product('IT Boundary Free Sample', 'Promotions',      0.00, 10, @prod_free);

-- B1. Purchase below INR 100 (99.99 -> 0 points, no EARN row)
SET @np_bal_before = fn_get_points_balance(@cust_nopoints);
SELECT COUNT(*) INTO @txns_b1_before FROM Loyalty_Transactions;
CALL sp_complete_sale(
    @cust_nopoints,
    CONCAT('[{"product_id": ', @prod_99_99, ', "quantity": 1}]'),
    @sale_b1, @total_b1, @pts_b1, @status_b1, @msg_b1
);
CALL test_check('B1 INR 99.99 sale returns 0 points and NOT_ELIGIBLE',
     @sale_b1 IS NOT NULL AND @total_b1 = 99.99 AND @pts_b1 = 0 AND @status_b1 = 'NOT_ELIGIBLE');
CALL test_check('B1 INR 99.99 leaves balance unchanged and inserts no EARN row',
     fn_get_points_balance(@cust_nopoints) = @np_bal_before
     AND (SELECT COUNT(*) FROM Loyalty_Transactions) = @txns_b1_before);

-- B2. Purchase exactly INR 100.00 -> 1 point
SET @c1_bal_b2 = fn_get_points_balance(@cust1);
CALL sp_complete_sale(
    @cust1,
    CONCAT('[{"product_id": ', @prod_100_00, ', "quantity": 1}]'),
    @sale_b2, @total_b2, @pts_b2, @status_b2, @msg_b2
);
CALL test_check('B2 INR 100.00 sale awards exactly 1 point',
     @total_b2 = 100.00 AND @pts_b2 = 1 AND @status_b2 = 'AWARDED'
     AND fn_get_points_balance(@cust1) = @c1_bal_b2 + 1);

-- B3. Purchase just below INR 200 (199.99 -> 1 point)
SET @c1_bal_b3 = fn_get_points_balance(@cust1);
CALL sp_complete_sale(
    @cust1,
    CONCAT('[{"product_id": ', @prod_199_99, ', "quantity": 1}]'),
    @sale_b3, @total_b3, @pts_b3, @status_b3, @msg_b3
);
CALL test_check('B3 INR 199.99 sale awards exactly 1 point',
     @total_b3 = 199.99 AND @pts_b3 = 1 AND @status_b3 = 'AWARDED'
     AND fn_get_points_balance(@cust1) = @c1_bal_b3 + 1);

-- B4. Purchase exactly INR 200.00 -> 2 points
SET @c1_bal_b4 = fn_get_points_balance(@cust1);
CALL sp_complete_sale(
    @cust1,
    CONCAT('[{"product_id": ', @prod_200_00, ', "quantity": 1}]'),
    @sale_b4, @total_b4, @pts_b4, @status_b4, @msg_b4
);
CALL test_check('B4 INR 200.00 sale awards exactly 2 points',
     @total_b4 = 200.00 AND @pts_b4 = 2 AND @status_b4 = 'AWARDED'
     AND fn_get_points_balance(@cust1) = @c1_bal_b4 + 2);

-- B5. Zero-price promotional product (0.00 -> 0 points, stock deducted)
SET @c1_bal_b5 = fn_get_points_balance(@cust1);
SELECT stock_quantity INTO @free_stock_b5 FROM Products WHERE product_id = @prod_free;
SELECT COUNT(*) INTO @txns_b5_before FROM Loyalty_Transactions;
CALL sp_complete_sale(
    @cust1,
    CONCAT('[{"product_id": ', @prod_free, ', "quantity": 2}]'),
    @sale_b5, @total_b5, @pts_b5, @status_b5, @msg_b5
);
CALL test_check('B5 zero-price sale succeeds with 0.00 total, 0 points, stock deducted',
     @sale_b5 IS NOT NULL AND @total_b5 = 0.00 AND @pts_b5 = 0 AND @status_b5 = 'NOT_ELIGIBLE'
     AND (SELECT stock_quantity FROM Products WHERE product_id = @prod_free) = @free_stock_b5 - 2
     AND fn_get_points_balance(@cust1) = @c1_bal_b5
     AND (SELECT COUNT(*) FROM Loyalty_Transactions) = @txns_b5_before);

-- =====================================================================
-- TEST C: Duplicate award protection & sale validation
-- =====================================================================

SET @c1_bal_c = fn_get_points_balance(@cust1);

CALL test_expect_error('C1 duplicate sp_award_sale_points for same sale rejected',
     CONCAT('CALL sp_award_sale_points(', @cust1, ', ', @sale_a, ', ', @total_a, ', @dup_pts)'));
CALL test_expect_error('C2 duplicate sp_retry_sale_points for already-awarded sale rejected',
     CONCAT('CALL sp_retry_sale_points(', @sale_a, ', @dup_pts)'));
CALL test_expect_error('C3 direct duplicate EARN insert blocked by uq_loyalty_txn_sale_type',
     CONCAT('INSERT INTO Loyalty_Transactions (customer_id, sale_id, reward_id, txn_type, points) ',
            'VALUES (', @cust1, ', ', @sale_a, ', NULL, ''EARN'', 1)'));
CALL test_expect_error('C4 sp_award_sale_points rejects wrong customer for sale',
     CONCAT('CALL sp_award_sale_points(', @cust2, ', ', @sale_a, ', ', @total_a, ', @dup_pts)'));
CALL test_expect_error('C5 sp_award_sale_points rejects inflated eligible amount > sale total',
     CONCAT('CALL sp_award_sale_points(', @cust_nopoints, ', ', @sale_b1, ', 500.00, @dup_pts)'));

CALL test_check('C6 customer balance unchanged and exactly one EARN row exists',
     fn_get_points_balance(@cust1) = @c1_bal_c
     AND (SELECT COUNT(*) FROM Loyalty_Transactions
           WHERE sale_id = @sale_a AND txn_type = 'EARN') = 1);

-- =====================================================================
-- TEST D: Failed sales (atomic rollback, no partial sale or stock loss)
-- =====================================================================

SELECT COUNT(*) INTO @sales_d_before      FROM Sales;
SELECT COUNT(*) INTO @items_d_before      FROM Sale_Items;
SELECT COUNT(*) INTO @txns_d_before       FROM Loyalty_Transactions;
SELECT stock_quantity INTO @atta_d_before FROM Products WHERE product_id = @prod_atta;
SET @c1_bal_d_before = fn_get_points_balance(@cust1);

CALL test_expect_error('D1 invalid customer rejected',
     CONCAT('CALL sp_complete_sale(999999, ''[{"product_id": ', @prod_atta, ', "quantity": 1}]'', @s, @t, @p, @st, @m)'));
CALL test_expect_error('D2 invalid product rejected',
     CONCAT('CALL sp_complete_sale(', @cust1, ', ''[{"product_id": 999999, "quantity": 1}]'', @s, @t, @p, @st, @m)'));
CALL test_expect_error('D3 zero quantity rejected',
     CONCAT('CALL sp_complete_sale(', @cust1, ', ''[{"product_id": ', @prod_atta, ', "quantity": 0}]'', @s, @t, @p, @st, @m)'));
CALL test_expect_error('D4 negative quantity rejected',
     CONCAT('CALL sp_complete_sale(', @cust1, ', ''[{"product_id": ', @prod_atta, ', "quantity": -3}]'', @s, @t, @p, @st, @m)'));
CALL test_expect_error('D5 insufficient stock rejected',
     CONCAT('CALL sp_complete_sale(', @cust1, ', ''[{"product_id": ', @prod_butter, ', "quantity": 999}]'', @s, @t, @p, @st, @m)'));
CALL test_expect_error('D6 out-of-stock product rejected',
     CONCAT('CALL sp_complete_sale(', @cust1, ', ''[{"product_id": ', @prod_honey, ', "quantity": 1}]'', @s, @t, @p, @st, @m)'));
CALL test_expect_error('D7 multi-item sale rolls back completely when later item has insufficient stock',
     CONCAT('CALL sp_complete_sale(', @cust1,
            ', ''[{"product_id": ', @prod_atta, ', "quantity": 2}, {"product_id": ', @prod_butter, ', "quantity": 999}]'', @s, @t, @p, @st, @m)'));
CALL test_expect_error('D8 multi-item sale rolls back completely when later item has invalid product_id',
     CONCAT('CALL sp_complete_sale(', @cust1,
            ', ''[{"product_id": ', @prod_atta, ', "quantity": 2}, {"product_id": 999999, "quantity": 1}]'', @s, @t, @p, @st, @m)'));

CALL test_check('D9 no partial Sales, Sale_Items, stock, or loyalty changes remain',
     (SELECT COUNT(*) FROM Sales) = @sales_d_before
     AND (SELECT COUNT(*) FROM Sale_Items) = @items_d_before
     AND (SELECT COUNT(*) FROM Loyalty_Transactions) = @txns_d_before
     AND (SELECT stock_quantity FROM Products WHERE product_id = @prod_atta) = @atta_d_before
     AND fn_get_points_balance(@cust1) = @c1_bal_d_before);

-- =====================================================================
-- TEST E: Redemption after an actual purchase
-- =====================================================================

SELECT unit_price INTO @rice_price_e FROM Products WHERE product_id = @prod_rice;
SET @cust2_bal_e_start = fn_get_points_balance(@cust2);
SET @expected_pts_e    = fn_calculate_points(ROUND(2 * @rice_price_e, 2));

CALL sp_complete_sale(
    @cust2,
    CONCAT('[{"product_id": ', @prod_rice, ', "quantity": 2}]'),
    @sale_e, @total_e, @pts_e, @status_e, @msg_e
);

CALL test_check('E1 customer earned points from actual Basmati Rice purchase',
     @status_e = 'AWARDED'
     AND @pts_e = @expected_pts_e
     AND @pts_e >= 10
     AND fn_get_points_balance(@cust2) = @cust2_bal_e_start + @pts_e);

CALL sp_redeem_reward(@cust2, @rew_bag, @red_e);

CALL test_check('E2 reward redemption deducted 10 points and created Redemptions row',
     (SELECT COUNT(*) FROM Redemptions
       WHERE redemption_id = @red_e
         AND customer_id = @cust2
         AND reward_id = @rew_bag
         AND points_used = 10) = 1
     AND fn_get_points_balance(@cust2) = @cust2_bal_e_start + @pts_e - 10);

CALL test_check('E3 REDEEM transaction recorded in Loyalty_Transactions with NULL sale_id',
     (SELECT COUNT(*) FROM Loyalty_Transactions
       WHERE customer_id = @cust2
         AND reward_id = @rew_bag
         AND sale_id IS NULL
         AND txn_type = 'REDEEM'
         AND points = 10) >= 1);

CALL test_check('E4 customer loyalty ledger matches account balance after earn + redeem',
     (SELECT balance_matches_ledger
        FROM vw_customer_loyalty_summary
       WHERE customer_id = @cust2) = 1);

CALL test_expect_error('E5 insufficient-balance redemption rejected for zero-point customer',
     CONCAT('CALL sp_redeem_reward(', @cust_nopoints, ', ', @rew_bag, ', @red_fail)'));

-- =====================================================================
-- TEST F: Reports & pending-award recovery verification
-- =====================================================================

-- Simulate a committed eligible sale whose loyalty award has not run yet
CALL sp_record_sale(
    @cust1,
    CONCAT('[{"product_id": ', @prod_dal, ', "quantity": 1}]'),
    @pending_sale
);

CALL test_check('F1 vw_sale_loyalty_details flags un-awarded >=100 sale as PENDING_AWARD',
     (SELECT loyalty_txn_status FROM vw_sale_loyalty_details WHERE sale_id = @pending_sale) = 'PENDING_AWARD');

-- Recover via sp_retry_sale_points
SET @c1_bal_f_before = fn_get_points_balance(@cust1);
CALL sp_retry_sale_points(@pending_sale, @retry_pts);

CALL test_check('F2 sp_retry_sale_points awards points and updates status to AWARDED',
     @retry_pts = fn_calculate_points(@dal_price_a)
     AND fn_get_points_balance(@cust1) = @c1_bal_f_before + @retry_pts
     AND (SELECT loyalty_txn_status FROM vw_sale_loyalty_details WHERE sale_id = @pending_sale) = 'AWARDED');

CALL test_check('F3 vw_sale_loyalty_details shows NOT_ELIGIBLE for <100 sale',
     (SELECT loyalty_txn_status FROM vw_sale_loyalty_details WHERE sale_id = @sale_b1) = 'NOT_ELIGIBLE');

CALL test_check('F4 vw_customer_purchase_loyalty_summary matches exact Sales and Loyalty totals (no join fan-out)',
     (SELECT number_of_purchases FROM vw_customer_purchase_loyalty_summary WHERE customer_id = @cust1)
     = (SELECT COUNT(*) FROM Sales WHERE customer_id = @cust1)
     AND (SELECT total_purchase_amount FROM vw_customer_purchase_loyalty_summary WHERE customer_id = @cust1)
     = (SELECT COALESCE(SUM(total_amount), 0.00) FROM Sales WHERE customer_id = @cust1)
     AND (SELECT total_points_earned FROM vw_customer_purchase_loyalty_summary WHERE customer_id = @cust1)
     = (SELECT COALESCE(SUM(points), 0) FROM Loyalty_Transactions WHERE customer_id = @cust1 AND txn_type = 'EARN'));

CALL test_check('F5 vw_customer_purchase_loyalty_summary handles customer with zero purchases',
     (SELECT number_of_purchases = 0
         AND total_purchase_amount = 0.00
         AND total_points_earned = 0
         AND current_balance = 0
        FROM vw_customer_purchase_loyalty_summary
       WHERE customer_id = @cust_nopurchase) = 1);

CALL test_check('F6 vw_customer_purchase_loyalty_summary handles purchase with zero eligible points',
     (SELECT number_of_purchases >= 1
         AND total_purchase_amount > 0.00
         AND total_points_earned = 0
         AND current_balance = 0
        FROM vw_customer_purchase_loyalty_summary
       WHERE customer_id = @cust_nopoints) = 1);

CALL test_check('F7 vw_customer_purchase_history returns all line items for Test A sale',
     (SELECT COUNT(*) FROM vw_customer_purchase_history WHERE sale_id = @sale_a) = 3);

CALL test_check('F8 vw_category_sales_summary total revenue agrees with vw_product_sales_summary',
     (SELECT COALESCE(SUM(total_revenue), 0.00) FROM vw_category_sales_summary)
     = (SELECT COALESCE(SUM(total_revenue), 0.00) FROM vw_product_sales_summary));

-- =====================================================================
-- TEST G: Full database integrity & reconciliation checks
-- =====================================================================

CALL test_check('G1 no orphaned Sales.customer_id',
     (SELECT COUNT(*) FROM Sales s LEFT JOIN Customers c ON c.customer_id = s.customer_id
       WHERE c.customer_id IS NULL) = 0);

CALL test_check('G2 no orphaned Sale_Items references',
     (SELECT COUNT(*) FROM Sale_Items si
        LEFT JOIN Sales s ON s.sale_id = si.sale_id
        LEFT JOIN Products p ON p.product_id = si.product_id
       WHERE s.sale_id IS NULL OR p.product_id IS NULL) = 0);

CALL test_check('G3 no orphaned Loyalty_Transactions references (customer, sale, reward)',
     (SELECT COUNT(*) FROM Loyalty_Transactions lt
        LEFT JOIN Customers c ON c.customer_id = lt.customer_id
        LEFT JOIN Sales s ON s.sale_id = lt.sale_id
        LEFT JOIN Rewards r ON r.reward_id = lt.reward_id
       WHERE c.customer_id IS NULL
          OR (lt.sale_id IS NOT NULL AND s.sale_id IS NULL)
          OR (lt.reward_id IS NOT NULL AND r.reward_id IS NULL)) = 0);

CALL test_check('G4 no orphaned Redemptions references',
     (SELECT COUNT(*) FROM Redemptions rd
        LEFT JOIN Customers c ON c.customer_id = rd.customer_id
        LEFT JOIN Rewards r ON r.reward_id = rd.reward_id
       WHERE c.customer_id IS NULL OR r.reward_id IS NULL) = 0);

CALL test_check('G5 no negative product stock or loyalty balances',
     (SELECT COUNT(*) FROM Products WHERE stock_quantity < 0) = 0
     AND (SELECT COUNT(*) FROM Loyalty_Accounts WHERE points_balance < 0) = 0);

CALL test_check('G6 no duplicate EARN transaction for any sale_id',
     (SELECT COUNT(*) FROM (
          SELECT sale_id
            FROM Loyalty_Transactions
           WHERE txn_type = 'EARN'
           GROUP BY sale_id
          HAVING COUNT(*) > 1
      ) dup_earn) = 0);

CALL test_check('G7 all Loyalty_Accounts balances match Loyalty_Transactions ledger',
     (SELECT COUNT(*) FROM vw_customer_loyalty_summary
       WHERE balance_matches_ledger = FALSE) = 0);

CALL test_check('G8 all Sales totals match SUM(Sale_Items.line_total)',
     (SELECT COUNT(*) FROM Sales s
       WHERE s.total_amount <> (
             SELECT COALESCE(SUM(si.line_total), 0.00)
               FROM Sale_Items si
              WHERE si.sale_id = s.sale_id
       )) = 0);

-- =====================================================================
-- RESULTS AND REPORT OUTPUT
-- =====================================================================

SELECT * FROM test_results ORDER BY test_no;

SELECT SUM(result = 'PASS') AS passed,
       SUM(result = 'FAIL') AS failed,
       COUNT(*)             AS total
  FROM test_results;

SELECT * FROM vw_customer_purchase_loyalty_summary ORDER BY customer_id;
SELECT * FROM vw_sale_loyalty_details ORDER BY sale_id;
SELECT * FROM vw_category_sales_summary ORDER BY total_revenue DESC;

DROP PROCEDURE IF EXISTS sp_it_ensure_product;
DROP PROCEDURE IF EXISTS test_expect_error;
DROP PROCEDURE IF EXISTS test_check;
